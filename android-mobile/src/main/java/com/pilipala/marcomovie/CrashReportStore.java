package com.pilipala.marcomovie;

import android.app.ActivityManager;
import android.app.ApplicationExitInfo;
import android.content.Context;
import android.content.SharedPreferences;
import android.os.Build;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.PrintWriter;
import java.io.StringWriter;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Date;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;
import org.json.JSONObject;

/**
 * Local crash report capture, privacy redaction, bounded storage, and GitHub Issue Markdown
 * formatting.
 *
 * <p>Never records or surfaces reports while Privacy Space ({@code privateMode}) is active.
 * Strict API 23 compatibility: all Android 11+ ({@code ApplicationExitInfo}) APIs are isolated in
 * {@link Api30ExitReasonHelper}.
 */
final class CrashReportStore {
    static final String GITHUB_REPO = "Pilipala9919/MarcoMovie";
    static final String RELAY_ENDPOINT = "https://marcotv.wlj9919.top/movie/api/crash-report";
    static final String GITHUB_ISSUES_NEW_URL =
            "https://github.com/Pilipala9919/MarcoMovie/issues/new";

    static final String DIR_NAME = "crash_reports";
    static final int MAX_REPORTS = 5;
    static final int MAX_REPORT_BYTES = 60 * 1024;
    static final long MAX_AGE_MS = 14L * 24L * 60L * 60L * 1000L;
    static final long PROMPT_MAX_AGE_MS = 72L * 60L * 60L * 1000L;
    static final int MAX_APPLOG_LINES = 80;
    static final int MAX_STACK_CHARS = 12_000;
    static final int MAX_GITHUB_URL_BODY_CHARS = 3400;

    static final String KIND_JAVA = "java_exception";
    static final String KIND_NATIVE = "native_crash";
    static final String KIND_LOW_MEMORY = "low_memory";
    static final String KIND_ANR = "anr";
    static final String KIND_DIAGNOSTIC = "manual_diagnostic";

    private static final Pattern URL_PATTERN =
            Pattern.compile("(?i)(https?|rtsp|rtmp|magnet|davs?|ftp)://[^\\s\"'<>()\\]]+");
    private static final Pattern SECRET_KV_PATTERN =
            Pattern.compile(
                    "(?i)\\b(cookie|set-cookie|authorization|token|access_token|refresh_token|"
                            + "password|passwd|pwd|secret|puus|bduss|stoken|api_key|apikey)"
                            + "\\s*[:=]\\s*[^\\s,;\"'&\\r\\n]+");
    private static final Pattern BEARER_PATTERN =
            Pattern.compile("(?i)\\bBearer\\s+[A-Za-z0-9._~+/=-]{8,}");
    private static final Pattern GH_TOKEN_PATTERN =
            Pattern.compile("(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})");
    private static final Pattern LAN_IP_PATTERN =
            Pattern.compile(
                    "\\b(?:10\\.\\d{1,3}\\.\\d{1,3}\\.\\d{1,3}|"
                            + "192\\.168\\.\\d{1,3}\\.\\d{1,3}|"
                            + "172\\.(?:1[6-9]|2\\d|3[01])\\.\\d{1,3}\\.\\d{1,3})\\b");
    private static final Pattern FILE_PATH_PATTERN =
            Pattern.compile(
                    "(?i)(?:file://)?(?:/storage/emulated/[^\\s\"'<>]+|/sdcard/[^\\s\"'<>]+)");

    static final class CrashReport {
        String id = "";
        long timestampMs;
        String kind = KIND_JAVA;
        String screen = "未知页面";
        String summary = "";
        String fingerprint = "";
        String appVersion = "";
        int appVersionCode;
        String edition = "android-tv";
        String deviceModel = "";
        String manufacturer = "";
        String board = "";
        String hardware = "";
        String abi = "";
        String androidRelease = "";
        int sdkInt;
        int memoryClassMb;
        String playbackSnapshot = "";
        String stackTrace = "";
        String recentLogs = "";
        boolean submitted;
        boolean dismissed;
        boolean prompted;
        int submittedIssueNumber;
        String submittedIssueUrl = "";

        JSONObject toJson() throws Exception {
            JSONObject o = new JSONObject();
            o.put("id", id);
            o.put("timestampMs", timestampMs);
            o.put("kind", kind);
            o.put("screen", screen);
            o.put("summary", summary);
            o.put("fingerprint", fingerprint);
            o.put("appVersion", appVersion);
            o.put("appVersionCode", appVersionCode);
            o.put("edition", edition);
            o.put("deviceModel", deviceModel);
            o.put("manufacturer", manufacturer);
            o.put("board", board);
            o.put("hardware", hardware);
            o.put("abi", abi);
            o.put("androidRelease", androidRelease);
            o.put("sdkInt", sdkInt);
            o.put("memoryClassMb", memoryClassMb);
            o.put("playbackSnapshot", playbackSnapshot);
            o.put("stackTrace", stackTrace);
            o.put("recentLogs", recentLogs);
            o.put("submitted", submitted);
            o.put("dismissed", dismissed);
            o.put("prompted", prompted);
            o.put("submittedIssueNumber", submittedIssueNumber);
            o.put("submittedIssueUrl", submittedIssueUrl);
            return o;
        }

        static CrashReport fromJson(JSONObject o) {
            if (o == null) return null;
            CrashReport r = new CrashReport();
            r.id = o.optString("id", "");
            r.timestampMs = o.optLong("timestampMs", 0L);
            r.kind = o.optString("kind", KIND_JAVA);
            r.screen = o.optString("screen", "未知页面");
            r.summary = o.optString("summary", "");
            r.fingerprint = o.optString("fingerprint", "");
            r.appVersion = o.optString("appVersion", "");
            r.appVersionCode = o.optInt("appVersionCode", 0);
            r.edition = o.optString("edition", "android-tv");
            r.deviceModel = o.optString("deviceModel", "");
            r.manufacturer = o.optString("manufacturer", "");
            r.board = o.optString("board", "");
            r.hardware = o.optString("hardware", "");
            r.abi = o.optString("abi", "");
            r.androidRelease = o.optString("androidRelease", "");
            r.sdkInt = o.optInt("sdkInt", 0);
            r.memoryClassMb = o.optInt("memoryClassMb", 0);
            r.playbackSnapshot = o.optString("playbackSnapshot", "");
            r.stackTrace = o.optString("stackTrace", "");
            r.recentLogs = o.optString("recentLogs", "");
            r.submitted = o.optBoolean("submitted", false);
            r.dismissed = o.optBoolean("dismissed", false);
            r.prompted = o.optBoolean("prompted", false);
            r.submittedIssueNumber = o.optInt("submittedIssueNumber", 0);
            r.submittedIssueUrl = o.optString("submittedIssueUrl", "");
            return r.id.isEmpty() ? null : r;
        }

        String displayTime() {
            SimpleDateFormat fmt = new SimpleDateFormat("MM-dd HH:mm", Locale.US);
            return fmt.format(new Date(timestampMs > 0 ? timestampMs : System.currentTimeMillis()));
        }

        String kindLabel() {
            if (KIND_NATIVE.equals(kind)) return "Native 底层崩溃";
            if (KIND_LOW_MEMORY.equals(kind)) return "内存不足 (OOM/LMK)";
            if (KIND_ANR.equals(kind)) return "无响应 (ANR)";
            if (KIND_DIAGNOSTIC.equals(kind)) return "运行诊断日志";
            return "应用异常闪退";
        }
    }

    private CrashReportStore() {}

    static File reportDir(File filesDir) {
        return new File(filesDir, DIR_NAME);
    }

    /** Strips AI secrets, URLs, tokens, cookies, credentials, LAN IPs, and storage paths. */
    static String sanitize(String raw) {
        if (raw == null || raw.isEmpty()) return "";
        String s = AppLog.sanitize(raw);
        s = URL_PATTERN.matcher(s).replaceAll("[URL_REDACTED]");
        s = GH_TOKEN_PATTERN.matcher(s).replaceAll("[TOKEN_REDACTED]");
        s = BEARER_PATTERN.matcher(s).replaceAll("Bearer [REDACTED]");
        s = SECRET_KV_PATTERN.matcher(s).replaceAll("$1=[REDACTED]");
        s = LAN_IP_PATTERN.matcher(s).replaceAll("[LAN_IP]");
        s = FILE_PATH_PATTERN.matcher(s).replaceAll("[PATH_REDACTED]");
        return s;
    }

    static String computeFingerprint(String kind, String exceptionType, String stackTrace) {
        String topFrame = "";
        if (stackTrace != null && !stackTrace.isEmpty()) {
            String[] lines = stackTrace.split("\n");
            for (String line : lines) {
                String t = line.trim();
                if (t.startsWith("at com.pilipala.marcomovie.")) {
                    topFrame = t;
                    break;
                }
            }
            if (topFrame.isEmpty()) {
                for (String line : lines) {
                    String t = line.trim();
                    if (t.startsWith("at ")) {
                        topFrame = t;
                        break;
                    }
                }
            }
            if (topFrame.isEmpty() && KIND_NATIVE.equals(kind)) {
                String abortSig = "";
                String firstPc = "";
                String appNativeFrame = "";
                for (String line : lines) {
                    String t = line.trim();
                    if (abortSig.isEmpty() && t.startsWith("AbortMessage:")) {
                        abortSig = normalizeNativeFrameForFingerprint(t);
                    } else if (t.startsWith("#") && t.contains(" pc ")) {
                        String norm = normalizeNativeFrameForFingerprint(t);
                        if (firstPc.isEmpty()) firstPc = norm;
                        if (appNativeFrame.isEmpty() && isAppNativeFrame(t)) {
                            appNativeFrame = norm;
                        }
                    } else if (appNativeFrame.isEmpty() && isAppNativeFrame(t)) {
                        appNativeFrame = normalizeNativeFrameForFingerprint(t);
                    }
                }
                if (!abortSig.isEmpty() && !appNativeFrame.isEmpty()) {
                    topFrame = abortSig + "|" + appNativeFrame;
                } else if (!appNativeFrame.isEmpty()) {
                    topFrame = appNativeFrame;
                } else if (!abortSig.isEmpty()) {
                    topFrame = abortSig;
                } else if (!firstPc.isEmpty()) {
                    topFrame = firstPc;
                }
            }
        }
        String seed =
                (kind == null ? "" : kind)
                        + "|"
                        + (exceptionType == null ? "" : exceptionType)
                        + "|"
                        + topFrame;
        try {
            MessageDigest md = MessageDigest.getInstance("SHA-256");
            byte[] digest = md.digest(seed.getBytes(StandardCharsets.UTF_8));
            StringBuilder hex = new StringBuilder(12);
            for (int i = 0; i < 6 && i < digest.length; i++) {
                hex.append(String.format(Locale.US, "%02x", digest[i] & 0xff));
            }
            return hex.toString();
        } catch (Exception e) {
            return String.format(Locale.US, "%08x", seed.hashCode());
        }
    }

    static String formatStackTrace(Throwable error) {
        if (error == null) return "";
        StringWriter sw = new StringWriter(2048);
        PrintWriter pw = new PrintWriter(sw);
        error.printStackTrace(pw);
        pw.flush();
        String sanitized = sanitize(sw.toString());
        if (sanitized.length() > MAX_STACK_CHARS) {
            return sanitized.substring(0, MAX_STACK_CHARS) + "\n... [truncated]";
        }
        return sanitized;
    }

    static String collectSanitizedAppLogs(int maxLines) {
        List<String> all = AppLog.entries();
        if (all.isEmpty()) return "";
        int start = Math.max(0, all.size() - Math.max(1, maxLines));
        StringBuilder sb = new StringBuilder();
        for (int i = start; i < all.size(); i++) {
            if (sb.length() > 0) sb.append('\n');
            sb.append(sanitize(all.get(i)));
        }
        return sb.toString();
    }

    /**
     * Synchronously captures an uncaught Java crash on the crashing thread before handing control
     * to the system default uncaught exception handler.
     */
    static void recordUncaughtCrash(MainActivity activity, Thread thread, Throwable error) {
        if (activity == null || activity.privateMode || error == null) return;
        try {
            File filesDir = activity.getFilesDir();
            if (filesDir == null) return;
            CrashReport report = createBaseReport(activity, KIND_JAVA);
            report.screen = detectScreenLabel(activity);
            report.playbackSnapshot = capturePlaybackSnapshot(activity);
            String exName = error.getClass().getSimpleName();
            if (exName.isEmpty()) exName = error.getClass().getName();
            String msg = sanitize(error.getMessage());
            if (msg.length() > 120) msg = msg.substring(0, 120) + "…";
            report.summary = report.screen + " · " + exName + (msg.isEmpty() ? "" : (": " + msg));
            String threadName = thread == null ? "?" : sanitize(thread.getName());
            report.stackTrace = "Thread: " + threadName + "\n" + formatStackTrace(error);
            report.fingerprint = computeFingerprint(KIND_JAVA, exName, report.stackTrace);
            report.recentLogs = collectSanitizedAppLogs(MAX_APPLOG_LINES);
            saveReport(filesDir, report);
        } catch (Throwable ignored) {
            // Never throw inside an uncaught exception handler.
        }
    }

    /** Creates a manual sanitized diagnostic snapshot (never written inside Privacy Space). */
    static CrashReport buildManualDiagnostic(MainActivity activity) {
        CrashReport report = createBaseReport(activity, KIND_DIAGNOSTIC);
        report.screen = "设置 · 运行诊断";
        report.summary = "手动反馈运行诊断日志";
        report.playbackSnapshot = capturePlaybackSnapshot(activity);
        report.stackTrace = "(用户手动导出当前运行态日志，无未捕获异常堆栈)";
        report.fingerprint =
                computeFingerprint(
                        KIND_DIAGNOSTIC,
                        report.appVersion + "_" + report.sdkInt,
                        report.deviceModel);
        report.recentLogs = collectSanitizedAppLogs(MAX_APPLOG_LINES);
        return report;
    }

    private static CrashReport createBaseReport(MainActivity activity, String kind) {
        CrashReport r = new CrashReport();
        long now = System.currentTimeMillis();
        r.timestampMs = now;
        r.kind = kind;
        r.id = "crash_" + now + "_" + String.format(Locale.US, "%04x", (int) (now & 0xffff));
        try {
            r.appVersion = UpdateManager.installedVersion(activity);
            r.appVersionCode = UpdateManager.installedCode(activity);
            r.edition = activity.isTvDevice() ? "android-tv" : "android-mobile";
        } catch (Throwable ignored) {
        }
        r.deviceModel = safeStr(Build.MODEL);
        r.manufacturer = safeStr(Build.MANUFACTURER);
        r.board = safeStr(Build.BOARD);
        r.hardware = safeStr(Build.HARDWARE);
        r.androidRelease = safeStr(Build.VERSION.RELEASE);
        r.sdkInt = Build.VERSION.SDK_INT;
        if (Build.VERSION.SDK_INT >= 21
                && Build.SUPPORTED_ABIS != null
                && Build.SUPPORTED_ABIS.length > 0) {
            r.abi = safeStr(Build.SUPPORTED_ABIS[0]);
        } else {
            r.abi = safeStr(Build.CPU_ABI);
        }
        try {
            ActivityManager am =
                    (ActivityManager) activity.getSystemService(Context.ACTIVITY_SERVICE);
            if (am != null) r.memoryClassMb = am.getMemoryClass();
        } catch (Throwable ignored) {
        }
        return r;
    }

    private static String detectScreenLabel(MainActivity a) {
        try {
            if (a.current == null) return "启动中";
            if (a.current.player) return a.isLive() ? "直播播放页" : "点播播放页";
            if (a.current.home) return "首页";
            if (a.searchScreen != null) return "搜索页";
            return "详情/浏览页";
        } catch (Throwable ignored) {
            return "未知页面";
        }
    }

    private static String capturePlaybackSnapshot(MainActivity a) {
        try {
            StringBuilder sb = new StringBuilder();
            if (a.prefs != null) {
                int engine = a.prefs.getInt(Prefs.PLAYER_ENGINE, 0);
                int dec = a.prefs.getInt(Prefs.DECODER_MODE, 0);
                int out = a.prefs.getInt(Prefs.VIDEO_OUTPUT, 0);
                sb.append("engine=")
                        .append(engine)
                        .append(", decoder=")
                        .append(dec)
                        .append(", output=")
                        .append(out);
            }
            if (a.player != null) {
                sb.append(", prepared=").append(a.prepared);
                sb.append(", hdr=").append(a.player.isHdrVideo());
                String res = sanitize(a.player.videoResolution());
                if (!res.isEmpty()) sb.append(", res=").append(res);
            }
            return sb.toString();
        } catch (Throwable ignored) {
            return "";
        }
    }

    static final int IMPORTANCE_CACHED_THRESHOLD = 400;

    /**
     * Pure-JVM policy: only treat {@code REASON_LOW_MEMORY} as an actionable crash report when the
     * process was actively visible or perceptible to the user ({@code importance <
     * IMPORTANCE_CACHED (400)}). Background cached reclaims ({@code importance >= 400}) are normal
     * Android OS memory management rather than user-facing crashes.
     */
    static boolean shouldRecordLowMemoryExit(int importance) {
        return importance > 0 && importance < IMPORTANCE_CACHED_THRESHOLD;
    }

    /**
     * Parses a positive integer {@code Importance:} value from an {@code ApplicationExitInfo} trace
     * block, or returns {@code -1} when missing, malformed, or non-positive.
     */
    static int parseExitImportance(String stackTrace) {
        if (stackTrace == null || stackTrace.isEmpty() || !stackTrace.contains("Importance:")) {
            return -1;
        }
        for (String line : stackTrace.split("\\r?\\n")) {
            String trimmed = line.trim();
            if (trimmed.startsWith("Importance:")) {
                try {
                    int imp = Integer.parseInt(trimmed.substring("Importance:".length()).trim());
                    return imp > 0 ? imp : -1;
                } catch (NumberFormatException ignored) {
                    return -1;
                }
            }
        }
        return -1;
    }

    /**
     * Returns {@code true} ONLY for confirmed background cached LMK reclaims (explicit valid {@code
     * Importance >= 400}, no native trace, and not already submitted). Unknown-importance legacy
     * LMK reports and submitted reports are NEVER deleted from disk.
     */
    static boolean isConfirmedBackgroundLowMemoryReport(CrashReport report) {
        if (report == null || !KIND_LOW_MEMORY.equals(report.kind) || report.submitted) {
            return false;
        }
        String trace = report.stackTrace == null ? "" : report.stackTrace;
        if (trace.contains("--- Native/System Trace")) return false;
        int imp = parseExitImportance(trace);
        return imp >= IMPORTANCE_CACHED_THRESHOLD;
    }

    /**
     * Returns {@code true} for legacy or malformed {@code low_memory} reports whose foreground vs.
     * background importance cannot be determined (missing or invalid {@code Importance:}). These
     * reports stay preserved in disk history and Settings, but do not auto-prompt on startup.
     */
    static boolean isUnknownImportanceLowMemoryReport(CrashReport report) {
        if (report == null || !KIND_LOW_MEMORY.equals(report.kind)) return false;
        String trace = report.stackTrace == null ? "" : report.stackTrace;
        if (trace.contains("--- Native/System Trace")) return false;
        return parseExitImportance(trace) <= 0;
    }

    /**
     * Pure-JVM policy determining whether a single report may trigger a startup auto-prompt.
     * Already-submitted, already-prompted, user-dismissed, manual diagnostic, confirmed-cached LMK,
     * unknown-importance legacy LMK, or stale (>72h) reports never nag on startup (while remaining
     * preserved in Settings → 历史异常退出报告 unless explicitly confirmed background-cached).
     */
    static boolean isPromptEligible(CrashReport report, long nowMs) {
        if (report == null) return false;
        if (report.submitted || report.dismissed || report.prompted) return false;
        if (KIND_DIAGNOSTIC.equals(report.kind)) return false;
        if (isConfirmedBackgroundLowMemoryReport(report)) return false;
        if (isUnknownImportanceLowMemoryReport(report)) return false;
        if (report.timestampMs > 0L && nowMs > 0L) {
            long ageMs = nowMs - report.timestampMs;
            if (ageMs > PROMPT_MAX_AGE_MS) return false;
        }
        return true;
    }

    /**
     * On Android 11+ (API 30+), imports recent Native crashes / LMK OOM kills / ANRs from {@link
     * ActivityManager#getHistoricalProcessExitReasons} so even native/LMK exits (e.g. Android 14
     * TV boxes) can be reviewed and reported on next launch.
     */
    static void collectHistoricalExitReasons(MainActivity activity) {
        if (activity == null || activity.privateMode || Build.VERSION.SDK_INT < 30) return;
        try {
            Api30ExitReasonHelper.collect(activity);
        } catch (Throwable ignored) {
        }
    }

    private static final class Api30ExitReasonHelper {
        static void collect(MainActivity activity) {
            if (Build.VERSION.SDK_INT < 30) return;
            ActivityManager am =
                    (ActivityManager) activity.getSystemService(Context.ACTIVITY_SERVICE);
            SharedPreferences prefs = activity.prefs;
            File filesDir = activity.getFilesDir();
            if (am == null || prefs == null || filesDir == null) return;
            long lastSeenTs = prefs.getLong(Prefs.CRASH_LAST_EXIT_TS, 0L);
            List<ApplicationExitInfo> reasons =
                    am.getHistoricalProcessExitReasons(activity.getPackageName(), 0, 5);
            if (reasons == null || reasons.isEmpty()) return;

            List<CrashReport> existing = loadReports(filesDir);
            long newestTs = lastSeenTs;
            for (ApplicationExitInfo info : reasons) {
                if (info == null) continue;
                long ts = info.getTimestamp();
                if (ts <= lastSeenTs) continue;
                if (ts > newestTs) newestTs = ts;
                int reason = info.getReason();
                int importance = info.getImportance();
                String kind;
                if (reason == ApplicationExitInfo.REASON_CRASH_NATIVE) {
                    kind = KIND_NATIVE;
                } else if (reason == ApplicationExitInfo.REASON_LOW_MEMORY) {
                    if (!shouldRecordLowMemoryExit(importance)) {
                        continue;
                    }
                    kind = KIND_LOW_MEMORY;
                } else if (reason == ApplicationExitInfo.REASON_ANR) {
                    kind = KIND_ANR;
                } else {
                    continue;
                }
                // Dedupe if a Java uncaught crash already captured the same process death (±5s).
                boolean nearExisting = false;
                for (CrashReport ex : existing) {
                    if (Math.abs(ex.timestampMs - ts) <= 5000L) {
                        nearExisting = true;
                        break;
                    }
                }
                if (nearExisting) continue;

                CrashReport r = createBaseReport(activity, kind);
                r.timestampMs = ts;
                r.id = "exit_" + ts + "_" + String.format(Locale.US, "%04x", reason & 0xffff);
                r.screen = "上次运行进程异常终止";
                String desc = sanitize(info.getDescription());
                if (desc.length() > 140) desc = desc.substring(0, 140) + "…";
                r.summary =
                        r.kindLabel()
                                + " (status="
                                + info.getStatus()
                                + (desc.isEmpty() ? ")" : ", " + desc + ")");
                String traceSummary = readSanitizedExitTrace(info);
                int configuredEngine = prefs.getInt(Prefs.PLAYER_ENGINE, 0);
                StringBuilder traceBuf = new StringBuilder();
                traceBuf.append("ProcessExitReason: ")
                        .append(reason)
                        .append("\nImportance: ")
                        .append(importance)
                        .append("\nStatus/Signal: ")
                        .append(info.getStatus())
                        .append("\nPSS(KB): ")
                        .append(info.getPss())
                        .append(" / RSS(KB): ")
                        .append(info.getRss())
                        .append("\nConfiguredEngine: ")
                        .append(configuredEngine)
                        .append(" (mpvAvailable=")
                        .append(MpvPlayer.isAvailable())
                        .append(")");
                if (!desc.isEmpty()) {
                    traceBuf.append("\nDescription: ").append(desc);
                }
                if (!traceSummary.isEmpty()) {
                    traceBuf.append("\n--- Native/System Trace (sanitized) ---\n")
                            .append(traceSummary);
                }
                r.stackTrace = traceBuf.toString();
                r.fingerprint =
                        computeFingerprint(
                                kind,
                                "reason_" + reason + "_sig_" + info.getStatus(),
                                r.stackTrace);
                saveReport(filesDir, r);
                existing.add(r);
            }
            if (newestTs > lastSeenTs) {
                prefs.edit().putLong(Prefs.CRASH_LAST_EXIT_TS, newestTs).apply();
            }
        }

        private static String readSanitizedExitTrace(ApplicationExitInfo info) {
            if (info == null || Build.VERSION.SDK_INT < 30) return "";
            try (java.io.InputStream in = info.getTraceInputStream()) {
                if (in == null) return "";
                java.io.ByteArrayOutputStream out = new java.io.ByteArrayOutputStream();
                byte[] buf = new byte[4096];
                int n;
                int limit = 128 * 1024;
                while ((n = in.read(buf)) > 0 && out.size() < limit) {
                    int keep = Math.min(n, limit - out.size());
                    out.write(buf, 0, keep);
                }
                return extractSanitizedNativeTrace(out.toByteArray());
            } catch (Throwable ignored) {
                return "";
            }
        }
    }

    /**
     * Extracts bounded, sanitized diagnostic lines (signal, abort message, shared-library frames,
     * and build-id tokens) from either plain-text ANR/tombstone traces or Android 12+ protobuf
     * native tombstone streams returned by {@code ApplicationExitInfo.getTraceInputStream()}.
     */
    static String extractSanitizedNativeTrace(byte[] rawTrace) {
        if (rawTrace == null || rawTrace.length == 0) return "";
        // Android 12+ ApplicationExitInfo returns binary Tombstone protobuf streams. Try decoding
        // Signal, AbortMessage, Cause, crashing thread (#00..), and active app native threads
        // first—even if long ASCII abort_message/paths push the initial 512-byte sample over 80%
        // printable ASCII.
        String decodedTombstone = parseTombstoneProto(rawTrace);
        if (!decodedTombstone.isEmpty()) {
            return decodedTombstone;
        }
        int printable = 0;
        int sampleLen = Math.min(rawTrace.length, 512);
        for (int i = 0; i < sampleLen; i++) {
            int b = rawTrace[i] & 0xff;
            if (b == '\n' || b == '\r' || b == '\t' || (b >= 32 && b < 127)) printable++;
        }
        StringBuilder out = new StringBuilder();
        if (printable >= sampleLen * 8 / 10) {
            String text = new String(rawTrace, StandardCharsets.UTF_8);
            String[] lines = text.split("\\r?\\n");
            int kept = 0;
            for (String line : lines) {
                String clean = sanitize(line).trim();
                if (clean.isEmpty()) continue;
                out.append(clean).append('\n');
                if (++kept >= 48 || out.length() >= 3500) break;
            }
            return out.toString().trim();
        }
        // Fallback binary trace: extract printable ASCII tokens that identify signal, abort
        // cause, library paths (.so), symbol names, or build IDs while redacting private paths.
        java.util.LinkedHashSet<String> tokens = new java.util.LinkedHashSet<>();
        StringBuilder run = new StringBuilder();
        for (int i = 0; i <= rawTrace.length; i++) {
            int b = i < rawTrace.length ? (rawTrace[i] & 0xff) : 0;
            if (b >= 32 && b < 127) {
                run.append((char) b);
            } else {
                if (run.length() >= 4) {
                    String token = sanitize(run.toString()).trim();
                    if (isUsefulNativeTraceToken(token)) {
                        tokens.add(token);
                        if (tokens.size() >= 64) break;
                    }
                }
                run.setLength(0);
            }
        }
        for (String token : tokens) {
            if (out.length() + token.length() + 1 > 3500) break;
            out.append(token).append('\n');
        }
        return out.toString().trim();
    }

    private static String normalizeNativeFrameForFingerprint(String line) {
        if (line == null) return "";
        String norm = line.replaceAll("0x[0-9a-fA-F]+", "0xADDR");
        norm = norm.replaceAll("\\b(tid|pid)=\\d+", "$1=?");
        norm = norm.replaceAll("/data/app/~~[^/]+/[^/]+/", "/data/app/.../");
        return norm.length() > 180 ? norm.substring(0, 180) : norm;
    }

    private static boolean isAppNativeFrame(String line) {
        if (line == null || line.isEmpty()) return false;
        String lower = line.toLowerCase(Locale.ROOT);
        return lower.contains("marcomovie")
                || lower.contains("libpython")
                || lower.contains("libmarco")
                || lower.contains("libmpv")
                || lower.contains("libplayer")
                || lower.contains("libquickjs")
                || lower.contains("libnode")
                || lower.contains("libjlibtorrent")
                || lower.contains("csp-lib")
                || lower.contains("python311");
    }

    private static final class TombstoneFrame {
        long relPc;
        String functionName = "";
        long functionOffset;
        String fileName = "";
        String buildId = "";
    }

    private static final class TombstoneThread {
        int id;
        String name = "";
        final List<TombstoneFrame> frames = new ArrayList<>();
    }

    private static final class ProtoCursor {
        final byte[] data;
        int pos;
        final int end;

        ProtoCursor(byte[] data, int pos, int end) {
            this.data = data;
            this.pos = pos;
            this.end = end;
        }

        boolean hasMore() {
            return pos < end;
        }

        long readVarint() {
            long result = 0L;
            int shift = 0;
            while (pos < end) {
                int b = data[pos++] & 0xff;
                if (shift >= 64) {
                    throw new IllegalArgumentException("varint overflow");
                }
                result |= ((long) (b & 0x7f)) << shift;
                if ((b & 0x80) == 0) {
                    return result;
                }
                shift += 7;
            }
            throw new IllegalArgumentException("truncated varint");
        }

        int[] readLengthSlice() {
            long rawLen = readVarint();
            if (rawLen < 0 || rawLen > (end - pos)) {
                throw new IllegalArgumentException("invalid length-delimited field");
            }
            int len = (int) rawLen;
            int start = pos;
            pos += len;
            return new int[] {start, start + len};
        }

        String readUtf8String() {
            int[] slice = readLengthSlice();
            return new String(data, slice[0], slice[1] - slice[0], StandardCharsets.UTF_8);
        }

        void skip(int wireType) {
            switch (wireType) {
                case 0:
                    readVarint();
                    break;
                case 1:
                    if (end - pos < 8) throw new IllegalArgumentException("truncated i64");
                    pos += 8;
                    break;
                case 2:
                    readLengthSlice();
                    break;
                case 5:
                    if (end - pos < 4) throw new IllegalArgumentException("truncated i32");
                    pos += 4;
                    break;
                default:
                    throw new IllegalArgumentException("unsupported wire type: " + wireType);
            }
        }
    }

    /**
     * Zero-dependency decoder for Android 12–16 {@code debuggerd} protobuf tombstones
     * (system/core/debuggerd/proto/tombstone.proto). Returns empty string cleanly on non-protobuf
     * or truncated synthetic traces so callers fall back to token scanning.
     */
    static String parseTombstoneProto(byte[] rawTrace) {
        if (rawTrace == null || rawTrace.length < 4) return "";
        try {
            ProtoCursor root = new ProtoCursor(rawTrace, 0, rawTrace.length);
            int crashingTid = 0;
            String sigName = "";
            String sigCode = "";
            boolean hasFaultAddr = false;
            long faultAddr = 0L;
            String abortMessage = "";
            List<String> causes = new ArrayList<>();
            java.util.Map<Integer, TombstoneThread> threads = new java.util.LinkedHashMap<>();

            while (root.hasMore()) {
                long tag = root.readVarint();
                int field = (int) (tag >>> 3);
                int wire = (int) (tag & 0x7L);
                if (field <= 0) return "";
                if (field == 6 && wire == 0) {
                    crashingTid = (int) root.readVarint();
                } else if (field == 10 && wire == 2) {
                    int[] s = root.readLengthSlice();
                    ProtoCursor sc = new ProtoCursor(rawTrace, s[0], s[1]);
                    while (sc.hasMore()) {
                        long st = sc.readVarint();
                        int sf = (int) (st >>> 3);
                        int sw = (int) (st & 0x7L);
                        if (sf == 2 && sw == 2) sigName = sc.readUtf8String();
                        else if (sf == 4 && sw == 2) sigCode = sc.readUtf8String();
                        else if (sf == 7 && sw == 0) hasFaultAddr = sc.readVarint() != 0L;
                        else if (sf == 8 && sw == 0) faultAddr = sc.readVarint();
                        else sc.skip(sw);
                    }
                } else if (field == 14 && wire == 2) {
                    abortMessage = root.readUtf8String();
                } else if (field == 15 && wire == 2) {
                    int[] c = root.readLengthSlice();
                    ProtoCursor cc = new ProtoCursor(rawTrace, c[0], c[1]);
                    while (cc.hasMore()) {
                        long ct = cc.readVarint();
                        int cf = (int) (ct >>> 3);
                        int cw = (int) (ct & 0x7L);
                        if (cf == 1 && cw == 2) {
                            String hr = cc.readUtf8String();
                            if (!hr.isEmpty()) causes.add(hr);
                        } else {
                            cc.skip(cw);
                        }
                    }
                } else if (field == 16 && wire == 2) {
                    int[] me = root.readLengthSlice();
                    ProtoCursor mc = new ProtoCursor(rawTrace, me[0], me[1]);
                    int mapTid = 0;
                    TombstoneThread thr = null;
                    while (mc.hasMore()) {
                        long mt = mc.readVarint();
                        int mf = (int) (mt >>> 3);
                        int mw = (int) (mt & 0x7L);
                        if (mf == 1 && mw == 0) {
                            mapTid = (int) mc.readVarint();
                        } else if (mf == 2 && mw == 2) {
                            int[] ts = mc.readLengthSlice();
                            thr = parseTombstoneThread(rawTrace, ts[0], ts[1]);
                        } else {
                            mc.skip(mw);
                        }
                    }
                    if (thr != null) {
                        if (thr.id == 0 && mapTid != 0) thr.id = mapTid;
                        int key = mapTid != 0 ? mapTid : thr.id;
                        if (threads.size() < 256 || key == crashingTid) {
                            threads.put(key, thr);
                        }
                    }
                } else {
                    root.skip(wire);
                }
            }

            boolean hasValidFrame = false;
            for (TombstoneThread t : threads.values()) {
                for (TombstoneFrame f : t.frames) {
                    if (!f.fileName.isEmpty() || !f.functionName.isEmpty()) {
                        hasValidFrame = true;
                        break;
                    }
                }
                if (hasValidFrame) break;
            }
            if (!hasValidFrame
                    && !(!sigName.isEmpty() && (!causes.isEmpty() || !abortMessage.isEmpty()))) {
                return "";
            }
            TombstoneThread crashingThread = crashingTid != 0 ? threads.get(crashingTid) : null;
            StringBuilder out = new StringBuilder();
            if (!sigName.isEmpty()) {
                out.append("Signal: ").append(sanitize(sigName));
                if (!sigCode.isEmpty()) {
                    out.append(" (").append(sanitize(sigCode)).append(')');
                }
                if (hasFaultAddr) {
                    out.append(" fault=0x").append(Long.toHexString(faultAddr));
                }
                out.append('\n');
            }
            if (!abortMessage.isEmpty()) {
                String cleanAbort = sanitize(abortMessage).replace('\n', ' ').trim();
                if (cleanAbort.length() > 600) {
                    cleanAbort = cleanAbort.substring(0, 600) + "...";
                }
                out.append("AbortMessage: ").append(cleanAbort).append('\n');
            }
            for (String cause : causes) {
                String cleanCause = sanitize(cause).replace('\n', ' ').trim();
                if (cleanCause.length() > 240) cleanCause = cleanCause.substring(0, 240) + "...";
                if (!cleanCause.isEmpty()) {
                    out.append("Cause: ").append(cleanCause).append('\n');
                }
            }
            if (crashingThread != null) {
                appendFormattedThread(out, "CrashingThread", crashingThread, 24);
            }
            int extraShown = 0;
            for (TombstoneThread t : threads.values()) {
                if (t == crashingThread || t.frames.isEmpty()) continue;
                boolean relevant = isAppNativeFrame(t.name);
                if (!relevant) {
                    for (TombstoneFrame f : t.frames) {
                        if (isAppNativeFrame(f.fileName) || isAppNativeFrame(f.functionName)) {
                            relevant = true;
                            break;
                        }
                    }
                }
                if (relevant) {
                    appendFormattedThread(out, "Thread", t, 6);
                    if (++extraShown >= 3 || out.length() >= 3200) break;
                }
            }
            String result = out.toString().trim();
            return result.length() > 3500 ? result.substring(0, 3500) : result;
        } catch (IllegalArgumentException | IndexOutOfBoundsException invalidProto) {
            return "";
        }
    }

    private static TombstoneThread parseTombstoneThread(byte[] data, int start, int end) {
        TombstoneThread thr = new TombstoneThread();
        ProtoCursor c = new ProtoCursor(data, start, end);
        while (c.hasMore()) {
            long tag = c.readVarint();
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 0x7L);
            if (field == 1 && wire == 0) {
                thr.id = (int) c.readVarint();
            } else if (field == 2 && wire == 2) {
                thr.name = c.readUtf8String();
            } else if (field == 4 && wire == 2) {
                int[] fs = c.readLengthSlice();
                if (thr.frames.size() < 32) {
                    thr.frames.add(parseTombstoneFrame(data, fs[0], fs[1]));
                }
            } else {
                c.skip(wire);
            }
        }
        return thr;
    }

    private static TombstoneFrame parseTombstoneFrame(byte[] data, int start, int end) {
        TombstoneFrame f = new TombstoneFrame();
        ProtoCursor c = new ProtoCursor(data, start, end);
        while (c.hasMore()) {
            long tag = c.readVarint();
            int field = (int) (tag >>> 3);
            int wire = (int) (tag & 0x7L);
            if (field == 1 && wire == 0) f.relPc = c.readVarint();
            else if (field == 4 && wire == 2) f.functionName = c.readUtf8String();
            else if (field == 5 && wire == 0) f.functionOffset = c.readVarint();
            else if (field == 6 && wire == 2) f.fileName = c.readUtf8String();
            else if (field == 8 && wire == 2) f.buildId = c.readUtf8String();
            else c.skip(wire);
        }
        return f;
    }

    private static void appendFormattedThread(
            StringBuilder out, String label, TombstoneThread t, int maxFrames) {
        if (out.length() >= 3400) return;
        out.append(label)
                .append(": tid=")
                .append(t.id)
                .append(" (")
                .append(sanitize(t.name))
                .append(")\n");
        int limit = Math.min(maxFrames, t.frames.size());
        for (int i = 0; i < limit; i++) {
            TombstoneFrame f = t.frames.get(i);
            StringBuilder line = new StringBuilder();
            line.append(String.format(Locale.US, "  #%02d pc 0x%x ", i, f.relPc));
            line.append(f.fileName.isEmpty() ? "<anonymous>" : sanitize(f.fileName));
            if (!f.functionName.isEmpty()) {
                line.append(" (").append(sanitize(f.functionName));
                if (f.functionOffset > 0L) {
                    line.append('+').append(f.functionOffset);
                }
                line.append(')');
            }
            if (!f.buildId.isEmpty()) {
                line.append(" [BuildId: ").append(sanitize(f.buildId)).append(']');
            }
            if (out.length() + line.length() + 1 > 3500) break;
            out.append(line).append('\n');
        }
    }

    private static boolean isUsefulNativeTraceToken(String token) {
        if (token == null || token.length() < 4 || token.length() > 240) return false;
        String lower = token.toLowerCase(Locale.ROOT);
        if (lower.contains(".so")
                || lower.contains("libmpv")
                || lower.contains("libplayer")
                || lower.contains("libplacebo")
                || lower.contains("libnode")
                || lower.contains("libpython")
                || lower.contains("libquickjs")
                || lower.contains("libav")
                || lower.contains("libc.so")
                || lower.contains("sigabrt")
                || lower.contains("sigsegv")
                || lower.contains("abort")
                || lower.contains("fatal")
                || lower.contains("fortify")
                || lower.contains("pthread")
                || lower.contains("mpv_")
                || lower.contains("java_dev_jdtech")
                || lower.contains("buildid")
                || lower.contains("build_id")) {
            return true;
        }
        return token.matches("[0-9a-fA-F]{32,64}");
    }

    static synchronized void saveReport(File filesDir, CrashReport report) {
        if (filesDir == null || report == null) return;
        File dir = reportDir(filesDir);
        if (!dir.exists() && !dir.mkdirs()) return;
        try {
            byte[] data = encodeBoundedJson(report);
            File target = new File(dir, sanitizeFileName(report.id) + ".json");
            File tmp = new File(dir, target.getName() + ".tmp");
            try (FileOutputStream out = new FileOutputStream(tmp)) {
                out.write(data);
                out.flush();
            }
            if (!tmp.renameTo(target)) {
                // Fallback direct overwrite on filesystems where rename over existing fails.
                try (FileOutputStream out = new FileOutputStream(target)) {
                    out.write(data);
                    out.flush();
                }
                tmp.delete();
            }
            pruneReports(filesDir, System.currentTimeMillis());
        } catch (Exception ignored) {
        }
    }

    private static byte[] encodeBoundedJson(CrashReport report) throws Exception {
        byte[] raw = report.toJson().toString().getBytes(StandardCharsets.UTF_8);
        if (raw.length <= MAX_REPORT_BYTES) return raw;
        if (report.recentLogs != null && report.recentLogs.length() > 2048) {
            report.recentLogs = report.recentLogs.substring(report.recentLogs.length() - 2048);
            raw = report.toJson().toString().getBytes(StandardCharsets.UTF_8);
        }
        if (raw.length > MAX_REPORT_BYTES
                && report.stackTrace != null
                && report.stackTrace.length() > 4096) {
            report.stackTrace =
                    report.stackTrace.substring(0, 4096) + "\n... [truncated to 60KB budget]";
            raw = report.toJson().toString().getBytes(StandardCharsets.UTF_8);
        }
        return raw;
    }

    private static File reportFileForId(File filesDir, String id) {
        return new File(reportDir(filesDir), sanitizeFileName(id) + ".json");
    }

    private static CrashReport readReportFile(File f) {
        if (f == null || !f.isFile()) return null;
        try {
            byte[] bytes = readAllBytes(f, MAX_REPORT_BYTES + 4096);
            JSONObject obj = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
            return CrashReport.fromJson(obj);
        } catch (Exception ignored) {
            return null;
        }
    }

    static synchronized List<CrashReport> loadReports(File filesDir) {
        List<CrashReport> list = new ArrayList<>();
        if (filesDir == null) return list;
        pruneReports(filesDir, System.currentTimeMillis());
        File dir = reportDir(filesDir);
        File[] files = dir.listFiles();
        if (files == null) return list;
        for (File f : files) {
            if (!f.isFile() || !f.getName().endsWith(".json")) continue;
            try {
                byte[] bytes = readAllBytes(f, MAX_REPORT_BYTES + 4096);
                JSONObject obj = new JSONObject(new String(bytes, StandardCharsets.UTF_8));
                CrashReport r = CrashReport.fromJson(obj);
                if (r != null) {
                    if (isConfirmedBackgroundLowMemoryReport(r)) {
                        f.delete();
                        continue;
                    }
                    list.add(r);
                }
            } catch (Exception ignored) {
                f.delete();
            }
        }
        Collections.sort(list, (a, b) -> Long.compare(b.timestampMs, a.timestampMs));
        return list;
    }

    static List<CrashReport> loadUnsubmittedReports(File filesDir) {
        List<CrashReport> all = loadReports(filesDir);
        List<CrashReport> out = new ArrayList<>();
        for (CrashReport r : all) {
            if (!r.submitted) out.add(r);
        }
        return out;
    }

    static List<CrashReport> loadPromptableReports(File filesDir, long nowMs) {
        List<CrashReport> all = loadReports(filesDir);
        List<CrashReport> out = new ArrayList<>();
        for (CrashReport r : all) {
            if (isPromptEligible(r, nowMs)) out.add(r);
        }
        return out;
    }

    /**
     * Marks reports as already surfaced in a startup prompt using atomic read-modify-write under
     * lock. Skips reports already deleted on disk and preserves all other fields (such as {@code
     * submitted} or {@code dismissed}).
     */
    static synchronized void markPrompted(File filesDir, List<CrashReport> reports) {
        if (filesDir == null || reports == null) return;
        for (CrashReport r : reports) {
            if (r == null || r.id.isEmpty() || KIND_DIAGNOSTIC.equals(r.kind)) continue;
            File target = reportFileForId(filesDir, r.id);
            if (!target.isFile()) continue;
            CrashReport disk = readReportFile(target);
            if (disk == null) continue;
            if (!disk.prompted) {
                disk.prompted = true;
                saveReport(filesDir, disk);
            }
            r.prompted = true;
        }
    }

    /**
     * Marks reports as user-dismissed using atomic read-modify-write under lock. Never resurrects
     * deleted/cleared files and never clobbers newer {@code submitted} / issue fields written by
     * concurrent submissions.
     */
    static synchronized void markDismissed(File filesDir, List<CrashReport> reports) {
        if (filesDir == null || reports == null) return;
        for (CrashReport r : reports) {
            if (r == null || r.id.isEmpty() || KIND_DIAGNOSTIC.equals(r.kind)) continue;
            File target = reportFileForId(filesDir, r.id);
            if (!target.isFile()) continue;
            CrashReport disk = readReportFile(target);
            if (disk == null) continue;
            if (!disk.dismissed || !disk.prompted) {
                disk.dismissed = true;
                disk.prompted = true;
                saveReport(filesDir, disk);
            }
            r.dismissed = true;
            r.prompted = true;
        }
    }

    static synchronized void markSubmitted(
            File filesDir, List<CrashReport> reports, int issueNumber, String issueUrl) {
        if (filesDir == null || reports == null) return;
        for (CrashReport r : reports) {
            if (r == null || r.id.isEmpty() || KIND_DIAGNOSTIC.equals(r.kind)) continue;
            File target = reportFileForId(filesDir, r.id);
            if (!target.isFile()) continue;
            CrashReport disk = readReportFile(target);
            if (disk == null) continue;
            disk.submitted = true;
            disk.prompted = true;
            disk.submittedIssueNumber = issueNumber;
            disk.submittedIssueUrl = issueUrl == null ? "" : issueUrl;
            saveReport(filesDir, disk);
            r.submitted = true;
            r.prompted = true;
            r.submittedIssueNumber = issueNumber;
            r.submittedIssueUrl = disk.submittedIssueUrl;
        }
    }

    static synchronized void clearAll(File filesDir) {
        if (filesDir == null) return;
        File dir = reportDir(filesDir);
        File[] files = dir.listFiles();
        if (files == null) return;
        for (File f : files) {
            f.delete();
        }
    }

    static synchronized void pruneReports(File filesDir, long nowMs) {
        File dir = reportDir(filesDir);
        File[] files = dir.listFiles();
        if (files == null || files.length == 0) return;
        List<File> valid = new ArrayList<>();
        for (File f : files) {
            if (!f.isFile() || !f.getName().endsWith(".json")) {
                f.delete();
                continue;
            }
            if (nowMs - f.lastModified() > MAX_AGE_MS && f.lastModified() > 0) {
                f.delete();
                continue;
            }
            valid.add(f);
        }
        if (valid.size() <= MAX_REPORTS) return;
        Collections.sort(valid, (a, b) -> Long.compare(b.lastModified(), a.lastModified()));
        for (int i = MAX_REPORTS; i < valid.size(); i++) {
            valid.get(i).delete();
        }
    }

    static String formatIssueTitle(List<CrashReport> reports) {
        if (reports == null || reports.isEmpty()) {
            return "[Crash] MarcoMovie 异常反馈";
        }
        CrashReport first = reports.get(0);
        String ed = "android-mobile".equals(first.edition) ? "Mobile" : "TV";
        String ver = first.appVersion.isEmpty() ? "unknown" : first.appVersion;
        String sum =
                first.summary == null || first.summary.isEmpty()
                        ? first.kindLabel()
                        : first.summary;
        if (sum.length() > 72) sum = sum.substring(0, 72) + "…";
        String suffix = reports.size() > 1 ? " (+" + (reports.size() - 1) + "条)" : "";
        return "[Crash][" + ed + " " + ver + "] " + sum + suffix;
    }

    static String formatIssueMarkdown(List<CrashReport> reports) {
        if (reports == null || reports.isEmpty()) return "";
        CrashReport primary = reports.get(0);
        StringBuilder sb = new StringBuilder(4096);
        sb.append("<!-- crash-fingerprint: ").append(primary.fingerprint).append(" -->\n");
        sb.append("### 设备与版本信息\n");
        sb.append("| 字段 | 值 |\n| --- | --- |\n");
        sb.append("| 应用版本 | `")
                .append(primary.appVersion)
                .append("` (code ")
                .append(primary.appVersionCode)
                .append(", ")
                .append(primary.edition)
                .append(") |\n");
        sb.append("| 设备型号 | `")
                .append(primary.manufacturer)
                .append(' ')
                .append(primary.deviceModel)
                .append("` (board=`")
                .append(primary.board)
                .append("`, hw=`")
                .append(primary.hardware)
                .append("`, abi=`")
                .append(primary.abi)
                .append("`) |\n");
        sb.append("| 系统版本 | Android ")
                .append(primary.androidRelease)
                .append(" (API ")
                .append(primary.sdkInt)
                .append(") · 堆内存上限 ")
                .append(primary.memoryClassMb)
                .append(" MB |\n");
        if (!primary.playbackSnapshot.isEmpty()) {
            sb.append("| 播放状态 | `").append(sanitize(primary.playbackSnapshot)).append("` |\n");
        }
        sb.append("| 崩溃指纹 | `").append(primary.fingerprint).append("` |\n\n");

        for (int i = 0; i < reports.size(); i++) {
            CrashReport r = reports.get(i);
            sb.append("### 记录 #")
                    .append(i + 1)
                    .append(" · ")
                    .append(r.displayTime())
                    .append(" · ")
                    .append(r.kindLabel())
                    .append("\n");
            sb.append("- **页面**：").append(r.screen).append('\n');
            sb.append("- **摘要**：").append(sanitize(r.summary)).append("\n\n");
            if (!r.stackTrace.isEmpty()) {
                sb.append("<details>\n<summary>异常堆栈 / 进程退出信息（已脱敏）</summary>\n\n```text\n")
                        .append(sanitize(r.stackTrace))
                        .append("\n```\n</details>\n\n");
            }
            if (!r.recentLogs.isEmpty()) {
                sb.append("<details>\n<summary>最近运行日志（已脱敏）</summary>\n\n```text\n")
                        .append(sanitize(r.recentLogs))
                        .append("\n```\n</details>\n\n");
            }
        }
        sb.append("_由 Marco Movie 客户端脱敏生成（不含片源链接、网盘凭证与个人隐私数据）。_\n");
        return sb.toString();
    }

    /**
     * Builds a pre-filled GitHub New Issue URL within browser URL length limits so users on mobile
     * can file a GitHub Issue with one tap when the automatic relay is unreachable.
     */
    static String buildGithubNewIssueUrl(List<CrashReport> reports) {
        String title = formatIssueTitle(reports);
        String body = formatIssueMarkdown(reports);
        if (body.length() > MAX_GITHUB_URL_BODY_CHARS) {
            body =
                    body.substring(0, MAX_GITHUB_URL_BODY_CHARS)
                            + "\n\n...(完整日志已截断，请点击页面「一键复制完整日志」粘贴补充)";
        }
        try {
            return GITHUB_ISSUES_NEW_URL
                    + "?labels="
                    + URLEncoder.encode("bug,crash-report", "UTF-8")
                    + "&title="
                    + URLEncoder.encode(title, "UTF-8")
                    + "&body="
                    + URLEncoder.encode(body, "UTF-8");
        } catch (Exception e) {
            return GITHUB_ISSUES_NEW_URL;
        }
    }

    private static String sanitizeFileName(String raw) {
        if (raw == null || raw.isEmpty()) return "crash_" + System.currentTimeMillis();
        return raw.replaceAll("[^A-Za-z0-9_.-]", "_");
    }

    private static String safeStr(String s) {
        return s == null ? "" : s.trim();
    }

    private static byte[] readAllBytes(File file, int maxBytes) throws IOException {
        try (FileInputStream in = new FileInputStream(file);
                ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buf = new byte[4096];
            int n;
            int total = 0;
            while ((n = in.read(buf)) != -1) {
                total += n;
                if (total > maxBytes) throw new IOException("Crash report exceeds size limit");
                out.write(buf, 0, n);
            }
            return out.toByteArray();
        }
    }

    static List<String> buildIssueLabels(CrashReport primary) {
        String edition =
                primary != null && "android-mobile".equals(primary.edition)
                        ? "android-mobile"
                        : "android-tv";
        return Arrays.asList("bug", "crash-report", edition);
    }
}
