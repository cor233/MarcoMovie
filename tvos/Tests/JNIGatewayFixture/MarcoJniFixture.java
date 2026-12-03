// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.github.catvod.spider;

import android.content.Context;
import com.github.catvod.crawler.Spider;
import java.util.HashMap;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

public final class MarcoJniFixture extends Spider {
    private static final String TITLE = "Marco JNI";
    private String mediaBase;

    static {
        System.loadLibrary("marco_fixture");
    }

    private static native String clipPath(int episode, boolean alternate);

    public void init(Context context, String extend) throws JSONException {
        mediaBase = new JSONObject(extend).getString("mediaBase");
    }

    private JSONObject movie() throws JSONException {
        return new JSONObject().put("vod_id", "jni-series").put("vod_name", TITLE);
    }

    private String listing(JSONArray items) throws JSONException {
        return new JSONObject().put("list", items).toString();
    }

    public String homeContent(boolean filter) throws JSONException {
        JSONObject category = new JSONObject().put("type_id", "1").put("type_name", TITLE);
        return new JSONObject().put("class", new JSONArray().put(category))
                .put("list", new JSONArray().put(movie())).toString();
    }

    public String homeVideoContent() throws JSONException {
        return listing(new JSONArray().put(movie()));
    }

    public String categoryContent(String tid, String page, boolean filter, HashMap<String, String> options)
            throws JSONException {
        return listing("1".equals(page) ? new JSONArray().put(movie()) : new JSONArray());
    }

    public String searchContent(String keyword, boolean quick) throws JSONException {
        return listing(TITLE.contains(keyword) ? new JSONArray().put(movie()) : new JSONArray());
    }

    public String detailContent(List<String> ids) throws JSONException {
        if (!ids.contains("jni-series")) return listing(new JSONArray());
        String[] episodes = new String[5];
        for (int i = 1; i <= episodes.length; ++i) episodes[i-1] = "第" + i + "集$clip-" + i;
        String line = android.text.TextUtils.join("#", episodes);
        JSONObject detail = movie().put("vod_play_from", "A$$$B").put("vod_play_url", line + "$$$" + line);
        return listing(new JSONArray().put(detail));
    }

    public String playerContent(String flag, String id, List<String> vipFlags) throws JSONException {
        if (!("A".equals(flag) || "B".equals(flag)) || !id.matches("clip-[1-5]"))
            throw new IllegalArgumentException("Unknown fixture line or episode");
        String relative = clipPath(Integer.parseInt(id.substring(5)), "B".equals(flag));
        return new JSONObject().put("parse", 0).put("url", mediaBase + "/" + relative).toString();
    }
}
