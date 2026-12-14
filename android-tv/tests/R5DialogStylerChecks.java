// Copyright (C) 2026 Pilipala
// SPDX-License-Identifier: GPL-3.0-only
package com.pilipala.marcomovie;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.view.WindowManagerGlobal;
import android.widget.Button;
import android.widget.CheckBox;
import android.widget.CheckedTextView;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.RelativeLayout;
import android.widget.Switch;
import android.widget.TextView;
import android.widget.ToggleButton;
import java.io.InputStream;
import java.io.OutputStream;
import java.lang.reflect.Field;
import java.lang.reflect.Method;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.nio.file.Paths;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import sun.misc.Unsafe;

/** Pure JVM runtime + source-contract regression suite for M4-R5 (R5.1, R5.2, R5.3). */
public final class R5DialogStylerChecks {
    private static int checks;

    private static void check(boolean ok, String label) {
        checks++;
        if (!ok) {
            throw new AssertionError("FAILED: " + label);
        }
        System.out.println("PASS " + label);
    }

    private static MainActivity createHost(int winW, int winH, float density) throws Exception {
        Field uf = Unsafe.class.getDeclaredField("theUnsafe");
        uf.setAccessible(true);
        Unsafe unsafe = (Unsafe) uf.get(null);
        MainActivity host = (MainActivity) unsafe.allocateInstance(MainActivity.class);
        host.getResources().getDisplayMetrics().density = density;
        host.getResources().getDisplayMetrics().widthPixels = winW;
        host.getResources().getDisplayMetrics().heightPixels = winH;
        host.formFactor = TvLayoutPolicy.FORM_TV;
        host.usableWidth = winW;
        host.usableHeight = winH;
        setField(host, "ui", new Handler(Looper.getMainLooper()));
        host.root = new FrameLayout(host);
        host.root.dispatchAttachedToWindow();
        return host;
    }

    private static void setField(Object target, String name, Object value) throws Exception {
        Class<?> cls = target.getClass();
        while (cls != null) {
            try {
                Field f = cls.getDeclaredField(name);
                f.setAccessible(true);
                f.set(target, value);
                return;
            } catch (NoSuchFieldException ignored) {
                cls = cls.getSuperclass();
            }
        }
        throw new NoSuchFieldException(name);
    }

    private static Object invokeStatic(
            Class<?> cls, String name, Class<?>[] paramTypes, Object... args) throws Exception {
        Method m = cls.getDeclaredMethod(name, paramTypes);
        m.setAccessible(true);
        return m.invoke(null, args);
    }

    private static android.content.SharedPreferences memoryPreferences() {
        Map<String, Object> values = new LinkedHashMap<>();
        ClassLoader loader = R5DialogStylerChecks.class.getClassLoader();
        return (android.content.SharedPreferences)
                java.lang.reflect.Proxy.newProxyInstance(
                        loader,
                        new Class<?>[] {android.content.SharedPreferences.class},
                        (prefs, method, args) -> {
                            if ("edit".equals(method.getName())) {
                                Map<String, Object> changes = new LinkedHashMap<>();
                                return java.lang.reflect.Proxy.newProxyInstance(
                                        loader,
                                        new Class<?>[] {
                                            android.content.SharedPreferences.Editor.class
                                        },
                                        (editor, operation, fields) -> {
                                            if (operation.getName().startsWith("put")) {
                                                changes.put((String) fields[0], fields[1]);
                                                return editor;
                                            }
                                            if ("apply".equals(operation.getName())
                                                    || "commit".equals(operation.getName())) {
                                                values.putAll(changes);
                                                return true;
                                            }
                                            throw new AssertionError(operation.getName());
                                        });
                            }
                            if ("getAll".equals(method.getName()))
                                return new LinkedHashMap<>(values);
                            if ("contains".equals(method.getName()))
                                return values.containsKey(args[0]);
                            if (method.getName().startsWith("get"))
                                return values.getOrDefault(args[0], args[1]);
                            throw new AssertionError(method.getName());
                        });
    }

    private static void tickQr(java.util.concurrent.ExecutorService worker, long millis)
            throws Exception {
        SystemClock.advanceUptimeMs(millis);
        Handler.flushDelayedOnce();
        worker.submit(() -> {}).get(5, java.util.concurrent.TimeUnit.SECONDS);
        Handler.flushPending();
    }

    private static Cms.Site configCenter(String key) {
        Cms.Site site = new Cms.Site();
        site.key = key;
        site.name = key;
        site.api = "csp_PanConfig";
        return site;
    }

    private static FrameLayout openQrWindow(
            MainActivity a, Button anchor, Cms.Site source, int[] successes) {
        NetdiskQrBubble.arm(a, anchor, "quark", "夸克", source, () -> successes[0]++);
        FrameLayout dialog = new FrameLayout(a);
        FrameLayout body = new FrameLayout(a);
        dialog.addView(body);
        TextView text = new TextView(a);
        text.setText("等待扫码");
        body.addView(text);
        dialog.dispatchAttachedToWindow();
        check(
                NetdiskQrBubble.tryCapturePluginQrWindow(a, dialog, body),
                "capture the active QR window");
        return dialog;
    }

    private static void checkQrAccountOwnership() throws Exception {
        MainActivity a = createHost(960, 540, 1f);
        a.config = new Cms.Config();
        a.configOrigin = "fixture:qr";
        Cms.Site first = configCenter("source-A"), other = configCenter("source-B");
        a.config.sites.add(first);
        a.config.sites.add(other);
        a.prefs = memoryPreferences();
        a.prefs.edit().putString(Prefs.ACCOUNT_CONFIG_CENTER_KEY, first.key).apply();
        Context.setTestStore(NetdiskCookieSync.VAULT_PREF_NAME, memoryPreferences());
        setField(a, "engines", new LinkedHashMap<String, SourceEngine>());
        java.util.concurrent.ExecutorService worker =
                java.util.concurrent.Executors.newSingleThreadExecutor();
        setField(a, "worker", worker);
        Button anchor = new Button(a);
        a.root.addView(anchor);
        int[] successes = {0};
        try {
            String oldFlag =
                    "netdisk_obs_login_v2_"
                            + Integer.toHexString((a.configOrigin + "|" + first.key).hashCode())
                            + "_baidu";
            a.prefs.edit().putInt(oldFlag, 1).apply();
            Cms.Video card = new Cms.Video();
            card.title = "百度会员";
            card.remarks = "未登录";
            AccountPanel.harvestConfigCenterVideos(a, Collections.singletonList(card));
            check(
                    a.prefs.getInt(oldFlag, -1) == 0
                            && !AccountPanel.scopedPanLogins(a, first).contains("baidu")
                            && !AccountPanel.isDriveLoggedIn(a, "baidu"),
                    "explicit logout invalidates even an old migrated login flag and a VIP title");
            card.remarks = "VIP";
            AccountPanel.harvestConfigCenterVideos(a, Collections.singletonList(card));
            check(a.prefs.getInt(oldFlag, -1) == 0, "membership alone cannot restore a login");
            AccountPanel.recordObservedSpiderRow(a, "百度网盘 已绑定", "已启用");
            check(
                    AccountPanel.scopedPanLogins(a, first).contains("baidu"),
                    "confirmed login belongs to its source");
            AccountPanel.recordObservedSpiderRow(a, "百度网盘", "已退出");
            check(
                    !AccountPanel.scopedPanLogins(a, first).contains("baidu"),
                    "explicit row logout persists");

            Path unrelated = a.getFilesDir().toPath().resolve("tvfan/quark.txt");
            Files.createDirectories(unrelated.getParent());
            FrameLayout window = openQrWindow(a, anchor, first, successes);
            Files.write(unrelated, "__pus=fixture-source-B".getBytes(StandardCharsets.UTF_8));
            tickQr(worker, 800);
            check(
                    successes[0] == 0
                            && !NetdiskCookieSync.hasVaultCredential(a, "quark")
                            && NetdiskQrBubble.isArmedOrShowing(),
                    "source B's refresh while A awaits scanning cannot complete A or populate its vault");
            NetdiskQrBubble.tryShowForStructuredAction(a, other, "夸克", "登录成功", "", "");
            window.dispatchDetachedFromWindow();
            tickQr(worker, 800);
            tickQr(worker, 3500);
            check(
                    successes[0] == 0 && !NetdiskCookieSync.hasVaultCredential(a, "quark"),
                    "other source's late success cannot authenticate the current session");
            NetdiskQrBubble.arm(a, anchor, "115", "115", first, () -> successes[0]++);
            NetdiskQrBubble.tryShowForStructuredAction(a, first, "115", "授权成功", "", "");
            tickQr(worker, 3500);
            check(
                    successes[0] == 1 && !NetdiskCookieSync.hasVaultCredential(a, "115"),
                    "unverified plugin can confirm its own login without transferring another credential");

            Field uf = Unsafe.class.getDeclaredField("theUnsafe");
            uf.setAccessible(true);
            Unsafe unsafe = (Unsafe) uf.get(null);
            CspEngine verified = (CspEngine) unsafe.allocateInstance(CspEngine.class);
            setField(verified, "verifiedPanAccountStore", true);
            a.engines.put(first.key, verified);
            Path pan =
                    android.os.Environment.getExternalStorageDirectory()
                            .toPath()
                            .resolve("DuoDuo/.quark");
            Files.createDirectories(pan.getParent());
            window = openQrWindow(a, anchor, first, successes);
            Files.write(
                    pan,
                    "{\"user\":{\"cookie\":\"__pus=fixture-pan\"}}"
                            .getBytes(StandardCharsets.UTF_8));
            tickQr(worker, 800);
            check(
                    successes[0] == 1,
                    "a matching credential change alone does not close a pending QR window");
            window.dispatchDetachedFromWindow();
            tickQr(worker, 800);
            check(
                    successes[0] == 2 && NetdiskCookieSync.hasVaultCredential(a, "quark"),
                    "unique verified Pan engine may persist a changed provider record on its own window closure");
            CspEngine otherPan = (CspEngine) unsafe.allocateInstance(CspEngine.class);
            setField(otherPan, "verifiedPanAccountStore", true);
            a.engines.put(other.key, otherPan);
            NetdiskQrBubble.arm(a, anchor, "quark", "夸克", first, () -> successes[0]++);
            NetdiskQrBubble.tryShowForStructuredAction(a, first, "夸克", "登录成功", "", "");
            Files.write(
                    pan,
                    "{\"user\":{\"cookie\":\"__pus=other-pan\"}}".getBytes(StandardCharsets.UTF_8));
            tickQr(worker, 3500);
            check(
                    successes[0] == 3
                            && "__pus=fixture-pan"
                                    .equals(NetdiskCookieSync.readVaultMap(a).get("quark")),
                    "two Pan engines sharing storage can confirm the source but cannot transfer an ambiguous account");
            openQrWindow(a, anchor, first, successes);
            a.prefs.edit().putString(Prefs.ACCOUNT_CONFIG_CENTER_KEY, other.key).apply();
            tickQr(worker, 800);
            check(
                    !NetdiskQrBubble.isArmedOrShowing() && successes[0] == 3,
                    "switching source cancels the previous session");
        } finally {
            NetdiskQrBubble.dismissActive(false);
            Handler.clearPending();
            worker.shutdownNow();
        }
    }

    private static final class CustomPluginSwitch extends Button {
        CustomPluginSwitch(Context ctx) {
            super(ctx);
        }
    }

    private static void testToggleExclusionAndCapsuleDrawable(MainActivity a) throws Exception {
        FrameLayout decor = new FrameLayout(a);
        FrameLayout content = new FrameLayout(a);
        decor.addView(content);
        LinearLayout cardRoot = new LinearLayout(a);
        cardRoot.setOrientation(LinearLayout.VERTICAL);
        content.addView(cardRoot, new FrameLayout.LayoutParams(-1, -2));

        // 1. Horizontal row with sibling label + Switch (previously collapsed label & turned
        // Switch blue)
        LinearLayout switchRow = new LinearLayout(a);
        switchRow.setOrientation(LinearLayout.HORIZONTAL);
        TextView switchLabel = new TextView(a);
        switchLabel.setText("线路开关");
        Switch sw = new Switch(a);
        sw.setChecked(true);
        sw.setText("开启");
        switchRow.addView(switchLabel, new LinearLayout.LayoutParams(0, -2, 1f));
        switchRow.addView(
                sw, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, -2));
        cardRoot.addView(switchRow, new LinearLayout.LayoutParams(-1, -2));

        // 2. CheckBox, ToggleButton, CheckedTextView, custom Switch class
        CheckBox cb = new CheckBox(a);
        cb.setText("自动跳过片头");
        cb.setChecked(false);
        cardRoot.addView(cb, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout toggleRow = new LinearLayout(a);
        toggleRow.setOrientation(LinearLayout.HORIZONTAL);
        ToggleButton tb = new ToggleButton(a);
        tb.setText("开启");
        tb.setChecked(true);
        toggleRow.addView(tb, new LinearLayout.LayoutParams(-2, -2));
        cardRoot.addView(toggleRow, new LinearLayout.LayoutParams(-1, -2));

        CheckedTextView ctv = new CheckedTextView(a);
        ctv.setText("启用高清封面");
        ctv.setChecked(true);
        cardRoot.addView(ctv, new LinearLayout.LayoutParams(-1, -2));

        CustomPluginSwitch customSw = new CustomPluginSwitch(a);
        customSw.setText("关闭");
        cardRoot.addView(customSw, new LinearLayout.LayoutParams(-2, -2));

        boolean isBar1 =
                (Boolean)
                        invokeStatic(
                                PluginDialogStyler.class,
                                "isPluginHorizontalButtonBar",
                                new Class<?>[] {LinearLayout.class},
                                switchRow);
        boolean isBar2 =
                (Boolean)
                        invokeStatic(
                                PluginDialogStyler.class,
                                "isPluginHorizontalButtonBar",
                                new Class<?>[] {LinearLayout.class},
                                toggleRow);
        check(!isBar1 && !isBar2, "R5.1a Switch/ToggleButton rows excluded from button bar");

        invokeStatic(
                PluginDialogStyler.class,
                "styleHierarchyPass",
                new Class<?>[] {
                    MainActivity.class, ViewGroup.class, ViewGroup.class, int.class, int.class
                },
                a,
                decor,
                content,
                a.dp(620),
                a.dp(540));

        invokeStatic(
                PluginDialogStyler.class,
                "refreshSpiderButtonStates",
                new Class<?>[] {MainActivity.class, ViewGroup.class},
                a,
                cardRoot);

        check(
                switchLabel.getVisibility() == View.VISIBLE,
                "R5.1a sibling TextView beside Switch remains VISIBLE");
        check(
                sw.getBackground() instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "R5.1a Switch receives TvToggleCapsuleDrawable (never hollow blue capsule)");
        check(
                cb.getBackground() instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "R5.1a CheckBox receives TvToggleCapsuleDrawable");
        check(
                tb.getBackground() instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "R5.1a ToggleButton receives TvToggleCapsuleDrawable");
        check(
                ctv.getBackground() instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "R5.1a CheckedTextView receives TvToggleCapsuleDrawable");
        check(
                customSw.getBackground() instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "R5.1a custom *Switch widget receives TvToggleCapsuleDrawable");

        // Verify TvToggleCapsuleDrawable renders ON/OFF text + thumb + focus stroke on Canvas
        PluginDialogStyler.TvToggleCapsuleDrawable d =
                (PluginDialogStyler.TvToggleCapsuleDrawable) sw.getBackground();
        d.setBounds(0, 0, a.dp(76), a.dp(32));
        d.setState(new int[] {android.R.attr.state_checked, android.R.attr.state_focused});
        Canvas canvasOn = new Canvas();
        d.draw(canvasOn);
        check(
                canvasOn.fillRoundRectCount > 0
                        && canvasOn.drawCircleCount > 0
                        && canvasOn.drawTextCount > 0
                        && "开启".equals(canvasOn.lastText),
                "R5.1a TvToggleCapsuleDrawable renders checked pill, thumb, and '开启' label");

        d.setState(new int[] {});
        sw.setChecked(false);
        Canvas canvasOff = new Canvas();
        d.draw(canvasOff);
        check(
                canvasOff.fillRoundRectCount > 0
                        && canvasOff.drawCircleCount > 0
                        && "关闭".equals(canvasOff.lastText),
                "R5.1a TvToggleCapsuleDrawable renders unchecked pill, thumb, and '关闭' label");

        // Plain Button with toggle text must NOT get hollow blue 0xff82c4ff
        Button textOnBtn = new Button(a);
        textOnBtn.setText("开启");
        invokeStatic(
                PluginDialogStyler.class,
                "applyIosActionCapsuleStyle",
                new Class<?>[] {MainActivity.class, TextView.class, boolean.class},
                a,
                textOnBtn,
                true);
        Button textOffBtn = new Button(a);
        textOffBtn.setText("关闭");
        invokeStatic(
                PluginDialogStyler.class,
                "applyIosActionCapsuleStyle",
                new Class<?>[] {MainActivity.class, TextView.class, boolean.class},
                a,
                textOffBtn,
                false);
        check(
                textOnBtn.getCurrentTextColor() == 0xff4ade80
                        && textOffBtn.getCurrentTextColor() == 0xe6f5f5f7,
                "R5.1a toggle-text Buttons use green/slate instead of hollow blue");
    }

    private static void testRowRelativeAndListOverflow(MainActivity a) throws Exception {
        // Preserve existing public helper contracts
        check(
                PluginDialogStyler.shouldExpandToMatchParent(false, false)
                        && !PluginDialogStyler.shouldExpandToMatchParent(false, true)
                        && !PluginDialogStyler.shouldExpandToMatchParent(true, false),
                "R5.1b shouldExpandToMatchParent(2-arg) contract preserved");
        check(
                PluginDialogStyler.shouldPreserveFixedRowChildWidth(
                                false, false, false, false, 12, 128)
                        && !PluginDialogStyler.shouldPreserveFixedRowChildWidth(
                                false, true, true, false, 48, 128),
                "R5.1b shouldPreserveFixedRowChildWidth(6-arg) contract preserved");

        int maxInnerW = a.dp(560);

        // Horizontal row [ViewGroup leftCol, WRAP_CONTENT Switch]
        LinearLayout parentVertical = new LinearLayout(a);
        parentVertical.setOrientation(LinearLayout.VERTICAL);
        LinearLayout hRow = new LinearLayout(a);
        hRow.setOrientation(LinearLayout.HORIZONTAL);
        LinearLayout leftCol = new LinearLayout(a);
        leftCol.setOrientation(LinearLayout.VERTICAL);
        TextView leftTitle = new TextView(a);
        leftTitle.setText("开启加速通道");
        leftCol.addView(leftTitle, new LinearLayout.LayoutParams(-2, -2));
        Switch rightSw = new Switch(a);
        rightSw.setChecked(false);

        hRow.addView(leftCol, new LinearLayout.LayoutParams(-2, -2));
        hRow.addView(
                rightSw, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, -2));
        parentVertical.addView(
                hRow, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, -2));

        invokeStatic(
                PluginDialogStyler.class,
                "normalizeHorizontalOverflowRow",
                new Class<?>[] {MainActivity.class, LinearLayout.class, int.class},
                a,
                hRow,
                maxInnerW);
        LinearLayout.LayoutParams leftLp = (LinearLayout.LayoutParams) leftCol.getLayoutParams();
        LinearLayout.LayoutParams swLp = (LinearLayout.LayoutParams) rightSw.getLayoutParams();
        check(
                leftLp.width == 0 && leftLp.weight == 1f,
                "R5.1b horizontal row gives weight=1f to left ViewGroup column");
        check(
                swLp.weight == 0f && swLp.width != ViewGroup.LayoutParams.MATCH_PARENT,
                "R5.1b horizontal row preserves right Switch non-MATCH_PARENT & weight=0f");

        // Nested horizontal row inside RelativeLayout must NOT be forced MATCH_PARENT
        RelativeLayout relParent = new RelativeLayout(a);
        LinearLayout nestedHRow = new LinearLayout(a);
        nestedHRow.setOrientation(LinearLayout.HORIZONTAL);
        TextView nestedLabel = new TextView(a);
        nestedLabel.setText("标签");
        nestedHRow.addView(nestedLabel, new LinearLayout.LayoutParams(-2, -2));
        RelativeLayout.LayoutParams nestedRelLp =
                new RelativeLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, -2);
        nestedRelLp.addRule(RelativeLayout.ALIGN_PARENT_RIGHT);
        relParent.addView(nestedHRow, nestedRelLp);

        invokeStatic(
                PluginDialogStyler.class,
                "normalizeHorizontalOverflowRow",
                new Class<?>[] {MainActivity.class, LinearLayout.class, int.class},
                a,
                nestedHRow,
                maxInnerW);
        check(
                nestedHRow.getLayoutParams().width != ViewGroup.LayoutParams.MATCH_PARENT,
                "R5.1b horizontal row inside RelativeLayout not forced to MATCH_PARENT");

        // RelativeLayout [LinearLayout leftGroup, ALIGN_PARENT_RIGHT Switch]
        RelativeLayout relRow = new RelativeLayout(a);
        LinearLayout relLeftGroup = new LinearLayout(a);
        relLeftGroup.setOrientation(LinearLayout.VERTICAL);
        TextView relTitle = new TextView(a);
        relTitle.setText("多线路配置开关");
        relLeftGroup.addView(relTitle, new LinearLayout.LayoutParams(-2, -2));
        Switch relSw = new Switch(a);
        relSw.setChecked(true);
        relSw.setTranslationY(48f);

        RelativeLayout.LayoutParams rLeftLp =
                new RelativeLayout.LayoutParams(a.dp(700), ViewGroup.LayoutParams.WRAP_CONTENT);
        RelativeLayout.LayoutParams rRightLp =
                new RelativeLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        rRightLp.addRule(RelativeLayout.ALIGN_PARENT_RIGHT);
        relRow.addView(relLeftGroup, rLeftLp);
        relRow.addView(relSw, rRightLp);

        invokeStatic(
                PluginDialogStyler.class,
                "styleSubtree",
                new Class<?>[] {
                    MainActivity.class, View.class, ViewGroup.class, int.class, int.class, int.class
                },
                a,
                relRow,
                parentVertical,
                maxInnerW,
                a.dp(540),
                1);

        RelativeLayout.LayoutParams afterLeftLp =
                (RelativeLayout.LayoutParams) relLeftGroup.getLayoutParams();
        RelativeLayout.LayoutParams afterRightLp =
                (RelativeLayout.LayoutParams) relSw.getLayoutParams();
        check(
                afterRightLp.width != ViewGroup.LayoutParams.MATCH_PARENT
                        && afterLeftLp.width < maxInnerW
                        && afterLeftLp.getRules()[RelativeLayout.LEFT_OF] != 0
                        && relSw.getTranslationY() == 0f,
                "R5.1b RelativeLayout constrains left column with LEFT_OF and preserves right Switch");

        // styleListItem on Switch + RelativeLayout
        LinearLayout listItemRow = new LinearLayout(a);
        listItemRow.setOrientation(LinearLayout.HORIZONTAL);
        TextView liText = new TextView(a);
        liText.setText("启用网盘线路");
        Switch liSwitch = new Switch(a);
        listItemRow.addView(liText, new LinearLayout.LayoutParams(0, -2, 1f));
        listItemRow.addView(liSwitch, new LinearLayout.LayoutParams(-2, -2));
        invokeStatic(
                PluginDialogStyler.class,
                "styleListItem",
                new Class<?>[] {MainActivity.class, View.class, int.class},
                a,
                listItemRow,
                maxInnerW);
        check(
                liSwitch.getBackground() instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "R5.1b styleListItem routes Switch to TvToggleCapsuleDrawable");
    }

    private static void testAliasOvalAndOffsets(MainActivity a) throws Exception {
        check(
                "139".equals(PluginDialogStyler.detectDriveKeyFromLabel("逸动云盘"))
                        && "139".equals(PluginDialogStyler.detectDriveKeyFromLabel("逸动"))
                        && "139".equals(PluginDialogStyler.detectDriveKeyFromLabel("YDYUN")),
                "R5.1c detectDriveKeyFromLabel maps 逸动 / YDYUN -> 139");

        View v = new View(a);
        v.setTranslationX(32f);
        v.setTranslationY(96f);
        LinearLayout.LayoutParams mlp = new LinearLayout.LayoutParams(a.dp(800), a.dp(40));
        mlp.setMargins(-40, -20, -30, -25);
        v.setLayoutParams(mlp);
        invokeStatic(
                PluginDialogStyler.class,
                "clampOversizedBounds",
                new Class<?>[] {
                    MainActivity.class, View.class, int.class, int.class, boolean.class
                },
                a,
                v,
                a.dp(560),
                a.dp(540),
                false);
        check(
                v.getTranslationX() == 0f
                        && v.getTranslationY() == 0f
                        && mlp.leftMargin == 0
                        && mlp.rightMargin == 0
                        && mlp.topMargin == 0
                        && mlp.bottomMargin == 0,
                "R5.1c clampOversizedBounds zeros translationY and negative margins");

        // Stray bottom-right white OVAL semicircle view is hidden, while clickable OVAL stays
        View strayOval = new View(a);
        GradientDrawable ovalBg = new GradientDrawable();
        ovalBg.setShape(GradientDrawable.OVAL);
        ovalBg.setColor(Color.WHITE);
        strayOval.setBackground(ovalBg);
        FrameLayout.LayoutParams flp = new FrameLayout.LayoutParams(a.dp(96), a.dp(96));
        flp.gravity = Gravity.BOTTOM | Gravity.RIGHT;
        strayOval.setLayoutParams(flp);
        PluginDialogStyler.suppressDecorativeOvalIfNeeded(a, strayOval);
        check(
                strayOval.getVisibility() == View.GONE && flp.width == 0 && flp.height == 0,
                "R5.1c decorative OVAL semicircle suppressed to GONE");

        View clickableOval = new View(a);
        GradientDrawable ovalBg2 = new GradientDrawable();
        ovalBg2.setShape(GradientDrawable.OVAL);
        clickableOval.setBackground(ovalBg2);
        clickableOval.setOnClickListener(view -> {});
        clickableOval.setLayoutParams(new FrameLayout.LayoutParams(a.dp(40), a.dp(40)));
        PluginDialogStyler.suppressDecorativeOvalIfNeeded(a, clickableOval);
        check(
                clickableOval.getVisibility() == View.VISIBLE,
                "R5.1c clickable OVAL view preserved VISIBLE");

        // Drawable-less ImageView with OVAL background & negative bottomMargin is suppressed,
        // while an ImageView with a real drawable is preserved VISIBLE.
        ImageView strayIvOval = new ImageView(a);
        GradientDrawable ivOvalBg = new GradientDrawable();
        ivOvalBg.setShape(GradientDrawable.OVAL);
        ivOvalBg.setColor(Color.WHITE);
        strayIvOval.setBackground(ivOvalBg);
        FrameLayout.LayoutParams ivFlp = new FrameLayout.LayoutParams(a.dp(16), a.dp(16));
        ivFlp.bottomMargin = -a.dp(8);
        strayIvOval.setLayoutParams(ivFlp);
        PluginDialogStyler.suppressDecorativeOvalIfNeeded(a, strayIvOval);
        check(
                strayIvOval.getVisibility() == View.GONE && ivFlp.width == 0 && ivFlp.height == 0,
                "R5.1c drawable-less ImageView with OVAL background suppressed to GONE");

        ImageView realDrawableIv = new ImageView(a);
        GradientDrawable realIvBg = new GradientDrawable();
        realIvBg.setShape(GradientDrawable.OVAL);
        realIvBg.setColor(Color.WHITE);
        realDrawableIv.setBackground(realIvBg);
        realDrawableIv.setImageDrawable(new ColorDrawable(0xff0000ff));
        FrameLayout.LayoutParams realIvLp = new FrameLayout.LayoutParams(a.dp(40), a.dp(40));
        realIvLp.gravity = Gravity.BOTTOM | Gravity.RIGHT;
        realDrawableIv.setLayoutParams(realIvLp);
        PluginDialogStyler.suppressDecorativeOvalIfNeeded(a, realDrawableIv);
        check(
                realDrawableIv.getVisibility() == View.VISIBLE,
                "R5.1c ImageView with non-null drawable preserved VISIBLE");
    }

    private static void testQrArmGateAndCapturedAtMsGuard(MainActivity a) throws Exception {
        Cms.Video lineToggle = new Cms.Video();
        lineToggle.title = "线路开关";
        lineToggle.remarks = "控制显示线路";
        Cms.Video driveToggle = new Cms.Video();
        driveToggle.title = "夸克网盘开关";
        driveToggle.action = "kaiguan";
        Cms.Video sortItem = new Cms.Video();
        sortItem.title = "网盘排序";
        Cms.Video clearItem = new Cms.Video();
        clearItem.title = "清除夸克Cookie";
        Cms.Video folderItem = new Cms.Video();
        folderItem.title = "网盘设置";
        folderItem.tag = "folder";
        Cms.Video qrLoginItem = new Cms.Video();
        qrLoginItem.title = "夸克扫码登录";
        Cms.Video qrExplicit = new Cms.Video();
        qrExplicit.title = "获取二维码";

        check(
                !AccountPanel.shouldArmQrBubbleForEmbedItem(lineToggle, null)
                        && !AccountPanel.shouldArmQrBubbleForEmbedItem(driveToggle, "quark")
                        && !AccountPanel.shouldArmQrBubbleForEmbedItem(sortItem, null)
                        && !AccountPanel.shouldArmQrBubbleForEmbedItem(clearItem, "quark")
                        && !AccountPanel.shouldArmQrBubbleForEmbedItem(folderItem, null)
                        && AccountPanel.shouldArmQrBubbleForEmbedItem(qrLoginItem, "quark")
                        && AccountPanel.shouldArmQrBubbleForEmbedItem(qrExplicit, ""),
                "R5.1d shouldArmQrBubbleForEmbedItem rejects non-QR items ('线路开关') and allows QR login");

        // Verify NetdiskQrBubble refuses to fire '扫码成功' when capturedAtMs == 0L
        Handler.clearPending();
        Button anchor = new Button(a);
        a.root.addView(anchor, new FrameLayout.LayoutParams(-2, -2));
        NetdiskQrBubble.arm(a, anchor, "", "线路开关", null);
        SystemClock.advanceUptimeMs(1200L);
        Handler.flushDelayedOnce();
        NetdiskQrBubble.onPluginConfigRefreshed();
        Handler.flushPending();
        View toastView = a.root.findViewWithTag("app-toast");
        String toastText =
                toastView instanceof TextView ? ((TextView) toastView).getText().toString() : "";
        check(
                !toastText.contains("扫码成功"),
                "R5.1d NetdiskQrBubble blocks false '扫码成功' when capturedAtMs == 0L");
        NetdiskQrBubble.dismissActive(false);
        Handler.clearPending();
    }

    private static void testAccountPanelScalingAndContracts(MainActivity a) throws Exception {
        int[][] viewports = {{960, 540, 100}, {873, 491, 110}, {800, 450, 120}};
        for (int[] vp : viewports) {
            int visibleH = vp[1];
            int headH = 56;
            int footerH = 48;
            int verticalGaps = 38;
            int outerMarginY = 36;
            int bodyH =
                    AccountPanel.computeTvMaxBodyHeight(
                            visibleH, headH, footerH, verticalGaps, outerMarginY);
            check(
                    bodyH >= 120
                            && headH + footerH + verticalGaps + bodyH <= visibleH - outerMarginY,
                    "R5.2b computeTvMaxBodyHeight fits cleanly at UI_SCALE_PERCENT=" + vp[2] + "%");
        }

        // Runtime AccountPanel.setTvOverlaySuspended hide + dim=0 + restore exact DPAD focus
        android.app.Dialog mockAccountDlg = new android.app.Dialog(a);
        LinearLayout accPanel = new LinearLayout(a);
        Button quarkBtn = new Button(a);
        quarkBtn.setTag("account-drive:quark");
        Button actionBtn = new Button(a);
        actionBtn.setTag("account-action:pushCkShow");
        accPanel.addView(quarkBtn);
        accPanel.addView(actionBtn);
        mockAccountDlg.setContentView(accPanel);
        a.accountDialog = mockAccountDlg;
        mockAccountDlg.show();
        actionBtn.requestFocus();
        check(actionBtn.hasFocus(), "R5.2a AccountPanel actionBtn holds initial DPAD focus");

        AccountPanel.setTvOverlaySuspended(a, true);
        View accDecor = mockAccountDlg.getWindow().getDecorView();
        WindowManager.LayoutParams suspendedLp = mockAccountDlg.getWindow().getAttributes();
        check(
                accDecor.getVisibility() == View.INVISIBLE
                        && accDecor.getAlpha() == 0f
                        && suspendedLp.dimAmount == 0f
                        && (suspendedLp.flags & WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) != 0,
                "R5.2a setTvOverlaySuspended(true) hides AccountPanel decor & clears dim");

        quarkBtn.requestFocus(); // simulate focus moving elsewhere while suspended
        AccountPanel.setTvOverlaySuspended(a, false);
        Handler.flushPending();
        WindowManager.LayoutParams restoredLp = mockAccountDlg.getWindow().getAttributes();
        check(
                accDecor.getVisibility() == View.VISIBLE
                        && accDecor.getAlpha() == 1f
                        && restoredLp.dimAmount >= 0.5f
                        && (restoredLp.flags & WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE) == 0
                        && actionBtn.hasFocus(),
                "R5.2a setTvOverlaySuspended(false) restores AccountPanel visibility & exact DPAD focus");
        a.accountDialog = null;
        Handler.clearPending();
    }

    private static void testAppDialogSubtreeAndR53Runtime(MainActivity a) throws Exception {
        AppDialog.Builder builder = new AppDialog.Builder(a).setTitle("测试弹窗").setWide(true);
        AppDialog dlg = builder.create();

        LinearLayout container = new LinearLayout(a);
        container.setOrientation(LinearLayout.VERTICAL);
        LinearLayout nested = new LinearLayout(a);
        nested.setOrientation(LinearLayout.HORIZONTAL);
        container.addView(nested);

        Button normalBtn = new Button(a);
        normalBtn.setText("普通按钮");
        Button optOutBtn = new Button(a);
        optOutBtn.setText("主操作");
        optOutBtn.setTag(AppDialog.TAG_BUTTON_OPT_OUT, Boolean.TRUE);
        Switch sw = new Switch(a);
        sw.setText("子开关");
        EditText rawEt = new EditText(a);
        rawEt.setText("http://127.0.0.1:8080");

        nested.addView(normalBtn);
        nested.addView(optOutBtn);
        nested.addView(sw);
        nested.addView(rawEt);

        dlg.styleContentSubtree(container);

        check(
                normalBtn.getOnFocusChangeListener() != null,
                "R5.3a AppDialog recursively styles nested Button");
        check(
                optOutBtn.getOnFocusChangeListener() == null,
                "R5.3a AppDialog respects AppDialog.TAG_BUTTON_OPT_OUT opt-out tag");
        check(
                sw.getOnFocusChangeListener() != null && sw.isFocusable(),
                "R5.3a AppDialog styles nested CompoundButton without Button liquid-glass override");
        check(
                Boolean.TRUE.equals(rawEt.getTag(AppDialog.TAG_EDIT_STYLED))
                        && rawEt.getOnFocusChangeListener() != null,
                "R5.3a AppDialog recursively adapts nested EditText for TV");
        check(
                !container.getClipChildren() && !nested.getClipChildren(),
                "R5.3a AppDialog unclips nested ViewGroups for focus scale");

        // TvDanmuSearchDialog scaling & persistent anime selection highlight
        int pane100 = TvDanmuSearchDialog.computePaneHeightPx(a);
        MainActivity host110 = createHost(1920, 1080, 2.2f);
        int pane110 = TvDanmuSearchDialog.computePaneHeightPx(host110);
        MainActivity host120Tv = createHost(1920, 1080, 2.4f);
        int pane120Tv = TvDanmuSearchDialog.computePaneHeightPx(host120Tv);
        MainActivity hostTiny120 = createHost(800, 450, 1.2f);
        int paneTiny = TvDanmuSearchDialog.computePaneHeightPx(hostTiny120);
        check(
                pane100 >= a.dp(140)
                        && pane100 <= a.dp(270)
                        && pane110 >= host110.dp(140)
                        && pane110 <= host110.dp(270)
                        && pane120Tv >= host120Tv.dp(140)
                        && pane120Tv <= host120Tv.dp(270)
                        && paneTiny > 0
                        && paneTiny
                                <= 450
                                        - Math.min(hostTiny120.dp(48), 450 / 10)
                                        - hostTiny120.dp(248),
                "R5.3c TvDanmuSearchDialog dynamic paneHeight fits 100%/110%/120% scale without overflow");

        TextView animeRow = new TextView(a);
        TvDanmuSearchDialog.applyAnimeRowStyle(a, animeRow, false, true, "测试番剧 (12集)");
        check(
                animeRow.getText().toString().startsWith("▸ ")
                        && animeRow.getBackground() != null
                        && animeRow.getCurrentTextColor() == Color.WHITE,
                "R5.3c TvDanmuSearchDialog retains '▸ ' + tinted highlight when unfocused & selected");

        // CatPawSettings LAN relay Host/Origin/Response rewriting
        byte[] sampleReq =
                ("GET /authorize/tk1 HTTP/1.1\r\n"
                                + "Host: localhost:45678\r\n"
                                + "Origin: http://localhost:45678\r\n\r\n")
                        .getBytes(StandardCharsets.ISO_8859_1);
        byte[] rewrittenReq =
                CatPawSettings.LanCatPawRelay.rewriteRequestHeaders(
                        sampleReq, "127.0.0.1:9988", "http://127.0.0.1:9988");
        String reqOut = new String(rewrittenReq, StandardCharsets.ISO_8859_1);
        check(
                reqOut.contains("Host: 127.0.0.1:9988\r\n")
                        && reqOut.contains("Origin: http://127.0.0.1:9988\r\n"),
                "R5.3i CatPawSettings LanCatPawRelay rewrites Host & Origin to 127.0.0.1");

        String body = "{\"url\":\"http://127.0.0.1:9988/api\"}";
        byte[] sampleResp =
                ("HTTP/1.1 200 OK\r\n"
                                + "Content-Type: application/json\r\n"
                                + "Content-Length: "
                                + body.length()
                                + "\r\n\r\n"
                                + body)
                        .getBytes(StandardCharsets.UTF_8);
        byte[] rewrittenResp =
                CatPawSettings.LanCatPawRelay.rewriteResponseHost(
                        sampleResp, "127.0.0.1:9988", "localhost:45678");
        String respOut = new String(rewrittenResp, StandardCharsets.UTF_8);
        check(
                respOut.contains("http://localhost:45678/api")
                        && respOut.contains("Content-Length: " + (body.length() + 1)),
                "R5.3i CatPawSettings LanCatPawRelay rewrites response URLs and Content-Length");
    }

    private static void testSourceInvariants(Path root) throws Exception {
        Path tvSrc = root.resolve("android-tv/src/main/java/com/pilipala/marcomovie");
        String accountSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("AccountPanel.java")),
                        StandardCharsets.UTF_8);
        String spiderSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("SpiderGatewayDialog.java")),
                        StandardCharsets.UTF_8);
        String danmuSearchSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("TvDanmuSearchDialog.java")),
                        StandardCharsets.UTF_8);
        String scrapeSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("TvSeriesScrapeDialog.java")),
                        StandardCharsets.UTF_8);
        String cloudSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("CloudSyncDialog.java")),
                        StandardCharsets.UTF_8);
        String filterSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("VideoFilterDialog.java")),
                        StandardCharsets.UTF_8);
        String danmuPanelSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("DanmuSettingsPanel.java")),
                        StandardCharsets.UTF_8);
        String phoneSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("PhoneConfigDialog.java")),
                        StandardCharsets.UTF_8);
        String catPawSrc =
                new String(
                        Files.readAllBytes(tvSrc.resolve("CatPawSettings.java")),
                        StandardCharsets.UTF_8);

        check(
                accountSrc.contains("setTvOverlaySuspended")
                        && accountSrc.contains("核心网盘账号区")
                        && accountSrc.contains("全局顺序与同步工具区")
                        && accountSrc.contains("订阅源配置扩展区")
                        && accountSrc.contains("account-config-center-tabs")
                        && accountSrc.contains("account-merge-all-subscriptions")
                        && accountSrc.contains("account-embed-cat:home")
                        && !accountSrc.contains("\"全部网盘登录与启用\""),
                "R5.2 AccountPanel has 3 sections, overlay suspension, and preserved existing contracts");
        check(
                !spiderSrc.contains("new TvScrollView"),
                "R5.3b SpiderGatewayDialog eliminates double-nested TvScrollView");
        check(
                !danmuSearchSrc.contains("new ListView")
                        && danmuSearchSrc.contains("new TvScrollView"),
                "R5.3c TvDanmuSearchDialog replaces ListView with dual TvScrollView columns");
        check(
                scrapeSrc.contains("TvQrInputHelper.wrap(a, input, \"单集真实集号\")")
                        && scrapeSrc.contains("TvQrInputHelper.wrap(a, input, \"剧集刮削关键词\")")
                        && scrapeSrc.contains("TvQrInputHelper.wrap(a, input, \"弹幕番剧名称\")")
                        && scrapeSrc.contains("scrape-opt:")
                        && !scrapeSrc.contains(".setItems(\n                        items,"),
                "R5.3d TvSeriesScrapeDialog wraps all 3 EditTexts & toggles in-place without closing");
        check(
                cloudSrc.contains(".setWide(true)")
                        && !cloudSrc.contains("new CheckBox")
                        && cloudSrc.contains("cloud-sync-subs-toggle")
                        && cloudSrc.contains("AppDialog.TAG_BUTTON_OPT_OUT"),
                "R5.3e CloudSyncDialog uses .setWide(true), TvToggleRow, and syncNowBtn focus fix");
        check(
                filterSrc.contains(".setWide(true)")
                        && filterSrc.contains("video-filter-clear-all")
                        && filterSrc.contains("260L"),
                "R5.3f VideoFilterDialog upgrades TV to single-window multi-dimension linked panel");
        check(
                danmuPanelSrc.contains("new TvScrollView")
                        && danmuPanelSrc.contains("showAppDialog(")
                        && danmuPanelSrc.contains(".setDisableContentScroll(true)")
                        && !danmuPanelSrc.contains("public Window getWindow()"),
                "R5.3g DanmuSettingsPanel scrolls inside AppDialog without forwarding its window");
        check(
                phoneSrc.contains(".setWide(true)")
                        && phoneSrc.contains("wrapQrQuietZone")
                        && phoneSrc.contains("FLAG_KEEP_SCREEN_ON")
                        && phoneSrc.contains("BUTTON_NEGATIVE"),
                "R5.3h PhoneConfigDialog unifies wide 2-col TV layout, QR quiet-zone & FLAG_KEEP_SCREEN_ON");
        check(
                catPawSrc.contains("FEATURE_NO_TITLE")
                        && catPawSrc.contains("TvV17Theme.BACKGROUND")
                        && catPawSrc.contains("LanCatPawRelay")
                        && catPawSrc.contains("PhoneConfigDialog.lanAddress()"),
                "R5.3i CatPawSettings uses TvV17Theme.BACKGROUND, DPAD assist, and dynamic LAN relay");
    }

    private static int maxTvScrollViewNesting(View v, int currentDepth) {
        if (v == null) return currentDepth;
        int nextDepth = (v instanceof TvScrollView) ? currentDepth + 1 : currentDepth;
        int maxD = nextDepth;
        if (v instanceof ViewGroup) {
            ViewGroup vg = (ViewGroup) v;
            for (int i = 0; i < vg.getChildCount(); i++) {
                maxD = Math.max(maxD, maxTvScrollViewNesting(vg.getChildAt(i), nextDepth));
            }
        }
        return maxD;
    }

    private static void testChallengerRemediationRegressions(MainActivity a) throws Exception {
        // Challenge 3a: isSpiderDriveRow must reject Switch (with text or empty text)
        FrameLayout decor = new FrameLayout(a);
        FrameLayout content = new FrameLayout(a);
        decor.addView(content);
        LinearLayout cardRoot = new LinearLayout(a);
        cardRoot.setOrientation(LinearLayout.VERTICAL);
        content.addView(cardRoot, new FrameLayout.LayoutParams(-1, -2));

        LinearLayout driveSwitchRow1 = new LinearLayout(a);
        driveSwitchRow1.setOrientation(LinearLayout.HORIZONTAL);
        TextView dl1 = new TextView(a);
        dl1.setText("夸克线路");
        Switch sw1 = new Switch(a);
        sw1.setText("开启");
        sw1.setChecked(true);
        driveSwitchRow1.addView(dl1, new LinearLayout.LayoutParams(0, -2, 1f));
        driveSwitchRow1.addView(sw1, new LinearLayout.LayoutParams(-2, -2));
        cardRoot.addView(driveSwitchRow1, new LinearLayout.LayoutParams(-1, -2));

        LinearLayout driveSwitchRow2 = new LinearLayout(a);
        driveSwitchRow2.setOrientation(LinearLayout.HORIZONTAL);
        TextView dl2 = new TextView(a);
        dl2.setText("阿里线路");
        Switch sw2 = new Switch(a);
        sw2.setText("");
        sw2.setChecked(false);
        driveSwitchRow2.addView(dl2, new LinearLayout.LayoutParams(0, -2, 1f));
        driveSwitchRow2.addView(sw2, new LinearLayout.LayoutParams(-2, -2));
        cardRoot.addView(driveSwitchRow2, new LinearLayout.LayoutParams(-1, -2));

        // Challenge 3b: [TextView("自动跳过片头"), Button("开启")] must NOT hide TextView as GONE
        LinearLayout textBtnRow = new LinearLayout(a);
        textBtnRow.setOrientation(LinearLayout.HORIZONTAL);
        TextView skipLabel = new TextView(a);
        skipLabel.setText("自动跳过片头");
        Button toggleBtn = new Button(a);
        toggleBtn.setText("开启");
        textBtnRow.addView(skipLabel, new LinearLayout.LayoutParams(0, -2, 1f));
        textBtnRow.addView(toggleBtn, new LinearLayout.LayoutParams(-2, -2));
        cardRoot.addView(textBtnRow, new LinearLayout.LayoutParams(-1, -2));

        // Challenge 3c: Custom *Switch Button renders single text (TRANSPARENT) & reflects ON text
        CustomPluginSwitch customOnSw = new CustomPluginSwitch(a);
        customOnSw.setText("开启");
        cardRoot.addView(customOnSw, new LinearLayout.LayoutParams(-2, -2));

        invokeStatic(
                PluginDialogStyler.class,
                "styleHierarchyPass",
                new Class<?>[] {
                    MainActivity.class, ViewGroup.class, ViewGroup.class, int.class, int.class
                },
                a,
                decor,
                content,
                a.dp(620),
                a.dp(540));

        check(
                sw1.getBackground() instanceof PluginDialogStyler.TvToggleCapsuleDrawable
                        && sw2.getBackground()
                                instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "C3.1 Switch inside drive-named row receives TvToggleCapsuleDrawable (never hijacked as drive row)");
        check(
                skipLabel.getVisibility() == View.VISIBLE,
                "C3.2 [TextView, Button('开启')] preserves TextView VISIBLE");
        check(
                customOnSw.getCurrentTextColor() == Color.TRANSPARENT
                        && customOnSw.getBackground()
                                instanceof PluginDialogStyler.TvToggleCapsuleDrawable,
                "C3.3a Custom *Switch Button hides raw TextView text to avoid double text");
        PluginDialogStyler.TvToggleCapsuleDrawable customDrawable =
                (PluginDialogStyler.TvToggleCapsuleDrawable) customOnSw.getBackground();
        customDrawable.setBounds(0, 0, a.dp(76), a.dp(32));
        Canvas customCanvas = new Canvas();
        customDrawable.draw(customCanvas);
        check(
                "开启".equals(customCanvas.lastText),
                "C3.3b Custom *Switch Button with text='开启' renders '开启' on TvToggleCapsuleDrawable");

        // Challenge 3d: Horizontal ListView row with "关闭" button must NOT be forced to 180dp
        ListView lv = new ListView(a);
        LinearLayout lvRow = new LinearLayout(a);
        lvRow.setOrientation(LinearLayout.HORIZONTAL);
        TextView lvLabel = new TextView(a);
        lvLabel.setText("测试项");
        Button lvCloseBtn = new Button(a);
        lvCloseBtn.setText("关闭");
        lvCloseBtn.setLayoutParams(
                new LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        lvRow.addView(lvLabel, new LinearLayout.LayoutParams(0, -2, 1f));
        lvRow.addView(lvCloseBtn);
        lv.addView(lvRow);
        invokeStatic(
                PluginDialogStyler.class,
                "styleListItem",
                new Class<?>[] {MainActivity.class, View.class, int.class},
                a,
                lvRow,
                a.dp(560));
        check(
                lvCloseBtn.getLayoutParams().width != a.dp(180),
                "C3.4 styleListItem horizontal row '关闭' button not forced to 180dp");

        // Challenge 6: AccountPanel keyword ordering & tiny viewport floor
        Cms.Video qrToggle = new Cms.Video();
        qrToggle.title = "扫码开关";
        Cms.Video qrClear = new Cms.Video();
        qrClear.title = "清除二维码缓存";
        check(
                !AccountPanel.shouldArmQrBubbleForEmbedItem(qrToggle, "quark")
                        && !AccountPanel.shouldArmQrBubbleForEmbedItem(qrClear, "quark"),
                "C6.1 shouldArmQrBubbleForEmbedItem rejects '扫码开关' and '清除二维码缓存'");
        int tinyBodyH = AccountPanel.computeTvMaxBodyHeight(300, 120, 100, 60, 40);
        check(
                tinyBodyH == 0,
                "C6.2 computeTvMaxBodyHeight never exceeds available budget on tiny viewport");

        // Challenge 1 & Reviewer Minor 1: AOSP detach race + async QR unsuspend
        Handler.clearPending();
        android.app.Dialog mockAccDlg = new android.app.Dialog(a);
        LinearLayout accRoot = new LinearLayout(a);
        Button accBtn = new Button(a);
        accBtn.setTag("account-drive:quark");
        accRoot.addView(accBtn);
        mockAccDlg.setContentView(accRoot);
        a.accountDialog = mockAccDlg;
        mockAccDlg.show();
        accBtn.requestFocus();

        FrameLayout pluginDecor = new FrameLayout(a);
        FrameLayout pluginContent = new FrameLayout(a);
        pluginDecor.addView(pluginContent);
        LinearLayout pluginCard = new LinearLayout(a);
        Button okBtn = new Button(a);
        okBtn.setText("确定");
        pluginCard.addView(okBtn);
        pluginContent.addView(pluginCard);
        WindowManager.LayoutParams pluginWlp = new WindowManager.LayoutParams();
        pluginWlp.type = WindowManager.LayoutParams.TYPE_APPLICATION;
        pluginDecor.setLayoutParams(pluginWlp);
        pluginDecor.dispatchAttachedToWindow();
        WindowManagerGlobal.getInstance().mViews.clear();
        WindowManagerGlobal.getInstance().mViews.add(pluginDecor);

        invokeStatic(
                PluginDialogStyler.class,
                "stylePluginDecor",
                new Class<?>[] {MainActivity.class, ViewGroup.class, ViewGroup.class},
                a,
                pluginDecor,
                pluginContent);
        View accDecor = mockAccDlg.getWindow().getDecorView();
        check(
                accDecor.getVisibility() == View.INVISIBLE && accDecor.getAlpha() == 0f,
                "C1a AccountPanel suspended while non-QR plugin dialog is open");

        // Simulate real AOSP ViewRootImpl.doDie: onViewDetachedFromWindow fires BEFORE
        // attachedToWindow=false AND BEFORE WindowManagerGlobal.mViews removes pluginDecor!
        pluginDecor.dispatchAospDetachedFromWindow();
        check(
                accDecor.getVisibility() == View.VISIBLE && accDecor.getAlpha() == 1f,
                "C1b AccountPanel immediately restored during AOSP onViewDetachedFromWindow race");
        Handler.flushPending();
        check(accBtn.hasFocus(), "C1c AccountPanel DPAD focus restored after AOSP detach");
        WindowManagerGlobal.getInstance().mViews.clear();

        // Reviewer Minor 1: async-populated QR dialog suspends AccountPanel at t=0, then QR
        // capture unsuspends AccountPanel cleanly
        FrameLayout asyncQrDecor = new FrameLayout(a);
        FrameLayout asyncQrContent = new FrameLayout(a);
        asyncQrDecor.addView(asyncQrContent);
        LinearLayout asyncCard = new LinearLayout(a);
        TextView asyncTitle = new TextView(a);
        asyncTitle.setText("正在加载...");
        asyncCard.addView(asyncTitle);
        asyncQrContent.addView(asyncCard);
        WindowManager.LayoutParams qrWlp = new WindowManager.LayoutParams();
        qrWlp.type = WindowManager.LayoutParams.TYPE_APPLICATION;
        asyncQrDecor.setLayoutParams(qrWlp);
        asyncQrDecor.dispatchAttachedToWindow();
        WindowManagerGlobal.getInstance().mViews.add(asyncQrDecor);

        invokeStatic(
                PluginDialogStyler.class,
                "stylePluginDecor",
                new Class<?>[] {MainActivity.class, ViewGroup.class, ViewGroup.class},
                a,
                asyncQrDecor,
                asyncQrContent);
        check(
                accDecor.getVisibility() == View.INVISIBLE,
                "M1a Empty async plugin dialog initially suspends AccountPanel");

        Button qrAnchor = new Button(a);
        a.root.addView(qrAnchor, new FrameLayout.LayoutParams(-2, -2));
        NetdiskQrBubble.arm(a, qrAnchor, "quark", "夸克网盘", null);
        ImageView qrIv = new ImageView(a);
        qrIv.setImageBitmap(
                android.graphics.Bitmap.createBitmap(
                        240, 240, android.graphics.Bitmap.Config.ARGB_8888));
        asyncCard.addView(qrIv, new LinearLayout.LayoutParams(240, 240));
        boolean captured =
                NetdiskQrBubble.tryCapturePluginQrWindow(a, asyncQrDecor, asyncQrContent);
        check(
                captured && accDecor.getVisibility() == View.VISIBLE && accDecor.getAlpha() == 1f,
                "M1b Async QR capture unsuspends AccountPanel behind NetdiskQrBubble");
        NetdiskQrBubble.dismissActive(false);
        WindowManagerGlobal.getInstance().mViews.clear();
        a.accountDialog = null;
        Handler.clearPending();

        // Challenge 4 & Reviewer Minor 2: VideoFilterDialog null selections, <260ms dismiss flush,
        // and footer DPAD_UP without mutating selections
        a.reduced = true;
        List<VideoFilters.Definition> defs = new ArrayList<>();
        VideoFilters.Definition clsDef = new VideoFilters.Definition("class", "class", "类型", true);
        clsDef.choices.add(new VideoFilters.Choice("喜剧", "comedy"));
        defs.add(clsDef);
        VideoFilters.Definition yrDef = new VideoFilters.Definition("year", "year", "年份", true);
        yrDef.choices.add(new VideoFilters.Choice("2026", "2026"));
        yrDef.choices.add(new VideoFilters.Choice("2025", "2025"));
        defs.add(yrDef);

        boolean nullSelThrew = false;
        try {
            VideoFilterDialog.show(a, defs, null, () -> {});
            Handler.flushPending();
            if (a.appDialog != null) a.appDialog.dismiss();
        } catch (Throwable t) {
            t.printStackTrace(System.out);
            nullSelThrew = true;
        }
        check(!nullSelThrew, "C4a VideoFilterDialog handles null selections safely");
        Handler.clearPending();

        Map<String, String> selMap = new LinkedHashMap<>();
        int[] applyCount = {0};
        VideoFilterDialog.show(a, defs, selMap, () -> applyCount[0]++);
        Handler.flushPending();
        AppDialog filterDlg = a.appDialog;
        View filterDecor = filterDlg.getWindow().getDecorView();
        View comedyPill = filterDecor.findViewWithTag("video-filter-opt:class:1");
        comedyPill.requestFocus();
        check(
                "comedy".equals(selMap.get("class")) && applyCount[0] == 0,
                "C4b VideoFilterDialog updates selection immediately and schedules 260ms debounce");
        filterDlg.dismiss();
        check(
                applyCount[0] == 1 && "comedy".equals(selMap.get("class")),
                "C4c Dismissing VideoFilterDialog before 260ms flushes dirty pending apply");
        Handler.clearPending();

        Map<String, String> selMap2 = new LinkedHashMap<>();
        VideoFilterDialog.show(a, defs, selMap2, () -> {});
        Handler.flushPending();
        AppDialog filterDlg2 = a.appDialog;
        Button doneBtn = filterDlg2.getButton(-2);
        doneBtn.requestFocus();
        doneBtn.dispatchKeyEvent(new KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_UP));
        View year2Pill =
                filterDlg2.getWindow().getDecorView().findViewWithTag("video-filter-opt:year:2");
        View year0Pill =
                filterDlg2.getWindow().getDecorView().findViewWithTag("video-filter-opt:year:0");
        check(
                year0Pill.hasFocus() && selMap2.isEmpty(),
                "C4d Footer DPAD_UP returns to selected pill in last row without mutating selections");
        doneBtn.requestFocus();
        year2Pill.requestFocus();
        check(
                selMap2.isEmpty(),
                "C4e Moving focus from footer into unselected pill does not silently mutate selections");
        filterDlg2.dismiss();
        Handler.clearPending();

        // Challenge 5: TvDanmuSearchDialog must NOT nest TvScrollView inside AppDialog's
        // TvScrollView
        DandanplayProvider dandan = new DandanplayProvider("https://example.invalid", "", "");
        android.app.Dialog danmuDlg =
                TvDanmuSearchDialog.show(a, dandan, "测试剧集", "第01集", 1, cand -> {});
        View danmuDecor = danmuDlg.getWindow().getDecorView();
        int maxNesting = maxTvScrollViewNesting(danmuDecor, 0);
        check(
                maxNesting == 1,
                "C5 TvDanmuSearchDialog has zero nested TvScrollView (max nesting="
                        + maxNesting
                        + ")");
        danmuDlg.dismiss();
        Handler.clearPending();

        // Challenge 2 & Reviewer Minor 3: LanCatPawRelay Connection: close, Host 403, chunked
        // rewrite
        byte[] reqNoConn =
                ("GET /status HTTP/1.1\r\nHost: 127.0.0.1:45678\r\n\r\n")
                        .getBytes(StandardCharsets.ISO_8859_1);
        String rewrittenNoConn =
                new String(
                        CatPawSettings.LanCatPawRelay.rewriteRequestHeaders(
                                reqNoConn, "127.0.0.1:9988", "http://127.0.0.1:9988"),
                        StandardCharsets.ISO_8859_1);
        check(
                rewrittenNoConn.contains("Connection: close\r\n"),
                "C2a rewriteRequestHeaders injects Connection: close when absent");

        String chunkPayload = "{\"u\":\"http://127.0.0.1:9988/x\"}";
        byte[] chunkResp =
                ("HTTP/1.1 200 OK\r\n"
                                + "Content-Type: application/json\r\n"
                                + "Transfer-Encoding: chunked\r\n\r\n"
                                + Integer.toHexString(chunkPayload.length())
                                + "\r\n"
                                + chunkPayload
                                + "\r\n0\r\n\r\n")
                        .getBytes(StandardCharsets.UTF_8);
        String rewrittenChunkResp =
                new String(
                        CatPawSettings.LanCatPawRelay.rewriteResponseHost(
                                chunkResp, "127.0.0.1:9988", "localhost:45678"),
                        StandardCharsets.UTF_8);
        String expectedChunkBody = "{\"u\":\"http://localhost:45678/x\"}";
        check(
                rewrittenChunkResp.contains("Transfer-Encoding: chunked")
                        && !rewrittenChunkResp.contains("Content-Length:")
                        && rewrittenChunkResp.contains(
                                Integer.toHexString(expectedChunkBody.length())
                                        + "\r\n"
                                        + expectedChunkBody
                                        + "\r\n0\r\n\r\n"),
                "M3 LanCatPawRelay rewrites chunked text body with updated hex chunk length");

        int[] upstreamHits = {0};
        try (ServerSocket mockUpstream =
                new ServerSocket(0, 8, java.net.InetAddress.getByName("127.0.0.1"))) {
            int upPort = mockUpstream.getLocalPort();
            Thread upThread =
                    new Thread(
                            () -> {
                                while (!mockUpstream.isClosed()) {
                                    try {
                                        Socket s = mockUpstream.accept();
                                        upstreamHits[0]++;
                                        InputStream in = s.getInputStream();
                                        byte[] buf = new byte[2048];
                                        int n = in.read(buf);
                                        String req =
                                                n > 0
                                                        ? new String(
                                                                buf,
                                                                0,
                                                                n,
                                                                StandardCharsets.ISO_8859_1)
                                                        : "";
                                        OutputStream out = s.getOutputStream();
                                        out.write(
                                                ("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nOK")
                                                        .getBytes(StandardCharsets.ISO_8859_1));
                                        out.flush();
                                        // Only close if Connection: close was forwarded; otherwise
                                        // keep open (hang!)
                                        if (req.toLowerCase(java.util.Locale.ROOT)
                                                .contains("connection: close")) {
                                            s.close();
                                        }
                                    } catch (Throwable ignored) {
                                        break;
                                    }
                                }
                            });
            upThread.setDaemon(true);
            upThread.start();

            try (CatPawSettings.LanCatPawRelay relay =
                    new CatPawSettings.LanCatPawRelay("127.0.0.1", upPort)) {
                long t0 = System.currentTimeMillis();
                try (Socket cli = new Socket("127.0.0.1", relay.port)) {
                    cli.setSoTimeout(3000);
                    OutputStream out = cli.getOutputStream();
                    out.write(
                            ("GET /ping HTTP/1.1\r\nHost: 127.0.0.1:" + relay.port + "\r\n\r\n")
                                    .getBytes(StandardCharsets.ISO_8859_1));
                    out.flush();
                    byte[] respBuf = new byte[1024];
                    int total = 0;
                    int r;
                    while ((r = cli.getInputStream().read(respBuf, total, respBuf.length - total))
                            >= 0) {
                        total += r;
                    }
                    long elapsed = System.currentTimeMillis() - t0;
                    String respStr = new String(respBuf, 0, total, StandardCharsets.ISO_8859_1);
                    check(
                            respStr.contains("200 OK") && elapsed < 2000,
                            "C2b LanCatPawRelay HTTP/1.1 without Connection header closes cleanly without 10s hang");
                }

                int hitsBeforeEvil = upstreamHits[0];
                try (Socket evilCli = new Socket("127.0.0.1", relay.port)) {
                    evilCli.setSoTimeout(3000);
                    OutputStream out = evilCli.getOutputStream();
                    out.write(
                            ("GET /admin HTTP/1.1\r\nHost: evil.com:80\r\n\r\n")
                                    .getBytes(StandardCharsets.ISO_8859_1));
                    out.flush();
                    byte[] respBuf = new byte[1024];
                    int total = 0;
                    int r;
                    while ((r =
                                    evilCli.getInputStream()
                                            .read(respBuf, total, respBuf.length - total))
                            >= 0) {
                        total += r;
                    }
                    String evilResp = new String(respBuf, 0, total, StandardCharsets.ISO_8859_1);
                    check(
                            evilResp.contains("403 Forbidden") && upstreamHits[0] == hitsBeforeEvil,
                            "C2c LanCatPawRelay rejects external Host: evil.com with 403 without hitting upstream");
                }
            }
        }
    }

    private static void checkAccountEngineReload() throws Exception {
        MainActivity a = createHost(960, 540, 1f);
        setField(a, "engines", new LinkedHashMap<String, SourceEngine>());
        setField(a, "engineInitializations", new SingleFlight<SourceEngine>());
        Cms.Site site = new Cms.Site();
        site.key = "fixture-current";
        site.api = "https://fixture.invalid/catalog";
        site.type = 1;
        SourceEngine original = new JsonCmsEngine(site);
        a.engines.put(site.key, original);
        a.engines.put("fixture-idle", new JsonCmsEngine(site));
        a.current = new MainActivity.Screen(() -> {});
        a.current.player = true;
        Field field = Unsafe.class.getDeclaredField("theUnsafe");
        field.setAccessible(true);
        a.playbackControls =
                (PlaybackControls)
                        ((Unsafe) field.get(null)).allocateInstance(PlaybackControls.class);
        setField(a.playbackControls, "site", site);
        check(
                SourceController.evictIdleVodEnginesForCookieSync(a) == 1
                        && !a.engines.containsKey("fixture-idle")
                        && SourceController.engine(a, site) == original,
                "sync retires an idle engine while preserving the current player's live engine");
        a.current.player = false;
        a.playbackControls = null;
        SourceEngine reloaded = SourceController.engine(a, site);
        check(
                reloaded != original && SourceController.engine(a, site) == reloaded,
                "the first later playback gets a new engine and subsequent lookups reuse it");
    }

    public static void main(String[] args) throws Exception {
        checkAccountEngineReload();
        checkQrAccountOwnership();
        Path root = Paths.get(args.length > 0 ? args[0] : ".").toAbsolutePath().normalize();
        MainActivity a = createHost(960, 540, 1.0f);
        testToggleExclusionAndCapsuleDrawable(a);
        testRowRelativeAndListOverflow(a);
        testAliasOvalAndOffsets(a);
        testQrArmGateAndCapturedAtMsGuard(a);
        testAccountPanelScalingAndContracts(a);
        testAppDialogSubtreeAndR53Runtime(a);
        testSourceInvariants(root);
        testChallengerRemediationRegressions(a);
        System.out.println("ALL PASS (" + checks + " R5 dialog & styler checks)");
    }
}
