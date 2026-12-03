package com.pilipala.marcomovie;

import static com.pilipala.marcomovie.NetdiskAuthService.*;

import java.io.IOException;
import java.net.URI;
import java.util.Arrays;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import org.json.JSONObject;

/** User-confirmed, first-party QR sessions. QR payloads are drawn locally. */
final class ExtendedQrLogin {
    private ExtendedQrLogin() {}

    static boolean supports(String key) {
        return "115".equals(key) || "123".equals(key) || "bili".equals(key);
    }

    static String appPackage(String key) {
        switch (key) {
            case "115":
                return "com.ylmf.androidclient";
            case "123":
                return "com.mfcloudcalculate.networkdisk";
            case "bili":
                return "tv.danmaku.bili";
            case "189":
                return "com.cn21.ecloud";
            case "139":
                return "com.chinamobile.mcloud";
            case "thunder":
                return "com.xunlei.downloadprovider";
            case "guangya":
                return "com.guangshanyun.pan";
            case "pikpak":
                return "com.pikcloud.pikpak";
            default:
                return "";
        }
    }

    static boolean officialUrl(String key, String url) {
        try {
            URI uri = new URI(url);
            if (!"https".equalsIgnoreCase(uri.getScheme())
                    || uri.getRawUserInfo() != null
                    || (uri.getPort() != -1 && uri.getPort() != 443)) return false;
            String host = uri.getHost();
            if (host == null) return false;
            switch (key) {
                case "115":
                    return "115.com".equalsIgnoreCase(host)
                            || "qrcodeapi.115.com".equalsIgnoreCase(host);
                case "123":
                    return "yun.123pan.cn".equalsIgnoreCase(host);
                case "bili":
                    return "passport.bilibili.com".equalsIgnoreCase(host)
                            || "account.bilibili.com".equalsIgnoreCase(host);
                case "189":
                    return ownedHost(host, "189.cn");
                case "139":
                    return ownedHost(host, "139.com") || ownedHost(host, "10086.cn");
                case "thunder":
                    return ownedHost(host, "xunlei.com");
                case "guangya":
                    return ownedHost(host, "guangyapan.com");
                case "pikpak":
                    return ownedHost(host, "mypikpak.com");
                default:
                    return false;
            }
        } catch (Exception ignored) {
            return false;
        }
    }

    private static boolean ownedHost(String host, String domain) {
        return host.equalsIgnoreCase(domain)
                || host.toLowerCase(java.util.Locale.ROOT).endsWith("." + domain);
    }

    static List<String> appLinks(String key, String qr) {
        if (!officialUrl(key, qr)) return Collections.emptyList();
        if ("bili".equals(key)) return Arrays.asList("bilibili://browser?url=" + urlEncode(qr), qr);
        return Collections.singletonList(qr);
    }

    private static Map<String, String> headers(String key, String uuid) {
        Map<String, String> headers = new LinkedHashMap<>();
        headers.put("User-Agent", DESKTOP_UA);
        if ("123".equals(key)) {
            headers.put("loginuuid", uuid);
            headers.put("app-version", "3");
            headers.put("platform", "web");
            headers.put("Referer", "https://www.123pan.com/");
        } else if ("bili".equals(key)) {
            headers.put("Referer", "https://www.bilibili.com/");
        }
        return headers;
    }

    private static JSONObject response(HttpResult result) throws IOException {
        if (result.code != 200) throw new IOException("授权服务返回 HTTP " + result.code);
        return parseJson(result.body);
    }

    private static JSONObject data(JSONObject json) throws IOException {
        JSONObject data = json.optJSONObject("data");
        if (data == null) throw new IOException("授权服务未返回会话数据");
        return data;
    }

    private static String field(JSONObject obj, String key) throws IOException {
        String value = obj.isNull(key) ? "" : obj.optString(key, "").trim();
        if (value.isEmpty()) throw new IOException("授权服务返回的会话不完整");
        return value;
    }

    private static void requireSuccess(JSONObject json) throws IOException {
        if (json.optInt("code", -1) != 0) throw new IOException("授权服务未接受请求");
    }

    private static void check115(JSONObject json) throws IOException {
        Object state = json.opt("state");
        if (!Boolean.TRUE.equals(state) && !"1".equals(String.valueOf(state))) {
            throw new IOException("115 授权服务未接受请求");
        }
    }

    static QrSession start(Endpoints ep, String key) throws IOException {
        String token, qr, extra = "";
        if ("115".equals(key)) {
            JSONObject reply =
                    response(
                            httpGet(
                                    ep.pan115Base + "/api/1.0/web/1.0/token/",
                                    headers(key, ""),
                                    12000,
                                    null));
            check115(reply);
            JSONObject d = data(reply);
            qr = field(d, "qrcode");
            token = field(d, "uid");
            extra = "&time=" + urlEncode(field(d, "time")) + "&sign=" + urlEncode(field(d, "sign"));
        } else if ("123".equals(key)) {
            extra = UUID.randomUUID().toString();
            JSONObject reply =
                    response(
                            httpGet(
                                    ep.pan123Base + "/api/user/qr-code/generate",
                                    headers(key, extra),
                                    12000,
                                    null));
            requireSuccess(reply);
            JSONObject d = data(reply);
            token = field(d, "uniID");
            qr =
                    field(d, "url")
                            + "?env=production&uniID="
                            + urlEncode(token)
                            + "&source=123pan&type=login";
        } else if ("bili".equals(key)) {
            JSONObject reply =
                    response(
                            httpGet(
                                    ep.biliBase + "/x/passport-login/web/qrcode/generate",
                                    headers(key, ""),
                                    12000,
                                    null));
            requireSuccess(reply);
            JSONObject d = data(reply);
            token = field(d, "qrcode_key");
            qr = field(d, "url");
        } else {
            throw new IOException("此服务未提供独立扫码");
        }
        if (!officialUrl(key, qr)) throw new IOException("登录链接不属于所选服务");
        return new QrSession(key, qr, token, extra);
    }

    static PollResult poll(Endpoints ep, QrSession s) throws IOException {
        if (System.currentTimeMillis() - s.createdAtMs > 5 * 60_000L) return expired();
        String key = s.driveKey;
        Map<String, String> h = headers(key, s.extra);
        if ("115".equals(key)) {
            JSONObject reply =
                    response(
                            httpGet(
                                    ep.pan115Base
                                            + "/get/status/?uid="
                                            + urlEncode(s.token)
                                            + s.extra,
                                    h,
                                    35000,
                                    null));
            check115(reply);
            JSONObject event = data(reply);
            // The server ends an idle long poll with a successful empty data object.
            if (event.length() == 0 && reply.optInt("code", -1) == 0) return pending(false);
            int status = event.optInt("status", -9);
            if (status == -1 || status == -2) return expired();
            if (status == 0 || status == 1) return pending(status == 1);
            if (status != 2) throw new IOException("115 返回了未知的扫码状态");
            h.put("Content-Type", "application/x-www-form-urlencoded");
            reply =
                    response(
                            httpPostForm(
                                    ep.pan115Base + "/app/1.0/web/1.0/login/qrcode/",
                                    h,
                                    "account=" + urlEncode(s.token),
                                    12000));
            check115(reply);
            JSONObject cookies = data(reply).optJSONObject("cookie");
            if (cookies == null) throw new IOException("115 尚未返回登录凭据");
            Map<String, String> jar = new LinkedHashMap<>();
            for (String name : Arrays.asList("UID", "CID", "SEID"))
                jar.put(name, field(cookies, name));
            if (cookies.has("KID") && !cookies.isNull("KID"))
                jar.put("KID", cookies.optString("KID"));
            return confirmed(formatCookieMap(jar));
        }
        if ("123".equals(key)) {
            JSONObject reply =
                    response(
                            httpGet(
                                    ep.pan123Base
                                            + "/api/user/qr-code/result?uniID="
                                            + urlEncode(s.token),
                                    h,
                                    12000,
                                    null));
            int code = reply.optInt("code", -1);
            if (code == 200) return confirmed(field(data(reply), "token"));
            requireSuccess(reply);
            JSONObject d = data(reply);
            switch (d.optInt("loginStatus", -1)) {
                case 0:
                    return pending(false);
                case 1:
                    return pending(true);
                case 2:
                case 4:
                    return expired();
                case 3:
                    return confirmed(field(d, "token"));
                default:
                    throw new IOException("123 云盘返回了未知的扫码状态");
            }
        }
        if (!"bili".equals(key)) throw new IOException("未知扫码服务");
        Map<String, String> cookies = new LinkedHashMap<>();
        JSONObject reply =
                response(
                        httpGet(
                                ep.biliBase
                                        + "/x/passport-login/web/qrcode/poll?qrcode_key="
                                        + urlEncode(s.token),
                                h,
                                12000,
                                cookies));
        requireSuccess(reply);
        switch (data(reply).optInt("code", -1)) {
            case 86101:
                return pending(false);
            case 86090:
                return pending(true);
            case 86038:
                return expired();
            case 0:
                String session = cookies.get("SESSDATA");
                if (session == null || session.trim().isEmpty())
                    throw new IOException("哔哩哔哩尚未返回登录凭据");
                return confirmed(formatCookieMap(cookies));
            default:
                throw new IOException("哔哩哔哩返回了未知的扫码状态");
        }
    }

    private static PollResult pending(boolean scanned) {
        return new PollResult(
                scanned ? STATE_SCANNED : STATE_WAITING,
                "",
                "",
                scanned ? "已扫码，请在 App 中确认" : "等待扫码");
    }

    private static PollResult expired() {
        return new PollResult(STATE_EXPIRED, "", "", "本次授权已取消或过期，请刷新二维码");
    }

    private static PollResult confirmed(String credential) {
        return new PollResult(STATE_CONFIRMED, credential, "", "已确认登录");
    }
}
