"""Serve the TV preview test catalog and its generated media with byte-range support."""
import argparse
import ipaddress
import json
import mimetypes
import re
import socket
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, urlsplit, urlunsplit

EPISODES = [
    (3, "末班渡船", "night", "夜航灯亮起后，最后一班帆船离开码头，驶入灯塔照不到的水域。"),
    (1, "潮线上的灯塔", "harbor", "清晨的观测员来到岸边，跟随扫过浅滩的光束，记录潮位第一次上涨。"),
    (2, "山脊观测站", "ridge", "一座观测台藏在山脊背后。天光变化时，值守员开始新一轮测量。"),
]
SHOWCASE_EPISODES = [
    (4, "海风来信", "wind", "风从海面转向岸上，巡检员在风车下展开记录纸，标下今日的风向。"),
    (5, "桥上的回声", "bridge", "潮声穿过石桥下的拱洞。测量员沿着桥面，寻找昨日留下的水位记号。"),
    (6, "雾中的航标", "buoy", "雾起时，航标随涌浪摇摆。一束灯光为回港的小船标出航道。"),
]


HLS_FILES = {"ridge.m3u8", "ridge.vtt", "ridge-sprite.jpg"} | {f"ridge-{i:02d}.ts" for i in range(16)}


def series(base, films=EPISODES, plain_hls=False):
    episodes = []
    for number, name, key, summary in films:
        episodes.append(dict(name=f"第{number}集", title=name, season_number=1, episode_number=number,
                             overview=summary, url=f"{base}/{key}.mp4", still_url=f"{base}/{key}.jpg",
                             preview_clip_url=f"{base}/{key}-clip.mp4"))
    ridge = episodes[2]
    ridge["url"] = f"{base}/ridge.m3u8"
    if plain_hls:
        ridge.pop("still_url")
        ridge.pop("preview_clip_url")
    else:
        ridge["previewVtt"] = f"{base}/ridge.vtt"
    episodes.append(dict(name="特别篇", url=f"{base}/harbor.mp4?edition=special"))
    return dict(vod_id="field-notes-1", vod_name="海岸观测手记", vod_year="2026",
                vod_pic=f"{base}/harbor.jpg", vod_remarks="原创动态测试片",
                vod_content="沿海岸、山脊和夜航线的观察。每集影片画面左上角有时间码，可用来核对遥控预览。",
                vod_play_list=[dict(name="观测站", urls=episodes)])


def still_fallback_series(base):
    """The regular and showcase catalogs keep their own episode art unchanged."""
    show = series(base)
    episodes = show["vod_play_list"][0]["urls"]
    for ep in episodes:
        ep.pop("preview_clip_url", None)
        ep.pop("previewVtt", None)
    # Three distinct source identities: a dedicated JPEG, an anthology's first preview
    # frame, and an actual MP4 which can supply a single decoded frame.
    episodes[0].update(still_url=f"{base}/night.jpg", preview_frames=[f"{base}/harbor.jpg"])
    episodes[1].pop("still_url")
    episodes[1].update(preview_frames=[f"{base}/harbor.jpg", f"{base}/ridge.jpg"],
                       frame_interval_ms=400)
    episodes[2].pop("still_url")
    episodes[2]["url"] = f"{base}/ridge.mp4"
    episodes[3]["url"] = f"{base}/unresolved-page"
    show["vod_remarks"] = "单张集图验证"
    return show


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--media", type=Path, default=Path(__file__).resolve().parent / "media")
    parser.add_argument("--bind", default="127.0.0.1")
    parser.add_argument("--port", type=int, default=18764)
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--showcase", action="store_true", help="Include three additional films for the four-column TV catalog.")
    modes.add_argument("--still-fallback", action="store_true", help="Separate still, first-frame and direct-MP4 fallback catalog.")
    modes.add_argument("--plain-hls", action="store_true", help="Episode 2 has only a public HLS VOD, without a still, clip or WebVTT track.")
    args = parser.parse_args()
    films = EPISODES + SHOWCASE_EPISODES if args.showcase else EPISODES
    files = HLS_FILES | {key + suffix for _, _, key, _ in films for suffix in (".mp4", ".jpg", "-clip.mp4")}
    if not all((args.media / f).is_file() for f in files):
        parser.error("Missing demo media for the selected catalog.")

    class Handler(BaseHTTPRequestHandler):
        def do_HEAD(self):
            self.respond(False)

        def do_GET(self):
            self.respond(True)

        def respond(self, body):
            endpoint = urlsplit(self.path)
            name = endpoint.path.lstrip("/")
            host = self.headers.get("Host", "")
            if not re.fullmatch(r"(?:[0-9.]+|localhost)(?::[0-9]{1,5})?", host):
                self.send_error(400)
                return
            base = "http://" + host
            if name in ("config.json", "api"):
                query = parse_qs(endpoint.query)
                if name == "config.json":
                    payload = {"sites": [dict(key="tv-preview-sample", name="海岸观测站", type=4,
                                              api=base+"/api", searchable=1, quickSearch=0, filterable=0)]}
                elif "play" in query:
                    payload = dict(parse=0, url=query["play"][0])
                else:
                    show = still_fallback_series(base) if args.still_fallback else series(base, films, args.plain_hls)
                    payload = {"class": [{"type_id":"demo","type_name":"观测手记"}],
                               "list": [show], "page":1, "pagecount":1, "total":1}
                data = json.dumps(payload, ensure_ascii=False).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type","application/json; charset=utf-8")
                self.send_header("Content-Length",str(len(data)))
                self.end_headers()
                if body:
                    self.wfile.write(data)
                return
            if name not in files:
                self.send_error(404)
                return
            path = args.media / name
            size = path.stat().st_size
            start, end, status = 0, size-1, 200
            header = self.headers.get("Range")
            if header:
                match = re.fullmatch(r"bytes=(\d+)-(\d*)",header)
                if match:
                    start = int(match[1])
                    end = min(size-1,int(match[2]) if match[2] else size-1)
                if not match or start > end:
                    self.send_response(416)
                    self.send_header("Content-Range",f"bytes */{size}")
                    self.end_headers()
                    return
                status = 206
            self.send_response(status)
            self.send_header("Content-Type",{"m3u8": "application/vnd.apple.mpegurl", "ts": "video/mp2t", "vtt": "text/vtt"}.get(name.rsplit(".", 1)[-1]) or mimetypes.guess_type(name)[0] or "application/octet-stream")
            self.send_header("Accept-Ranges","bytes")
            self.send_header("ETag",f'"{size}-{path.stat().st_mtime_ns}"')
            if status == 206:
                self.send_header("Content-Range",f"bytes {start}-{end}/{size}")
            self.send_header("Content-Length",str(end-start+1))
            self.end_headers()
            if body:
                try:
                    with path.open("rb") as stream:
                        stream.seek(start)
                        remaining=end-start+1
                        while remaining:
                            data=stream.read(min(65536,remaining))
                            if not data:
                                break
                            self.wfile.write(data)
                            remaining-=len(data)
                except (BrokenPipeError, ConnectionResetError, ConnectionAbortedError):
                    pass

    addresses = [args.bind]
    if args.bind == "0.0.0.0":
        addresses = sorted({x[4][0] for x in socket.getaddrinfo(socket.gethostname(),None,socket.AF_INET)
                            if not ipaddress.ip_address(x[4][0]).is_loopback})
    for addr in addresses:
        print(urlunsplit(("http", f"{addr}:{args.port}", "/config.json", "", "")), flush=True)
    ThreadingHTTPServer((args.bind,args.port),Handler).serve_forever()


if __name__ == "__main__":
    main()
