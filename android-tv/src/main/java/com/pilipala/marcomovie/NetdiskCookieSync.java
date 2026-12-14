package com.pilipala.marcomovie;

import android.content.Context;
import android.content.DialogInterface;
import android.content.SharedPreferences;
import android.os.Environment;

import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Cross-source netdisk credential vault & synchronizer for Android TV.
 *
 * <p>Only after the user confirms sharing, harvests cookies/refresh tokens from spider storage
 * (loose {@code TV/}
 * text files, unified JSON files such as {@code tokenm.json}/{@code pan_config.json}/{@code
 * wex.json}/{@code config.json}, and spider-owned {@code SharedPreferences}), persists them into a
 * global vault ({@code marco_netdisk_vault}), and mirrors them across every added source, spider
 * storage flavor, QuickJS per-site storage, and in-memory {@link Cms.Site#ext} JSON payloads so
 * users can deliberately share one login across sources. Startup and source initialization must
 * not call this synchronizer: two sources may intentionally use different accounts.
 */
final class NetdiskCookieSync {
    static final String VAULT_PREF_NAME = "marco_netdisk_vault";
    private static final String KEY_CRED_PREFIX = "cred_";
    private static final String KEY_TS_PREFIX = "ts_";

    static final String[] SUPPORTED_DRIVES = {
        "quark", "uc", "ali", "baidu", "115", "pikpak", "thunder", "189", "139", "123", "bili"
    };

    private static final String[] UNIFIED_JSON_NAMES = {
        "tokenm.json",
        "pan_config.json",
        "config.json",
        "token.json",
        "cookie.json",
        "cookies.json",
        "drive.json",
        "wex.json",
        "wex_config.json",
        "local_config.json"
    };

    // File mirroring and purging run only on workers. Never take this lock for a UI save.
    private static final Object SYNC_LOCK = new Object();
    // Serializes short read/modify/apply vault transactions, without filesystem or engine calls.
    private static final Object VAULT_LOCK = new Object();
    private static final String KEY_MIRROR_PREFIX = "mirror_hash_";

    private static final class SyncSummary {
        final int driveCount;
        final boolean accountChanged;

        SyncSummary(int driveCount) {
            this(driveCount, false);
        }

        SyncSummary(int driveCount, boolean accountChanged) {
            this.driveCount = driveCount;
            this.accountChanged = accountChanged;
        }
    }

    private NetdiskCookieSync() {}

    static boolean isValidCredentialForDrive(String driveKey, String raw) {
        if (raw == null) return false;
        String s = raw.trim();
        if (s.length() < 8) return false;
        String lower = s.toLowerCase(Locale.ROOT);
        if ("null".equals(lower)
                || "undefined".equals(lower)
                || "{}".equals(s)
                || "[]".equals(s)
                || "none".equals(lower)
                || "<none>".equals(lower)) {
            return false;
        }
        if (lower.startsWith("http://") || lower.startsWith("https://")) {
            return false;
        }
        if (lower.contains("<html")
                || lower.contains("<!doctype")
                || lower.contains("404 not found")
                || lower.contains("502 bad gateway")
                || lower.contains("nginx/")
                || lower.startsWith("basic <html")) {
            return false;
        }
        if (s.startsWith("./") || s.startsWith("/")) {
            return false;
        }
        if (s.contains("未登录") || s.contains("未绑定") || s.contains("请扫码")) {
            return false;
        }
        if ("ali".equalsIgnoreCase(driveKey)) {
            return s.length() >= 16;
        }
        return s.length() >= 10;
    }

    private static String normalizeCredentialValue(String driveKey, String raw) {
        if (raw == null) return "";
        String s = raw.trim();
        if ("ali".equalsIgnoreCase(driveKey) && s.startsWith("{") && s.endsWith("}")) {
            try {
                JSONObject obj = new JSONObject(s);
                for (String k :
                        new String[] {
                            "refresh_token", "ali_token", "aliToken", "token", "refreshToken"
                        }) {
                    String inner = obj.optString(k, "").trim();
                    if (isValidCredentialForDrive("ali", inner)) {
                        return inner;
                    }
                }
            } catch (Throwable ignored) {
            }
        }
        return isValidCredentialForDrive(driveKey, s) ? s : "";
    }

    /** Read only the provider selected in the active QR flow. A rewritten file with unchanged
     * login data is not evidence of a new login. Keep fingerprints for the baseline, never log them. */
    static Map<String, String> qrLoginRecords(Context ctx, String drive, boolean verifiedPanStore) {
        Map<String, String> records = new LinkedHashMap<>();
        if (ctx == null
                || drive == null
                || !java.util.Arrays.asList(SUPPORTED_DRIVES).contains(drive)) {
            return records;
        }
        // General TV/PG caches may be updated by any source during this QR session.
        // They are eligible only for the separately confirmed cross-source sync.
        // The Pan QR helper stores these providers as user.cookie or user.cookies, while its
        // playback init consumes a flat cookie header via the source's approved file URL.
        if (verifiedPanStore) addQrLogin(records, drive, panQrCookie(drive));
        return records;
    }

    static String panQrCookie(String drive) {
        if (!("quark".equals(drive) || "uc".equals(drive) || "baidu".equals(drive))) return "";
        try {
            File file =
                    new File(
                            new File(Environment.getExternalStorageDirectory(), "DuoDuo"),
                            "." + drive);
            if (!file.isFile() || file.length() > 64 * 1024) return "";
            JSONObject user = new JSONObject(readTextFile(file, 64 * 1024)).getJSONObject("user");
            String cookie = user.optString("cookie", "");
            if ("baidu".equals(drive) && !acceptsPanLogin(drive, cookie)) {
                JSONObject fields = user.optJSONObject("cookies");
                if (fields == null) return "";
                java.util.List<String> names = new ArrayList<>();
                for (Iterator<String> it = fields.keys(); it.hasNext(); ) names.add(it.next());
                java.util.Collections.sort(names);
                StringBuilder header = new StringBuilder();
                for (String key : names) {
                    Object value = fields.opt(key);
                    if (!(value instanceof String)
                            || ((String) value).isEmpty()
                            || !key.matches("[A-Za-z0-9_-]+")
                            || ((String) value).matches("(?s).*[;\\r\\n].*")) continue;
                    if (header.length() > 0) header.append("; ");
                    header.append(key).append('=').append(value);
                }
                cookie = header.toString();
            }
            return acceptsPanLogin(drive, cookie) ? cookie : "";
        } catch (Exception unavailable) {
            return "";
        }
    }

    private static void addQrLogin(Map<String, String> records, String drive, String raw) {
        String value = normalizeCredentialValue(drive, raw);
        if (!value.isEmpty() && !isCredentialPointer(value)) records.put(sha256(value), value);
    }

    static String newQrLogin(java.util.Set<String> before, Map<String, String> current) {
        String changed = "";
        for (Map.Entry<String, String> entry : current.entrySet()) {
            if (before.contains(entry.getKey())) continue;
            if (!changed.isEmpty()) return ""; // Multiple distinct accounts are ambiguous.
            changed = entry.getValue();
        }
        return changed;
    }

    static boolean hasVaultCredential(Context ctx, String driveKey) {
        if (ctx == null || driveKey == null || driveKey.trim().isEmpty()) return false;
        try {
            SharedPreferences sp =
                    ctx.getApplicationContext()
                            .getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE);
            String val =
                    sp.getString(KEY_CRED_PREFIX + driveKey.trim().toLowerCase(Locale.ROOT), "");
            return isValidCredentialForDrive(driveKey, val);
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static long nextRevision(SharedPreferences prefs, String drive) {
        return Math.max(System.currentTimeMillis(), prefs.getLong(KEY_TS_PREFIX + drive, 0L) + 1L);
    }

    private static void revokeDriveGrants(
            SharedPreferences prefs, SharedPreferences.Editor edit, String drive) {
        for (Map.Entry<String, ?> entry : prefs.getAll().entrySet()) {
            if (!entry.getKey().startsWith("share_") || !(entry.getValue() instanceof String))
                continue;
            try {
                JSONObject grant = new JSONObject((String) entry.getValue());
                if (grant.remove(drive) == null) continue;
                if (grant.length() == 0) edit.remove(entry.getKey());
                else edit.putString(entry.getKey(), grant.toString());
            } catch (Exception invalid) {
                edit.remove(entry.getKey());
            }
        }
    }

    static String clearDriveFromVault(Context ctx, String drive) {
        SharedPreferences prefs = ctx.getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE);
        synchronized (VAULT_LOCK) {
            String outgoing = prefs.getString(KEY_CRED_PREFIX + drive, "");
            SharedPreferences.Editor edit =
                    prefs.edit()
                            .remove(KEY_CRED_PREFIX + drive)
                            .putLong(KEY_TS_PREFIX + drive, nextRevision(prefs, drive));
            revokeDriveGrants(prefs, edit, drive);
            edit.apply();
            return outgoing;
        }
    }

    static Map<String, String> readVaultMap(Context ctx) {
        Map<String, String> out = new LinkedHashMap<>();
        if (ctx == null) return out;
        try {
            SharedPreferences sp =
                    ctx.getApplicationContext()
                            .getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE);
            Map<String, ?> snapshot = sp.getAll();
            for (String drive : SUPPORTED_DRIVES) {
                Object raw = snapshot.get(KEY_CRED_PREFIX + drive);
                String v = raw instanceof String ? (String) raw : "";
                if (isValidCredentialForDrive(drive, v)) {
                    out.put(drive, v.trim());
                }
            }
        } catch (Throwable ignored) {
        }
        return out;
    }

    /** Exact filename -> drive mapping for standalone spider cookie/token files. */
    private static String[] exactFilesForDrive(String driveKey) {
        switch (driveKey) {
            case "quark":
                return new String[] {
                    "quark.txt",
                    ".quark",
                    "quark_cookie.txt",
                    "quark_cookie",
                    "quarkck.txt",
                    "quark_token.txt"
                };
            case "uc":
                return new String[] {
                    "uc.txt",
                    ".uc",
                    "uc_cookie.txt",
                    "uc_cookie",
                    "uc_token.txt",
                    "ucck.txt",
                    "ucpan.txt"
                };
            case "ali":
                return new String[] {
                    "ali.txt",
                    ".ali",
                    "aliyundrive.txt",
                    "ali_token.txt",
                    "token.txt",
                    "alipan.txt",
                    "alitoken.txt"
                };
            case "baidu":
                return new String[] {
                    "baidu.txt",
                    ".baidu",
                    "bd_cookie.txt",
                    "baidu_cookie.txt",
                    "baiduck.txt",
                    "baidupan.txt"
                };
            case "115":
                return new String[] {
                    "115.txt", ".115", "115_cookie.txt", "pan115.txt", "cookie115.txt"
                };
            case "pikpak":
                return new String[] {
                    "pikpak.txt",
                    ".pikpak",
                    "pikpak_cookie.txt",
                    "pikpak_token.txt",
                    "guangya.txt",
                    "guangya_cookie.txt"
                };
            case "189":
                return new String[] {
                    "189.txt", "tianyi.txt", "cloud189.txt", "189_cookie.txt", "ty.txt"
                };
            case "139":
                return new String[] {
                    "139.txt", "ydyun.txt", "yun139.txt", "139_cookie.txt", "yd.txt"
                };
            case "123":
                return new String[] {"123.txt", "pan123.txt", "123_cookie.txt", "123_token.txt"};
            case "thunder":
                return new String[] {
                    "thunder.txt", "thunder_cookie.txt", "xunlei.txt", "xl.txt", "xunlei_cookie.txt"
                };
            case "bili":
                return new String[] {"bili.txt", "bili_cookie.txt", "bilibili.txt"};
            default:
                return new String[0];
        }
    }

    /** Canonical files written when mirroring a logged-in drive outward to spiders. */
    private static String[] writeTargetsForDrive(String driveKey) {
        switch (driveKey) {
            case "quark":
                return new String[] {"quark.txt", "quark_cookie.txt", ".quark"};
            case "uc":
                return new String[] {"uc.txt", "uc_cookie.txt", ".uc"};
            case "ali":
                return new String[] {"ali.txt", "ali_token.txt", "aliyundrive.txt", "token.txt"};
            case "baidu":
                return new String[] {"baidu.txt", "bd_cookie.txt", ".baidu"};
            case "115":
                return new String[] {"115.txt", "115_cookie.txt", ".115"};
            case "pikpak":
                return new String[] {"pikpak.txt", "guangya.txt", ".pikpak"};
            case "189":
                return new String[] {"189.txt", "tianyi.txt"};
            case "139":
                return new String[] {"139.txt", "ydyun.txt"};
            case "123":
                return new String[] {"123.txt", "pan123.txt"};
            case "thunder":
                return new String[] {"thunder.txt", "xunlei.txt"};
            case "bili":
                return new String[] {"bili.txt", "bili_cookie.txt"};
            default:
                return new String[0];
        }
    }

    private static String[] canonicalJsonKeysForDrive(String driveKey) {
        switch (driveKey) {
            case "quark":
                return new String[] {"quark_cookie", "quarkCookie", "quark"};
            case "uc":
                return new String[] {"uc_cookie", "ucCookie", "uc_token", "uc"};
            case "ali":
                return new String[] {"ali_token", "aliToken", "refresh_token", "token", "ali"};
            case "baidu":
                return new String[] {"baidu_cookie", "baiduCookie", "bd_cookie", "bduss"};
            case "115":
                return new String[] {"115_cookie", "cookie_115", "pan115_cookie"};
            case "pikpak":
                return new String[] {
                    "pikpak_cookie", "pikpak_token", "pikpak", "guangya_cookie", "guangya"
                };
            case "189":
                return new String[] {"189_cookie", "ty_auth", "tianyi_cookie"};
            case "139":
                return new String[] {"139_cookie", "yd_auth", "ydyun_cookie"};
            case "123":
                return new String[] {"123_cookie", "pan123_cookie"};
            case "thunder":
                return new String[] {"thunder_cookie", "xunlei_cookie"};
            case "bili":
                return new String[] {"bili_cookie", "biliCookie"};
            default:
                return new String[0];
        }
    }

    private static String driveForJsonOrPrefKey(String rawKey) {
        if (rawKey == null) return null;
        String k = rawKey.trim().toLowerCase(Locale.ROOT);
        if (k.isEmpty()) return null;
        if (k.contains("quark") || k.contains("kuake") || k.contains("夸克") || k.contains("夸父"))
            return "quark";
        if (k.equals("uc")
                || k.startsWith("uc_")
                || k.startsWith("uc\n")
                || k.contains("uccookie")
                || k.contains("ucpan")
                || k.contains("优汐")
                || k.contains("优视网盘")) return "uc";
        if (k.contains("pikpak") || k.contains("guangya") || k.contains("光鸭") || k.contains("光雅"))
            return "pikpak";
        if (k.contains("阿里")
                || k.contains("阿狸")
                || k.contains("ali_token")
                || k.contains("alitoken")
                || k.contains("alipan")
                || k.contains("aliyun")
                || k.equals("refresh_token")
                || k.equals("ali")
                || k.startsWith("ali\n")
                || k.equals("token")) return "ali";
        if (k.contains("百度")
                || k.contains("baidu")
                || k.contains("bd_cookie")
                || k.contains("bduss")) return "baidu";
        if (k.contains("115") || k.contains("pan115")) return "115";
        if (k.contains("天翼") || k.contains("189") || k.contains("tianyi") || k.equals("ty_auth"))
            return "189";
        if (k.contains("移动云")
                || k.contains("139")
                || k.contains("ydyun")
                || k.contains("yun139")
                || k.equals("yd_auth")) return "139";
        if (k.contains("123") || k.contains("pan123")) return "123";
        if (k.contains("迅雷") || k.contains("thunder") || k.contains("xunlei")) return "thunder";
        if (k.contains("bili")) return "bili";
        return null;
    }

    private static boolean isCredentialLikeKey(String rawKey) {
        if (rawKey == null) return false;
        String k = rawKey.trim().toLowerCase(Locale.ROOT);
        return k.contains("cookie")
                || k.contains("token")
                || k.contains("auth")
                || k.endsWith("ck")
                || k.equals("bduss")
                || k.equals("quark")
                || k.equals("uc")
                || k.equals("ali")
                || k.equals("pikpak")
                || k.equals("guangya")
                || k.equals("baidu")
                || k.equals("115")
                || k.equals("189")
                || k.equals("139")
                || k.equals("123")
                || k.equals("thunder")
                || k.equals("bili");
    }

    /** Harvests newest valid credentials per drive from all loose files, JSONs & XML prefs. */
    static Map<String, String> harvestDirectorySet(List<File> searchDirs, List<File> prefXmlFiles) {
        return harvestDirectorySet(searchDirs, prefXmlFiles, new LinkedHashMap<>());
    }

    private static Map<String, String> harvestDirectorySet(
            List<File> searchDirs, List<File> prefXmlFiles, Map<String, Long> bestMtime) {
        Map<String, String> best = new LinkedHashMap<>();

        if (searchDirs != null) {
            for (File dir : searchDirs) {
                if (dir == null || !dir.isDirectory()) continue;
                sanitizeAndHarvestPgFiles(dir, best, bestMtime);
                for (String drive : SUPPORTED_DRIVES) {
                    for (String name : exactFilesForDrive(drive)) {
                        File f = new File(dir, name);
                        if (!f.isFile() || f.length() < 8 || f.length() > 64 * 1024) continue;
                        String raw = readTextFile(f, 64 * 1024);
                        String val = normalizeCredentialValue(drive, raw);
                        if (!val.isEmpty()) {
                            considerCandidate(best, bestMtime, drive, val, f.lastModified());
                        }
                    }
                }
                for (String jsonName : UNIFIED_JSON_NAMES) {
                    File jf = new File(dir, jsonName);
                    if (!jf.isFile() || jf.length() < 12 || jf.length() > 512 * 1024) continue;
                    String text = readTextFile(jf, 512 * 1024);
                    harvestFromJsonText(text, jf.lastModified(), best, bestMtime);
                }
            }
        }
        if (prefXmlFiles != null) {
            for (File xf : prefXmlFiles) {
                if (xf == null || !xf.isFile() || !xf.getName().endsWith(".xml")) continue;
                if (isExcludedAppPrefName(xf.getName())) continue;
                if (xf.length() < 32 || xf.length() > 256 * 1024) continue;
                String xml = readTextFile(xf, 256 * 1024);
                harvestFromXmlPrefs(xml, xf.lastModified(), best, bestMtime);
            }
        }
        if (!best.isEmpty()) {
            // already populated
        }
        return best;
    }

    private static final String[] PG_CACHE_FILES = {
        ".quark_user.pg",
        ".uc_user.pg",
        ".baidu_user.pg",
        ".115.pg",
        ".ali.pg",
        ".yd_user.pg",
        ".ty_user.pg",
        ".xunlei_user.pg",
        ".pikpak.pg"
    };

    private static String driveForPgCacheFile(String fileName) {
        if (".quark_user.pg".equals(fileName)) return "quark";
        if (".uc_user.pg".equals(fileName)) return "uc";
        if (".baidu_user.pg".equals(fileName)) return "baidu";
        if (".115.pg".equals(fileName)) return "115";
        if (".pikpak.pg".equals(fileName)) return "pikpak";
        return null;
    }

    private static String pgCacheFileForDrive(String drive) {
        if ("quark".equals(drive)) return ".quark_user.pg";
        if ("uc".equals(drive)) return ".uc_user.pg";
        if ("baidu".equals(drive)) return ".baidu_user.pg";
        return null;
    }

    private static String allPgCacheFileForDrive(String drive) {
        if ("quark".equals(drive)) return ".quark_user.pg";
        if ("uc".equals(drive)) return ".uc_user.pg";
        if ("baidu".equals(drive)) return ".baidu_user.pg";
        if ("115".equals(drive)) return ".115.pg";
        if ("ali".equals(drive)) return ".ali.pg";
        if ("139".equals(drive)) return ".yd_user.pg";
        if ("189".equals(drive)) return ".ty_user.pg";
        if ("thunder".equals(drive)) return ".xunlei_user.pg";
        if ("pikpak".equals(drive)) return ".pikpak.pg";
        return null;
    }

    private static boolean isPoisonedPgContent(String raw) {
        if (raw == null) return false;
        if (raw.trim().startsWith("{")) {
            try {
                // A profile may have an avatar or endpoint URL alongside its valid cookie.
                Object cookie = new JSONObject(raw).opt("cookie");
                if (!(cookie instanceof String)) return false;
                raw = (String) cookie;
            } catch (Exception incomplete) {
                return false;
            }
        }
        String lower = raw.toLowerCase(Locale.ROOT);
        return lower.contains("<html")
                || lower.contains("<!doctype")
                || lower.contains("404 not found")
                || lower.contains("nginx/")
                || lower.contains("http://")
                || lower.contains("https://")
                || lower.contains("./lib/");
    }

    static void sanitizeAndHarvestPgFiles(
            File dir, Map<String, String> best, Map<String, Long> bestMtime) {
        if (dir == null || !dir.isDirectory()) return;
        for (String pgName : PG_CACHE_FILES) {
            File f = new File(dir, pgName);
            if (!f.isFile() || f.length() == 0 || f.length() > 512 * 1024) continue;
            String raw = readTextFile(f, 512 * 1024);
            if (isPoisonedPgContent(raw)) {
                try {
                    f.delete();
                } catch (Throwable ignored) {
                }
                continue;
            }
            String drive = driveForPgCacheFile(pgName);
            if (drive != null && best != null && bestMtime != null && raw.trim().startsWith("{")) {
                try {
                    JSONObject obj = new JSONObject(raw.trim());
                    String cookie = normalizeCredentialValue(drive, obj.optString("cookie", ""));
                    if (!cookie.isEmpty()) {
                        considerCandidate(best, bestMtime, drive, cookie, f.lastModified());
                    }
                } catch (Throwable ignored) {
                }
            }
        }
    }

    private static boolean writePgCredentialFile(File dir, String drive, String cred) {
        String pgName = pgCacheFileForDrive(drive);
        if (pgName == null || dir == null || !isValidCredentialForDrive(drive, cred)) return false;
        File pgFile = new File(dir, pgName);
        JSONObject obj = null;
        if (pgFile.isFile() && pgFile.length() > 0 && pgFile.length() < 512 * 1024) {
            String raw = readTextFile(pgFile, 512 * 1024).trim();
            if (!isPoisonedPgContent(raw) && raw.startsWith("{")) {
                try {
                    obj = new JSONObject(raw);
                    if (cred.equals(obj.optString("cookie", "").trim())) {
                        return false;
                    }
                } catch (Throwable ignored) {
                    obj = null;
                }
            }
        }
        if (obj == null) obj = new JSONObject();
        long now = System.currentTimeMillis();
        try {
            obj.put("cookie", cred);
            obj.put("cookie_time", now);
            if ("quark".equals(drive) || "uc".equals(drive)) {
                obj.put("last_refresh_time", now);
                obj.remove("member_type"); // A different login must refresh its own account tier.
                obj.put("last_update_time", now);
            }
            return writeTextIfChanged(pgFile, obj.toString());
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static void considerCandidate(
            Map<String, String> best,
            Map<String, Long> bestMtime,
            String drive,
            String val,
            long mtime) {
        if (drive == null || val == null || val.isEmpty()) return;
        Long prevTs = bestMtime.get(drive);
        if (prevTs == null || mtime >= prevTs) {
            best.put(drive, val);
            bestMtime.put(drive, mtime);
        }
    }

    private static void harvestFromJsonText(
            String text, long mtime, Map<String, String> best, Map<String, Long> bestMtime) {
        if (text == null) return;
        String trimmed = text.trim();
        if (!trimmed.startsWith("{")) return;
        try {
            JSONObject obj = new JSONObject(trimmed);
            harvestJsonObjectRecursive(obj, "", mtime, best, bestMtime, 0);
        } catch (Throwable ignored) {
        }
    }

    private static void harvestJsonObjectRecursive(
            JSONObject obj,
            String parentKey,
            long mtime,
            Map<String, String> best,
            Map<String, Long> bestMtime,
            int depth) {
        if (obj == null || depth > 6) return;
        Iterator<String> it = obj.keys();
        while (it.hasNext()) {
            String k = it.next();
            Object v = obj.opt(k);
            if (v instanceof JSONObject) {
                String hint = detectDriveHint(k, "");
                harvestJsonObjectRecursive(
                        (JSONObject) v,
                        hint == null ? parentKey : hint,
                        mtime,
                        best,
                        bestMtime,
                        depth + 1);
            } else if (v instanceof String) {
                String rawVal = ((String) v).trim();
                String drive = unifiedFieldDrive(parentKey.isEmpty() ? null : parentKey, k, depth);
                if (drive != null) {
                    String normalized = normalizeCredentialValue(drive, rawVal);
                    if (!normalized.isEmpty()) {
                        considerCandidate(best, bestMtime, drive, normalized, mtime);
                    }
                }
            }
        }
    }

    private static void harvestFromXmlPrefs(
            String xml, long mtime, Map<String, String> best, Map<String, Long> bestMtime) {
        if (xml == null || xml.isEmpty()) return;
        int idx = 0;
        while (idx >= 0 && idx < xml.length()) {
            int tagStart = xml.indexOf("<string ", idx);
            if (tagStart < 0) break;
            int nameAttr = xml.indexOf("name=\"", tagStart);
            int tagClose = xml.indexOf('>', tagStart);
            int endTag = tagClose > 0 ? xml.indexOf("</string>", tagClose) : -1;
            if (nameAttr > tagStart && nameAttr < tagClose && endTag > tagClose) {
                int qEnd = xml.indexOf('"', nameAttr + 6);
                if (qEnd > nameAttr + 6 && qEnd < tagClose) {
                    String prefKey = xml.substring(nameAttr + 6, qEnd);
                    String rawVal = xml.substring(tagClose + 1, endTag).trim();
                    rawVal = unescapeBasicXml(rawVal);
                    String drive = driveForJsonOrPrefKey(prefKey);
                    if (drive != null && isCredentialLikeKey(prefKey)) {
                        String norm = normalizeCredentialValue(drive, rawVal);
                        if (!norm.isEmpty()) {
                            considerCandidate(best, bestMtime, drive, norm, mtime);
                        }
                    }
                }
            }
            idx = (endTag > 0 ? endTag + 9 : tagStart + 8);
        }
    }

    private static String unescapeBasicXml(String s) {
        if (s == null || s.indexOf('&') < 0) return s;
        return s.replace("&amp;", "&")
                .replace("&quot;", "\"")
                .replace("&lt;", "<")
                .replace("&gt;", ">");
    }

    private static boolean isExcludedAppPrefName(String name) {
        if (name == null) return true;
        String lower = name.toLowerCase(Locale.ROOT);
        return lower.contains("marcomovie")
                || lower.contains("marco_netdisk_vault")
                || lower.contains("tv_nav_custom")
                || lower.contains("series_scrape")
                || lower.contains("marco_player_hud")
                || lower.startsWith("js-source-")
                || lower.startsWith("wvjs-source-")
                || lower.startsWith("webview")
                || lower.startsWith("chromium")
                || lower.startsWith("com.google.");
    }

    /**
     * Mirrors vaulted credentials outward into loose files and unified JSONs across the given
     * target directories without clobbering unrelated keys. Package-private for unit tests.
     */
    static int mirrorVaultToDirectories(
            Map<String, String> vault,
            List<File> primaryTvDirs,
            List<File> secondaryDirs,
            List<File> jsonSearchDirs) {
        if (vault == null || vault.isEmpty()) return 0;
        int written = 0;

        List<File> allWriteDirs = new ArrayList<>();
        if (primaryTvDirs != null) allWriteDirs.addAll(primaryTvDirs);
        if (secondaryDirs != null) allWriteDirs.addAll(secondaryDirs);

        for (File dir : allWriteDirs) {
            if (dir == null) continue;
            if (!ensureWritableDirectory(dir)) continue;
            for (Map.Entry<String, String> entry : vault.entrySet()) {
                String drive = entry.getKey();
                String cred = entry.getValue();
                if (!isValidCredentialForDrive(drive, cred)) continue;
                java.util.Set<String> names =
                        new java.util.LinkedHashSet<>(
                                java.util.Arrays.asList(writeTargetsForDrive(drive)));
                for (String alias : exactFilesForDrive(drive)) {
                    if (new File(dir, alias).isFile()) names.add(alias);
                }
                for (String fileName : names) {
                    File out = new File(dir, fileName);
                    if (writeTextIfChanged(out, cred)) {
                        written++;
                    }
                }
            }
        }

        // Write/update canonical unified JSON & PG cache files in primary TV directories
        if (primaryTvDirs != null) {
            for (File tvDir : primaryTvDirs) {
                if (tvDir == null || !ensureWritableDirectory(tvDir)) continue;
                sanitizeAndHarvestPgFiles(tvDir, null, null);
                for (String canonicalJson : new String[] {"tokenm.json", "pan_config.json"}) {
                    if (mergeVaultIntoJsonFile(new File(tvDir, canonicalJson), vault, true)) {
                        written++;
                    }
                }
                for (Map.Entry<String, String> entry : vault.entrySet()) {
                    if (writePgCredentialFile(tvDir, entry.getKey(), entry.getValue())) {
                        written++;
                    }
                }
            }
        }

        // Non-destructively merge into existing unified JSON configs anywhere spiders placed them
        if (jsonSearchDirs != null) {
            for (File dir : jsonSearchDirs) {
                if (dir == null || !dir.isDirectory()) continue;
                sanitizeAndHarvestPgFiles(dir, null, null);
                for (String jsonName : UNIFIED_JSON_NAMES) {
                    File existing = new File(dir, jsonName);
                    if (existing.isFile() && existing.canWrite()) {
                        if (mergeVaultIntoJsonFile(existing, vault, false)) {
                            written++;
                        }
                    }
                }
            }
        }
        return written;
    }

    private static boolean mergeVaultIntoJsonFile(
            File file, Map<String, String> vault, boolean createIfMissing) {
        if (file == null || vault == null || vault.isEmpty()) return false;
        if (!file.exists() && !createIfMissing) return false;
        JSONObject obj = null;
        if (file.isFile() && file.length() > 0 && file.length() < 512 * 1024) {
            String raw = readTextFile(file, 512 * 1024).trim();
            if (raw.startsWith("{")) {
                try {
                    obj = new JSONObject(raw);
                } catch (Throwable ignored) {
                    return false;
                }
            } else if (!raw.isEmpty()) {
                // Do not overwrite non-JSON files
                return false;
            }
        }
        if (obj == null) {
            if (!createIfMissing) return false;
            obj = new JSONObject();
        }
        boolean modified;
        try {
            modified = enrichCredentialFields(obj, null, vault, 0, true);
            if (createIfMissing) {
                for (Map.Entry<String, String> entry : vault.entrySet()) {
                    if (!isValidCredentialForDrive(entry.getKey(), entry.getValue())) continue;
                    for (String alias : canonicalJsonKeysForDrive(entry.getKey())) {
                        if (!obj.has(alias) || obj.isNull(alias)) {
                            obj.put(alias, entry.getValue());
                            modified = true;
                        }
                    }
                }
            }
        } catch (Exception malformed) {
            return false;
        }
        if (!modified && file.isFile()) return false;
        return writeTextIfChanged(file, obj.toString());
    }

    static Object enrichExtObject(
            Object rawExt, String siteName, String siteApi, Map<String, String> vault) {
        if (rawExt == null || vault == null || vault.isEmpty()) return rawExt;
        if (rawExt instanceof String) {
            return enrichExtJson((String) rawExt, siteName, siteApi, vault);
        }
        if (rawExt instanceof JSONObject) {
            String enriched = enrichExtJson(rawExt.toString(), siteName, siteApi, vault);
            try {
                return new JSONObject(enriched);
            } catch (Throwable ignored) {
                return rawExt;
            }
        }
        return rawExt;
    }

    static Object rewriteSiteExtForRuntime(
            Object rawExt,
            String siteName,
            String siteApi,
            Map<String, String> vault,
            int localProxyPort) {
        if (rawExt == null || vault == null || vault.isEmpty()) return rawExt;
        Object enriched = enrichExtObject(rawExt, siteName, siteApi, vault);
        if (localProxyPort <= 0) return enriched;
        if (enriched instanceof String) {
            return rewriteExtStringForRuntime((String) enriched, localProxyPort);
        }
        if (enriched instanceof JSONObject) {
            String rewritten = rewriteExtStringForRuntime(enriched.toString(), localProxyPort);
            try {
                return new JSONObject(rewritten);
            } catch (Throwable ignored) {
                return enriched;
            }
        }
        return enriched;
    }

    private static String rewriteExtStringForRuntime(String raw, int localProxyPort) {
        if (raw == null || localProxyPort <= 0) return raw;
        String trimmed = raw.trim();
        if (trimmed.isEmpty()) return raw;
        if (trimmed.startsWith("{") && trimmed.endsWith("}")) {
            try {
                JSONObject obj = new JSONObject(trimmed);
                boolean changed = false;
                Iterator<String> it = obj.keys();
                List<String> keys = new ArrayList<>();
                while (it.hasNext()) keys.add(it.next());
                for (String k : keys) {
                    Object v = obj.opt(k);
                    if (!(v instanceof String)) continue;
                    String s = (String) v;
                    if (scriptStorageDrive(k, '\n') == null && !isCredentialLikeKey(k)) continue;
                    String mapped = mapTokenPointerUrl(s, localProxyPort);
                    if (!s.equals(mapped)) {
                        obj.put(k, mapped);
                        changed = true;
                    }
                }
                return changed ? obj.toString() : raw;
            } catch (Throwable ignored) {
                return raw;
            }
        }
        return mapTokenPointerUrl(trimmed, localProxyPort);
    }

    private static String mapTokenPointerUrl(String rawPointer, int localProxyPort) {
        if (rawPointer == null || localProxyPort <= 0) return rawPointer;
        String s = rawPointer.trim();
        String lower = s.toLowerCase(Locale.ROOT);
        if (lower.startsWith("http://127.0.0.1:9978/file/")) {
            return "http://127.0.0.1:"
                    + localProxyPort
                    + "/file/"
                    + s.substring("http://127.0.0.1:9978/file/".length());
        }
        if (lower.startsWith("http://localhost:9978/file/")) {
            return "http://127.0.0.1:"
                    + localProxyPort
                    + "/file/"
                    + s.substring("http://localhost:9978/file/".length());
        }
        if (lower.endsWith("/tokenm.json")
                || lower.equals("tokenm.json")
                || lower.endsWith("/pan_config.json")
                || lower.equals("pan_config.json")) {
            String targetName =
                    lower.endsWith("pan_config.json") ? "pan_config.json" : "tokenm.json";
            return "http://127.0.0.1:" + localProxyPort + "/file/TV/" + targetName;
        }
        if (!lower.contains("://")
                && !lower.startsWith("/")
                && !lower.contains("..")
                && !lower.contains("\\")
                && !lower.contains("?")) {
            String name = lower.substring(lower.lastIndexOf('/') + 1);
            if (lower.equals(name)
                    || lower.equals("./" + name)
                    || lower.equals("tv/" + name)
                    || lower.equals("./tv/" + name)) {
                for (String drive : SUPPORTED_DRIVES) {
                    for (String alias : writeTargetsForDrive(drive)) {
                        if (alias.equals(name)) {
                            return "http://127.0.0.1:" + localProxyPort + "/file/TV/" + alias;
                        }
                    }
                }
            }
        }
        return rawPointer;
    }

    static String enrichExtJson(
            String rawExt, String siteName, String siteApi, Map<String, String> vault) {
        if (rawExt == null || vault == null || vault.isEmpty() || !rawExt.trim().startsWith("{")) {
            return rawExt;
        }
        try {
            JSONObject obj = new JSONObject(rawExt.trim());
            String provider = detectDriveHint(siteApi, "");
            if (provider == null) provider = detectDriveHint(siteName, "");
            return enrichCredentialFields(obj, provider, vault, 0, false) ? obj.toString() : rawExt;
        } catch (Exception invalid) {
            return rawExt;
        }
    }

    private static boolean enrichCredentialFields(
            JSONObject obj, String provider, Map<String, String> vault, int depth, boolean unified)
            throws Exception {
        if (depth > 6) return false;
        boolean changed = false;
        Iterator<String> fields = obj.keys();
        while (fields.hasNext()) {
            String field = fields.next();
            Object current = obj.opt(field);
            if (current instanceof JSONObject) {
                String declared = detectDriveHint(field, "");
                changed |=
                        enrichCredentialFields(
                                (JSONObject) current,
                                declared == null ? provider : declared,
                                vault,
                                depth + 1,
                                unified);
                continue;
            }
            if (!(current instanceof String) && !obj.isNull(field)) continue;
            String drive =
                    unified
                            ? unifiedFieldDrive(provider, field, depth)
                            : driveForStorageField(provider, field);
            if (drive == null) continue;
            String replacement = vault.get(drive);
            if (replacement == null
                    || (!replacement.isEmpty() && !isValidCredentialForDrive(drive, replacement)))
                continue;
            String old = obj.optString(field, "").trim();
            if (isCredentialPointer(old) || old.equals(replacement)) continue;
            obj.put(field, replacement);
            changed = true;
        }
        return changed;
    }

    private static String unifiedFieldDrive(String provider, String field, int depth) {
        if (depth == 0
                && provider == null
                && ("token".equals(field) || "refresh_token".equals(field))) {
            return "ali";
        }
        return driveForStorageField(provider, field);
    }

    private static String driveForStorageField(String provider, String field) {
        String key = field.toLowerCase(Locale.ROOT).replace("-", "").replace("_", "");
        switch (key) {
            case "cookie":
            case "cookies":
            case "ck":
                return "ali".equals(provider) ? null : provider;
            case "token":
            case "refreshtoken":
                return "ali".equals(provider) ? provider : null;
            default:
                return isCredentialLikeKey(field) || key.endsWith("ck")
                        ? driveForJsonOrPrefKey(field)
                        : null;
        }
    }

    private static String grantKey(Cms.Config config, Cms.Site site) {
        return "share_"
                + sha256(
                        config.origin
                                + "\n"
                                + site.key
                                + "\n"
                                + site.api
                                + "\n"
                                + site.primaryJar(config)
                                + "\n"
                                + site.ext);
    }

    static Map<String, String> approvedCredentials(Context ctx, Cms.Config config, Cms.Site site) {
        Map<String, String> approved = new LinkedHashMap<>();
        if (config == null || site == null) return approved;
        try {
            SharedPreferences prefs =
                    ctx.getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE);
            String key = grantKey(config, site);
            Map<String, ?> snapshot = prefs.getAll();
            Object approval = snapshot.get(key);
            if (!(approval instanceof String)) return approved;
            JSONObject fingerprints = new JSONObject((String) approval);
            for (String drive : SUPPORTED_DRIVES) {
                Object raw = snapshot.get(KEY_CRED_PREFIX + drive);
                String value = raw instanceof String ? ((String) raw).trim() : "";
                if (isValidCredentialForDrive(drive, value)
                        && sha256(value).equals(fingerprints.optString(drive))) {
                    approved.put(drive, value);
                }
            }
        } catch (Exception ignored) {
        }
        return approved;
    }

    static Object approvedExt(Context ctx, Cms.Config config, Cms.Site site) {
        return rewriteSiteExtForRuntime(
                site.ext,
                site.name,
                site.api,
                approvedCredentials(ctx, config, site),
                ProxyAddress.port);
    }

    static Object panFileExt(Context ctx, Object original, Map<String, String> approved) {
        if (approved.isEmpty() || ProxyAddress.port <= 0 || ctx.getFilesDir() == null)
            return original;
        try {
            String raw = original == null ? "" : original.toString().trim();
            JSONObject copy = raw.isEmpty() ? new JSONObject() : new JSONObject(raw);
            File dir = new File(ctx.getFilesDir(), "TV");
            String[][] fields = {
                {"quark", "quark"},
                {"uc", "uc"},
                {"baidu", "baidu"},
                {"189", "tianyi"},
                {"123", "p123"},
                {"thunder", "xunlei"}
            };
            for (String[] field : fields) {
                String drive = field[0];
                String value = approved.get(drive);
                if (!acceptsPanLogin(drive, value)) continue;
                String file = writeTargetsForDrive(drive)[0];
                if (!value.equals(readTextFile(new File(dir, file), 64 * 1024).trim())) continue;
                copy.put(field[1], "http://127.0.0.1:" + ProxyAddress.port + "/file/TV/" + file);
            }
            return copy;
        } catch (Exception invalid) {
            return original;
        }
    }

    private static boolean acceptsPanLogin(String drive, String value) {
        if (value == null || value.isEmpty()) return false;
        if ("quark".equals(drive) || "uc".equals(drive)) {
            return java.util.regex.Pattern.compile("(?:^|;\\s*)__pus=[^;\\s]+")
                    .matcher(value)
                    .find();
        }
        if ("baidu".equals(drive)) {
            return java.util.regex.Pattern.compile("(?:^|;\\s*)BDUSS=[^;\\s]+")
                            .matcher(value)
                            .find()
                    && java.util.regex.Pattern.compile("(?:^|;\\s*)STOKEN=[^;\\s]+")
                            .matcher(value)
                            .find();
        }
        try {
            JSONObject login = new JSONObject(value);
            return login.opt("username") instanceof String
                    && !login.getString("username").isEmpty()
                    && login.opt("password") instanceof String
                    && !login.getString("password").isEmpty();
        } catch (Exception invalid) {
            return false;
        }
    }

    static String readScriptCredential(
            Map<String, String> approved, String key, char separator, String local) {
        if (approved.isEmpty() || isCredentialPointer(local.trim())) return local;
        String drive = scriptStorageDrive(key, separator);
        if (drive == null || isValidCredentialForDrive(drive, local)) return local;
        String credential = approved.get(drive);
        return credential == null ? local : credential;
    }

    private static String scriptStorageDrive(String key, char separator) {
        int split = key.lastIndexOf(separator);
        String scope = split > 0 ? key.substring(0, split) : "";
        String field = split > 0 ? key.substring(split + 1) : key;
        return driveForStorageField(detectDriveHint(scope, ""), field);
    }

    private static boolean isCredentialPointer(String value) {
        return value.startsWith("http://")
                || value.startsWith("https://")
                || value.startsWith("file:")
                || value.startsWith("clan:")
                || value.startsWith("/")
                || value.startsWith("./")
                || value.startsWith("../");
    }

    private static String detectDriveHint(String siteName, String siteApi) {
        String api = siteApi == null ? "" : siteApi.trim();
        String combined =
                (siteName == null ? "" : siteName)
                        + " "
                        + (api.startsWith("csp_") ? api.substring(4) : "");
        String lower = combined.toLowerCase(Locale.ROOT);
        String[][] aliases = {
            {"quark", "quark", "kuake", "夸克", "夸父"},
            {"uc", "ucpan", "uc4k", "ucdrive", "ucsearch", "优汐", "优视网盘", "神马网盘"},
            {"pikpak", "pikpak", "guangya", "光鸭", "光雅", "派克"},
            {"ali", "alipan", "aliyun", "alydrive", "阿里", "阿狸", "阿盘"},
            {"baidu", "baidu", "百度", "嘟嘟"},
            {"115", "115"},
            {"189", "189", "天翼"},
            {"139", "139", "移动云", "移动网盘", "和彩云"},
            {"123", "123"},
            {"thunder", "thunder", "xunlei", "迅雷"},
            {"bili", "bilibili", "哔哩"}
        };
        String found = null;
        for (String[] names : aliases) {
            boolean matches =
                    java.util.regex.Pattern.compile("(?<![a-z0-9])" + names[0] + "(?![a-z0-9])")
                            .matcher(lower)
                            .find();
            for (int i = 1; !matches && i < names.length; i++) matches = lower.contains(names[i]);
            if (!matches) continue;
            if (found != null) return null;
            found = names[0];
        }
        return found;
    }

    private static void addUniqueDir(List<File> list, File dir) {
        if (dir == null) return;
        for (File existing : list) {
            if (existing.equals(dir)) return;
        }
        list.add(dir);
    }

    private static List<File> buildPrimaryTvDirs(Context ctx) {
        List<File> out = new ArrayList<>();
        if (ctx.getFilesDir() != null) addUniqueDir(out, new File(ctx.getFilesDir(), "TV"));
        File extFiles = ctx.getExternalFilesDir(null);
        if (extFiles != null) addUniqueDir(out, new File(extFiles, "TV"));
        if (ctx.getCacheDir() != null) addUniqueDir(out, new File(ctx.getCacheDir(), "TV"));
        try {
            File extTv = new File(Environment.getExternalStorageDirectory(), "TV");
            if (extTv.isDirectory() && extTv.canWrite()) {
                addUniqueDir(out, extTv);
            } else {
                File extRoot = Environment.getExternalStorageDirectory();
                if (extRoot != null && extRoot.canWrite()) {
                    addUniqueDir(out, extTv);
                }
            }
        } catch (Throwable ignored) {
        }
        return out;
    }

    private static List<File> buildSecondaryWriteDirs(Context ctx) {
        List<File> out = new ArrayList<>();
        if (ctx.getFilesDir() != null) {
            addUniqueDir(out, ctx.getFilesDir());
            for (String sub : new String[] {"tvfan", "fatcat"}) {
                addUniqueDir(out, new File(ctx.getFilesDir(), sub));
            }
            for (String sub : new String[] {"tv", "wex", "pan", "pg"}) {
                File d = new File(ctx.getFilesDir(), sub);
                if (d.isDirectory()) addUniqueDir(out, d);
            }
        }
        if (ctx.getCacheDir() != null) {
            for (String sub : new String[] {"tv", "wex"}) {
                File d = new File(ctx.getCacheDir(), sub);
                if (d.isDirectory()) addUniqueDir(out, d);
            }
        }
        return out;
    }

    private static List<File> buildHarvestDirs(Context ctx) {
        List<File> dirs = new ArrayList<>();
        File[] roots = {
            ctx.getFilesDir(),
            ctx.getCacheDir(),
            ctx.getExternalFilesDir(null),
            ctx.getExternalCacheDir(),
            new File(Environment.getExternalStorageDirectory(), "TV"),
            new File(Environment.getExternalStorageDirectory(), "tvbox/TV"),
            new File(Environment.getExternalStorageDirectory(), "Download/TV")
        };
        String[] subs = {
            "TV", "tv", "wex", "pan", "pg", "ok", "cfg", "config", "token", "cookie", "drive",
            "catvod", "box"
        };
        for (File r : roots) {
            if (r == null || !r.isDirectory()) continue;
            addUniqueDir(dirs, r);
            for (String sub : subs) {
                File s = new File(r, sub);
                if (s.isDirectory()) addUniqueDir(dirs, s);
            }
        }
        return dirs;
    }

    private static List<File> listSpiderPrefXmlFiles(Context ctx) {
        List<File> xmls = new ArrayList<>();
        try {
            File dataDir = ctx.getFilesDir() != null ? ctx.getFilesDir().getParentFile() : null;
            if (dataDir == null) return xmls;
            File spDir = new File(dataDir, "shared_prefs");
            File[] files = spDir.isDirectory() ? spDir.listFiles() : null;
            if (files != null) {
                for (File f : files) {
                    if (f != null && f.isFile() && f.getName().endsWith(".xml")) {
                        if (!isExcludedAppPrefName(f.getName())) {
                            xmls.add(f);
                        }
                    }
                }
            }
        } catch (Throwable ignored) {
        }
        return xmls;
    }

    private static void mirrorToScriptSites(
            Context ctx, Cms.Config config, Map<String, String> vault) {
        if (config == null) return;
        for (Cms.Site site : config.sites) {
            if (site == null || site.key == null || site.key.isEmpty() || !JsEngine.eligible(site))
                continue;
            String digest = sha256(site.key);
            updateScriptStorage(
                    ctx.getSharedPreferences("js-source-" + digest, Context.MODE_PRIVATE),
                    '\n',
                    vault,
                    true);
            updateScriptStorage(
                    ctx.getSharedPreferences(
                            "wvjs-source-" + digest.substring(0, 16), Context.MODE_PRIVATE),
                    ':',
                    vault,
                    true);
        }
    }

    private static void updateScriptStorage(
            SharedPreferences prefs,
            char separator,
            Map<String, String> vault,
            boolean addCanonical) {
        SharedPreferences.Editor editor = prefs.edit();
        boolean changed = false;
        for (Map.Entry<String, ?> entry : prefs.getAll().entrySet()) {
            if (!(entry.getValue() instanceof String)) continue;
            String key = entry.getKey();
            String old = (String) entry.getValue();
            String drive = scriptStorageDrive(key, separator);
            if (!vault.containsKey(drive)) continue;
            String replacement = vault.get(drive);
            if (replacement.isEmpty()) {
                editor.remove(key);
            } else if (!isCredentialPointer(old.trim()) && !replacement.equals(old)) {
                editor.putString(key, replacement);
            } else continue;
            changed = true;
        }
        if (addCanonical) {
            for (Map.Entry<String, String> entry : vault.entrySet()) {
                String drive = entry.getKey();
                String canonical = drive + separator + ("ali".equals(drive) ? "token" : "cookie");
                if (!prefs.contains(canonical)) {
                    editor.putString(canonical, entry.getValue());
                    changed = true;
                }
            }
        }
        if (changed) editor.apply();
    }

    private static void mirrorToExistingSpiderSharedPrefs(
            Context ctx, List<File> prefXmlFiles, Map<String, String> vault) {
        if (ctx == null || prefXmlFiles == null || vault == null || vault.isEmpty()) return;
        for (File xf : prefXmlFiles) {
            String fileName = xf.getName();
            if (!fileName.endsWith(".xml") || isExcludedAppPrefName(fileName)) continue;
            String prefName = fileName.substring(0, fileName.length() - 4);
            try {
                SharedPreferences sp = ctx.getSharedPreferences(prefName, Context.MODE_PRIVATE);
                Map<String, ?> all = sp.getAll();
                if (all == null || all.isEmpty()) continue;
                SharedPreferences.Editor ed = sp.edit();
                boolean dirty = false;
                for (Map.Entry<String, ?> kv : all.entrySet()) {
                    if (!(kv.getValue() instanceof String)) continue;
                    String key = kv.getKey();
                    String drive = driveForJsonOrPrefKey(key);
                    if (drive != null && isCredentialLikeKey(key)) {
                        String cred = vault.get(drive);
                        String existingVal = ((String) kv.getValue()).trim();
                        if (isValidCredentialForDrive(drive, cred)
                                && !cred.equals(existingVal)
                                && !existingVal.startsWith("http://127.0.0.1")) {
                            ed.putString(key, cred);
                            dirty = true;
                        }
                    }
                }
                if (dirty) ed.apply();
            } catch (Throwable ignored) {
            }
        }
    }

    private static Map<String, Long> confirmedRevisions(Context ctx) {
        Map<String, ?> snapshot =
                ctx.getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE).getAll();
        Map<String, Long> revisions = new LinkedHashMap<>();
        for (String drive : SUPPORTED_DRIVES) {
            Object value = snapshot.get(KEY_TS_PREFIX + drive);
            revisions.put(drive, value instanceof Long ? (Long) value : 0L);
        }
        return revisions;
    }

    private static SyncSummary syncAllSources(
            Context ctx, Cms.Config config, Map<String, Long> confirmed) {
        if (ctx == null) return new SyncSummary(0);
        Context app = ctx.getApplicationContext();
        synchronized (SYNC_LOCK) {
            SharedPreferences prefs =
                    app.getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE);
            List<File> harvestDirs = buildHarvestDirs(app);
            List<File> spiderXmls = listSpiderPrefXmlFiles(app);
            Map<String, Long> diskTimes = new LinkedHashMap<>();
            Map<String, String> diskBest = harvestDirectorySet(harvestDirs, spiderXmls, diskTimes);
            List<String> siteGrants = new ArrayList<>();
            if (config != null && config.sites != null) {
                for (Cms.Site site : config.sites)
                    if (site != null) siteGrants.add(grantKey(config, site));
            }

            Map<String, String> vault = new LinkedHashMap<>();
            Map<String, Long> revisions = new LinkedHashMap<>();
            boolean changedDuringHarvest = false;
            synchronized (VAULT_LOCK) {
                SharedPreferences.Editor edit = prefs.edit();
                for (String drive : SUPPORTED_DRIVES) {
                    String stored = prefs.getString(KEY_CRED_PREFIX + drive, "");
                    long revision = prefs.getLong(KEY_TS_PREFIX + drive, 0L);
                    boolean unchanged = confirmed.get(drive) == revision;
                    String disk = diskBest.get(drive);
                    if (!unchanged) {
                        // This confirmation predates the replacement account. Its new owner
                        // must confirm sharing before we grant or copy that credential.
                        changedDuringHarvest = true;
                        if (isValidCredentialForDrive(drive, disk)) {
                            edit.putString(KEY_MIRROR_PREFIX + drive, sha256(disk));
                        }
                        continue;
                    }
                    Long diskTime = diskTimes.get(drive);
                    // A delayed worker or an older mirrored file cannot supersede an interactive
                    // save/clear.
                    if (diskTime != null
                            && diskTime > revision
                            && isValidCredentialForDrive(drive, disk)
                            && !disk.equals(stored)
                            && !sha256(disk)
                                    .equals(prefs.getString(KEY_MIRROR_PREFIX + drive, ""))) {
                        stored = disk;
                        revision = nextRevision(prefs, drive);
                        edit.putString(KEY_CRED_PREFIX + drive, disk)
                                .putLong(KEY_TS_PREFIX + drive, revision);
                    }
                    if (isValidCredentialForDrive(drive, stored)) {
                        vault.put(drive, stored.trim());
                        revisions.put(drive, revision);
                    }
                }
                edit.apply();
            }
            if (vault.isEmpty()) return new SyncSummary(0, changedDuringHarvest);
            mirrorVaultToDirectories(
                    vault, buildPrimaryTvDirs(app), buildSecondaryWriteDirs(app), harvestDirs);
            mirrorToExistingSpiderSharedPrefs(app, spiderXmls, vault);
            mirrorToScriptSites(app, config, vault);

            JSONObject fingerprints = new JSONObject();
            synchronized (VAULT_LOCK) {
                SharedPreferences.Editor grants = prefs.edit();
                for (Map.Entry<String, String> entry : vault.entrySet()) {
                    String drive = entry.getKey();
                    String fingerprint = sha256(entry.getValue());
                    grants.putString(KEY_MIRROR_PREFIX + drive, fingerprint);
                    if (prefs.getLong(KEY_TS_PREFIX + drive, 0L) != revisions.get(drive)) continue;
                    try {
                        fingerprints.put(drive, fingerprint);
                    } catch (Exception invalid) {
                        throw new IllegalStateException("无法保存同步授权", invalid);
                    }
                }
                for (String site : siteGrants) {
                    JSONObject grant;
                    try {
                        grant = new JSONObject(prefs.getString(site, "{}"));
                    } catch (Exception invalid) {
                        grant = new JSONObject();
                    }
                    for (String drive : SUPPORTED_DRIVES) {
                        long expected =
                                revisions.containsKey(drive)
                                        ? revisions.get(drive)
                                        : confirmed.get(drive);
                        if (prefs.getLong(KEY_TS_PREFIX + drive, 0L) != expected) continue;
                        if (!fingerprints.has(drive)) grant.remove(drive);
                        else {
                            try {
                                grant.put(drive, fingerprints.getString(drive));
                            } catch (Exception invalid) {
                                throw new IllegalStateException("无法保存同步授权", invalid);
                            }
                        }
                    }
                    grants.putString(site, grant.toString());
                }
                grants.apply();
            }
            return new SyncSummary(
                    fingerprints.length(),
                    changedDuringHarvest || fingerprints.length() < vault.size());
        }
    }

    static void confirmSyncAllSources(MainActivity a) {
        if (a == null || a.isFinishing()) return;
        Cms.Config confirmedConfig = a.config;
        Cms.Site center = AccountPanel.findConfigCenterSite(a);
        new AppDialog.Builder(a)
                .setTitle("同步网盘登录到全部源？")
                .setMessage("每家网盘会选用一个已保存的登录，并可能覆盖其他片源原有的不同账号。" + "如果你想保留各片源的账号，请取消。")
                .setNegativeButton("取消", null)
                .setPositiveButton(
                        "确认同步", (dialog, which) -> syncAllSourcesAsync(a, confirmedConfig, center))
                .setDefaultFocusButton(DialogInterface.BUTTON_NEGATIVE)
                .show();
    }

    private static void syncAllSourcesAsync(
            MainActivity a, Cms.Config confirmedConfig, Cms.Site center) {
        if (a == null || a.isFinishing() || a.worker == null) return;
        // This is the positive button callback. Snapshot before queueing any work.
        final Map<String, Long> confirmed = confirmedRevisions(a);
        final List<String> remembered = AccountPanel.scopedPanLogins(a, center);
        try {
            a.worker.execute(
                    () -> {
                        try {
                            if (a.isFinishing() || a.config != confirmedConfig) {
                                a.ui.post(() -> a.toast("片源配置已切换，请重新确认同步"));
                                return;
                            }
                            if (ProxyAddress.port <= 0 && confirmedConfig != null) {
                                try {
                                    SourceController.ensureProxy(a, confirmedConfig);
                                } catch (Throwable ignored) {
                                }
                            }
                            remembered.retainAll(AccountPanel.scopedPanLogins(a, center));
                            if (!remembered.isEmpty()
                                    && center != null
                                    && confirmedConfig != null) {
                                // The user explicitly chose to sync this config. A different or
                                // fallback JAR cannot supply the older provider account record.
                                try {
                                    SourceEngine engine = a.engine(center);
                                    if (a.config == confirmedConfig
                                            && AccountPanel.findConfigCenterSite(a) == center
                                            && AccountPanel.isVerifiedPanEngine(engine)) {
                                        restoreLegacyPanLogins(a, remembered, confirmed);
                                    }
                                } catch (Exception unavailable) {
                                    // Other already-saved accounts can still be shared.
                                }
                            }
                            if (a.config != confirmedConfig
                                    || AccountPanel.findConfigCenterSite(a) != center) {
                                a.ui.post(() -> a.toast("片源配置已切换，请重新确认同步"));
                                return;
                            }
                            final SyncSummary summary =
                                    syncAllSources(a, confirmedConfig, confirmed);
                            final Map<String, String> vault = readVaultMap(a);
                            remembered.removeAll(vault.keySet());
                            for (String drive : vault.keySet()) {
                                AccountPanel.promoteGlobalVaultLogin(a, drive);
                            }

                            final int evictedCount =
                                    summary.driveCount > 0
                                            ? SourceController.evictIdleVodEnginesForCookieSync(a)
                                            : 0;
                            a.ui.post(
                                    () -> {
                                        if (a.isFinishing()) return;
                                        AccountPanel.notifyLiveRefreshIfShowing();
                                        if (summary.accountChanged) {
                                            a.toast("同步期间网盘登录已变化，请再次确认同步");
                                        } else if (summary.driveCount <= 0) {
                                            a.toast(
                                                    remembered.isEmpty()
                                                            ? "没有可同步的网盘凭据，请在账号页扫码或填写凭据"
                                                            : "当前源显示已登录，但尚无可同步的凭据，请重新扫码或填写凭据");
                                        } else {
                                            a.toast(
                                                    "已同步 "
                                                            + summary.driveCount
                                                            + " 个网盘登录，适配的线路将读取新凭据"
                                                            + (remembered.isEmpty()
                                                                    ? ""
                                                                    : "；部分账号未取得可同步凭据")
                                                            + (evictedCount > 0
                                                                    ? "（已刷新 "
                                                                            + evictedCount
                                                                            + " 个缓存引擎）"
                                                                    : ""));
                                        }
                                    });
                        } catch (Throwable err) {
                            AppLog.w("NetdiskCookieSync", "Cross-source cookie sync failed", err);
                            a.ui.post(
                                    () -> {
                                        if (!a.isFinishing()) {
                                            a.toast("同步失败：" + a.message(err));
                                        }
                                    });
                        }
                    });
        } catch (Throwable ignored) {
        }
    }

    private static void restoreLegacyPanLogins(
            MainActivity a, List<String> scopedDrives, Map<String, Long> confirmed) {
        SharedPreferences prefs = a.getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE);
        for (String drive : scopedDrives) {
            long revision;
            synchronized (VAULT_LOCK) {
                if (isValidCredentialForDrive(drive, prefs.getString(KEY_CRED_PREFIX + drive, "")))
                    continue;
                revision = prefs.getLong(KEY_TS_PREFIX + drive, 0L);
                if (confirmed.get(drive) != revision) continue;
            }
            String login;
            synchronized (SYNC_LOCK) {
                // A purge clears the vault before removing its matching on-disk account.
                // Do not inspect the plugin record between those two steps.
                login = panQrCookie(drive);
            }
            if (!login.isEmpty()) {
                long restored = storeLogin(a, prefs, drive, login, revision);
                // Admit only the exact write made by this confirmation, never a later save.
                if (restored >= 0L) confirmed.put(drive, restored);
            }
        }
    }

    private static long storeLogin(
            MainActivity a, SharedPreferences prefs, String drive, String value, Long ifEmptyAt) {
        long revision;
        synchronized (VAULT_LOCK) {
            String stored = prefs.getString(KEY_CRED_PREFIX + drive, "");
            if (ifEmptyAt != null
                    && (isValidCredentialForDrive(drive, stored)
                            || prefs.getLong(KEY_TS_PREFIX + drive, 0L) != ifEmptyAt)) return -1L;
            SharedPreferences.Editor edit = prefs.edit();
            if (!value.equals(stored)) revokeDriveGrants(prefs, edit, drive);
            revision = nextRevision(prefs, drive);
            edit.putString(KEY_CRED_PREFIX + drive, value)
                    .putLong(KEY_TS_PREFIX + drive, revision)
                    .apply();
        }
        a.ui.post(() -> AccountPanel.markDriveLoggedIn(a, drive, hasVaultCredential(a, drive)));
        return revision;
    }

    static boolean saveDirectDriveCredential(MainActivity a, String driveKey, String rawCred) {
        if (a == null || driveKey == null) return false;
        String drive = driveKey.trim().toLowerCase(Locale.ROOT);
        if (!java.util.Arrays.asList(SUPPORTED_DRIVES).contains(drive)) return false;
        String login = normalizeCredentialValue(drive, rawCred);
        if (login.isEmpty()) return false;
        return storeLogin(
                        a,
                        a.getSharedPreferences(VAULT_PREF_NAME, Context.MODE_PRIVATE),
                        drive,
                        login,
                        null)
                >= 0L;
    }

    static void purgeDriveCredentialsEverywhere(
            final MainActivity a, final String driveKey, final Runnable onDone) {
        if (a == null || a.isFinishing() || driveKey == null || driveKey.trim().isEmpty()) return;
        final String dk = driveKey.trim().toLowerCase(Locale.ROOT);
        if (a.worker == null) return;
        a.worker.execute(
                () -> {
                    try {
                        Context app = a.getApplicationContext();
                        synchronized (SYNC_LOCK) {
                            String outgoing = clearDriveFromVault(app, dk);
                            clearMatchingPanCache(dk, outgoing);
                            List<File> allDirs = new ArrayList<>();
                            for (File d : buildPrimaryTvDirs(app)) addUniqueDir(allDirs, d);
                            for (File d : buildSecondaryWriteDirs(app)) addUniqueDir(allDirs, d);
                            for (File d : buildHarvestDirs(app)) addUniqueDir(allDirs, d);

                            String[] exact = exactFilesForDrive(dk);
                            String[] targets = writeTargetsForDrive(dk);
                            String pgName = allPgCacheFileForDrive(dk);
                            Map<String, String> removing =
                                    java.util.Collections.singletonMap(dk, "");

                            for (File dir : allDirs) {
                                if (dir == null || !dir.isDirectory()) continue;
                                for (String n : exact) {
                                    deleteFileQuietly(new File(dir, n));
                                }
                                for (String n : targets) {
                                    deleteFileQuietly(new File(dir, n));
                                }
                                if (pgName != null) {
                                    deleteFileQuietly(new File(dir, pgName));
                                }
                                for (String jName : UNIFIED_JSON_NAMES) {
                                    mergeVaultIntoJsonFile(new File(dir, jName), removing, false);
                                }
                            }

                            clearDriveKeysFromSpiderPrefs(app, dk);
                            clearDriveKeysFromScriptPrefs(app, a.config, dk);
                        }
                        SourceController.evictIdleVodEnginesForCookieSync(a);
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()) return;
                                    boolean replaced = hasVaultCredential(a, dk);
                                    AccountPanel.markDriveLoggedIn(a, dk, replaced);
                                    a.toast(replaced ? "已清除旧登录，已保留新保存的账号" : "已清除该网盘登录凭据");
                                    if (onDone != null) onDone.run();
                                });
                    } catch (Throwable err) {
                        AppLog.w("NetdiskCookieSync", "Purge drive credential failed: " + dk, err);
                    }
                });
    }

    private static void clearMatchingPanCache(String drive, String outgoing) {
        if (outgoing == null || outgoing.isEmpty()) return;
        String name;
        switch (drive) {
            case "quark":
            case "uc":
            case "baidu":
                name = drive;
                break;
            case "189":
                name = "tianyi";
                break;
            case "123":
                name = "p123";
                break;
            case "thunder":
                name = "xunlei";
                break;
            default:
                return;
        }
        File file =
                new File(new File(Environment.getExternalStorageDirectory(), "DuoDuo"), "." + name);
        try {
            JSONObject record = new JSONObject(readTextFile(file, 64 * 1024));
            JSONObject user = "189".equals(drive) ? record : record.getJSONObject("user");
            if (outgoing.equals(user.optString("cookie"))) deleteFileQuietly(file);
            else if (outgoing.startsWith("{")) {
                JSONObject login = new JSONObject(outgoing);
                if (!user.optString("username").isEmpty()
                        && user.optString("username").equals(login.optString("username"))
                        && !user.optString("password").isEmpty()
                        && user.optString("password").equals(login.optString("password"))) {
                    deleteFileQuietly(file);
                }
            } else if ("baidu".equals(drive) && user.optJSONObject("cookies") != null) {
                String bduss = user.getJSONObject("cookies").optString("BDUSS");
                if (!bduss.isEmpty()) {
                    for (String part : outgoing.split(";")) {
                        if (part.trim().equals("BDUSS=" + bduss)) {
                            deleteFileQuietly(file);
                            break;
                        }
                    }
                }
            }
        } catch (Exception ignored) {
            // Other plugin versions may own a different account record at this path.
        }
    }

    private static void deleteFileQuietly(File f) {
        if (f == null || !f.isFile()) return;
        try {
            f.delete();
        } catch (Throwable ignored) {
        }
    }

    private static void clearDriveKeysFromSpiderPrefs(Context ctx, String driveKey) {
        for (File xf : listSpiderPrefXmlFiles(ctx)) {
            String name = xf.getName();
            if (!name.endsWith(".xml") || isExcludedAppPrefName(name)) continue;
            String prefName = name.substring(0, name.length() - 4);
            try {
                SharedPreferences sp = ctx.getSharedPreferences(prefName, Context.MODE_PRIVATE);
                Map<String, ?> all = sp.getAll();
                if (all == null || all.isEmpty()) continue;
                SharedPreferences.Editor ed = sp.edit();
                boolean dirty = false;
                for (Map.Entry<String, ?> kv : all.entrySet()) {
                    if (!(kv.getValue() instanceof String)) continue;
                    String k = kv.getKey();
                    if (driveKey.equals(driveForJsonOrPrefKey(k)) && isCredentialLikeKey(k)) {
                        ed.remove(k);
                        dirty = true;
                    }
                }
                if (dirty) ed.apply();
            } catch (Throwable ignored) {
            }
        }
    }

    private static void clearDriveKeysFromScriptPrefs(
            Context ctx, Cms.Config config, String drive) {
        if (config == null) return;
        Map<String, String> removal = java.util.Collections.singletonMap(drive, "");
        for (Cms.Site site : config.sites) {
            if (site == null || site.key == null || site.key.isEmpty() || !JsEngine.eligible(site))
                continue;
            String digest = sha256(site.key);
            updateScriptStorage(
                    ctx.getSharedPreferences("js-source-" + digest, Context.MODE_PRIVATE),
                    '\n',
                    removal,
                    false);
            updateScriptStorage(
                    ctx.getSharedPreferences(
                            "wvjs-source-" + digest.substring(0, 16), Context.MODE_PRIVATE),
                    ':',
                    removal,
                    false);
        }
    }

    private static boolean ensureWritableDirectory(File dir) {
        try {
            if (!dir.exists() && !dir.mkdirs()) return false;
            return dir.isDirectory() && dir.canWrite();
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static boolean writeTextIfChanged(File file, String content) {
        if (file == null || content == null) return false;
        try {
            if (file.isFile() && file.length() > 0 && file.length() < 512 * 1024) {
                String existing = readTextFile(file, 512 * 1024);
                if (content.equals(existing) || content.trim().equals(existing.trim())) {
                    return false;
                }
            }
            File parent = file.getParentFile();
            if (parent != null && !parent.exists()) parent.mkdirs();
            try (FileOutputStream out = new FileOutputStream(file, false)) {
                out.write(content.getBytes(StandardCharsets.UTF_8));
                out.flush();
            }
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }

    private static String readTextFile(File file, int maxBytes) {
        try (FileInputStream in = new FileInputStream(file)) {
            ByteArrayOutputStream baos = new ByteArrayOutputStream();
            byte[] buf = new byte[4096];
            int remaining = maxBytes;
            while (remaining > 0) {
                int n = in.read(buf, 0, Math.min(buf.length, remaining));
                if (n < 0) break;
                baos.write(buf, 0, n);
                remaining -= n;
            }
            return new String(baos.toByteArray(), StandardCharsets.UTF_8);
        } catch (Throwable ignored) {
            return "";
        }
    }

    private static String sha256(String value) {
        try {
            byte[] bytes =
                    MessageDigest.getInstance("SHA-256")
                            .digest(value.getBytes(StandardCharsets.UTF_8));
            StringBuilder s = new StringBuilder();
            for (byte b : bytes) s.append(String.format(Locale.ROOT, "%02x", b & 255));
            return s.toString();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }
}
