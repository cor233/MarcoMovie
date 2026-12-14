# Marco Movie for iOS & iPadOS (Native Swift / UIKit + C/ObjC++)

Native Swift / UIKit + C / Objective-C++ application for iPhone and iPad (`com.pilipala.marcoMovie`), completely independent of `flutter/`, `macos/`, `tvos/`, `android-tv/`, `android-mobile/`, and `lite/`.

## Architecture Overview

- **`CQuickJS` (`Sources/CQuickJS/`)**: C11 target compiling QuickJS-NG `0.14.0` (`quickjs.c`, `libregexp.c`, `libunicode.c`, `dtoa.c`) synced by `ios/prepare_ios.py`.
- **`CLibmpv` (`Sources/CLibmpv/`)**: ABI-compatible C header declarations for `libmpv 0.36.0` (`MPV_CLIENT_API_VERSION = 2.1`) matching `Mpv.xcframework` `v0.6.0`.
- **`MarcoNativeBridges` (`Sources/MarcoNativeBridges/`)**: Zero-Flutter Objective-C++ bridges with clean `#if MARCO_HAS_*` compile-time gating:
  - `MMPythonNativeBridge`: Isolated CPython `3.14` runtime + per-session own-GIL subinterpreter (`Py_NewInterpreterFromConfig`) + native ephemeral `URLSession` HTTP transport (`followRedirects = false`, `6 MiB` body limit, cooperative cancellation).
  - `MMCatpawNativeBridge`: Embedded `NodeMobile.xcframework` (`--jitless`) host thread for CatPaw / DRPY2 adapters.
  - `MMMpvNativeBridge`: Hardware-accelerated `libmpv` (`vo=libmpv`, `hwdec=videotoolbox`, `ao=audiounit`) rendering via OpenGLES3 + double-buffered IOSurface/Metal-compatible `CVPixelBuffer` for zero-copy `CAMetalLayer` presentation.
- **`MarcoIOSCore` (`Sources/MarcoIOSCore/`)**: Pure Swift core library (cross-compiles on macOS 13+ for `swift test` and iOS 14.0+ / 15.0+ via `#if canImport(MarcoNativeBridges)`).
- **`MarcoMovieIOS` (`Sources/MarcoMovieIOS/`)**: Native UIKit + Metal + AVKit + iOS 26 Liquid Glass iPhone/iPad application supporting 120Hz ProMotion, iPad Split View / Stage Manager, and trackpad/keyboard input.

## Build Modes

### 1. Light Simulator Mode (`--light-simulator`, ideal for 8GB Macs & fast UI iteration)

Skips heavy native frameworks (`CPython`, `NodeMobile`, `Mpv`) and defines **zero** `MARCO_HAS_*` flags, compiling only `CQuickJS`, stub `MarcoNativeBridges`, `MarcoIOSCore`, `MarcoMovieIOS`, and `MarcoMovieIOSTests` in seconds:

```bash
python3 ios/prepare_ios.py --light-simulator
xcodebuild \
  -project ios/RunnerProject/MarcoMovieIOS.xcodeproj \
  -scheme MarcoMovieIOS \
  -sdk iphonesimulator \
  -configuration Debug \
  CODE_SIGNING_ALLOWED=NO \
  build
```

### 2. Full Device Builds

Full device builds enable `MARCO_HAS_CPYTHON`, `MARCO_HAS_CATPAW`, and `MARCO_HAS_MPV` with verified staged frameworks:

#### iPhone Duo and iOS 15.0+ (Xcode 27.2 or newer)

Use the staged device runtimes in `ios/Stage/` and select the installed Xcode 27.2 toolchain. The build checks the selected iOS SDK before compiling and the linked SDK in the main executable before packaging. The minimum deployment target is iOS 15.0.

```bash
export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
python3 ios/build_duo_ipa.py
```

The package is written to `ios/dist/MarcoMovie-<version>-ios-duo-unsigned.ipa`. Run `python3 ios/build_duo_ipa.py --help` to specify runtime directories or an output path.

The iOS verification and multiplatform workflows use this build to produce the main `MarcoMovie-iOS-iPadOS-IPA` artifact. CI runs the Duo posture and rotation suite on Xcode 27 and runs the full Swift suite on the Xcode 26 and simulator runners, which provide Vision OCR. The independent iOS release verifies the main executable's linked SDK again before publishing.

#### Xcode 26 (`iOS 15.0+` & Native iOS 26 Liquid Glass SDK)

CI uploads this build separately as `MarcoMovie-iOS26-IPA` with the `-ios26-unsigned.ipa` suffix.

```bash
python3 ios/prepare_ios.py \
  --min-ios 15.0 \
  --sdk iphoneos \
  --python-stage-dir ios/Stage/python-runtime \
  --catpaw-frameworks-dir ios/Frameworks/catpaw \
  --mpv-xcframeworks-dir ios/Frameworks/mpv

xcodebuild \
  -project ios/RunnerProject/MarcoMovieIOS.xcodeproj \
  -scheme MarcoMovieIOS \
  -sdk iphoneos \
  -configuration Release \
  -derivedDataPath ios/DerivedData \
  CODE_SIGN_IDENTITY="" \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGNING_ALLOWED=NO \
  build

python3 ios/prepare_ios.py \
  --embed-runtimes \
  --app ios/DerivedData/Build/Products/Release-iphoneos/MarcoMovieIOS.app \
  --sdk iphoneos \
  --python-stage-dir ios/Stage/python-runtime \
  --catpaw-frameworks-dir ios/Frameworks/catpaw \
  --mpv-xcframeworks-dir ios/Frameworks/mpv

python3 ios/patch_ios_ipa.py \
  ios/DerivedData/Build/Products/Release-iphoneos/MarcoMovieIOS.app \
  --min-ios 15.0 \
  --expected-version 0.8.12 \
  --expected-build 119 \
  --ipa MarcoMovie-0.8.12-ios-unsigned.ipa
```

#### Xcode 16 (`iOS 14.0+` Compatibility Build)

When `--min-ios 14.0` is selected (or `MARCOMOVIE_IOS_MIN_TARGET=14.0`), `prepare_ios.py` automatically injects `-Wl,-no_fixup_chains` and `-fno-objc-msgsend-selector-stubs` across all targets so real `iOS 14.0` devices load cleanly without dyld chained-fixup failures:

```bash
python3 ios/prepare_ios.py \
  --min-ios 14.0 \
  --sdk iphoneos \
  --python-stage-dir ios/Stage/python-runtime \
  --catpaw-frameworks-dir ios/Frameworks/catpaw \
  --mpv-xcframeworks-dir ios/Frameworks/mpv

python3 ios/patch_ios_ipa.py \
  ios/DerivedData/Build/Products/Release-iphoneos/MarcoMovieIOS.app \
  --min-ios 14.0 \
  --expected-version 0.8.12 \
  --expected-build 119 \
  --ipa MarcoMovie-0.8.12-ios14-unsigned.ipa
```

## Apple Silicon Mac (M-Series) Installation Compatibility

The unsigned arm64 `.ipa` produced by `ios/patch_ios_ipa.py` is configured for native **"Designed for iPad"** execution on Apple Silicon Macs (M1/M2/M3/M4+):

- `UIDeviceFamily = [1, 2]`, `UIRequiredDeviceCapabilities = ["arm64"]` (zero iPhone-only hardware blockers), `UIRequiresFullScreen = False` (freely resizable Mac window), `UIApplicationSupportsIndirectInputEvents = True` (Mac mouse/trackpad), `LSApplicationCategoryType = public.app-category.entertainment`, and `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD = YES`.
- Ad-hoc sideload entitlements exclude Apple-restricted entitlements (`com.apple.developer.networking.multicast`) so installation succeeds cleanly via **Sideloadly** (Apple Silicon Mac sideloading with Free/Paid Apple ID), **PlayCover** (SIP enabled), **Xcode** (`My Mac (Designed for iPad)`), **AltStore / SideStore**, **LiveContainer**, and **TrollStore**.
- `SystemKeychainStore` automatically falls back to an AES-256-GCM encrypted sandbox vault whenever Keychain returns `-34018` (`errSecMissingEntitlement`), and `OpenGLES` is weak-linked with clean AVPlayer fallback.

## Verification Commands

```bash
# Project generator, IPA verifier & native bridge regression suite
python3 -m unittest discover -s ios -p "test_*.py"

# Cross-platform SwiftPM core tests on macOS (without UIKit or heavy frameworks)
python3 ios/prepare_ios.py --light-simulator
(cd ios && swift test)

# Simulator verification runner (macOS with Xcode Simulator)
python3 ios/run_ios_simulator_verify.py

# Repository guardrails
python3 scripts/check_public_content.py
python3 scripts/sync_readme_versions.py --check
python3 scripts/test_readme_sync.py
```
