"""Compile real Android Java sources and run M4-R5 (R5.1/R5.2/R5.3) regression checks."""

from pathlib import Path
import os
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from android_compile_support import SUFFIX, compile_real_android_sources, ensure_android_jar, resolve_jdk_bin

ROOT = Path(__file__).resolve().parents[2]
JDK = resolve_jdk_bin()

EXTRA_RUNTIME_STUBS = {
    "android/os/Build.java": """package android.os;

public class Build {
    public static class VERSION {
        public static int SDK_INT = 34;
    }
}
""",
    "android/os/IBinder.java": """package android.os;

public interface IBinder {}
""",
    "android/os/Looper.java": """package android.os;

public class Looper {
    private static final Looper MAIN = new Looper();

    public static Looper getMainLooper() {
        return MAIN;
    }
}
""",
    "android/os/SystemClock.java": """package android.os;

public class SystemClock {
    private static long fakeUptimeMs = 1000L;

    public static void advanceUptimeMs(long deltaMs) {
        fakeUptimeMs += deltaMs;
    }

    public static long uptimeMillis() {
        return fakeUptimeMs;
    }

    public static long elapsedRealtime() {
        return fakeUptimeMs;
    }

    public static long elapsedRealtimeNanos() {
        return fakeUptimeMs * 1_000_000L;
    }
}
""",
    "android/os/Handler.java": """package android.os;

import java.util.ArrayList;
import java.util.List;

public class Handler {
    private static final List<Runnable> QUEUE = new ArrayList<>();
    private static final List<Runnable> DELAYED = new ArrayList<>();

    public Handler() {}

    public Handler(Looper looper) {}

    public boolean post(Runnable r) {
        if (r == null) return false;
        synchronized (QUEUE) {
            QUEUE.add(r);
        }
        return true;
    }

    public boolean postDelayed(Runnable r, long delayMillis) {
        if (r == null) return false;
        synchronized (DELAYED) {
            DELAYED.add(r);
        }
        return true;
    }

    public void removeCallbacks(Runnable r) {
        if (r == null) return;
        synchronized (QUEUE) {
            while (QUEUE.remove(r)) {}
        }
        synchronized (DELAYED) {
            while (DELAYED.remove(r)) {}
        }
    }

    public static void clearPending() {
        synchronized (QUEUE) {
            QUEUE.clear();
        }
        synchronized (DELAYED) {
            DELAYED.clear();
        }
    }

    public static int flushDelayedOnce() {
        List<Runnable> batch;
        synchronized (DELAYED) {
            batch = new ArrayList<>(DELAYED);
            DELAYED.clear();
        }
        for (Runnable r : batch) {
            r.run();
        }
        return batch.size();
    }

    public static int flushPending() {
        int executed = 0;
        while (true) {
            List<Runnable> batch;
            synchronized (QUEUE) {
                if (QUEUE.isEmpty()) break;
                batch = new ArrayList<>(QUEUE);
                QUEUE.clear();
            }
            for (Runnable r : batch) {
                r.run();
                executed++;
            }
        }
        return executed;
    }
}
""",
    "android/R.java": """package android;

public final class R {
    public static final class attr {
        public static final int state_focused = 0x0101009c;
        public static final int state_pressed = 0x010100a7;
        public static final int state_checked = 0x010100a0;
    }

    public static final class id {
        public static final int content = 0x01020002;
        public static final int button1 = 0x01020019;
        public static final int button2 = 0x0102001a;
        public static final int button3 = 0x0102001b;
        public static final int edit = 0x01020003;
        public static final int checkbox = 0x01020001;
        public static final int title = 0x01020016;
        public static final int message = 0x0102000b;
        public static final int icon = 0x01020006;
    }

    public static final class color {
        public static final int transparent = 0x0106000d;
    }
}
""",
    "android/graphics/Color.java": """package android.graphics;

public class Color {
    public static final int TRANSPARENT = 0;
    public static final int BLACK = 0xff000000;
    public static final int WHITE = 0xffffffff;

    public static int alpha(int color) {
        return (color >>> 24) & 0xff;
    }

    public static int red(int color) {
        return (color >>> 16) & 0xff;
    }

    public static int green(int color) {
        return (color >>> 8) & 0xff;
    }

    public static int blue(int color) {
        return color & 0xff;
    }
}
""",
    "android/graphics/ColorFilter.java": """package android.graphics;

public class ColorFilter {}
""",
    "android/graphics/PixelFormat.java": """package android.graphics;

public class PixelFormat {
    public static final int TRANSLUCENT = -3;
}
""",
    "android/graphics/Rect.java": """package android.graphics;

public class Rect {
    public int left;
    public int top;
    public int right;
    public int bottom;

    public Rect() {}

    public Rect(int left, int top, int right, int bottom) {
        set(left, top, right, bottom);
    }

    public void set(int left, int top, int right, int bottom) {
        this.left = left;
        this.top = top;
        this.right = right;
        this.bottom = bottom;
    }

    public int width() {
        return right - left;
    }

    public int height() {
        return bottom - top;
    }

    public void offset(int dx, int dy) {
        left += dx;
        right += dx;
        top += dy;
        bottom += dy;
    }
}
""",
    "android/graphics/RectF.java": """package android.graphics;

public class RectF {
    public float left;
    public float top;
    public float right;
    public float bottom;

    public RectF() {}

    public RectF(float left, float top, float right, float bottom) {
        set(left, top, right, bottom);
    }

    public void set(float left, float top, float right, float bottom) {
        this.left = left;
        this.top = top;
        this.right = right;
        this.bottom = bottom;
    }

    public float width() {
        return right - left;
    }

    public float height() {
        return bottom - top;
    }

    public float centerY() {
        return (top + bottom) * 0.5f;
    }
}
""",
    "android/graphics/Matrix.java": """package android.graphics;

public class Matrix {
    public enum ScaleToFit { FILL, START, CENTER, END }
}
""",
    "android/graphics/Shader.java": """package android.graphics;

public class Shader {
    public enum TileMode { CLAMP, REPEAT, MIRROR }
}
""",
    "android/graphics/Bitmap.java": """package android.graphics;

public class Bitmap {
    public enum Config { ARGB_8888 }

    private final int width;
    private final int height;
    private boolean recycled;

    private Bitmap(int width, int height) {
        this.width = width;
        this.height = height;
    }

    public static Bitmap createBitmap(int width, int height, Config config) {
        return new Bitmap(width, height);
    }

    public static Bitmap createBitmap(int[] colors, int width, int height, Config config) {
        return new Bitmap(width, height);
    }

    public int getWidth() { return width; }
    public int getHeight() { return height; }
    public int getByteCount() { return width * height * 4; }
    public boolean isRecycled() { return recycled; }
    public void recycle() { recycled = true; }
}
""",
    "android/graphics/Paint.java": """package android.graphics;

public class Paint {
    public static final int ANTI_ALIAS_FLAG = 1;

    public enum Style { FILL, STROKE, FILL_AND_STROKE }
    public enum Align { LEFT, CENTER, RIGHT }

    public static class FontMetrics {
        public float ascent = -10f;
        public float descent = 3f;
    }

    private Style style = Style.FILL;
    private int color;
    private float textSize = 14f;
    private float strokeWidth = 1f;
    private final FontMetrics fm = new FontMetrics();

    public Paint() {}
    public Paint(int flags) {}

    public void setStyle(Style style) { this.style = style; }
    public Style getStyle() { return style; }
    public void setColor(int color) { this.color = color; }
    public int getColor() { return color; }
    public void setStrokeWidth(float width) { this.strokeWidth = width; }
    public float getStrokeWidth() { return strokeWidth; }
    public Typeface setTypeface(Typeface typeface) { return typeface; }
    public void setTextAlign(Align align) {}
    public void setTextSize(float textSize) { this.textSize = textSize; }
    public float getTextSize() { return textSize; }
    public FontMetrics getFontMetrics() { return fm; }
    public float measureText(String text) { return text == null ? 0f : text.length() * textSize; }
}
""",
    "android/graphics/Canvas.java": """package android.graphics;

public class Canvas {
    public int fillRoundRectCount;
    public int strokeRoundRectCount;
    public int drawCircleCount;
    public int drawTextCount;
    public String lastText;
    public int lastFillColor;

    public Canvas() {}
    public Canvas(Bitmap bitmap) {}

    public void drawRoundRect(RectF rect, float rx, float ry, Paint paint) {
        if (paint != null && paint.getStyle() == Paint.Style.STROKE) {
            strokeRoundRectCount++;
        } else {
            fillRoundRectCount++;
            if (paint != null) lastFillColor = paint.getColor();
        }
    }

    public void drawCircle(float cx, float cy, float radius, Paint paint) {
        drawCircleCount++;
    }

    public void drawText(String text, float x, float y, Paint paint) {
        drawTextCount++;
        lastText = text;
    }

    public int save() { return 1; }
    public void restoreToCount(int saveCount) {}
}
""",
    "android/graphics/drawable/Drawable.java": """package android.graphics.drawable;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Rect;

public abstract class Drawable {
    public abstract static class ConstantState {
        public abstract Drawable newDrawable();
    }

    private final Rect bounds = new Rect();
    private int[] state = new int[0];

    public Rect getBounds() { return bounds; }
    public void setBounds(int l, int t, int r, int b) { bounds.set(l, t, r, b); }
    public boolean isStateful() { return false; }
    public boolean setState(int[] stateSet) {
        this.state = stateSet == null ? new int[0] : stateSet;
        return onStateChange(this.state);
    }
    public int[] getState() { return state; }
    protected boolean onStateChange(int[] state) { return false; }
    public void invalidateSelf() {}
    public int getIntrinsicWidth() { return -1; }
    public int getIntrinsicHeight() { return -1; }
    public ConstantState getConstantState() { return null; }
    public abstract void draw(Canvas canvas);
    public abstract void setAlpha(int alpha);
    public abstract void setColorFilter(ColorFilter colorFilter);
    public abstract int getOpacity();
}
""",
    "android/graphics/drawable/ColorDrawable.java": """package android.graphics.drawable;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.PixelFormat;

public class ColorDrawable extends Drawable {
    private int color;
    public ColorDrawable() {}
    public ColorDrawable(int color) { this.color = color; }
    public int getColor() { return color; }
    @Override public void draw(Canvas canvas) {}
    @Override public void setAlpha(int alpha) {}
    @Override public void setColorFilter(ColorFilter cf) {}
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
""",
    "android/graphics/drawable/BitmapDrawable.java": """package android.graphics.drawable;

import android.content.res.Resources;
import android.graphics.Bitmap;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.PixelFormat;

public class BitmapDrawable extends Drawable {
    private final Bitmap bitmap;
    public BitmapDrawable(Bitmap bitmap) { this.bitmap = bitmap; }
    public BitmapDrawable(Resources res, Bitmap bitmap) { this.bitmap = bitmap; }
    public Bitmap getBitmap() { return bitmap; }
    @Override public int getIntrinsicWidth() { return bitmap == null ? -1 : bitmap.getWidth(); }
    @Override public int getIntrinsicHeight() { return bitmap == null ? -1 : bitmap.getHeight(); }
    @Override public void draw(Canvas canvas) {}
    @Override public void setAlpha(int alpha) {}
    @Override public void setColorFilter(ColorFilter cf) {}
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
""",
    "android/graphics/drawable/GradientDrawable.java": """package android.graphics.drawable;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.PixelFormat;

public class GradientDrawable extends Drawable {
    public static final int RECTANGLE = 0;
    public static final int OVAL = 1;

    public enum Orientation {
        TOP_BOTTOM, TR_BL, RIGHT_LEFT, BR_TL, BOTTOM_TOP, BL_TR, LEFT_RIGHT, TL_BR
    }

    private int shape = RECTANGLE;
    private int color;
    private int strokeColor;
    private int strokeWidth;
    private float cornerRadius;

    public GradientDrawable() {}
    public GradientDrawable(Orientation orientation, int[] colors) {
        if (colors != null && colors.length > 0) this.color = colors[0];
    }

    public void setShape(int shape) { this.shape = shape; }
    public int getShape() { return shape; }
    public void setColor(int argb) { this.color = argb; }
    public void setColors(int[] colors) {
        if (colors != null && colors.length > 0) this.color = colors[0];
    }
    public void setCornerRadius(float radius) { this.cornerRadius = radius; }
    public void setStroke(int width, int color) {
        this.strokeWidth = width;
        this.strokeColor = color;
    }
    public void setSize(int width, int height) {}
    @Override public void draw(Canvas canvas) {}
    @Override public void setAlpha(int alpha) {}
    @Override public void setColorFilter(ColorFilter cf) {}
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
""",
    "android/graphics/drawable/StateListDrawable.java": """package android.graphics.drawable;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.PixelFormat;

public class StateListDrawable extends Drawable {
    public void addState(int[] stateSet, Drawable drawable) {}
    @Override public boolean isStateful() { return true; }
    @Override public void draw(Canvas canvas) {}
    @Override public void setAlpha(int alpha) {}
    @Override public void setColorFilter(ColorFilter cf) {}
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
""",
    "android/graphics/drawable/LayerDrawable.java": """package android.graphics.drawable;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.PixelFormat;

public class LayerDrawable extends Drawable {
    private final Drawable[] layers;
    public LayerDrawable(Drawable[] layers) { this.layers = layers == null ? new Drawable[0] : layers; }
    public int getNumberOfLayers() { return layers.length; }
    public Drawable getDrawable(int index) { return layers[index]; }
    public void setLayerInset(int index, int l, int t, int r, int b) {}
    @Override public void draw(Canvas canvas) {}
    @Override public void setAlpha(int alpha) {}
    @Override public void setColorFilter(ColorFilter cf) {}
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
""",
    "android/graphics/drawable/shapes/Shape.java": """package android.graphics.drawable.shapes;

public abstract class Shape {}
""",
    "android/graphics/drawable/shapes/OvalShape.java": """package android.graphics.drawable.shapes;

public class OvalShape extends Shape {}
""",
    "android/graphics/drawable/ShapeDrawable.java": """package android.graphics.drawable;

import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.PixelFormat;
import android.graphics.drawable.shapes.Shape;

public class ShapeDrawable extends Drawable {
    private Shape shape;
    public ShapeDrawable() {}
    public ShapeDrawable(Shape s) { this.shape = s; }
    public Shape getShape() { return shape; }
    @Override public void draw(Canvas canvas) {}
    @Override public void setAlpha(int alpha) {}
    @Override public void setColorFilter(ColorFilter cf) {}
    @Override public int getOpacity() { return PixelFormat.TRANSLUCENT; }
}
""",
    "android/util/DisplayMetrics.java": """package android.util;

public class DisplayMetrics {
    public float density = 1.0f;
    public float scaledDensity = 1.0f;
    public int widthPixels = 960;
    public int heightPixels = 540;
    public int densityDpi = 160;
}
""",
    "android/content/res/Resources.java": """package android.content.res;

import android.util.DisplayMetrics;

public class Resources {
    public static class NotFoundException extends RuntimeException {}
    private final DisplayMetrics metrics = new DisplayMetrics();

    public DisplayMetrics getDisplayMetrics() {
        return metrics;
    }

    public String getResourceEntryName(int resid) {
        return "";
    }
}
""",
    "android/os/Environment.java": """package android.os;
public class Environment {
    public static java.io.File getExternalStorageDirectory() {
        return new java.io.File(System.getProperty("java.io.tmpdir"), "shared-storage");
    }
}
""",
    "android/content/Context.java": """package android.content;

import android.content.res.Resources;
import java.io.File;

public class Context {
    public static final String WINDOW_SERVICE = "window";
    public static final String INPUT_METHOD_SERVICE = "input_method";
    public static final int MODE_PRIVATE = 0;

    private Resources resources = new Resources();

    public Resources getResources() {
        if (resources == null) resources = new Resources();
        return resources;
    }

    public Context getApplicationContext() {
        return this;
    }

    public String getPackageName() {
        return "com.pilipala.marcomovie";
    }

    public Object getSystemService(String name) {
        return null;
    }

    public File getFilesDir() {
        return new File(System.getProperty("java.io.tmpdir"));
    }

    public File getCacheDir() { return null; }
    public File getExternalFilesDir(String type) { return null; }

    public File getDir(String name, int mode) {
        return new File(System.getProperty("java.io.tmpdir"), name);
    }

    private final static java.util.Map<String, SharedPreferences> stores = new java.util.HashMap<>();
    public static void setTestStore(String name, SharedPreferences prefs) {
        stores.put(name, prefs);
    }
    public SharedPreferences getSharedPreferences(String name, int mode) {
        return stores.get(name);
    }
}
""",
    "android/content/DialogInterface.java": """package android.content;

public interface DialogInterface {
    int BUTTON_POSITIVE = -1;
    int BUTTON_NEGATIVE = -2;
    int BUTTON_NEUTRAL = -3;

    interface OnClickListener {
        void onClick(DialogInterface dialog, int which);
    }

    interface OnCancelListener {
        void onCancel(DialogInterface dialog);
    }

    interface OnDismissListener {
        void onDismiss(DialogInterface dialog);
    }

    interface OnKeyListener {
        boolean onKey(DialogInterface dialog, int keyCode, android.view.KeyEvent event);
    }

    void cancel();
    void dismiss();
}
""",
    "android/app/Activity.java": """package android.app;

import android.content.Context;
import android.view.View;
import android.view.Window;

public class Activity extends Context {
    public boolean isFinishing() { return false; }
    public boolean isDestroyed() { return false; }
    public View getCurrentFocus() { return null; }
    public Window getWindow() { return null; }
}
""",
    "android/app/Dialog.java": """package android.app;

import android.content.Context;
import android.content.DialogInterface;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;

public class Dialog implements DialogInterface {
    private boolean showing;
    private OnDismissListener dismissListener;
    private OnCancelListener cancelListener;
    private Window window;

    public Dialog(Context context) {
        this.window = new Window(context);
    }

    public boolean requestWindowFeature(int featureId) { return true; }
    public Window getWindow() { return window; }
    public View getCurrentFocus() { return window != null ? window.getDecorView().findFocus() : null; }
    public boolean isShowing() { return showing; }
    public void show() { showing = true; }
    @Override public void dismiss() {
        showing = false;
        if (dismissListener != null) dismissListener.onDismiss(this);
    }
    @Override public void cancel() {
        if (cancelListener != null) cancelListener.onCancel(this);
        dismiss();
    }
    public void setContentView(View view) {
        if (window != null && window.getDecorView() instanceof ViewGroup) {
            ViewGroup d = (ViewGroup) window.getDecorView();
            d.removeAllViews();
            d.addView(view);
        }
    }
    public void setContentView(View view, ViewGroup.LayoutParams params) {
        setContentView(view);
    }
    public void setOnCancelListener(OnCancelListener l) { this.cancelListener = l; }
    public void setOnDismissListener(OnDismissListener l) { this.dismissListener = l; }
    public void setOnKeyListener(OnKeyListener l) {}
}
""",
    "android/view/Window.java": """package android.view;

import android.content.Context;
import android.graphics.drawable.Drawable;
import android.widget.FrameLayout;

public class Window {
    public static final int FEATURE_NO_TITLE = 1;
    private final View decorView;
    private WindowManager.LayoutParams attrs = new WindowManager.LayoutParams();

    public Window(Context ctx) {
        FrameLayout d = new FrameLayout(ctx);
        d.dispatchAttachedToWindow();
        this.decorView = d;
    }

    public View getDecorView() { return decorView; }
    public void setBackgroundDrawableResource(int resId) {}
    public void setBackgroundDrawable(Drawable d) {}
    public void setLayout(int w, int h) {}
    public void setGravity(int gravity) {}
    public void addFlags(int flags) { attrs.flags |= flags; }
    public void clearFlags(int flags) { attrs.flags &= ~flags; }
    public void setSoftInputMode(int mode) {}
    public void setSystemUiVisibility(int visibility) {}
    public WindowManager.LayoutParams getAttributes() { return attrs; }
    public void setAttributes(WindowManager.LayoutParams a) { if (a != null) this.attrs = a; }
}
""",
    "android/view/WindowManager.java": """package android.view;

public interface WindowManager {
    class LayoutParams extends ViewGroup.LayoutParams {
        public static final int TYPE_APPLICATION = 2;
        public static final int TYPE_APPLICATION_PANEL = 1000;
        public static final int TYPE_APPLICATION_SUB_PANEL = 1002;
        public static final int TYPE_APPLICATION_ATTACHED_DIALOG = 1003;
        public static final int TYPE_TOAST = 2005;
        public static final int FLAG_NOT_FOCUSABLE = 8;
        public static final int FLAG_NOT_TOUCHABLE = 16;
        public static final int FLAG_DIM_BEHIND = 2;
        public static final int FLAG_KEEP_SCREEN_ON = 128;
        public static final int SOFT_INPUT_STATE_ALWAYS_HIDDEN = 3;
        public static final int SOFT_INPUT_STATE_HIDDEN = 2;
        public static final int SOFT_INPUT_ADJUST_RESIZE = 16;
        public int type;
        public int flags;
        public int gravity;
        public int x;
        public int y;
        public float alpha = 1f;
        public float dimAmount = 0f;
        public float horizontalMargin = 0f;

        public LayoutParams() { super(-2, -2); }
    }

    void updateViewLayout(View view, ViewGroup.LayoutParams params);
}
""",
    "android/view/WindowManagerGlobal.java": """package android.view;

import java.util.ArrayList;
import java.util.List;

public final class WindowManagerGlobal {
    private static final WindowManagerGlobal INSTANCE = new WindowManagerGlobal();
    public final List<View> mViews = new ArrayList<>();
    public static WindowManagerGlobal getInstance() { return INSTANCE; }
}
""",
    "android/view/Gravity.java": """package android.view;

public class Gravity {
    public static final int NO_GRAVITY = 0;
    public static final int TOP = 0x30;
    public static final int BOTTOM = 0x50;
    public static final int LEFT = 0x03;
    public static final int RIGHT = 0x05;
    public static final int START = 0x00800003;
    public static final int END = 0x00800005;
    public static final int CENTER_VERTICAL = 0x10;
    public static final int CENTER_HORIZONTAL = 0x01;
    public static final int CENTER = 0x11;
    public static final int HORIZONTAL_GRAVITY_MASK = 0x00800007;
    public static final int VERTICAL_GRAVITY_MASK = 0x70;
}
""",
    "android/view/KeyEvent.java": """package android.view;

public class KeyEvent {
    public static final int ACTION_DOWN = 0;
    public static final int ACTION_UP = 1;
    public static final int KEYCODE_BACK = 4;
    public static final int KEYCODE_DPAD_UP = 19;
    public static final int KEYCODE_DPAD_DOWN = 20;
    public static final int KEYCODE_DPAD_LEFT = 21;
    public static final int KEYCODE_DPAD_RIGHT = 22;
    public static final int KEYCODE_DPAD_CENTER = 23;
    public static final int KEYCODE_ENTER = 66;
    public static final int KEYCODE_MENU = 82;
    public static final int KEYCODE_ESCAPE = 111;

    private final int action;
    private final int keyCode;

    public KeyEvent(int action, int code) {
        this.action = action;
        this.keyCode = code;
    }

    public int getAction() { return action; }
    public int getKeyCode() { return keyCode; }
}
""",
    "android/text/TextPaint.java": """package android.text;

import android.graphics.Paint;

public class TextPaint extends Paint {
    public TextPaint() {}
    public TextPaint(int flags) { super(flags); }
}
""",
    "android/text/TextUtils.java": """package android.text;

public class TextUtils {
    public enum TruncateAt { START, MIDDLE, END, MARQUEE }

    public static boolean isEmpty(CharSequence str) {
        return str == null || str.length() == 0;
    }
}
""",
    "android/view/ViewParent.java": """package android.view;

public interface ViewParent {
    ViewParent getParent();
}
""",
    "android/view/ViewTreeObserver.java": """package android.view;

public class ViewTreeObserver {
    public interface OnScrollChangedListener { void onScrollChanged(); }
    public interface OnGlobalLayoutListener { void onGlobalLayout(); }
    public interface OnGlobalFocusChangeListener { void onGlobalFocusChanged(View oldFocus, View newFocus); }
    public interface OnPreDrawListener { boolean onPreDraw(); }
    public interface OnWindowFocusChangeListener { void onWindowFocusChanged(boolean hasFocus); }

    public void addOnPreDrawListener(OnPreDrawListener l) {}
    public void removeOnPreDrawListener(OnPreDrawListener l) {}
    public void addOnWindowFocusChangeListener(OnWindowFocusChangeListener l) {}
    public void addOnScrollChangedListener(OnScrollChangedListener l) {}
    public void removeOnScrollChangedListener(OnScrollChangedListener l) {}
    public void addOnGlobalLayoutListener(OnGlobalLayoutListener l) {}
    public void addOnGlobalFocusChangeListener(OnGlobalFocusChangeListener l) {}
    public void removeOnGlobalFocusChangeListener(OnGlobalFocusChangeListener l) {}
}
""",
    "android/view/View.java": """package android.view;

import android.content.Context;
import android.content.res.Resources;
import android.graphics.Canvas;
import android.graphics.Rect;
import android.graphics.drawable.Drawable;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

public class View {
    public static final int NO_ID = -1;
    public static final int VISIBLE = 0;
    public static final int INVISIBLE = 4;
    public static final int GONE = 8;
    public static final int FOCUS_FORWARD = 2;
    public static final int OVER_SCROLL_NEVER = 2;

    public static class MeasureSpec {
        public static final int UNSPECIFIED = 0;
        public static final int EXACTLY = 1 << 30;
        public static final int AT_MOST = 2 << 30;
        public static int makeMeasureSpec(int size, int mode) { return size | mode; }
    }

    public interface OnClickListener { void onClick(View v); }
    public interface OnFocusChangeListener { void onFocusChange(View v, boolean hasFocus); }
    public interface OnKeyListener { boolean onKey(View v, int keyCode, KeyEvent event); }
    public interface OnTouchListener { boolean onTouch(View v, MotionEvent event); }
    public interface OnAttachStateChangeListener {
        void onViewAttachedToWindow(View v);
        void onViewDetachedFromWindow(View v);
    }

    private static final AtomicInteger NEXT_ID = new AtomicInteger(1000);
    private static final IBinder ATTACHED_TOKEN = new IBinder() {};

    private final Context context;
    ViewParent parent;
    private int id = NO_ID;
    private Object tag;
    private Map<Integer, Object> keyedTags;
    private int visibility = VISIBLE;
    private boolean focusable;
    private boolean focusableInTouchMode;
    private boolean focused;
    private boolean pressed;
    private boolean clickable;
    private boolean enabled = true;
    private int minWidth;
    private int minHeight;
    private int padLeft, padTop, padRight, padBottom;
    private float scaleX = 1f, scaleY = 1f;
    private float translationX = 0f, translationY = 0f, translationZ = 0f;
    private float alpha = 1f;
    private int left, top, right, bottom;
    private Drawable background;
    private ViewGroup.LayoutParams layoutParams;
    private OnClickListener clickListener;
    private OnFocusChangeListener focusListener;
    private OnKeyListener keyListener;
    private int nextFocusUpId = NO_ID;
    private int nextFocusDownId = NO_ID;
    private int nextFocusLeftId = NO_ID;
    private int nextFocusRightId = NO_ID;
    private boolean attachedToWindow;
    private final ViewTreeObserver vto = new ViewTreeObserver();
    private final List<OnAttachStateChangeListener> attachListeners = new ArrayList<>();

    public View(Context context) {
        this.context = context != null ? context : new Context();
    }

    public static int generateViewId() { return NEXT_ID.incrementAndGet(); }
    public Context getContext() { return context; }
    public Resources getResources() { return context.getResources(); }
    public ViewParent getParent() { return parent; }
    public void setId(int id) { this.id = id; }
    public int getId() { return id; }
    public void setTag(Object tag) { this.tag = tag; }
    public Object getTag() { return tag; }
    public void setTag(int key, Object tag) {
        if (keyedTags == null) keyedTags = new HashMap<>();
        keyedTags.put(key, tag);
    }
    public Object getTag(int key) {
        return keyedTags == null ? null : keyedTags.get(key);
    }
    public View findViewWithTag(Object query) {
        return query != null && query.equals(tag) ? this : null;
    }
    public View findViewById(int id) {
        return this.id == id ? this : null;
    }
    public void setVisibility(int v) { this.visibility = v; }
    public int getVisibility() { return visibility; }
    public void setFocusable(boolean f) { this.focusable = f; }
    public boolean isFocusable() { return focusable; }
    public void setFocusableInTouchMode(boolean f) { this.focusableInTouchMode = f; }
    public boolean isFocusableInTouchMode() { return focusableInTouchMode; }
    public boolean isFocused() { return focused; }
    public boolean hasFocus() { return focused; }
    public View findFocus() { return focused ? this : null; }
    public boolean isPressed() { return pressed; }
    public void clearFocus() { this.focused = false; }
    public boolean requestFocus() {
        if (!focusable) return false;
        View root = getRootView();
        if (root instanceof ViewGroup) ((ViewGroup) root).clearSubtreeFocus();
        this.focused = true;
        if (focusListener != null) focusListener.onFocusChange(this, true);
        return true;
    }
    public void setClickable(boolean c) { this.clickable = c; }
    public boolean isClickable() { return clickable; }
    public void setEnabled(boolean e) { this.enabled = e; }
    public boolean isEnabled() { return enabled; }
    public void setOnClickListener(OnClickListener l) {
        this.clickListener = l;
        if (l != null) this.clickable = true;
    }
    public boolean hasOnClickListeners() { return clickListener != null; }
    public boolean performClick() {
        if (clickListener != null) { clickListener.onClick(this); return true; }
        return false;
    }
    public void setOnFocusChangeListener(OnFocusChangeListener l) { this.focusListener = l; }
    public OnFocusChangeListener getOnFocusChangeListener() { return focusListener; }
    public void setOnKeyListener(OnKeyListener l) { this.keyListener = l; }
    public void setOnTouchListener(OnTouchListener l) {}
    public void setContentDescription(CharSequence contentDescription) {}
    public void getLocationInWindow(int[] outLocation) {
        if (outLocation != null && outLocation.length >= 2) {
            outLocation[0] = left;
            outLocation[1] = top;
        }
    }
    public boolean dispatchKeyEvent(KeyEvent event) {
        return keyListener != null && event != null && keyListener.onKey(this, event.getKeyCode(), event);
    }
    public void setNextFocusUpId(int id) { this.nextFocusUpId = id; }
    public int getNextFocusUpId() { return nextFocusUpId; }
    public void setNextFocusDownId(int id) { this.nextFocusDownId = id; }
    public int getNextFocusDownId() { return nextFocusDownId; }
    public void setNextFocusLeftId(int id) { this.nextFocusLeftId = id; }
    public int getNextFocusLeftId() { return nextFocusLeftId; }
    public void setNextFocusRightId(int id) { this.nextFocusRightId = id; }
    public int getNextFocusRightId() { return nextFocusRightId; }
    public void setSystemUiVisibility(int visibility) {}
    public void setOverScrollMode(int overScrollMode) {}
    protected void onScrollChanged(int l, int t, int oldl, int oldt) {}
    public void setDefaultFocusHighlightEnabled(boolean enabled) {}
    public void setMinimumWidth(int minWidth) { this.minWidth = minWidth; }
    public int getMinimumWidth() { return minWidth; }
    public void setMinimumHeight(int minHeight) { this.minHeight = minHeight; }
    public int getMinimumHeight() { return minHeight; }
    public void setPadding(int l, int t, int r, int b) {
        padLeft = l; padTop = t; padRight = r; padBottom = b;
    }
    public int getPaddingLeft() { return padLeft; }
    public int getPaddingTop() { return padTop; }
    public int getPaddingRight() { return padRight; }
    public int getPaddingBottom() { return padBottom; }
    public void setLayoutParams(ViewGroup.LayoutParams params) { this.layoutParams = params; }
    public ViewGroup.LayoutParams getLayoutParams() { return layoutParams; }
    public void setBackground(Drawable bg) { this.background = bg; }
    public void setBackgroundDrawable(Drawable bg) { this.background = bg; }
    public void setBackgroundColor(int color) {
        this.background = new android.graphics.drawable.ColorDrawable(color);
    }
    public Drawable getBackground() { return background; }
    public void setScaleX(float v) { scaleX = v; }
    public float getScaleX() { return scaleX; }
    public void setScaleY(float v) { scaleY = v; }
    public float getScaleY() { return scaleY; }
    public void setPivotX(float v) {}
    public void setPivotY(float v) {}
    public int getLeft() { return left; }
    public int getTop() { return top; }
    public int getRight() { return right; }
    public int getBottom() { return bottom; }
    public int getScrollX() { return 0; }
    public int getScrollY() { return 0; }
    public void setTranslationX(float v) { translationX = v; }
    public float getTranslationX() { return translationX; }
    public void setTranslationY(float v) { translationY = v; }
    public float getTranslationY() { return translationY; }
    public void setTranslationZ(float v) { translationZ = v; }
    public float getTranslationZ() { return translationZ; }
    public void setAlpha(float v) { alpha = v; }
    public float getAlpha() { return alpha; }
    public void setElevation(float e) {}
    public void setStateListAnimator(android.animation.StateListAnimator a) {}
    public void setClipToOutline(boolean clipToOutline) {}
    public boolean getClipToOutline() { return false; }
    public void setOutlineProvider(ViewOutlineProvider p) {}
    public ViewOutlineProvider getOutlineProvider() { return null; }
    public float getElevation() { return 0f; }
    public int getWidth() { return Math.max(0, right - left); }
    public int getHeight() { return Math.max(0, bottom - top); }
    public int getMeasuredWidth() { return getWidth(); }
    public int getMeasuredHeight() { return getHeight(); }
    public void measure(int wSpec, int hSpec) {}
    public void requestLayout() {}
    public void invalidate() {}
    public boolean post(Runnable r) { return new Handler(Looper.getMainLooper()).post(r); }
    public ViewTreeObserver getViewTreeObserver() { return vto; }
    public View getRootView() {
        View cur = this;
        while (cur.parent instanceof View) cur = (View) cur.parent;
        return cur;
    }
    public boolean isAttachedToWindow() { return attachedToWindow; }
    public IBinder getWindowToken() { return attachedToWindow ? ATTACHED_TOKEN : null; }
    public void dispatchAttachedToWindow() {
        attachedToWindow = true;
        for (OnAttachStateChangeListener l : new ArrayList<>(attachListeners)) {
            l.onViewAttachedToWindow(this);
        }
    }
    public void dispatchDetachedFromWindow() {
        attachedToWindow = false;
        for (OnAttachStateChangeListener l : new ArrayList<>(attachListeners)) {
            l.onViewDetachedFromWindow(this);
        }
    }
    /** Real AOSP View.dispatchDetachedFromWindow order: callbacks fire BEFORE mAttachInfo=null. */
    public void dispatchAospDetachedFromWindow() {
        for (OnAttachStateChangeListener l : new ArrayList<>(attachListeners)) {
            l.onViewDetachedFromWindow(this);
        }
        attachedToWindow = false;
    }
    public void addOnAttachStateChangeListener(OnAttachStateChangeListener l) {
        if (l != null && !attachListeners.contains(l)) attachListeners.add(l);
    }
    public void removeOnAttachStateChangeListener(OnAttachStateChangeListener l) {
        attachListeners.remove(l);
    }
    public void addOnLayoutChangeListener(OnLayoutChangeListener l) {}
    public interface OnLayoutChangeListener {
        void onLayoutChange(View v, int l, int t, int r, int b, int ol, int ot, int orr, int ob);
    }
    public void addFocusables(ArrayList<View> views, int direction) {
        if (focusable) views.add(this);
    }
    public void getWindowVisibleDisplayFrame(Rect outRect) {
        outRect.set(0, 0, getResources().getDisplayMetrics().widthPixels,
                getResources().getDisplayMetrics().heightPixels);
    }
    public ViewPropertyAnimator animate() { return new ViewPropertyAnimator(); }
}
""",
    "android/view/animation/DecelerateInterpolator.java": """package android.view.animation;
public class DecelerateInterpolator implements Interpolator {
    public float getInterpolation(float input) { return input; }
}
""",
    "android/view/animation/AccelerateInterpolator.java": """package android.view.animation;
public class AccelerateInterpolator implements Interpolator {
    public float getInterpolation(float input) { return input; }
}
""",
    "android/view/ViewPropertyAnimator.java": """package android.view;

import android.animation.TimeInterpolator;

public class ViewPropertyAnimator {
    public void cancel() {}
    public ViewPropertyAnimator scaleX(float v) { return this; }
    public ViewPropertyAnimator scaleY(float v) { return this; }
    public ViewPropertyAnimator alpha(float v) { return this; }
    public ViewPropertyAnimator setDuration(long d) { return this; }
    public ViewPropertyAnimator setInterpolator(TimeInterpolator i) { return this; }
    public ViewPropertyAnimator withEndAction(Runnable r) { return this; }
    public void start() {}
}
""",
    "android/view/ViewOutlineProvider.java": """package android.view;

import android.graphics.Outline;

public abstract class ViewOutlineProvider {
    public abstract void getOutline(View view, Outline outline);
}
""",
    "android/graphics/Outline.java": """package android.graphics;

public final class Outline {
    public void setRect(int l, int t, int r, int b) {}
    public void setAlpha(float a) {}
}
""",
    "android/animation/StateListAnimator.java": """package android.animation;

public class StateListAnimator {}
""",
    "android/view/ViewGroup.java": """package android.view;

import android.content.Context;
import java.util.ArrayList;
import java.util.List;

public class ViewGroup extends View implements ViewParent {
    public static class LayoutParams {
        public static final int MATCH_PARENT = -1;
        public static final int WRAP_CONTENT = -2;
        public int width;
        public int height;

        public LayoutParams(int width, int height) {
            this.width = width;
            this.height = height;
        }
    }

    public static class MarginLayoutParams extends LayoutParams {
        public int leftMargin;
        public int topMargin;
        public int rightMargin;
        public int bottomMargin;
        private int startMargin;
        private int endMargin;

        public MarginLayoutParams(int width, int height) {
            super(width, height);
        }

        public void setMargins(int l, int t, int r, int b) {
            this.leftMargin = l;
            this.topMargin = t;
            this.rightMargin = r;
            this.bottomMargin = b;
        }

        public void setMarginStart(int start) { this.startMargin = start; }
        public void setMarginEnd(int end) { this.endMargin = end; }
        public int getMarginStart() { return startMargin; }
        public int getMarginEnd() { return endMargin; }
    }

    private final List<View> children = new ArrayList<>();
    private boolean clipChildren = true;
    private boolean clipToPadding = true;

    public ViewGroup(Context context) { super(context); }
    public int getChildCount() { return children.size(); }
    public View getChildAt(int index) { return children.get(index); }
    public int indexOfChild(View child) { return children.indexOf(child); }
    public void setClipChildren(boolean c) { this.clipChildren = c; }
    public boolean getClipChildren() { return clipChildren; }
    public void setClipToPadding(boolean c) { this.clipToPadding = c; }
    public boolean getClipToPadding() { return clipToPadding; }
    public void setClipToOutline(boolean c) {}

    @Override
    public View findViewWithTag(Object query) {
        View self = super.findViewWithTag(query);
        if (self != null) return self;
        for (int i = 0; i < children.size(); i++) {
            View found = children.get(i).findViewWithTag(query);
            if (found != null) return found;
        }
        return null;
    }

    @Override
    public View findViewById(int id) {
        View self = super.findViewById(id);
        if (self != null) return self;
        for (int i = 0; i < children.size(); i++) {
            View found = children.get(i).findViewById(id);
            if (found != null) return found;
        }
        return null;
    }

    @Override
    public View findFocus() {
        View self = super.findFocus();
        if (self != null) return self;
        for (int i = 0; i < children.size(); i++) {
            View found = children.get(i).findFocus();
            if (found != null) return found;
        }
        return null;
    }

    void clearSubtreeFocus() {
        clearFocus();
        for (int i = 0; i < children.size(); i++) {
            View c = children.get(i);
            if (c instanceof ViewGroup) ((ViewGroup) c).clearSubtreeFocus();
            else c.clearFocus();
        }
    }

    public void addView(View child) { addView(child, children.size(), child.getLayoutParams()); }
    public void addView(View child, LayoutParams params) { addView(child, children.size(), params); }
    public void addView(View child, int index) { addView(child, index, child.getLayoutParams()); }
    public void addView(View child, int index, LayoutParams params) {
        if (params != null) child.setLayoutParams(params);
        if (index < 0 || index > children.size()) children.add(child);
        else children.add(index, child);
        child.parent = this;
        if (isAttachedToWindow()) child.dispatchAttachedToWindow();
    }
    public void removeView(View child) {
        if (children.remove(child)) child.parent = null;
    }
    public void removeAllViews() {
        for (View c : children) c.parent = null;
        children.clear();
    }

    @Override
    public void dispatchAttachedToWindow() {
        super.dispatchAttachedToWindow();
        for (int i = 0; i < children.size(); i++) {
            children.get(i).dispatchAttachedToWindow();
        }
    }

    @Override
    public void addFocusables(ArrayList<View> views, int direction) {
        if (getVisibility() != VISIBLE) return;
        super.addFocusables(views, direction);
        for (int i = 0; i < children.size(); i++) {
            children.get(i).addFocusables(views, direction);
        }
    }

    @Override
    public void dispatchDetachedFromWindow() {
        for (int i = 0; i < children.size(); i++) {
            children.get(i).dispatchDetachedFromWindow();
        }
        super.dispatchDetachedFromWindow();
    }
}
""",
    "android/widget/Checkable.java": """package android.widget;

public interface Checkable {
    void setChecked(boolean checked);
    boolean isChecked();
    void toggle();
}
""",
    "android/widget/TextView.java": """package android.widget;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Typeface;
import android.text.TextPaint;
import android.text.TextUtils;
import android.view.View;

public class TextView extends View {
    private CharSequence text = "";
    private CharSequence hint = "";
    private int textColor = 0xffffffff;
    private float textSize = 14f;
    private int gravity;
    private final TextPaint paint = new TextPaint();

    public TextView(Context context) { super(context); }
    public void setText(CharSequence text) { this.text = text == null ? "" : text; }
    public CharSequence getText() { return text; }
    public void setHint(CharSequence hint) { this.hint = hint == null ? "" : hint; }
    public CharSequence getHint() { return hint; }
    public void setTextColor(int color) { this.textColor = color; }
    public int getCurrentTextColor() { return textColor; }
    public void setHintTextColor(int color) {}
    public void setTextSize(float size) { this.textSize = size; }
    public void setTextSize(int unit, float size) { this.textSize = size; }
    public void setTypeface(Typeface tf) {}
    public void setTypeface(Typeface tf, int style) {}
    public void setGravity(int gravity) { this.gravity = gravity; }
    public int getGravity() { return gravity; }
    public void setAllCaps(boolean allCaps) {}
    public void setIncludeFontPadding(boolean include) {}
    public void setSingleLine(boolean singleLine) {}
    public void setMaxLines(int maxLines) {}
    public void setEllipsize(TextUtils.TruncateAt where) {}
    public void setMinWidth(int minWidth) { setMinimumWidth(minWidth); }
    public void setMaxWidth(int maxWidth) {}
    public void setMinHeight(int minHeight) { setMinimumHeight(minHeight); }
    public void setLineSpacing(float add, float mult) {}
    public void setFontFeatureSettings(String settings) {}
    public void setTextIsSelectable(boolean selectable) {}
    public void setShowSoftInputOnFocus(boolean show) {}
    public void setLongClickable(boolean longClickable) {}
    public void setCompoundDrawableTintList(ColorStateList tint) {}
    public TextPaint getPaint() { return paint; }
}
""",
    "android/widget/Button.java": """package android.widget;

import android.content.Context;

public class Button extends TextView {
    public Button(Context context) {
        super(context);
        setFocusable(true);
        setClickable(true);
    }
}
""",
    "android/widget/CompoundButton.java": """package android.widget;

import android.content.Context;
import android.graphics.drawable.Drawable;

public abstract class CompoundButton extends Button implements Checkable {
    private boolean checked;
    private Drawable buttonDrawable;

    public CompoundButton(Context context) { super(context); }
    @Override public void setChecked(boolean checked) { this.checked = checked; }
    @Override public boolean isChecked() { return checked; }
    @Override public void toggle() { setChecked(!checked); }
    public void setButtonDrawable(Drawable d) { this.buttonDrawable = d; }
    public Drawable getButtonDrawable() { return buttonDrawable; }
}
""",
    "android/widget/Switch.java": """package android.widget;

import android.content.Context;
import android.graphics.drawable.Drawable;

public class Switch extends CompoundButton {
    public Switch(Context context) { super(context); }
    public void setThumbDrawable(Drawable thumb) {}
    public void setTrackDrawable(Drawable track) {}
    public void setShowText(boolean showText) {}
}
""",
    "android/widget/CheckBox.java": """package android.widget;

import android.content.Context;

public class CheckBox extends CompoundButton {
    public CheckBox(Context context) { super(context); }
}
""",
    "android/widget/ToggleButton.java": """package android.widget;

import android.content.Context;

public class ToggleButton extends CompoundButton {
    public ToggleButton(Context context) { super(context); }
}
""",
    "android/widget/CheckedTextView.java": """package android.widget;

import android.content.Context;
import android.graphics.drawable.Drawable;

public class CheckedTextView extends TextView implements Checkable {
    private boolean checked;
    public CheckedTextView(Context context) { super(context); }
    @Override public void setChecked(boolean checked) { this.checked = checked; }
    @Override public boolean isChecked() { return checked; }
    @Override public void toggle() { setChecked(!checked); }
    public void setCheckMarkDrawable(Drawable d) {}
}
""",
    "android/widget/EditText.java": """package android.widget;

import android.content.Context;

public class EditText extends TextView {
    private int inputType;
    public EditText(Context context) {
        super(context);
        setFocusable(true);
    }
    public void setInputType(int type) { this.inputType = type; }
    public int getInputType() { return inputType; }
    public void setSelection(int index) {}
}
""",
    "android/widget/ImageView.java": """package android.widget;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.drawable.BitmapDrawable;
import android.graphics.drawable.Drawable;
import android.view.View;

public class ImageView extends View {
    public enum ScaleType { MATRIX, FIT_XY, FIT_START, FIT_CENTER, FIT_END, CENTER, CENTER_CROP, CENTER_INSIDE }
    private Drawable drawable;

    public ImageView(Context context) { super(context); }
    public void setScaleType(ScaleType st) {}
    public void setImageDrawable(Drawable d) { this.drawable = d; }
    public void setImageBitmap(Bitmap bm) { this.drawable = bm != null ? new BitmapDrawable(bm) : null; }
    public Drawable getDrawable() { return drawable; }
}
""",
    "android/widget/LinearLayout.java": """package android.widget;

import android.content.Context;
import android.view.ViewGroup;

public class LinearLayout extends ViewGroup {
    public static final int HORIZONTAL = 0;
    public static final int VERTICAL = 1;

    public static class LayoutParams extends ViewGroup.MarginLayoutParams {
        public float weight;
        public int gravity = -1;

        public LayoutParams(int width, int height) { super(width, height); }
        public LayoutParams(int width, int height, float weight) {
            super(width, height);
            this.weight = weight;
        }
    }

    private int orientation = HORIZONTAL;
    private int gravity;

    public LinearLayout(Context context) { super(context); }
    public void setOrientation(int orientation) { this.orientation = orientation; }
    public int getOrientation() { return orientation; }
    public void setGravity(int gravity) { this.gravity = gravity; }
    public void setWeightSum(float weightSum) {}
    public void setBaselineAligned(boolean baselineAligned) {}
}
""",
    "android/widget/RelativeLayout.java": """package android.widget;

import android.content.Context;
import android.view.ViewGroup;

public class RelativeLayout extends ViewGroup {
    public static final int LEFT_OF = 0;
    public static final int ALIGN_PARENT_RIGHT = 11;
    public static final int START_OF = 16;
    public static final int ALIGN_PARENT_END = 21;

    public static class LayoutParams extends ViewGroup.MarginLayoutParams {
        private final int[] rules = new int[24];
        public LayoutParams(int w, int h) { super(w, h); }
        public void addRule(int verb) { rules[verb] = -1; }
        public void addRule(int verb, int subject) { rules[verb] = subject; }
        public int[] getRules() { return rules; }
    }

    public RelativeLayout(Context context) { super(context); }
}
""",
    "android/widget/FrameLayout.java": """package android.widget;

import android.content.Context;
import android.view.ViewGroup;

public class FrameLayout extends ViewGroup {
    public static class LayoutParams extends ViewGroup.MarginLayoutParams {
        public int gravity = -1;
        public LayoutParams(int width, int height) { super(width, height); }
        public LayoutParams(int width, int height, int gravity) {
            super(width, height);
            this.gravity = gravity;
        }
    }

    public FrameLayout(Context context) { super(context); }
}
""",
    "android/widget/ScrollView.java": """package android.widget;

import android.content.Context;

public class ScrollView extends FrameLayout {
    public ScrollView(Context context) { super(context); }
    public void setVerticalScrollBarEnabled(boolean e) {}
    public void setFillViewport(boolean f) {}
    public void setSmoothScrollingEnabled(boolean e) {}
    public void smoothScrollTo(int x, int y) {}
}
""",
    "android/widget/HorizontalScrollView.java": """package android.widget;

import android.content.Context;

public class HorizontalScrollView extends FrameLayout {
    public HorizontalScrollView(Context context) { super(context); }
    public void setHorizontalScrollBarEnabled(boolean e) {}
    public void smoothScrollTo(int x, int y) {}
}
""",
    "android/widget/AdapterView.java": """package android.widget;

import android.content.Context;
import android.view.ViewGroup;

public class AdapterView<T> extends ViewGroup {
    public AdapterView(Context context) { super(context); }
}
""",
    "android/widget/ListView.java": """package android.widget;

import android.content.Context;
import android.graphics.drawable.Drawable;

public class ListView extends AdapterView<Object> {
    public ListView(Context context) { super(context); }
    public void setCacheColorHint(int color) {}
    public void setDivider(Drawable d) {}
    public void setDividerHeight(int h) {}
    public void setSelector(Drawable d) {}
}
""",
    "android/widget/TableLayout.java": """package android.widget;

import android.content.Context;

public class TableLayout extends LinearLayout {
    public TableLayout(Context context) { super(context); }
    public void setShrinkAllColumns(boolean s) {}
    public void setStretchAllColumns(boolean s) {}
}
""",
    "android/widget/PopupWindow.java": """package android.widget;

import android.graphics.drawable.Drawable;
import android.view.View;

public class PopupWindow {
    public interface OnDismissListener { void onDismiss(); }
    private boolean showing;
    public PopupWindow(View contentView, int width, int height, boolean focusable) {}
    public boolean isShowing() { return showing; }
    public void setBackgroundDrawable(Drawable b) {}
    public void setOutsideTouchable(boolean t) {}
    public void setTouchable(boolean t) {}
    public void setOnDismissListener(OnDismissListener l) {}
    public void showAtLocation(View parent, int gravity, int x, int y) { showing = true; }
    public void dismiss() { showing = false; }
}
""",
}


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="r5-dialog-styler-checks-") as tmp:
        work_dir = Path(tmp)
        classes_dir = work_dir / "classes"
        extra_src_dir = work_dir / "extra-stubs-src"
        extra_cls_dir = work_dir / "extra-stubs-classes"
        extra_cls_dir.mkdir(parents=True, exist_ok=True)

        extra_files = []
        for rel, src in EXTRA_RUNTIME_STUBS.items():
            dst = extra_src_dir / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            dst.write_text(src, encoding="utf-8")
            extra_files.append(str(dst))

        subprocess.run(
            [
                str(JDK / ("javac" + SUFFIX)),
                "-encoding",
                "UTF-8",
                "-source",
                "8",
                "-target",
                "8",
                "-Xlint:-options",
                "-cp",
                str(ensure_android_jar()),
                "-d",
                str(extra_cls_dir),
                *extra_files,
            ],
            check=True,
        )

        runtime_cp = compile_real_android_sources(
            classes_dir=classes_dir,
            work_dir=work_dir,
            test_sources=[],
        )
        test_cls_dir = work_dir / "test-classes"
        test_cls_dir.mkdir(parents=True, exist_ok=True)
        subprocess.run(
            [
                str(JDK / ("javac" + SUFFIX)),
                "-encoding",
                "UTF-8",
                "-source",
                "8",
                "-target",
                "8",
                "-Xlint:-options",
                "-cp",
                os.pathsep.join(str(p) for p in [extra_cls_dir, *runtime_cp]),
                "-d",
                str(test_cls_dir),
                str(ROOT / "android-tv/tests/R5DialogStylerChecks.java"),
            ],
            check=True,
        )
        subprocess.run(
            [
                str(JDK / ("java" + SUFFIX)),
                "-Dfile.encoding=UTF-8",
                f"-Djava.io.tmpdir={work_dir}",
                "-cp",
                os.pathsep.join(str(p) for p in [test_cls_dir, extra_cls_dir, *runtime_cp]),
                "com.pilipala.marcomovie.R5DialogStylerChecks",
                str(ROOT),
            ],
            cwd=ROOT,
            check=True,
        )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
