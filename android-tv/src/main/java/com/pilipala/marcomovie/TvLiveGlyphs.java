package com.pilipala.marcomovie;

import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.view.View;

/** TV-safe icons drawn on a 24 by 24 grid. */
final class TvLiveGlyphs extends View {
    enum Icon {
        STAR, STAR_OUTLINE, PLAY, SIGNAL, HISTORY, REORDER, SEARCH, MORE, QR, REFRESH,
        CHEVRON_DOWN, CHEVRON_RIGHT, CHECK
    }

    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path path = new Path();
    private Icon icon;

    TvLiveGlyphs(MainActivity a, Icon icon, int color) {
        super(a);
        paint.setColor(color);
        paint.setStrokeWidth(1.8f);
        paint.setStrokeCap(Paint.Cap.ROUND);
        paint.setStrokeJoin(Paint.Join.ROUND);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        setIcon(icon);
    }

    void setTone(int color) {
        if (paint.getColor() == color) return;
        paint.setColor(color);
        invalidate();
    }

    void setIcon(Icon next) {
        if (icon == next) return;
        icon = next;
        path.rewind();
        paint.setStyle(Paint.Style.STROKE);
        switch (next) {
            case STAR:
                paint.setStyle(Paint.Style.FILL);
                star();
                break;
            case STAR_OUTLINE:
                star();
                break;
            case PLAY:
                paint.setStyle(Paint.Style.FILL);
                path.moveTo(7, 4);
                path.lineTo(21, 12);
                path.lineTo(7, 20);
                path.close();
                break;
            case SIGNAL:
                line(5, 18, 5, 14);
                line(10, 18, 10, 11);
                line(15, 18, 15, 8);
                line(20, 18, 20, 5);
                break;
            case HISTORY:
                path.addArc(4.5f, 4.5f, 20.5f, 20.5f, 205, 315);
                path.moveTo(4, 5);
                path.lineTo(4, 10);
                path.lineTo(9, 10);
                path.moveTo(12.5f, 8);
                path.lineTo(12.5f, 13);
                path.lineTo(16, 15);
                break;
            case REORDER:
                line(8, 5, 8, 19);
                path.moveTo(4, 9);
                path.lineTo(8, 5);
                path.lineTo(12, 9);
                line(16, 5, 16, 19);
                path.moveTo(12, 15);
                path.lineTo(16, 19);
                path.lineTo(20, 15);
                break;
            case SEARCH:
                path.addCircle(10.5f, 10.5f, 5.5f, Path.Direction.CW);
                line(14.5f, 14.5f, 20, 20);
                break;
            case MORE:
                paint.setStyle(Paint.Style.FILL);
                for (int x = 5; x <= 19; x += 7) {
                    path.addCircle(x, 12, 1.55f, Path.Direction.CW);
                }
                break;
            case QR:
                path.addRect(4, 4, 9.5f, 9.5f, Path.Direction.CW);
                path.addRect(14.5f, 4, 20, 9.5f, Path.Direction.CW);
                path.addRect(4, 14.5f, 9.5f, 20, Path.Direction.CW);
                path.moveTo(14.5f, 14.5f);
                path.lineTo(17.25f, 14.5f);
                path.lineTo(17.25f, 17.25f);
                path.lineTo(20, 17.25f);
                path.lineTo(20, 20);
                line(14.5f, 20, 14.5f, 18.5f);
                break;
            case REFRESH:
                path.addArc(4.5f, 4.5f, 19.5f, 19.5f, -32, 304);
                path.moveTo(19.5f, 4);
                path.lineTo(19.5f, 9);
                path.lineTo(14.5f, 9);
                break;
            case CHEVRON_DOWN:
                path.moveTo(5, 9);
                path.lineTo(12, 16);
                path.lineTo(19, 9);
                break;
            case CHEVRON_RIGHT:
                path.moveTo(9, 5);
                path.lineTo(16, 12);
                path.lineTo(9, 19);
                break;
            case CHECK:
                path.moveTo(5, 12);
                path.lineTo(10, 17);
                path.lineTo(19, 7);
                break;
        }
        invalidate();
    }

    private void star() {
        for (int i = 0; i < 10; i++) {
            double angle = i * Math.PI / 5 - Math.PI / 2;
            float radius = (i & 1) == 0 ? 9.5f : 4.4f;
            float x = 12f + radius * (float) Math.cos(angle);
            float y = 12f + radius * (float) Math.sin(angle);
            if (i == 0) path.moveTo(x, y);
            else path.lineTo(x, y);
        }
        path.close();
    }

    private void line(float x1, float y1, float x2, float y2) {
        path.moveTo(x1, y1);
        path.lineTo(x2, y2);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        float size = Math.min(getWidth(), getHeight());
        int saved = canvas.save();
        canvas.translate((getWidth() - size) * .5f, (getHeight() - size) * .5f);
        canvas.scale(size / 24f, size / 24f);
        canvas.drawPath(path, paint);
        canvas.restoreToCount(saved);
    }
}
