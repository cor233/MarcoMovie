// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

struct MediaLibraryAccount: Codable {
    let id: String
    let base: URL
    let user: String
    let token: String
    let device: String
    let name: String

    var site: CmsSite {
        CmsSite(key: "emby_\(id)", name: name, type: 1, api: "emby://account/\(id)")
    }
}

private final class MediaLibraryRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The credential and server URL live together in this device's Keychain. Cards and history
/// only carry opaque item IDs so a subscription or imported poster cannot select a token destination.
public struct MediaLibraryClient {
    static let key = "media_library_account_v1"
    let keychain: KeychainStoreProtocol
    let session: URLSession
    private let images: ArtworkDownloader
    private static func imageDownloader(_ configuration: URLSessionConfiguration) -> ArtworkDownloader {
        ArtworkDownloader(configuration: configuration, redirect: { MovieArtwork.redirectImage($0, $1, $2) })
    }
    private static let defaultImages = imageDownloader(.ephemeral)
    private static let defaultSession = URLSession(configuration: .ephemeral, delegate: MediaLibraryRedirects(), delegateQueue: nil)

    public init(keychain: KeychainStoreProtocol = SystemKeychainStore(), session: URLSession? = nil) {
        self.keychain = keychain
        self.images = session.map { Self.imageDownloader($0.configuration) } ?? Self.defaultImages
        self.session = session.map { URLSession(configuration: $0.configuration, delegate: MediaLibraryRedirects(), delegateQueue: nil) }
            ?? Self.defaultSession
    }

    func savedAccount() throws -> MediaLibraryAccount? {
        guard let data = try keychain.data(forAccount: Self.key) else { return nil }
        return try JSONDecoder().decode(MediaLibraryAccount.self, from: data)
    }

    public var site: CmsSite? { (try? savedAccount())?.site }

    public func disconnect() throws { try keychain.removeData(forAccount: Self.key) }

    private func account(for site: CmsSite) throws -> MediaLibraryAccount {
        guard let account = try savedAccount(), account.site.key == site.key,
              account.site.api == site.api, site.subscriptionId.isEmpty else {
            throw MarcoError.unsupportedSite("请在设置中登录这个媒体库")
        }
        return account
    }

    private static func isID(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 160 && value.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    public func connect(server: String, username: String, password: String) async throws {
        guard let c = URLComponents(string: server.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["https", "http"].contains(c.scheme?.lowercased() ?? ""), c.host?.isEmpty == false,
              c.user == nil, c.password == nil, c.query == nil, c.fragment == nil, let base = c.url,
              !username.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw MarcoError.invalidFormat("请输入完整服务器地址和用户名")
        }
        let prior = try savedAccount()
        let device = prior?.device ?? UUID().uuidString
        let pending = MediaLibraryAccount(id: "", base: base, user: "", token: "", device: device, name: "")
        let auth = try await json(pending, path: "Users/AuthenticateByName",
                                  body: ["Username": username, "Pw": password])
        guard let user = auth["User"] as? [String: Any], let id = user["Id"] as? String,
              Self.isID(id), let token = auth["AccessToken"] as? String, !token.isEmpty else {
            throw MarcoError.invalidFormat("媒体服务器未返回有效的用户和令牌")
        }
        let accountID = prior.flatMap { $0.base == base && $0.user == id ? $0.id : nil } ?? UUID().uuidString.lowercased()
        let account = MediaLibraryAccount(id: accountID,
                                          base: base, user: id, token: token, device: device,
                                          name: "\(c.host ?? "媒体库") · \(user["Name"] as? String ?? username)")
        try keychain.setData(JSONEncoder().encode(account), forAccount: Self.key)
    }

    private func request(_ account: MediaLibraryAccount, path: String,
                         query: [URLQueryItem] = [], body: [String: Any]? = nil) throws -> URLRequest {
        let endpoint = account.base.appendingPathComponent(path)
        guard var parts = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw MarcoError.invalidFormat("无效的媒体库端点")
        }
        parts.queryItems = query.isEmpty ? nil : query
        guard let url = parts.url else { throw MarcoError.invalidFormat("无效的媒体库查询") }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
        let identity = "MediaBrowser Client=\"Marco Movie\", Device=\"Apple TV\", DeviceId=\"\(account.device)\", Version=\"1.0\""
        let auth = account.token.isEmpty ? identity : "\(identity), Token=\"\(account.token)\""
        req.setValue(auth, forHTTPHeaderField: "Authorization")
        req.setValue(auth, forHTTPHeaderField: "X-Emby-Authorization")
        if !account.token.isEmpty { req.setValue(account.token, forHTTPHeaderField: "X-Emby-Token") }
        if let body = body {
            req.httpMethod = "POST"
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return req
    }

    private func json(_ account: MediaLibraryAccount, path: String, query: [URLQueryItem] = [],
                      body: [String: Any]? = nil) async throws -> [String: Any] {
        let req = try request(account, path: path, query: query, body: body)
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw MarcoError.networkFailure("媒体库 HTTP \(code)，请检查服务器地址及账户权限")
        }
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MarcoError.invalidFormat("媒体库响应格式错误")
        }
        return object
    }

    private func card(_ row: [String: Any], account: MediaLibraryAccount) -> CmsVideo? {
        guard let id = row["Id"] as? String, Self.isID(id), let title = row["Name"] as? String else { return nil }
        func image(_ kind: String, tag: String?) -> String? {
            guard let tag = tag, !tag.isEmpty else { return nil }
            var url = URLComponents()
            url.scheme = "mmemby-image"
            url.host = account.id
            url.path = "/\(id)/\(kind)"
            url.queryItems = [URLQueryItem(name: "tag", value: tag)]
            return url.string
        }
        let tags = row["ImageTags"] as? [String: String] ?? [:]
        var video = CmsVideo(id: id, title: title, poster: image("Primary", tag: tags["Primary"]) ?? "",
                             year: (row["ProductionYear"] as? Int).map { String($0) } ?? "",
                             description: row["Overview"] as? String ?? "")
        video.backdrop = image("Backdrop", tag: (row["BackdropImageTags"] as? [String])?.first)
        video.clearLogo = image("Logo", tag: tags["Logo"])
        return video
    }

    public static func imageData(for url: URL) async throws -> Data {
        try await MediaLibraryClient().readImage(url)
    }

    func readImage(_ url: URL) async throws -> Data {
        let parts = url.path.split(separator: "/").map(String.init)
        guard url.scheme == "mmemby-image", let account = try savedAccount(),
              url.host == account.id, parts.count == 2, Self.isID(parts[0]),
              ["Primary", "Backdrop", "Logo"].contains(parts[1]) else {
            throw MarcoError.invalidFormat("媒体库图片无效")
        }
        let kind = parts[1]
        let tag = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "tag" }
        let imageRequest = try request(account, path: "Items/\(parts[0])/Images/\(kind)" + (kind == "Backdrop" ? "/0" : ""),
                                 query: [URLQueryItem(name: "maxWidth", value: kind == "Backdrop" ? "3840" : (kind == "Logo" ? "1080" : "780"))] + [tag].compactMap { $0 })
        return try await images.data(for: imageRequest)
    }

    func home(_ site: CmsSite) async throws -> SiteHomePayload {
        let a = try account(for: site)
        let views = try await json(a, path: "Users/\(a.user)/Views")
        let categories = (views["Items"] as? [[String: Any]] ?? []).compactMap { row -> CmsCategory? in
            guard let id = row["Id"] as? String, let name = row["Name"] as? String else { return nil }
            return CmsCategory(id: id, name: name)
        }
        return SiteHomePayload(categories: categories, listing: try await list(site))
    }

    func list(_ site: CmsSite, parent: String = "", keyword: String = "", page: Int = 1) async throws -> CmsListing {
        let a = try account(for: site)
        let page = max(1, page), size = 40
        var params = ["Recursive": "true", "IncludeItemTypes": "Movie,Series,Video", "Fields": "Overview,ProductionYear",
                      "Limit": "\(size)", "StartIndex": "\((page - 1) * size)"]
        if !keyword.isEmpty { params["SearchTerm"] = keyword }
        if !parent.isEmpty { params["ParentId"] = parent }
        let result = try await json(a, path: "Users/\(a.user)/Items", query: params.map { URLQueryItem(name: $0.key, value: $0.value) })
        let rows = result["Items"] as? [[String: Any]] ?? []
        let count = result["TotalRecordCount"] as? Int ?? ((page - 1) * size + rows.count)
        return CmsListing(page: page, pageCount: max(page, (count + size - 1) / size),
                          videos: rows.compactMap { card($0, account: a) })
    }

    func detail(_ site: CmsSite, item: String) async throws -> CmsVideo {
        guard Self.isID(item) else { throw MarcoError.invalidFormat("无效的媒体编号") }
        let a = try account(for: site)
        let row = try await json(a, path: "Users/\(a.user)/Items/\(item)")
        guard var video = card(row, account: a), video.id == item else { throw MarcoError.invalidFormat("媒体编号不匹配") }
        var items = [row]
        if row["Type"] as? String == "Series" {
            items = []
            var seen = Set<String>(), offset = 0
            while true {
                let page = try await json(a, path: "Shows/\(item)/Episodes", query: [
                    .init(name: "UserId", value: a.user), .init(name: "Limit", value: "200"),
                    .init(name: "StartIndex", value: "\(offset)")])
                let batch = page["Items"] as? [[String: Any]] ?? []
                let fresh = batch.filter { ($0["Id"] as? String).map { seen.insert($0).inserted } ?? false }
                items += fresh
                offset += batch.count
                if fresh.isEmpty || offset >= (page["TotalRecordCount"] as? Int ?? (batch.count < 200 ? offset : Int.max)) { break }
            }
        }
        let episodes = items.compactMap { item -> CmsEpisode? in
            guard let id = item["Id"] as? String, Self.isID(id) else { return nil }
            var name = item["Name"] as? String ?? "正片"
            if let season = item["ParentIndexNumber"] as? Int, let index = item["IndexNumber"] as? Int {
                name = "S\(season)E\(index) \(name)"
            }
            return CmsEpisode(name: name, url: "mmemby://play/\(id)")
        }
        video.lines = episodes.isEmpty ? [] : [CmsLine(name: "媒体库", episodes: episodes)]
        return video
    }

    func stream(_ site: CmsSite, episode: CmsEpisode) async throws -> (URL, NetdiskHeaderPolicy) {
        let a = try account(for: site)
        guard let pointer = URL(string: episode.url), pointer.scheme == "mmemby", pointer.host == "play",
              pointer.pathComponents.count == 2, Self.isID(pointer.lastPathComponent) else {
            throw MarcoError.invalidFormat("无效的媒体库选集")
        }
        let id = pointer.lastPathComponent
        let info = try await json(a, path: "Items/\(id)/PlaybackInfo", body: [
            "UserId": a.user, "IsPlayback": true, "AutoOpenLiveStream": false, "EnableTranscoding": true,
            "DeviceProfile": ["Name": "Apple TV", "MaxStreamingBitrate": 80_000_000,
                "DirectPlayProfiles": [["Type": "Video", "Container": "mp4,m4v,mov", "VideoCodec": "h264,hevc", "AudioCodec": "aac,ac3,eac3,mp3,alac"]],
                "TranscodingProfiles": [["Type": "Video", "Container": "ts", "Protocol": "hls", "VideoCodec": "h264", "AudioCodec": "aac", "Context": "Streaming"]]]])
        guard let source = (info["MediaSources"] as? [[String: Any]])?.first,
              let sourceId = source["Id"] as? String, !sourceId.isEmpty, source["RequiresOpening"] as? Bool != true else {
            throw MarcoError.invalidFormat("媒体库未返回可用的播放版本")
        }
        var parts: URLComponents?
        if source["SupportsDirectPlay"] as? Bool == true {
            parts = URLComponents(url: a.base.appendingPathComponent("Videos/\(id)/stream"), resolvingAgainstBaseURL: false)
            parts?.queryItems = [.init(name: "Static", value: "true"), .init(name: "MediaSourceId", value: sourceId),
                                 .init(name: "DeviceId", value: a.device), .init(name: "PlaySessionId", value: info["PlaySessionId"] as? String)]
        } else if let path = source["TranscodingUrl"] as? String,
                  let url = URL(string: path, relativeTo: a.base.appendingPathComponent(""))?.absoluteURL {
            parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.queryItems?.removeAll { ["api_key", "x-emby-token", "access_token"].contains($0.name.lowercased()) }
        }
        let policy = NetdiskHeaderPolicy(originUrl: a.base, baseHeaders: ["X-Emby-Token": a.token],
                                         allowHTTPOriginCredentials: a.base.scheme?.lowercased() == "http")
        guard let url = parts?.url, policy.shouldSendCredentials(to: url) else {
            throw MarcoError.invalidFormat("媒体库未返回同服务器的可播放地址")
        }
        return (url, policy)
    }
}
