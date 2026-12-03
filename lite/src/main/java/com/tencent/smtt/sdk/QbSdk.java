package com.tencent.smtt.sdk;

import android.content.Context;

public class QbSdk {
    public interface PreInitCallback {
        void onCoreInitFinished();

        void onViewInitFinished(boolean isX5Core);
    }

    public static void initX5Environment(Context ctx, PreInitCallback cb) {
        if (cb != null) {
            cb.onCoreInitFinished();
            cb.onViewInitFinished(false);
        }
    }

    public static boolean isTbsCoreInited() {
        return false;
    }
}
