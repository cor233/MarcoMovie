package com.thegrizzlylabs.sardineandroid;

import java.io.InputStream;
import java.util.List;

public interface Sardine {
    void setCredentials(String username, String password);

    List<DavResource> list(String url) throws Exception;

    List<DavResource> list(String url, int depth) throws Exception;

    InputStream get(String url) throws Exception;

    boolean exists(String url) throws Exception;
}
