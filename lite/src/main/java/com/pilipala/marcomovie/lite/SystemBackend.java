// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie.lite;

import android.content.Context;
import android.media.MediaPlayer;
import android.net.Uri;
import android.os.Build;
import android.view.SurfaceHolder;
import java.lang.reflect.Method;
import java.util.Map;

public final class SystemBackend implements LitePlayer {
    private final MediaPlayer player = new MediaPlayer();
    private volatile boolean released;

    public void open(
            Context context,
            String address,
            Map<String, String> headers,
            SurfaceHolder holder,
            final Listener listener)
            throws Exception {
        player.setDisplay(holder);
        player.setOnPreparedListener(
                new MediaPlayer.OnPreparedListener() {
                    public void onPrepared(MediaPlayer p) {
                        if (!released) listener.prepared();
                    }
                });
        player.setOnErrorListener(
                new MediaPlayer.OnErrorListener() {
                    public boolean onError(MediaPlayer p, int what, int extra) {
                        if (!released) listener.error(what, extra);
                        return true;
                    }
                });
        player.setOnVideoSizeChangedListener(
                new MediaPlayer.OnVideoSizeChangedListener() {
                    public void onVideoSizeChanged(MediaPlayer p, int w, int h) {
                        if (!released) listener.size(w, h);
                    }
                });
        player.setOnCompletionListener(
                new MediaPlayer.OnCompletionListener() {
                    public void onCompletion(MediaPlayer p) {
                        if (!released) listener.completed();
                    }
                });
        player.setDataSource(context, Uri.parse(address), headers);
        player.prepareAsync();
    }

    public void start() {
        if (!released) player.start();
    }

    public void pause() {
        if (!released) player.pause();
    }

    public void release() {
        if (!released) {
            released = true;
            try {
                player.release();
            } catch (Throwable ignored) {
            }
        }
    }

    public void seekTo(int position) {
        if (!released) player.seekTo(position);
    }

    public boolean isPlaying() {
        return !released && player.isPlaying();
    }

    public int getCurrentPosition() {
        return released ? 0 : player.getCurrentPosition();
    }

    public int getDuration() {
        return released ? 0 : player.getDuration();
    }

    public String name() {
        return "系统解码";
    }

    public boolean supportsSpeed() {
        return Build.VERSION.SDK_INT >= 23;
    }

    public boolean setSpeed(float speed) {
        if (released || Build.VERSION.SDK_INT < 23) return false;
        try {
            Method getParams = MediaPlayer.class.getMethod("getPlaybackParams");
            Object params = getParams.invoke(player);
            if (params == null) {
                Class<?> cls = Class.forName("android.media.PlaybackParams");
                params = cls.newInstance();
            }
            Method setSpd = params.getClass().getMethod("setSpeed", float.class);
            setSpd.invoke(params, Float.valueOf(speed));
            Method setParams =
                    MediaPlayer.class.getMethod("setPlaybackParams", params.getClass());
            setParams.invoke(player, params);
            return true;
        } catch (Throwable ignored) {
            return false;
        }
    }
}
