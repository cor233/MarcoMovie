package com.thegrizzlylabs.sardineandroid.impl;

import com.thegrizzlylabs.sardineandroid.DavResource;
import com.thegrizzlylabs.sardineandroid.Sardine;
import java.io.IOException;
import java.io.InputStream;
import java.util.Collections;
import java.util.List;
import okhttp3.OkHttpClient;

public class OkHttpSardine implements Sardine {
    public OkHttpSardine() {}

    public OkHttpSardine(OkHttpClient client) {}

    @Override
    public void setCredentials(String username, String password) {}

    @Override
    public List<DavResource> list(String url) throws Exception {
        return Collections.emptyList();
    }

    @Override
    public List<DavResource> list(String url, int depth) throws Exception {
        return Collections.emptyList();
    }

    @Override
    public InputStream get(String url) throws Exception {
        throw new IOException("Unsupported");
    }

    @Override
    public boolean exists(String url) throws Exception {
        return false;
    }
}
