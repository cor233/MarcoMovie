package com.tencent.smtt.export.external.interfaces;

import android.net.Uri;
import java.util.Collections;
import java.util.Map;

public class WebResourceRequest {
    private final Uri url;
    private final String method;
    private final Map<String, String> headers;

    public WebResourceRequest(Uri url, String method, Map<String, String> headers) {
        this.url = url;
        this.method = method == null ? "GET" : method;
        this.headers = headers == null ? Collections.<String, String>emptyMap() : headers;
    }

    public Uri getUrl() {
        return url;
    }

    public String getMethod() {
        return method;
    }

    public Map<String, String> getRequestHeaders() {
        return headers;
    }

    public boolean isForMainFrame() {
        return false;
    }
}
