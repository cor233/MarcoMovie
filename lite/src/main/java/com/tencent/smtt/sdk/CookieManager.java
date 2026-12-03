package com.tencent.smtt.sdk;

/** API 14+ CookieManager shim backed by android.webkit.CookieManager. */
public class CookieManager {
    private static final CookieManager INSTANCE = new CookieManager();
    private final android.webkit.CookieManager delegate = android.webkit.CookieManager.getInstance();

    public static CookieManager getInstance() {
        return INSTANCE;
    }

    public void setAcceptCookie(boolean accept) {
        delegate.setAcceptCookie(accept);
    }

    public boolean acceptCookie() {
        return delegate.acceptCookie();
    }

    public void setAcceptThirdPartyCookies(WebView webview, boolean accept) {
        if (webview == null) return;
        try {
            delegate.getClass()
                    .getMethod("setAcceptThirdPartyCookies", android.webkit.WebView.class, boolean.class)
                    .invoke(delegate, webview, Boolean.valueOf(accept));
        } catch (Throwable ignored) {
        }
    }

    public void setCookie(String url, String value) {
        delegate.setCookie(url, value);
    }

    public String getCookie(String url) {
        return delegate.getCookie(url);
    }

    @SuppressWarnings("deprecation")
    public void removeAllCookie() {
        delegate.removeAllCookie();
    }

    @SuppressWarnings("deprecation")
    public void removeAllCookies(android.webkit.ValueCallback<Boolean> callback) {
        delegate.removeAllCookie();
        if (callback != null) callback.onReceiveValue(Boolean.TRUE);
    }

    public void flush() {
        try {
            delegate.getClass().getMethod("flush").invoke(delegate);
        } catch (Throwable ignored) {
        }
    }
}
