package com.pilipala.marcomovie;

import android.content.DialogInterface;
import android.graphics.*;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicReference;
import com.google.zxing.*;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;

/** App-owned QR pairing panel; no external QR service or persistent LAN listener. */
final class PhoneConfigDialog {
    final MainActivity a;
    ConfigTransferServer server;
    AppDialog dialog;
    boolean finished;
    final Runnable expiry = this::expire;

    void expire() {
        if (dialog != null && dialog.isShowing()) {
            dialog.dismiss();
            a.toast("二维码已过期，请重新打开手机配置");
        }
    }

    PhoneConfigDialog(MainActivity host) {
        a = host;
    }

    static String lanAddress() throws Exception {
        List<NetworkInterface> interfaces =
                Collections.list(NetworkInterface.getNetworkInterfaces());
        Collections.sort(
                interfaces,
                (a, b) -> {
                    int pa =
                            a.getName().startsWith("wlan")
                                    ? 0
                                    : a.getName().startsWith("eth") ? 1 : 2;
                    int pb =
                            b.getName().startsWith("wlan")
                                    ? 0
                                    : b.getName().startsWith("eth") ? 1 : 2;
                    return pa < pb ? -1 : (pa > pb ? 1 : 0);
                });
        for (NetworkInterface network : interfaces)
            if (network.isUp() && !network.isLoopback())
                for (InetAddress ip : Collections.list(network.getInetAddresses()))
                    if (ip instanceof Inet4Address && ip.isSiteLocalAddress())
                        return ip.getHostAddress();
        throw new java.io.IOException("No LAN address");
    }

    private void acquireKeepScreenOn() {
        if (!a.isTvDevice()) return;
        try {
            if (dialog != null && dialog.getWindow() != null) {
                dialog.getWindow()
                        .addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
            if (a.getWindow() != null) {
                a.getWindow().addFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
        } catch (Throwable ignored) {
        }
    }

    private void releaseKeepScreenOn() {
        if (!a.isTvDevice()) return;
        try {
            if (dialog != null && dialog.getWindow() != null) {
                dialog.getWindow()
                        .clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
            if (a.player == null && a.getWindow() != null) {
                a.getWindow()
                        .clearFlags(android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            }
        } catch (Throwable ignored) {
        }
    }

    private static View wrapQrQuietZone(MainActivity a, ImageView qr, int qrSize) {
        FrameLayout frame = new FrameLayout(a);
        GradientDrawable quiet = new GradientDrawable();
        quiet.setColor(Color.WHITE);
        quiet.setCornerRadius(a.dp(12));
        frame.setBackground(quiet);
        int pad = a.dp(8);
        frame.setPadding(pad, pad, pad, pad);
        frame.addView(qr, new FrameLayout.LayoutParams(qrSize, qrSize));
        return frame;
    }

    private void importPhoneFile(String text) throws Exception {
        String json = text.trim();
        if (json.startsWith("\ufeff")) json = json.substring(1).trim();
        if (!json.startsWith("{")) throw new java.io.IOException("请选择 JSON 配置文件");
        Cms.Config config = Cms.parseConfig(json, "");
        if (config.sites.isEmpty() && config.depots.length() == 0)
            throw new java.io.IOException("配置为空");
        CountDownLatch applied = new CountDownLatch(1);
        AtomicReference<Exception> failure = new AtomicReference<>();
        a.ui.post(
                () -> {
                    try {
                        if (server.expired() || a.isFinishing() || a.phoneConfig != this)
                            throw new java.io.IOException("Session closed");
                        a.saveConfig(config, "");
                        finished = true;
                        if (dialog != null) dialog.dismiss();
                    } catch (Exception e) {
                        failure.set(e);
                    } finally {
                        applied.countDown();
                    }
                });
        applied.await();
        if (failure.get() != null) throw failure.get();
    }

    void show() {
        if (!a.isTvDevice()) {
            MobileShell.showMobileImportDialog(a);
            return;
        }
        try {
            String ip = lanAddress();
            TvLocalSourceImporter files = new TvLocalSourceImporter(a);
            server =
                    ConfigTransferServer.withBatchImporter(
                                    (address, appendMerge) -> {
                                        List<SubscriptionManager.ImportSpec> specs =
                                                SubscriptionManager.parseImportSpecsStrict(address);
                                        boolean useTvMultiSource =
                                                a.isTvDevice()
                                                        && !a.privateMode
                                                        && a.multiSourceStore != null
                                                        && a.multiSourceStore.readState()
                                                                .initialized;
                                        if (specs.size() == 1
                                                && !appendMerge
                                                && !useTvMultiSource) {
                                            String onlyUrl = specs.get(0).url;
                                            Cms.Config config =
                                                    Cms.parseConfig(
                                                            SourceController.fetchImport(
                                                                    a, onlyUrl),
                                                            SourceController.importOrigin(onlyUrl));
                                            CountDownLatch applied = new CountDownLatch(1);
                                            AtomicReference<Exception> failure =
                                                    new AtomicReference<>();
                                            a.ui.post(
                                                    () -> {
                                                        try {
                                                            if (server.closed
                                                                    || a.isFinishing()
                                                                    || a.phoneConfig != this)
                                                                throw new java.io.IOException(
                                                                        "Session closed");
                                                            a.saveConfig(
                                                                    config,
                                                                    SourceController.importOrigin(
                                                                            onlyUrl));
                                                            finished = true;
                                                            if (dialog != null) dialog.dismiss();
                                                        } catch (Exception e) {
                                                            failure.set(e);
                                                        } finally {
                                                            applied.countDown();
                                                        }
                                                    });
                                            if (!applied.await(20, TimeUnit.SECONDS))
                                                throw new java.io.IOException("Apply timeout");
                                            if (failure.get() != null) throw failure.get();
                                            return;
                                        }
                                        SubscriptionManager.MergedResult merged =
                                                SourceController.fetchAndMergeImportSpecs(
                                                        a, specs, appendMerge);
                                        CountDownLatch applied = new CountDownLatch(1);
                                        AtomicReference<Exception> failure =
                                                new AtomicReference<>();
                                        a.ui.post(
                                                () -> {
                                                    try {
                                                        if (server.closed
                                                                || a.isFinishing()
                                                                || a.phoneConfig != this)
                                                            throw new java.io.IOException(
                                                                    "Session closed");
                                                        a.saveConfig(merged.config, merged.origin);
                                                        a.toast(
                                                                appendMerge
                                                                        ? ("已导入 "
                                                                                + merged.sourceCount
                                                                                + " 个源并自动分组（共 "
                                                                                + merged.config
                                                                                        .sites
                                                                                        .size()
                                                                                + " 条线路）")
                                                                        : ("已切换为新片源（共 "
                                                                                + merged.config
                                                                                        .sites
                                                                                        .size()
                                                                                + " 条线路，旧源已保留在管理订阅源）"));
                                                        finished = true;
                                                        if (dialog != null) dialog.dismiss();
                                                    } catch (Exception e) {
                                                        failure.set(e);
                                                    } finally {
                                                        applied.countDown();
                                                    }
                                                });
                                        if (!applied.await(20, TimeUnit.SECONDS))
                                            throw new java.io.IOException("Apply timeout");
                                        if (failure.get() != null) throw failure.get();
                                    },
                                    null)
                            .withFileImporter(this::importPhoneFile)
                            .withDocuments(
                                    new ConfigTransferServer.DocumentImporter() {
                                        public void add(String name, byte[] bytes)
                                                throws Exception {
                                            if (server.expired()
                                                    || a.phoneConfig != PhoneConfigDialog.this)
                                                throw new java.io.IOException("扫码导入已关闭");
                                            files.add(name, bytes, "", false);
                                        }

                                        public void finish() throws Exception {
                                            files.refresh();
                                            a.ui.post(
                                                    () -> {
                                                        if (a.phoneConfig
                                                                == PhoneConfigDialog.this) {
                                                            finished = true;
                                                            if (dialog != null) dialog.dismiss();
                                                        }
                                                    });
                                        }
                                    });
            String address = server.address(ip);
            String qrPayload = server.bindQrAddress(ip);
            int qrSize =
                    Math.min(a.dp(156), Math.max(a.dp(118), Math.round(a.windowHeight() * 0.27f)));
            BitMatrix matrix =
                    new QRCodeWriter().encode(qrPayload, BarcodeFormat.QR_CODE, qrSize, qrSize);
            int[] pixels = new int[qrSize * qrSize];
            for (int y = 0; y < qrSize; y++)
                for (int x = 0; x < qrSize; x++)
                    pixels[y * qrSize + x] = matrix.get(x, y) ? Color.BLACK : Color.WHITE;
            ImageView qr = new ImageView(a);
            qr.setTag("config-qr");
            qr.setContentDescription("手机扫码配置二维码");
            qr.setImageBitmap(Bitmap.createBitmap(pixels, qrSize, qrSize, Bitmap.Config.ARGB_8888));

            LinearLayout panel = a.row();
            panel.setClipChildren(false);
            panel.setClipToPadding(false);
            panel.setGravity(Gravity.CENTER_VERTICAL);
            panel.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));

            LinearLayout leftCol = a.vertical();
            leftCol.setGravity(Gravity.CENTER_HORIZONTAL);
            leftCol.addView(wrapQrQuietZone(a, qr, qrSize), new LinearLayout.LayoutParams(-2, -2));
            TextView expiryCap = a.text("有效 5 分钟 · 关闭即停止", 11.5f, MainActivity.MUTED);
            expiryCap.setGravity(Gravity.CENTER);
            expiryCap.setPadding(0, a.dp(6), 0, 0);
            leftCol.addView(expiryCap);
            LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(-2, -2);
            leftLp.rightMargin = a.dp(18);
            panel.addView(leftCol, leftLp);

            LinearLayout rightCol = a.vertical();
            rightCol.setClipChildren(false);
            rightCol.setClipToPadding(false);
            TextView note =
                    a.text(
                            "手机与电视连接同一 Wi-Fi，扫码可批量选择 ZIP 包、PY 脚本或 JSON 配置，也可粘贴配置地址（每行一个）。",
                            13.5f,
                            0xffdce3ed);
            note.setLineSpacing(a.dp(3), 1f);
            rightCol.addView(note);
            a.gap(rightCol, 10);

            TextView url = a.text(address, 12.5f, 0xff5ac8fa);
            url.setTag("config-phone-address");
            url.setSingleLine(true);
            url.setEllipsize(TextUtils.TruncateAt.MIDDLE);
            url.setPadding(a.dp(12), a.dp(8), a.dp(12), a.dp(8));
            url.setBackground(TvV17Surface.rounded(0x28000000, a.dp(10), 0x2cffffff, 1));
            rightCol.addView(url, new LinearLayout.LayoutParams(-1, -2));
            a.gap(rightCol, 12);

            LinearLayout mountRow = a.row();
            mountRow.setClipChildren(false);
            mountRow.setClipToPadding(false);
            mountRow.setGravity(Gravity.CENTER_VERTICAL);
            android.widget.Button localFile =
                    a.button(
                            "电视本地文件",
                            "config-file",
                            () -> {
                                if (dialog != null) dialog.dismiss();
                                a.pickConfig();
                            });
            localFile.setTextSize(13f);
            LinearLayout.LayoutParams localLp = new LinearLayout.LayoutParams(0, a.dp(40), 1f);
            localLp.rightMargin = a.dp(10);
            mountRow.addView(localFile, localLp);
            android.widget.Button emby =
                    a.button(
                            "连接 Emby",
                            "config-emby",
                            () -> {
                                if (dialog != null) dialog.dismiss();
                                EmbyEngine.connect(a);
                            });
            emby.setTextSize(13f);
            LinearLayout.LayoutParams embyLp = new LinearLayout.LayoutParams(0, a.dp(40), 1f);
            embyLp.rightMargin = a.dp(10);
            mountRow.addView(emby, embyLp);
            android.widget.Button alist =
                    a.button(
                            "挂载 AList",
                            "config-alist",
                            () -> {
                                if (dialog != null) dialog.dismiss();
                                AlistAccounts.openManager(a);
                            });
            alist.setTextSize(13f);
            mountRow.addView(alist, new LinearLayout.LayoutParams(0, a.dp(40), 1f));
            rightCol.addView(mountRow, new LinearLayout.LayoutParams(-1, -2));

            a.gap(rightCol, 8);
            android.widget.Button fullConsole =
                    a.button(
                            "手机全能网页控制台（导航 / 多仓 / 源核验 / 全部设置）",
                            "config-full-remote-console",
                            () -> {
                                if (dialog != null) dialog.dismiss();
                                TvRemoteConfigDialog.show(a, a::refresh);
                            });
            fullConsole.setTextSize(12.5f);
            rightCol.addView(fullConsole, new LinearLayout.LayoutParams(-1, a.dp(40)));

            panel.addView(rightCol, new LinearLayout.LayoutParams(0, -2, 1f));

            dialog =
                    new AppDialog.Builder(a)
                            .setTitle("手机扫码配置")
                            .setWide(true)
                            .setView(panel)
                            .setNeutralButton("遥控输入", (d, n) -> a.addressImportDialog())
                            .setPositiveButton("刷新二维码", (d, n) -> a.importDialog())
                            .setNegativeButton("完成", null)
                            .setDefaultFocusButton(DialogInterface.BUTTON_NEGATIVE)
                            .create();
            dialog.setOnDismissListener(
                    d -> {
                        a.ui.removeCallbacks(expiry);
                        if (finished) a.ui.postDelayed(this::close, 2000);
                        else close();
                    });
            dialog.show();
            acquireKeepScreenOn();
            if (dialog.getButton(-2) != null) dialog.getButton(-2).requestFocus();
            a.ui.postDelayed(expiry, TimeUnit.MINUTES.toMillis(5));
        } catch (Exception error) {
            close();
            a.toast("未能打开局域网配置，可先使用遥控输入或本地文件");
            a.addressImportDialog();
        }
    }

    void showLanSyncReceiver(final Runnable onUpdated) {
        if (a.privateMode) {
            a.toast("隐私空间内容严格本机隔离，不参与网络同步");
            return;
        }
        try {
            String ip = lanAddress();
            server =
                    new ConfigTransferServer(
                                    null,
                                    remoteJson -> {
                                        String merged =
                                                CloudSyncDialog.lanSyncHandler(a).sync(remoteJson);
                                        if (remoteJson != null && onUpdated != null) {
                                            a.ui.post(
                                                    () -> {
                                                        if (!a.isFinishing()) onUpdated.run();
                                                    });
                                        }
                                        return merged;
                                    })
                            .withBindHandler(CloudSyncDialog.lanBindHandler(a, onUpdated));
            final String address = server.address(ip);
            final String qrPayload = server.bindQrAddress(ip);
            int qrSize =
                    a.isTvDevice()
                            ? Math.min(
                                    a.dp(156),
                                    Math.max(a.dp(118), Math.round(a.windowHeight() * 0.27f)))
                            : Math.min(
                                    a.dp(172),
                                    Math.max(a.dp(132), Math.round(a.windowHeight() * 0.29f)));
            BitMatrix matrix =
                    new QRCodeWriter().encode(qrPayload, BarcodeFormat.QR_CODE, qrSize, qrSize);
            int[] pixels = new int[qrSize * qrSize];
            for (int y = 0; y < qrSize; y++)
                for (int x = 0; x < qrSize; x++)
                    pixels[y * qrSize + x] = matrix.get(x, y) ? Color.BLACK : Color.WHITE;
            ImageView qr = new ImageView(a);
            qr.setTag("lan-sync-qr");
            qr.setContentDescription("本机局域网同步接收二维码");
            qr.setImageBitmap(Bitmap.createBitmap(pixels, qrSize, qrSize, Bitmap.Config.ARGB_8888));

            final LinearLayout panel;
            if (a.isTvDevice()) {
                panel = a.row();
                panel.setClipChildren(false);
                panel.setClipToPadding(false);
                panel.setGravity(Gravity.CENTER_VERTICAL);
                panel.setPadding(a.dp(4), a.dp(4), a.dp(4), a.dp(4));

                LinearLayout leftCol = a.vertical();
                leftCol.setGravity(Gravity.CENTER_HORIZONTAL);
                leftCol.addView(
                        wrapQrQuietZone(a, qr, qrSize), new LinearLayout.LayoutParams(-2, -2));
                TextView expiryCap = a.text("接收码 5 分钟有效", 11.5f, MainActivity.MUTED);
                expiryCap.setGravity(Gravity.CENTER);
                expiryCap.setPadding(0, a.dp(6), 0, 0);
                leftCol.addView(expiryCap);
                LinearLayout.LayoutParams leftLp = new LinearLayout.LayoutParams(-2, -2);
                leftLp.rightMargin = a.dp(18);
                panel.addView(leftCol, leftLp);

                LinearLayout rightCol = a.vertical();
                TextView note =
                        a.text(
                                "保持此窗口打开（5 分钟内有效）。在同局域网的另一台设备打开「多端网络同步 → 连接局域网其他设备」，输入下方地址或扫码获取地址即可双向合并：",
                                13.5f,
                                0xffdce3ed);
                note.setLineSpacing(a.dp(3), 1f);
                rightCol.addView(note);
                a.gap(rightCol, 10);

                TextView url = a.text(address, 12.5f, 0xff5ac8fa);
                url.setTag("lan-sync-address");
                url.setSingleLine(true);
                url.setEllipsize(TextUtils.TruncateAt.MIDDLE);
                url.setPadding(a.dp(12), a.dp(8), a.dp(12), a.dp(8));
                url.setBackground(TvV17Surface.rounded(0x28000000, a.dp(10), 0x2cffffff, 1));
                rightCol.addView(url, new LinearLayout.LayoutParams(-1, -2));
                panel.addView(rightCol, new LinearLayout.LayoutParams(0, -2, 1f));
            } else {
                panel = a.vertical();
                panel.setGravity(Gravity.CENTER_HORIZONTAL);
                TextView note =
                        a.text(
                                "保持此窗口打开（5 分钟内有效）。在同局域网的另一台设备打开「多端网络同步 → 连接局域网其他设备」，输入下方地址或扫码获取地址即可双向合并：",
                                13.5f,
                                MainActivity.MUTED);
                note.setLineSpacing(a.dp(3), 1f);
                panel.addView(note);
                a.gap(panel, 12);
                panel.addView(
                        wrapQrQuietZone(a, qr, qrSize), new LinearLayout.LayoutParams(-2, -2));
                TextView url = a.text(address, 12.5f, 0xff5ac8fa);
                url.setTag("lan-sync-address");
                url.setGravity(Gravity.CENTER);
                url.setPadding(0, a.dp(10), 0, a.dp(4));
                panel.addView(url);
                android.widget.Button copyBtn =
                        a.navButton(
                                "复制同步地址",
                                "lan-sync-copy",
                                () -> {
                                    android.content.ClipboardManager cm =
                                            (android.content.ClipboardManager)
                                                    a.getSystemService(
                                                            android.content.Context
                                                                    .CLIPBOARD_SERVICE);
                                    if (cm != null) {
                                        cm.setPrimaryClip(
                                                android.content.ClipData.newPlainText(
                                                        "Marco Movie 局域网同步", address));
                                        a.toast("已复制局域网同步地址");
                                    }
                                });
                LinearLayout.LayoutParams cpLp = new LinearLayout.LayoutParams(-2, a.dp(36));
                cpLp.topMargin = a.dp(6);
                panel.addView(copyBtn, cpLp);
                a.gap(panel, 6);
                panel.addView(a.text("接收码有效 5 分钟 · 关闭窗口即停止监听", 12, MainActivity.MUTED));
            }
            dialog =
                    new AppDialog.Builder(a)
                            .setTitle("本机局域网接收码")
                            .setWide(a.isTvDevice())
                            .setView(panel)
                            .setPositiveButton(
                                    "刷新接收码",
                                    (d, n) -> {
                                        if (a.phoneConfig != null) a.phoneConfig.close();
                                        a.phoneConfig = new PhoneConfigDialog(a);
                                        a.phoneConfig.showLanSyncReceiver(onUpdated);
                                    })
                            .setNegativeButton("完成并关闭", null)
                            .setDefaultFocusButton(DialogInterface.BUTTON_NEGATIVE)
                            .create();
            dialog.setOnDismissListener(
                    d -> {
                        a.ui.removeCallbacks(expiry);
                        close();
                    });
            dialog.show();
            acquireKeepScreenOn();
            if (a.isTvDevice() && dialog.getButton(-2) != null) {
                dialog.getButton(-2).requestFocus();
            }
            a.ui.postDelayed(expiry, TimeUnit.MINUTES.toMillis(5));
        } catch (Exception error) {
            close();
            a.toast("无法获取本机局域网地址，请确认已连接 Wi-Fi 或有线局域网");
        }
    }

    void close() {
        a.ui.removeCallbacks(expiry);
        releaseKeepScreenOn();
        if (server != null) server.close();
        if (a.phoneConfig == this) a.phoneConfig = null;
    }
}
