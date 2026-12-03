// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Compression
import CryptoKit
import Foundation

/// A single TV programme slot from an XMLTV or DIYP JSON EPG guide.
public struct EpgProgramme: Codable, Hashable, Sendable {
    public var title: String
    public var start: Date
    public var end: Date
    public var description: String

    public init(
        title: String,
        start: Date,
        end: Date,
        description: String = ""
    ) {
        self.title = title
        self.start = start
        self.end = end
        self.description = description
    }

    public func isActive(at date: Date = Date()) -> Bool {
        start <= date && date < end
    }

    public func progress(at date: Date = Date()) -> Double {
        let duration = end.timeIntervalSince(start)
        guard duration > 0 else { return 0.0 }
        let elapsed = date.timeIntervalSince(start)
        return min(max(elapsed / duration, 0.0), 1.0)
    }
}

/// Chronological programme schedule for a single live TV channel.
public struct EpgChannelSchedule: Codable, Hashable, Sendable {
    public var channelKey: String
    public var programmes: [EpgProgramme]

    public init(channelKey: String, programmes: [EpgProgramme]) {
        self.channelKey = channelKey
        self.programmes = programmes.sorted { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            return lhs.end < rhs.end
        }
    }

    public func currentProgramme(at date: Date = Date()) -> EpgProgramme? {
        programmes.first { $0.start <= date && date < $0.end }
    }

    public func nextProgramme(at date: Date = Date()) -> EpgProgramme? {
        if let curIdx = programmes.firstIndex(where: { $0.start <= date && date < $0.end }) {
            let nextIdx = curIdx + 1
            if nextIdx < programmes.count {
                return programmes[nextIdx]
            }
            return nil
        }
        return programmes.first { $0.start > date }
    }

    public func progress(at date: Date = Date()) -> Double {
        guard let cur = currentProgramme(at: date) else { return 0.0 }
        return cur.progress(at: date)
    }
}

private struct CachedEpgIndex: Codable, Sendable {
    var fetchedAt: Date
    var schedules: [String: EpgChannelSchedule]
}

/// Live TV EPG guide loader, parser, and matcher supporting XMLTV (`.xml` & `.xml.gz`)
/// and DIYP JSON endpoints with a 1-hour memory + disk cache.
public actor LiveEpgService {
    public static let shared = LiveEpgService()
    public static let cacheTTL: TimeInterval = 3600
    public static let maxCompressedBytes = 24 * 1024 * 1024
    public static let maxDecompressedBytes = 48 * 1024 * 1024

    private static let defaultUa = "okhttp/4.12.0"

    private let session: URLSession
    private let cacheDirectory: URL?
    private var memoryCache: [String: CachedEpgIndex] = [:]
    private var mergedSchedules: [String: EpgChannelSchedule] = [:]
    private var inflightUrls: [String: Task<[String: EpgChannelSchedule], Error>] = [:]
    private var inflightDiyp: [String: Task<EpgChannelSchedule?, Never>] = [:]

    public init(session: URLSession? = nil, cacheDirectory: URL? = nil) {
        if let custom = session {
            self.session = custom
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 10
            cfg.timeoutIntervalForResource = 20
            cfg.httpShouldSetCookies = false
            self.session = URLSession(configuration: cfg)
        }
        if let dir = cacheDirectory {
            self.cacheDirectory = dir
        } else {
            self.cacheDirectory = FileManager.default
                .urls(for: .cachesDirectory, in: .userDomainMask)
                .first?
                .appendingPathComponent("MarcoLiveEpgCache", isDirectory: true)
        }
    }

    // MARK: - Pure Nonisolated Decompression & Parsers

    /// Decompresses GZIP (`.xml.gz`) or ZLIB wrapped bytes using `ConfigDecoder` and
    /// Apple `Compression` streaming inflate fallback.
    public nonisolated static func decompressIfNeeded(_ data: Data) -> Data {
        guard data.count >= 2 else { return data }
        let fast = ConfigDecoder.gunzipIfNeeded(data)
        if fast != data {
            return fast.count <= maxDecompressedBytes ? fast : Data(fast.prefix(maxDecompressedBytes))
        }
        let bytes = [UInt8](data)
        guard bytes.count >= 18, bytes[0] == 0x1F, bytes[1] == 0x8B, bytes[2] == 0x08 else {
            return data
        }
        if let streamed = gunzipWithCompressionStream(bytes) {
            return streamed
        }
        return data
    }

    private nonisolated static func gunzipWithCompressionStream(_ bytes: [UInt8]) -> Data? {
        let flg = bytes[3]
        var idx = 10
        if (flg & 0x04) != 0 {
            guard idx + 2 <= bytes.count else { return nil }
            let xlen = Int(bytes[idx]) | (Int(bytes[idx + 1]) << 8)
            idx += 2 + xlen
        }
        if (flg & 0x08) != 0 {
            while idx < bytes.count && bytes[idx] != 0 { idx += 1 }
            idx += 1
        }
        if (flg & 0x10) != 0 {
            while idx < bytes.count && bytes[idx] != 0 { idx += 1 }
            idx += 1
        }
        if (flg & 0x02) != 0 { idx += 2 }
        guard idx < bytes.count - 8 else { return nil }

        let rawDeflate = Data(bytes[idx..<(bytes.count - 8)])
        if rawDeflate.isEmpty { return Data() }

        let streamPtr = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { streamPtr.deallocate() }

        let initStatus = compression_stream_init(streamPtr, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB)
        guard initStatus != COMPRESSION_STATUS_ERROR else {
            return nil
        }
        defer { compression_stream_destroy(streamPtr) }

        let chunkSize = 64 * 1024
        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: chunkSize)
        defer { dstBuf.deallocate() }

        var output = Data()
        var succeeded = false
        rawDeflate.withUnsafeBytes { rawBuf in
            guard let baseAddr = rawBuf.bindMemory(to: UInt8.self).baseAddress else { return }
            streamPtr.pointee.src_ptr = baseAddr
            streamPtr.pointee.src_size = rawDeflate.count

            while true {
                streamPtr.pointee.dst_ptr = dstBuf
                streamPtr.pointee.dst_size = chunkSize
                let status = compression_stream_process(streamPtr, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = chunkSize - streamPtr.pointee.dst_size
                if produced > 0 {
                    if output.count + produced > maxDecompressedBytes {
                        return
                    }
                    output.append(dstBuf, count: produced)
                }
                if status == COMPRESSION_STATUS_END {
                    succeeded = true
                    return
                }
                if status == COMPRESSION_STATUS_ERROR {
                    return
                }
                if produced == 0 && streamPtr.pointee.src_size == 0 {
                    succeeded = !output.isEmpty
                    return
                }
            }
        }
        return succeeded ? output : nil
    }

    /// Parses XMLTV timestamps (`20261128190000 +0800`, `20261128190000Z`, `20261128190000`,
    /// `202611281900 +0800`, or ISO-8601 strings) without per-call `DateFormatter` overhead.
    public nonisolated static func parseXmltvDate(
        _ raw: String,
        defaultTimeZone: TimeZone = .current
    ) -> Date? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.count >= 12 else { return nil }

        // Handle ISO-8601 fallback (`2026-11-28T19:00:00+08:00`)
        if s.contains("-") && (s.contains("T") || s.contains(" ")) {
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = iso.date(from: s) { return d }
            iso.formatOptions = [.withInternetDateTime]
            if let d = iso.date(from: s) { return d }
        }

        let chars = Array(s)
        func parseDigits(_ start: Int, _ len: Int) -> Int? {
            guard start + len <= chars.count else { return nil }
            var val = 0
            for i in start..<(start + len) {
                guard let ascii = chars[i].asciiValue, ascii >= 48 && ascii <= 57 else { return nil }
                val = val * 10 + Int(ascii - 48)
            }
            return val
        }

        guard let year = parseDigits(0, 4),
              let month = parseDigits(4, 2),
              let day = parseDigits(6, 2),
              let hour = parseDigits(8, 2),
              let minute = parseDigits(10, 2)
        else {
            return nil
        }

        var idx = 12
        var second = 0
        if idx + 2 <= chars.count, let sec = parseDigits(idx, 2) {
            second = sec
            idx += 2
        }

        // Skip whitespace before timezone offset
        while idx < chars.count && chars[idx] == " " {
            idx += 1
        }

        var tz = defaultTimeZone
        if idx < chars.count {
            let signChar = chars[idx]
            if signChar == "Z" || signChar == "z" {
                tz = TimeZone(secondsFromGMT: 0) ?? defaultTimeZone
            } else if signChar == "+" || signChar == "-" {
                let sign = (signChar == "-") ? -1 : 1
                var tzDigits: [Character] = []
                for j in (idx + 1)..<chars.count {
                    let c = chars[j]
                    if c == ":" { continue }
                    if c >= "0" && c <= "9" { tzDigits.append(c) }
                    else { break }
                }
                if tzDigits.count >= 4 {
                    let h = Int(String(tzDigits[0..<2])) ?? 0
                    let m = Int(String(tzDigits[2..<4])) ?? 0
                    let offsetSec = sign * (h * 3600 + m * 60)
                    tz = TimeZone(secondsFromGMT: offsetSec) ?? defaultTimeZone
                } else if tzDigits.count == 2 {
                    let h = Int(String(tzDigits[0..<2])) ?? 0
                    let offsetSec = sign * (h * 3600)
                    tz = TimeZone(secondsFromGMT: offsetSec) ?? defaultTimeZone
                }
            }
        }

        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = tz
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = second
        return comps.date
    }

    /// Parses XMLTV `.xml` or `.xml.gz` bytes into a lookup dictionary keyed by lowercased
    /// `tvg-id`, `<display-name>`, and `LiveChannelOrganizer.canonicalChannelKey`.
    public nonisolated static func parseXmltv(_ data: Data) throws -> [String: EpgChannelSchedule] {
        let rawBytes = decompressIfNeeded(data)
        guard !rawBytes.isEmpty else { return [:] }

        // Security XXE guard: reject DOCTYPE/ENTITY declarations before XMLParser runs.
        let prefixText = String(decoding: rawBytes.prefix(4096), as: UTF8.self).lowercased()
        if prefixText.contains("<!doctype") || prefixText.contains("<!entity") {
            throw MarcoError.invalidFormat("XMLTV 包含禁止的 DOCTYPE/ENTITY 声明")
        }

        let delegate = XmltvParserDelegate()
        let parser = XMLParser(data: rawBytes)
        parser.delegate = delegate
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        guard parser.parse() else {
            if let err = parser.parserError {
                throw MarcoError.invalidFormat("XMLTV 解析失败：\(err.localizedDescription)")
            }
            throw MarcoError.invalidFormat("XMLTV 解析失败")
        }

        return delegate.buildScheduleIndex()
    }

    /// Parses DIYP JSON EPG payloads (`{ channel_name, date, epg_data: [{ start, end, title, desc }] }`
    /// or multi-channel JSON maps) into indexed `EpgChannelSchedule` dictionaries.
    public nonisolated static func parseDiypJson(
        _ data: Data,
        fallbackChannelName: String = "",
        referenceDate: Date = Date(),
        timeZone: TimeZone = .current
    ) -> [String: EpgChannelSchedule] {
        let rawBytes = decompressIfNeeded(data)
        guard let decoded = try? JSONSerialization.jsonObject(with: rawBytes) else {
            return [:]
        }

        var out: [String: EpgChannelSchedule] = [:]

        func indexSchedule(_ schedule: EpgChannelSchedule, aliases: [String]) {
            guard !schedule.programmes.isEmpty else { return }
            for rawAlias in aliases {
                let trimmed = rawAlias.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                let lower = trimmed.lowercased()
                if out[lower] == nil { out[lower] = schedule }
                let canon = LiveChannelOrganizer.canonicalChannelKey(trimmed)
                if !canon.isEmpty && out[canon] == nil { out[canon] = schedule }
            }
        }

        if let dict = decoded as? [String: Any] {
            let dateStr = stringVal(dict["date"])
            let chName = !stringVal(dict["channel_name"]).isEmpty
                ? stringVal(dict["channel_name"])
                : (!stringVal(dict["channel"]).isEmpty ? stringVal(dict["channel"]) : fallbackChannelName)

            let rawList: [[String: Any]]? = (dict["epg_data"] as? [[String: Any]])
                ?? (dict["data"] as? [[String: Any]])
                ?? (dict["list"] as? [[String: Any]])
                ?? (dict["programmes"] as? [[String: Any]])
                ?? (dict["programs"] as? [[String: Any]])

            if let items = rawList {
                let progs = parseJsonProgrammeArray(
                    items,
                    dateString: dateStr,
                    referenceDate: referenceDate,
                    timeZone: timeZone
                )
                let key = LiveChannelOrganizer.canonicalChannelKey(chName).isEmpty
                    ? chName.lowercased()
                    : LiveChannelOrganizer.canonicalChannelKey(chName)
                let schedule = EpgChannelSchedule(channelKey: key, programmes: progs)
                indexSchedule(schedule, aliases: [chName, fallbackChannelName, stringVal(dict["tvg_id"]), stringVal(dict["id"])])
                return out
            }

            // Multi-channel JSON map: `{ "CCTV-1": [ ... ], "湖南卫视": [ ... ] }`
            let mapRoot: [String: Any] = (dict["channels"] as? [String: Any]) ?? dict
            for (chKey, val) in mapRoot {
                guard let items = val as? [[String: Any]] else { continue }
                let progs = parseJsonProgrammeArray(
                    items,
                    dateString: dateStr,
                    referenceDate: referenceDate,
                    timeZone: timeZone
                )
                guard !progs.isEmpty else { continue }
                let canon = LiveChannelOrganizer.canonicalChannelKey(chKey)
                let schedule = EpgChannelSchedule(channelKey: canon.isEmpty ? chKey.lowercased() : canon, programmes: progs)
                indexSchedule(schedule, aliases: [chKey])
            }
        } else if let arr = decoded as? [[String: Any]] {
            let progs = parseJsonProgrammeArray(
                arr,
                dateString: "",
                referenceDate: referenceDate,
                timeZone: timeZone
            )
            let canon = LiveChannelOrganizer.canonicalChannelKey(fallbackChannelName)
            let schedule = EpgChannelSchedule(
                channelKey: canon.isEmpty ? fallbackChannelName.lowercased() : canon,
                programmes: progs
            )
            indexSchedule(schedule, aliases: [fallbackChannelName])
        }

        return out
    }

    // MARK: - Actor Caching & Network API

    /// Loads an XMLTV (`.xml` or `.xml.gz`) or multi-channel JSON EPG feed with 1-hour memory + disk cache.
    public func loadXmltv(
        from urlString: String,
        forceRefresh: Bool = false
    ) async throws -> [String: EpgChannelSchedule] {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https"
        else {
            throw MarcoError.invalidFormat("无效的 EPG 地址")
        }

        let now = Date()
        if !forceRefresh {
            if let mem = memoryCache[trimmed], now.timeIntervalSince(mem.fetchedAt) < Self.cacheTTL {
                return mem.schedules
            }
            if let disk = readDiskCache(forKey: trimmed, now: now) {
                memoryCache[trimmed] = disk
                mergeIntoMaster(disk.schedules)
                return disk.schedules
            }
        }

        if let existingTask = inflightUrls[trimmed] {
            return try await existingTask.value
        }

        let activeSession = self.session
        let task = Task<[String: EpgChannelSchedule], Error> {
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            req.httpMethod = "GET"
            req.setValue(Self.defaultUa, forHTTPHeaderField: "User-Agent")
            req.setValue("*/*", forHTTPHeaderField: "Accept")

            let (data, resp) = try await activeSession.marcoData(for: req)
            guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                throw MarcoError.networkFailure("EPG 请求失败")
            }
            guard data.count <= Self.maxCompressedBytes else {
                throw MarcoError.invalidFormat("EPG 体积超过限制")
            }

            let raw = Self.decompressIfNeeded(data)
            let prefix = String(decoding: raw.prefix(64), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if prefix.hasPrefix("{") || prefix.hasPrefix("[") {
                return Self.parseDiypJson(raw)
            }
            return try Self.parseXmltv(raw)
        }

        inflightUrls[trimmed] = task
        do {
            let schedules = try await task.value
            inflightUrls.removeValue(forKey: trimmed)
            let entry = CachedEpgIndex(fetchedAt: Date(), schedules: schedules)
            memoryCache[trimmed] = entry
            mergeIntoMaster(schedules)
            writeDiskCache(entry, forKey: trimmed)
            return schedules
        } catch {
            inflightUrls.removeValue(forKey: trimmed)
            throw error
        }
    }

    /// Preloads all non-template XMLTV/JSON EPG URLs concurrently (1-hour memory + disk cache).
    public func loadEpgSources(_ urls: [String], forceRefresh: Bool = false) async {
        let candidates = urls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !Self.isDiypTemplateUrl($0) }
        guard !candidates.isEmpty else { return }

        for url in candidates {
            _ = try? await loadXmltv(from: url, forceRefresh: forceRefresh)
        }
    }

    /// Resolves the `EpgChannelSchedule` for `channel`, matching in strict priority order:
    /// `tvgId` -> `tvgName` -> `canonicalChannelKey(name)` -> cleaned `name`.
    /// Falls back to querying DIYP JSON endpoints in `epgUrls` when not already indexed.
    public func schedule(
        for channel: LiveChannel,
        epgUrls: [String] = [],
        at date: Date = Date()
    ) async -> EpgChannelSchedule? {
        // 1. Check already loaded XMLTV / bulk EPG index first.
        if let found = lookupInIndex(mergedSchedules, for: channel) {
            return found
        }

        // 2. Load any bulk XMLTV URLs supplied in `epgUrls`.
        let bulkUrls = epgUrls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !Self.isDiypTemplateUrl($0) && Self.looksLikeBulkXmltvUrl($0) }
        for url in bulkUrls {
            if let loaded = try? await loadXmltv(from: url),
               let found = lookupInIndex(loaded, for: channel)
            {
                return found
            }
        }

        // 3. Query DIYP JSON endpoints (either template URLs with `{name}`/`{date}` or non-XML endpoints).
        let diypEndpoints = epgUrls
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && (Self.isDiypTemplateUrl($0) || !Self.looksLikeBulkXmltvUrl($0)) }
        for endpoint in diypEndpoints {
            if let found = await fetchDiypSchedule(for: channel, endpoint: endpoint, at: date) {
                return found
            }
        }

        return nil
    }

    public func clearCache() {
        memoryCache.removeAll()
        mergedSchedules.removeAll()
        if let dir = cacheDirectory {
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: - Channel Matching & DIYP Lookup

    private func lookupInIndex(
        _ index: [String: EpgChannelSchedule],
        for channel: LiveChannel
    ) -> EpgChannelSchedule? {
        guard !index.isEmpty else { return nil }

        // Priority 1: tvgId
        let tvgId = channel.tvgId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tvgId.isEmpty {
            if let hit = index[tvgId.lowercased()] { return hit }
            let canonId = LiveChannelOrganizer.canonicalChannelKey(tvgId)
            if !canonId.isEmpty, let hit = index[canonId] { return hit }
        }

        // Priority 2: tvgName
        let tvgName = channel.tvgName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tvgName.isEmpty {
            if let hit = index[tvgName.lowercased()] { return hit }
            let canonTvgName = LiveChannelOrganizer.canonicalChannelKey(tvgName)
            if !canonTvgName.isEmpty, let hit = index[canonTvgName] { return hit }
        }

        // Priority 3: canonicalChannelKey(name) & cleaned name
        let canonName = LiveChannelOrganizer.canonicalChannelKey(channel.name)
        if !canonName.isEmpty, let hit = index[canonName] { return hit }

        let cleaned = LiveChannelOrganizer.cleanChannelTitle(channel.name).lowercased()
        if !cleaned.isEmpty, let hit = index[cleaned] { return hit }

        let rawLower = channel.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !rawLower.isEmpty, let hit = index[rawLower] { return hit }

        return nil
    }

    private func fetchDiypSchedule(
        for channel: LiveChannel,
        endpoint: String,
        at date: Date
    ) async -> EpgChannelSchedule? {
        let queryName: String = {
            let tn = channel.tvgName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tn.isEmpty { return tn }
            let clean = LiveChannelOrganizer.cleanChannelTitle(channel.name)
            return clean.isEmpty ? channel.name.trimmingCharacters(in: .whitespacesAndNewlines) : clean
        }()
        guard !queryName.isEmpty else { return nil }

        let dateStr = Self.formatDayString(date)
        let cacheKey = "diyp:\(endpoint)|\(queryName.lowercased())|\(dateStr)"
        let now = Date()

        if let mem = memoryCache[cacheKey], now.timeIntervalSince(mem.fetchedAt) < Self.cacheTTL {
            return lookupInIndex(mem.schedules, for: channel) ?? mem.schedules.values.first
        }
        if let disk = readDiskCache(forKey: cacheKey, now: now) {
            memoryCache[cacheKey] = disk
            return lookupInIndex(disk.schedules, for: channel) ?? disk.schedules.values.first
        }
        if let existingTask = inflightDiyp[cacheKey] {
            return await existingTask.value
        }

        guard let requestUrl = Self.buildDiypRequestUrl(endpoint: endpoint, channelName: queryName, dateStr: dateStr) else {
            return nil
        }

        let activeSession = self.session
        let task = Task<EpgChannelSchedule?, Never> {
            var req = URLRequest(url: requestUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8)
            req.httpMethod = "GET"
            req.setValue(Self.defaultUa, forHTTPHeaderField: "User-Agent")
            req.setValue("application/json,*/*;q=0.8", forHTTPHeaderField: "Accept")
            guard let (data, resp) = try? await activeSession.marcoData(for: req),
                  let http = resp as? HTTPURLResponse,
                  (200...299).contains(http.statusCode)
            else {
                return nil
            }
            let parsed = Self.parseDiypJson(data, fallbackChannelName: queryName, referenceDate: date)
            return parsed[LiveChannelOrganizer.canonicalChannelKey(queryName)]
                ?? parsed[queryName.lowercased()]
                ?? parsed.values.first
        }

        inflightDiyp[cacheKey] = task
        let result = await task.value
        inflightDiyp.removeValue(forKey: cacheKey)

        if let sched = result {
            let map = [sched.channelKey: sched]
            let entry = CachedEpgIndex(fetchedAt: Date(), schedules: map)
            memoryCache[cacheKey] = entry
            writeDiskCache(entry, forKey: cacheKey)
        }
        return result
    }

    private func mergeIntoMaster(_ schedules: [String: EpgChannelSchedule]) {
        for (k, v) in schedules {
            mergedSchedules[k] = v
        }
    }

    // MARK: - Disk Cache (1-Hour TTL)

    private func cacheFileUrl(forKey key: String) -> URL? {
        guard let dir = cacheDirectory else { return nil }
        let digest = SHA256.hash(data: Data(key.utf8))
        let hex = digest.map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent("\(hex).json")
    }

    private func readDiskCache(forKey key: String, now: Date) -> CachedEpgIndex? {
        guard let url = cacheFileUrl(forKey: key),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(CachedEpgIndex.self, from: data),
              now.timeIntervalSince(decoded.fetchedAt) < Self.cacheTTL
        else {
            return nil
        }
        return decoded
    }

    private func writeDiskCache(_ entry: CachedEpgIndex, forKey key: String) {
        guard let dir = cacheDirectory, let fileUrl = cacheFileUrl(forKey: key) else { return }
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(entry)
            try data.write(to: fileUrl, options: [.atomic])
        } catch {
            // Best-effort disk cache.
        }
    }

    // MARK: - URL & JSON Helpers

    private nonisolated static func isDiypTemplateUrl(_ url: String) -> Bool {
        url.contains("{name}") || url.contains("{ch}") || url.contains("{date}")
    }

    private nonisolated static func looksLikeBulkXmltvUrl(_ url: String) -> Bool {
        let clean = url.components(separatedBy: "?").first?.lowercased() ?? url.lowercased()
        return clean.hasSuffix(".xml") || clean.hasSuffix(".xml.gz") || clean.hasSuffix(".gz")
    }

    private nonisolated static func buildDiypRequestUrl(
        endpoint: String,
        channelName: String,
        dateStr: String
    ) -> URL? {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#/")
        let encName = channelName.addingPercentEncoding(withAllowedCharacters: allowed) ?? channelName
        let encDate = dateStr.addingPercentEncoding(withAllowedCharacters: allowed) ?? dateStr

        if isDiypTemplateUrl(endpoint) {
            let filled = endpoint
                .replacingOccurrences(of: "{name}", with: encName)
                .replacingOccurrences(of: "{ch}", with: encName)
                .replacingOccurrences(of: "{date}", with: encDate)
            return URL(string: filled)
        }
        guard var comps = URLComponents(string: endpoint) else { return nil }
        var items = comps.queryItems ?? []
        if !items.contains(where: { $0.name == "ch" || $0.name == "name" }) {
            items.append(URLQueryItem(name: "ch", value: channelName))
        }
        if !items.contains(where: { $0.name == "date" }) {
            items.append(URLQueryItem(name: "date", value: dateStr))
        }
        comps.queryItems = items
        return comps.url
    }

    private nonisolated static func formatDayString(_ date: Date, timeZone: TimeZone = .current) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    private nonisolated static func parseJsonProgrammeArray(
        _ items: [[String: Any]],
        dateString: String,
        referenceDate: Date,
        timeZone: TimeZone
    ) -> [EpgProgramme] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone

        let baseDayComps: DateComponents = {
            let trimmed = dateString.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = trimmed.components(separatedBy: CharacterSet(charactersIn: "-/."))
            if parts.count == 3, let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) {
                return DateComponents(calendar: cal, timeZone: timeZone, year: y, month: m, day: d)
            }
            return cal.dateComponents([.year, .month, .day], from: referenceDate)
        }()

        func parseTimeField(_ raw: Any?) -> Date? {
            if let num = raw as? NSNumber {
                let sec = num.doubleValue
                if sec > 1_000_000_000_000 { return Date(timeIntervalSince1970: sec / 1000.0) }
                if sec > 1_000_000_000 { return Date(timeIntervalSince1970: sec) }
            }
            let s = stringVal(raw)
            guard !s.isEmpty else { return nil }
            if let sec = Double(s), sec > 1_000_000_000 {
                return Date(timeIntervalSince1970: sec > 1_000_000_000_000 ? sec / 1000.0 : sec)
            }
            if s.count >= 12, let full = parseXmltvDate(s, defaultTimeZone: timeZone) {
                return full
            }
            // "HH:mm" or "HH:mm:ss" relative to `baseDayComps`
            let hm = s.components(separatedBy: ":")
            guard hm.count >= 2, let h = Int(hm[0]), let m = Int(hm[1]) else { return nil }
            let sec = hm.count >= 3 ? (Int(hm[2]) ?? 0) : 0
            var c = baseDayComps
            c.calendar = cal
            c.timeZone = timeZone
            c.hour = h
            c.minute = m
            c.second = sec
            return c.date
        }

        var out: [EpgProgramme] = []
        out.reserveCapacity(items.count)
        for item in items {
            let title = !stringVal(item["title"]).isEmpty
                ? stringVal(item["title"])
                : stringVal(item["name"])
            guard !title.isEmpty,
                  let start = parseTimeField(item["start"] ?? item["start_time"] ?? item["begin"])
            else { continue }
            let rawEnd = parseTimeField(item["end"] ?? item["stop"] ?? item["end_time"])
            var end = rawEnd ?? start.addingTimeInterval(1800)
            if end <= start {
                end = end.addingTimeInterval(86_400)
            }
            let desc = !stringVal(item["desc"]).isEmpty
                ? stringVal(item["desc"])
                : stringVal(item["description"])
            out.append(EpgProgramme(title: title, start: start, end: end, description: desc))
        }
        return out.sorted { $0.start < $1.start }
    }

    private nonisolated static func stringVal(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = raw as? NSNumber { return n.stringValue }
        return ""
    }
}

// MARK: - XMLTV Streaming SAX Parser Delegate

private final class XmltvParserDelegate: NSObject, XMLParserDelegate {
    private var displayNamesByChannelId: [String: [String]] = [:]
    private var programmesByChannelId: [String: [EpgProgramme]] = [:]

    private var currentChannelId: String?
    private var currentProgChannelId: String?
    private var currentProgStart: Date?
    private var currentProgEnd: Date?
    private var currentProgTitle = ""
    private var currentProgDesc = ""

    private var activeElement = ""
    private var textBuffer = ""

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        let lower = elementName.lowercased()
        activeElement = lower
        textBuffer = ""

        if lower == "channel" {
            currentChannelId = attributeDict["id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        } else if lower == "programme" {
            let ch = attributeDict["channel"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let startStr = attributeDict["start"] ?? ""
            let stopStr = attributeDict["stop"] ?? attributeDict["end"] ?? ""
            if !ch.isEmpty, let startDate = LiveEpgService.parseXmltvDate(startStr) {
                currentProgChannelId = ch
                currentProgStart = startDate
                let parsedStop = LiveEpgService.parseXmltvDate(stopStr)
                if let stopDate = parsedStop, stopDate > startDate {
                    currentProgEnd = stopDate
                } else {
                    currentProgEnd = startDate.addingTimeInterval(1800)
                }
                currentProgTitle = ""
                currentProgDesc = ""
            } else {
                currentProgChannelId = nil
                currentProgStart = nil
                currentProgEnd = nil
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if activeElement == "display-name" || activeElement == "title" || activeElement == "desc" {
            textBuffer.append(string)
        }
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let lower = elementName.lowercased()
        let text = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)

        if lower == "display-name", let cid = currentChannelId, !cid.isEmpty, !text.isEmpty {
            displayNamesByChannelId[cid, default: []].append(text)
        } else if lower == "channel" {
            currentChannelId = nil
        } else if lower == "title", currentProgChannelId != nil, currentProgTitle.isEmpty {
            currentProgTitle = text
        } else if lower == "desc", currentProgChannelId != nil, currentProgDesc.isEmpty {
            currentProgDesc = text
        } else if lower == "programme" {
            if let cid = currentProgChannelId,
               let start = currentProgStart,
               let end = currentProgEnd,
               !currentProgTitle.isEmpty
            {
                programmesByChannelId[cid, default: []].append(
                    EpgProgramme(title: currentProgTitle, start: start, end: end, description: currentProgDesc)
                )
            }
            currentProgChannelId = nil
            currentProgStart = nil
            currentProgEnd = nil
            currentProgTitle = ""
            currentProgDesc = ""
        }

        activeElement = ""
        textBuffer = ""
    }

    func buildScheduleIndex() -> [String: EpgChannelSchedule] {
        var index: [String: EpgChannelSchedule] = [:]
        for (channelId, programmes) in programmesByChannelId where !programmes.isEmpty {
            let names = displayNamesByChannelId[channelId] ?? []
            let primaryCanon = names.first.map { LiveChannelOrganizer.canonicalChannelKey($0) }
                ?? LiveChannelOrganizer.canonicalChannelKey(channelId)
            let scheduleKey = primaryCanon.isEmpty ? channelId.lowercased() : primaryCanon
            let schedule = EpgChannelSchedule(channelKey: scheduleKey, programmes: programmes)

            let lowerId = channelId.lowercased()
            if !lowerId.isEmpty {
                index[lowerId] = schedule
            }
            let canonId = LiveChannelOrganizer.canonicalChannelKey(channelId)
            if !canonId.isEmpty && index[canonId] == nil {
                index[canonId] = schedule
            }
            for name in names {
                let lowerName = name.lowercased()
                if !lowerName.isEmpty && index[lowerName] == nil {
                    index[lowerName] = schedule
                }
                let canonName = LiveChannelOrganizer.canonicalChannelKey(name)
                if !canonName.isEmpty && index[canonName] == nil {
                    index[canonName] = schedule
                }
            }
        }
        return index
    }
}
