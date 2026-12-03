// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct TmdbReference: Hashable, Codable, Sendable {
    public let kind: String
    public let id: Int

    public init?(kind: String, id: Int?) {
        guard ["movie", "tv"].contains(kind), let id, id > 0 else { return nil }
        self.kind = kind
        self.id = id
    }
}

public struct MovieArtwork: Equatable, Sendable {
    public var backdrop: URL?
    public var clearLogo: URL?

    public init(backdrop: URL? = nil, clearLogo: URL? = nil) {
        self.backdrop = backdrop
        self.clearLogo = clearLogo
    }

    public static func sourceURL(_ value: String?, base: String) -> URL? {
        guard let value, !value.isEmpty else { return nil }
        let baseURL = URL(string: base)
        guard let url = URL(string: value, relativeTo: baseURL)?.absoluteURL,
              ["https", "http", "mmemby-image"].contains(url.scheme?.lowercased() ?? ""),
              url.host != nil else { return nil }
        return url
    }

    public static func sameOrigin(_ a: URL, _ b: URL) -> Bool {
        func port(_ u: URL) -> Int? { u.port ?? (u.scheme?.lowercased() == "https" ? 443 : 80) }
        return a.host?.lowercased() == b.host?.lowercased()
            && a.scheme?.lowercased() == b.scheme?.lowercased() && port(a) == port(b)
    }

    /// Headers configured on a catalog belong to its scheme, host and effective port.
    public static func catalogHeaders(for image: URL?, site: CmsSite?) -> [String: String] {
        guard let image, let site, let origin = URL(string: site.api), isHTTPImageURL(image),
              sameOrigin(image, origin) else { return [:] }
        return site.headers
    }

    private static func isHTTPImageURL(_ url: URL) -> Bool {
        ["http", "https"].contains(url.scheme?.lowercased() ?? "")
            && url.host?.isEmpty == false && url.user == nil && url.password == nil
    }

    public static func anonymousImageRequest(_ url: URL) -> URLRequest? {
        guard isHTTPImageURL(url),
              var origin = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        origin.path = "/"
        origin.query = nil
        origin.fragment = nil
        var request = URLRequest(url: url)
        request.httpShouldHandleCookies = false
        request.setValue(CmsClient.defaultSafariUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(origin.string, forHTTPHeaderField: "Referer")
        return request
    }

    /// Carry headers only across a same-origin hop, using the last approved request.
    /// After leaving the site, a later redirect back to it stays anonymous.
    public static func redirectImage(_ last: URLRequest, _ response: HTTPURLResponse, _ proposed: URLRequest) -> URLRequest? {
        guard last.httpMethod == "GET", let before = response.url, let after = proposed.url, let lastURL = last.url,
              var next = anonymousImageRequest(after) else { return nil }
        if sameOrigin(lastURL, before) && sameOrigin(before, after) {
            next.allHTTPHeaderFields = last.allHTTPHeaderFields
        }
        return next
    }
}

private final class ArtworkAPIRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Both layers come from the same movie/TV images record. An ambiguous remake uses the CMS title.
public enum TmdbMovieArtwork {
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 4
        return URLSession(configuration: config, delegate: ArtworkAPIRedirectDelegate(), delegateQueue: nil)
    }()

    public static func match(_ json: [String: Any], title: String, year: String) -> TmdbReference? {
        func normalized(_ text: String) -> String {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let query = normalized(title)
        guard !query.isEmpty, let items = json["results"] as? [[String: Any]],
              !year.isEmpty || (json["total_pages"] as? Int ?? 1) <= 1 else { return nil }
        let matches = Set(items.compactMap { item -> TmdbReference? in
            let names = ["title", "original_title", "name", "original_name"].compactMap { item[$0] as? String }
            guard names.contains(where: { normalized($0) == query }) else { return nil }
            let date = (item["release_date"] ?? item["first_air_date"]) as? String ?? ""
            guard year.isEmpty || String(date.prefix(4)) == year else { return nil }
            return TmdbReference(kind: item["media_type"] as? String ?? "", id: item["id"] as? Int)
        })
        return matches.count == 1 ? matches.first : nil
    }

    public static func images(_ json: [String: Any]) -> MovieArtwork {
        func url(_ item: [String: Any]?, size: String) -> URL? {
            guard let path = item?["file_path"] as? String,
                  path.range(of: #"^/[A-Za-z0-9_-]+\.(jpg|jpeg|png)$"#, options: [.regularExpression, .caseInsensitive]) != nil
            else { return nil }
            return URL(string: "https://image.tmdb.org/t/p/\(size)\(path)")
        }
        let backdrops = (json["backdrops"] as? [[String: Any]] ?? []).filter {
            let width = $0["width"] as? Int ?? 0
            let height = $0["height"] as? Int ?? 0
            return $0["iso_639_1"] is NSNull && width >= 1280 && height >= 720
                && abs(Double(width) / Double(height) - 16.0 / 9.0) < 0.035
                && url($0, size: "original") != nil
        }
        // Keep TMDB's editorial order within a resolution tier. A highly voted
        // 720p image must not displace a clean UHD still of the same movie.
        let still = [3840, 1920, 1280].lazy.compactMap { minimum in
            backdrops.first { ($0["width"] as? Int ?? 0) >= minimum }
        }.first
        let logos = (json["logos"] as? [[String: Any]] ?? []).filter {
            ($0["file_path"] as? String)?.lowercased().hasSuffix(".png") == true
                && url($0, size: "original") != nil
        }
        // Prefer the movie's Chinese lettering, then language-neutral and English.
        func preferredLogo() -> [String: Any]? {
            for language in ["zh", "", "en"] {
                let localized = logos.filter { ($0["iso_639_1"] as? String ?? "") == language }
                if let first = localized.first {
                    return localized.first(where: { ($0["width"] as? Int ?? 0) >= 1080 }) ?? first
                }
            }
            return logos.first
        }
        let logo = preferredLogo()
        return MovieArtwork(backdrop: url(still, size: "original"), clearLogo: url(logo, size: "original"))
    }

    public static func resolve(title: String, year: String, reference: TmdbReference?, credential: String) async throws -> MovieArtwork {
        func json(_ path: String, query: [URLQueryItem]) async throws -> [String: Any] {
            var parts = URLComponents()
            parts.scheme = "https"
            parts.host = "api.themoviedb.org"
            parts.path = "/3/" + path
            let isV3Key = credential.range(of: #"^[0-9a-f]{32}$"#, options: [.regularExpression, .caseInsensitive]) != nil
            parts.queryItems = query + (isV3Key ? [URLQueryItem(name: "api_key", value: credential)] : [])
            guard let url = parts.url else { throw URLError(.badURL) }
            var request = URLRequest(url: url)
            if !isV3Key {
                let token = credential.lowercased().hasPrefix("bearer ") ? String(credential.dropFirst(7)) : credential
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            }
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let value = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { throw URLError(.badServerResponse) }
            return value
        }
        guard !credential.isEmpty else { return MovieArtwork() }
        let film: TmdbReference
        if let reference {
            film = reference
        } else {
            let results = try await json("search/multi", query: [
                URLQueryItem(name: "query", value: title), URLQueryItem(name: "language", value: "zh-CN"),
            ])
            guard let result = match(results, title: title, year: year) else { return MovieArtwork() }
            film = result
        }
        try Task.checkCancellation()
        return images(try await json("\(film.kind)/\(film.id)/images", query: [
            URLQueryItem(name: "include_image_language", value: "zh,null,en"),
        ]))
    }
}
