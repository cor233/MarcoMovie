package com.pilipala.marcomovie;

public final class PlaybackFailureChecks {
    public static void main(String[] args) {
        int checks = 0;
        for (int code : new int[] {2001, 2004, 3001, 6006, 1000}) {
            if (PlaybackFailure.decoderFallback(code))
                throw new AssertionError(
                        "Do not retry transport, parser or DRM failures as decoder errors");
            checks++;
        }
        for (int code : new int[] {4001, 4002, 4003, 4004, 4005, 5001, 5002}) {
            if (!PlaybackFailure.decoderFallback(code))
                throw new AssertionError("Missing decoder/output recovery category");
            checks++;
        }
        if (!PlaybackFailure.message(2004, 403).contains("可能"))
            throw new AssertionError("403 must not assert login expired");
        checks++;
        if (!PlaybackFailure.message(2004, 404).contains("链接"))
            throw new AssertionError("Missing expired-link guidance");
        checks++;
        if (!PlaybackFailure.message(4004, 0).contains("解码"))
            throw new AssertionError("Missing format guidance");
        checks++;
        for (String reason : new String[] {"请先扫码登录夸克网盘", "尚未登录", "Cookie 已过期", "Login required"}) {
            if (!PlaybackFailure.requiresNetdiskLogin(reason))
                throw new AssertionError("Explicit account action should stop automatic retries");
            checks++;
        }
        for (String reason :
                new String[] {"", "分享已失效", "未找到视频", "扫码登录成功", "get token endpoint timed out"}) {
            if (PlaybackFailure.requiresNetdiskLogin(reason))
                throw new AssertionError("No account action requested: " + reason);
            checks++;
        }
        for (boolean emptyUrl : new boolean[] {true, false}) {
            String unresolved = PlaybackFailure.unresolvedAddress(true, emptyUrl);
            if (unresolved.contains("扫码")
                    || unresolved.contains("登录")
                    || unresolved.contains("已失效"))
                throw new AssertionError("An unresolved address cannot establish login or expiry");
            checks++;
        }
        System.out.println("PASS " + checks + " playback error categorization checks");
    }
}
