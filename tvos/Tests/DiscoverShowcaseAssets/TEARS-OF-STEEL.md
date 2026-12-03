# Tears of Steel

*Tears of Steel* (2012), directed by Ian Hubert. © Blender Foundation, Mango Open Movie Project. The official film release uses Creative Commons Attribution 3.0 Unported. The film's Press & Events page distributes the selected still and title as part of its premiere press kit. These fixtures identify the film in the Apple TV demonstration. [Film and license](https://mango.blender.org/about/) · [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/) · [Press & Events](https://mango.blender.org/events/) · [Original press archive](https://download.blender.org/mango/ToS-premiere-presskit.zip)

Archive SHA-256 is `4caa3af6046970d5d33d6c8b2ee2556094e1c96eaf3813d0912c1df3780dd34e`. Both source paths below are relative to the archive's `ToS-premiere-presskit/` directory.

| Fixture | Original press asset | Applied transformation | Original SHA-256 |
| --- | --- | --- | --- |
| `film-a-backdrop.png` | `4k_renders/07_3f.jpg`, 3840 × 1600 | Decode the complete 3840 × 1600 frame to RGB and save every pixel as a lossless PNG. | `8dfd0b6b85f6b3795564196920b4e31bde8db2568f87f8b1e5aeecb3a7466009` |
| `film-a-clearlogo.png` | `TOSlogo.svg`, official white film wordmark | Export the complete vector drawing at 1200 × 203 on a transparent background. | `3d58d4f7a2bde094bb43f9fcc0fd9f78c3050067336ae0e6af7bb515c24132c3` |

To reproduce from the two original files, use Pillow and Inkscape.

```sh
python3 -c 'from PIL import Image; Image.open("07_3f.jpg").convert("RGB").save("film-a-backdrop.png", optimize=True)'
inkscape TOSlogo.svg --export-background-opacity=0 --export-area-drawing --export-width=1200 --export-filename=film-a-clearlogo.png
```
