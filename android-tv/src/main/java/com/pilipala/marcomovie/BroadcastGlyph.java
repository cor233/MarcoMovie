package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RectF;
import android.view.View;

/** Lightweight vector broadcast-signal emblem for the Live TV empty hero state. */
final class BroadcastGlyph extends View {
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private static final float[] RING_SCALES = {0.48f, 0.82f};
    private final RectF arc = new RectF();

    BroadcastGlyph(Context ctx, int color) {
        super(ctx);
        paint.setColor(color);
        paint.setStrokeCap(Paint.Cap.ROUND);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        int w = getWidth();
        int h = getHeight();
        if (w <= 0 || h <= 0) return;
        float cx = w * 0.5f;
        float cy = h * 0.54f;
        float r = Math.min(w, h) * 0.42f;

        paint.setStyle(Paint.Style.FILL);
        canvas.drawCircle(cx, cy, r * 0.16f, paint);

        paint.setStyle(Paint.Style.STROKE);
        paint.setStrokeWidth(Math.max(2.5f, r * 0.11f));
        for (float scale : RING_SCALES) {
            float rad = r * scale;
            arc.set(cx - rad, cy - rad, cx + rad, cy + rad);
            canvas.drawArc(arc, -42f, 84f, false, paint);
            canvas.drawArc(arc, 138f, 84f, false, paint);
        }
        canvas.drawLine(cx, cy + r * 0.22f, cx, cy + r * 0.85f, paint);
        canvas.drawLine(cx - r * 0.36f, cy + r * 0.85f, cx + r * 0.36f, cy + r * 0.85f, paint);
    }
}
