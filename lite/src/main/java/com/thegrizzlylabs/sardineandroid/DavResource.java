package com.thegrizzlylabs.sardineandroid;

import java.net.URI;
import java.util.Date;

public class DavResource {
    private final String name;
    private final String path;
    private final boolean directory;
    private final long contentLength;
    private final Date modified;

    public DavResource(String name, String path, boolean directory, long contentLength, Date modified) {
        this.name = name == null ? "" : name;
        this.path = path == null ? "" : path;
        this.directory = directory;
        this.contentLength = contentLength;
        this.modified = modified;
    }

    public String getName() {
        return name;
    }

    public String getPath() {
        return path;
    }

    public URI getHref() {
        return URI.create(path);
    }

    public boolean isDirectory() {
        return directory;
    }

    public Long getContentLength() {
        return contentLength;
    }

    public Date getModified() {
        return modified;
    }
}
