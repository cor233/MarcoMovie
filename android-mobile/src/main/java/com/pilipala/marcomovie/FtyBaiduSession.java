package com.pilipala.marcomovie;

import android.content.Context;
import android.util.AtomicFile;
import java.io.File;
import java.io.FileOutputStream;
import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.util.Map;
import org.json.JSONObject;

/** FTY reads its encrypted Baidu account before constructing the drive spider. */
final class FtyBaiduSession {
    private static final String PREFS = "fty_account_sync";
    private static final String DIGEST = "baidu_file_digest";

    private FtyBaiduSession() {}

    static synchronized void restore(
            Context context, Cms.Config config, Cms.Site site, Class<?> type) {
        MainActivity activity = MainActivity.activeActivity;
        if (activity == null || activity.privateMode || !"csp_WoGGGuard".equalsIgnoreCase(site.api))
            return;
        ClassLoader loader = type.getClassLoader();
        while (type != null && !"com.github.catvod.spider.BaseSpiderGuard".equals(type.getName()))
            type = type.getSuperclass();
        if (type == null || type.getClassLoader() != loader) return;
        String cookie =
                NetdiskCookieSync.authorizedSiteAccounts(
                                context, NetdiskCookieSync.siteScope(config, site))
                        .get("baidu");
        if (cookie == null) return;
        try {
            Class<?> codec = Class.forName("com.github.catvod.spider.DexNative", false, loader);
            if (codec.getClassLoader() != loader) return;
            AtomicFile file = file(context);
            String encrypted = read(file);
            JSONObject existing = null;
            if (!encrypted.isEmpty()) {
                try {
                    existing =
                            new JSONObject(
                                    (String)
                                            codec.getMethod("decrypt", String.class)
                                                    .invoke(null, encrypted));
                } catch (Exception ignored) {
                }
            }
            JSONObject value = account(cookie, existing);
            if (value == null) return;
            if (existing == null || !sameSession(value, existing)) {
                Method encrypt = codec.getMethod("encrypt", String.class);
                encrypted = (String) encrypt.invoke(null, value.toString());
                if (encrypted == null
                        || encrypted.isEmpty()
                        || encrypted.contains(value.getString("bduss"))) return;
                FileOutputStream out = file.startWrite();
                try {
                    out.write(encrypted.getBytes(StandardCharsets.UTF_8));
                    file.finishWrite(out);
                } catch (Exception error) {
                    file.failWrite(out);
                    throw error;
                }
            }
            context.getSharedPreferences(PREFS, 0)
                    .edit()
                    .putString(DIGEST, NetdiskStore.sha256Hex(encrypted))
                    .apply();
            AppLog.i("CloudPlayback", "FTY Baidu session synchronized");
        } catch (Exception | LinkageError error) {
            AppLog.i("CloudPlayback", "FTY Baidu account store unavailable");
        }
    }

    static JSONObject account(String cookie, JSONObject old) throws org.json.JSONException {
        Map<String, String> fields = NetdiskStore.parseCookieMap(cookie);
        String bduss = NetdiskStore.cookieValueIgnoreCase(fields, "BDUSS");
        if (bduss.isEmpty()) return null;
        boolean same = old != null && bduss.equals(old.optString("bduss"));
        JSONObject next =
                new JSONObject()
                        .put("bduss", bduss)
                        .put("devuid", same ? old.optString("devuid") : "");
        for (String name : new String[] {"stoken", "ptoken"}) {
            String token = NetdiskStore.cookieValueIgnoreCase(fields, name);
            next.put(name, same && token.isEmpty() ? old.optString(name) : token);
        }
        return next;
    }

    private static boolean sameSession(JSONObject a, JSONObject b) {
        for (String key : new String[] {"bduss", "stoken", "ptoken"})
            if (!a.optString(key).equals(b.optString(key))) return false;
        return true;
    }

    private static AtomicFile file(Context context) {
        return new AtomicFile(new File(context.getFilesDir(), "mybd_cookie"));
    }

    private static String read(AtomicFile file) throws java.io.IOException {
        if (!file.getBaseFile().exists() || file.getBaseFile().length() > 65536) return "";
        return new String(file.readFully(), StandardCharsets.UTF_8);
    }

    static synchronized void clear(Context context) {
        String digest = context.getSharedPreferences(PREFS, 0).getString(DIGEST, "");
        if (digest.isEmpty()) return;
        AtomicFile file = file(context);
        try {
            if (digest.equals(NetdiskStore.sha256Hex(read(file)))) file.delete();
            context.getSharedPreferences(PREFS, 0).edit().remove(DIGEST).apply();
        } catch (java.io.IOException ignored) {
        }
    }
}
