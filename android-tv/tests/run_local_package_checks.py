"""Exercise local imports against the same parser used at Android startup."""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parent))
from java_dependencies import ensure_json_jar

root = Path(__file__).resolve().parents[2]
jdk = Path(os.environ.get("MARCOMOVIE_JDK") or os.environ["JAVA_HOME"]) / "bin"
src = root / "android-tv/src/main/java/com/pilipala/marcomovie"
parser = ensure_json_jar()
with tempfile.TemporaryDirectory() as output, tempfile.TemporaryDirectory() as imports:
    shim = Path(output) / 'android/util/Base64.java'
    shim.parent.mkdir(parents=True)
    shim.write_text('package android.util; public final class Base64 { public static final int DEFAULT=0; public static final int URL_SAFE=8; public static byte[] decode(String value,int flags){return ((flags & URL_SAFE) != 0 ? java.util.Base64.getUrlDecoder() : java.util.Base64.getMimeDecoder()).decode(value);} public static byte[] decode(byte[] value,int flags){return decode(new String(value, java.nio.charset.StandardCharsets.ISO_8859_1), flags);} }', encoding='utf-8')
    xml_shim = Path(output) / 'android/util/Xml.java'
    xml_shim.write_text('package android.util; public final class Xml { public static org.xmlpull.v1.XmlPullParser newPullParser() { return null; } }', encoding='utf-8')
    log_shim = Path(output) / 'android/util/Log.java'
    log_shim.write_text('package android.util; public final class Log { public static int w(String tag, String msg) { return 0; } public static int w(String tag, String msg, Throwable tr) { return 0; } }', encoding='utf-8')
    xpp_shim = Path(output) / 'org/xmlpull/v1/XmlPullParser.java'
    xpp_shim.parent.mkdir(parents=True)
    xpp_shim.write_text('package org.xmlpull.v1; public interface XmlPullParser { int END_DOCUMENT=1; int START_TAG=2; int END_TAG=3; void setInput(java.io.Reader in) throws Exception; int getEventType() throws Exception; String getName(); String getAttributeValue(String ns, String name); String nextText() throws Exception; int next() throws Exception; }', encoding='utf-8')
    lite_pkg = Path(output) / 'com/pilipala/marcomovie/lite'
    lite_pkg.mkdir(parents=True)
    lite_t4 = lite_pkg / 'LiteT4Engine.java'
    lite_t4.write_text('package com.pilipala.marcomovie.lite; final class LiteT4Engine { static boolean isEligible(LiteCatalog.Site s) { return false; } }', encoding='utf-8')
    lite_decl = lite_pkg / 'LiteDeclarativeEngine.java'
    lite_decl.write_text('package com.pilipala.marcomovie.lite; final class LiteDeclarativeEngine { static boolean isNativeSupported(LiteCatalog.Site s) { return false; } }', encoding='utf-8')
    lite_csp = lite_pkg / 'LiteCspEngine.java'
    lite_csp.write_text('package com.pilipala.marcomovie.lite; final class LiteCspEngine { static boolean isEligible(LiteCatalog.Site s) { return false; } static String unwrapDeadLoopbackUrl(String u) { return u; } }', encoding='utf-8')
    lite_src_eng = lite_pkg / 'LiteSourceEngine.java'
    lite_src_eng.write_text('package com.pilipala.marcomovie.lite; final class LiteSourceEngine { static boolean isNonHttpMediaScheme(String u) { return u != null && (u.startsWith("rtmp://") || u.startsWith("rtsp://") || u.startsWith("mms://") || u.startsWith("udp://") || u.startsWith("rtp://") || u.startsWith("magnet:")); } }', encoding='utf-8')
    subprocess.run([jdk / "javac", "-encoding", "UTF-8", "-cp", parser, "-d", output,
                    root / "shared/java/com/pilipala/source/Json.java",
                    root / "shared/java/com/pilipala/source/MediaRequestHeaders.java",
                    root / "shared/java/com/pilipala/source/Warehouse.java", src / "Cms.java", src / "LocalSourcePackage.java", src / "RequestScope.java", src / "LiveQualityPolicy.java", src / "LiveCatalog.java", src / "ProxyAddress.java",
                    root / "android-tv/tests/LocalPackageChecks.java", shim, xml_shim, log_shim, xpp_shim,
                    lite_t4, lite_decl, lite_csp, lite_src_eng,
                    root / 'lite/src/main/java/com/pilipala/marcomovie/lite/LiteCatalog.java',
                    root / 'lite/src/main/java/com/pilipala/marcomovie/lite/NetworkTls.java',
                    root / 'android-tv/tests/LiteFormatChecks.java'], check=True)
    subprocess.run([jdk / "java", "-cp", output + os.pathsep + str(parser),
                    "com.pilipala.marcomovie.LocalPackageChecks", imports], check=True)
    subprocess.run([jdk / "java", "-cp", output + os.pathsep + str(parser), "LiteFormatChecks"], check=True)
