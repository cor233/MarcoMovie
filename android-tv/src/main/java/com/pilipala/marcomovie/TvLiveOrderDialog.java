// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.app.Dialog;
import android.graphics.Bitmap;
import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.util.List;

final class TvLiveOrderDialog {
    private TvLiveOrderDialog() {}

    static void show(
            final MainActivity a,
            final String groupName,
            final List<LiveCatalog.Channel> channels,
            final List<LiveCatalog.Channel> defaultChannels,
            final Runnable onChanged) {
        if (a == null || a.isFinishing() || channels == null || channels.isEmpty()) return;
        LinearLayout root = a.vertical();
        root.setGravity(Gravity.CENTER_HORIZONTAL);
        root.setPadding(a.dp(8), a.dp(6), a.dp(8), a.dp(6));

        TextView sub =
                a.text(
                        "手机与电视连接同一 Wi-Fi 后扫码，即可在手机网页拖动排序「" + groupName + "」并实时同步到电视。",
                        12.5f,
                        TvLiveStyle.MUTED);
        sub.setGravity(Gravity.CENTER);
        root.addView(sub, new LinearLayout.LayoutParams(-1, -2));
        a.gap(root, 12);

        ImageView qrImg = new ImageView(a);
        int qrPx = a.dp(172);
        GradientDrawable qrFrame = TvLiveStyle.rounded(a, TvLiveStyle.FOCUS, TvLiveStyle.ROW_RADIUS);
        qrImg.setBackground(qrFrame);
        qrImg.setPadding(a.dp(8), a.dp(8), a.dp(8), a.dp(8));
        root.addView(qrImg, new LinearLayout.LayoutParams(qrPx, qrPx));

        TextView urlTv = a.text("", 11f, TvLiveStyle.MUTED);
        urlTv.setGravity(Gravity.CENTER);
        urlTv.setPadding(0, a.dp(8), 0, a.dp(4));
        root.addView(urlTv, new LinearLayout.LayoutParams(-1, -2));

        final TextView statusTv = a.text("等待手机连接…", 12f, TvLiveStyle.TEXT);
        statusTv.setGravity(Gravity.CENTER);
        root.addView(statusTv, new LinearLayout.LayoutParams(-1, -2));

        final LiveOrderServer[] serverRef = new LiveOrderServer[1];
        try {
            String ip = PhoneConfigDialog.lanAddress();
            if (ip != null && !ip.isEmpty()) {
                serverRef[0] =
                        new LiveOrderServer(
                                ip,
                                groupName,
                                channels,
                                defaultChannels != null && !defaultChannels.isEmpty()
                                        ? defaultChannels
                                        : channels,
                                new LiveOrderServer.Listener() {
                                    @Override
                                    public void onOrderSaved(List<String> orderedKeys) {
                                        a.ui.post(
                                                () -> {
                                                    if (a.isFinishing()) return;
                                                    LivePreferences.setGroupCustomOrderKeys(
                                                            a, groupName, orderedKeys);
                                                    statusTv.setText("已同步手机排台");
                                                    if (onChanged != null) onChanged.run();
                                                });
                                    }

                                    @Override
                                    public void onOrderReset() {
                                        a.ui.post(
                                                () -> {
                                                    if (a.isFinishing()) return;
                                                    LivePreferences.reorderChannel(
                                                            a,
                                                            groupName,
                                                            channels,
                                                            0,
                                                            LivePreferences.ORDER_RESET);
                                                    statusTv.setText("已恢复本组默认排序");
                                                    if (onChanged != null) onChanged.run();
                                                });
                                    }
                                });
                String url = serverRef[0].url();
                Bitmap qr = TvQrInputHelper.renderQrBitmap(url, qrPx);
                if (qr != null) qrImg.setImageBitmap(qr);
                urlTv.setText(url);
            } else {
                qrImg.setVisibility(View.GONE);
                urlTv.setText("未检测到局域网连接");
                statusTv.setText("请先连接 Wi-Fi 或网线");
                statusTv.setTextColor(TvLiveStyle.MUTED);
            }
        } catch (Exception err) {
            qrImg.setVisibility(View.GONE);
            urlTv.setText("扫码服务启动失败");
            statusTv.setText("请使用遥控器上下键排台");
            statusTv.setTextColor(TvLiveStyle.MUTED);
        }

        Dialog qrDlg =
                new AppDialog.Builder(a)
                        .setTitle("手机扫码排台 · " + groupName)
                        .setView(root)
                        .setPositiveButton("完成", null)
                        .create();
        qrDlg.setOnDismissListener(
                d -> {
                    if (serverRef[0] != null) {
                        serverRef[0].close();
                        serverRef[0] = null;
                    }
                });
        qrDlg.show();
    }
}
