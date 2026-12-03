// SPDX-License-Identifier: GPL-3.0-only
package com.github.catvod.spider;

import android.content.Context;
import com.github.catvod.crawler.Spider;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

/** A controlled CatVod fixture. Both metadata and play resolution require the JNI library. */
public final class HarmonyProbe extends Spider {
    static {
        System.loadLibrary("harmony_probe");
    }

    private static native String abi();
    private String mediaRoot;

    public void init(Context context, String extend) {
        mediaRoot = extend;
    }

    private JSONObject video() throws Exception {
        return new JSONObject().put("vod_id", "probe-" + abi()).put("vod_name", "Harmony JNI " + abi());
    }

    private String listing() throws Exception {
        return new JSONObject().put("list", new JSONArray().put(video())).toString();
    }

    public String homeContent(boolean filter) throws Exception {
        return listing();
    }

    public String homeVideoContent() throws Exception {
        return listing();
    }

    public String searchContent(String keyword, boolean quick) throws Exception {
        return listing();
    }

    public String detailContent(List<String> ids) throws Exception {
        JSONObject item = video();
        if (!ids.contains(item.getString("vod_id"))) throw new IllegalArgumentException("Unknown video");
        item.put("vod_play_from", "JNI").put("vod_play_url", "Test pattern$bars#Red frame$red");
        return new JSONObject().put("list", new JSONArray().put(item)).toString();
    }

    public String playerContent(String flag, String id, List<String> vip) throws Exception {
        if (!"JNI".equals(flag) || !("bars".equals(id) || "red".equals(id))) {
            throw new IllegalArgumentException("Unknown episode");
        }
        return new JSONObject().put("parse", 0)
                .put("url", mediaRoot + "/" + id + ".mp4?abi=" + abi()).toString();
    }
}
