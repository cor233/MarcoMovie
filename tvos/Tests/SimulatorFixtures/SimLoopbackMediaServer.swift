// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import Network
import UIKit

struct ShowcaseFilm: Decodable {
    let id: String
    let title: String
    let year: String
    let summary: String
}

final class SimLoopbackMediaServer: @unchecked Sendable {
    private let lock = NSLock()
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "marco.sim.media.server")
    private(set) var port: UInt16 = 0
    private var posterHits: [String: Int] = [:]
    private var playbackPaths = Set<String>()
    private var failMediaRequests = false
    private var posterBytesByPath: [String: Data] = [:]

    private struct PosterRoute {
        var requiredHeaders: [String: String]
        var redirect: String?
        var lastRequestHeaders: [String: String]?
    }
    private var posterRoutes: [String: PosterRoute] = [:]

    func configurePoster(_ path: String, requiredHeaders: [String: String] = [:], redirect: String? = nil) {
        lock.lock()
        defer { lock.unlock() }
        posterRoutes[path] = PosterRoute(requiredHeaders: requiredHeaders, redirect: redirect)
    }

    private func isPosterRoute(_ path: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return path.hasPrefix("/poster/") || posterRoutes[path] != nil
    }

    func receivedPosterHeaders(at path: String) -> [String: String]? {
        lock.lock()
        defer { lock.unlock() }
        return posterRoutes[path]?.lastRequestHeaders
    }

    // Only the remote UI test bundle contains playable samples.
    var mediaDirectory: URL?
    var showcaseFilms: [ShowcaseFilm] = []

    var baseUrl: String { "http://127.0.0.1:\(port)" }

    func setPosterPng(_ data: Data, forPath path: String) {
        lock.lock()
        posterBytesByPath[path] = data
        lock.unlock()
    }

    func resetPosterCounts() {
        lock.lock()
        posterHits.removeAll()
        lock.unlock()
    }

    func posterHitCount(forPath path: String) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return posterHits[path] ?? 0
    }

    func setMediaUnavailable(_ unavailable: Bool) {
        lock.lock()
        failMediaRequests = unavailable
        lock.unlock()
    }

    func requestedPlaybackPaths() -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return playbackPaths
    }

    func start() async throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: 0)
        let listener = try NWListener(using: params)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let resumed = NSLock()
            var done = false
            listener.stateUpdateHandler = { state in
                resumed.lock()
                defer { resumed.unlock() }
                guard !done else { return }
                switch state {
                case .ready:
                    done = true
                    self.port = listener.port?.rawValue ?? 0
                    cont.resume()
                case .failed(let err):
                    done = true
                    cont.resume(throwing: err)
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveRequest(conn: conn, buffer: Data())
    }

    private func receiveRequest(conn: NWConnection, buffer: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, isComplete, _ in
            guard let self else {
                conn.cancel()
                return
            }
            var next = buffer
            if let data { next.append(data) }
            if let headerRange = next.range(of: Data("\r\n\r\n".utf8)) {
                let headerText = String(decoding: next[..<headerRange.lowerBound], as: UTF8.self)
                let requestLine = headerText.components(separatedBy: "\r\n").first ?? ""
                let parts = requestLine.split(separator: " ")
                let rawTarget = parts.count >= 2 ? String(parts[1]) : "/"
                let range = headerText.components(separatedBy: "\r\n")
                    .first { $0.lowercased().hasPrefix("range:") }?
                    .components(separatedBy: ":").last?.trimmingCharacters(in: .whitespaces)
                self.respond(conn: conn, rawTarget: rawTarget, byteRange: range, head: parts.first == "HEAD", headerText: headerText)
                return
            }
            if isComplete {
                conn.cancel()
            } else {
                self.receiveRequest(conn: conn, buffer: next)
            }
        }
    }

    private func respond(conn: NWConnection, rawTarget: String, byteRange: String?, head: Bool, headerText: String) {
        let comps = URLComponents(string: "http://127.0.0.1\(rawTarget)")
        let path = comps?.path ?? rawTarget
        let query = Dictionary(
            uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )

        if path.hasPrefix("/media/ep"), path.hasSuffix(".mp4"), let mediaDirectory {
            lock.lock()
            playbackPaths.insert(path)
            let unavailable = failMediaRequests
            lock.unlock()
            if unavailable {
                sendResponse(conn: conn, status: "404 Not Found", contentType: "text/plain", body: Data())
                return
            }
            let fallback = path.hasSuffix("_b.mp4") ? "timecode-b.mp4" : "timecode.mp4"
            let movie = mediaDirectory.appendingPathComponent((path as NSString).lastPathComponent)
            let sample = FileManager.default.fileExists(atPath: movie.path) ? movie : mediaDirectory.appendingPathComponent(fallback)
            if let data = try? Data(contentsOf: sample) {
                var range = 0..<data.count
                if let byteRange, byteRange.hasPrefix("bytes=") {
                    let bounds = byteRange.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
                    if bounds.count == 2, let start = Int(bounds[0]), range.contains(start) {
                        let end = Int(bounds[1]) ?? (data.count - 1)
                        range = start..<max(start, min(data.count - 1, end) + 1)
                    }
                }
                let partial = byteRange != nil && !range.isEmpty
                let rangeHeader = partial ? "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(data.count)\r\n" : ""
                let status = partial ? "206 Partial Content" : "200 OK"
                let header = "HTTP/1.1 \(status)\r\nContent-Type: video/mp4\r\nAccept-Ranges: bytes\r\n\(rangeHeader)Content-Length: \(range.count)\r\nConnection: close\r\n\r\n"
                var payload = Data(header.utf8)
                if !head { payload.append(data.subdata(in: range)) }
                conn.send(content: payload, completion: .contentProcessed { _ in conn.cancel() })
                return
            }
        }
        if isPosterRoute(path) {
            lock.lock()
            posterHits[path, default: 0] += 1
            let png = posterBytesByPath[path] ?? Data()
            let route = posterRoutes[path]
            var headers: [String: String] = [:]
            if route != nil {
                for line in headerText.components(separatedBy: "\r\n").dropFirst() {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    let name = line[..<colon].lowercased()
                    headers[name] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
                posterRoutes[path]?.lastRequestHeaders = headers
            }
            lock.unlock()
            if let route, !route.requiredHeaders.allSatisfy({ headers[$0.key.lowercased()] == $0.value }) {
                sendResponse(conn: conn, status: "403 Forbidden", contentType: "text/plain", body: Data())
                return
            }
            if let target = route?.redirect {
                let response = "HTTP/1.1 302 Found\r\nLocation: \(target)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(response.utf8), completion: .contentProcessed { _ in conn.cancel() })
                return
            }
            sendResponse(conn: conn, status: "200 OK", contentType: path.hasSuffix(".jpg") ? "image/jpeg" : "image/png", body: png)
            return
        }

        if path == "/sub/showcase.json" {
            sendJson(conn: conn, object: ["sites": [["key": "showcase", "name": "开放电影",
                                                       "type": 1, "api": baseUrl + "/api/showcase"]]])
            return
        }
        if path == "/api/showcase" {
            let id = query["ids"] ?? ""
            let rows: [[String: Any]] = showcaseFilms.filter { id.isEmpty || $0.id == id }.map { film in
                let art = baseUrl + "/poster/" + film.id
                return ["vod_id": film.id, "vod_name": film.title, "vod_year": film.year, "vod_content": film.summary,
                        "vod_pic": art + "-poster.jpg", "vod_backdrop": art + "-backdrop.png",
                        "vod_clearlogo": art + "-clearlogo.png", "vod_play_from": "样片线路",
                        "vod_play_url": "正片$" + baseUrl + "/media/ep-" + film.id + ".mp4"]
            }
            sendJson(conn: conn, object: ["code": 1, "page": 1, "pagecount": 1,
                                          "class": [["type_id": "1", "type_name": "动画电影"]], "list": rows])
            return
        }
        if path == "/sub/public.json" {
            let cfg: [String: Any] = [
                "sites": [
                    [
                        "key": "pub_cms",
                        "name": "公开影院源",
                        "type": 1,
                        "api": "\(baseUrl)/api/public",
                    ],
                ],
                "lives": [
                    [
                        "name": "公开直播",
                        "type": 0,
                        "url": "\(baseUrl)/live/public.m3u",
                    ],
                ],
            ]
            sendJson(conn: conn, object: cfg)
            return
        }

        if path == "/sub/private.json" {
            let cfg: [String: Any] = [
                "sites": [
                    [
                        "key": "priv_cms",
                        "name": "私密影院源",
                        "type": 1,
                        "api": "\(baseUrl)/api/private",
                    ],
                ],
                "lives": [
                    [
                        "name": "私密直播",
                        "type": 0,
                        "url": "\(baseUrl)/live/private.m3u",
                    ],
                ],
            ]
            sendJson(conn: conn, object: cfg)
            return
        }

        if path == "/live/public.m3u" {
            let m3u = """
            #EXTM3U
            #EXTINF:-1 group-title="公开频道",公开新闻台
            \(baseUrl)/media/public_live.m3u8
            """
            sendResponse(conn: conn, status: "200 OK", contentType: "text/plain; charset=utf-8", body: Data(m3u.utf8))
            return
        }

        if path == "/live/private.m3u" {
            let m3u = """
            #EXTM3U
            #EXTINF:-1 group-title="私密频道",秘密频道
            \(baseUrl)/media/private_live.m3u8
            """
            sendResponse(conn: conn, status: "200 OK", contentType: "text/plain; charset=utf-8", body: Data(m3u.utf8))
            return
        }

        if path == "/api/public" {
            let ac = query["ac"] ?? ""
            let lines = ["", "_b"].map { suffix in
                (1...12).map { "第\($0)集$\(baseUrl)/media/ep\($0)\(suffix).mp4" }.joined(separator: "#")
            }.joined(separator: "$$$")
            if ac == "detail" && !(query["ids"] ?? "").isEmpty {
                let vod: [String: Any] = [
                    "vod_id": "101",
                    "vod_name": "星际漫游记",
                    "vod_pic": "\(baseUrl)/poster/public_1.png",
                    "vod_remarks": "更新至第12集",
                    "vod_backdrop": "\(baseUrl)/poster/scene.png",
                    "vod_clearlogo": "\(baseUrl)/poster/title.png",
                    "vod_year": "2026",
                    "vod_area": "科幻",
                    "vod_content": "用于 tvOS 模拟器端到端回归验证的本地合成影片条目。",
                    "vod_play_from": "极速主线$$$备用线路",
                    "vod_play_url": lines,
                ]
                sendJson(conn: conn, object: ["code": 1, "list": [vod]])
            } else {
                let list: [[String: Any]] = [
                    [
                        "vod_id": "101",
                        "vod_name": "星际漫游记",
                        "vod_pic": "\(baseUrl)/poster/public_1.png",
                        "vod_remarks": "更新至第12集",
                        "vod_backdrop": "\(baseUrl)/poster/scene.png",
                        "vod_clearlogo": "\(baseUrl)/poster/title.png",
                    ],
                    [
                        "vod_id": "102",
                        "vod_name": "深海观测站",
                        "vod_pic": "\(baseUrl)/poster/public_2.png",
                        "vod_remarks": "HD 4K",
                    ],
                    [
                        "vod_id": "103",
                        "vod_name": "极光列车",
                        "vod_pic": "\(baseUrl)/poster/public_3.png",
                        "vod_remarks": "全8集",
                    ],
                ]
                sendJson(
                    conn: conn,
                    object: [
                        "code": 1,
                        "page": 1,
                        "pagecount": 1,
                        "class": [
                            ["type_id": "1", "type_name": "电影"],
                            ["type_id": "2", "type_name": "剧集"],
                        ],
                        "list": list,
                    ]
                )
            }
            return
        }

        if path == "/api/private" {
            let ac = query["ac"] ?? ""
            let vod: [String: Any] = [
                "vod_id": "99",
                "vod_name": "机密测试片",
                "vod_pic": "\(baseUrl)/poster/secret_99.png",
                "vod_remarks": "全1集",
                "vod_play_from": "私密线路",
                "vod_play_url": "第1集$\(baseUrl)/media/secret.m3u8",
            ]
            if ac == "detail" {
                sendJson(conn: conn, object: ["code": 1, "list": [vod]])
            } else {
                sendJson(
                    conn: conn,
                    object: [
                        "code": 1,
                        "page": 1,
                        "pagecount": 1,
                        "class": [["type_id": "9", "type_name": "私密分类"]],
                        "list": [vod],
                    ]
                )
            }
            return
        }

        sendResponse(conn: conn, status: "404 Not Found", contentType: "text/plain", body: Data("not found".utf8))
    }

    private func sendJson(conn: NWConnection, object: Any) {
        let body = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        sendResponse(conn: conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: body)
    }

    private func sendResponse(conn: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }
}

// All art is drawn for this fixture. The wordmark exercises the movie's own transparent
// ClearLogo; the backdrop has no burned-in title or application branding.
extension SimLoopbackMediaServer {
    @MainActor func installMovieArtwork() {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let scene = UIGraphicsImageRenderer(size: CGSize(width: 1920, height: 1080), format: format).pngData { c in
            let ctx = c.cgContext
            let colors = [UIColor(red: 0.02, green: 0.05, blue: 0.11, alpha: 1).cgColor,
                          UIColor(red: 0.11, green: 0.28, blue: 0.41, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: nil)!
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 0), end: CGPoint(x: 1470, y: 1080), options: [.drawsAfterEndLocation])
            for i in 1...250 {
                let x = (i * 631 + i * i * 11) % 1920
                let y = (i * 547 + i * i * 3) % 900
                ctx.setFillColor(UIColor.white.withAlphaComponent(0.3 + CGFloat(i % 6) / 10).cgColor)
                ctx.fillEllipse(in: CGRect(x: x, y: y, width: 2 + i % 3, height: 2 + i % 3))
            }
            ctx.saveGState()
            ctx.addEllipse(in: CGRect(x: 1070, y: 95, width: 690, height: 690))
            ctx.clip()
            let planet = [UIColor(red: 0.98, green: 0.79, blue: 0.51, alpha: 1).cgColor,
                          UIColor(red: 0.67, green: 0.32, blue: 0.23, alpha: 1).cgColor,
                          UIColor(red: 0.07, green: 0.12, blue: 0.19, alpha: 1).cgColor] as CFArray
            ctx.drawRadialGradient(CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: planet, locations: nil)!,
                                   startCenter: CGPoint(x: 1200, y: 190), startRadius: 15,
                                   endCenter: CGPoint(x: 1070, y: 50), endRadius: 765, options: [.drawsAfterEndLocation])
            ctx.restoreGState()
            for layer in 0..<3 {
                let ridge = UIBezierPath()
                ridge.move(to: CGPoint(x: 0, y: 1080))
                for i in 0...80 {
                    let x = CGFloat(i * 24)
                    let y = CGFloat(800 + layer * 75) + CGFloat(30 + 10 * layer) * sin(x / 125 + CGFloat(layer)) + 19 * cos(x / 56)
                    ridge.addLine(to: CGPoint(x: x, y: y))
                }
                ridge.addLine(to: CGPoint(x: 1920, y: 1080))
                ridge.close()
                UIColor(white: 0.14 - 0.045 * CGFloat(layer), alpha: 1).setFill()
                ridge.fill()
            }
        }
        let logo = UIGraphicsImageRenderer(size: CGSize(width: 790, height: 160), format: format).pngData { _ in
            ("星际漫游记" as NSString).draw(at: CGPoint(x: 8, y: 0), withAttributes: [
                .font: UIFont(name: "SongtiSC-Black", size: 122) ?? UIFont.boldSystemFont(ofSize: 122),
                .kern: 8,
                .foregroundColor: UIColor(red: 1, green: 0.93, blue: 0.78, alpha: 1),
            ])
        }
        setPosterPng(scene, forPath: "/poster/scene.png")
        setPosterPng(logo, forPath: "/poster/title.png")
        // Each movie has a distinct portrait poster in both hosted and remote tests.
        let poster = UIGraphicsImageRenderer(size: CGSize(width: 320, height: 480), format: format).pngData { _ in
            UIImage(data: scene)?.draw(in: CGRect(x: -470, y: 0, width: 854, height: 480))
            ("星际漫游记" as NSString).draw(at: CGPoint(x: 24, y: 390), withAttributes: [
                .font: UIFont.boldSystemFont(ofSize: 40), .foregroundColor: UIColor.white,
            ])
        }
        setPosterPng(poster, forPath: "/poster/public_1.png")
        setPosterPng(makePosterPng(top: UIColor(red: 0.09, green: 0.42, blue: 0.48, alpha: 1),
                                   bottom: UIColor(red: 0.04, green: 0.12, blue: 0.17, alpha: 1),
                                   title: "深海观测站"), forPath: "/poster/public_2.png")
        setPosterPng(makePosterPng(top: UIColor(red: 0.36, green: 0.19, blue: 0.52, alpha: 1),
                                   bottom: UIColor(red: 0.08, green: 0.06, blue: 0.16, alpha: 1),
                                   title: "极光列车"), forPath: "/poster/public_3.png")
    }
}

@MainActor func makePosterPng(top: UIColor, bottom: UIColor, title: String) -> Data {
    let size = CGSize(width: 320, height: 480)
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.pngData { ctx in
        let colors = [top.cgColor, bottom.cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.cgContext.drawLinearGradient(
                grad,
                start: CGPoint(x: 0, y: 0),
                end: CGPoint(x: size.width, y: size.height),
                options: []
            )
        }
        let attrs: [NSAttributedString.Key: Any] = [
            .font: UIFont.boldSystemFont(ofSize: 34),
            .foregroundColor: UIColor.white,
        ]
        let textRect = CGRect(x: 24, y: size.height - 120, width: size.width - 48, height: 96)
        (title as NSString).draw(in: textRect, withAttributes: attrs)
    }
}
