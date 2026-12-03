# Apple TV 验收画面的影片署名

本目录为模拟器验收提供两部真实影片的画面、片名和样片出处。分发验收截图或录屏时，请一并提供本说明。

## Tears of Steel（2012）

**Tears of Steel (CC) Blender Foundation | mango.blender.org**。导演 Ian Hubert。影片和从影片截取的画面按 Creative Commons Attribution 3.0 Unported 发布。剧照与用于识别本片的原版白色片名取自 Blender Foundation 的首映媒体包。[官方首映素材](https://mango.blender.org/events/) · [影片授权说明](https://mango.blender.org/about/) · [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/)

- 官方首映媒体包 SHA-256 为 `4caa3af6046970d5d33d6c8b2ee2556094e1c96eaf3813d0912c1df3780dd34e`。[下载原始素材包](https://download.blender.org/mango/ToS-premiere-presskit.zip)
- `film-a-backdrop.png` 取自媒体包内的 `4k_renders/07_3f.jpg`。将完整的 3840 × 1600 无字宽银幕剧照逐像素保存为 PNG，保留原片构图。源文件 SHA-256 为 `8dfd0b6b85f6b3795564196920b4e31bde8db2568f87f8b1e5aeecb3a7466009`。
- `film-a-clearlogo.png` 取自 `TOSlogo.svg`，按图形范围以透明背景输出为 1200 × 203，保留原字形、颜色与比例。源文件 SHA-256 为 `3d58d4f7a2bde094bb43f9fcc0fd9f78c3050067336ae0e6af7bb515c24132c3`。

## The Daily Dweebs（2017）

**The Daily Dweebs (CC) Blender Foundation | studio.blender.org**。导演 Hjalti Hjálmarsson，美术指导 Andy Goralczyk。源影片按 Creative Commons Attribution 4.0 International 发布。原版发布于 2017 年 10 月，角色为宠物狗 Dixey。[官方影片页](https://studio.blender.org/projects/dailydweebs/) · [源影片署名与授权](https://github.com/rightonhana/blender-studios-hls/blob/f04f5f4df52914b3fef2ec91b1228d971c7d9bea/the-daily-dweebs/README.md) · [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)

- `film-b-backdrop.png` 来自狗与母鸡在后院相遇的镜头。取 24 fps 分片 `segment004.ts` 的第 160 帧（从零计），将 7680 × 4320 原帧等比缩至 3840 × 2160。验收播放的三秒节选也来自这一分片。原分片 SHA-256 为 `3906af52a07a4549989c6bbea6a65a39ec9e7528f71b2693c65141932be93e30`。[固定版本的画面与样片](https://github.com/rightonhana/blender-studios-hls/blob/f04f5f4df52914b3fef2ec91b1228d971c7d9bea/the-daily-dweebs/segment004.ts)
- `film-b-clearlogo.png` 取自片头分片第 66 帧。使用第 0 帧的空背景分离字标，去除独立的浮尘并裁去透明边缘，保留原片的橙色字、描边、阴影与比例。输出为 1200 × 664 的透明 PNG。源分片 SHA-256 为 `ba3c253ad86f2596e79acc181ab062c7f22fe74761d72e540493821a5013fb26`。[固定版本的原片头](https://github.com/rightonhana/blender-studios-hls/blob/f04f5f4df52914b3fef2ec91b1228d971c7d9bea/the-daily-dweebs/segment000.ts)
