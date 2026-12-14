package com.pilipala.marcomovie;

import android.app.Activity;
import android.app.UiModeManager;
import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.SurfaceTexture;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.view.*;
import android.widget.FrameLayout;

/** SurfaceView preserves the decoder's HDR output; TextureView remains an explicit fallback. */
final class VideoOutput extends FrameLayout
        implements com.pilipala.glass.GlassworkSurface.FrameSource {
    interface Listener {
        void available(Surface surface);

        default void resized(int width, int height) {}

        void destroyed();
    }

    static final class RetainedSurface {
        final SurfaceTexture surfaceTexture;
        final Surface surface;
        private boolean detachedFromHost;
        private boolean consumed;
        private boolean released;

        RetainedSurface(SurfaceTexture surfaceTexture, Surface surface) {
            this.surfaceTexture = surfaceTexture;
            this.surface = surface;
        }

        void markDetachedFromHost() {
            this.detachedFromHost = true;
        }

        boolean isReadyForAdoption() {
            if (released
                    || consumed
                    || !detachedFromHost
                    || surfaceTexture == null
                    || surface == null) {
                return false;
            }
            if (!surface.isValid()) return false;
            if (Build.VERSION.SDK_INT >= 26 && surfaceTexture.isReleased()) return false;
            return true;
        }

        void markConsumed() {
            this.consumed = true;
        }

        void releaseIfUnconsumed() {
            if (consumed || released) return;
            released = true;
            try {
                if (surface != null) surface.release();
            } catch (Throwable ignored) {
            }
            try {
                if (surfaceTexture != null) {
                    if (Build.VERSION.SDK_INT < 26 || !surfaceTexture.isReleased()) {
                        surfaceTexture.release();
                    }
                }
            } catch (Throwable ignored) {
            }
        }
    }

    private Listener listener;
    private Surface current;
    private RetainedSurface outgoingHandoff;
    private final TextureView texture;
    private SurfaceView surfaceView;
    private final boolean tvDevice;
    private volatile boolean hdrContent;
    private Bitmap glassFrame;
    private boolean framePending, advancing;
    private long frameAt;
    private int frameGeneration;
    private final java.util.ArrayList<Runnable> frameWaiters = new java.util.ArrayList<>();
    private final Paint glassPaint = new Paint(Paint.FILTER_BITMAP_FLAG);

    static boolean detectTvContext(Context context) {
        if (context instanceof MainActivity) {
            return ((MainActivity) context).isTvDevice();
        }
        if (context == null) return false;
        try {
            UiModeManager ui = (UiModeManager) context.getSystemService(Context.UI_MODE_SERVICE);
            if (ui != null && ui.getCurrentModeType() == Configuration.UI_MODE_TYPE_TELEVISION) {
                return true;
            }
            return context.getPackageManager() != null
                    && context.getPackageManager().hasSystemFeature("android.software.leanback");
        } catch (Throwable ignored) {
            return false;
        }
    }

    static boolean displaySupportsHdr(Context context) {
        if (context == null || Build.VERSION.SDK_INT < 24) return false;
        try {
            WindowManager wm = (WindowManager) context.getSystemService(Context.WINDOW_SERVICE);
            if (wm == null) return false;
            Display display = wm.getDefaultDisplay();
            if (display == null) return false;
            Display.HdrCapabilities caps = display.getHdrCapabilities();
            if (caps == null) return false;
            int[] types = caps.getSupportedHdrTypes();
            return types != null && types.length > 0;
        } catch (Throwable ignored) {
            return false;
        }
    }

    static boolean displaySupportsWideColorGamut(Context context) {
        if (context == null || Build.VERSION.SDK_INT < 26) return false;
        try {
            WindowManager wm = (WindowManager) context.getSystemService(Context.WINDOW_SERVICE);
            if (wm == null) return false;
            Display display = wm.getDefaultDisplay();
            return display != null && display.isWideColorGamut();
        } catch (Throwable ignored) {
            return false;
        }
    }

    /**
     * Pure-JVM policy for Activity window {@code COLOR_MODE_HDR}. On Android TV, {@link
     * SurfaceView} passes HDR10 / HLG / DV dataspace directly through HWC video planes; switching
     * the RGBA UI Activity window to {@code COLOR_MODE_HDR} on TV panels that only expose {@code
     * ColorMode::NATIVE} (e.g., Amlogic Android 9 MiTV) triggers mixed GPU composition and visible
     * HDR/SDR color flashing whenever HUD overlays invalidate.
     */
    static boolean shouldRequestWindowHdrColorMode(
            int sdkInt,
            boolean tvDevice,
            boolean hdrSurfaceActive,
            boolean displaySupportsHdr,
            boolean displayWideColorGamut) {
        if (sdkInt < 26 || !hdrSurfaceActive || !displaySupportsHdr) return false;
        if (tvDevice) return false;
        return displayWideColorGamut;
    }

    static void setWindowHdrMode(Activity activity, boolean enableHdr) {
        if (activity == null || Build.VERSION.SDK_INT < 26) return;
        try {
            Window window = activity.getWindow();
            if (window == null) return;
            boolean wantHdr =
                    shouldRequestWindowHdrColorMode(
                            Build.VERSION.SDK_INT,
                            detectTvContext(activity),
                            enableHdr,
                            displaySupportsHdr(activity),
                            displaySupportsWideColorGamut(activity));
            int desired =
                    wantHdr
                            ? 2 /* ActivityInfo.COLOR_MODE_HDR */
                            : 0 /* ActivityInfo.COLOR_MODE_DEFAULT */;
            WindowManager.LayoutParams attrs = window.getAttributes();
            if (attrs != null && attrs.getColorMode() != desired) {
                window.setColorMode(desired);
            }
        } catch (Throwable ignored) {
        }
    }

    VideoOutput(Context context, boolean compatible) {
        this(context, compatible, null);
    }

    VideoOutput(Context context, boolean compatible, RetainedSurface adopted) {
        super(context);
        this.tvDevice = detectTvContext(context);
        setTag("video-output");
        setFocusable(false);
        boolean useTexture =
                compatible
                        || Build.VERSION.SDK_INT < 24
                        || (adopted != null && adopted.isReadyForAdoption());
        if (useTexture) {
            texture = new TextureView(context);
            addView(texture, new LayoutParams(-1, -1));
            texture.setSurfaceTextureListener(
                    new TextureView.SurfaceTextureListener() {
                        public void onSurfaceTextureAvailable(SurfaceTexture value, int w, int h) {
                            if (current == null) {
                                ready(new Surface(value));
                            } else if (listener != null && w > 0 && h > 0) {
                                listener.resized(w, h);
                            }
                        }

                        public void onSurfaceTextureSizeChanged(
                                SurfaceTexture value, int w, int h) {
                            if (listener != null) listener.resized(w, h);
                        }

                        public boolean onSurfaceTextureDestroyed(SurfaceTexture value) {
                            RetainedSurface handoff = outgoingHandoff;
                            if (handoff != null && handoff.surfaceTexture == value) {
                                outgoingHandoff = null;
                                handoff.markDetachedFromHost();
                                current = null;
                                return false;
                            }
                            gone();
                            return true;
                        }

                        public void onSurfaceTextureUpdated(SurfaceTexture value) {}
                    });
            if (adopted != null && adopted.isReadyForAdoption()) {
                try {
                    texture.setSurfaceTexture(adopted.surfaceTexture);
                    adopted.markConsumed();
                    current = adopted.surface;
                } catch (Throwable error) {
                    AppLog.w(
                            "VideoOutput",
                            "Failed to adopt retained SurfaceTexture; using fresh surface",
                            error);
                    adopted.releaseIfUnconsumed();
                }
            }
        } else {
            if (adopted != null) {
                adopted.releaseIfUnconsumed();
            }
            texture = null;
            SurfaceView surface = new SurfaceView(context);
            surfaceView = surface;
            addView(surface, new LayoutParams(-1, -1));
            surface.getHolder()
                    .addCallback(
                            new SurfaceHolder.Callback() {
                                public void surfaceCreated(SurfaceHolder holder) {
                                    ready(holder.getSurface());
                                }

                                public void surfaceChanged(
                                        SurfaceHolder holder, int format, int w, int h) {
                                    if (listener != null) listener.resized(w, h);
                                }

                                public void surfaceDestroyed(SurfaceHolder holder) {
                                    gone();
                                }
                            });
        }
    }

    /**
     * Detaches this TextureView from its parent while keeping the underlying {@link
     * SurfaceTexture} and {@link Surface} alive so a receiving {@link VideoOutput} can adopt it
     * via {@link TextureView#setSurfaceTexture(SurfaceTexture)} without triggering {@code
     * MpvPlayer.setSurface(null)} / {@code vo="null"} decoder re-initialization.
     */
    RetainedSurface detachTextureForHandoff() {
        if (texture == null || current == null || !current.isValid()) return null;
        SurfaceTexture st = texture.getSurfaceTexture();
        if (st == null) return null;
        if (Build.VERSION.SDK_INT >= 26 && st.isReleased()) return null;
        RetainedSurface retained = new RetainedSurface(st, current);
        outgoingHandoff = retained;
        listener = null;
        ViewParent parent = getParent();
        if (parent instanceof ViewGroup) {
            ((ViewGroup) parent).removeView(this);
        }
        if (!retained.isReadyForAdoption()) {
            outgoingHandoff = null;
            return null;
        }
        return retained;
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        if (texture != null
                && current != null
                && current.isValid()
                && w > 0
                && h > 0
                && listener != null) {
            listener.resized(w, h);
        }
    }

    void listen(Listener value) {
        listener = value;
        if (listener != null && current != null && current.isValid()) {
            listener.available(current);
            if (getWidth() > 0 && getHeight() > 0) {
                listener.resized(getWidth(), getHeight());
            }
        }
    }

    private void ready(Surface value) {
        current = value;
        if (listener != null) listener.available(value);
    }

    private void gone() {
        frameGeneration++;
        glassFrame = null;
        framePending = false;
        finishGlassFrame();
        Surface old = current;
        current = null;
        if (listener != null) listener.destroyed();
        if (texture != null && old != null) old.release();
    }

    boolean supportsPicture() {
        return texture != null;
    }

    boolean usesSurfaceView() {
        return surfaceView != null;
    }

    void setHdrContent(boolean hdr) {
        if (this.hdrContent == hdr) return;
        this.hdrContent = hdr;
        if (hdr && surfaceView != null) {
            glassFrame = null;
        }
    }

    String outputName() {
        return texture == null ? "SurfaceView · 保真输出" : "TextureView · 兼容输出";
    }

    void picture(int preset) {
        if (texture != null) PlaybackEffects.picture(texture, preset);
    }

    void setFrameAdvancing(boolean value) {
        if (advancing == value) return;
        advancing = value;
        if (!(tvDevice || hdrContent)) {
            com.pilipala.glass.GlassworkSurface.invalidateBackdrop(this);
        }
    }

    public boolean glassFrameAdvancing() {
        if (tvDevice || hdrContent) {
            return false;
        }
        return advancing && current != null;
    }

    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private void replaceGlassFrame(Bitmap next) {
        Bitmap prev = glassFrame;
        glassFrame = next;
        if (prev != null && prev != next && !prev.isRecycled()) {
            prev.recycle();
        }
    }

    @Override
    protected void onDetachedFromWindow() {
        frameGeneration++;
        framePending = false;
        replaceGlassFrame(null);
        finishGlassFrame();
        super.onDetachedFromWindow();
    }

    /** All visible controls share one bounded readback per 100 ms. */
    public void prepareGlassFrame(Runnable ready) {
        if (tvDevice || hdrContent) {
            replaceGlassFrame(null);
            ready.run();
            return;
        }
        long now = android.os.SystemClock.uptimeMillis();
        if (current == null
                || !current.isValid()
                || getWidth() <= 0
                || getHeight() <= 0
                || (frameAt > 0 && now - frameAt < 100)) {
            ready.run();
            return;
        }
        frameWaiters.add(ready);
        if (framePending) return;
        framePending = true;
        final int token = frameGeneration;
        double scale =
                Math.min(
                        1,
                        Math.min(
                                320.0 / Math.max(getWidth(), getHeight()),
                                Math.sqrt(57600.0 / ((double) getWidth() * getHeight()))));
        final int targetW = Math.max(1, (int) (getWidth() * scale));
        final int targetH = Math.max(1, (int) (getHeight() * scale));
        final Bitmap frame;
        try {
            frame = Bitmap.createBitmap(targetW, targetH, Bitmap.Config.ARGB_8888);
        } catch (OutOfMemoryError oom) {
            replaceGlassFrame(null);
            frameAt = now;
            framePending = false;
            finishGlassFrame();
            return;
        }
        if (texture != null) {
            try {
                replaceGlassFrame(texture.getBitmap(frame));
                frameAt = now;
            } catch (RuntimeException unavailable) {
                frame.recycle();
                replaceGlassFrame(null);
            }
            frameAt = now;
            framePending = false;
            finishGlassFrame();
        } else if (Build.VERSION.SDK_INT >= 24 && surfaceView != null) {
            try {
                PixelCopy.request(
                        surfaceView,
                        frame,
                        result -> {
                            if (token != frameGeneration) {
                                frame.recycle();
                                return;
                            }
                            if (result == PixelCopy.SUCCESS) {
                                replaceGlassFrame(frame);
                            } else {
                                frame.recycle();
                                replaceGlassFrame(null);
                            }
                            frameAt = android.os.SystemClock.uptimeMillis();
                            framePending = false;
                            finishGlassFrame();
                        },
                        mainHandler);
            } catch (RuntimeException unavailable) {
                frame.recycle();
                replaceGlassFrame(null);
                frameAt = now;
                framePending = false;
                finishGlassFrame();
            }
        } else {
            frame.recycle();
            framePending = false;
            finishGlassFrame();
        }
    }

    private void finishGlassFrame() {
        java.util.ArrayList<Runnable> callbacks = new java.util.ArrayList<>(frameWaiters);
        frameWaiters.clear();
        for (Runnable callback : callbacks) callback.run();
    }

    @Override
    public void draw(Canvas canvas) {
        if (com.pilipala.glass.GlassworkSurface.isCapturingBackdrop()) {
            if (glassFrame != null && !glassFrame.isRecycled())
                canvas.drawBitmap(
                        glassFrame, null, new Rect(0, 0, getWidth(), getHeight()), glassPaint);
            else canvas.drawColor(com.pilipala.glass.GlassworkMaterial.DARK_TINT);
            return;
        }
        super.draw(canvas);
    }
}
