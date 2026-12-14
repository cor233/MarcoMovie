"""Unit tests for prepare_platform.py pure-native macOS 14.0+ Runner generation."""
from pathlib import Path
import re
import tempfile
import unittest

import prepare_platform


SAMPLE_MAIN_FLUTTER_WINDOW = """import Cocoa
import FlutterMacOS

class MainFlutterWindow: NSWindow {
  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }
}
"""

SAMPLE_APP_DELEGATE = """import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return true
  }
}
"""

SAMPLE_ENTITLEMENTS = """<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key>
  <true/>
</dict>
</plist>
"""

SAMPLE_INFO_PLIST = """<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>marco_movie</string>
  <key>LSMinimumSystemVersion</key>
  <string>11.0</string>
</dict>
</plist>
"""

SAMPLE_PODFILE = """# platform :osx, '10.14'
target 'Runner' do
  use_frameworks!
  flutter_install_all_macos_pods File.dirname(File.realpath(__FILE__))
end
"""

SAMPLE_PBXPROJ = """// !$*UTF8*$!
{
\tobjects = {
/* Begin PBXBuildFile section */
\t\t33CC11132044BFA00003C045 /* MainFlutterWindow.swift in Sources */ = {isa = PBXBuildFile; fileRef = 33CC11122044BFA00003C045 /* MainFlutterWindow.swift */; };
\t\tAABBCCDDEEFF001122334455 /* MarcoStaleLegacy.swift in Sources */ = {isa = PBXBuildFile; fileRef = 554433221100FFEEDDCCBBAA /* MarcoStaleLegacy.swift */; };
/* End PBXBuildFile section */
/* Begin PBXFileReference section */
\t\t33CC11122044BFA00003C045 /* MainFlutterWindow.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = MainFlutterWindow.swift; sourceTree = "<group>"; };
\t\t554433221100FFEEDDCCBBAA /* MarcoStaleLegacy.swift */ = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = MarcoStaleLegacy.swift; sourceTree = "<group>"; };
/* End PBXFileReference section */
/* Begin PBXGroup section */
\t\t33FAB671232836740065AC1E /* Runner */ = {
\t\t\tisa = PBXGroup;
\t\t\tchildren = (
\t\t\t\t33CC11122044BFA00003C045 /* MainFlutterWindow.swift */,
\t\t\t\t554433221100FFEEDDCCBBAA /* MarcoStaleLegacy.swift */,
\t\t\t);
\t\t\tpath = Runner;
\t\t\tsourceTree = "<group>";
\t\t};
/* End PBXGroup section */
/* Begin PBXSourcesBuildPhase section */
\t\t33CC10E92044A3C60003C045 /* Sources */ = {
\t\t\tisa = PBXSourcesBuildPhase;
\t\t\tfiles = (
\t\t\t\t33CC11132044BFA00003C045 /* MainFlutterWindow.swift in Sources */,
\t\t\t\tAABBCCDDEEFF001122334455 /* MarcoStaleLegacy.swift in Sources */,
\t\t\t);
\t\t};
/* End PBXSourcesBuildPhase section */
\t\tMACOSX_DEPLOYMENT_TARGET = 12.0;
\t};
}
"""

VERIFY_MACOS_CANDIDATE_SINGLE_OCCURRENCE_TOKENS = (
    "private var marcoWindowObservers: [NSObjectProtocol] = []",
    "private var marcoInFullscreenTransition = false",
    "private var marcoIsMiniaturizing = false",
    "private var marcoIsClosing = false",
    "private var marcoRestoredFromSaved = false",
    "private var marcoLastNormalFrame: NSRect?",
    "deinit {",
)


def _swift_brace_balance(source: str) -> tuple[int, int]:
    """Return (final_depth, min_depth) over Swift code, ignoring comments and string literals."""
    n = len(source)
    i = 0
    depth = 0
    min_depth = 0

    while i < n:
        ch = source[i]
        # Line comment
        if ch == "/" and i + 1 < n and source[i + 1] == "/":
            nl = source.find("\n", i + 2)
            if nl == -1:
                break
            i = nl + 1
            continue
        # Block comment (Swift supports nested /* ... */)
        if ch == "/" and i + 1 < n and source[i + 1] == "*":
            block_depth = 1
            i += 2
            while i < n and block_depth > 0:
                if source[i] == "/" and i + 1 < n and source[i + 1] == "*":
                    block_depth += 1
                    i += 2
                elif source[i] == "*" and i + 1 < n and source[i + 1] == "/":
                    block_depth -= 1
                    i += 2
                else:
                    i += 1
            continue
        # Extended raw string literal: #"..."# or #"""..."""#
        if ch == "#":
            j = i
            while j < n and source[j] == "#":
                j += 1
            hashes = j - i
            if j < n and source[j] == '"':
                if source.startswith('"""', j):
                    closing = '"""' + ("#" * hashes)
                    end = source.find(closing, j + 3)
                    i = n if end == -1 else end + len(closing)
                else:
                    closing = '"' + ("#" * hashes)
                    k = j + 1
                    while k < n:
                        if source[k] == "\\" and source.startswith("\\" + ("#" * hashes), k):
                            k += hashes + 2
                            continue
                        if source.startswith(closing, k):
                            k += len(closing)
                            break
                        k += 1
                    i = k
                continue
        # Multiline string literal: """..."""
        if source.startswith('"""', i):
            k = i + 3
            while k < n:
                if source[k] == "\\":
                    k += 2
                    continue
                if source.startswith('"""', k):
                    k += 3
                    break
                k += 1
            i = k
            continue
        # Standard single-line string literal: "..."
        if ch == '"':
            k = i + 1
            while k < n:
                if source[k] == "\\":
                    k += 2
                    continue
                if source[k] == '"':
                    k += 1
                    break
                k += 1
            i = k
            continue

        if ch == "{":
            depth += 1
        elif ch == "}":
            depth -= 1
            if depth < min_depth:
                min_depth = depth
        i += 1

    return depth, min_depth


class PrepareMacosRunnerTests(unittest.TestCase):
    def _assert_amalgamated_main_window_invariants(self, swift_text: str) -> None:
        # 1. Exact verify_macos_candidate.py single-occurrence tokens
        for required in VERIFY_MACOS_CANDIDATE_SINGLE_OCCURRENCE_TOKENS:
            self.assertEqual(
                swift_text.count(required),
                1,
                f"Expected {required!r} exactly once in MainFlutterWindow.swift",
            )

        # 2. Balanced braces across the entire amalgamated Swift source
        final_depth, min_depth = _swift_brace_balance(swift_text)
        self.assertEqual(min_depth, 0, "Closing brace appeared before matching opening brace")
        self.assertEqual(final_depth, 0, "Unbalanced braces in amalgamated MainFlutterWindow.swift")
        self.assertEqual(
            swift_text.count("{"),
            swift_text.count("}"),
            "Raw '{' and '}' counts should also match across MainFlutterWindow.swift",
        )

        # 3. Pure native UI invariants: zero FlutterViewController / FlutterView
        self.assertNotIn("FlutterViewController", swift_text)
        self.assertNotIn("FlutterView", swift_text)

        # 4. Deduplicated top-level imports (including OpenGL, OpenGL.GL3, CryptoKit, ImageIO) & native features
        for required in (
            "import CryptoKit\n",
            "import ImageIO\n",
            "import OpenGL\n",
            "import OpenGL.GL3\n",
            'FlutterEngine(name: "marco_headless_core", project: nil, allowHeadlessExecution: true)',
            "RegisterGeneratedPlugins(registry: headlessEngine)",
            '_ = headlessEngine.run(withEntrypoint: "macosHeadlessCoreMain")',
            "NSHostingController(rootView: MarcoNativeRootView(store: store))",
            "self.contentViewController = hostingController",
            "NSSize(width: 720, height: 520)",
            "self.isRestorable = false",
            "self.marcoRestoreInitialFrame()",
            "MarcoMenuBarInstaller.install(",
            "CAOpenGLLayer",
            "CVDisplayLink",
            "MarcoCinemaTopBar",
            "MarcoWindowTopInsetObserver",
            "MarcoAmbientBackdropStore",
            "MarcoScrollActivityMonitor",
            "MarcoSearchStore",
            "MarcoSiteProbeStore",
            "MarcoSiteConnectivityAuditView",
            "MarcoNetdiskAuditSummaryView",
            "NSScrollView.willStartLiveScrollNotification",
            "MarcoSpatialHoverCardModifier",
            "MarcoPosterDecodeTier",
            ".scrollClipDisabled()",
            "self.titlebarAppearsTransparent = true",
            "toolbarStyle = .preference",
            "MarcoAboutWindowController",
        ):
            self.assertIn(required, swift_text)

        # 5. Plugin registration strictly precedes headless Dart entrypoint run
        self.assertLess(
            swift_text.index("RegisterGeneratedPlugins(registry: headlessEngine)"),
            swift_text.index('_ = headlessEngine.run(withEntrypoint: "macosHeadlessCoreMain")'),
            "RegisterGeneratedPlugins must run before headlessEngine.run(withEntrypoint:)",
        )
        self.assertLess(
            swift_text.index("self.marcoRestoreInitialFrame()"),
            swift_text.index("super.awakeFromNib()"),
            "Saved normal bounds must be restored before first display",
        )

    def test_macos_pure_native_runner_generation_and_idempotency(self):
        expected_native_files = sorted(
            p.name for p in prepare_platform.MACOS_NATIVE_DIR.glob("*.swift")
        )
        self.assertGreaterEqual(
            len(expected_native_files),
            12,
            "Expected modular native SwiftUI/AppKit/libmpv sources under macos/macos_native/",
        )

        with tempfile.TemporaryDirectory(prefix="marco-macos-runner-") as tmp:
            fake_root = Path(tmp) / "macos_project"
            runner = fake_root / "macos" / "Runner"
            runner.mkdir(parents=True)
            podfile = fake_root / "macos" / "Podfile"
            podfile.write_text(SAMPLE_PODFILE, encoding="utf-8")
            pbx = fake_root / "macos" / "Runner.xcodeproj" / "project.pbxproj"
            pbx.parent.mkdir(parents=True)
            pbx.write_text(SAMPLE_PBXPROJ, encoding="utf-8")
            window_swift = runner / "MainFlutterWindow.swift"
            window_swift.write_text(SAMPLE_MAIN_FLUTTER_WINDOW, encoding="utf-8")
            app_delegate = runner / "AppDelegate.swift"
            app_delegate.write_text(SAMPLE_APP_DELEGATE, encoding="utf-8")
            stale_marco_swift = runner / "MarcoStaleLegacy.swift"
            stale_marco_swift.write_text("// stale\n", encoding="utf-8")
            (runner / "Release.entitlements").write_text(SAMPLE_ENTITLEMENTS, encoding="utf-8")
            (runner / "DebugProfile.entitlements").write_text(SAMPLE_ENTITLEMENTS, encoding="utf-8")
            (runner / "Info.plist").write_text(SAMPLE_INFO_PLIST, encoding="utf-8")

            orig_root = prepare_platform.ROOT
            try:
                prepare_platform.ROOT = fake_root
                prepare_platform.main()
                first_window = window_swift.read_text(encoding="utf-8")
                first_app_delegate = app_delegate.read_text(encoding="utf-8")
                first_pbx = pbx.read_text(encoding="utf-8")
                first_podfile = podfile.read_text(encoding="utf-8")
                prepare_platform.main()
                second_window = window_swift.read_text(encoding="utf-8")
                second_app_delegate = app_delegate.read_text(encoding="utf-8")
                second_pbx = pbx.read_text(encoding="utf-8")
                second_podfile = podfile.read_text(encoding="utf-8")
            finally:
                prepare_platform.ROOT = orig_root

            self.assertEqual(first_window, second_window, "MainFlutterWindow.swift must be idempotent")
            self.assertEqual(first_app_delegate, second_app_delegate, "AppDelegate.swift must be idempotent")
            self.assertEqual(first_pbx, second_pbx, "project.pbxproj must be idempotent")
            self.assertEqual(first_podfile, second_podfile, "Podfile must be idempotent")

            self._assert_amalgamated_main_window_invariants(first_window)

            # Verify every native Swift file is amalgamated into MainFlutterWindow.swift
            # and NO separate Marco*.swift files or pbxproj references remain in Runner/
            self.assertFalse(stale_marco_swift.exists(), "Stale Marco*.swift file must be deleted")
            self.assertEqual(list(runner.glob("Marco*.swift")), [])
            self.assertNotIn("MarcoStaleLegacy.swift", first_pbx)
            for fname in expected_native_files:
                self.assertIn(f"// MARK: - Amalgamated: {fname}", first_window)
                self.assertFalse((runner / fname).exists(), f"{fname} must not be copied separately")
                self.assertNotIn(fname, first_pbx, f"{fname} must not be registered separately in pbxproj")

            # Verify AppDelegate @MainActor concurrency annotations
            self.assertIn("@MainActor\n@main\nclass AppDelegate: FlutterAppDelegate", first_app_delegate)
            self.assertIn("group.addTask { @MainActor in", first_app_delegate)
            self.assertIn("showPreferences", first_app_delegate)

            # Verify macOS 14.0 Sonoma minimum deployment target everywhere
            self.assertIn("platform :osx, '14.0'", first_podfile)
            self.assertIn("MACOSX_DEPLOYMENT_TARGET = 14.0;", first_pbx)
            self.assertNotIn("MACOSX_DEPLOYMENT_TARGET = 12.0;", first_pbx)
            self.assertNotIn("MACOSX_DEPLOYMENT_TARGET = 11.0;", first_pbx)
            self.assertIn("<string>14.0</string>", (runner / "Info.plist").read_text(encoding="utf-8"))

            # Verify libmpv v0.7.3 (pgssub) Podfile upgrade remains intact
            self.assertIn("v0.7.3", first_podfile)

            # Verify sandbox entitlements
            ent = (runner / "Release.entitlements").read_text(encoding="utf-8")
            for key in (
                "com.apple.security.network.client",
                "com.apple.security.network.server",
                "com.apple.security.files.downloads.read-write",
                "com.apple.security.files.user-selected.read-write",
            ):
                self.assertIn(key, ent)
            self.assertTrue((fake_root / "assets" / "logo_mark.png").is_file())
            for brand_png in (
                "brand-horizontal-dark.png",
                "brand-horizontal-light.png",
                "logo_mark.png",
            ):
                self.assertTrue(
                    (fake_root / "assets" / "brand" / brand_png).is_file(),
                    f"Expected synced official brand PNG {brand_png} in assets/brand/",
                )
            self.assertNotIn(
                "ATSApplicationFontsPath",
                (runner / "Info.plist").read_text(encoding="utf-8"),
                "ATSApplicationFontsPath must not be injected when assets/fonts has no font files",
            )

    def test_optional_brand_fonts_bundling_and_idempotency(self):
        with tempfile.TemporaryDirectory(prefix="marco-macos-fonts-") as tmp:
            fake_root = Path(tmp) / "macos_project"
            runner = fake_root / "macos" / "Runner"
            runner.mkdir(parents=True)
            (runner / "Info.plist").write_text(SAMPLE_INFO_PLIST, encoding="utf-8")
            (runner / "MainFlutterWindow.swift").write_text(SAMPLE_MAIN_FLUTTER_WINDOW, encoding="utf-8")
            (runner / "AppDelegate.swift").write_text(SAMPLE_APP_DELEGATE, encoding="utf-8")
            fonts_dir = fake_root / "assets" / "fonts"
            fonts_dir.mkdir(parents=True)
            (fonts_dir / "MarcoDisplay.otf").write_bytes(b"OTTO-placeholder")

            orig_root = prepare_platform.ROOT
            try:
                prepare_platform.ROOT = fake_root
                prepare_platform.main()
                first_plist = (runner / "Info.plist").read_text(encoding="utf-8")
                prepare_platform.main()
                second_plist = (runner / "Info.plist").read_text(encoding="utf-8")
            finally:
                prepare_platform.ROOT = orig_root

            self.assertEqual(first_plist, second_plist, "Font Info.plist injection must be idempotent")
            self.assertTrue((runner / "Fonts" / "MarcoDisplay.otf").is_file())
            self.assertEqual(first_plist.count("ATSApplicationFontsPath"), 1)
            self.assertIn("<string>Fonts</string>", first_plist)

    def test_native_architecture_feature_contracts(self):
        native_dir = prepare_platform.MACOS_NATIVE_DIR
        all_swift = {
            p.name: p.read_text(encoding="utf-8")
            for p in sorted(native_dir.glob("*.swift"))
        }

        view_struct_re = re.compile(r"\bstruct\s+([A-Za-z0-9_]+)[^{]*:\s*View\b")
        total_view_structs = 0

        for name, content in all_swift.items():
            # Zero FlutterViewController / FlutterView in native UI layer
            self.assertNotIn("FlutterViewController", content, f"{name} must not reference FlutterViewController")
            self.assertNotIn("FlutterView", content, f"{name} must not reference FlutterView")
            # Zero `deinit {` in macos_native/*.swift (MainFlutterWindow owns the single `deinit {`)
            self.assertNotIn("deinit {", content, f"{name} must not contain 'deinit {{'")
            # Zero `.onContinuousHover` on all browsing/card/shell/search/preferences/sheet surfaces
            if name != "MarcoNativePlayerView.swift":
                self.assertNotIn(".onContinuousHover", content, f"{name} must not use .onContinuousHover")
            # Zero deprecated NSApp.activate(ignoringOtherApps:)
            self.assertNotIn(
                "NSApp.activate(ignoringOtherApps:",
                content,
                f"{name} must use NSApp.activate() instead of deprecated ignoringOtherApps",
            )
            # Every SwiftUI View struct must be @MainActor isolated
            lines = content.splitlines()
            for idx, line in enumerate(lines):
                m = view_struct_re.search(line)
                if m:
                    total_view_structs += 1
                    prev_line = lines[idx - 1].strip() if idx > 0 else ""
                    self.assertTrue(
                        "@MainActor" in line or prev_line == "@MainActor",
                        f"{name}:{idx + 1} View struct {m.group(1)} must be annotated with @MainActor",
                    )

        self.assertGreaterEqual(total_view_structs, 42)

        # Pure native sidebar-less Spatial Cinema shell + standalone Preferences & About windows + native Menu bar
        self.assertNotIn("NavigationSplitView", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoCinemaTopBar", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoWindowTopInsetObserver", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("windowedTrafficLightStripHeight", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("screenSafeAreaTop", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("topBarTopPadding", all_swift["MarcoNativeShellView.swift"])
        self.assertIn('Text("多仓")', all_swift["MarcoNativeShellView.swift"])
        self.assertIn('Text("换源")', all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoNativePlayerView(", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoImmersiveBrandWordmark", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoBrandAssetLoader", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoBrandSplashHeader", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("brand-horizontal-dark", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("brand-horizontal-light", all_swift["MarcoNativeShellView.swift"])
        self.assertIn('Text(" Movie")', all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoSourcePickerPopover", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("marco_hide_unsupported_sources", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("隐藏受限源", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoDepotPickerPopover", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoQuickAddPopover", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("ambientGlowColor", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoAmbientBackdropStore.shared", all_swift["MarcoNativeShellView.swift"])
        self.assertIn(".drawingGroup()", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoSpatialHoverCardModifier", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("func marcoSpatialHoverCard(", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("MarcoActiveHoverMouseTracker", all_swift["MarcoNativeShellView.swift"])
        self.assertIn("NSTrackingArea", all_swift["MarcoNativeShellView.swift"])
        self.assertNotIn(".onContinuousHover", all_swift["MarcoNativeShellView.swift"])
        self.assertIn(".scrollClipDisabled()", all_swift["MarcoDiscoverAndCatalogViews.swift"])
        self.assertIn("smartHeroFraming: true", all_swift["MarcoDiscoverAndCatalogViews.swift"])
        self.assertIn(".interactiveDismissDisabled(true)", all_swift["MarcoNativeShellView.swift"])
        self.assertIn(".interactiveDismissDisabled(true)", all_swift["MarcoAuxiliarySheets.swift"])
        self.assertIn("复制官方账号名", all_swift["MarcoAuxiliarySheets.swift"])
        self.assertIn("revealDownloadedUpdateInFinder", all_swift["MarcoAuxiliarySheets.swift"])
        self.assertIn("syncNetdiskToAllSources", all_swift["MarcoAuxiliarySheets.swift"])
        self.assertIn("auditNetdiskSync", all_swift["MarcoAuxiliarySheets.swift"])
        self.assertIn("核验全源", all_swift["MarcoAuxiliarySheets.swift"])
        self.assertIn("MarcoNetdiskAuditSummaryView", all_swift["MarcoAuxiliarySheets.swift"])
        self.assertIn("toolbarStyle = .preference", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("MarcoAboutWindowController", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("MarcoBrandLogoGlyph", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("MarcoImmersiveBrandWordmark", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn('Section("TMDB 剧集海报刮削")', all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("saveTmdbConfig", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("testTmdbConnection", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("clearTmdbCache", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("核验全源同步", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("MarcoNetdiskAuditSummaryView", all_swift["MarcoPreferencesWindow.swift"])
        self.assertIn("NSApp.mainMenu", all_swift["MarcoMenuBarAndWindow.swift"])
        self.assertIn("openAboutPanel", all_swift["MarcoMenuBarAndWindow.swift"])
        self.assertIn("import Combine", all_swift["MarcoLiveAndSearchViews.swift"])
        self.assertIn("deleteStandaloneLive", all_swift["MarcoLiveAndSearchViews.swift"])
        self.assertIn("MarcoSearchContentView", all_swift["MarcoLiveAndSearchViews.swift"])
        self.assertIn("@ObservedObject var searchStore: MarcoSearchStore", all_swift["MarcoLiveAndSearchViews.swift"])
        self.assertIn("localPreviewVideos", all_swift["MarcoLiveAndSearchViews.swift"])
        self.assertIn("forceRefresh: true", all_swift["MarcoLiveAndSearchViews.swift"])
        self.assertIn("clearScrapeOverride", all_swift["MarcoDetailAndLibraryViews.swift"])
        self.assertIn("MarcoEpisodeRichCard", all_swift["MarcoDetailAndLibraryViews.swift"])
        self.assertIn("MarcoEpisodeMiniPreviewPopover", all_swift["MarcoDetailAndLibraryViews.swift"])
        self.assertIn("MarcoCloudDriveTileCard", all_swift["MarcoDetailAndLibraryViews.swift"])
        self.assertIn("nonisolated func cookiesDidChange", all_swift["MarcoWebAuthAndSniffer.swift"])

        # Official macOS brand asset pack & pubspec registration
        pubspec_text = (prepare_platform.ROOT / "pubspec.yaml").read_text(encoding="utf-8")
        self.assertIn("- assets/brand/", pubspec_text)
        for brand_png in (
            "brand-horizontal-dark.png",
            "brand-horizontal-light.png",
            "logo_mark.png",
        ):
            self.assertTrue(
                (prepare_platform.ROOT / "assets" / "brand" / brand_png).is_file(),
                f"Expected macos/assets/brand/{brand_png} to be bundled",
            )

        shell_swift = all_swift["MarcoNativeShellView.swift"]
        self.assertIn("MarcoScrollActivityMonitor.shared.startIfNeeded()", shell_swift)
        self.assertIn("MarcoScrollActivityMonitor.shared.isScrolling", shell_swift)
        self.assertIn("onScrollStateChanged", shell_swift)
        self.assertIn(".marcoLiveScrollDidStart", shell_swift)
        self.assertIn(".marcoLiveScrollDidEnd", shell_swift)
        self.assertIn(".rotation3DEffect(", shell_swift)
        self.assertIn("value: pointerNorm", shell_swift)
        self.assertNotIn("struct MarcoSpatialTiltEffect", shell_swift)
        canvas_bg_section = shell_swift.split("struct MarcoCinemaCanvasBackground: View", 1)[1].split(
            "private enum MarcoPrimaryTopTab", 1
        )[0]
        self.assertNotIn(
            ".blur(radius: 96)",
            canvas_bg_section,
            "MarcoCinemaCanvasBackground must use feathered gradients without live full-window .blur(radius: 96)",
        )
        self.assertIn(".marcoSafeDrawingGroup()", canvas_bg_section)
        self.assertNotIn(".drawingGroup()", canvas_bg_section)
        poster_view_section = shell_swift.split("struct MarcoPosterImageView: View", 1)[1].split(
            "private final class MarcoActiveHoverTrackingNSView", 1
        )[0]
        self.assertIn("effectiveTier == .card ? .medium : .high", poster_view_section)
        self.assertIn(".marcoSafeDrawingGroup()", poster_view_section)
        self.assertNotIn(".drawingGroup()", poster_view_section)
        self.assertIn("MarcoMetalCapabilities.supportsRenderBoxMetal", shell_swift)
        self.assertIn("struct MarcoSafeRadialGradient: View", shell_swift)
        self.assertIn("exactInitialImg != nil ? idKey : \"\"", shell_swift)
        bridge_swift = all_swift["MarcoCoreBridge.swift"]
        self.assertIn("case card = 800", bridge_swift)
        self.assertIn("case landscape = 1920", bridge_swift)
        self.assertIn("case hero = 3840", bridge_swift)
        self.assertIn("var minLandscapeWidth: Int", bridge_swift)
        self.assertIn("static func upgradeImageUrlToHd(", bridge_swift)
        self.assertIn("/view/photo/raw/", bridge_swift)
        self.assertIn("/view/photo/sqxs/", bridge_swift)
        self.assertIn("/t/p/original/", bridge_swift)
        self.assertIn("CGImageSourceCreateImageAtIndex", bridge_swift)
        self.assertIn("backdrop_hd3|", bridge_swift)
        video_card_section = shell_swift.split("struct MarcoVideoCardView: View", 1)[1].split(
            "struct MarcoEmptyStateCard: View", 1
        )[0]
        self.assertIn("let store: MarcoAppStore", video_card_section)
        self.assertNotIn(
            "@ObservedObject var store: MarcoAppStore",
            video_card_section,
            "MarcoVideoCardView must not hold @ObservedObject store to prevent 100+ card re-diffs during scroll",
        )
        self.assertIn("var subtitleMode: String? = nil", video_card_section)
        self.assertIn("decodeTier: .card", video_card_section)
        self.assertNotIn("onDominantColor:", video_card_section)

        # Bidirectional core JSON bridge + ImageIO LRU poster cache + scroll monitor + decoupled ambient & search stores + TMDB + Netdisk audit
        core_swift = all_swift["MarcoCoreBridge.swift"]
        for required in (
            "import CryptoKit",
            "import ImageIO",
            "marco_movie/native_core",
            '"onCoreEvent"',
            '"resolvePoster"',
            '"resolveHeroBackdrop"',
            '"fetchEpisodeMetadata"',
            '"netdiskSyncToAllSources"',
            '"netdiskAuditSync"',
            '"tmdbGetConfig"',
            '"tmdbSaveConfig"',
            '"tmdbTestConnection"',
            '"tmdbResolvePoster"',
            '"tmdbClearCache"',
            '"tmdbPostersUpdated"',
            '"searchProgress"',
            "final class MarcoSearchStore: ObservableObject",
            "let searchStore = MarcoSearchStore()",
            "enum MarcoPosterDecodeTier",
            "CGImageSourceCreateThumbnailAtIndex",
            "kCGImageSourceThumbnailMaxPixelSize",
            "func cachedImageSync(",
            "static func normalizedColorKey(",
            "func cachedDominantColor(",
            "func registerColorAliases(",
            "final class MarcoScrollActivityMonitor",
            "NSScrollView.willStartLiveScrollNotification",
            "NSScrollView.didLiveScrollNotification",
            "NSScrollView.didEndLiveScrollNotification",
            "NSEvent.addLocalMonitorForEvents(matching: .scrollWheel)",
            "static let marcoLiveScrollDidStart",
            "MarcoScrollActivityMonitor.shared.isScrolling",
            "final class MarcoAmbientBackdropStore",
            "func focusPoster(",
            "@Published var detailSeedVideo: MarcoVideo?",
        ):
            self.assertIn(required, core_swift)
        scroll_monitor_section = core_swift.split("final class MarcoScrollActivityMonitor", 1)[1].split(
            "final class MarcoAmbientBackdropStore", 1
        )[0]
        self.assertNotIn(
            "@Published var isScrolling",
            scroll_monitor_section,
            "MarcoScrollActivityMonitor.isScrolling must not be @Published so scroll ticks never trigger SwiftUI tree diffs",
        )
        app_store_section = core_swift.split("final class MarcoAppStore:", 1)[1]
        self.assertNotIn(
            "@Published var ambientGlowColor",
            app_store_section,
            "MarcoAppStore.ambientGlowColor must not be @Published so hover never triggers full-app re-diffs",
        )
        for forbidden_search_pub in (
            "@Published var searchQuery",
            "@Published var searchBatches",
            "@Published var isSearching",
            "@Published var searchSelectedSiteKey",
        ):
            self.assertNotIn(
                forbidden_search_pub,
                app_store_section,
                f"MarcoAppStore must not declare {forbidden_search_pub} (owned by decoupled MarcoSearchStore)",
            )

        # Full-bleed y=0 Discover Hero + Rex Collection Portals + Multi-Format Shelves + Clean Backdrop & ClearLogo Wiring
        models_swift = all_swift["MarcoNativeModels.swift"]
        for required in (
            "let backdrop: String",
            "let cleanBackdrop: String",
            "let clearLogoPath: String",
            "let clearLogoUrl: String",
            "let clearLogoAspect: Double",
            "case landscapePoster",
            "var preferredLandscapeUrl: String",
            "var preferredHeroCleanBackdropUrl: String",
            "struct MarcoSiteConnectivityResult:",
        ):
            self.assertIn(required, models_swift)

        for required in (
            "final class MarcoClearLogoCache",
            "marco_macos_clearlogos_v3",
            "isBingEligibleTitle",
            "bingBlockedHostFragments",
            "matchesTitleStrictlyInText",
            "isStrictCatalogTitleMatch",
            "enum ChannelOutcome: Sendable",
            "upgradeBingTurlForHighRes",
            "parseBingTransparentLogoCandidates",
            "validateTrimAndEncodePng",
            "computeAverageOpaqueLuminance",
            "resolveFromBing",
            "resolveFromBilibiliAndBangumi",
            "resolveFromTmdb",
            "marcoLiveScrollDidEnd",
            "MarcoClearLogoCache.shared.prefetchLogos(",
            "final class MarcoSiteProbeStore: ObservableObject",
            "let siteProbeStore = MarcoSiteProbeStore()",
            '"heroArtworkUpdated"',
            '"prefetchHeroArtwork"',
            "func prefetchHeroArtwork(",
            "MarcoClearLogoCache.shared.clear()",
            '"probeSitesConnectivity"',
            '"cancelSitesProbe"',
            '"removeSitesBatch"',
            '"sitesProbeProgress"',
            '"sitesProbeDone"',
            "httpMaximumConnectionsPerHost = 12",
            "timeoutIntervalForRequest = 10",
            "candidateImage.size.width > candidateImage.size.height * 1.15",
        ):
            self.assertIn(required, core_swift)
        prewarm_section = core_swift.split("func prewarmTmdbArtwork(", 1)[1].split(
            "final class MarcoScrollActivityMonitor", 1
        )[0]
        self.assertIn("Task(priority: .userInitiated)", prewarm_section)

        self.assertIn("showSiteConnectivitySheet", shell_swift)
        self.assertIn("MarcoSiteConnectivityAuditSheet", shell_swift)
        self.assertIn("核验片源", shell_swift)
        self.assertIn("if tier != .hero && MarcoScrollActivityMonitor.shared.isScrolling", poster_view_section)

        aux_swift = all_swift["MarcoAuxiliarySheets.swift"]
        for required in (
            "struct MarcoSiteConnectivityAuditView: View",
            "struct MarcoSiteConnectivityAuditSheet: View",
            "一键核验全部片源",
            "一键清理失联源",
            "核验失联源",
        ):
            self.assertIn(required, aux_swift)

        prefs_swift = all_swift["MarcoPreferencesWindow.swift"]
        for required in (
            "MarcoSourcesConnectivitySummaryRow",
            "一键核验联通性",
            "MarcoSiteConnectivityAuditSheet",
        ):
            self.assertIn(required, prefs_swift)

        discover_swift = all_swift["MarcoDiscoverAndCatalogViews.swift"]
        for required in (
            "MarcoDiscoverAmbientBackdropWash",
            "MarcoCollectionPortalsSection",
            "MarcoCollectionPortalCard",
            "MarcoCollectionDetailSheet",
            "MarcoSpotlightLandscapeShelf",
            "MarcoTop10RankingShelf",
            "MarcoHeroSubjectVerticalAlignment",
            "struct MarcoHeroPointerTracker: NSViewRepresentable",
            "struct MarcoClearLogoTitleView: View",
            "enum TypographyArchetype",
            "entry.averageLuminance < 0.34",
            "resolveClearLogoIfNeeded",
            ".marcoLiveScrollDidEnd",
            "NSTrackingArea",
            "accessibilityReduceMotion",
            "current.video.preferredHeroCleanBackdropUrl",
            "homeVideos.prefix(6).map(\\.backdrop)",
            "homeVideos.prefix(6).map(\\.cleanBackdrop)",
            "store.prefetchHeroArtwork(",
            "relOffsetX * 0.36 - activePointer.x * 6",
            "(positiveScrollY * 0.34) - activePointer.y * 6",
            "-relOffsetX * 0.18",
            "-(positiveScrollY * 0.14)",
            "-relOffsetX * 0.42 + activePointer.x * 12",
            "-(positiveScrollY * 0.28) + centerFloatY + activePointer.y * 12",
            "max(1.08, pullDownStretch)",
            "min(1.22, 1.08",
            "0.90 + 0.10 * focusProgress",
            "(1.0 - focusProgress) * 14.0",
            "14 + 14 * hoverMag",
            "5 + 11 * hoverMag",
        ):
            self.assertIn(required, discover_swift)
        self.assertNotIn(".padding(.top, 64)", discover_swift)
        self.assertNotIn(".onContinuousHover", discover_swift)

        # 0ms Optimistic Detail View + 610pt+ Full-Bleed Hero + 3-Plane Parallax & Shared ClearLogo + Shimmer Episodes
        detail_swift = all_swift["MarcoDetailAndLibraryViews.swift"]
        for required in (
            "MarcoShimmerBar",
            "MarcoDetailEpisodesShimmerSkeleton",
            "MarcoDetailErrorRecoveryCard",
            "MarcoDetailHeroBackdropLayer",
            "MarcoClearLogoTitleView",
            "MarcoHeroPointerTracker",
            "accessibilityReduceMotion",
            "displayVideo.preferredHeroCleanBackdropUrl",
            "max(1.08, pullDownStretch)",
            "min(1.22, 1.08",
            "-activePointer.x * 6",
            "(positiveScrollY * 0.34) - activePointer.y * 6",
            "-(positiveScrollY * 0.14)",
            "activePointer.x * 12",
            "-(positiveScrollY * 0.28) + centerFloatY + activePointer.y * 12",
        ):
            self.assertIn(required, detail_swift)
        self.assertNotIn(".padding(.top, 64)", detail_swift)
        self.assertNotIn(".onContinuousHover", detail_swift)

        # Search view vertical source rail (zero .scrollClipDisabled() overlap on search source pills)
        live_search_swift = all_swift["MarcoLiveAndSearchViews.swift"]
        self.assertIn("struct MarcoSearchSourceRailRow: View", live_search_swift)
        self.assertIn("struct MarcoSearchSourceListPanel: View", live_search_swift)
        search_view_section = live_search_swift.split("private struct MarcoSearchSourceRailRow: View", 1)[1]
        self.assertNotIn(
            ".scrollClipDisabled()",
            search_view_section,
            "Search source rail/view must not use .scrollClipDisabled() that causes pill overlap",
        )

        # Native libmpv OpenGL FBO + CVDisplayLink + VideoToolbox + BT.2390 HDR + Zero-Redraw Timeline State + Frameless Top HUD
        bridge_swift = all_swift["MarcoLibmpvBridge.swift"]
        for required in (
            "CAOpenGLLayer",
            "CVDisplayLink",
            "mpv_render_context_create",
            "frameRequestWatchdogSeconds",
            "isLayerRenderable",
            "displayIfNeeded()",
            "recoverDisplayLinkAndRedraw",
            "syncRenderableAndWake",
            "notifyPlaybackActivity",
            ".onSetNeedsDisplay",
        ):
            self.assertIn(required, bridge_swift)
        self.assertNotIn(
            "layerContentsRedrawPolicy = .duringViewResize",
            bridge_swift,
            "MarcoMpvVideoNSView must use .onSetNeedsDisplay so AppKit never drops non-resize video frames",
        )
        # Native MDK Metal Dolby Vision engine (Profile 5/7/8 RPU reshaping + VideoToolbox + CAMetalLayer)
        mdk_bridge_swift = all_swift["MarcoMdkBridge.swift"]
        for required in (
            "enum MarcoDolbyVisionDetector",
            "isLikelyDolbyVision(",
            "isDolbyVisionRuntimeSignal(",
            "final class MarcoMdkLibrary",
            "mdk.framework/Versions/A/mdk",
            "mdkPlayerAPI_new",
            "mdkPlayerAPI_delete",
            "final class MarcoMdkMetalNSView: NSView",
            "CAMetalLayer",
            "final class MarcoMdkEngine",
            "MDK_RENDER_API_METAL | (1 << 30) | (80 << 16)",
            "avformat.extension_picky",
            "avformat.allowed_segment_extensions",
            "doviProfile",
        ):
            self.assertIn(required, mdk_bridge_swift)

        engine_swift = all_swift["MarcoNativePlayerEngine.swift"]
        for required in (
            "videotoolbox",
            "bt.2390",
            "MarcoAtomicPlaybackClock",
            "MarcoPlayerTimelineState",
            "demuxer-max-bytes",
            "demuxer-readahead-secs",
            "network-timeout",
            'name: "glsl-shaders", value: ""',
            'name: "hdr-compute-peak", value: "no"',
            "MPV_EVENT_SEEK",
            "renderLayer?.notifyPlaybackActivity()",
            "case mdkMetal =",
            "video-params/colormatrix",
            "onDolbyVisionDetected",
            "handoffCurrentSessionToMdkMetal",
            "switchBackendManually",
            "isMdkMetalAvailable",
        ):
            self.assertIn(required, engine_swift)
        player_view_swift = all_swift["MarcoNativePlayerView.swift"]
        self.assertIn("AVPlayerView", player_view_swift)
        self.assertIn("timelineState", player_view_swift)
        self.assertIn("MarcoWindowTopInsetObserver", player_view_swift)
        self.assertIn("hostView.syncRenderableAndWake()", player_view_swift)
        self.assertIn("MarcoMdkSurfaceRepresentable", player_view_swift)
        self.assertIn("mdkView.syncDrawableSizeAndNotify()", player_view_swift)
        self.assertIn('Menu("渲染内核")', player_view_swift)
        self.assertIn("videoTitle: detectionTitle", player_view_swift)
        self.assertIn("fetchAnime4kShaderPaths(preset: preset, persist: false)", player_view_swift)
        self.assertIn('updateSettings(["anime4kPreset": MarcoAnime4kPreset.off.rawValue])', player_view_swift)
        self.assertNotIn(".onChange(of: controller.position)", player_view_swift)

        main_dart = (prepare_platform.ROOT / "lib" / "main.dart").read_text(encoding="utf-8")
        self.assertIn("package:fvp/fvp.dart", main_dart)
        self.assertIn("fvp.registerWith(", main_dart)
        lifecycle_section = player_view_swift.split(
            "private func withLifecycleAndHudModifiers<Content: View>", 1
        )[1].split("private func withPlaybackClockModifiers", 1)[0]
        self.assertNotIn(
            ".animation(",
            lifecycle_section,
            "HUD animations must be isolated to overlay layers and never wrap videoSurfaceLayer (CAOpenGLLayer)",
        )
        top_hud_section = player_view_swift.split("private var topFloatingHudBar: some View", 1)[1].split(
            "private func topHudCircleBackground", 1
        )[0]
        self.assertNotIn(
            ".background(.ultraThinMaterial, in: RoundedRectangle",
            top_hud_section,
            "Player topFloatingHudBar must stay frameless with no outer .ultraThinMaterial RoundedRectangle box",
        )
        self.assertNotIn(
            "RoundedRectangle",
            top_hud_section,
            "Player topFloatingHudBar must use frameless title + independent circular/capsule buttons without an outer box",
        )

        # Native TimelineView(.animation) + Lock-Free Clock Provider + Canvas Danmaku layer
        danmaku_swift = all_swift["MarcoDanmakuCanvasView.swift"]
        self.assertIn("TimelineView(.animation", danmaku_swift)
        self.assertIn("Canvas", danmaku_swift)
        self.assertIn("clockProvider", danmaku_swift)

        # Window bounds memory & display sync preserved in MarcoMenuBarAndWindow.swift
        win_ext = all_swift["MarcoMenuBarAndWindow.swift"]
        for required in (
            "marco_movie/macos_window",
            "marco_macos_window_frame_v1",
            "getDisplayRefreshInfo",
            "onDisplayRefreshRateChanged",
            "MarcoMovieDisplayChanged",
            "currentVsyncPacedOverride",
            "pickLocalFile",
            "NSOpenPanel",
            "startAccessingSecurityScopedResource",
            "activateFileViewerSelecting",
            "marcoFlushLastNormalFrameOnTerminate",
            "marcoShutdownHeadlessEngine",
        ):
            self.assertIn(required, win_ext)

    def test_legacy_4429808_runner_double_upgrade_and_release_entitlements_strip(self):
        legacy_swift = """import Cocoa
import FlutterMacOS
import WebKit

class MainFlutterWindow: NSWindow {
  private var playbackActivity: NSObjectProtocol?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)
    self.appearance = NSAppearance(named: .darkAqua)
    self.minSize = NSSize(width: 900, height: 600)
    super.awakeFromNib()
  }
}
"""
        release_with_debug = """<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>com.apple.security.app-sandbox</key>
  <true/>
  <key>com.apple.security.get-task-allow</key>
  <true/>
</dict>
</plist>
"""
        with tempfile.TemporaryDirectory(prefix="marco-macos-legacy-runner-") as tmp:
            fake_root = Path(tmp) / "macos_legacy"
            runner = fake_root / "macos" / "Runner"
            runner.mkdir(parents=True)
            window_swift = runner / "MainFlutterWindow.swift"
            window_swift.write_text(legacy_swift, encoding="utf-8")
            (runner / "Release.entitlements").write_text(release_with_debug, encoding="utf-8")
            (runner / "DebugProfile.entitlements").write_text(release_with_debug, encoding="utf-8")
            (runner / "Info.plist").write_text(SAMPLE_INFO_PLIST, encoding="utf-8")

            orig_root = prepare_platform.ROOT
            try:
                prepare_platform.ROOT = fake_root
                prepare_platform.main()
                first_pass = window_swift.read_text(encoding="utf-8")
                prepare_platform.main()
                second_pass = window_swift.read_text(encoding="utf-8")
            finally:
                prepare_platform.ROOT = orig_root

            self.assertEqual(first_pass, second_pass, "Double upgrade of legacy Runner must be idempotent")
            self.assertNotIn("NSSize(width: 900, height: 600)", second_pass)
            main_window_head = second_pass.split("// MARK: - Amalgamated:", 1)[0]
            self.assertNotIn("NSAppearance(named: .darkAqua)", main_window_head)
            self._assert_amalgamated_main_window_invariants(second_pass)

            rel_ent = (runner / "Release.entitlements").read_text(encoding="utf-8")
            dbg_ent = (runner / "DebugProfile.entitlements").read_text(encoding="utf-8")
            self.assertNotIn("com.apple.security.get-task-allow", rel_ent)
            self.assertIn("com.apple.security.get-task-allow", dbg_ent)

    def test_media_kit_video_cvdisplaylink_vsync_patch_idempotency(self):
        sample_texture_hw = """import FlutterMacOS
import OpenGL.GL
import OpenGL.GL3
public class TextureHW: NSObject {}
"""
        sample_video_output = """import FlutterMacOS
public class VideoOutput: NSObject {
  private var texture: ResizableTextureProtocol!
  private var disposed: Bool = false
  private func _init() {
    if enableHardwareAcceleration {
      texture = SafeResizableTexture(
        TextureHW(
          handle: handle,
          // Use `weak self` to prevent memory leaks
          updateCallback: { [weak self]() in
            guard let that = self else {
              return
            }
            that.updateCallback()
          }
        )
      )
    }
  }
  private func _updateCallback() {
    let size = videoSize

    if size.width == 0 || size.height == 0 {
      return
    }
    texture.render(size)
    DispatchQueue.main.sync { [weak self] in
      guard let that = self else { return }
      that.registry.textureFrameAvailable(that.textureId)
    }
  }
}
"""
        with tempfile.TemporaryDirectory(prefix="marco-mk-vsync-") as tmp:
            plugin_macos = Path(tmp) / "media_kit_video" / "macos"
            hw_path = plugin_macos / "Classes" / "plugin" / "TextureHW.swift"
            vo_path = plugin_macos / "Classes" / "plugin" / "common" / "VideoOutput.swift"
            hw_path.parent.mkdir(parents=True)
            vo_path.parent.mkdir(parents=True)
            hw_path.write_text(sample_texture_hw, encoding="utf-8")
            vo_path.write_text(sample_video_output, encoding="utf-8")

            changed_first = prepare_platform.patch_macos_media_kit_video_vsync(plugin_macos)
            self.assertTrue(changed_first)
            hw_first = hw_path.read_text(encoding="utf-8")
            vo_first = vo_path.read_text(encoding="utf-8")

            changed_second = prepare_platform.patch_macos_media_kit_video_vsync(plugin_macos)
            self.assertFalse(changed_second, "Second vsync patch pass must be a no-op")
            self.assertEqual(hw_first, hw_path.read_text(encoding="utf-8"))
            self.assertEqual(vo_first, vo_path.read_text(encoding="utf-8"))

            for token in (
                "CVDisplayLink",
                "MPV_RENDER_PARAM_ADVANCED_CONTROL",
                "mpv_render_context_update",
                "MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME",
                "mpv_render_context_report_swap",
                "MARCO_MPV_VSYNC_PACED",
                "MarcoMovieDisplayChanged",
                "endVsyncTick",
                "drainPendingUpdateWithoutRender",
            ):
                self.assertIn(token, hw_first)
            for token in (
                "private weak var hwTexture: TextureHW?",
                "hwTexture?.endVsyncTick()",
                "hwTexture?.drainPendingUpdateWithoutRender()",
                "lastRenderProducedFrame",
            ):
                self.assertIn(token, vo_first)

    def test_non_netdisk_playback_resilience_contracts(self):
        native_dir = prepare_platform.MACOS_NATIVE_DIR
        engine_swift = (native_dir / "MarcoNativePlayerEngine.swift").read_text(encoding="utf-8")
        models_swift = (native_dir / "MarcoNativeModels.swift").read_text(encoding="utf-8")
        mdk_swift = (native_dir / "MarcoMdkBridge.swift").read_text(encoding="utf-8")
        sniffer_swift = (native_dir / "MarcoWebAuthAndSniffer.swift").read_text(encoding="utf-8")
        proxy_dart = (prepare_platform.ROOT / "lib" / "core" / "local_media_proxy.dart").read_text(encoding="utf-8")
        core_dart = (prepare_platform.ROOT / "lib" / "core" / "macos_headless_core.dart").read_text(encoding="utf-8")

        # 1. libmpv demuxer-lavf-o must allow all HLS extensions (AES-128 .key / disguised segments) and avoid multiple_requests=1
        for token in (
            "allowed_extensions=ALL",
            "strict=experimental",
            "seg_max_retry=5",
            "protocol_whitelist=[udp,rtp,tcp,tls,data,file,http,https,crypto]",
            "tls_verify=0",
            'name: "network-timeout", value: "20"',
            'extraHeaderLines.map { "%\\($0.utf8.count)%\\($0)" }.joined(separator: ",")',
            "hasAttemptedDirectFallbackForCurrentLoad",
            "hasAttemptedMpvFallbackToMdkForCurrentLoad",
            "代理通道异常，已自动切换直连播放",
            "libmpv 打开失败，已自动切换 MDK 引擎重试",
        ):
            self.assertIn(token, engine_swift)
        self.assertNotIn("multiple_requests=1", engine_swift)
        self.assertNotIn('extraHeaderLines.map { "%\\($0.utf8.count)%\\($0)" }.joined(separator: ":")', engine_swift)
        self.assertNotIn('name: "demuxer-lavf-probesize", value: "0"', engine_swift)

        # 2. MarcoPlaybackResolution & headless core carry direct fallback metadata for non-netdisk local proxy streams
        for token in ("directPlayUrl", "directHeaders", "directAudioFileUrl"):
            self.assertIn(token, models_swift)
            self.assertIn(token, core_dart)

        # 3. MDK Metal sets matching HLS/TLS properties
        for token in (
            "avformat.allowed_extensions",
            "avformat.strict",
            "avformat.protocol_whitelist",
            "avio.tls_verify",
        ):
            self.assertIn(token, mdk_swift)

        # 4. Headless web sniffer allows muted autoplay, rules/ads/clickScript, and self-signed HTTPS trust
        for token in (
            "config.mediaTypesRequiringUserActionForPlayback = []",
            "NSURLAuthenticationMethodServerTrust",
            "SniffRuleRawPayload: Sendable",
            'args["clickScript"]',
        ):
            self.assertIn(token, sniffer_swift)

        # 5. LocalMediaLease uses CmsDohResolver DoH and TLS handshake resilience
        for token in (
            "CmsDohResolver.shared.connect",
            "_tlsTolerantClient",
            "_isTlsHandshakeError",
        ):
            self.assertIn(token, proxy_dart)

    def test_fullscreen_hud_autohide_contracts(self):
        native_dir = prepare_platform.MACOS_NATIVE_DIR
        player_view_swift = (native_dir / "MarcoNativePlayerView.swift").read_text(encoding="utf-8")
        engine_swift = (native_dir / "MarcoNativePlayerEngine.swift").read_text(encoding="utf-8")
        mdk_swift = (native_dir / "MarcoMdkBridge.swift").read_text(encoding="utf-8")

        # 1. Surface tracking area must not register .mouseEnteredAndExited or mouseEntered(with:),
        #    otherwise fullscreen layout / HUD fade-out rebuilds immediately re-reveal the HUD.
        surface_section = player_view_swift.split(
            "private final class MarcoPlayerSurfaceContainerView: NSView", 1
        )[1].split("private final class MarcoPassthroughAVPlayerView", 1)[0]
        self.assertNotIn("override func mouseEntered(", surface_section)
        self.assertNotIn("options: [.mouseMoved, .mouseEnteredAndExited", surface_section)
        self.assertIn("options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect]", surface_section)
        self.assertIn("onMouseMoved?(NSEvent.mouseLocation, event.deltaX, event.deltaY)", surface_section)

        # 2. Live AppKit cursor verification, zero-delta filter, fullscreen/menu/key lifecycle & hit-testing guards
        for token in (
            "private final class MarcoPlayerHudTracker: ObservableObject",
            "private struct MarcoPlayerViewportFrameReporter: ViewModifier",
            "func consumeRealPointerMovement(",
            "func pointerLocationInViewport(window: NSWindow?) -> CGPoint?",
            "func isPointerHoveringVisibleHud(",
            "win.mouseLocationOutsideOfEventStream",
            "menuTrackingDepth",
            "suppressHoverHoldUntilPointerMoves",
            "NSWindow.willEnterFullScreenNotification",
            "NSWindow.didEnterFullScreenNotification",
            "NSWindow.willExitFullScreenNotification",
            "NSWindow.didExitFullScreenNotification",
            "NSWindow.didBecomeKeyNotification",
            "NSWindow.didResignKeyNotification",
            "NSMenu.didBeginTrackingNotification",
            "NSMenu.didEndTrackingNotification",
            ".allowsHitTesting(controller.hudVisible)",
            '.coordinateSpace(name: "marcoPlayerViewport")',
            "onHoverActivity:",
            "hideCursorIfFullScreenAndActive()",
            "hideHudAndCursorIfFullScreen()",
            "cancelHudAutoHide()",
        ):
            self.assertIn(token, player_view_swift)
        self.assertNotIn("private var isHoveringAnyHud: Bool", player_view_swift)

        # 3. libmpv syncs pause state on file loaded and playback restart
        mpv_file_loaded = engine_swift.split("case MPV_EVENT_FILE_LOADED:", 1)[1].split(
            "case MPV_EVENT_END_FILE:", 1
        )[0]
        self.assertEqual(
            mpv_file_loaded.count('library.getPropertyBool(mpv, name: "pause")'),
            2,
            "Both MPV_EVENT_FILE_LOADED and MPV_EVENT_PLAYBACK_RESTART must sync pause state",
        )
        self.assertEqual(mpv_file_loaded.count("self?.callbacks.onPausedChanged?(pausedNow)"), 2)

        # 4. MDK Metal initializes lastPaused = true on load() & stop() so first PLAYING emits onPausedChanged(false)
        mdk_load = mdk_swift.split("func load(", 1)[1].split("func setPaused(", 1)[0]
        self.assertIn("lastPaused = true", mdk_load)
        self.assertNotIn("lastPaused = false", mdk_load)
        mdk_stop = mdk_swift.split("func stop()", 1)[1].split("func shutdown()", 1)[0]
        self.assertIn("lastPaused = true", mdk_stop)

    def test_mdk_shutdown_crash_safety_contracts(self):
        native_dir = prepare_platform.MACOS_NATIVE_DIR
        mdk_swift = (native_dir / "MarcoMdkBridge.swift").read_text(encoding="utf-8")

        # 1. libmdk 0.40 dereferences api->type unconditionally in Player::setRenderAPI;
        #    passing nil causes an immediate SIGSEGV at 0x0. Enforce non-optional type & forbid setRenderAPI(nil).
        self.assertIn(
            "typealias SetRenderAPIFn = @convention(c) (OpaquePointer?, UnsafeRawPointer, UnsafeMutableRawPointer?) -> Void",
            mdk_swift,
        )
        self.assertIn(
            "func setRenderAPI(_ rawApi: UnsafeRawPointer, voOpaque: UnsafeMutableRawPointer? = nil)",
            mdk_swift,
        )
        code_without_line_comments = "\n".join(
            line.split("//", 1)[0] for line in mdk_swift.splitlines()
        )
        self.assertNotIn("setRenderAPI(nil)", code_without_line_comments)

        # 2. shutdown() must not block caller on renderQueue.sync; it must serialize
        #    controlQueue.async -> clear callbacks -> stop/waitFor -> rQueue.sync(setVideoSurfaceSize(-1, -1))
        #    -> mdkPlayerAPI_delete -> release retained Metal/CALayer objects on main queue.
        shutdown_section = mdk_swift.split("func shutdown()", 1)[1].split(
            "// MARK: - Internal Event & Telemetry Handling", 1
        )[0]
        self.assertNotIn("renderQueue.sync", shutdown_section)
        self.assertIn("controlQueue.async {", shutdown_section)
        self.assertIn("retainingForTeardown:", shutdown_section)
        self.assertIn("metalDevice as AnyObject", shutdown_section)
        self.assertIn("commandQueue as AnyObject", shutdown_section)
        self.assertIn("metalLayer", shutdown_section)

        idx_control = shutdown_section.index("controlQueue.async {")
        idx_clear_cb = shutdown_section.index("validHandle.setRenderCallback(cb: nil, opaque: nil)")
        idx_stop = shutdown_section.index("validHandle.waitFor(MDK_STATE_STOPPED, timeoutMs: 1500)")
        idx_render_drain = shutdown_section.index("rQueue.sync {")
        idx_release_vo = shutdown_section.index("validHandle.setVideoSurfaceSize(width: -1, height: -1)")
        idx_delete = shutdown_section.index("lib.mdkPlayerAPI_delete(&mutablePtr)")
        idx_main_release = shutdown_section.index("DispatchQueue.main.async {")
        self.assertLess(idx_control, idx_clear_cb)
        self.assertLess(idx_clear_cb, idx_stop)
        self.assertLess(idx_stop, idx_render_drain)
        self.assertLess(idx_render_drain, idx_release_vo)
        self.assertLess(idx_release_vo, idx_delete)
        self.assertLess(idx_delete, idx_main_release)

        # 3. load() re-checks staleness/shutdown before calling setMedia()
        mdk_load = mdk_swift.split("func load(", 1)[1].split("func setPaused(", 1)[0]
        self.assertIn("staleBeforeMedia", mdk_load)

    def test_cvdisplaylink_fullscreen_deadlock_safety_contracts(self):
        native_dir = prepare_platform.MACOS_NATIVE_DIR
        libmpv_swift = (native_dir / "MarcoLibmpvBridge.swift").read_text(encoding="utf-8")
        menu_swift = (native_dir / "MarcoMenuBarAndWindow.swift").read_text(encoding="utf-8")
        prepare_py = Path(prepare_platform.__file__).read_text(encoding="utf-8")

        # 1. #203: MarcoMpvOpenGLLayer must keep all CVDisplayLink stop/start/retarget calls off Main Thread
        self.assertIn("private final class MarcoMpvDisplayLinkBox", libmpv_swift)
        self.assertIn('label: "com.pilipala.marcomovie.mpv.displaylink"', libmpv_swift)
        self.assertIn("retireDisplayLinkOffMainThread", libmpv_swift)
        self.assertIn("CVDisplayLinkGetCurrentCGDisplay(link) == displayID", libmpv_swift)

        update_display_body = libmpv_swift.split("func updateDisplay(", 1)[1].split(
            "// MARK: - CGL Pixel Format", 1
        )[0]
        self.assertIn("lastDisplayID == displayID", update_display_body)
        self.assertIn("displayLinkQueue.async {", update_display_body)
        self.assertLess(
            update_display_body.index("displayLinkQueue.async {"),
            update_display_body.index("CVDisplayLinkSetCurrentCGDisplay(link, displayID)"),
        )

        detach_body = libmpv_swift.split("func detach()", 1)[1].split("func updateDisplay(", 1)[0]
        self.assertIn("retireDisplayLinkOffMainThread(link, box: box)", detach_body)
        self.assertNotIn("CVDisplayLinkStop(", detach_body)

        tick_body = libmpv_swift.split("func handleDisplayLinkTick()", 1)[1].split(
            "private func stopDisplayLinkIfIdleOrDetached()", 1
        )[0]
        self.assertNotIn("CVDisplayLinkStop(", tick_body)
        self.assertIn("displayLinkQueue.async {", tick_body)

        setup_body = libmpv_swift.split("private func setupDisplayLinkIfNeeded(", 1)[1].split(
            "private func recoverDisplayLinkAndRedraw(", 1
        )[0]
        self.assertNotIn("queue: .main", setup_body)

        # 2. MarcoMenuBarAndWindow.marcoNotifyDisplayChanged must post asynchronously
        notify_body = menu_swift.split("func marcoNotifyDisplayChanged()", 1)[1].split(
            "func marcoRestoreInitialFrame()", 1
        )[0]
        self.assertIn("DispatchQueue.main.async {", notify_body)

        # 3. #168: TextureHW patch template must also isolate CVDisplayLink operations off Main & callback threads
        self.assertIn("private final class TextureHWDisplayLinkBox", prepare_py)
        self.assertIn('label: "com.pilipala.marcomovie.texturehw.displaylink"', prepare_py)
        tex_tick_body = prepare_py.split("fileprivate func handleDisplayLinkTick()", 1)[1].split(
            "public func endVsyncTick()", 1
        )[0]
        self.assertNotIn("CVDisplayLinkStop(", tex_tick_body)
        self.assertIn("displayLinkQueue.async {", tex_tick_body)

    def test_macos_issues_213_233_270_ui_contracts(self):
        native_dir = prepare_platform.MACOS_NATIVE_DIR
        sheets_swift = (native_dir / "MarcoAuxiliarySheets.swift").read_text(encoding="utf-8")
        prefs_swift = (native_dir / "MarcoPreferencesWindow.swift").read_text(encoding="utf-8")
        bridge_swift = (native_dir / "MarcoCoreBridge.swift").read_text(encoding="utf-8")
        auth_swift = (native_dir / "MarcoWebAuthAndSniffer.swift").read_text(encoding="utf-8")

        # #233: Emby connect sheet must not default port to HTTP 8096 when useHttps is true
        emby_sheet = sheets_swift.split("struct MarcoEmbyConnectSheet: View", 1)[1].split(
            "// MARK: - 3. Subscription Manager Sheet", 1
        )[0]
        self.assertIn("@State private var useHttps = true", emby_sheet)
        self.assertIn('@State private var port = ""', emby_sheet)
        self.assertNotIn('@State private var port = "8096"', emby_sheet)

        # #270 & #198: Subscription editing (name + URL) and batch deletion wired in both sheets & preferences
        self.assertIn("struct MarcoEditSubscriptionSheet: View", sheets_swift)
        self.assertIn("url: urlParam", sheets_swift)
        self.assertIn("store.deleteSubscriptions(ids:", sheets_swift)
        self.assertIn("MarcoEditSubscriptionSheet(store: store, subscription: sub)", prefs_swift)
        self.assertIn("func deleteSubscriptions(ids: [String]) async -> Bool", bridge_swift)

        # #213: Netdisk QR polling must require non-empty verified credential & generation guard
        netdisk_sheet = sheets_swift.split("struct MarcoNetdiskCenterSheet: View", 1)[1].split(
            "// MARK: - 4b. Netdisk Cookie Sync Verification Summary View", 1
        )[0]
        self.assertIn("qrGeneration", netdisk_sheet)
        self.assertNotIn("if saved || result.credential.isEmpty", netdisk_sheet)
        self.assertIn("guard !trimmedCred.isEmpty else", netdisk_sheet)
        self.assertIn("guard saved else", netdisk_sheet)

        # #213: UC WebView cookie observer must require both __pus and __puus
        uc_eval = auth_swift.split("private func evaluateUcCookies(", 1)[1].split(
            "// MARK: - Cleanup & Finish", 1
        )[0]
        self.assertIn('guard let pus = map["__pus"], !pus.isEmpty,', uc_eval)
        self.assertIn('let puus = map["__puus"], !puus.isEmpty else', uc_eval)


if __name__ == "__main__":
    unittest.main()
