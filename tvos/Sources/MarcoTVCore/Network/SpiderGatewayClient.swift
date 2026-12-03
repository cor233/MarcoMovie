// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// Only the endpoint and display name are exposed to the UI. The bearer stays in the Keychain.
public struct PairedSpiderGateway: Codable, Equatable, Sendable {
    public let endpoint: URL
    public let deviceName: String
    fileprivate let token: String
}

public final class SpiderGatewayClient: Sendable {
    public static let protocolID = "marco-spider-gateway-v1"
    static let pairingAccount = "android_spider_pair_v1"

    private let keychain: KeychainStoreProtocol
    private let session: URLSession

    public init(keychain: KeychainStoreProtocol = SystemKeychainStore(), session: URLSession? = nil) {
        self.keychain = keychain
        self.session = URLSession(configuration: session?.configuration ?? .ephemeral,
                                  delegate: NoGatewayRedirect(), delegateQueue: nil)
    }

    deinit {
        session.invalidateAndCancel()
    }

    static func loadPairing(from keychain: KeychainStoreProtocol) -> PairedSpiderGateway? {
        guard let data = try? keychain.data(forAccount: pairingAccount) else { return nil }
        return try? JSONDecoder().decode(PairedSpiderGateway.self, from: data)
    }

    public var pairing: PairedSpiderGateway? { Self.loadPairing(from: keychain) }

    @discardableResult
    public func pair(address: String, token: String) async throws -> PairedSpiderGateway {
        let address = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: address),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty, parts.user == nil, parts.password == nil,
              (parts.path.isEmpty || parts.path == "/"), parts.query == nil, parts.fragment == nil,
              let endpoint = parts.url else {
            throw MarcoError.invalidFormat("请输入 Android 端显示的网关地址，包含 http:// 和端口")
        }
        // Android displays its generated hexadecimal token in four groups.
        let token = token.replacingOccurrences(of: " ", with: "")
        guard !token.isEmpty, !token.contains(where: { $0.isWhitespace || $0.isNewline }) else {
            throw MarcoError.invalidFormat("请输入 Android 端显示的访问令牌")
        }
        let health = try await request(endpoint: endpoint, token: token, path: "health")
        guard health["protocol"] as? String == Self.protocolID,
              health["engine"] as? String == "android-csp",
              health["supportsNativeSo"] as? Bool == true else {
            throw MarcoError.unsupportedSite("请连接已开启局域网蜘蛛网关的 Marco Movie Android 手机或盒子")
        }
        let paired = PairedSpiderGateway(endpoint: endpoint, deviceName: health["deviceName"] as? String ?? host, token: token)
        try keychain.setData(JSONEncoder().encode(paired), forAccount: Self.pairingAccount)
        return paired
    }

    /// Android rewrites its loopback relay to a signed URL at the paired origin. Never give
    /// that URL to a subscription's JSON parser or attach the pairing bearer to a media request.
    func validateMedia(_ url: URL, headers: [String: String], requiresParser: Bool) throws {
        guard let paired = pairing else { throw MarcoError.unsupportedSite("Android 蜘蛛网关已解除配对") }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let hasPairingToken = items.contains { $0.value == paired.token }
        let permittedRelay = url.scheme == paired.endpoint.scheme && url.host?.lowercased() == paired.endpoint.host?.lowercased()
            && url.port == paired.endpoint.port && url.path == "/marco-gateway/v1/proxy" && !requiresParser
        if (hasPairingToken && !permittedRelay) || headers.values.contains(where: { $0.contains(paired.token) }) {
            throw MarcoError.invalidFormat("网关返回了含配对令牌的外部播放请求")
        }
    }

    public func disconnect() throws {
        try keychain.removeData(forAccount: Self.pairingAccount)
    }

    func invoke(site: CmsSite, action: String, params: [String: Any] = [:]) async throws -> String {
        guard let paired = pairing else {
            throw MarcoError.unsupportedSite("请先在设置的「订阅与片源」中配对 Android 蜘蛛网关")
        }
        // A string containing JSON stays a string. An object/array ext stays structured.
        var api = site.api
        let ext: Any
        if api == "csp_LocalScript.py" {
            guard let inline = (try? JSONSerialization.jsonObject(with: Data(site.ext.utf8))) as? [String: Any],
                  let script = inline["script"] as? String else {
                throw MarcoError.invalidFormat("此 Python 站点缺少内联脚本")
            }
            api = "csp_LocalPython"
            ext = script
        } else if api.hasPrefix("py_") && site.isPythonSource {
            // Both Android editions recognize a remote .py URL.
            api = site.ext
            ext = ""
        } else if site.rawExtension == nil, let structured = try? JSONSerialization.jsonObject(with: Data(site.ext.utf8)) {
            ext = structured
        } else {
            ext = site.ext
        }
        let declaration: [String: Any] = [
            "key": site.rawKey, "name": site.name, "type": site.type, "api": api,
            "ext": ext, "jar": site.jar, "spider": site.spider, "playUrl": site.playUrl,
        ]
        let body: [String: Any] = ["protocol": Self.protocolID, "site": declaration, "action": action, "params": params]
        let envelope: [String: Any]
        do {
            envelope = try await request(endpoint: paired.endpoint, token: paired.token, path: "invoke", body: body)
        } catch MarcoError.unsupportedSite where site.isCatPaw {
            throw MarcoError.unsupportedSite("请在已配对的 Android 端安装并启用同一 CatPaw 站点，然后重试")
        }
        guard pairing == paired else { throw MarcoError.networkFailure("蜘蛛网关配对已更改，请重试") }
        if let string = envelope["data"] as? String { return string }
        guard let value = envelope["data"], JSONSerialization.isValidJSONObject(value) else {
            throw MarcoError.invalidFormat("Android 蜘蛛网关返回了无效的片源数据")
        }
        return String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self)
    }

    private func request(endpoint: URL, token: String, path: String, body: [String: Any]? = nil) async throws -> [String: Any] {
        let url = endpoint.appendingPathComponent("marco-gateway/v1").appendingPathComponent(path)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue(Self.protocolID, forHTTPHeaderField: "X-Marco-Gateway-Protocol")
        request.httpShouldHandleCookies = false
        if let body = body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (bytes, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MarcoError.networkFailure("无法连接 Android 蜘蛛网关") }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw MarcoError.networkFailure("Android 蜘蛛网关鉴权失败，请核对设备上的令牌")
        }
        if http.statusCode == 502 { throw MarcoError.unsupportedSite("Android 设备执行片源失败，请检查该设备上的插件、ABI 与订阅") }
        guard bytes.count <= 8 * 1024 * 1024 else { throw MarcoError.invalidFormat("蜘蛛网关响应超过 8 MB") }
        let envelope = (try? JSONSerialization.jsonObject(with: bytes)) as? [String: Any]
        guard (200..<300).contains(http.statusCode), let envelope = envelope, envelope["ok"] as? Bool == true else {
            // Plugin messages can contain signed media URLs or request credentials.
            throw MarcoError.networkFailure("Android 蜘蛛网关请求失败（HTTP \(http.statusCode)），请检查 Android 设备上的片源和网关状态")
        }
        return envelope
    }
}

private final class NoGatewayRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct GatewaySourceHost {
    let client: SpiderGatewayClient
    let site: CmsSite

    func home() async throws -> SiteHomePayload {
        let home = try await client.invoke(site: site, action: "home")
        let categories = CmsParser.parseCategories(home)
        var listing = try CmsParser.parseListing(home, preserveSourceFlags: true)
        if listing.videos.isEmpty {
            do {
                listing = try await invokeListing("homeVod")
            } catch where !categories.isEmpty && !Task.isCancelled {
                // Android spiders can implement category browsing without a recommendations method.
            }
        }
        return SiteHomePayload(categories: categories, listing: listing)
    }

    func invokeListing(_ action: String, params: [String: Any] = [:]) async throws -> CmsListing {
        let raw = try await client.invoke(site: site, action: action, params: params)
        return try CmsParser.parseListing(raw, preserveSourceFlags: true)
    }

    func player(flag: String, id: String) async throws -> JsResolvedPlayStream {
        let raw = try await client.invoke(site: site, action: "play", params: ["flag": flag, "id": id])
        guard let obj = (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) as? [String: Any],
              let value = obj["url"] as? String,
              let url = URL(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            throw MarcoError.invalidFormat("Android 蜘蛛网关没有返回可播放的 HTTP(S) 地址")
        }
        if ["localhost", "::1", "[::1]"].contains(url.host?.lowercased() ?? "") || (url.host ?? "").hasPrefix("127.") {
            throw MarcoError.unsupportedSite("Android 返回了仅限本机访问的流地址，请使用可经局域网访问的线路")
        }
        let parse = Int(String(describing: obj["parse"] ?? 0)) ?? 0
        let headers = LiveCatalogParser.headers(from: obj)
        try client.validateMedia(url, headers: headers, requiresParser: parse != 0)
        return JsResolvedPlayStream(url: url.absoluteString, headers: headers, parse: parse)
    }
}
