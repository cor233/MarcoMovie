"""Real Android loopback router + shared Node helper. Does not claim Android JNI execution."""
from pathlib import Path
import os
import subprocess
import tempfile
from android_compile_support import compile_real_android_sources, resolve_jdk_bin, SUFFIX

root = Path(__file__).resolve().parents[2]
jdk = resolve_jdk_bin()
node = os.environ.get('NODE', 'node')
with tempfile.TemporaryDirectory(prefix='script-proxy-check-') as temporary:
    work = Path(temporary)
    classes = work / 'classes'
    classes.mkdir()
    shims = {
        'android/util/Base64.java': 'package android.util; public final class Base64 { public static final int DEFAULT=0,NO_WRAP=2; public static byte[] decode(String v,int f){return java.util.Base64.getMimeDecoder().decode(v);} public static String encodeToString(byte[] v,int f){return java.util.Base64.getEncoder().encodeToString(v);} }',
        'android/text/TextUtils.java': 'package android.text; public final class TextUtils { public static String join(CharSequence d,Iterable<?> values){StringBuilder s=new StringBuilder();for(Object v:values){if(s.length()>0)s.append(d);s.append(v);}return s.toString();} }',
        'com/pilipala/marcomovie/CspEngine.java': 'package com.pilipala.marcomovie; final class CspEngine {static Object[] proxy(android.app.Application app,Cms.Config config,java.util.Map<String,String> p){throw new AssertionError("script request reached JAR fallback");} static void onPluginDanmaku(String path){throw new AssertionError("script request reached JAR danmaku callback");} static void onPluginSubtitle(String path){throw new AssertionError("script request reached JAR subtitle callback");}}',
        'com/pilipala/marcomovie/AppLog.java': 'package com.pilipala.marcomovie; final class AppLog {static void w(String tag,String message,Throwable error){}}',
    }
    runtime = compile_real_android_sources(
        classes_dir=classes,
        work_dir=work,
        test_sources=[root / 'android-mobile/tests/ScriptProxyChecks.java'],
        extra_runtime_stubs=shims,
    )
    production, overrides, *dependencies = runtime
    subprocess.run(
        [str(jdk / ('java' + SUFFIX)), '-Dfile.encoding=UTF-8',
         '-cp', os.pathsep.join(map(str, [overrides, production, *dependencies])), 'com.pilipala.marcomovie.ScriptProxyChecks',
         node, str(root / 'android-mobile/tests/script_proxy_fixture.cjs')],
        cwd=root, check=True, timeout=90,
    )
