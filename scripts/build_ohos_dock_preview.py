#!/usr/bin/env python3
"""Build an isolated ArkUI preview containing the production native Dock."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[1]
PRODUCTION = ROOT / "flutter" / "ohos"
MODULE = Path("entry/src/main")
COMPONENT_FILES = (
    "OhosNativeDock.ets", "OhosNativeDockModel.ts", "OhosImmersiveMaterial.ets",
)


def write_json(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def copy(source, dest):
    dest.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(source, dest)


def build(workspace, tools, component_snapshots=False, plain=False):
    marker = workspace / ".marco-arkui-preview"
    if workspace.exists() and any(workspace.iterdir()) and not marker.is_file():
        raise SystemExit(f"Choose an empty preview workspace: {workspace}")
    workspace.mkdir(parents=True, exist_ok=True)
    marker.touch()
    for relative in ("hvigorfile.ts", "entry/hvigorfile.ts", "build-profile.json5", "hvigor/hvigor-config.json5"):
        copy(PRODUCTION / relative, workspace / relative)
    for name, directory in [("marcopreview", workspace), ("entry", workspace / "entry")]:
        write_json(directory / "oh-package.json5", {
            "modelVersion": "5.0.0", "name": name, "version": "1.0.0", "dependencies": {},
        })
    write_json(workspace / "entry/build-profile.json5", {"apiType": "stageMode", "targets": [{"name": "default"}]})
    write_json(workspace / "AppScope/app.json5", {"app": {
        "bundleName": "com.pilipala.marcomovie.preview", "vendor": "Pilipala",
        "versionCode": 1, "versionName": "1.0.0", "icon": "$media:icon", "label": "$string:app_name",
    }})
    write_json(workspace / "AppScope/resources/base/element/string.json", {
        "string": [{"name": "app_name", "value": "Marco Movie Dock Preview"}],
    })
    copy(ROOT / "docs/images/app-icon-512.png", workspace / "AppScope/resources/base/media/icon.png")
    production_module = json.loads((PRODUCTION / MODULE / "module.json5").read_text(encoding="utf-8"))["module"]
    module = workspace / MODULE
    write_json(module / "module.json5", {"module": {
        "name": "entry", "type": "entry", "deviceTypes": ["phone", "tablet"],
        "deliveryWithInstall": True, "installationFree": False, "pages": "$profile:main_pages",
        "metadata": production_module["metadata"], "mainElement": "EntryAbility",
        "abilities": [{
            "name": "EntryAbility", "srcEntry": "./ets/entryability/EntryAbility.ets",
            "exported": True, "icon": "$media:icon", "label": "$string:app_name",
            "startWindowIcon": "$media:icon", "startWindowBackground": "$color:start_background",
            "skills": [{"entities": ["entity.system.home"], "actions": ["action.system.home"]}],
        }],
    }})
    write_json(module / "resources/base/element/color.json", {
        "color": [{"name": "start_background", "value": "#15171B"}],
    })
    write_json(module / "resources/base/profile/main_pages.json", {"src": ["pages/Index"]})
    art = ROOT / "flutter/test/fixtures/harmony_art/apple-tv"
    for filename in ("film-a-backdrop.png", "film-a-clearlogo.png"):
        copy(art / filename, module / "resources/rawfile" / filename)
    fixture = ROOT / "scripts/fixtures/harmony_dock_preview"
    copy(fixture / "Index.ets", module / "ets/pages/Index.ets")
    copy(fixture / "DockSnapshot.ets", module / "ets/DockSnapshot.ets")
    (module / "ets/PreviewMode.ets").write_text(
        f"export const componentSnapshots: boolean = {json.dumps(component_snapshots)};\n"
        f"export const plainBackground: boolean = {json.dumps(plain)};\n",
        encoding="utf-8",
    )
    copy(fixture / "EntryAbility.ets", module / "ets/entryability/EntryAbility.ets")
    for filename in COMPONENT_FILES:
        copy(PRODUCTION / MODULE / "ets/plugins" / filename, module / "ets/plugins" / filename)
    hvigor = tools / "bin/hvigorw"
    node_home = tools / "tool/node"
    if not hvigor.is_file():
        # DevEco Studio for macOS keeps these tools under its Contents tree.
        hvigor = tools / "tools/hvigor/bin/hvigorw"
        node_home = tools / "tools/node"
    if not hvigor.is_file():
        raise SystemExit(f"Missing bundled hvigor under {tools}")
    host_env = dict(os.environ)
    host_env.setdefault("DEVECO_SDK_HOME", str(tools / "sdk"))
    host_env.setdefault("DEVECO_NODE_HOME", str(node_home))
    host_env["PATH"] = str(Path(host_env["DEVECO_NODE_HOME"]) / "bin") + os.pathsep + host_env["PATH"]
    subprocess.run([
        str(hvigor), "--mode", "module", "-p", "module=entry@default",
        "-p", "product=default", "--no-daemon", "assembleHap",
    ], cwd=workspace, env=host_env, check=True)
    intermediates = workspace / "entry/build/default/intermediates"
    print(json.dumps({
        "abcDirectory": str(intermediates / "loader_out/default/ets"),
        "resources": str(intermediates / "res/default"),
        "loader": str(intermediates / "loader/default/loader.json"),
        "page": "pages/Index",
    }, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--workspace", type=Path, required=True, help="A separate temporary project directory")
    parser.add_argument("--tools", type=Path, required=True, help="HarmonyOS API 26 command-line-tools root or DevEco-Studio.app/Contents")
    parser.add_argument("--component-snapshots", action="store_true",
                        help="Emit ArkUI componentSnapshot PixelMaps as SDK-packed PNG chunks in console logs")
    parser.add_argument("--plain", action="store_true",
                        help="Use a solid preview background and skip the film Image components")
    args = parser.parse_args()
    build(args.workspace.resolve(), args.tools.resolve(), args.component_snapshots, args.plain)
