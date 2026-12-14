package com.pilipala.marcomovie;

import android.app.Activity;
import android.content.Context;
import android.content.res.Configuration;
import android.graphics.Insets;
import android.graphics.Rect;
import android.hardware.Sensor;
import android.hardware.SensorEvent;
import android.hardware.SensorEventListener;
import android.hardware.SensorManager;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import android.util.DisplayMetrics;
import android.view.DisplayCutout;
import android.view.View;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.view.WindowMetrics;
import com.pilipala.marcomovie.MobileWindowState.FoldFeatureInfo;
import com.pilipala.marcomovie.MobileWindowState.InsetsPx;
import com.pilipala.marcomovie.MobileWindowState.RectPx;
import com.pilipala.marcomovie.MobileWindowState.WindowSnapshot;
import java.lang.reflect.Field;
import java.lang.reflect.InvocationHandler;
import java.lang.reflect.Method;
import java.lang.reflect.Proxy;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Locale;

/**
 * Activity-scoped live window, inset, cutout, and {@code FoldingFeature} tracker (API 23-36 safe).
 *
 * <p>Uses API 30+ {@link WindowManager#getCurrentWindowMetrics()} with graceful API 23-29 fallback,
 * reads real OEM {@code androidx.window.extensions} (both v1 {@code Activity} and v2 {@code
 * Context} signatures, including {@code STATE_FLAT} hinges), falls back to legacy {@code
 * androidx.window.sidecar} and {@code Sensor.TYPE_HINGE_ANGLE}, deduplicates notifications via
 * {@link WindowSnapshot#equals(Object)}, and supports deterministic QA test overrides.
 */
final class MobileWindowTracker {
    interface Listener {
        void onWindowSnapshotChanged(WindowSnapshot snapshot);
    }

    private static final int TYPE_HINGE_ANGLE_SENSOR = 36;
    private static final int SIDECAR_POSTURE_HALF_OPENED = 2;
    private static final int SIDECAR_POSTURE_OPENED = 3;

    private final MainActivity a;
    private final List<Listener> listeners = new ArrayList<>();

    private boolean started;
    private boolean destroyed;

    private WindowSnapshot liveSnapshot;
    private WindowSnapshot testOverride;
    private WindowSnapshot lastDispatchedSnapshot;

    private boolean hasPlatformFoldProvider;
    private FoldFeatureInfo platformFoldFeature;
    private int sidecarState = FoldFeatureInfo.STATE_UNKNOWN;
    private RectPx sidecarRect;
    private int sidecarType = FoldFeatureInfo.TYPE_UNKNOWN;
    private boolean sensorHalfFolded;

    private View observedDecorView;
    private Object windowLayoutComponent;
    private Object windowLayoutConsumerProxy;
    private Object sidecarImpl;
    private Object sidecarCallbackProxy;
    private IBinder sidecarRegisteredToken;
    private View.OnAttachStateChangeListener sidecarAttachListener;
    private SensorManager sensorManager;
    private Sensor hingeSensor;
    private SensorEventListener hingeSensorListener;
    private boolean hingeSensorRegistered;

    private final View.OnLayoutChangeListener decorLayoutListener =
            (v, l, t, r, b, ol, ot, or, ob) -> {
                if (!destroyed && started) {
                    refreshNow();
                }
            };

    MobileWindowTracker(MainActivity activity) {
        this.a = activity;
    }

    /**
     * Checks whether a reflected {@code WindowLayoutComponent} method is a usable {@code
     * addWindowLayoutInfoListener} overload (supports both v1 {@code (Activity, Consumer)} and v2
     * {@code (Context, androidx.window.extensions.core.util.function.Consumer)}).
     */
    static boolean isCompatibleExtensionsAddMethod(Method m) {
        if (m == null || !"addWindowLayoutInfoListener".equals(m.getName())) return false;
        Class<?>[] pts = m.getParameterTypes();
        return pts.length == 2 && pts[0].isAssignableFrom(Activity.class) && pts[1].isInterface();
    }

    /**
     * Pure-JVM normalizer converting raw OEM {@code FoldingFeature} properties into an immutable
     * {@link FoldFeatureInfo}. Preserves {@code STATE_FLAT} hinges and folds and derives missing
     * orientation/separating/occlusion metadata using Jetpack WindowManager's hardware rules when
     * OEM extensions expose only {@code getBounds()}, {@code getState()}, and {@code getType()}.
     */
    static FoldFeatureInfo normalizeFoldFeature(
            RectPx bounds,
            int state,
            int type,
            Integer orientationOverride,
            Boolean separatingOverride,
            Integer occlusionOverride) {
        if (bounds == null) return FoldFeatureInfo.NONE;
        if (bounds.width() == 0 && bounds.height() == 0) return FoldFeatureInfo.NONE;

        int normState;
        if (state == FoldFeatureInfo.STATE_FLAT || state == FoldFeatureInfo.STATE_HALF_OPENED) {
            normState = state;
        } else {
            normState = FoldFeatureInfo.STATE_UNKNOWN;
        }

        int normType;
        if (type == FoldFeatureInfo.TYPE_FOLD || type == FoldFeatureInfo.TYPE_HINGE) {
            normType = type;
        } else {
            normType = FoldFeatureInfo.TYPE_UNKNOWN;
        }

        int normOrientation;
        if (orientationOverride != null
                && (orientationOverride == FoldFeatureInfo.ORIENTATION_VERTICAL
                        || orientationOverride == FoldFeatureInfo.ORIENTATION_HORIZONTAL)) {
            normOrientation = orientationOverride;
        } else {
            normOrientation =
                    bounds.width() > bounds.height()
                            ? FoldFeatureInfo.ORIENTATION_HORIZONTAL
                            : FoldFeatureInfo.ORIENTATION_VERTICAL;
        }

        boolean normSeparating;
        if (separatingOverride != null) {
            normSeparating = separatingOverride;
        } else {
            normSeparating =
                    normType == FoldFeatureInfo.TYPE_HINGE
                            || normState == FoldFeatureInfo.STATE_HALF_OPENED;
        }

        int normOcclusion;
        if (occlusionOverride != null
                && (occlusionOverride == FoldFeatureInfo.OCCLUSION_NONE
                        || occlusionOverride == FoldFeatureInfo.OCCLUSION_FULL)) {
            normOcclusion = occlusionOverride;
        } else {
            normOcclusion =
                    (bounds.width() > 0 && bounds.height() > 0)
                            ? FoldFeatureInfo.OCCLUSION_FULL
                            : FoldFeatureInfo.OCCLUSION_NONE;
        }

        return new FoldFeatureInfo(
                true, bounds, normOrientation, normState, normType, normSeparating, normOcclusion);
    }

    void start() {
        if (destroyed || started) return;
        started = true;
        attachDecorObserver();
        registerWindowExtensions();
        if (windowLayoutComponent == null) {
            registerSidecar();
        }
        registerHingeSensor();
        refreshNow();
    }

    void stop() {
        if (!started) return;
        started = false;
        detachDecorObserver();
        unregisterWindowExtensions();
        unregisterSidecar();
        unregisterHingeSensor();
    }

    void destroy() {
        if (destroyed) return;
        destroyed = true;
        stop();
        listeners.clear();
        testOverride = null;
    }

    void addListener(Listener l) {
        if (l == null || destroyed) return;
        if (!listeners.contains(l)) {
            listeners.add(l);
        }
    }

    void removeListener(Listener l) {
        if (l == null) return;
        listeners.remove(l);
    }

    void setTestOverride(WindowSnapshot override) {
        if (destroyed) return;
        testOverride = override;
        dispatchIfChanged(currentSnapshot());
    }

    void clearTestOverride() {
        if (destroyed) return;
        testOverride = null;
        liveSnapshot = captureLiveSnapshot();
        dispatchIfChanged(liveSnapshot);
    }

    WindowSnapshot currentSnapshot() {
        if (testOverride != null) return testOverride;
        if (liveSnapshot == null) {
            liveSnapshot = captureLiveSnapshot();
        }
        return liveSnapshot;
    }

    MobilePostureLayout.Spec computeSpec(
            int sideRailLeftPx, int sideRailRightPx, int topDockPx, int bottomDockPx) {
        return MobilePostureLayout.compute(
                currentSnapshot(), sideRailLeftPx, sideRailRightPx, topDockPx, bottomDockPx);
    }

    void refreshNow() {
        if (destroyed) return;
        WindowSnapshot captured = captureLiveSnapshot();
        liveSnapshot = captured;
        dispatchIfChanged(testOverride != null ? testOverride : captured);
    }

    private void dispatchIfChanged(WindowSnapshot effective) {
        if (destroyed || effective == null) return;
        if (effective.equals(lastDispatchedSnapshot)) return;
        lastDispatchedSnapshot = effective;
        if (listeners.isEmpty()) return;
        List<Listener> copy = new ArrayList<>(listeners);
        for (Listener l : copy) {
            if (destroyed) break;
            if (l != null) {
                try {
                    l.onWindowSnapshotChanged(effective);
                } catch (Throwable ignored) {
                }
            }
        }
    }

    private void attachDecorObserver() {
        try {
            Window w = a != null ? a.getWindow() : null;
            View decor = w != null ? w.getDecorView() : null;
            if (decor != null && decor != observedDecorView) {
                detachDecorObserver();
                observedDecorView = decor;
                decor.addOnLayoutChangeListener(decorLayoutListener);
            }
        } catch (Throwable ignored) {
        }
    }

    private void detachDecorObserver() {
        if (observedDecorView != null) {
            try {
                observedDecorView.removeOnLayoutChangeListener(decorLayoutListener);
            } catch (Throwable ignored) {
            }
            observedDecorView = null;
        }
    }

    private WindowSnapshot captureLiveSnapshot() {
        int widthPx = 0;
        int heightPx = 0;
        float density = 1f;
        float fontScale = 1f;
        InsetsPx systemBars = InsetsPx.EMPTY;
        InsetsPx displayCutout = InsetsPx.EMPTY;
        List<RectPx> cutoutBounds = Collections.emptyList();
        boolean inMultiWindow = false;
        boolean reducedMotion = false;

        if (a != null) {
            try {
                DisplayMetrics dm =
                        a.getResources() != null ? a.getResources().getDisplayMetrics() : null;
                Configuration cfg =
                        a.getResources() != null ? a.getResources().getConfiguration() : null;
                if (dm != null && dm.density > 0f) {
                    density = dm.density;
                }
                if (cfg != null && cfg.fontScale > 0f) {
                    fontScale = cfg.fontScale;
                } else if (dm != null && dm.density > 0f && dm.scaledDensity > 0f) {
                    fontScale = dm.scaledDensity / dm.density;
                }

                if (Build.VERSION.SDK_INT >= 24) {
                    inMultiWindow = a.isInMultiWindowMode();
                }
                reducedMotion = MobileMotion.isReduced(a);

                if (Build.VERSION.SDK_INT >= 30) {
                    WindowManager wm = a.getWindowManager();
                    if (wm != null) {
                        WindowMetrics metrics = wm.getCurrentWindowMetrics();
                        if (metrics != null) {
                            Rect b = metrics.getBounds();
                            if (b != null) {
                                widthPx = b.width();
                                heightPx = b.height();
                            }
                            WindowInsets wi = metrics.getWindowInsets();
                            if (wi != null) {
                                Insets sb = wi.getInsets(WindowInsets.Type.systemBars());
                                systemBars = new InsetsPx(sb.left, sb.top, sb.right, sb.bottom);
                                Insets dc = wi.getInsets(WindowInsets.Type.displayCutout());
                                displayCutout = new InsetsPx(dc.left, dc.top, dc.right, dc.bottom);
                                cutoutBounds = extractCutoutBoundsApi28(wi.getDisplayCutout());
                            }
                        }
                    }
                }

                // Fallback for API 23-29 or pre-attach zero bounds on API 30+.
                if (widthPx <= 0 || heightPx <= 0) {
                    View decor = a.getWindow() != null ? a.getWindow().getDecorView() : null;
                    if (decor != null && decor.getWidth() > 0 && decor.getHeight() > 0) {
                        widthPx = decor.getWidth();
                        heightPx = decor.getHeight();
                    } else if (a.root != null && a.root.getWidth() > 0 && a.root.getHeight() > 0) {
                        widthPx = a.root.getWidth();
                        heightPx = a.root.getHeight();
                    } else if (dm != null && dm.widthPixels > 0 && dm.heightPixels > 0) {
                        widthPx = dm.widthPixels;
                        heightPx = dm.heightPixels;
                    }
                }

                if (Build.VERSION.SDK_INT < 30) {
                    View decor = a.getWindow() != null ? a.getWindow().getDecorView() : null;
                    WindowInsets wi = decor != null ? decor.getRootWindowInsets() : null;
                    if (wi != null) {
                        @SuppressWarnings("deprecation")
                        int sl = wi.getSystemWindowInsetLeft();
                        @SuppressWarnings("deprecation")
                        int st = wi.getSystemWindowInsetTop();
                        @SuppressWarnings("deprecation")
                        int sr = wi.getSystemWindowInsetRight();
                        @SuppressWarnings("deprecation")
                        int sb = wi.getSystemWindowInsetBottom();
                        systemBars = new InsetsPx(sl, st, sr, sb);
                        if (Build.VERSION.SDK_INT >= 28) {
                            DisplayCutout cutout = wi.getDisplayCutout();
                            if (cutout != null) {
                                displayCutout =
                                        new InsetsPx(
                                                cutout.getSafeInsetLeft(),
                                                cutout.getSafeInsetTop(),
                                                cutout.getSafeInsetRight(),
                                                cutout.getSafeInsetBottom());
                                cutoutBounds = extractCutoutBoundsApi28(cutout);
                            }
                        }
                    } else {
                        systemBars =
                                new InsetsPx(
                                        0,
                                        Math.max(0, a.statusBarHeight()),
                                        0,
                                        Math.max(0, a.navigationBarHeight()));
                    }
                }
            } catch (Throwable ignored) {
            }
        }

        if (widthPx <= 0) widthPx = Math.round(390f * density);
        if (heightPx <= 0) heightPx = Math.round(844f * density);

        FoldFeatureInfo activeFold = resolveEffectiveFoldFeature(widthPx, heightPx);
        return new WindowSnapshot(
                widthPx,
                heightPx,
                density,
                fontScale,
                systemBars,
                displayCutout,
                cutoutBounds,
                activeFold,
                inMultiWindow,
                reducedMotion);
    }

    private static List<RectPx> extractCutoutBoundsApi28(DisplayCutout cutout) {
        if (Build.VERSION.SDK_INT < 28 || cutout == null) {
            return Collections.emptyList();
        }
        try {
            List<Rect> rects = cutout.getBoundingRects();
            if (rects == null || rects.isEmpty()) return Collections.emptyList();
            List<RectPx> out = new ArrayList<>(rects.size());
            for (Rect r : rects) {
                if (r != null && !r.isEmpty()) {
                    out.add(new RectPx(r.left, r.top, r.right, r.bottom));
                }
            }
            return out.isEmpty() ? Collections.emptyList() : out;
        } catch (Throwable ignored) {
            return Collections.emptyList();
        }
    }

    private FoldFeatureInfo resolveEffectiveFoldFeature(int widthPx, int heightPx) {
        if (platformFoldFeature != null) {
            return platformFoldFeature;
        }
        if (!hasPlatformFoldProvider && sensorHalfFolded && heightPx >= 360) {
            int halfY = heightPx / 2;
            return new FoldFeatureInfo(
                    true,
                    new RectPx(0, halfY, widthPx, halfY),
                    FoldFeatureInfo.ORIENTATION_HORIZONTAL,
                    FoldFeatureInfo.STATE_HALF_OPENED,
                    FoldFeatureInfo.TYPE_FOLD,
                    true,
                    FoldFeatureInfo.OCCLUSION_NONE);
        }
        return FoldFeatureInfo.NONE;
    }

    private void registerWindowExtensions() {
        if (a == null) return;
        try {
            Class<?> providerCls =
                    Class.forName("androidx.window.extensions.WindowExtensionsProvider");
            Method getExt = providerCls.getMethod("getWindowExtensions");
            Object ext = getExt.invoke(null);
            if (ext == null) return;
            Method getComp = ext.getClass().getMethod("getWindowLayoutComponent");
            Object comp = getComp.invoke(ext);
            if (comp == null) return;

            List<Method> v2Candidates = new ArrayList<>();
            List<Method> otherCandidates = new ArrayList<>();
            for (Method m : comp.getClass().getMethods()) {
                if (!isCompatibleExtensionsAddMethod(m)) continue;
                Class<?> consumerCls = m.getParameterTypes()[1];
                if (consumerCls.getName().contains("androidx.window.extensions.core")) {
                    v2Candidates.add(m);
                } else {
                    otherCandidates.add(m);
                }
            }
            List<Method> ordered = new ArrayList<>(v2Candidates.size() + otherCandidates.size());
            ordered.addAll(v2Candidates);
            ordered.addAll(otherCandidates);

            for (Method addMethod : ordered) {
                Class<?> consumerInterface = addMethod.getParameterTypes()[1];
                try {
                    Object proxy =
                            Proxy.newProxyInstance(
                                    consumerInterface.getClassLoader(),
                                    new Class<?>[] {consumerInterface},
                                    new InvocationHandler() {
                                        @Override
                                        public Object invoke(Object p, Method m, Object[] args) {
                                            String name = m.getName();
                                            if ("equals".equals(name)) {
                                                return args != null
                                                        && args.length == 1
                                                        && p == args[0];
                                            }
                                            if ("hashCode".equals(name)) {
                                                return System.identityHashCode(p);
                                            }
                                            if ("toString".equals(name)) {
                                                return "MobileWindowTracker$ExtensionsConsumer";
                                            }
                                            if ("accept".equals(name)
                                                    && args != null
                                                    && args.length == 1
                                                    && args[0] != null) {
                                                onWindowLayoutInfoReflective(args[0]);
                                            }
                                            return null;
                                        }
                                    });
                    addMethod.invoke(comp, a, proxy);
                    windowLayoutComponent = comp;
                    windowLayoutConsumerProxy = proxy;
                    hasPlatformFoldProvider = true;
                    return;
                } catch (Throwable ignored) {
                }
            }
        } catch (Throwable ignored) {
        }
    }

    private void unregisterWindowExtensions() {
        if (windowLayoutComponent != null && windowLayoutConsumerProxy != null) {
            try {
                for (Method m : windowLayoutComponent.getClass().getMethods()) {
                    if ("removeWindowLayoutInfoListener".equals(m.getName())
                            && m.getParameterTypes().length == 1
                            && m.getParameterTypes()[0].isInstance(windowLayoutConsumerProxy)) {
                        m.invoke(windowLayoutComponent, windowLayoutConsumerProxy);
                        break;
                    }
                }
            } catch (Throwable ignored) {
            }
        }
        windowLayoutComponent = null;
        windowLayoutConsumerProxy = null;
    }

    private void registerSidecar() {
        if (a == null) return;
        try {
            Class<?> providerCls = Class.forName("androidx.window.sidecar.SidecarProvider");
            Method getImpl = providerCls.getMethod("getSidecarImpl", Context.class);
            Object impl = getImpl.invoke(null, a);
            if (impl == null) return;

            Class<?> cbInterface =
                    Class.forName("androidx.window.sidecar.SidecarInterface$SidecarCallback");
            Object cbProxy =
                    Proxy.newProxyInstance(
                            cbInterface.getClassLoader(),
                            new Class<?>[] {cbInterface},
                            new InvocationHandler() {
                                @Override
                                public Object invoke(Object p, Method m, Object[] args) {
                                    String name = m.getName();
                                    if ("equals".equals(name)) {
                                        return args != null && args.length == 1 && p == args[0];
                                    }
                                    if ("hashCode".equals(name)) {
                                        return System.identityHashCode(p);
                                    }
                                    if ("toString".equals(name)) {
                                        return "MobileWindowTracker$SidecarCallback";
                                    }
                                    if (args != null && args.length >= 1) {
                                        onSidecarCallbackReflective(name, args);
                                    }
                                    return null;
                                }
                            });
            Method setCb = impl.getClass().getMethod("setSidecarCallback", cbInterface);
            setCb.invoke(impl, cbProxy);

            sidecarImpl = impl;
            sidecarCallbackProxy = cbProxy;
            hasPlatformFoldProvider = true;

            // Query initial device state immediately if supported.
            try {
                Method getDevState = impl.getClass().getMethod("getDeviceState");
                Object devState = getDevState.invoke(impl);
                if (devState != null) {
                    updateSidecarDeviceState(devState);
                }
            } catch (Throwable ignored) {
            }

            View decor = a.getWindow() != null ? a.getWindow().getDecorView() : null;
            IBinder token = decor != null ? decor.getWindowToken() : null;
            if (token != null) {
                attachSidecarToken(impl, token);
            } else if (decor != null) {
                sidecarAttachListener =
                        new View.OnAttachStateChangeListener() {
                            @Override
                            public void onViewAttachedToWindow(View v) {
                                v.removeOnAttachStateChangeListener(this);
                                sidecarAttachListener = null;
                                if (destroyed || !started || sidecarImpl == null) return;
                                IBinder attachedToken = v.getWindowToken();
                                if (attachedToken != null) {
                                    attachSidecarToken(sidecarImpl, attachedToken);
                                }
                            }

                            @Override
                            public void onViewDetachedFromWindow(View v) {}
                        };
                decor.addOnAttachStateChangeListener(sidecarAttachListener);
            }
        } catch (Throwable ignored) {
        }
    }

    private void attachSidecarToken(Object impl, IBinder token) {
        try {
            Method onAdded =
                    impl.getClass().getMethod("onWindowLayoutChangeListenerAdded", IBinder.class);
            onAdded.invoke(impl, token);
            sidecarRegisteredToken = token;
            try {
                Method getLayoutInfo =
                        impl.getClass().getMethod("getWindowLayoutInfo", IBinder.class);
                Object layoutInfo = getLayoutInfo.invoke(impl, token);
                if (layoutInfo != null) {
                    updateSidecarLayoutInfo(layoutInfo);
                }
            } catch (Throwable ignored) {
            }
            publishSidecarFeature();
        } catch (Throwable ignored) {
        }
    }

    private void unregisterSidecar() {
        if (sidecarAttachListener != null) {
            try {
                View decor =
                        a != null && a.getWindow() != null ? a.getWindow().getDecorView() : null;
                if (decor != null) {
                    decor.removeOnAttachStateChangeListener(sidecarAttachListener);
                }
            } catch (Throwable ignored) {
            }
            sidecarAttachListener = null;
        }
        if (sidecarImpl != null && sidecarRegisteredToken != null) {
            try {
                sidecarImpl
                        .getClass()
                        .getMethod("onWindowLayoutChangeListenerRemoved", IBinder.class)
                        .invoke(sidecarImpl, sidecarRegisteredToken);
            } catch (Throwable ignored) {
            }
        }
        sidecarRegisteredToken = null;
        sidecarImpl = null;
        sidecarCallbackProxy = null;
    }

    private void registerHingeSensor() {
        if (a == null || destroyed) return;
        unregisterHingeSensor();
        try {
            sensorManager = (SensorManager) a.getSystemService(Context.SENSOR_SERVICE);
            if (sensorManager == null) return;
            Sensor found = sensorManager.getDefaultSensor(TYPE_HINGE_ANGLE_SENSOR);
            if (found == null) {
                List<Sensor> all = sensorManager.getSensorList(Sensor.TYPE_ALL);
                if (all != null) {
                    for (Sensor s : all) {
                        if (s == null) continue;
                        String st = s.getStringType();
                        if (st != null && st.toLowerCase(Locale.ROOT).contains("hinge_angle")) {
                            found = s;
                            break;
                        }
                    }
                }
            }
            if (found == null) return;
            hingeSensor = found;
            hingeSensorListener =
                    new SensorEventListener() {
                        @Override
                        public void onSensorChanged(SensorEvent event) {
                            if (destroyed
                                    || !started
                                    || event == null
                                    || event.values == null
                                    || event.values.length == 0) {
                                return;
                            }
                            float deg = event.values[0];
                            boolean nextHalf =
                                    FoldableTabletopController.shouldEnterByHingeAngle(
                                            sensorHalfFolded, deg);
                            if (nextHalf != sensorHalfFolded) {
                                sensorHalfFolded = nextHalf;
                                postOnUi(() -> refreshNow());
                            }
                        }

                        @Override
                        public void onAccuracyChanged(Sensor sensor, int accuracy) {}
                    };
            hingeSensorRegistered =
                    sensorManager.registerListener(
                            hingeSensorListener, hingeSensor, SensorManager.SENSOR_DELAY_NORMAL);
        } catch (Throwable ignored) {
            hingeSensorRegistered = false;
        }
    }

    private void unregisterHingeSensor() {
        if (sensorManager != null && hingeSensorListener != null && hingeSensorRegistered) {
            try {
                sensorManager.unregisterListener(hingeSensorListener);
            } catch (Throwable ignored) {
            }
        }
        hingeSensorRegistered = false;
        hingeSensorListener = null;
    }

    private void onWindowLayoutInfoReflective(Object layoutInfo) {
        if (destroyed || layoutInfo == null) return;
        try {
            Method getFeatures = layoutInfo.getClass().getMethod("getDisplayFeatures");
            Object rawList = getFeatures.invoke(layoutInfo);
            FoldFeatureInfo best = null;
            if (rawList instanceof List<?>) {
                for (Object item : (List<?>) rawList) {
                    FoldFeatureInfo parsed = extractExtensionsFeature(item);
                    if (parsed == null || !parsed.present) continue;
                    if (best == null
                            || (!best.isActiveFoldOrHinge() && parsed.isActiveFoldOrHinge())) {
                        best = parsed;
                        if (best.isActiveFoldOrHinge()) break;
                    }
                }
            }
            final FoldFeatureInfo resolved = best;
            postOnUi(
                    () -> {
                        if (destroyed) return;
                        platformFoldFeature = resolved;
                        refreshNow();
                    });
        } catch (Throwable ignored) {
        }
    }

    private static FoldFeatureInfo extractExtensionsFeature(Object item) {
        if (item == null) return null;
        try {
            Method getBounds = item.getClass().getMethod("getBounds");
            Object rawBounds = getBounds.invoke(item);
            if (!(rawBounds instanceof Rect)) return null;
            Rect r = (Rect) rawBounds;
            RectPx bounds = new RectPx(r.left, r.top, r.right, r.bottom);

            Integer stateVal = invokeOptionalInt(item, "getState");
            Integer typeVal = invokeOptionalInt(item, "getType");
            if (stateVal == null && typeVal == null) {
                // Non-folding DisplayFeature (e.g. generic cutout feature).
                return null;
            }
            int state = stateVal != null ? stateVal : FoldFeatureInfo.STATE_UNKNOWN;
            int type = typeVal != null ? typeVal : FoldFeatureInfo.TYPE_UNKNOWN;
            Integer orientation = invokeOptionalOrientation(item);
            Boolean separating = invokeOptionalBoolean(item, "isSeparating");
            Integer occlusion = invokeOptionalOcclusion(item);

            return normalizeFoldFeature(bounds, state, type, orientation, separating, occlusion);
        } catch (Throwable ignored) {
            return null;
        }
    }

    private static Integer invokeOptionalInt(Object target, String methodName) {
        try {
            Method m = target.getClass().getMethod(methodName);
            Object v = m.invoke(target);
            if (v instanceof Integer) return (Integer) v;
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static Boolean invokeOptionalBoolean(Object target, String methodName) {
        try {
            Method m = target.getClass().getMethod(methodName);
            Object v = m.invoke(target);
            if (v instanceof Boolean) return (Boolean) v;
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static Integer invokeOptionalOrientation(Object target) {
        try {
            Method m = target.getClass().getMethod("getOrientation");
            Object v = m.invoke(target);
            if (v instanceof Integer) {
                return (Integer) v;
            }
            if (v != null) {
                String s = v.toString().toUpperCase(Locale.ROOT);
                if (s.contains("VERTICAL")) return FoldFeatureInfo.ORIENTATION_VERTICAL;
                if (s.contains("HORIZONTAL")) return FoldFeatureInfo.ORIENTATION_HORIZONTAL;
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private static Integer invokeOptionalOcclusion(Object target) {
        try {
            Method m = target.getClass().getMethod("getOcclusionType");
            Object v = m.invoke(target);
            if (v instanceof Integer) {
                return (Integer) v;
            }
            if (v != null) {
                String s = v.toString().toUpperCase(Locale.ROOT);
                if (s.contains("FULL")) return FoldFeatureInfo.OCCLUSION_FULL;
                if (s.contains("NONE")) return FoldFeatureInfo.OCCLUSION_NONE;
            }
        } catch (Throwable ignored) {
        }
        return null;
    }

    private void onSidecarCallbackReflective(String methodName, Object[] args) {
        if (destroyed) return;
        try {
            if ("onDeviceStateChanged".equals(methodName) && args[0] != null) {
                updateSidecarDeviceState(args[0]);
            } else if ("onWindowLayoutChanged".equals(methodName)
                    && args.length >= 2
                    && args[1] != null) {
                updateSidecarLayoutInfo(args[1]);
            }
            publishSidecarFeature();
        } catch (Throwable ignored) {
        }
    }

    private void updateSidecarDeviceState(Object devState) {
        try {
            Field f = devState.getClass().getField("posture");
            Object posture = f.get(devState);
            if (posture instanceof Integer) {
                int p = (Integer) posture;
                if (p == SIDECAR_POSTURE_HALF_OPENED) {
                    sidecarState = FoldFeatureInfo.STATE_HALF_OPENED;
                } else if (p == SIDECAR_POSTURE_OPENED) {
                    sidecarState = FoldFeatureInfo.STATE_FLAT;
                } else {
                    sidecarState = FoldFeatureInfo.STATE_UNKNOWN;
                }
            }
        } catch (Throwable ignored) {
        }
    }

    private void updateSidecarLayoutInfo(Object layoutInfo) {
        try {
            Field f = layoutInfo.getClass().getField("displayFeatures");
            Object features = f.get(layoutInfo);
            RectPx foundRect = null;
            int foundType = FoldFeatureInfo.TYPE_UNKNOWN;
            if (features instanceof List<?>) {
                for (Object item : (List<?>) features) {
                    if (item == null) continue;
                    Method getRect = item.getClass().getMethod("getRect");
                    Object r = getRect.invoke(item);
                    if (r instanceof Rect) {
                        Rect rect = (Rect) r;
                        foundRect = new RectPx(rect.left, rect.top, rect.right, rect.bottom);
                        Integer t = invokeOptionalInt(item, "getType");
                        foundType = t != null ? t : FoldFeatureInfo.TYPE_FOLD;
                        break;
                    }
                }
            }
            sidecarRect = foundRect;
            sidecarType = foundType;
        } catch (Throwable ignored) {
        }
    }

    private void publishSidecarFeature() {
        final FoldFeatureInfo feature =
                sidecarRect != null
                        ? normalizeFoldFeature(
                                sidecarRect, sidecarState, sidecarType, null, null, null)
                        : null;
        postOnUi(
                () -> {
                    if (destroyed) return;
                    platformFoldFeature = feature;
                    refreshNow();
                });
    }

    private void postOnUi(Runnable task) {
        if (destroyed || task == null) return;
        try {
            if (Looper.myLooper() == Looper.getMainLooper()) {
                task.run();
                return;
            }
        } catch (Throwable ignored) {
        }
        if (a != null && a.ui != null) {
            a.ui.post(task);
        } else {
            new Handler(Looper.getMainLooper()).post(task);
        }
    }
}
