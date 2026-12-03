// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.test;

import android.app.Activity;
import android.app.Instrumentation;
import android.content.Context;
import android.os.Bundle;

/** Instrumentation for a fresh, development-signed companion on the CI emulator. */
public final class GatewaySetup extends Instrumentation {
    @Override public void onCreate(Bundle args) {
        super.onCreate(args);
        String token = args.getString("token");
        boolean ready = token != null && token.length() >= 16 &&
                getTargetContext().getSharedPreferences("movie", Context.MODE_PRIVATE).edit()
                        .putString("spider_gateway_token", token).putBoolean("spider_gateway_enabled", true).commit();
        finish(ready ? Activity.RESULT_OK : Activity.RESULT_CANCELED, new Bundle());
    }
}
