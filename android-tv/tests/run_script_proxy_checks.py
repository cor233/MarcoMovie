"""Real Android loopback router + shared Node helper. Does not claim Android JNI execution."""
from pathlib import Path
import json
import os
import subprocess
import tempfile
from zipfile import ZipFile

from java_dependencies import JAVA_DEPENDENCIES_DIR, verified_file
from script_dependencies import prepare

root = Path(__file__).resolve().parents[2]
jdk = Path(os.environ.get('MARCOMOVIE_JDK') or os.environ['JAVA_HOME']) / 'bin'
node = os.environ.get('NODE', 'node')
src = root / 'android-tv/src/main/java/com/pilipala/marcomovie'
dependencies = prepare()
with tempfile.TemporaryDirectory(prefix='script-proxy-check-') as temporary:
    work = Path(temporary)
    media_manifest = root / 'android-tv/media-dependencies.json'
    media_dependencies = {
        item['name']: item for item in json.loads(media_manifest.read_text(encoding='utf-8'))
    }
    for name in ('media3-common', 'media3-datasource'):
        pinned = media_dependencies[name]
        package = JAVA_DEPENDENCIES_DIR / pinned['url'].rsplit('/', 1)[1]
        verified_file(package, pinned['url'], pinned['sha256'])
        jar = work / f'{name}.jar'
        with ZipFile(package) as archive:
            jar.write_bytes(archive.read('classes.jar'))
        dependencies.append(jar)
    classpath = os.pathsep.join(map(str, dependencies))
    classes = work / 'classes'
    classes.mkdir()
    shims = {
        'android/util/Base64.java': 'package android.util; public final class Base64 { public static final int DEFAULT=0,NO_WRAP=2; public static byte[] decode(String v,int f){return java.util.Base64.getMimeDecoder().decode(v);} public static String encodeToString(byte[] v,int f){return java.util.Base64.getEncoder().encodeToString(v);} }',
        'android/text/TextUtils.java': 'package android.text; public final class TextUtils { public static String join(CharSequence d,Iterable<?> values){StringBuilder s=new StringBuilder();for(Object v:values){if(s.length()>0)s.append(d);s.append(v);}return s.toString();} }',
        'com/pilipala/marcomovie/CspEngine.java': 'package com.pilipala.marcomovie; final class CspEngine {static Object[] proxy(android.app.Application app,Cms.Config config,java.util.Map<String,String> p){throw new AssertionError("script request reached JAR fallback");} static void onPluginDanmaku(String path){throw new AssertionError("script request reached JAR danmaku callback");} static void onPluginSubtitle(String path){throw new AssertionError("script request reached JAR subtitle callback");}}',
        'com/pilipala/marcomovie/AppLog.java': 'package com.pilipala.marcomovie; final class AppLog {static void w(String tag,String message,Throwable error){}}',
        'com/pilipala/marcomovie/MoviePlayer.java': '''\
package com.pilipala.marcomovie;

import androidx.media3.common.C;
import java.util.List;
import java.util.Map;

final class MoviePlayer {
    static okhttp3.OkHttpClient mediaHttpClient() {
        return new okhttp3.OkHttpClient();
    }

    static final class ChunkedProxyDataSource {
        static final String HEADER_CHUNKED_CLIENT = "X-Movie-Chunked-Client";

        static long[] parseResponseContentRange(Map<String, List<String>> responseHeaders) {
            if (responseHeaders == null) return null;
            for (Map.Entry<String, List<String>> header : responseHeaders.entrySet()) {
                List<String> values = header.getValue();
                if (!"Content-Range".equalsIgnoreCase(header.getKey())
                        || values == null || values.isEmpty()) continue;
                long[] parsed = LocalProxy.parseContentRange(values.get(0));
                if (parsed != null) {
                    if (parsed[2] < 0) parsed[2] = C.LENGTH_UNSET;
                    return parsed;
                }
            }
            return null;
        }
    }
}
''',
        'com/pilipala/marcomovie/NetdiskCookieSync.java': 'package com.pilipala.marcomovie; import android.content.Context; import java.util.*; final class NetdiskCookieSync { static Map<String,String> approvedCredentials(Context c,Cms.Config cfg,Cms.Site s){return Collections.emptyMap();} static Object approvedExt(Context c,Cms.Config cfg,Cms.Site s){return s==null?null:s.ext;} static Object panFileExt(Context c,Object o,Map<String,String> a){return o;} static String readScriptCredential(Map<String,String> a,String k,char sep,String local){return local;} }',
    }
    shim_files = []
    for relative, text in shims.items():
        file = work / relative
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding='utf-8')
        shim_files.append(file)
    sources = [src / name for name in ('Cms.java','RequestScope.java','SourceEngine.java','JsEngine.java','QuickJsDeadline.java',
                                      'LocalSourcePackage.java','LiveQualityPolicy.java','LiveCatalog.java','ProxyAddress.java',
                                      'HlsStreamProxy.java','MediaDiskCache.java','QuarkRangeReadAhead.java','LocalProxy.java')]
    subprocess.run([jdk / 'javac','-encoding','UTF-8','-source','8','-target','8','-Xlint:-options','-cp',classpath,'-d',classes,
                    *shim_files,root / 'shared/java/com/pilipala/source/Json.java',root / 'shared/java/com/pilipala/source/Warehouse.java',*sources,
                    root / 'android-tv/tests/ScriptProxyChecks.java'],check=True)
    subprocess.run([jdk / 'java','-Dfile.encoding=UTF-8','-cp',str(classes)+os.pathsep+classpath,
                    'com.pilipala.marcomovie.ScriptProxyChecks',node,root / 'android-tv/tests/script_proxy_fixture.cjs'],check=True,timeout=90)
