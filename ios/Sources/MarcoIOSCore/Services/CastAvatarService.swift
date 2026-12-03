// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

/// A single cast or crew member displayed in the cast avatar carousel on Detail and Player screens.
public struct CastMember: Codable, Hashable, Identifiable, Sendable {
    public var id: String { "\(name)|\(role)" }
    public var name: String
    public var role: String
    public var avatarUrl: String

    private enum CodingKeys: String, CodingKey {
        case name, role, avatarUrl
    }

    public init(name: String, role: String = "", avatarUrl: String = "") {
        self.name = name
        self.role = role
        self.avatarUrl = avatarUrl
    }
}

/// Resolves real actor/director portraits using public domestic metadata endpoints
/// (Douban Rexxar search + credits + Baidu Baike OpenAPI) with a hard Privacy Space fuse
/// and a 240-entry LRU portrait bytes cache.
public actor CastAvatarService {
    public static let shared = CastAvatarService()

    private static let mobileUa =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    private static let desktopUa =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    private static let maxCastCache = 220
    private static let maxActorPhotoCache = 600
    private static let maxAvatarBytesCache = 240
    private static let maxPortraitBytes = 4 * 1024 * 1024

    private static let actorSplitRe = try! NSRegularExpression(pattern: #"[,，/、;；|]+"#, options: [])
    private static let parenRoleRe = try! NSRegularExpression(pattern: #"\s*[\(（\[【]([^\)）\]】]*)[\)）\]】]"#, options: [])
    private static let trailingEnglishRoleRe = try! NSRegularExpression(pattern: #"\s+[A-Za-z][A-Za-z\s/]+$"#, options: [])
    private static let digitRe = try! NSRegularExpression(pattern: #"\d"#, options: [])
    private static let multiSpaceRe = try! NSRegularExpression(pattern: #"\s+"#, options: [])

    private let session: URLSession
    private var castCacheOrder: [String] = []
    private var castCacheValues: [String: [CastMember]] = [:]
    private var actorPhotoOrder: [String] = []
    private var actorPhotoValues: [String: String] = [:]
    private var bytesCacheOrder: [String] = []
    private var bytesCacheValues: [String: Data] = [:]
    private var inflightCast: [String: Task<[CastMember], Never>] = [:]
    private var inflightBytes: [String: Task<Data?, Never>] = [:]

    public init(session: URLSession? = nil) {
        if let custom = session {
            self.session = custom
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 5
            cfg.timeoutIntervalForResource = 10
            cfg.httpShouldSetCookies = false
            cfg.httpMaximumConnectionsPerHost = 12
            self.session = URLSession(configuration: cfg)
        }
    }

    // MARK: - Pure Nonisolated Parsers & Validators

    /// Parses raw CMS `vod_actor` strings (`"张三(饰 李明), 李四 / 王五"`) into immediate
    /// placeholder `CastMember` items: splits on `[,，/、;；|]+`, strips parenthetical roles,
    /// skips `未知`/`内详`, deduplicates, and caps at 16 entries.
    public nonisolated static func parseRawActors(_ raw: String) -> [CastMember] {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }

        let ns = cleaned as NSString
        let matches = actorSplitRe.matches(in: cleaned, range: NSRange(location: 0, length: ns.length))
        var rawTokens: [String] = []
        var lastLoc = 0
        for m in matches {
            let part = ns.substring(with: NSRange(location: lastLoc, length: m.range.location - lastLoc))
            rawTokens.append(part)
            lastLoc = m.range.location + m.range.length
        }
        rawTokens.append(ns.substring(from: lastLoc))

        var seen = Set<String>()
        var out: [CastMember] = []
        for rawToken in rawTokens {
            let trimmedToken = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedToken.isEmpty else { continue }

            var extractedRole = ""
            if let rm = parenRoleRe.firstMatch(in: trimmedToken, range: NSRange(location: 0, length: trimmedToken.utf16.count)),
               let rRange = Range(rm.range(at: 1), in: trimmedToken)
            {
                let inner = String(trimmedToken[rRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                if inner.hasPrefix("饰") || inner.hasPrefix("主演") || inner.hasPrefix("导演") || inner.hasPrefix("配音") {
                    extractedRole = inner
                }
            }
            let strippedName = parenRoleRe.stringByReplacingMatches(
                in: trimmedToken,
                range: NSRange(location: 0, length: trimmedToken.utf16.count),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)

            guard !strippedName.isEmpty,
                  strippedName != "未知",
                  strippedName != "内详",
                  strippedName != "暂无",
                  strippedName.count <= 28
            else {
                continue
            }
            if seen.insert(strippedName).inserted {
                out.append(
                    CastMember(
                        name: strippedName,
                        role: extractedRole.isEmpty ? "主演" : extractedRole,
                        avatarUrl: ""
                    )
                )
            }
            if out.count >= 16 { break }
        }
        return out
    }

    /// Normalizes a portrait image URL, rejecting Douban generic silhouette placeholders
    /// and rewriting `img9.doubanio.com` -> `img3.doubanio.com` and `.webp` -> `.jpg`.
    public nonisolated static func normalizePortraitUrl(_ raw: String) -> String {
        var u = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return "" }
        if u.hasPrefix("//") { u = "https:\(u)" }
        let lower = u.lowercased()
        if lower.contains("celebrity-default")
            || lower.contains("personage-default")
            || lower.contains("user_normal.jpg")
            || lower.contains("default_avatar")
        {
            return ""
        }
        if lower.contains("doubanio.com") {
            u = u.replacingOccurrences(of: "img9.doubanio.com", with: "img3.doubanio.com")
            if u.hasPrefix("http://") {
                u = "https://" + u.dropFirst(7)
            }
            if u.lowercased().hasSuffix(".webp") {
                u = String(u.dropLast(5)) + ".jpg"
            }
        } else if lower.contains("bcebos.com") {
            if u.hasPrefix("http://") {
                u = "https://" + u.dropFirst(7)
            }
        }
        return u
    }

    /// Parses BOTH current Douban Rexxar `items` format AND legacy grouped `credits` format.
    public nonisolated static func parseDoubanCreditsPayload(_ data: Data) -> [CastMember] {
        guard let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return []
        }
        var members: [CastMember] = []
        var seen = Set<String>()

        func addRawCeleb(_ raw: [String: Any], defaultRole: String) {
            let name = stringVal(raw["name"])
            guard !name.isEmpty, seen.insert(name).inserted else { return }

            var role = stringVal(raw["character"])
            if role.isEmpty, let roles = raw["roles"] as? [Any], let first = roles.first {
                role = stringVal(first)
            }
            if role.isEmpty { role = defaultRole }
            role = trailingEnglishRoleRe.stringByReplacingMatches(
                in: role,
                range: NSRange(location: 0, length: role.utf16.count),
                withTemplate: ""
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            if role.isEmpty { role = defaultRole }

            var avatarUrl = ""
            if let avatarMap = raw["avatar"] as? [String: Any] {
                let large = stringVal(avatarMap["large"])
                let normal = stringVal(avatarMap["normal"])
                let small = stringVal(avatarMap["small"])
                avatarUrl = !large.isEmpty ? large : (!normal.isEmpty ? normal : small)
            } else {
                avatarUrl = stringVal(raw["cover_url"])
            }
            avatarUrl = normalizePortraitUrl(avatarUrl)
            members.append(CastMember(name: name, role: role, avatarUrl: avatarUrl))
        }

        if let flatItems = decoded["items"] as? [[String: Any]] {
            for raw in flatItems {
                addRawCeleb(raw, defaultRole: "主演")
                if members.count >= 16 { break }
            }
        }

        if let grouped = decoded["credits"] as? [[String: Any]], members.count < 16 {
            for section in grouped {
                let sectionTitle = stringVal(section["title"])
                guard let celebs = section["celebrities"] as? [[String: Any]] else { continue }
                for raw in celebs {
                    addRawCeleb(raw, defaultRole: sectionTitle.isEmpty ? "主演" : sectionTitle)
                    if members.count >= 16 { break }
                }
                if members.count >= 16 { break }
            }
        }

        return members
    }

    /// Verifies image magic bytes for JPEG, PNG, WebP (`RIFF....WEBP`), or GIF.
    public nonisolated static func looksLikeImage(_ data: Data) -> Bool {
        guard data.count >= 16 else { return false }
        let b = [UInt8](data.prefix(12))
        // JPEG
        if b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return true }
        // PNG
        if b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47 { return true }
        // WebP ("RIFF....WEBP")
        if b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46
            && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50
        {
            return true
        }
        // GIF
        if b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46 { return true }
        return false
    }

    // MARK: - Actor Public API

    /// Resolves cast members with real portrait URLs.
    /// HARD Privacy Space fuse: when `isPrivate == true`, NEVER issues network requests
    /// and returns `parseRawActors(rawActors)` only.
    public func fetchCast(
        title: String,
        year: String = "",
        rawActors: String = "",
        doubanId: String? = nil,
        isPrivate: Bool = false
    ) async -> [CastMember] {
        let fallback = Self.parseRawActors(rawActors)
        if isPrivate {
            return fallback
        }

        let cleanTitle = Self.normalizeTitle(title)
        let cleanYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDouban = (doubanId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !fallback.isEmpty || !cleanDouban.isEmpty else {
            return []
        }

        let wantMc = SeriesScraperService.isMotionComicText(title)
        let leadSig = fallback.prefix(4).map(\.name).joined(separator: ",")
        let cacheKey: String
        if !cleanDouban.isEmpty {
            cacheKey = "douban:\(cleanDouban)|\(leadSig)"
        } else if !cleanTitle.isEmpty {
            cacheKey = "\(cleanTitle)|\(cleanYear)|\(wantMc ? "mc" : "std")|\(leadSig)"
        } else {
            cacheKey = fallback.map(\.name).joined(separator: ",")
        }

        if let hit = readCastCache(key: cacheKey)
            ?? (cleanDouban.isEmpty && !cleanTitle.isEmpty && !wantMc ? readCastCache(key: cleanTitle) : nil),
           !hit.isEmpty,
           hit.contains(where: { !$0.avatarUrl.isEmpty })
        {
            return hit
        }

        if let pending = inflightCast[cacheKey] {
            return await pending.value
        }

        let photoSnapshot = actorPhotoValues
        let activeSession = self.session
        let task = Task<[CastMember], Never> {
            await Self.performCastLookup(
                cleanTitle: cleanTitle,
                year: cleanYear,
                doubanId: cleanDouban,
                wantMotionComic: wantMc,
                fallback: fallback,
                cachedActorPhotos: photoSnapshot,
                session: activeSession
            )
        }
        inflightCast[cacheKey] = task
        let result = await task.value
        inflightCast.removeValue(forKey: cacheKey)

        if !result.isEmpty {
            for member in result where !member.avatarUrl.isEmpty {
                writeActorPhotoCache(name: member.name, url: member.avatarUrl)
            }
            writeCastCache(key: cacheKey, members: result)
            if cleanDouban.isEmpty && !cleanTitle.isEmpty && !wantMc {
                writeCastCache(key: cleanTitle, members: result)
            }
            return result
        }
        return fallback
    }

    /// Downloads and caches portrait bytes with Douban Referer + `img3 -> img1` retry
    /// and JPEG/PNG/WebP/GIF magic byte validation (240-entry LRU cache).
    public func fetchPortraitBytes(url: String) async -> Data? {
        let normalized = Self.normalizePortraitUrl(url)
        guard !normalized.isEmpty else { return nil }

        if let hit = readBytesCache(url: normalized) {
            return hit
        }
        if let pending = inflightBytes[normalized] {
            return await pending.value
        }

        let activeSession = self.session
        let task = Task<Data?, Never> {
            await Self.downloadPortraitBytes(url: normalized, session: activeSession)
        }
        inflightBytes[normalized] = task
        let data = await task.value
        inflightBytes.removeValue(forKey: normalized)

        if let valid = data, valid.count >= 256 {
            writeBytesCache(url: normalized, data: valid)
            return valid
        }
        return nil
    }

    public func clearCache() {
        castCacheOrder.removeAll()
        castCacheValues.removeAll()
        actorPhotoOrder.removeAll()
        actorPhotoValues.removeAll()
        bytesCacheOrder.removeAll()
        bytesCacheValues.removeAll()
    }

    // MARK: - LRU Cache Operations

    private func readCastCache(key: String) -> [CastMember]? {
        guard let v = castCacheValues[key] else { return nil }
        if let idx = castCacheOrder.firstIndex(of: key) {
            castCacheOrder.remove(at: idx)
            castCacheOrder.append(key)
        }
        return v
    }

    private func writeCastCache(key: String, members: [CastMember]) {
        if castCacheValues[key] != nil {
            if let idx = castCacheOrder.firstIndex(of: key) { castCacheOrder.remove(at: idx) }
        } else if castCacheOrder.count >= Self.maxCastCache, let oldest = castCacheOrder.first {
            castCacheOrder.removeFirst()
            castCacheValues.removeValue(forKey: oldest)
        }
        castCacheOrder.append(key)
        castCacheValues[key] = members
    }

    private func writeActorPhotoCache(name: String, url: String) {
        let key = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !url.isEmpty else { return }
        if actorPhotoValues[key] != nil {
            if let idx = actorPhotoOrder.firstIndex(of: key) { actorPhotoOrder.remove(at: idx) }
        } else if actorPhotoOrder.count >= Self.maxActorPhotoCache, let oldest = actorPhotoOrder.first {
            actorPhotoOrder.removeFirst()
            actorPhotoValues.removeValue(forKey: oldest)
        }
        actorPhotoOrder.append(key)
        actorPhotoValues[key] = url
    }

    private func readBytesCache(url: String) -> Data? {
        guard let v = bytesCacheValues[url] else { return nil }
        if let idx = bytesCacheOrder.firstIndex(of: url) {
            bytesCacheOrder.remove(at: idx)
            bytesCacheOrder.append(url)
        }
        return v
    }

    private func writeBytesCache(url: String, data: Data) {
        if bytesCacheValues[url] != nil {
            if let idx = bytesCacheOrder.firstIndex(of: url) { bytesCacheOrder.remove(at: idx) }
        } else if bytesCacheOrder.count >= Self.maxAvatarBytesCache, let oldest = bytesCacheOrder.first {
            bytesCacheOrder.removeFirst()
            bytesCacheValues.removeValue(forKey: oldest)
        }
        bytesCacheOrder.append(url)
        bytesCacheValues[url] = data
    }

    // MARK: - Nonisolated Network Cascade

    private nonisolated static func performCastLookup(
        cleanTitle: String,
        year: String,
        doubanId: String,
        wantMotionComic: Bool,
        fallback: [CastMember],
        cachedActorPhotos: [String: String],
        session: URLSession
    ) async -> [CastMember] {
        var doubanMembers: [CastMember] = []
        var subjectId = doubanId
        var kind = "tv"

        if subjectId.isEmpty && !cleanTitle.isEmpty {
            if let matched = await lookupDoubanSubject(
                title: cleanTitle,
                year: year,
                wantMotionComic: wantMotionComic,
                session: session
            ) {
                subjectId = matched.id
                kind = matched.kind
            }
        }
        if !subjectId.isEmpty {
            let primary = await fetchDoubanCredits(subjectId: subjectId, kind: kind, session: session)
            if !primary.isEmpty {
                doubanMembers = primary
            } else {
                let altKind = (kind == "tv") ? "movie" : "tv"
                doubanMembers = await fetchDoubanCredits(subjectId: subjectId, kind: altKind, session: session)
            }
        }

        // Merge CMS leads & Douban credits preserving rich portrait URLs.
        var merged: [CastMember] = []
        var byName: [String: Int] = [:]
        var localPhotos = cachedActorPhotos

        func upsert(_ member: CastMember) {
            let n = member.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !n.isEmpty else { return }
            let cleanUrl = normalizePortraitUrl(member.avatarUrl)
            if !cleanUrl.isEmpty { localPhotos[n] = cleanUrl }
            if let existingIdx = byName[n] {
                var prev = merged[existingIdx]
                if prev.avatarUrl.isEmpty && !cleanUrl.isEmpty {
                    prev.avatarUrl = cleanUrl
                    if prev.role == "主演" && !member.role.isEmpty {
                        prev.role = member.role
                    }
                    merged[existingIdx] = prev
                }
                return
            }
            guard merged.count < 16 else { return }
            byName[n] = merged.count
            merged.append(
                CastMember(
                    name: n,
                    role: member.role,
                    avatarUrl: !cleanUrl.isEmpty ? cleanUrl : (localPhotos[n] ?? "")
                )
            )
        }

        var doubanByName: [String: CastMember] = [:]
        for m in doubanMembers {
            let key = m.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if doubanByName[key] == nil { doubanByName[key] = m }
        }
        for raw in fallback {
            let key = raw.name.trimmingCharacters(in: .whitespacesAndNewlines)
            upsert(doubanByName[key] ?? raw)
        }
        for m in doubanMembers {
            upsert(m)
        }

        // Concurrent Baidu Baike OpenAPI backfill for up to 10 actors missing avatars.
        var missingIndices: [Int] = []
        for (idx, m) in merged.enumerated() where m.avatarUrl.isEmpty {
            missingIndices.append(idx)
            if missingIndices.count >= 10 { break }
        }
        if !missingIndices.isEmpty {
            let pairs = missingIndices.map { ($0, merged[$0].name) }
            let backfilled: [(Int, String)] = await withTaskGroup(of: (Int, String)?.self) { group in
                for (idx, actorName) in pairs {
                    group.addTask {
                        if let photo = await lookupBaiduBaikePortrait(actorName: actorName, session: session),
                           !photo.isEmpty
                        {
                            return (idx, photo)
                        }
                        return nil
                    }
                }
                var results: [(Int, String)] = []
                for await item in group {
                    if let pair = item { results.append(pair) }
                }
                return results
            }
            for (idx, photo) in backfilled {
                merged[idx].avatarUrl = photo
            }
        }

        return merged
    }

    private nonisolated static func lookupDoubanSubject(
        title: String,
        year: String,
        wantMotionComic: Bool,
        session: URLSession
    ) async -> (id: String, kind: String)? {
        let searchQ = wantMotionComic ? "\(title) 动态漫画" : title
        let encodedQ = encodeQueryParam(searchQ)

        // 1. Mobile Rexxar weixin subject search
        if let url = URL(string: "https://m.douban.com/rexxar/api/v2/search/weixin?q=\(encodedQ)&count=6"),
           let data = await getJsonData(url: url, referer: "https://m.douban.com/", session: session),
           let decoded = try? JSONSerialization.jsonObject(with: data)
        {
            let items = extractRexxarSearchItems(decoded)
            if let match = pickBestRexxarSubject(items: items, title: title, year: year, wantMotionComic: wantMotionComic) {
                return match
            }
        }

        // 2. Fallback: Mobile Rexxar subjects search
        if let url = URL(string: "https://m.douban.com/rexxar/api/v2/search/subjects?type=movie&q=\(encodedQ)"),
           let data = await getJsonData(url: url, referer: "https://m.douban.com/", session: session),
           let decoded = try? JSONSerialization.jsonObject(with: data)
        {
            let items = extractRexxarSearchItems(decoded)
            if let match = pickBestRexxarSubject(items: items, title: title, year: year, wantMotionComic: wantMotionComic) {
                return match
            }
        }

        // 3. Fallback: classic movie.douban.com/j/subject_suggest
        if let url = URL(string: "https://movie.douban.com/j/subject_suggest?q=\(encodedQ)"),
           let data = await getJsonData(url: url, referer: "https://movie.douban.com/", session: session),
           let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]],
           !list.isEmpty
        {
            var best: [String: Any]?
            var bestScore = -1
            let normTarget = SeriesScraperService.normalizeWorkCoreTitle(title)
            for item in list {
                let type = stringVal(item["type"]).lowercased()
                guard type == "movie" || type == "tv" else { continue }
                let itemTitle = stringVal(item["title"])
                let subTitle = stringVal(item["sub_title"])
                let itemYear = stringVal(item["year"])
                guard SeriesScraperService.isCompatibleWorkForm(
                    targetIsMotionComic: wantMotionComic,
                    candidateTitle: itemTitle,
                    candidateContext: subTitle
                ) else { continue }

                let normItem = SeriesScraperService.normalizeWorkCoreTitle(itemTitle)
                var score = 0
                if normItem == normTarget {
                    score = 100
                } else if normItem.contains(normTarget) || normTarget.contains(normItem) {
                    score = 70
                } else {
                    continue
                }
                if !year.isEmpty && !itemYear.isEmpty {
                    if itemYear == year {
                        score += 40
                    } else if let yA = Int(year), let yB = Int(itemYear), abs(yA - yB) >= 2 {
                        score -= 35
                    }
                }
                if score > bestScore {
                    bestScore = score
                    best = item
                }
            }
            if let b = best {
                let sid = stringVal(b["id"])
                if !sid.isEmpty {
                    let type = stringVal(b["type"]).lowercased()
                    let ep = stringVal(b["episode"])
                    let kind = (type == "tv" || !ep.isEmpty) ? "tv" : "movie"
                    return (sid, kind)
                }
            }
        }

        return nil
    }

    private nonisolated static func extractRexxarSearchItems(_ decoded: Any) -> [[String: Any]] {
        guard let map = decoded as? [String: Any] else { return [] }
        if let subjects = map["subjects"] as? [String: Any], let items = subjects["items"] as? [[String: Any]] {
            return items
        }
        return (map["items"] as? [[String: Any]]) ?? []
    }

    private nonisolated static func pickBestRexxarSubject(
        items: [[String: Any]],
        title: String,
        year: String,
        wantMotionComic: Bool
    ) -> (id: String, kind: String)? {
        let normTarget = SeriesScraperService.normalizeWorkCoreTitle(title)
        guard !normTarget.isEmpty else { return nil }
        let targetYearNum = Int(year)
        var best: (id: String, kind: String)?
        var bestScore = -1

        for entry in items {
            let target = (entry["target"] as? [String: Any]) ?? entry
            let type = (stringVal(entry["target_type"]).isEmpty ? stringVal(target["type"]) : stringVal(entry["target_type"])).lowercased()
            if !type.isEmpty && type != "movie" && type != "tv" { continue }
            let sid = stringVal(target["id"])
            let itemTitle = stringVal(target["title"])
            let itemYear = stringVal(target["year"])
            let cardSub = stringVal(target["card_subtitle"])
            guard !sid.isEmpty, !itemTitle.isEmpty else { continue }
            guard SeriesScraperService.isCompatibleWorkForm(
                targetIsMotionComic: wantMotionComic,
                candidateTitle: itemTitle,
                candidateContext: cardSub
            ) else { continue }

            let kind = (type == "tv") ? "tv" : "movie"
            let normItem = SeriesScraperService.normalizeWorkCoreTitle(itemTitle)
            guard !normItem.isEmpty else { continue }
            var score = 0
            if normItem == normTarget {
                score = 120
            } else if normItem.contains(normTarget) || normTarget.contains(normItem) {
                let targetHasDigit = digitRe.firstMatch(in: normTarget, range: NSRange(location: 0, length: normTarget.utf16.count)) != nil
                let itemHasDigit = digitRe.firstMatch(in: normItem, range: NSRange(location: 0, length: normItem.utf16.count)) != nil
                if normTarget.count >= 6 && normItem.count <= 4 && targetHasDigit && !itemHasDigit {
                    continue
                }
                score = 80
            } else {
                continue
            }
            if let ty = targetYearNum, let iy = Int(itemYear) {
                let diff = abs(iy - ty)
                if diff == 0 { score += 45 }
                else if diff == 1 { score += 20 }
                else { score -= 40 }
            }
            if score > bestScore {
                bestScore = score
                best = (sid, kind)
            }
        }
        return best
    }

    private nonisolated static func fetchDoubanCredits(
        subjectId: String,
        kind: String,
        session: URLSession
    ) async -> [CastMember] {
        guard let url = URL(string: "https://m.douban.com/rexxar/api/v2/\(kind)/\(subjectId)/credits"),
              let data = await getJsonData(
                  url: url,
                  referer: "https://m.douban.com/movie/subject/\(subjectId)/",
                  session: session
              )
        else { return [] }
        return parseDoubanCreditsPayload(data)
    }

    private nonisolated static func lookupBaiduBaikePortrait(
        actorName: String,
        session: URLSession
    ) async -> String? {
        let clean = actorName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return nil }
        let encodedKey = encodeQueryParam(clean)
        guard let url = URL(string: "https://baike.baidu.com/api/openapi/BaikeLemmaCardApi?scope=103&format=json&appid=379020&bk_key=\(encodedKey)"),
              let data = await getJsonData(url: url, referer: "https://baike.baidu.com/", session: session),
              let decoded = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return nil }

        let image = stringVal(decoded["image"])
        guard !image.isEmpty else { return nil }
        let lemmaTitle = stringVal(decoded["title"])
        if !lemmaTitle.isEmpty && lemmaTitle != clean && !lemmaTitle.contains(clean) && !clean.contains(lemmaTitle) {
            return nil
        }
        let normalized = normalizePortraitUrl(image)
        return normalized.isEmpty ? nil : normalized
    }

    private nonisolated static func getJsonData(
        url: URL,
        referer: String,
        session: URLSession
    ) async -> Data? {
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        req.httpMethod = "GET"
        req.setValue(mobileUa, forHTTPHeaderField: "User-Agent")
        req.setValue(referer, forHTTPHeaderField: "Referer")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let host = url.host?.lowercased(), host.hasSuffix("douban.com") {
            req.setValue("bid=\(randomBid())", forHTTPHeaderField: "Cookie")
        }
        guard let (data, resp) = try? await session.marcoData(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200
        else {
            return nil
        }
        return data
    }

    private nonisolated static func downloadPortraitBytes(
        url: String,
        session: URLSession
    ) async -> Data? {
        guard var comps = URLComponents(string: url),
              let scheme = comps.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = comps.host?.lowercased(),
              !host.isEmpty
        else {
            return nil
        }

        var attempts: [(URL, [String: String])] = []
        if host.hasSuffix("doubanio.com") {
            comps.scheme = "https"
            if host == "img9.doubanio.com" {
                comps.host = "img3.doubanio.com"
            }
            if let primaryUrl = comps.url {
                attempts.append((
                    primaryUrl,
                    [
                        "User-Agent": desktopUa,
                        "Referer": "https://movie.douban.com/",
                        "Cookie": "bid=\(randomBid())",
                        "Accept": "image/webp,image/apng,image/*,*/*;q=0.8",
                    ]
                ))
            }
            var retryComps = comps
            retryComps.host = "img1.doubanio.com"
            if let retryUrl = retryComps.url {
                attempts.append((
                    retryUrl,
                    [
                        "User-Agent": mobileUa,
                        "Referer": "https://m.douban.com/",
                        "Accept": "image/*,*/*;q=0.8",
                    ]
                ))
            }
        } else if host.hasSuffix("bcebos.com") {
            comps.scheme = "https"
            if let primaryUrl = comps.url {
                attempts.append((
                    primaryUrl,
                    [
                        "User-Agent": mobileUa,
                        "Referer": "https://baike.baidu.com/",
                        "Accept": "image/webp,image/jpeg,image/png,image/*,*/*;q=0.8",
                    ]
                ))
            }
            if comps.query != nil {
                var cleanComps = comps
                cleanComps.query = nil
                if let cleanUrl = cleanComps.url {
                    attempts.append((
                        cleanUrl,
                        [
                            "User-Agent": mobileUa,
                            "Referer": "https://baike.baidu.com/",
                            "Accept": "image/jpeg,image/png,image/*,*/*;q=0.8",
                        ]
                    ))
                }
            }
        } else if let directUrl = comps.url {
            attempts.append((
                directUrl,
                [
                    "User-Agent": mobileUa,
                    "Accept": "image/*,*/*;q=0.8",
                ]
            ))
        }

        for (attemptUrl, headers) in attempts {
            var req = URLRequest(url: attemptUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            req.httpMethod = "GET"
            for (k, v) in headers {
                req.setValue(v, forHTTPHeaderField: k)
            }
            guard let (data, resp) = try? await session.marcoData(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  data.count <= maxPortraitBytes,
                  looksLikeImage(data)
            else {
                continue
            }
            return data
        }
        return nil
    }

    // MARK: - Formatting Helpers

    private nonisolated static func normalizeTitle(_ raw: String) -> String {
        let cleaned = SeriesScraperService.cleanSearchTitle(raw)
        if !cleaned.isEmpty { return cleaned }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return multiSpaceRe.stringByReplacingMatches(
            in: trimmed,
            range: NSRange(location: 0, length: trimmed.utf16.count),
            withTemplate: " "
        )
    }

    private nonisolated static func randomBid() -> String {
        let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        var rng = SystemRandomNumberGenerator()
        var out = ""
        out.reserveCapacity(11)
        for _ in 0..<11 {
            out.append(chars[Int.random(in: 0..<chars.count, using: &rng)])
        }
        return out
    }

    private nonisolated static func encodeQueryParam(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private nonisolated static func stringVal(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }
}
