// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// HTTP Type-4 follows the TVBox spider API, including its player call for URL-shaped episode IDs.
struct T4Client {
    let session: URLSession

    static func forwardedHeaders(from site: CmsSite, to target: String) -> [String: String] {
        guard let origin = URL(string: site.api), let destination = URL(string: target),
              CmsParser.sameHTTPOrigin(origin, destination) else {
            return site.headers.filter { ["user-agent", "referer", "accept", "accept-language"].contains($0.key.lowercased()) }
        }
        return site.headers
    }

    func request(_ site: CmsSite, _ parameters: [(String, String)]) async throws -> String {
        guard let endpoint = URL(string: site.api), var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        else { throw MarcoError.invalidFormat("T4 站点地址无效") }
        var ext = site.ext.trimmingCharacters(in: .whitespacesAndNewlines)
        if let extURL = URL(string: ext), ["http", "https"].contains(extURL.scheme?.lowercased() ?? ""), extURL.host != nil {
            var extRequest = URLRequest(url: extURL)
            extRequest.allHTTPHeaderFields = Self.forwardedHeaders(from: site, to: ext)
            ext = try await response(extRequest).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard ext.utf8.count <= CmsSite.maxExtSize else { throw MarcoError.invalidFormat("T4 扩展内容过大") }

        var values = parameters.map { URLQueryItem(name: $0.0, value: $0.1) }
        if !ext.isEmpty { values.append(URLQueryItem(name: "extend", value: ext)) }
        var req = URLRequest(url: endpoint)
        req.allHTTPHeaderFields = site.headers
        if req.value(forHTTPHeaderField: "User-Agent") == nil {
            req.setValue(CmsClient.defaultSafariUserAgent, forHTTPHeaderField: "User-Agent")
        }
        if ext.utf8.count > 1_000 {
            var body = URLComponents()
            body.queryItems = values
            req.httpMethod = "POST"
            req.httpBody = Data((body.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        } else {
            let keys = Set(values.map(\.name))
            components.queryItems = (components.queryItems ?? []).filter { !keys.contains($0.name) } + values
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
            req.url = components.url
        }
        let raw = try await response(req)
        guard (try? JSONSerialization.jsonObject(with: Data(raw.utf8))) is [String: Any] else {
            throw MarcoError.invalidFormat("T4 端点未返回 JSON 对象")
        }
        return raw
    }

    func play(_ site: CmsSite, flag: String, id: String) async throws -> JsResolvedPlayStream {
        let raw = try await request(site, [("flag", flag), ("play", id)])
        let payload = try JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any]
        guard let address = payload?["url"] as? String, let url = URL(string: address),
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host != nil else {
            throw MarcoError.invalidFormat("T4 未返回可用的播放地址")
        }
        let headersValue = payload?["header"] ?? payload?["headers"]
        var headers = headersValue as? [String: String] ?? [:]
        if let string = headersValue as? String,
           let dict = (try? JSONSerialization.jsonObject(with: Data(string.utf8))) as? [String: String] {
            headers = dict
        }
        let parse = Int(String(describing: payload?["parse"] ?? 0)) ?? 0
        return JsResolvedPlayStream(url: address, headers: headers, parse: parse)
    }

    private func response(_ request: URLRequest) async throws -> String {
        let (bytes, response) = try await session.data(for: request, delegate: T4RedirectPolicy())
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw MarcoError.networkFailure("T4 请求失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
        }
        return try ConfigDecoder.decodeTextDocument(bytes)
    }
}

private final class T4RedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let from = response.url, let to = request.url, CmsParser.sameHTTPOrigin(from, to) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
