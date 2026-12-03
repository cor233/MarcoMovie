package com.pilipala.marcomovie;

import android.content.DialogInterface;
import android.content.SharedPreferences;

import java.lang.reflect.Method;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.attribute.FileTime;
import java.security.MessageDigest;
import java.util.Locale;

public final class NetdiskAccountIsolationChecks {
    private static final String DRIVE = "quark";
    private static final String STORAGE_KEY = DRIVE + "\ncookie";

    private static void require(boolean ok, String message) {
        if (!ok) throw new AssertionError(message);
    }

    private static Cms.Site site(String id, String pointer) {
        Cms.Site s = new Cms.Site();
        s.key = id;
        s.name = id;
        s.api = "file:///" + id + ".js";
        s.ext = pointer;
        return s;
    }

    private static SharedPreferences storage(MainActivity a, Cms.Site site) throws Exception {
        StringBuilder hash = new StringBuilder();
        byte[] bytes =
                MessageDigest.getInstance("SHA-256")
                        .digest(site.key.getBytes(StandardCharsets.UTF_8));
        for (byte b : bytes) hash.append(String.format(Locale.ROOT, "%02x", b & 255));
        return a.getSharedPreferences("js-source-" + hash, 0);
    }

    private static void checkProviderMatrix(MainActivity a, Cms.Site site) throws Exception {
        String[] drives = {"quark", "uc", "ali", "baidu", "115", "pikpak", "thunder", "189", "139", "123"};
        java.util.Map<String, String> values = new java.util.LinkedHashMap<>();
        org.json.JSONObject sheet = new org.json.JSONObject();
        Path dir = a.getFilesDir().toPath().resolve("TV");
        Path json = dir.resolve("pan_config.json");
        for (String drive : drives) {
            String field = drive.equals("ali") ? "token" : "cookie";
            String value = drive + "-fixture-login-value";
            if (drive.equals("quark") || drive.equals("uc")) value = "__pus=" + value;
            if (drive.equals("baidu")) value = "BDUSS=fixture-drive; STOKEN=fixture-session";
            if (drive.equals("thunder") || drive.equals("189") || drive.equals("123"))
                value = new org.json.JSONObject().put("username", drive).put("password", "fixture-only").toString();
            values.put(drive, value);
            sheet.put(drive, new org.json.JSONObject().put("user",
                    new org.json.JSONObject().put(field, "").put("mode", "keep")));
        }
        Files.write(json, sheet.toString().getBytes(StandardCharsets.UTF_8));
        // Save after the fixture files so all ten logins are the newest source of truth.
        for (String drive : drives)
            require(NetdiskCookieSync.saveDirectDriveCredential(a, drive, values.get(drive)), "save " + drive);
        NetdiskCookieSync.confirmSyncAllSources(a);
        AppDialog.positive.onClick(null, -1);
        java.util.Map<String, String> approved = NetdiskCookieSync.approvedCredentials(a, a.config, site);
        org.json.JSONObject pan = (org.json.JSONObject) NetdiskCookieSync.panFileExt(a,
                new org.json.JSONObject().put("site", "fixture"), approved);
        String[][] files = {{"quark","quark"},{"uc","uc"},{"baidu","baidu"},
                {"xunlei","thunder"},{"tianyi","189"},{"p123","123"}};
        for (String[] row : files) require(pan.getString(row[0]).equals(
                "http://127.0.0.1:45678/file/TV/" + row[1] + ".txt"), "Pan file " + row[0]);
        for (String drive : drives) {
            String field = drive.equals("ali") ? "token" : "cookie";
            require(values.get(drive).equals(approved.get(drive)), "grant " + drive);
            require(values.get(drive).equals(NetdiskCookieSync.readScriptCredential(approved,drive+":"+field,':',"")), "script " + drive);
            org.json.JSONObject saved = new org.json.JSONObject(new String(Files.readAllBytes(json), StandardCharsets.UTF_8));
            require(values.get(drive).equals(saved.getJSONObject(drive).getJSONObject("user").getString(field)), "sync " + drive);
            NetdiskCookieSync.purgeDriveCredentialsEverywhere(a, drive, null);
            saved = new org.json.JSONObject(new String(Files.readAllBytes(json), StandardCharsets.UTF_8));
            org.json.JSONObject user = saved.getJSONObject(drive).getJSONObject("user");
            require("".equals(user.getString(field)) && "keep".equals(user.getString("mode")), "selective logout " + drive);
            require(!NetdiskCookieSync.harvestDirectorySet(java.util.Collections.singletonList(dir.toFile()), null)
                    .containsKey(drive), "logout survives re-import " + drive);
            System.out.println("PASS: grant, synchronize, script read, logout and re-import: " + drive);
        }
    }

    public static void main(String[] args) throws Exception {
        MainActivity a = new MainActivity();
        String accountA = "__puus=" + "isolated-fixture-A";
        String accountB = "__puus=" + "isolated-fixture-B";
        Cms.Site one = site("subscription-a", "https://fixture-a.invalid/tokenm.json");
        Cms.Site two = site("subscription-b", "https://fixture-b.invalid/tokenm.json");
        a.config.sites.add(one);
        a.config.sites.add(two);
        SharedPreferences prefsA = storage(a, one);
        SharedPreferences prefsB = storage(a, two);
        prefsA.edit().putString(STORAGE_KEY, accountA).apply();
        prefsB.edit().putString(STORAGE_KEY, accountB).apply();
        Path diskA =
                Files.createDirectories(a.getFilesDir().toPath().resolve("TV"))
                        .resolve("quark.txt");
        Files.write(diskA, accountA.getBytes(StandardCharsets.UTF_8));

        if (args.length > 0 && "original".equals(args[0])) {
            Method sync =
                    NetdiskCookieSync.class.getDeclaredMethod(
                            "syncAllSources", android.content.Context.class, Cms.Config.class);
            sync.setAccessible(true);
            sync.invoke(null, a, a.config);
            require(
                    accountA.equals(prefsB.getString(STORAGE_KEY, "")),
                    "original routine did not reproduce the distinct-login overwrite");
            System.out.println("REPRODUCED: original automatic writer replaces source B's login");
            return;
        }

        Files.write(diskA, accountB.getBytes(StandardCharsets.UTF_8));
        Files.setLastModifiedTime(diskA, FileTime.fromMillis(1000));

        // Reflection also lets the same fixture compile against the tagged pre-fix class.
        Method confirm =
                NetdiskCookieSync.class.getDeclaredMethod(
                        "confirmSyncAllSources", MainActivity.class);
        String originalPointer = (String) two.ext;
        require(
                NetdiskCookieSync.saveDirectDriveCredential(a, DRIVE, accountA),
                "save manual login");
        confirm.invoke(null, a);
        require(AppDialog.defaultFocus == DialogInterface.BUTTON_NEGATIVE, "cancel is default");
        require(AppDialog.negative == null, "cancel performs no action");
        require(accountA.equals(prefsA.getString(STORAGE_KEY, "")), "source A retains A");
        require(
                accountB.equals(prefsB.getString(STORAGE_KEY, "")),
                "source B retains B before consent");
        require(originalPointer.equals(two.ext), "source B credential pointer stays unchanged");
        require(
                accountB.equals(new String(Files.readAllBytes(diskA), StandardCharsets.UTF_8)),
                "source credential file stays unchanged before consent");

        Cms.Config savedConfig = a.config;
        a.config = new Cms.Config();
        AppDialog.positive.onClick(null, -1);
        a.config = savedConfig;
        require(
                accountB.equals(prefsB.getString(STORAGE_KEY, "")),
                "stale confirmation cannot share");

        confirm.invoke(null, a);
        AppDialog.positive.onClick(null, -1);
        require(accountA.equals(prefsA.getString(STORAGE_KEY, "")), "source A stays A");
        require(
                accountA.equals(prefsB.getString(STORAGE_KEY, "")),
                "explicit confirmation shares A");
        Path sharedConfig = diskA.resolveSibling("pan_config.json");
        Files.write(sharedConfig, ("{\"quark\":{\"ck\":\"expired\",\"mode\":\"native\"},\"note\":\"keep\"}")
                .getBytes(StandardCharsets.UTF_8));
        confirm.invoke(null, a);
        AppDialog.positive.onClick(null, -1);
        org.json.JSONObject saved = new org.json.JSONObject(
                new String(Files.readAllBytes(sharedConfig), StandardCharsets.UTF_8));
        require(accountA.equals(saved.getJSONObject("quark").getString("ck")),
                "unified configuration retains its nested provider schema");
        require("native".equals(saved.getJSONObject("quark").getString("mode"))
                        && "keep".equals(saved.getString("note")),
                "provider configuration options are preserved");
        require(originalPointer.equals(two.ext), "sharing keeps the imported source definition clean");
        require(NetdiskCookieSync.approvedExt(a, a.config, two).toString()
                        .equals("http://127.0.0.1:45678/file/TV/tokenm.json"),
                "confirmed credentials resolve through the current proxy after engine reload");
        require(NetdiskCookieSync.readScriptCredential(
                        NetdiskCookieSync.approvedCredentials(a, a.config, two),
                        "夸父网盘:ck", ':', "").equals(accountA),
                "a not-yet-created WebView alias reads the shared login");
        Cms.Config reloaded = new Cms.Config();
        Cms.Site reloadedTwo = site(two.key, originalPointer);
        reloaded.sites.add(reloadedTwo);
        require(NetdiskCookieSync.approvedCredentials(a, reloaded, reloadedTwo).get(DRIVE).equals(accountA),
                "consent survives loading the same source configuration");
        reloadedTwo.jar = "replacement-fixture.jar";
        require(NetdiskCookieSync.approvedCredentials(a, reloaded, reloadedTwo).isEmpty(),
                "a replacement plugin needs explicit consent");
        require(NetdiskCookieSync.approvedCredentials(a, reloaded, site("new-site", originalPointer)).isEmpty(),
                "a newly added source needs explicit consent");

        java.util.Map<String, String> shared = NetdiskCookieSync.approvedCredentials(a, a.config, two);
        String sourceExt = "{\"pan\":{\"夸父\":{\"CK\":\"expired-login-fixture\","
                + "\"authEndpoint\":\"https://fixture-b.invalid/qr\"},\"优汐\":{\"cookie\":null}}}";
        org.json.JSONObject nested = new org.json.JSONObject(
                NetdiskCookieSync.enrichExtJson(sourceExt, "线路", "csp_MultiPan", shared))
                .getJSONObject("pan");
        require(accountA.equals(nested.getJSONObject("夸父").getString("CK")),
                "confirmed share fills the existing localized nested cookie field");
        require(nested.getJSONObject("优汐").isNull("cookie"),
                "a different provider stays isolated");
        require(nested.getJSONObject("夸父").optString("authEndpoint").endsWith("/qr"),
                "unrelated endpoint stays intact");

        NetdiskCookieSync.saveDirectDriveCredential(a, DRIVE, accountB);
        require(NetdiskCookieSync.approvedCredentials(a, a.config, two).isEmpty(),
                "a new vault login requires explicit confirmation before sharing");
        checkProviderMatrix(a, two);
        System.out.println("PASS: two source accounts are separate until confirmed sharing");
    }
}
