package com.pilipala.marcomovie;

import android.content.Intent;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.util.Base64;
import android.view.Gravity;
import android.widget.*;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.Random;

final class MobileProfile {
    static final int PICK_AVATAR = 7630, PICK_PRIVATE_AVATAR = 7631;
    private static final String AVATAR = "profile_thumbnail", NAME = "profile_nickname";
    private static final String[] GREETINGS = {
        "今天想看点什么？", "上次的故事，还等着你。", "给自己留一点观影时间。", "欢迎回来，挑部好片吧。"
    };
    private static final Random RANDOM = new Random();

    static void addHeader(MainActivity a, LinearLayout page) {
        MobileTheme.Palette p = MobileTheme.of(a);
        LinearLayout row = a.row();
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(a.dp(14), a.dp(10), a.dp(14), a.dp(10));
        row.setBackground(MobileTheme.cardBg(a, 16));
        SharedPreferences prefs = a.mobilePrefs();
        ImageView avatar = new ImageView(a);
        avatar.setTag("my-profile-avatar");
        avatar.setContentDescription("更换头像");
        avatar.setScaleType(ImageView.ScaleType.CENTER_CROP);
        avatar.setBackground(MobileTheme.subtleBg(a, 999));
        avatar.setClipToOutline(true);
        avatar.setImageResource(R.mipmap.mm_launcher);
        String encoded = prefs.getString(AVATAR, "");
        if (!encoded.isEmpty()) {
            try {
                byte[] bytes = Base64.decode(encoded, Base64.DEFAULT);
                Bitmap image = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
                if (image != null) avatar.setImageBitmap(image);
            } catch (IllegalArgumentException ignored) {
            }
        }
        avatar.setOnClickListener(
                v -> {
                    Intent pick =
                            new Intent(Intent.ACTION_GET_CONTENT)
                                    .setType("image/*")
                                    .addCategory(Intent.CATEGORY_OPENABLE);
                    try {
                        a.startActivityForResult(
                                pick, a.privateMode ? PICK_PRIVATE_AVATAR : PICK_AVATAR);
                    } catch (android.content.ActivityNotFoundException e) {
                        a.toast("未找到可选择图片的应用");
                    }
                });
        row.addView(avatar, new LinearLayout.LayoutParams(a.dp(48), a.dp(48)));
        LinearLayout info = a.vertical();
        info.setPadding(a.dp(12), 0, 0, 0);
        TextView name = a.text(prefs.getString(NAME, "影友"), 17, p.textPrimary);
        name.setSingleLine(true);
        name.setEllipsize(android.text.TextUtils.TruncateAt.END);
        info.addView(name);
        info.addView(a.text(GREETINGS[RANDOM.nextInt(GREETINGS.length)], 13, p.textSecondary));
        row.addView(info, new LinearLayout.LayoutParams(0, -2, 1));
        row.addView(a.text("改昵称", 13, p.accent));
        row.setOnClickListener(
                v -> {
                    EditText input = new EditText(a);
                    input.setSingleLine(true);
                    input.setText(name.getText());
                    input.selectAll();
                    input.setFilters(
                            new android.text.InputFilter[] {
                                new android.text.InputFilter.LengthFilter(32)
                            });
                    new android.app.AlertDialog.Builder(a)
                            .setTitle("编辑昵称")
                            .setView(input)
                            .setNegativeButton("取消", null)
                            .setPositiveButton(
                                    "保存",
                                    (dialog, which) -> {
                                        String value = input.getText().toString().trim();
                                        if (value.isEmpty()) value = "影友";
                                        prefs.edit().putString(NAME, value).apply();
                                        name.setText(value);
                                    })
                            .show();
                });
        page.addView(row);
        a.gap(page, 10);
    }

    static void importAvatar(MainActivity a, Uri uri) {
        SharedPreferences prefs = a.mobilePrefs();
        a.worker.execute(
                () -> {
                    try {
                        BitmapFactory.Options opts = new BitmapFactory.Options();
                        opts.inJustDecodeBounds = true;
                        try (InputStream in = a.getContentResolver().openInputStream(uri)) {
                            BitmapFactory.decodeStream(in, null, opts);
                        }
                        if (opts.outWidth <= 0 || opts.outHeight <= 0)
                            throw new java.io.IOException();
                        opts.inSampleSize = 1;
                        while (Math.max(opts.outWidth, opts.outHeight) / opts.inSampleSize > 512)
                            opts.inSampleSize *= 2;
                        opts.inJustDecodeBounds = false;
                        Bitmap source;
                        try (InputStream in = a.getContentResolver().openInputStream(uri)) {
                            source = BitmapFactory.decodeStream(in, null, opts);
                        }
                        if (source == null) throw new java.io.IOException();
                        Bitmap image =
                                android.media.ThumbnailUtils.extractThumbnail(source, 160, 160);
                        ByteArrayOutputStream out = new ByteArrayOutputStream();
                        if (!image.compress(Bitmap.CompressFormat.PNG, 100, out))
                            throw new java.io.IOException();
                        prefs.edit()
                                .putString(
                                        AVATAR,
                                        Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP))
                                .apply();
                        a.ui.post(
                                () -> {
                                    if (a.isFinishing()
                                            || a.mobilePrefs() != prefs
                                            || a.root == null) return;
                                    ImageView visible = a.root.findViewWithTag("my-profile-avatar");
                                    if (visible != null) visible.setImageBitmap(image);
                                });
                    } catch (Exception e) {
                        a.ui.post(() -> a.toast("无法读取头像，请选择其他图片"));
                    }
                });
    }
}
