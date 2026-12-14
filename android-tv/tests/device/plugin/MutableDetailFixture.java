package com.github.catvod.spider;

import com.github.catvod.crawler.Spider;
import java.util.List;
import org.json.JSONArray;
import org.json.JSONObject;

/** Mimics JARs that consume or replace IDs while browsing mounted folders. */
public final class MutableDetailFixture extends Spider {
    private List<String> previous;

    @Override
    public String detailContent(List<String> ids) throws Exception {
        if (ids == previous || ids.size() != 1) throw new Exception("expected fresh ID list");
        previous = ids;
        String requested = ids.get(0);
        if (!requested.equals("read-only")) {
            ids.clear();
            ids.add("folder");
            ids.add(requested);
            ids.remove(0);
        }
        JSONObject item = new JSONObject().put("vod_id", ids.get(0)).put("vod_name", "Fixture");
        return new JSONObject().put("list", new JSONArray().put(item)).toString();
    }

    @Override
    public String action(String id) {
        return "unexpected-action-fallback";
    }
}
