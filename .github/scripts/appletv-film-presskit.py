"""Collect official Tears of Steel press art for reproducible Apple TV visual checks."""
import hashlib
import io
import json
from pathlib import Path
import re
import sys
import subprocess
import tempfile
import zipfile
from html.parser import HTMLParser
from urllib.parse import urljoin, urlsplit
from urllib.request import Request, urlopen

from PIL import Image, ImageDraw, ImageOps

PRESS = "https://mango.blender.org/events/"
LICENSE = "https://mango.blender.org/about/"
DEST = Path(sys.argv[1])
DEST.mkdir(parents=True, exist_ok=True)


class Links(HTMLParser):
    def __init__(self):
        super().__init__()
        self.urls = []

    def handle_starttag(self, tag, attrs):
        if tag == "a" and (href := dict(attrs).get("href")):
            self.urls.append(urljoin(PRESS, href))


def fetch(url):
    address = urlsplit(url)
    if address.hostname not in {"download.blender.org", "mango.blender.org", "www.blender.org"}:
        raise ValueError(f"Unrecognized press source {address.hostname}")
    return urlopen(Request(address._replace(scheme="https").geturl(),
                           headers={"User-Agent": "MarcoMovie film-art validation"}), timeout=90)


def render(archive, item):
    content = archive.read(item)
    if item.filename.lower().endswith(".svg"):
        # This press SVG places part of STEEL outside its page. Use the drawing bounds.
        with tempfile.TemporaryDirectory() as folder:
            svg, png = Path(folder) / "title.svg", Path(folder) / "title.png"
            svg.write_bytes(content)
            subprocess.run(["inkscape", str(svg), "--export-background-opacity=0", "--export-area-drawing",
                            "--export-width=1600", f"--export-filename={png}"], check=True, timeout=60)
            content = png.read_bytes()
    with Image.open(io.BytesIO(content)) as source:
        return ImageOps.exif_transpose(source).convert("RGBA")


def contact_sheet(entries):
    width, height = 290, 190
    sheet = Image.new("RGB", (width * 3, height * ((len(entries) + 2) // 3)), "#202020")
    draw = ImageDraw.Draw(sheet)
    for index, item in enumerate(entries):
        with Image.open(DEST / item["file"]) as source:
            image = source.convert("RGBA")
            image.thumbnail((width - 8, height - 28))
            x, y = index % 3 * width, index // 3 * height
            sheet.paste(image, (x + 4, y + 4), image)
            draw.text((x + 4, y + height - 20), item["file"], fill="white")
    sheet.save(DEST / "contact.jpg", quality=89)


def collect():
    import shutil
    with fetch(PRESS) as response:
        page = response.read().decode("utf-8", "replace")
    links = Links()
    links.feed(page)
    archives = [url for url in links.urls if urlsplit(url).path.lower().endswith(".zip")
                and "press" in urlsplit(url).path.lower()]
    if not archives:
        raise ValueError(f"No press archive in {PRESS}: {links.urls}")
    archive_url = archives[0]
    print("Official archive", archive_url, flush=True)
    evidence = {"film": "Tears of Steel", "credit": "Blender Foundation | mango.blender.org",
                "press": PRESS, "license": LICENSE, "archive": archive_url, "images": []}
    originals = DEST / "originals"
    originals.mkdir(exist_ok=True)
    with tempfile.TemporaryFile() as stream:
        with fetch(archive_url) as response:
            shutil.copyfileobj(response, stream)
        stream.seek(0)
        evidence["archiveSha256"] = hashlib.file_digest(stream, "sha256").hexdigest()
        with zipfile.ZipFile(stream) as archive:
            (DEST / "archive-list.txt").write_text("\n".join(archive.namelist()))
            for item in archive.infolist():
                name = Path(item.filename)
                if item.filename in {"ToS-premiere-presskit/4k_renders/07_3f.jpg",
                                     "ToS-premiere-presskit/TOSlogo.svg"}:
                    (originals / name.name).write_bytes(archive.read(item))
                if (item.is_dir() or name.name.startswith(".") or "__MACOSX" in name.parts
                        or item.file_size > 250_000_000 or
                        name.suffix.lower() not in {".png", ".jpg", ".jpeg", ".tif", ".tiff", ".tga", ".psd", ".svg"}):
                    continue
                try:
                    image = render(archive, item)
                except Exception as error:
                    print("Skipped", name.name, error)
                    continue
                original = image.size
                named_title = bool(re.search(r"title|logo", item.filename, re.I))
                title = named_title and not re.search(r"blender|mango[-_]logo|creative[-_]commons", name.name, re.I)
                if not title and (image.width < 1280 or image.width <= image.height):
                    continue
                path = f"{len(evidence['images']):02}-" + re.sub(r"[^a-zA-Z0-9_-]", "-", name.stem)[:60]
                alpha = image.getchannel("A")
                info = {"member": item.filename, "sourceSize": original, "alphaExtrema": alpha.getextrema()}
                if title:
                    if alpha.getextrema()[0] == 0 and alpha.getbbox():
                        image = image.crop(alpha.getbbox())
                    image.thumbnail((1600, 750), Image.Resampling.LANCZOS)
                    path += ".png"
                    image.save(DEST / path)
                else:
                    image.thumbnail((4096, 2304), Image.Resampling.LANCZOS)
                    path += ".jpg"
                    image.convert("RGB").save(DEST / path, quality=90, optimize=True)
                info.update(file=path, outputSize=image.size)
                print(info)
                evidence["images"].append(info)
    (DEST / "source.json").write_text(json.dumps(evidence, indent=2))
    if evidence["images"]:
        contact_sheet(evidence["images"])
    else:
        raise ValueError("No usable film art in official archive")


if __name__ == "__main__":
    collect()
