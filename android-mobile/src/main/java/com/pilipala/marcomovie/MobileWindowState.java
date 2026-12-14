package com.pilipala.marcomovie;

import android.graphics.Rect;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Objects;

/**
 * Pure-JVM immutable value types representing live Android window geometry, system-bar/cutout
 * insets, and physical foldable hinge/fold features.
 *
 * <p>All types except {@link RectPx#toAndroidRect()} have zero Android runtime dependencies so
 * {@link MobilePostureLayout} can be verified deterministically on the host JVM across every phone,
 * foldable, tablet, and split-screen viewport.
 */
public final class MobileWindowState {
    private MobileWindowState() {}

    /** Immutable pixel rectangle in window or container coordinates. */
    public static final class RectPx {
        public static final RectPx EMPTY = new RectPx(0, 0, 0, 0);

        public final int left;
        public final int top;
        public final int right;
        public final int bottom;

        public RectPx(int left, int top, int right, int bottom) {
            this.left = left;
            this.top = top;
            this.right = right;
            this.bottom = bottom;
        }

        public int width() {
            return Math.max(0, right - left);
        }

        public int height() {
            return Math.max(0, bottom - top);
        }

        public int centerX() {
            return left + (right - left) / 2;
        }

        public int centerY() {
            return top + (bottom - top) / 2;
        }

        public boolean isEmpty() {
            return left >= right || top >= bottom;
        }

        public boolean intersects(RectPx other) {
            if (other == null || isEmpty() || other.isEmpty()) return false;
            return left < other.right
                    && other.left < right
                    && top < other.bottom
                    && other.top < bottom;
        }

        public Rect toAndroidRect() {
            return new Rect(left, top, right, bottom);
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof RectPx)) return false;
            RectPx r = (RectPx) o;
            return left == r.left && top == r.top && right == r.right && bottom == r.bottom;
        }

        @Override
        public int hashCode() {
            int h = left;
            h = 31 * h + top;
            h = 31 * h + right;
            h = 31 * h + bottom;
            return h;
        }

        @Override
        public String toString() {
            return "RectPx(" + left + ", " + top + ", " + right + ", " + bottom + ")";
        }
    }

    /** Immutable non-negative pixel insets along all four window edges. */
    public static final class InsetsPx {
        public static final InsetsPx EMPTY = new InsetsPx(0, 0, 0, 0);

        public final int left;
        public final int top;
        public final int right;
        public final int bottom;

        public InsetsPx(int left, int top, int right, int bottom) {
            this.left = Math.max(0, left);
            this.top = Math.max(0, top);
            this.right = Math.max(0, right);
            this.bottom = Math.max(0, bottom);
        }

        public InsetsPx max(InsetsPx other) {
            if (other == null) return this;
            return new InsetsPx(
                    Math.max(left, other.left),
                    Math.max(top, other.top),
                    Math.max(right, other.right),
                    Math.max(bottom, other.bottom));
        }

        public boolean isEmpty() {
            return left == 0 && top == 0 && right == 0 && bottom == 0;
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof InsetsPx)) return false;
            InsetsPx other = (InsetsPx) o;
            return left == other.left
                    && top == other.top
                    && right == other.right
                    && bottom == other.bottom;
        }

        @Override
        public int hashCode() {
            int h = left;
            h = 31 * h + top;
            h = 31 * h + right;
            h = 31 * h + bottom;
            return h;
        }

        @Override
        public String toString() {
            return "InsetsPx(" + left + ", " + top + ", " + right + ", " + bottom + ")";
        }
    }

    /** Immutable snapshot of an Android folding/hinge feature inside the current window. */
    public static final class FoldFeatureInfo {
        public static final int ORIENTATION_NONE = 0;
        public static final int ORIENTATION_VERTICAL = 1;
        public static final int ORIENTATION_HORIZONTAL = 2;

        public static final int STATE_UNKNOWN = 0;
        public static final int STATE_FLAT = 1;
        public static final int STATE_HALF_OPENED = 2;

        public static final int TYPE_UNKNOWN = 0;
        public static final int TYPE_FOLD = 1;
        public static final int TYPE_HINGE = 2;

        public static final int OCCLUSION_NONE = 0;
        public static final int OCCLUSION_FULL = 1;

        public static final FoldFeatureInfo NONE =
                new FoldFeatureInfo(
                        false,
                        RectPx.EMPTY,
                        ORIENTATION_NONE,
                        STATE_UNKNOWN,
                        TYPE_UNKNOWN,
                        false,
                        OCCLUSION_NONE);

        public final boolean present;
        public final RectPx boundsInWindow;
        public final int orientation;
        public final int state;
        public final int type;
        public final boolean isSeparating;
        public final int occlusionType;

        public FoldFeatureInfo(
                boolean present,
                RectPx boundsInWindow,
                int orientation,
                int state,
                int type,
                boolean isSeparating,
                int occlusionType) {
            this.present = present;
            this.boundsInWindow = boundsInWindow != null ? boundsInWindow : RectPx.EMPTY;
            this.orientation = orientation;
            this.state = state;
            this.type = type;
            this.isSeparating = isSeparating;
            this.occlusionType = occlusionType;
        }

        public boolean isActiveFoldOrHinge() {
            return present
                    && (isSeparating
                            || state == STATE_HALF_OPENED
                            || occlusionType == OCCLUSION_FULL);
        }

        public boolean isVerticalSeparating() {
            return isActiveFoldOrHinge() && orientation == ORIENTATION_VERTICAL;
        }

        public boolean isHorizontalSeparating() {
            return isActiveFoldOrHinge() && orientation == ORIENTATION_HORIZONTAL;
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof FoldFeatureInfo)) return false;
            FoldFeatureInfo other = (FoldFeatureInfo) o;
            return present == other.present
                    && orientation == other.orientation
                    && state == other.state
                    && type == other.type
                    && isSeparating == other.isSeparating
                    && occlusionType == other.occlusionType
                    && Objects.equals(boundsInWindow, other.boundsInWindow);
        }

        @Override
        public int hashCode() {
            return Objects.hash(
                    present, boundsInWindow, orientation, state, type, isSeparating, occlusionType);
        }

        @Override
        public String toString() {
            return "FoldFeatureInfo{present="
                    + present
                    + ", bounds="
                    + boundsInWindow
                    + ", orientation="
                    + orientation
                    + ", state="
                    + state
                    + ", type="
                    + type
                    + ", separating="
                    + isSeparating
                    + ", occlusion="
                    + occlusionType
                    + "}";
        }
    }

    /** Complete immutable snapshot of window dimensions, density, insets, cutout, and posture. */
    public static final class WindowSnapshot {
        public final int widthPx;
        public final int heightPx;
        public final float density;
        public final float fontScale;
        public final InsetsPx systemBars;
        public final InsetsPx displayCutout;
        public final List<RectPx> cutoutBounds;
        public final FoldFeatureInfo foldFeature;
        public final boolean inMultiWindow;
        public final boolean reducedMotion;

        public WindowSnapshot(
                int widthPx,
                int heightPx,
                float density,
                float fontScale,
                InsetsPx systemBars,
                InsetsPx displayCutout,
                List<RectPx> cutoutBounds,
                FoldFeatureInfo foldFeature,
                boolean inMultiWindow,
                boolean reducedMotion) {
            this.widthPx = Math.max(0, widthPx);
            this.heightPx = Math.max(0, heightPx);
            this.density =
                    (Float.isNaN(density) || Float.isInfinite(density) || density <= 0f)
                            ? 1f
                            : density;
            this.fontScale =
                    (Float.isNaN(fontScale) || Float.isInfinite(fontScale) || fontScale <= 0f)
                            ? 1f
                            : fontScale;
            this.systemBars = systemBars != null ? systemBars : InsetsPx.EMPTY;
            this.displayCutout = displayCutout != null ? displayCutout : InsetsPx.EMPTY;
            if (cutoutBounds == null || cutoutBounds.isEmpty()) {
                this.cutoutBounds = Collections.emptyList();
            } else {
                List<RectPx> copy = new ArrayList<>(cutoutBounds.size());
                for (RectPx r : cutoutBounds) {
                    if (r != null) copy.add(r);
                }
                this.cutoutBounds =
                        copy.isEmpty()
                                ? Collections.emptyList()
                                : Collections.unmodifiableList(copy);
            }
            this.foldFeature = foldFeature != null ? foldFeature : FoldFeatureInfo.NONE;
            this.inMultiWindow = inMultiWindow;
            this.reducedMotion = reducedMotion;
        }

        public float widthDp() {
            return widthPx / density;
        }

        public float heightDp() {
            return heightPx / density;
        }

        /** Element-wise maximum of system bar and display cutout insets (no double-subtraction). */
        public InsetsPx safeInsets() {
            return systemBars.max(displayCutout);
        }

        @Override
        public boolean equals(Object o) {
            if (this == o) return true;
            if (!(o instanceof WindowSnapshot)) return false;
            WindowSnapshot other = (WindowSnapshot) o;
            return widthPx == other.widthPx
                    && heightPx == other.heightPx
                    && Float.floatToIntBits(density) == Float.floatToIntBits(other.density)
                    && Float.floatToIntBits(fontScale) == Float.floatToIntBits(other.fontScale)
                    && inMultiWindow == other.inMultiWindow
                    && reducedMotion == other.reducedMotion
                    && Objects.equals(systemBars, other.systemBars)
                    && Objects.equals(displayCutout, other.displayCutout)
                    && Objects.equals(cutoutBounds, other.cutoutBounds)
                    && Objects.equals(foldFeature, other.foldFeature);
        }

        @Override
        public int hashCode() {
            return Objects.hash(
                    widthPx,
                    heightPx,
                    Float.floatToIntBits(density),
                    Float.floatToIntBits(fontScale),
                    systemBars,
                    displayCutout,
                    cutoutBounds,
                    foldFeature,
                    inMultiWindow,
                    reducedMotion);
        }

        @Override
        public String toString() {
            return "WindowSnapshot{"
                    + widthPx
                    + "x"
                    + heightPx
                    + "@"
                    + density
                    + ", fontScale="
                    + fontScale
                    + ", bars="
                    + systemBars
                    + ", cutout="
                    + displayCutout
                    + ", fold="
                    + foldFeature
                    + ", multiWindow="
                    + inMultiWindow
                    + ", reducedMotion="
                    + reducedMotion
                    + "}";
        }
    }
}
