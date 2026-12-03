#!/usr/bin/env python3
"""Capture production Flutter routes with fixed input and a simulated AVPlayer channel."""

import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
TEST = Path("test/harmony_ui_flow_recording_test.dart")
SDK_FACES = ("HMSymbolVF.ttf", "HarmonyOS_Sans.ttf", "HarmonyOS_Sans_SC.ttf")
SCENES = ("all", "artwork", "phone", "materials", "tablet", "tv", "dock", "baseline", "package")


def capture(args, tree, group, scene, device="phone", theme="dark", api=26):
    app = tree / "flutter"
    output = args.out / group
    output.mkdir(parents=True, exist_ok=True)
    env = {
        **os.environ,
        "MARCO_FLOW_DIR": str(output),
        "MARCO_FLOW_SCENE": scene,
        "MARCO_FLOW_DEVICE": device,
        "MARCO_FLOW_THEME": theme,
        "MARCO_FLOW_CHECK_FILTER": "1" if (tree == ROOT and scene == "artwork" and device == "phone") else "0",
        "MARCO_FLOW_API": str(api),
        "MARCO_FLOW_STILLS": "1" if scene == "artwork" else "0",
        "MARCO_UI_CAPTURE_FONT": str(args.cjk_font),
        "MARCO_HARMONY_FONTS": str(args.sdk_fonts),
    }
    if not (app / ".dart_tool/package_config.json").is_file():
        raise SystemExit(f"Prepare the Flutter project and run flutter pub get in {app}")
    if tree == ROOT:
        record(args.flutter, app, TEST, env)
    else:
        # Use the exact same harness against the frozen product imports. Do not
        # change the baseline's tracked test sources, assets or package manifest.
        build = app / "build"
        build.mkdir(exist_ok=True)
        with tempfile.TemporaryDirectory(prefix="harmony-ui-", dir=build) as staging:
            suite = Path(staging) / TEST.name
            original = (ROOT / "flutter" / TEST).read_text(encoding="utf-8")
            suite.write_text(
                original.replace(
                    "'test_storage_helper.dart'", "'../../test/test_storage_helper.dart'"
                ),
                encoding="utf-8",
            )
            record(args.flutter, app, suite, env)


def record(flutter, app, suite, env):
    subprocess.run(
        [flutter, "test", "--no-pub", "--reporter", "expanded", str(suite)],
        cwd=app,
        env=env,
        check=True,
    )


def package_results(root):
    """Package only files referenced by the successful captures' frame logs."""
    endings = {
        "matched-baseline": "end",
        "phone": "end",
        "materials": "captured scroll",
        "tablet": "returned to library",
        "tv": "remote returned home",
        "artwork": "captured full-home",
    }
    if (root / "fold").is_dir():
        endings["fold"] = "captured split-window"
    if (root / "before").is_dir():
        endings["before"] = "captured full-home"
    documents = []
    rows = []
    for group, ending in endings.items():
        reports = sorted((root / group).glob("*.json"))
        if not reports:
            raise SystemExit(f"Missing capture logs in {root / group}")
        for path in reports:
            data = json.loads(path.read_text(encoding="utf-8"))
            valid_endings = {ending}
            if group == "artwork" and path.stem == "phone":
                valid_endings.add("phone filter opened after scrolling")
            if not data["events"] or data["events"][-1]["action"] not in valid_endings:
                raise SystemExit(f"Incomplete capture in {path}")
            files = [path]
            video = path.with_suffix(".mp4")
            if group not in ("artwork", "before"):
                result = subprocess.check_output(
                    [
                        "ffprobe", "-v", "error", "-select_streams", "v:0",
                        "-show_entries", "stream=nb_frames,width,height,r_frame_rate",
                        "-of", "json", str(video),
                    ],
                    text=True,
                )
                stream = json.loads(result)["streams"][0]
                if int(stream["nb_frames"]) != data["frames"] or stream["r_frame_rate"] != "20/1":
                    raise SystemExit(f"Frame count or frame rate mismatch in {video}")
                files.append(video)
            for event in data["events"]:
                action = event["action"]
                if action.startswith("captured "):
                    label = action[len("captured "):]
                    if group in ("artwork", "before") and label == "full-home":
                        label = "home"
                    image = path.parent / f"{path.stem}-{label}.png"
                    files.append(image)
                    if image.with_suffix(".jpg").is_file():
                        files.append(image.with_suffix(".jpg"))
            for file in files:
                if not file.is_file():
                    raise SystemExit(f"Missing evidence file {file}")
                documents.append(file)
            shot_count = len([file for file in files if file.suffix == ".png"])
            size = " × ".join(str(int(v)) for v in data["logicalWindow"])
            duration = f'{data["frames"] / 20:.2f} 秒' if video in files else "仅截图"
            rows.append(f"| {group}/{path.stem} | {size} | {duration} | {shot_count} |")

    if "before" in endings:
        for filename in ("tv-before-after.jpg", "tv-navigation-before-after.jpg"):
            comparison = root / filename
            if not comparison.is_file():
                raise SystemExit(f"Missing TV comparison {comparison}")
            documents.append(comparison)

    revision = subprocess.check_output(
        ["git", "-C", str(ROOT), "rev-parse", "HEAD"], text=True
    ).strip()
    ci_url = os.getenv("MARCO_UI_CI_URL")
    if not ci_url and os.getenv("GITHUB_REPOSITORY") and os.getenv("GITHUB_RUN_ID"):
        ci_url = (
            f"https://github.com/{os.environ['GITHUB_REPOSITORY']}/actions/runs/"
            f"{os.environ['GITHUB_RUN_ID']}"
        )
    ci_link = f" [对应 CI]({ci_url})" if ci_url else ""
    dock_description = ""
    if "fold" in endings:
        dock_description = (
            "fold 记录同一份片库观看历史在合拢、带竖向铰链的展开窗和缩窗中的布局。"
            "铰链通过 Flutter 窗口指标模拟。各触点和胶囊坐标见同目录 JSON。\n\n"
        )
    if "before" in endings:
        dock_description += (
            "智慧屏基线提交为 `649dc13b`。tv-before-after.jpg 左旧右新，"
            "tv-navigation-before-after.jpg 上旧下新，后者按原像素截取顶栏。\n\n"
        )
    report = root / "README.md"
    report.write_text(
        "# HarmonyOS 界面录制与截图\n\n"
        f"基线提交 `6dd83b70`。本包从 `{revision}` 的工作树生成。{ci_link}\n\n"
        "以主机 Flutter 软件渲染器运行生产 MarcoMovieApp。手机、平板和折叠屏录像中的导航来自 Flutter 回退界面。"
        "手机对比使用同一 390 × 844 窗口、深色主题、1.0 文字缩放、12 集离线片单，"
        "初始历史为《大雄兔》第 5 集 02:27。两侧均加载同一套 API 26 Previewer 字体。"
        "AVPlayer 元数据、事件和音轨确认来自本地测试通道；播放器的黑色纹理不含真机视频。\n\n"
        "matched-baseline 为基线，phone 为新版同路径。materials 记录 API 26 深浅色导航和 API 12 对照。"
        "tablet 录制二合一从宽到窄再还原的同片续播；窄窗居中灰边是编码器固定画布。"
        "artwork 提供三种尺寸下《Tears of Steel》的完整首页。tv 使用与 Apple TV 提交 `0c5662f7` 逐字节一致的素材展示遥控切换。"
        "电视焦点在《Tears of Steel》《The Daily Dweebs》《大象之梦》之间移动。最后一部缺合格的高清横图，回退到片名和中性背景。"
        "每份 JSON 包含操作帧号、模拟通道回执和播放请求。素材来源见 ARTWORK.md。\n\n"
        + dock_description
        + "| 记录 | 逻辑像素 | 连续视频 | 关键帧 PNG |\n|---|---|---|---:|\n"
        + "\n".join(rows)
        + "\n\n在仓库中执行 `python scripts/record_harmony_ui.py --help` 查看复现参数。使用 `--only all --baseline-worktree <6dd83b70 基线路径> --dock-baseline-worktree <649dc13b 基线路径> --sdk-fonts <API 26 Previewer 字体目录>` 可重录全套。\n",
        encoding="utf-8",
    )
    archive = root / "HarmonyOS-UI-evidence.zip"
    with zipfile.ZipFile(archive, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=3) as out:
        out.write(report, "README.md")
        out.write(ROOT / "flutter/test/fixtures/harmony_art/README.md", "ARTWORK.md")
        for path in documents:
            out.write(path, path.relative_to(root))
    with zipfile.ZipFile(archive) as result:
        if result.testzip() is not None:
            raise SystemExit(f"Failed integrity check: {archive}")
    print(archive)


def dock_previews(root, artwork_group):
    """Export small JPEGs from the recorded pixels while preserving aspect ratio."""
    for directory in ("before", artwork_group, "fold"):
        for image in sorted((root / directory).glob("*.png")):
            subprocess.run(
                [
                    "ffmpeg", "-loglevel", "error", "-nostdin", "-y", "-i", str(image),
                    "-vf", "scale='min(iw,1280)':'min(ih,900)':force_original_aspect_ratio=decrease",
                    "-frames:v", "1", "-q:v", "3", str(image.with_suffix(".jpg")),
                ],
                check=True,
            )
    television = root / "before" / "tv-home.png"
    if television.is_file():
        comparisons = {
            "tv-before-after.jpg": (
                "[0:v]scale=800:450[old];[1:v]scale=800:450[new];"
                "[old][new]hstack=inputs=2"
            ),
            "tv-navigation-before-after.jpg": (
                "[0:v]crop=1120:136:400:0[old];[1:v]crop=1120:136:400:0[new];"
                "[old][new]vstack=inputs=2"
            ),
        }
        for name, filters in comparisons.items():
            subprocess.run(
                [
                    "ffmpeg", "-loglevel", "error", "-nostdin", "-y",
                    "-i", str(television), "-i", str(root / artwork_group / "tv-home.png"),
                    "-filter_complex", filters, "-frames:v", "1", "-q:v", "3",
                    str(root / name),
                ],
                check=True,
            )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--only", choices=SCENES, default="all")
    parser.add_argument("--flutter", default=shutil.which("flutter") or "flutter")
    parser.add_argument("--out", type=Path, default=ROOT / "dist" / "harmony7-ui")
    parser.add_argument("--baseline-worktree", type=Path, help="Phone playback baseline at 6dd83b70")
    parser.add_argument("--dock-baseline-worktree", type=Path, help="TV navigation baseline at 649dc13b")
    parser.add_argument(
        "--sdk-fonts",
        type=Path,
        default=os.getenv("MARCO_HARMONY_FONTS"),
        help="API 26 Previewer directory containing HMSymbolVF.ttf and HarmonyOS_Sans*.ttf",
    )
    parser.add_argument(
        "--cjk-font",
        type=Path,
        default=os.getenv(
            "MARCO_UI_CAPTURE_FONT", "/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc"
        ),
        help="Shared baseline CJK fallback font",
    )
    args = parser.parse_args()
    args.out = args.out.resolve()
    if args.only == "package":
        package_results(args.out)
        return
    if args.sdk_fonts is None:
        parser.error("Provide --sdk-fonts or set MARCO_HARMONY_FONTS")
    args.sdk_fonts = args.sdk_fonts.resolve()
    args.cjk_font = args.cjk_font.resolve()
    all_fonts = [args.cjk_font, *(args.sdk_fonts / face for face in SDK_FACES)]
    for path in all_fonts:
        if not path.is_file():
            parser.error(f"Missing font {path}")
    if args.only != "artwork" and shutil.which("ffmpeg") is None:
        parser.error("Video capture requires ffmpeg on PATH")
    if args.only == "baseline" and args.baseline_worktree is None:
        parser.error("--baseline-worktree is required for --only baseline")

    artwork_group = "after" if args.only == "dock" else "artwork"
    if args.only in ("all", "dock") and args.dock_baseline_worktree:
        capture(args, args.dock_baseline_worktree.resolve(), "before", "artwork", device="tv")
    if args.only in ("all", "baseline") and args.baseline_worktree is not None:
        capture(args, args.baseline_worktree.resolve(), "matched-baseline", "resume")
    if args.only in ("all", "artwork", "dock"):
        for device in ("phone", "tablet", "tv"):
            capture(args, ROOT, artwork_group, "artwork", device=device)
            picture = args.out / artwork_group / f"{device}-home.png"
            if not picture.is_file():
                raise SystemExit(f"Missing capture: {picture}")
    if args.only in ("all", "dock"):
        capture(args, ROOT, "fold", "fold-dock")
        dock_previews(args.out, artwork_group)
    if args.only in ("all", "phone"):
        capture(args, ROOT, "phone", "resume")
    if args.only in ("all", "materials"):
        for theme, api in [("dark", 26), ("light", 26), ("dark", 12)]:
            capture(args, ROOT, "materials", "navigation", theme=theme, api=api)
    if args.only in ("all", "tablet"):
        capture(args, ROOT, "tablet", "library-resize", device="2in1")
    if args.only in ("all", "tv"):
        capture(args, ROOT, "tv", "remote", device="tv")
    if args.only == "all" and (args.out / "matched-baseline").is_dir():
        package_results(args.out)


if __name__ == "__main__":
    main()
