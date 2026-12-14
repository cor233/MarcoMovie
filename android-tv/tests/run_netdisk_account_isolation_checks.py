"""Offline regression for TV startup, source switching and explicit credential sharing."""

import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from android_compile_support import SUFFIX, resolve_jdk_bin
from java_dependencies import ensure_json_jar

ROOT = Path(__file__).resolve().parents[2]
SOURCES = ROOT / "android-tv/src/main/java/com/pilipala/marcomovie"
ORIGINAL = len(sys.argv) == 3 and sys.argv[1] == "--original"

STUBS = {
    "android/content/SharedPreferences.java": """
package android.content;
import java.util.*;
public final class SharedPreferences {
    private final Map<String, Object> values = new HashMap<>();
    public synchronized Map<String, ?> getAll() { return new HashMap<>(values); }
    public synchronized boolean contains(String key) { return values.containsKey(key); }
    public synchronized String getString(String key, String fallback) {
        return (String) values.getOrDefault(key, fallback);
    }
    public synchronized long getLong(String key, long fallback) {
        return (Long) values.getOrDefault(key, fallback);
    }
    public Editor edit() { return new Editor(); }
    public final class Editor {
        private final Map<String, Object> changes = new HashMap<>();
        public Editor putString(String key, String value) { changes.put(key, value); return this; }
        public Editor putLong(String key, long value) { changes.put(key, value); return this; }
        public Editor remove(String key) { changes.put(key, null); return this; }
        public void apply() {
            synchronized (SharedPreferences.this) {
                changes.forEach((key, value) -> {
                    if (value == null) values.remove(key); else values.put(key, value);
                });
            }
        }
    }
}
""",
    "android/content/Context.java": """
package android.content;
import java.io.File;
import java.util.*;
public class Context {
    public static final int MODE_PRIVATE = 0;
    private final Map<String, SharedPreferences> prefs = new HashMap<>();
    public Context getApplicationContext() { return this; }
    public synchronized SharedPreferences getSharedPreferences(String name, int mode) {
        return prefs.computeIfAbsent(name, n -> new SharedPreferences());
    }
    public static final ThreadLocal<Runnable> beforeFilesDir = new ThreadLocal<>();
    public File getFilesDir() {
        Runnable hook = beforeFilesDir.get();
        if (hook != null) { beforeFilesDir.remove(); hook.run(); }
        return new File(System.getProperty("fixture.root"), "files");
    }
    public File getCacheDir() { return null; }
    public File getExternalFilesDir(String type) { return null; }
    public File getExternalCacheDir() { return null; }
}
""",
    "android/content/DialogInterface.java": """
package android.content;
public interface DialogInterface {
    int BUTTON_NEGATIVE = -2;
    interface OnClickListener { void onClick(DialogInterface dialog, int which); }
}
""",
    "android/os/Environment.java": """
package android.os;
import java.io.File;
public class Environment {
    public static final ThreadLocal<Runnable> beforeExternalRoot = new ThreadLocal<>();
    public static File getExternalStorageDirectory() {
        Runnable hook = beforeExternalRoot.get();
        if (hook != null) { beforeExternalRoot.remove(); hook.run(); }
        return new File(System.getProperty("fixture.root"), "external");
    }
}
""",
    "com/pilipala/marcomovie/FixtureDependencies.java": """
package com.pilipala.marcomovie;
import android.content.*;
import java.util.*;
import java.util.concurrent.Executor;
class MainActivity extends Context {
    Cms.Config config = new Cms.Config();
    Cms.Site center;
    final List<String> loggedDrives = new ArrayList<>();
    final SourceEngine configEngine = new SourceEngine();
    SourceEngine engine(Cms.Site site) { return configEngine; }
    Executor worker = Runnable::run;
    Ui ui = new Ui();
    boolean isFinishing() { return false; }
    void toast(String text) {}
    String message(Throwable error) { return error.getMessage(); }
}
class Ui { void post(Runnable task) { task.run(); } }
class Cms {
    static class Config { List<Site> sites = new ArrayList<>(); String origin = "", spider = ""; }
    static class Site {
        String key, name, api, jar;
        Object ext;
        String primaryJar(Config config) { return jar == null || jar.isEmpty() ? config.spider : jar; }
    }
}
class JsEngine { static boolean eligible(Cms.Site site) { return site.api.endsWith(".js"); } }
class SourceEngine { boolean verified; }
class ProxyAddress { static int port = 45678; }
class AccountPanel {
    static Cms.Site findConfigCenterSite(MainActivity a) { return a.center; }
    static List<String> scopedPanLogins(MainActivity a, Cms.Site center) { return new ArrayList<>(a.loggedDrives); }
    static boolean isVerifiedPanEngine(SourceEngine engine) { return engine.verified; }
    static void promoteGlobalVaultLogin(MainActivity a, String drive) {}
    static void notifyLiveRefreshIfShowing() {}
    static void markDriveLoggedIn(MainActivity a, String drive, boolean state) {}
}
class SourceController {
    static void ensureProxy(MainActivity a, Cms.Config c) {}
    static int evictIdleVodEnginesForCookieSync(MainActivity a) { return 0; }
}
class AppLog {
    static void w(String tag, String text, Throwable error) { throw new AssertionError(text, error); }
}
class AppDialog {
    static DialogInterface.OnClickListener positive, negative;
    static int defaultFocus;
    static class Builder {
        Builder(MainActivity a) {}
        Builder setTitle(String s) { return this; }
        Builder setMessage(String s) { return this; }
        Builder setNegativeButton(String s, DialogInterface.OnClickListener fn) {
            negative = fn; return this;
        }
        Builder setPositiveButton(String s, DialogInterface.OnClickListener fn) {
            positive = fn; return this;
        }
        Builder setDefaultFocusButton(int which) { defaultFocus = which; return this; }
        void show() {}
    }
}
""",
}


def check_call_sites():
    """These entry points run in Android; the executable fixture below tests the real writer."""
    matcher = re.compile(r"NetdiskCookieSync\s*\.\s*(\w+)\s*\(")
    consent_calls = []
    for path in SOURCES.rglob("*.java"):
        source = path.read_text(encoding="utf-8")
        for method in matcher.findall(source):
            assert method not in {
                "syncAllSources", "syncAllSourcesAsync", "prepareSiteBeforeInit",
                "mirrorVaultToDirectories", "rewriteSiteExtForRuntime",
            }, f"{path.name}: automatic credential write or substitution via {method}"
            if method == "confirmSyncAllSources":
                consent_calls.append(path.name)
                assert '"syncAllSources".equals(action)' in source
    assert consent_calls == ["AccountPanel.java"], consent_calls
    writer = (SOURCES / "NetdiskCookieSync.java").read_text(encoding="utf-8")
    assert len(re.findall(r"\bsyncAllSourcesAsync\(", writer)) == 2
    assert len(re.findall(r"\bsyncAllSources\(", writer)) == 2
    print("PASS: app entry points fan out only from explicit AccountPanel confirmation", flush=True)


def main():
    if not ORIGINAL:
        check_call_sites()
    jdk = resolve_jdk_bin()
    json_jar = ensure_json_jar()
    with tempfile.TemporaryDirectory(prefix="tv-netdisk-isolation-") as tmp:
        work = Path(tmp)
        paths = []
        for name, text in STUBS.items():
            file = work / name
            file.parent.mkdir(parents=True, exist_ok=True)
            file.write_text(text, encoding="utf-8")
            paths.append(file)
        original_source = Path(sys.argv[2]).resolve() if ORIGINAL else SOURCES / "NetdiskCookieSync.java"
        subprocess.run(
            [str(jdk / ("javac" + SUFFIX)), "-encoding", "UTF-8", "-source", "8", "-target", "8", "-classpath", str(json_jar),
             "-d", str(work), str(original_source),
             str(Path(__file__).parent / "fixtures/netdisk-account-isolation/NetdiskAccountIsolationChecks.java"),
             *map(str, paths)],
            check=True,
        )
        subprocess.run(
            [str(jdk / ("java" + SUFFIX)), f"-Dfixture.root={work / 'data'}",
             "-classpath", os.pathsep.join((str(work), str(json_jar))),
             "com.pilipala.marcomovie.NetdiskAccountIsolationChecks",
             *(["original"] if ORIGINAL else [])],
            check=True,
        )


if __name__ == "__main__":
    main()
