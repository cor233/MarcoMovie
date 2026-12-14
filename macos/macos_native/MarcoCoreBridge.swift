// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import CoreImage
import CryptoKit
import FlutterMacOS
import Foundation
import ImageIO
import SwiftUI

// MARK: - Core RPC Error

enum MarcoCoreError: LocalizedError {
  case engineUnavailable
  case invalidEncoding
  case rpcFailed(String)

  var errorDescription: String? {
    switch self {
    case .engineUnavailable:
      return "后台核心引擎尚未就绪"
    case .invalidEncoding:
      return "核心通信数据解析失败"
    case .rpcFailed(let msg):
      return msg.isEmpty ? "操作失败" : msg
    }
  }
}

// MARK: - Single Bidirectional Channel Bridge (marco_movie/native_core)

@MainActor
final class MarcoCoreBridge {
  static let channelName = "marco_movie/native_core"

  private let channel: FlutterMethodChannel
  private var isCoreReady = false
  private var readyContinuations: [CheckedContinuation<Void, Never>] = []
  var onCoreEvent: ((String, [String: Any]) -> Void)?
  var onRawSearchBatchEvent: ((String) -> Void)?

  init(binaryMessenger: FlutterBinaryMessenger) {
    self.channel = FlutterMethodChannel(
      name: Self.channelName,
      binaryMessenger: binaryMessenger
    )
    self.channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      if call.method == "onCoreEvent", let jsonStr = call.arguments as? String {
        Task { @MainActor [weak self] in
          self?.handleIncomingEvent(jsonStr)
        }
        result(nil)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  private func handleIncomingEvent(_ jsonString: String) {
    if let rawHandler = onRawSearchBatchEvent,
       (jsonString.contains("\"event\":\"searchBatch\"") || jsonString.contains("\"event\": \"searchBatch\"")) {
      rawHandler(jsonString)
      return
    }
    guard let data = jsonString.data(using: .utf8),
          let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
          let eventName = root["event"] as? String else {
      return
    }
    let payload = (root["payload"] as? [String: Any]) ?? [:]
    if eventName == "coreReady" {
      markReady()
    }
    onCoreEvent?(eventName, payload)
  }

  private func markReady() {
    guard !isCoreReady else { return }
    isCoreReady = true
    let waiters = readyContinuations
    readyContinuations.removeAll()
    for cont in waiters {
      cont.resume()
    }
  }

  func invalidate() {
    onCoreEvent = nil
    onRawSearchBatchEvent = nil
    channel.setMethodCallHandler(nil)
    markReady()
  }

  func waitUntilReady(timeoutSeconds: Double = 8.0) async {
    if isCoreReady { return }
    await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
      if isCoreReady {
        continuation.resume()
        return
      }
      readyContinuations.append(continuation)
      Task { @MainActor [weak self] in
        try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
        self?.markReady()
      }
    }
  }

  func invokeRaw(_ method: String, params: [String: Any] = [:]) async throws -> Data {
    await waitUntilReady()
    let argJson: String
    if params.isEmpty {
      argJson = "{}"
    } else if JSONSerialization.isValidJSONObject(params),
              let data = try? JSONSerialization.data(withJSONObject: params, options: []),
              let str = String(data: data, encoding: .utf8) {
      argJson = str
    } else {
      throw MarcoCoreError.invalidEncoding
    }

    return try await withCheckedThrowingContinuation { continuation in
      self.channel.invokeMethod(method, arguments: argJson) { rawResult in
        if let err = rawResult as? FlutterError {
          continuation.resume(throwing: MarcoCoreError.rpcFailed(err.message ?? err.code))
          return
        }
        if rawResult as? NSObject == FlutterMethodNotImplemented {
          continuation.resume(throwing: MarcoCoreError.rpcFailed("核心方法未实现: \(method)"))
          return
        }
        guard let respStr = rawResult as? String,
              let respData = respStr.data(using: .utf8) else {
          continuation.resume(throwing: MarcoCoreError.invalidEncoding)
          return
        }
        continuation.resume(returning: respData)
      }
    }
  }

  func call<T: Decodable>(_ method: String, params: [String: Any] = [:], as type: T.Type = T.self) async throws -> T {
    let data = try await invokeRaw(method, params: params)
    let decoder = JSONDecoder()
    let envelope = try decoder.decode(MarcoRpcEnvelope<T>.self, from: data)
    if envelope.ok, let value = envelope.data {
      return value
    }
    throw MarcoCoreError.rpcFailed(envelope.error ?? "核心请求失败 (\(method))")
  }

  func callVoid(_ method: String, params: [String: Any] = [:]) async throws {
    let data = try await invokeRaw(method, params: params)
    let decoder = JSONDecoder()
    let envelope = try decoder.decode(MarcoRpcEnvelope<MarcoEmptyPayload>.self, from: data)
    if !envelope.ok {
      throw MarcoCoreError.rpcFailed(envelope.error ?? "核心请求失败 (\(method))")
    }
  }

  func callDictionary(_ method: String, params: [String: Any] = [:]) async throws -> [String: Any] {
    let data = try await invokeRaw(method, params: params)
    guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      throw MarcoCoreError.invalidEncoding
    }
    if (root["ok"] as? Bool) == true {
      return (root["data"] as? [String: Any]) ?? [:]
    }
    throw MarcoCoreError.rpcFailed((root["error"] as? String) ?? "核心请求失败 (\(method))")
  }
}

// MARK: - Zero-Flicker 120fps Poster ImageIO Cache (Strong 900-Entry LRU + 400MB Disk Cache)

enum MarcoPosterDecodeTier: Int, Sendable, Hashable {
  case card = 800
  case landscape = 1920
  case hero = 3840

  var minLandscapeWidth: Int {
    switch self {
    case .card:
      return 480
    case .landscape:
      return 960
    case .hero:
      return 1280
    }
  }

  var largerOrEqualTiers: [MarcoPosterDecodeTier] {
    switch self {
    case .card:
      return [.card, .landscape, .hero]
    case .landscape:
      return [.landscape, .hero]
    case .hero:
      return [.hero]
    }
  }

  var fallbackSmallerTiers: [MarcoPosterDecodeTier] {
    switch self {
    case .card:
      return []
    case .landscape:
      return [.card]
    case .hero:
      return [.landscape, .card]
    }
  }
}

private struct MarcoPosterLRUKey: Hashable, Sendable {
  let normalizedUrl: String
  let tier: Int
}

private struct MarcoDecodedPosterPayload: @unchecked Sendable {
  let cgImage: CGImage
  let width: Int
  let height: Int
  let dominantRgb: (r: CGFloat, g: CGFloat, b: CGFloat)?
}

/// Thread-safe, strong-reference O(1) LRU cache protected by NSLock.
/// Never evicted spuriously by NSCache memory pressure during 120fps scrolling.
private final class MarcoStrongLRUCache<Key: Hashable, Value>: @unchecked Sendable {
  private final class Node {
    let key: Key
    var value: Value
    weak var prev: Node?
    var next: Node?

    init(key: Key, value: Value) {
      self.key = key
      self.value = value
    }
  }

  private let lock = NSLock()
  private let capacity: Int
  private var dict: [Key: Node] = [:]
  private var head: Node?
  private var tail: Node?

  init(capacity: Int) {
    self.capacity = max(16, capacity)
    self.dict.reserveCapacity(self.capacity + 16)
  }

  var count: Int {
    lock.lock()
    defer { lock.unlock() }
    return dict.count
  }

  func get(_ key: Key) -> Value? {
    lock.lock()
    defer { lock.unlock() }
    guard let node = dict[key] else { return nil }
    moveToHeadLocked(node)
    return node.value
  }

  func set(_ value: Value, forKey key: Key) {
    lock.lock()
    defer { lock.unlock() }
    if let existing = dict[key] {
      existing.value = value
      moveToHeadLocked(existing)
      return
    }
    let node = Node(key: key, value: value)
    dict[key] = node
    insertAtHeadLocked(node)
    while dict.count > capacity, let lru = tail {
      removeNodeLocked(lru)
      dict.removeValue(forKey: lru.key)
    }
  }

  func removeAll() {
    lock.lock()
    var cursor = head
    head = nil
    tail = nil
    dict.removeAll(keepingCapacity: true)
    lock.unlock()
    // Unlink iteratively outside lock to avoid deep recursive release.
    while let node = cursor {
      let next = node.next
      node.next = nil
      node.prev = nil
      cursor = next
    }
  }

  private func insertAtHeadLocked(_ node: Node) {
    node.prev = nil
    node.next = head
    head?.prev = node
    head = node
    if tail == nil {
      tail = node
    }
  }

  private func removeNodeLocked(_ node: Node) {
    let prev = node.prev
    let next = node.next
    if let prev = prev {
      prev.next = next
    } else {
      head = next
    }
    if let next = next {
      next.prev = prev
    } else {
      tail = prev
    }
    node.prev = nil
    node.next = nil
  }

  private func moveToHeadLocked(_ node: Node) {
    guard head !== node else { return }
    removeNodeLocked(node)
    insertAtHeadLocked(node)
  }
}

/// Persistent SHA-256 disk poster cache under ~/Library/Caches/MarcoMovie/Posters (400MB LRU cap).
private final class MarcoPosterDiskCache: @unchecked Sendable {
  let directory: URL
  let maxBytes: Int64 = 400 * 1024 * 1024
  let trimTargetBytes: Int64 = 320 * 1024 * 1024

  private let lock = NSLock()
  private var writesSinceLastTrim: Int = 0
  private var isTrimming: Bool = false

  init() {
    let baseCaches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
      ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    self.directory = baseCaches
      .appendingPathComponent("MarcoMovie", isDirectory: true)
      .appendingPathComponent("Posters", isDirectory: true)
  }

  func sha256Hex(for key: String) -> String {
    let digest = CryptoKit.SHA256.hash(data: Data(key.utf8))
    return digest.map { String(format: "%02x", $0) }.joined()
  }

  func fileURL(for key: String) -> URL {
    directory.appendingPathComponent(sha256Hex(for: key) + ".img", isDirectory: false)
  }

  func readData(for key: String) -> Data? {
    guard !key.isEmpty else { return nil }
    let url = fileURL(for: key)
    let fm = FileManager.default
    guard fm.fileExists(atPath: url.path) else { return nil }
    guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 256 else {
      return nil
    }
    // Touch mtime at most once per hour so LRU eviction keeps hot posters without write amplification.
    if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
       let mtime = values.contentModificationDate,
       Date().timeIntervalSince(mtime) > 3600 {
      try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }
    return data
  }

  func writeData(_ data: Data, for key: String) {
    guard !key.isEmpty, data.count > 256 else { return }
    let fm = FileManager.default
    if !fm.fileExists(atPath: directory.path) {
      try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
    }
    let url = fileURL(for: key)
    try? data.write(to: url, options: .atomic)

    var shouldTrim = false
    lock.lock()
    writesSinceLastTrim += 1
    if writesSinceLastTrim >= 24 && !isTrimming {
      writesSinceLastTrim = 0
      isTrimming = true
      shouldTrim = true
    }
    lock.unlock()

    if shouldTrim {
      trimDiskCacheIfNeeded()
    }
  }

  func clearAll() {
    let fm = FileManager.default
    guard let items = try? fm.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else {
      return
    }
    for url in items {
      try? fm.removeItem(at: url)
    }
  }

  private func trimDiskCacheIfNeeded() {
    defer {
      lock.lock()
      isTrimming = false
      lock.unlock()
    }
    let fm = FileManager.default
    guard let urls = try? fm.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else {
      return
    }
    var entries: [(url: URL, size: Int64, date: Date)] = []
    var totalBytes: Int64 = 0
    for url in urls {
      guard let rv = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else {
        continue
      }
      let size = Int64(rv.fileSize ?? 0)
      let date = rv.contentModificationDate ?? .distantPast
      entries.append((url, size, date))
      totalBytes += size
    }
    guard totalBytes > maxBytes else { return }
    entries.sort { $0.date < $1.date }
    for entry in entries {
      if totalBytes <= trimTargetBytes { break }
      try? fm.removeItem(at: entry.url)
      totalBytes -= entry.size
    }
  }
}

private struct MarcoBridgePosterFileRes: Decodable {
  let filePath: String
}

@MainActor
final class MarcoPosterImageCache {
  static let shared = MarcoPosterImageCache()
  static let memoryCacheCapacity = 900

  /// Strong-reference 900-entry in-memory LRU keyed by (normalizedUrl, tier.rawValue).
  private let memoryLRU = MarcoStrongLRUCache<MarcoPosterLRUKey, NSImage>(capacity: 900)
  /// Unified strong-reference normalized dominant color cache (composite + rawUrl + resolvedUrl aliases).
  private let colorLRU = MarcoStrongLRUCache<String, NSColor>(capacity: 2400)
  /// Persistent ~/Library/Caches/MarcoMovie/Posters disk store (SHA-256, 400MB LRU cap).
  private let diskCache = MarcoPosterDiskCache()

  private var inflight: [String: Task<NSImage?, Never>] = [:]
  private let doubanBidCookie: String = {
    let chars = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
    var s = "bid="
    for i in 0..<11 {
      s.append(chars[(i * 7 + 13) % chars.count])
    }
    return s
  }()

  private init() {}

  static func recommendedTier(
    preferHd: Bool,
    isLandscape: Bool,
    smartHeroFraming: Bool = false
  ) -> MarcoPosterDecodeTier {
    if preferHd || smartHeroFraming {
      return .hero
    }
    if isLandscape {
      return .landscape
    }
    return .card
  }

  /// Upgrades known domestic & TMDB thumbnail URLs to full HD while preserving signed URLs.
  nonisolated static func upgradeImageUrlToHd(
    _ rawUrl: String,
    preferLandscape: Bool = false
  ) -> String {
    var clean = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { return "" }
    if clean.hasPrefix("//") {
      clean = "https:" + clean
    }
    if clean.contains("doubanio.com") {
      if clean.hasPrefix("http://") {
        clean = "https://" + clean.dropFirst("http://".count)
      }
      if clean.contains("qnmob3-sign.doubanio.com") && clean.contains("/view/photo/large/public/") {
        if let re = try? NSRegularExpression(pattern: #"/view/photo/large/public/(p\d+\.[a-zA-Z]+)"#, options: []),
           let m = re.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
           let r = Range(m.range(at: 1), in: clean) {
          let photoFile = String(clean[r])
          let segment = preferLandscape ? "l" : "l_ratio_poster"
          clean = "https://img3.doubanio.com/view/photo/\(segment)/public/\(photoFile)"
        }
      }
      clean = clean
        .replacingOccurrences(of: "/s_ratio_poster/", with: "/l_ratio_poster/")
        .replacingOccurrences(of: "/m_ratio_poster/", with: "/l_ratio_poster/")
        .replacingOccurrences(of: "/view/photo/raw/", with: "/view/photo/l/")
        .replacingOccurrences(of: "/view/photo/sqxs/", with: "/view/photo/l/")
        .replacingOccurrences(of: "/view/photo/small/", with: "/view/photo/l/")
        .replacingOccurrences(of: "/view/photo/medium/", with: "/view/photo/l/")
        .replacingOccurrences(of: "/view/photo/s/", with: "/view/photo/l/")
        .replacingOccurrences(of: "/view/photo/m/", with: "/view/photo/l/")
        .replacingOccurrences(of: "/view/photo/spic/", with: "/view/photo/lpic/")
        .replacingOccurrences(of: "/view/photo/mpic/", with: "/view/photo/lpic/")
        .replacingOccurrences(of: "/view/subject/s/", with: "/view/subject/l/")
        .replacingOccurrences(of: "/view/subject/m/", with: "/view/subject/l/")
        .replacingOccurrences(of: "://img9.doubanio.com/", with: "://img3.doubanio.com/")
      if !clean.contains("qnmob") && clean.lowercased().hasSuffix(".webp") {
        clean = String(clean.dropLast(5)) + ".jpg"
      }
    } else if preferLandscape
      && (clean.contains("/t/p/w300/") || clean.contains("/t/p/w780/") || clean.contains("/t/p/w1280/")) {
      // On Retina macOS (2880-5120px wide), TMDB w1280 (720p, often 32-100KB re-compressed)
      // visibly blurs when scaled 2.5-3x into Hero/Detail banners. Request /t/p/original
      // (typically 1920x1080 or 3840x2160) with a 12MB safety cap and automatic w1280 fallback.
      clean = clean
        .replacingOccurrences(of: "/t/p/w300/", with: "/t/p/original/")
        .replacingOccurrences(of: "/t/p/w780/", with: "/t/p/original/")
        .replacingOccurrences(of: "/t/p/w1280/", with: "/t/p/original/")
    } else if !preferLandscape
      && (clean.contains("/t/p/w300/") || clean.contains("/t/p/w342/") || clean.contains("/t/p/w500/")) {
      clean = clean
        .replacingOccurrences(of: "/t/p/w300/", with: "/t/p/w780/")
        .replacingOccurrences(of: "/t/p/w342/", with: "/t/p/w780/")
        .replacingOccurrences(of: "/t/p/w500/", with: "/t/p/w780/")
    } else if clean.contains("hdslb.com") || clean.contains("biliimg.com") {
      if clean.hasPrefix("http://") {
        clean = "https://" + clean.dropFirst("http://".count)
      }
      if let atIdx = clean.range(of: "@") {
        let suffix = clean[atIdx.lowerBound...]
        if suffix.contains("w_") || suffix.contains("h_") || suffix.hasSuffix(".webp") || suffix.hasSuffix(".jpg") {
          clean = String(clean[..<atIdx.lowerBound])
        }
      }
    } else if clean.contains("puui.qpic.cn") || clean.contains("vpic.video.qq.com") {
      clean = clean.replacingOccurrences(
        of: #"/(?:160|220|260|332|350|496)(?=(?:\?|$))"#,
        with: "/0",
        options: .regularExpression
      )
    } else if clean.contains("iqiyipic.com") {
      clean = clean.replacingOccurrences(
        of: #"(?i)_\d{2,4}_\d{2,4}(?=\.(?:jpg|jpeg|webp|png)(?:\?|$))"#,
        with: "",
        options: .regularExpression
      )
    } else if let qIdx = clean.firstIndex(of: "?") {
      let query = String(clean[clean.index(after: qIdx)...])
      let lowerQ = query.lowercased()
      let isResizeOnly = (lowerQ.contains("x-oss-process=image/resize")
        || lowerQ.hasPrefix("imageview2/")
        || lowerQ.hasPrefix("imagemogr2/"))
        && !lowerQ.contains("signature")
        && !lowerQ.contains("sign=")
        && !lowerQ.contains("token=")
        && !lowerQ.contains("expires=")
        && !lowerQ.contains("ossaccesskeyid=")
      if isResizeOnly {
        clean = String(clean[..<qIdx])
      }
    }
    return clean
  }

  /// Strips TVBox inline header suffixes and normalizes CDN variants so card/detail/hero share cache hits.
  nonisolated static func normalizeUrlKey(_ rawUrl: String) -> String {
    var clean = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { return "" }
    if clean.hasPrefix("//") {
      clean = "https:" + clean
    }
    for marker in ["@Referer=", "@referer=", "@User-Agent=", "@user-agent=", "@Cookie=", "@cookie=", "|Referer=", "|User-Agent="] {
      if let range = clean.range(of: marker) {
        clean = String(clean[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        break
      }
    }
    return upgradeImageUrlToHd(clean, preferLandscape: false)
  }

  nonisolated static func normalizedColorKey(
    siteKey: String,
    videoId: String,
    title: String,
    rawUrl: String
  ) -> String {
    let sk = siteKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let vid = videoId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let u = normalizeUrlKey(rawUrl)
    return "c|\(sk)|\(vid)|\(t)|\(u)"
  }

  func cacheKey(
    urlString: String,
    title: String = "",
    year: String = "",
    preferHd: Bool = false,
    isLandscape: Bool = false,
    tier: MarcoPosterDecodeTier? = nil
  ) -> String {
    let u = Self.normalizeUrlKey(urlString)
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let y = year.trimmingCharacters(in: .whitespacesAndNewlines)
    let resolvedTier = tier ?? Self.recommendedTier(preferHd: preferHd, isLandscape: isLandscape)
    let mode = isLandscape ? "L" : (preferHd ? "H" : "P")
    return "\(mode)|\(resolvedTier.rawValue)|\(u)|\(t)|\(y)"
  }

  private func primarySlotKey(
    rawUrl: String,
    title: String = "",
    year: String = "",
    isLandscape: Bool = false
  ) -> String {
    let norm = Self.normalizeUrlKey(rawUrl)
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let y = year.trimmingCharacters(in: .whitespacesAndNewlines)
    if isLandscape {
      if !t.isEmpty {
        return "backdrop_hd3|\(norm)|\(t)|\(y)"
      }
      return norm.isEmpty ? "backdrop_hd3||\(t)|\(y)" : "backdrop_hd3|\(norm)"
    }
    if !norm.isEmpty {
      return norm
    }
    return t.isEmpty ? "" : "title|\(t)|\(y)"
  }

  /// Synchronous O(1) memory lookup by raw URL + decode tier (also checks larger tiers for instant reuse).
  func cachedImageSync(
    rawUrl: String,
    tier: MarcoPosterDecodeTier = .card
  ) -> NSImage? {
    let norm = Self.normalizeUrlKey(rawUrl)
    guard !norm.isEmpty else { return nil }
    for candidate in tier.largerOrEqualTiers {
      if let hit = memoryLRU.get(MarcoPosterLRUKey(normalizedUrl: norm, tier: candidate.rawValue)) {
        return hit
      }
    }
    return nil
  }

  nonisolated static let imageSession: URLSession = {
    let config = URLSessionConfiguration.default
    config.httpMaximumConnectionsPerHost = 12
    config.timeoutIntervalForRequest = 10
    config.timeoutIntervalForResource = 20
    config.requestCachePolicy = .returnCacheDataElseLoad
    return URLSession(configuration: config)
  }()

  private nonisolated static func isLikelyDirectLandscapeUrl(_ rawUrl: String) -> Bool {
    let rawLower = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !rawLower.isEmpty else { return false }
    // Never treat portrait TMDB poster paths as direct landscape backdrops.
    if rawLower.contains("/t/p/w500/")
      || rawLower.contains("/t/p/w342/")
      || rawLower.contains("/t/p/w185/")
      || rawLower.contains("/t/p/w154/")
      || rawLower.contains("/t/p/w92/") {
      return false
    }
    let lower = upgradeImageUrlToHd(rawUrl, preferLandscape: true).lowercased()
    if lower.contains("/t/p/original/")
      || lower.contains("/t/p/w1280/")
      || lower.contains("/t/p/w780/")
      || lower.contains("/view/photo/l/public/")
      || lower.contains("hdslb.com")
      || lower.contains("biliimg.com") {
      return true
    }
    return lower.contains("backdrop") || lower.contains("fanart") || lower.contains("landscape")
  }

  /// Synchronous O(1) memory lookup with full poster context and optional smaller-tier instant preview.
  func cachedImageSync(
    rawUrl: String,
    title: String,
    year: String = "",
    preferHd: Bool = false,
    isLandscape: Bool = false,
    tier: MarcoPosterDecodeTier? = nil,
    allowSmallerFallback: Bool = false
  ) -> NSImage? {
    let resolvedTier = tier ?? Self.recommendedTier(preferHd: preferHd, isLandscape: isLandscape)
    let norm = Self.normalizeUrlKey(rawUrl)
    let slot = primarySlotKey(rawUrl: rawUrl, title: title, year: year, isLandscape: isLandscape)

    if !slot.isEmpty {
      for candidate in resolvedTier.largerOrEqualTiers {
        if let hit = memoryLRU.get(MarcoPosterLRUKey(normalizedUrl: slot, tier: candidate.rawValue)) {
          return hit
        }
      }
    }
    if isLandscape && !norm.isEmpty {
      let directBackdropKey = "backdrop_url|\(norm)"
      for candidate in resolvedTier.largerOrEqualTiers {
        if let hit = memoryLRU.get(MarcoPosterLRUKey(normalizedUrl: directBackdropKey, tier: candidate.rawValue)) {
          return hit
        }
      }
    }
    if !norm.isEmpty && norm != slot && !isLandscape {
      for candidate in resolvedTier.largerOrEqualTiers {
        if let hit = memoryLRU.get(MarcoPosterLRUKey(normalizedUrl: norm, tier: candidate.rawValue)) {
          return hit
        }
      }
    }
    if allowSmallerFallback && !isLandscape {
      for smaller in resolvedTier.fallbackSmallerTiers {
        if !slot.isEmpty,
           let hit = memoryLRU.get(MarcoPosterLRUKey(normalizedUrl: slot, tier: smaller.rawValue)) {
          return hit
        }
        if !norm.isEmpty && norm != slot,
           let hit = memoryLRU.get(MarcoPosterLRUKey(normalizedUrl: norm, tier: smaller.rawValue)) {
          return hit
        }
      }
    }
    return nil
  }

  /// Backwards-compatible wrapper forwarding to O(1) strong LRU lookup.
  func cachedImage(
    for urlString: String,
    title: String = "",
    year: String = "",
    preferHd: Bool = false,
    isLandscape: Bool = false
  ) -> NSImage? {
    cachedImageSync(
      rawUrl: urlString,
      title: title,
      year: year,
      preferHd: preferHd,
      isLandscape: isLandscape,
      tier: nil,
      allowSmallerFallback: false
    )
  }

  func clear() {
    memoryLRU.removeAll()
    colorLRU.removeAll()
    for task in inflight.values {
      task.cancel()
    }
    inflight.removeAll()
    let disk = diskCache
    Task.detached(priority: .utility) {
      disk.clearAll()
    }
  }

  // MARK: - Unified Normalized Dominant Color Dictionary

  func registerColorAliases(
    color: NSColor,
    siteKey: String,
    videoId: String,
    title: String,
    rawUrl: String,
    resolvedUrl: String? = nil
  ) {
    let composite = Self.normalizedColorKey(
      siteKey: siteKey,
      videoId: videoId,
      title: title,
      rawUrl: rawUrl
    )
    colorLRU.set(color, forKey: composite)

    let trimmedRaw = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let normRaw = Self.normalizeUrlKey(rawUrl)
    if !normRaw.isEmpty {
      colorLRU.set(color, forKey: normRaw)
    }
    if !trimmedRaw.isEmpty && trimmedRaw != normRaw {
      colorLRU.set(color, forKey: trimmedRaw)
    }

    if let resolved = resolvedUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !resolved.isEmpty {
      let normResolved = Self.normalizeUrlKey(resolved)
      if !normResolved.isEmpty {
        colorLRU.set(color, forKey: normResolved)
      }
      if resolved != normResolved {
        colorLRU.set(color, forKey: resolved)
      }
    }

    let siteAgnostic = Self.normalizedColorKey(siteKey: "", videoId: "", title: title, rawUrl: rawUrl)
    colorLRU.set(color, forKey: siteAgnostic)

    let trimmedVid = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedVid.isEmpty {
      let vidKey = Self.normalizedColorKey(siteKey: siteKey, videoId: trimmedVid, title: "", rawUrl: "")
      colorLRU.set(color, forKey: vidKey)
    }

    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedTitle.isEmpty {
      let titleKey = Self.normalizedColorKey(siteKey: "", videoId: "", title: trimmedTitle, rawUrl: "")
      colorLRU.set(color, forKey: titleKey)
    }
  }

  func cachedDominantColor(
    siteKey: String,
    videoId: String,
    title: String,
    rawUrl: String
  ) -> NSColor? {
    let composite = Self.normalizedColorKey(
      siteKey: siteKey,
      videoId: videoId,
      title: title,
      rawUrl: rawUrl
    )
    if let hit = colorLRU.get(composite) {
      return hit
    }
    let normRaw = Self.normalizeUrlKey(rawUrl)
    if !normRaw.isEmpty, let hit = colorLRU.get(normRaw) {
      return hit
    }
    let trimmedRaw = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedRaw.isEmpty && trimmedRaw != normRaw, let hit = colorLRU.get(trimmedRaw) {
      return hit
    }
    let siteAgnostic = Self.normalizedColorKey(siteKey: "", videoId: "", title: title, rawUrl: rawUrl)
    if let hit = colorLRU.get(siteAgnostic) {
      return hit
    }
    let trimmedVid = videoId.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedVid.isEmpty {
      let vidKey = Self.normalizedColorKey(siteKey: siteKey, videoId: trimmedVid, title: "", rawUrl: "")
      if let hit = colorLRU.get(vidKey) {
        return hit
      }
    }
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmedTitle.isEmpty {
      let titleKey = Self.normalizedColorKey(siteKey: "", videoId: "", title: trimmedTitle, rawUrl: "")
      if let hit = colorLRU.get(titleKey) {
        return hit
      }
    }
    return nil
  }

  func cachedDominantColor(for key: String) -> NSColor? {
    if let hit = colorLRU.get(key) {
      return hit
    }
    let norm = Self.normalizeUrlKey(key)
    if !norm.isEmpty, let hit = colorLRU.get(norm) {
      return hit
    }
    return nil
  }

  /// Extracts a vibrant atmospheric cinema color off the main thread for silky 120fps scrolling.
  func extractDominantColorAsync(
    for key: String,
    image: NSImage,
    siteKey: String = "",
    videoId: String = "",
    title: String = "",
    rawUrl: String = ""
  ) async -> NSColor {
    if !rawUrl.isEmpty || !title.isEmpty || !videoId.isEmpty {
      if let hit = cachedDominantColor(siteKey: siteKey, videoId: videoId, title: title, rawUrl: rawUrl) {
        return hit
      }
    }
    if let cached = colorLRU.get(key) {
      return cached
    }
    let fallback = NSColor(calibratedRed: 0.18, green: 0.34, blue: 0.62, alpha: 1.0)
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
      return fallback
    }
    let rgba: (r: CGFloat, g: CGFloat, b: CGFloat)? = await Task.detached(priority: .utility) {
      Self.sampleDominantRgb(from: cgImage)
    }.value
    guard let rgb = rgba else {
      return fallback
    }
    let tuned = Self.tuneCinemaDominantColor(from: rgb)
    colorLRU.set(tuned, forKey: key)
    if !rawUrl.isEmpty || !title.isEmpty || !videoId.isEmpty {
      registerColorAliases(
        color: tuned,
        siteKey: siteKey,
        videoId: videoId,
        title: title,
        rawUrl: rawUrl
      )
    }
    return tuned
  }

  /// Synchronous wrapper retained for compatibility; prefers cached color.
  func dominantColor(for key: String, image: NSImage) -> NSColor {
    if let cached = colorLRU.get(key) {
      return cached
    }
    let fallback = NSColor(calibratedRed: 0.18, green: 0.34, blue: 0.62, alpha: 1.0)
    guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
          let rgb = Self.sampleDominantRgb(from: cgImage) else {
      return fallback
    }
    let tuned = Self.tuneCinemaDominantColor(from: rgb)
    colorLRU.set(tuned, forKey: key)
    return tuned
  }

  /// Resolves or extracts a poster's dominant color asynchronously from memory, disk, or thumbnail fetch.
  func fetchOrExtractDominantColor(
    siteKey: String,
    videoId: String,
    title: String,
    rawUrl: String
  ) async -> NSColor? {
    if let hit = cachedDominantColor(siteKey: siteKey, videoId: videoId, title: title, rawUrl: rawUrl) {
      return hit
    }
    if let img = cachedImageSync(
      rawUrl: rawUrl,
      title: title,
      preferHd: false,
      isLandscape: false,
      tier: .card,
      allowSmallerFallback: true
    ) {
      let key = Self.normalizedColorKey(siteKey: siteKey, videoId: videoId, title: title, rawUrl: rawUrl)
      return await extractDominantColorAsync(
        for: key,
        image: img,
        siteKey: siteKey,
        videoId: videoId,
        title: title,
        rawUrl: rawUrl
      )
    }
    let _ = await load(
      urlString: rawUrl,
      title: title,
      videoId: videoId,
      siteKey: siteKey,
      preferHd: false,
      isLandscape: false,
      tier: .card
    )
    return cachedDominantColor(siteKey: siteKey, videoId: videoId, title: title, rawUrl: rawUrl)
  }

  // MARK: - Off-Main ImageIO Thumbnail Decode & Vibrant Cinema Color Sampling

  private nonisolated static func decodeThumbnailImageIO(
    data: Data,
    maxPixelSize: Int
  ) -> MarcoDecodedPosterPayload? {
    guard data.count > 256 else { return nil }
    let sourceOpts: [CFString: Any] = [
      kCGImageSourceShouldCache: false,
    ]
    guard let source = CGImageSourceCreateWithData(data as CFData, sourceOpts as CFDictionary) else {
      return nil
    }
    let clampedMax = max(64, maxPixelSize)
    var cgImage: CGImage?
    if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
      let srcW = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
      let srcH = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
      let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
      let maxDim = max(srcW, srcH)
      // Decode full native pixels directly without thumbnail resampler softening whenever
      // the source already fits within the requested tier and needs no EXIF rotation.
      if maxDim >= 32 && maxDim <= clampedMax && orientation == 1 {
        let fullOpts: [CFString: Any] = [
          kCGImageSourceShouldCacheImmediately: true,
        ]
        cgImage = CGImageSourceCreateImageAtIndex(source, 0, fullOpts as CFDictionary)
      }
    }
    if cgImage == nil {
      let thumbOpts: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceShouldCacheImmediately: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: clampedMax,
      ]
      cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary)
    }
    guard let decodedImage = cgImage else {
      return nil
    }
    if decodedImage.width < 32 || decodedImage.height < 32 {
      return nil
    }
    let rgb = sampleDominantRgb(from: decodedImage)
    return MarcoDecodedPosterPayload(
      cgImage: decodedImage,
      width: decodedImage.width,
      height: decodedImage.height,
      dominantRgb: rgb
    )
  }

  private nonisolated static func tuneCinemaDominantColor(
    from rgb: (r: CGFloat, g: CGFloat, b: CGFloat)
  ) -> NSColor {
    let baseColor = NSColor(srgbRed: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1.0)
    var h: CGFloat = 0
    var s: CGFloat = 0
    var br: CGFloat = 0
    var al: CGFloat = 1
    baseColor.getHue(&h, saturation: &s, brightness: &br, alpha: &al)
    return NSColor(
      calibratedHue: h,
      saturation: min(0.88, max(0.46, s * 1.32)),
      brightness: min(0.72, max(0.38, br * 1.12)),
      alpha: 1.0
    )
  }

  private nonisolated static func sampleDominantRgb(from cgImage: CGImage) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
    let side = 12
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
    let rendered = pixels.withUnsafeMutableBytes { ptr -> Bool in
      guard let base = ptr.baseAddress,
            let ctx = CGContext(
              data: base,
              width: side,
              height: side,
              bitsPerComponent: 8,
              bytesPerRow: side * 4,
              space: colorSpace,
              bitmapInfo: bitmapInfo
            ) else {
        return false
      }
      ctx.interpolationQuality = .medium
      ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
      return true
    }
    guard rendered else { return nil }

    var weightedR: CGFloat = 0
    var weightedG: CGFloat = 0
    var weightedB: CGFloat = 0
    var totalWeight: CGFloat = 0

    for idx in stride(from: 0, to: pixels.count, by: 4) {
      let a = CGFloat(pixels[idx + 3]) / 255.0
      if a < 0.2 { continue }
      let r = CGFloat(pixels[idx]) / 255.0
      let g = CGFloat(pixels[idx + 1]) / 255.0
      let b = CGFloat(pixels[idx + 2]) / 255.0
      let maxC = max(r, max(g, b))
      let minC = min(r, min(g, b))
      let sat = maxC > 0.01 ? (maxC - minC) / maxC : 0
      let luma = 0.299 * r + 0.587 * g + 0.114 * b
      let lumaBias: CGFloat = (luma > 0.09 && luma < 0.87) ? 1.0 : 0.20
      let weight = (0.20 + sat * 2.35) * lumaBias * a
      weightedR += r * weight
      weightedG += g * weight
      weightedB += b * weight
      totalWeight += weight
    }

    guard totalWeight > 0.001 else { return nil }
    return (weightedR / totalWeight, weightedG / totalWeight, weightedB / totalWeight)
  }

  private func sanitizeAndUpgradeRequest(
    rawUrl: String,
    extraHeaders: [String: String],
    preferLandscape: Bool = false
  ) -> (url: URL, headers: [String: String], fallbackUrl: URL?)? {
    var clean = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    if clean.isEmpty { return nil }
    if clean.hasPrefix("//") {
      clean = "https:" + clean
    }
    let lowerPrefix = clean.lowercased()
    if lowerPrefix.hasPrefix("catpaw://") || lowerPrefix.hasPrefix("emby://") {
      return nil
    }

    var mergedHeaders = extraHeaders
    // Strip TVBox inline @Referer=... / @User-Agent=... / @Cookie=... or |Referer=... suffixes
    for marker in ["@Referer=", "@referer=", "@User-Agent=", "@user-agent=", "@Cookie=", "@cookie=", "|Referer=", "|User-Agent="] {
      if let range = clean.range(of: marker) {
        let tail = String(clean[range.lowerBound...])
        clean = String(clean[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTail = tail.replacingOccurrences(of: "|", with: "@")
        let parts = normalizedTail.components(separatedBy: "@").filter { !$0.isEmpty }
        for part in parts {
          if let eq = part.firstIndex(of: "=") {
            let k = String(part[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines)
            let v = String(part[part.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !k.isEmpty && !v.isEmpty {
              mergedHeaders[k] = v
            }
          }
        }
        break
      }
    }

    // Upgrade known domestic & TMDB CDNs to crisp HTTPS HD (Retina /original for TMDB backdrops)
    clean = Self.upgradeImageUrlToHd(clean, preferLandscape: preferLandscape)

    let resolvedUrl: URL? = URL(string: clean) ?? {
      if let encoded = clean.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) {
        return URL(string: encoded)
      }
      return nil
    }()
    guard let url = resolvedUrl,
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https" else {
      return nil
    }

    let fallbackUrl: URL? = {
      let abs = url.absoluteString
      if preferLandscape && abs.contains("/t/p/original/") {
        return URL(string: abs.replacingOccurrences(of: "/t/p/original/", with: "/t/p/w1280/"))
      }
      if !preferLandscape && abs.contains("/t/p/w780/") {
        return URL(string: abs.replacingOccurrences(of: "/t/p/w780/", with: "/t/p/w500/"))
      }
      return nil
    }()

    let host = url.host?.lowercased() ?? ""
    if host.hasSuffix("doubanio.com") || host.hasSuffix("douban.com") {
      if mergedHeaders["Referer"] == nil {
        mergedHeaders["Referer"] = "https://movie.douban.com/"
      }
      if mergedHeaders["Cookie"] == nil {
        mergedHeaders["Cookie"] = doubanBidCookie
      }
    } else if host.hasSuffix("hdslb.com") || host.hasSuffix("bilibili.com") || host.hasSuffix("biliimg.com") {
      if mergedHeaders["Referer"] == nil {
        mergedHeaders["Referer"] = "https://www.bilibili.com/"
      }
    } else if host.hasSuffix("sinaimg.cn") || host.hasSuffix("weibo.cn") {
      if mergedHeaders["Referer"] == nil {
        mergedHeaders["Referer"] = "https://weibo.com/"
      }
    } else if mergedHeaders["Referer"] == nil, !host.isEmpty {
      mergedHeaders["Referer"] = "\(scheme)://\(host)/"
    }

    return (url, mergedHeaders, fallbackUrl)
  }

  private nonisolated static func fetchDirectNetworkData(
    url: URL,
    headers: [String: String],
    maxBytes: Int = 12 * 1024 * 1024,
    timeoutInterval: TimeInterval = 10
  ) async -> Data? {
    var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: timeoutInterval)
    request.setValue(
      "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_5) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15",
      forHTTPHeaderField: "User-Agent"
    )
    request.setValue("image/avif,image/webp,image/apng,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
    for (k, v) in headers {
      request.setValue(v, forHTTPHeaderField: k)
    }
    do {
      let (data, response) = try await Self.imageSession.data(for: request)
      if let http = response as? HTTPURLResponse {
        if !(200...299).contains(http.statusCode) {
          return nil
        }
        if http.expectedContentLength > Int64(maxBytes) {
          return nil
        }
      }
      guard data.count > 256, data.count <= maxBytes else { return nil }
      return data
    } catch {
      return nil
    }
  }

  private func resolveHeadlessCoreFilePath(
    urlString: String,
    title: String,
    year: String,
    videoId: String,
    siteKey: String,
    preferHd: Bool,
    isLandscape: Bool
  ) async -> String? {
    let rpcMethod = isLandscape ? "resolveHeroBackdrop" : "resolvePoster"
    let params: [String: Any] = [
      "url": urlString,
      "title": title,
      "year": year,
      "videoId": videoId,
      "siteKey": siteKey,
      "preferHd": preferHd,
    ]
    for attempt in 0..<2 {
      guard let store = MarcoAppStore.shared else {
        try? await Task.sleep(nanoseconds: 220_000_000)
        continue
      }
      if attempt == 0 && !store.isBootstrapped {
        try? await Task.sleep(nanoseconds: 180_000_000)
      }
      if let res: MarcoBridgePosterFileRes = try? await store.bridge.call(rpcMethod, params: params) {
        let path = res.filePath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !path.isEmpty {
          return path
        }
      }
      if store.isBootstrapped {
        break
      }
    }
    return nil
  }

  private func commitDecodedPoster(
    _ payload: MarcoDecodedPosterPayload,
    slotKey: String,
    normalizedUrl: String,
    rawUrl: String,
    resolvedUrl: String?,
    siteKey: String,
    videoId: String,
    title: String,
    cacheKey: String,
    tier: MarcoPosterDecodeTier,
    isLandscape: Bool
  ) -> NSImage {
    let image = NSImage(
      cgImage: payload.cgImage,
      size: NSSize(width: payload.width, height: payload.height)
    )
    if !slotKey.isEmpty {
      memoryLRU.set(image, forKey: MarcoPosterLRUKey(normalizedUrl: slotKey, tier: tier.rawValue))
    }
    if isLandscape && !normalizedUrl.isEmpty && image.size.width > image.size.height * 1.15 {
      memoryLRU.set(image, forKey: MarcoPosterLRUKey(normalizedUrl: "backdrop_url|\(normalizedUrl)", tier: tier.rawValue))
    }
    if !isLandscape && !normalizedUrl.isEmpty && normalizedUrl != slotKey {
      memoryLRU.set(image, forKey: MarcoPosterLRUKey(normalizedUrl: normalizedUrl, tier: tier.rawValue))
    }
    if let rgb = payload.dominantRgb {
      let color = Self.tuneCinemaDominantColor(from: rgb)
      colorLRU.set(color, forKey: cacheKey)
      registerColorAliases(
        color: color,
        siteKey: siteKey,
        videoId: videoId,
        title: title,
        rawUrl: rawUrl,
        resolvedUrl: resolvedUrl
      )
    }
    return image
  }

  private func fetchDirectDecoded(
    req: (url: URL, headers: [String: String], fallbackUrl: URL?)?,
    maxPixels: Int,
    diskKey: String,
    normUrl: String,
    isLandscape: Bool
  ) async -> (MarcoDecodedPosterPayload, String)? {
    guard let req = req else { return nil }
    let reqUrl = req.url
    let reqHeaders = req.headers
    let reqFallback = req.fallbackUrl
    let disk = self.diskCache
    let result: (MarcoDecodedPosterPayload, String)? = await Task.detached(priority: .userInitiated) {
      let primaryTimeout: TimeInterval = reqFallback != nil ? 6.0 : 10.0
      if let data = await Self.fetchDirectNetworkData(
        url: reqUrl,
        headers: reqHeaders,
        maxBytes: 12 * 1024 * 1024,
        timeoutInterval: primaryTimeout
      ), let payload = Self.decodeThumbnailImageIO(data: data, maxPixelSize: maxPixels) {
        disk.writeData(data, for: diskKey)
        if !isLandscape && !normUrl.isEmpty && normUrl != diskKey {
          disk.writeData(data, for: normUrl)
        }
        return (payload, reqUrl.absoluteString)
      }
      if let fallback = reqFallback,
         let data = await Self.fetchDirectNetworkData(
           url: fallback,
           headers: reqHeaders,
           maxBytes: 12 * 1024 * 1024,
           timeoutInterval: 8.0
         ),
         let payload = Self.decodeThumbnailImageIO(data: data, maxPixelSize: maxPixels) {
        disk.writeData(data, for: diskKey)
        if !isLandscape && !normUrl.isEmpty && normUrl != diskKey {
          disk.writeData(data, for: normUrl)
        }
        return (payload, fallback.absoluteString)
      }
      return nil
    }.value
    return result
  }

  private func fetchCoreDecoded(
    urlString: String,
    title: String,
    year: String,
    videoId: String,
    siteKey: String,
    preferHd: Bool,
    isLandscape: Bool,
    maxPixels: Int,
    diskKey: String
  ) async -> MarcoDecodedPosterPayload? {
    guard let filePath = await resolveHeadlessCoreFilePath(
      urlString: urlString,
      title: title,
      year: year,
      videoId: videoId,
      siteKey: siteKey,
      preferHd: preferHd,
      isLandscape: isLandscape
    ) else {
      return nil
    }
    let disk = self.diskCache
    return await Task.detached(priority: .userInitiated) {
      let fileUrl = URL(fileURLWithPath: filePath)
      guard let data = try? Data(contentsOf: fileUrl, options: .mappedIfSafe),
            let payload = Self.decodeThumbnailImageIO(data: data, maxPixelSize: maxPixels) else {
        return nil
      }
      disk.writeData(data, for: diskKey)
      return payload
    }.value
  }

  func load(
    urlString: String,
    headers: [String: String] = [:],
    title: String = "",
    year: String = "",
    videoId: String = "",
    siteKey: String = "",
    preferHd: Bool = false,
    isLandscape: Bool = false,
    tier: MarcoPosterDecodeTier? = nil
  ) async -> NSImage? {
    let trimmedUrl = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedYear = year.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedUrl.isEmpty || !trimmedTitle.isEmpty else { return nil }

    let resolvedTier = tier ?? Self.recommendedTier(preferHd: preferHd, isLandscape: isLandscape)
    let key = cacheKey(
      urlString: trimmedUrl,
      title: trimmedTitle,
      year: trimmedYear,
      preferHd: preferHd,
      isLandscape: isLandscape,
      tier: resolvedTier
    )
    if let hit = cachedImageSync(
      rawUrl: trimmedUrl,
      title: trimmedTitle,
      year: trimmedYear,
      preferHd: preferHd,
      isLandscape: isLandscape,
      tier: resolvedTier,
      allowSmallerFallback: false
    ) {
      return hit
    }
    if let existing = inflight[key] {
      return await existing.value
    }

    let normUrl = Self.normalizeUrlKey(trimmedUrl)
    let slot = primarySlotKey(
      rawUrl: trimmedUrl,
      title: trimmedTitle,
      year: trimmedYear,
      isLandscape: isLandscape
    )
    let diskKey = slot.isEmpty ? key : slot
    let disk = self.diskCache
    let directReq = sanitizeAndUpgradeRequest(
      rawUrl: trimmedUrl,
      extraHeaders: headers,
      preferLandscape: isLandscape
    )
    let maxPixels = resolvedTier.rawValue
    let minWideWidth = resolvedTier.minLandscapeWidth

    let task = Task<NSImage?, Never> { @MainActor [weak self] in
      // 1. Fast path: persistent SHA-256 disk cache + off-main ImageIO thumbnail decode
      let diskPayload: MarcoDecodedPosterPayload? = await Task.detached(priority: .userInitiated) {
        guard let diskData = disk.readData(for: diskKey) else { return nil }
        return Self.decodeThumbnailImageIO(data: diskData, maxPixelSize: maxPixels)
      }.value

      if let payload = diskPayload, let self = self {
        let diskMeetsLandscapeHd = !isLandscape
          || (Double(payload.width) > Double(payload.height) * 1.15 && payload.width >= minWideWidth)
        if diskMeetsLandscapeHd {
          return self.commitDecodedPoster(
            payload,
            slotKey: slot,
            normalizedUrl: normUrl,
            rawUrl: trimmedUrl,
            resolvedUrl: directReq?.url.absoluteString,
            siteKey: siteKey,
            videoId: videoId,
            title: trimmedTitle,
            cacheKey: key,
            tier: resolvedTier,
            isLandscape: isLandscape
          )
        }
      }

      guard let self = self else { return nil }

      if isLandscape {
        var lowResDirectFallback: (payload: MarcoDecodedPosterPayload, resolved: String)? = nil
        if directReq != nil, Self.isLikelyDirectLandscapeUrl(trimmedUrl),
           let (directLandscape, resolved) = await self.fetchDirectDecoded(
             req: directReq,
             maxPixels: maxPixels,
             diskKey: diskKey,
             normUrl: normUrl,
             isLandscape: true
           ),
           Double(directLandscape.width) > Double(directLandscape.height) * 1.15 {
          if directLandscape.width >= minWideWidth {
            return self.commitDecodedPoster(
              directLandscape,
              slotKey: slot,
              normalizedUrl: normUrl,
              rawUrl: trimmedUrl,
              resolvedUrl: resolved,
              siteKey: siteKey,
              videoId: videoId,
              title: trimmedTitle,
              cacheKey: key,
              tier: resolvedTier,
              isLandscape: true
            )
          }
          lowResDirectFallback = (directLandscape, resolved)
        }
        if let landscapePayload = await self.fetchCoreDecoded(
          urlString: trimmedUrl,
          title: trimmedTitle,
          year: trimmedYear,
          videoId: videoId,
          siteKey: siteKey,
          preferHd: true,
          isLandscape: true,
          maxPixels: maxPixels,
          diskKey: diskKey
        ) {
          let coreIsLandscape = Double(landscapePayload.width) > Double(landscapePayload.height) * 1.15
          let directPixels = lowResDirectFallback.map { $0.payload.width * $0.payload.height } ?? 0
          let corePixels = landscapePayload.width * landscapePayload.height
          if coreIsLandscape && (corePixels >= directPixels || landscapePayload.width >= minWideWidth) {
            return self.commitDecodedPoster(
              landscapePayload,
              slotKey: slot,
              normalizedUrl: normUrl,
              rawUrl: trimmedUrl,
              resolvedUrl: nil,
              siteKey: siteKey,
              videoId: videoId,
              title: trimmedTitle,
              cacheKey: key,
              tier: resolvedTier,
              isLandscape: true
            )
          }
          if let lowRes = lowResDirectFallback {
            return self.commitDecodedPoster(
              lowRes.payload,
              slotKey: slot,
              normalizedUrl: normUrl,
              rawUrl: trimmedUrl,
              resolvedUrl: lowRes.resolved,
              siteKey: siteKey,
              videoId: videoId,
              title: trimmedTitle,
              cacheKey: key,
              tier: resolvedTier,
              isLandscape: true
            )
          }
          return self.commitDecodedPoster(
            landscapePayload,
            slotKey: slot,
            normalizedUrl: normUrl,
            rawUrl: trimmedUrl,
            resolvedUrl: nil,
            siteKey: siteKey,
            videoId: videoId,
            title: trimmedTitle,
            cacheKey: key,
            tier: resolvedTier,
            isLandscape: true
          )
        }
        if let lowRes = lowResDirectFallback {
          return self.commitDecodedPoster(
            lowRes.payload,
            slotKey: slot,
            normalizedUrl: normUrl,
            rawUrl: trimmedUrl,
            resolvedUrl: lowRes.resolved,
            siteKey: siteKey,
            videoId: videoId,
            title: trimmedTitle,
            cacheKey: key,
            tier: resolvedTier,
            isLandscape: true
          )
        }
        if let (fallbackPayload, resolved) = await self.fetchDirectDecoded(
          req: directReq,
          maxPixels: maxPixels,
          diskKey: diskKey,
          normUrl: normUrl,
          isLandscape: true
        ) {
          return self.commitDecodedPoster(
            fallbackPayload,
            slotKey: slot,
            normalizedUrl: normUrl,
            rawUrl: trimmedUrl,
            resolvedUrl: resolved,
            siteKey: siteKey,
            videoId: videoId,
            title: trimmedTitle,
            cacheKey: key,
            tier: resolvedTier,
            isLandscape: true
          )
        }
        return nil
      }

      if !preferHd,
         let (directPayload, resolved) = await self.fetchDirectDecoded(
           req: directReq,
           maxPixels: maxPixels,
           diskKey: diskKey,
           normUrl: normUrl,
           isLandscape: false
         ) {
        return self.commitDecodedPoster(
          directPayload,
          slotKey: slot,
          normalizedUrl: normUrl,
          rawUrl: trimmedUrl,
          resolvedUrl: resolved,
          siteKey: siteKey,
          videoId: videoId,
          title: trimmedTitle,
          cacheKey: key,
          tier: resolvedTier,
          isLandscape: false
        )
      }

      if let corePayload = await self.fetchCoreDecoded(
        urlString: trimmedUrl,
        title: trimmedTitle,
        year: trimmedYear,
        videoId: videoId,
        siteKey: siteKey,
        preferHd: preferHd,
        isLandscape: false,
        maxPixels: maxPixels,
        diskKey: diskKey
      ) {
        return self.commitDecodedPoster(
          corePayload,
          slotKey: slot,
          normalizedUrl: normUrl,
          rawUrl: trimmedUrl,
          resolvedUrl: directReq?.url.absoluteString,
          siteKey: siteKey,
          videoId: videoId,
          title: trimmedTitle,
          cacheKey: key,
          tier: resolvedTier,
          isLandscape: false
        )
      }

      if preferHd,
         let (fallbackPayload, resolved) = await self.fetchDirectDecoded(
           req: directReq,
           maxPixels: maxPixels,
           diskKey: diskKey,
           normUrl: normUrl,
           isLandscape: false
         ) {
        return self.commitDecodedPoster(
          fallbackPayload,
          slotKey: slot,
          normalizedUrl: normUrl,
          rawUrl: trimmedUrl,
          resolvedUrl: resolved,
          siteKey: siteKey,
          videoId: videoId,
          title: trimmedTitle,
          cacheKey: key,
          tier: resolvedTier,
          isLandscape: false
        )
      }
      return nil
    }

    inflight[key] = task
    let result = await task.value
    inflight[key] = nil
    return result
  }

  /// Pre-warms newly resolved TMDB / clean HD poster and 16:9 backdrop URLs into memory LRU and disk cache.
  func prewarmTmdbArtwork(
    posterUrl: String,
    backdropUrl: String,
    backdropHeaders: [String: String] = [:],
    title: String = "",
    year: String = "",
    videoId: String = "",
    siteKey: String = ""
  ) {
    let cleanPoster = posterUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanBackdrop = backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanYear = year.trimmingCharacters(in: .whitespacesAndNewlines)

    if !cleanPoster.isEmpty,
       cachedImageSync(rawUrl: cleanPoster, title: cleanTitle, year: cleanYear, tier: .card) == nil {
      Task(priority: .utility) { @MainActor [weak self] in
        _ = await self?.load(
          urlString: cleanPoster,
          title: cleanTitle,
          year: cleanYear,
          videoId: videoId,
          siteKey: siteKey,
          preferHd: false,
          isLandscape: false,
          tier: .card
        )
      }
    }

    if !cleanBackdrop.isEmpty {
      let backdropNorm = Self.normalizeUrlKey(cleanBackdrop)
      let backdropSlot = primarySlotKey(
        rawUrl: cleanBackdrop,
        title: cleanTitle,
        year: cleanYear,
        isLandscape: true
      )
      let posterLinkedSlot = cleanPoster.isEmpty
        ? backdropSlot
        : primarySlotKey(
            rawUrl: cleanPoster,
            title: cleanTitle,
            year: cleanYear,
            isLandscape: true
          )
      let alreadyWarm = cachedImageSync(
        rawUrl: cleanBackdrop,
        title: cleanTitle,
        year: cleanYear,
        preferHd: true,
        isLandscape: true,
        tier: .hero,
        allowSmallerFallback: false
      ) != nil
      if !alreadyWarm {
        Task(priority: .userInitiated) { @MainActor [weak self] in
          guard let self = self,
                let req = self.sanitizeAndUpgradeRequest(
                  rawUrl: cleanBackdrop,
                  extraHeaders: backdropHeaders,
                  preferLandscape: true
                ) else {
            return
          }
          let diskKey = backdropSlot.isEmpty ? backdropNorm : backdropSlot
          guard let (payload, resolved) = await self.fetchDirectDecoded(
            req: req,
            maxPixels: MarcoPosterDecodeTier.hero.rawValue,
            diskKey: diskKey,
            normUrl: backdropNorm,
            isLandscape: true
          ) else {
            return
          }
          let candidateImage = NSImage(
            cgImage: payload.cgImage,
            size: NSSize(width: payload.width, height: payload.height)
          )
          // Strictly validate true HD widescreen dimensions before committing into the Hero landscape slot.
          guard candidateImage.size.width > candidateImage.size.height * 1.15,
                payload.width >= MarcoPosterDecodeTier.hero.minLandscapeWidth else {
            return
          }
          let cacheKey = self.cacheKey(
            urlString: cleanBackdrop,
            title: cleanTitle,
            year: cleanYear,
            preferHd: true,
            isLandscape: true,
            tier: .hero
          )
          let image = self.commitDecodedPoster(
            payload,
            slotKey: backdropSlot,
            normalizedUrl: backdropNorm,
            rawUrl: cleanBackdrop,
            resolvedUrl: resolved,
            siteKey: siteKey,
            videoId: videoId,
            title: cleanTitle,
            cacheKey: cacheKey,
            tier: .hero,
            isLandscape: true
          )
          if !posterLinkedSlot.isEmpty && posterLinkedSlot != backdropSlot {
            self.memoryLRU.set(image, forKey: MarcoPosterLRUKey(normalizedUrl: posterLinkedSlot, tier: MarcoPosterDecodeTier.hero.rawValue))
          }
          if !backdropNorm.isEmpty {
            self.memoryLRU.set(image, forKey: MarcoPosterLRUKey(normalizedUrl: "backdrop_url|\(backdropNorm)", tier: MarcoPosterDecodeTier.hero.rawValue))
            self.memoryLRU.set(image, forKey: MarcoPosterLRUKey(normalizedUrl: backdropNorm, tier: MarcoPosterDecodeTier.hero.rawValue))
          }
        }
      }
    }
  }
}

// MARK: - Pure Native iPhone-Parity Transparent PNG ClearLogo Engine (ImageIO + CoreGraphics + Dual-Channel Racing)

struct MarcoClearLogoEntry {
  let image: NSImage
  let averageLuminance: CGFloat
  let pixelWidth: Int
  let pixelHeight: Int
  let sourceUrl: String
  let tier: Int
}

private struct MarcoDecodedClearLogoPayload: @unchecked Sendable {
  let cgImage: CGImage
  let width: Int
  let height: Int
  let averageLuminance: CGFloat
  let sourceUrl: String
  let tier: Int
}

private struct MarcoTrimmedClearLogoResult: Sendable {
  let payload: MarcoDecodedClearLogoPayload
  let pngData: Data
}

private final class MarcoClearLogoTmdbCircuit: @unchecked Sendable {
  private let lock = NSLock()
  private var openUntilByHost: [String: Date] = [:]
  private let cooldownSeconds: TimeInterval = 900.0

  func isOpen(for host: String) -> Bool {
    let key = host.lowercased()
    guard !key.isEmpty else { return false }
    lock.lock()
    defer { lock.unlock() }
    guard let until = openUntilByHost[key] else { return false }
    if Date() < until {
      return true
    }
    openUntilByHost.removeValue(forKey: key)
    return false
  }

  func trip(for host: String) {
    let key = host.lowercased()
    guard !key.isEmpty else { return }
    lock.lock()
    openUntilByHost[key] = Date().addingTimeInterval(cooldownSeconds)
    lock.unlock()
  }

  func recordSuccess(for host: String) {
    let key = host.lowercased()
    guard !key.isEmpty else { return }
    lock.lock()
    openUntilByHost.removeValue(forKey: key)
    lock.unlock()
  }

  func reset() {
    lock.lock()
    openUntilByHost.removeAll()
    lock.unlock()
  }
}

@MainActor
final class MarcoClearLogoCache {
  static let shared = MarcoClearLogoCache()
  static let memoryCacheCapacity = 160

  private nonisolated static let desktopUserAgent =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
  private nonisolated static let bilibiliCookie = "buvid3=00000000-0000-0000-0000-000000000000infoc"
  private nonisolated static let validationMaxPixelSize = 680
  private nonisolated static let maxDownloadBytes = 4 * 1024 * 1024
  private nonisolated static let maxBingCandidatesToProbe = 6
  private nonisolated static let tmdbDirectTimeout: TimeInterval = 1.8
  private nonisolated static let tmdbMirrorTimeout: TimeInterval = 3.0
  private nonisolated static let domesticTimeout: TimeInterval = 2.8
  private nonisolated static let missTtlSeconds: TimeInterval = 90.0

  private nonisolated static let tmdbCircuit = MarcoClearLogoTmdbCircuit()

  private nonisolated static let logoSession: URLSession = {
    let cfg = URLSessionConfiguration.default
    cfg.httpMaximumConnectionsPerHost = 8
    cfg.timeoutIntervalForRequest = 4.0
    cfg.timeoutIntervalForResource = 6.0
    cfg.waitsForConnectivity = false
    cfg.requestCachePolicy = .returnCacheDataElseLoad
    return URLSession(configuration: cfg)
  }()

  private nonisolated static let diskCacheDir: URL? = {
    guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else {
      return nil
    }
    // v3 invalidates legacy Bing/Wikipedia/unverified ClearLogo caches from v0.7.0.
    let dir = base.appendingPathComponent("marco_macos_clearlogos_v3", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
  }()

  private nonisolated static let bingBlockedHostFragments: [String] = [
    "wikipedia.org", "wikimedia.org", "wiktionary.org", "wikiquote.org",
    "baike.baidu.com", "douban.com", "imdb.com", "themoviedb.org",
    "github.com", "githubusercontent.com", "google.com", "gstatic.com",
    "apple.com", "microsoft.com", "youtube.com", "ytimg.com",
    "weibo.com", "zhihu.com", "qq.com", "netflix.com", "disneyplus.com",
    "flaticon.com", "icons8.com", "iconfinder.com", "seeklogo.com",
    "worldvectorlogo.com", "logodownload.org", "brandsoftheworld.com",
    "cleanpng.com", "pngwing.com", "kisspng.com", "pngtree.com",
    "pngitem.com", "kindpng.com", "toppng.com", "pikpng.com",
    "58pic.com", "ibaotu.com", "nipic.com", "vcg.com", "huaban.com",
    "zcool.com", "51yuansu.com", "shejidaren.com",
  ]

  private nonisolated static let bingSpamTokens: [String] = [
    "wikipedia", "wikimedia", "维基百科", "百度百科", "百科", "globe", "puzzle",
    "favicon", "avatar", "badge", "emblem", "seal", "coat of arms", "flag of",
    "deutsche bahn", "database", "mongodb", "mariadb", "sqlite", "mysql", "oracle",
    "company", "corporation", "software", "browser", "app icon", "clipart",
    "教育", "培训", "公司", "集团", "科技", "企业", "学校", "学院", "医院", "门诊",
    "模板", "素材", "矢量", "免抠素材", "千图", "千库", "觅元素", "包图", "摄图",
    "昵图", "花瓣", "站酷", "ppt", "简历", "名片", "证书", "公章", "图标", "icon",
    "watermark", "shutterstock", "istock", "depositphotos", "123rf", "freepik",
    "vecteezy", "dreamstime", "alamy", "gettyimages",
  ]

  private nonisolated static let bingEntertainmentCues: [String] = [
    "电影", "电视剧", "网剧", "剧集", "海报", "片名", "剧名", "clearlogo",
    "剧照", "影评", "主演", "导演", "上映", "票房", "番剧", "动漫",
    "动画", "综艺", "纪录片", "season", "movie", "tv series", "film", "anime",
  ]

  private let memoryLRU = MarcoStrongLRUCache<String, MarcoClearLogoEntry>(capacity: 160)
  private var inflightResolve: [String: Task<MarcoDecodedClearLogoPayload?, Never>] = [:]
  private var recentMisses: [String: Date] = [:]

  private init() {}

  // MARK: - Title Normalization & Cache Keys

  nonisolated static func cleanSeriesTitle(_ raw: String) -> String {
    var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !s.isEmpty else { return "" }
    let bracketPatterns = [
      #"\[[^\]]*\]"#,
      #"【[^】]*】"#,
      #"（[^）]*）"#,
      #"\([^)]*\)"#,
      #"《([^》]+)》"#,
    ]
    for (idx, pattern) in bracketPatterns.enumerated() {
      if let re = try? NSRegularExpression(pattern: pattern, options: []) {
        let range = NSRange(s.startIndex..., in: s)
        let template = (idx == 4) ? "$1" : " "
        s = re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: template)
      }
    }
    let suffixPatterns = [
      #"(?i)\b(?:4k|2160p|1080p|720p|hdr10\+?|hdr|dv|dolby|remux|bluray|bdrip|web-?dl|webrip|hdtv|tc|ts|cam|hd|uhd)\b.*$"#,
      #"(?:更新至|全|共)\s*\d+\s*[集话期].*$"#,
      #"(?:国语|粤语|中字|双语|原盘|高码|修复|未删减|导演剪辑|加长|蓝光|超清|高清|抢先|完结|连载).*$"#,
    ]
    for pattern in suffixPatterns {
      if let re = try? NSRegularExpression(pattern: pattern, options: []) {
        let range = NSRange(s.startIndex..., in: s)
        s = re.stringByReplacingMatches(in: s, options: [], range: range, withTemplate: "")
      }
    }
    s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    return s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-·:：|/")))
  }

  nonisolated static func extractFourDigitYear(_ raw: String) -> String {
    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty,
          let re = try? NSRegularExpression(pattern: #"((?:19|20)\d{2})"#, options: []),
          let m = re.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
          let r = Range(m.range(at: 1), in: trimmed) else {
      return ""
    }
    return String(trimmed[r])
  }

  private nonisolated static func normalizeMatchKey(_ raw: String) -> String {
    let folded = raw.folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: .current)
    var scalars = String.UnicodeScalarView()
    for sc in folded.unicodeScalars {
      if CharacterSet.alphanumerics.contains(sc) || (sc.value >= 0x4E00 && sc.value <= 0x9FFF) {
        scalars.append(sc)
      }
    }
    return String(scalars)
  }

  /// Never run fuzzy Bing web image search on ultra-short/ambiguous titles (e.g. "DB", "Up", "AI", single CJK char)
  /// which reliably return Wikipedia globes, company trademarks, or unrelated icons instead of movie ClearLogos.
  nonisolated static func isBingEligibleTitle(_ rawTitle: String) -> Bool {
    let norm = normalizeMatchKey(rawTitle)
    guard !norm.isEmpty else { return false }
    let cjkCount = norm.unicodeScalars.filter { $0.value >= 0x4E00 && $0.value <= 0x9FFF }.count
    if cjkCount >= 2 {
      return true
    }
    if cjkCount == 1 {
      return norm.count >= 4
    }
    // Pure ASCII / Latin / numeric titles need at least 4 characters and not purely digits.
    let hasLetter = norm.unicodeScalars.contains { CharacterSet.letters.contains($0) }
    return hasLetter && norm.count >= 4
  }

  private nonisolated static func isBlockedBingUrl(_ rawUrl: String) -> Bool {
    let lower = rawUrl.lowercased()
    guard !lower.isEmpty else { return false }
    let host = URLComponents(string: rawUrl)?.host?.lowercased() ?? ""
    for blocked in bingBlockedHostFragments {
      if host == blocked || host.hasSuffix(".\(blocked)") || lower.contains(blocked) {
        return true
      }
    }
    return false
  }

  private nonisolated static func diskCacheFileURL(for normalizedKey: String) -> URL? {
    guard let dir = diskCacheDir, !normalizedKey.isEmpty else { return nil }
    let digest = SHA256.hash(data: Data(normalizedKey.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    return dir.appendingPathComponent("\(hex).png")
  }

  private func lookupKeys(
    diskPath: String,
    urlString: String,
    title: String,
    year: String = ""
  ) -> [String] {
    var keys: [String] = []
    let cleanPath = diskPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanUrl = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanTitle = Self.cleanSeriesTitle(title).lowercased()
    let rawTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let cleanYear = Self.extractFourDigitYear(year)
    if !cleanPath.isEmpty {
      keys.append("path|\(cleanPath)")
    }
    if !cleanUrl.isEmpty {
      keys.append("url|\(cleanUrl)")
    }
    if !cleanTitle.isEmpty {
      if !cleanYear.isEmpty {
        keys.append("title|\(cleanTitle)|\(cleanYear)")
      }
      keys.append("title|\(cleanTitle)")
    }
    if !rawTitle.isEmpty && rawTitle != cleanTitle {
      keys.append("title|\(rawTitle)")
    }
    return keys
  }

  private func storeInLRU(
    _ entry: MarcoClearLogoEntry,
    diskPath: String,
    urlString: String,
    title: String,
    year: String = ""
  ) {
    for key in lookupKeys(diskPath: diskPath, urlString: urlString, title: title, year: year) {
      memoryLRU.set(entry, forKey: key)
    }
  }

  // MARK: - 0ms Synchronous Lookup (Home -> Detail Shared Cache)

  func cachedEntrySync(
    diskPath: String,
    urlString: String,
    title: String = "",
    year: String = ""
  ) -> MarcoClearLogoEntry? {
    for key in lookupKeys(diskPath: diskPath, urlString: urlString, title: title, year: year) {
      if let hit = memoryLRU.get(key) {
        return hit
      }
    }
    let cleanPath = diskPath.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cleanPath.isEmpty,
       FileManager.default.fileExists(atPath: cleanPath),
       let data = try? Data(contentsOf: URL(fileURLWithPath: cleanPath), options: .mappedIfSafe),
       let payload = Self.decodeAlreadyTrimmedPng(data, sourceUrl: cleanPath, tier: 1) {
      let img = NSImage(cgImage: payload.cgImage, size: NSSize(width: payload.width, height: payload.height))
      let entry = MarcoClearLogoEntry(
        image: img,
        averageLuminance: payload.averageLuminance,
        pixelWidth: payload.width,
        pixelHeight: payload.height,
        sourceUrl: payload.sourceUrl,
        tier: payload.tier
      )
      storeInLRU(entry, diskPath: cleanPath, urlString: urlString, title: title, year: year)
      return entry
    }
    return nil
  }

  func cachedImageSync(
    diskPath: String,
    urlString: String,
    title: String = ""
  ) -> NSImage? {
    cachedEntrySync(diskPath: diskPath, urlString: urlString, title: title)?.image
  }

  // MARK: - ImageIO + CoreGraphics Validation, Auto-Trim & ITU-R BT.709 Luminance

  private nonisolated static func decodeImageForValidation(from imageData: Data) -> CGImage? {
    guard !imageData.isEmpty,
          let source = CGImageSourceCreateWithData(imageData as CFData, nil) else {
      return nil
    }
    if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
      let pw = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
      let ph = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
      if max(pw, ph) > validationMaxPixelSize {
        let opts: [CFString: Any] = [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: validationMaxPixelSize,
          kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
          return thumb
        }
      }
    }
    let opts: [CFString: Any] = [
      kCGImageSourceShouldCache: true,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    return CGImageSourceCreateImageAtIndex(source, 0, opts as CFDictionary)
  }

  private nonisolated static func computeAverageOpaqueLuminance(of cgImage: CGImage) -> CGFloat {
    let dim = 32
    let bytesPerRow = dim * 4
    var pixels = [UInt8](repeating: 0, count: dim * dim * 4)
    guard let ctx = CGContext(
      data: &pixels,
      width: dim,
      height: dim,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else {
      return 0.65
    }
    ctx.interpolationQuality = .low
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: dim, height: dim))
    var sumLum: Double = 0
    var opaqueCount: Int = 0
    for idx in stride(from: 0, to: pixels.count, by: 4) {
      let a = Double(pixels[idx + 3]) / 255.0
      guard a >= 0.25 else { continue }
      let r = min(1.0, (Double(pixels[idx]) / 255.0) / a)
      let g = min(1.0, (Double(pixels[idx + 1]) / 255.0) / a)
      let b = min(1.0, (Double(pixels[idx + 2]) / 255.0) / a)
      sumLum += 0.2126 * r + 0.7152 * g + 0.0722 * b
      opaqueCount += 1
    }
    guard opaqueCount > 0 else { return 0.65 }
    return CGFloat(sumLum / Double(opaqueCount))
  }

  private nonisolated static func decodeAlreadyTrimmedPng(
    _ data: Data,
    sourceUrl: String,
    tier: Int
  ) -> MarcoDecodedClearLogoPayload? {
    guard data.count >= 33,
          let cg = decodeImageForValidation(from: data),
          cg.width >= 24,
          cg.height >= 10 else {
      return nil
    }
    let lum = computeAverageOpaqueLuminance(of: cg)
    return MarcoDecodedClearLogoPayload(
      cgImage: cg,
      width: cg.width,
      height: cg.height,
      averageLuminance: lum,
      sourceUrl: sourceUrl,
      tier: tier
    )
  }

  /// Validates real alpha transparency (4-corner alpha check + solid-banner rejection),
  /// tightly auto-crops transparent margins (+2px breathing pad), computes BT.709 luminance,
  /// and encodes clean PNG bytes for persistent disk caching.
  private nonisolated static func validateTrimAndEncodePng(
    imageData: Data,
    strict: Bool,
    sourceUrl: String,
    tier: Int
  ) -> MarcoTrimmedClearLogoResult? {
    guard let cgImage = decodeImageForValidation(from: imageData) else { return nil }
    let width = cgImage.width
    let height = cgImage.height
    guard width >= 48, height >= 16 else { return nil }

    let alphaInfo = cgImage.alphaInfo
    let hasAlphaChannel =
      alphaInfo == .first || alphaInfo == .last
      || alphaInfo == .premultipliedFirst || alphaInfo == .premultipliedLast
    guard hasAlphaChannel else { return nil }

    let bytesPerRow = width * 4
    var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
    guard let ctx = CGContext(
      data: &pixels,
      width: width,
      height: height,
      bitsPerComponent: 8,
      bytesPerRow: bytesPerRow,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ) else {
      return nil
    }
    ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

    let visibleAlphaThreshold: UInt8 = 16
    let cornerAlphaThreshold: UInt8 = 16
    var transparentCount = 0
    var minX = width
    var minY = height
    var maxX = -1
    var maxY = -1

    for y in 0..<height {
      let rowBase = y * bytesPerRow
      for x in 0..<width {
        let a = pixels[rowBase + x * 4 + 3]
        if a <= visibleAlphaThreshold {
          transparentCount += 1
        } else {
          if x < minX { minX = x }
          if x > maxX { maxX = x }
          if y < minY { minY = y }
          if y > maxY { maxY = y }
        }
      }
    }

    guard maxX >= minX, maxY >= minY else { return nil }
    let totalPixels = width * height
    let transparentRatio = Double(transparentCount) / Double(max(totalPixels, 1))
    let trimmedWidth = maxX - minX + 1
    let trimmedHeight = maxY - minY + 1
    let trimmedAspect = Double(trimmedWidth) / Double(max(trimmedHeight, 1))

    if strict {
      let patch = min(6, min(width / 4, height / 4))
      let cornerStarts: [(Int, Int)] = [
        (0, 0),
        (max(0, width - patch), 0),
        (0, max(0, height - patch)),
        (max(0, width - patch), max(0, height - patch)),
      ]
      for (sx, sy) in cornerStarts {
        for dy in 0..<max(1, patch) {
          let rowBase = (sy + dy) * bytesPerRow
          for dx in 0..<max(1, patch) {
            if pixels[rowBase + (sx + dx) * 4 + 3] > cornerAlphaThreshold {
              return nil
            }
          }
        }
      }
    } else {
      let outerCorners: [UInt8] = [
        pixels[3],
        pixels[(width - 1) * 4 + 3],
        pixels[(height - 1) * bytesPerRow + 3],
        pixels[(height - 1) * bytesPerRow + (width - 1) * 4 + 3],
      ]
      if outerCorners.allSatisfy({ $0 > cornerAlphaThreshold }) {
        return nil
      }
    }

    let ratioRange: ClosedRange<Double> = strict ? 0.25...0.96 : 0.12...0.98
    guard ratioRange.contains(transparentRatio) else { return nil }

    let minTrimmedWidth = strict ? 120 : 80
    guard trimmedWidth >= minTrimmedWidth, trimmedHeight >= 16 else { return nil }

    // Strict mode (Bing web fallback) enforces a true wide horizontal wordmark (>= 1.45:1)
    // to reject 1:1 circular/square website emblems (e.g. Wikipedia globe, app icons, channel badges).
    let aspectRange: ClosedRange<Double> = strict ? 1.45...8.5 : 1.0...10.0
    guard aspectRange.contains(trimmedAspect) else { return nil }

    let cropX = max(0, minX - 2)
    let cropY = max(0, minY - 2)
    let cropRight = min(width, maxX + 3)
    let cropBottom = min(height, maxY + 3)
    let cropRect = CGRect(
      x: cropX,
      y: cropY,
      width: max(1, cropRight - cropX),
      height: max(1, cropBottom - cropY)
    )
    guard let cropped = cgImage.cropping(to: cropRect) else { return nil }

    let outData = NSMutableData()
    guard let dest = CGImageDestinationCreateWithData(outData as CFMutableData, "public.png" as CFString, 1, nil) else {
      return nil
    }
    CGImageDestinationAddImage(dest, cropped, nil)
    guard CGImageDestinationFinalize(dest) else { return nil }

    let lum = computeAverageOpaqueLuminance(of: cropped)
    let payload = MarcoDecodedClearLogoPayload(
      cgImage: cropped,
      width: cropped.width,
      height: cropped.height,
      averageLuminance: lum,
      sourceUrl: sourceUrl,
      tier: tier
    )
    return MarcoTrimmedClearLogoResult(payload: payload, pngData: outData as Data)
  }

  // MARK: - Bing China Domestic CDN `turl` + `murl` Parser (Strict Wordmark + Anti-False-Positive Guard)

  private nonisolated static func isBingDomesticCdnHost(_ host: String) -> Bool {
    let lower = host.lowercased()
    return lower == "cn.bing.net"
      || lower.hasSuffix(".cn.bing.net")
      || lower.hasSuffix(".mm.bing.net")
      || (lower.hasSuffix(".bing.net") && lower.contains("tse"))
  }

  private nonisolated static func isLikelyDomesticImageHost(_ host: String) -> Bool {
    let lower = host.lowercased()
    if isBingDomesticCdnHost(lower) { return true }
    return lower.hasSuffix(".cn")
      || lower == "hdslb.com" || lower.hasSuffix(".hdslb.com")
      || lower == "doubanio.com" || lower.hasSuffix(".doubanio.com")
      || lower.hasSuffix(".bdimg.com") || lower.hasSuffix(".baidu.com")
      || lower.hasSuffix(".gtimg.com") || lower.hasSuffix(".myqcloud.com")
      || lower.hasSuffix(".alicdn.com") || lower.hasSuffix(".aliyuncs.com")
      || lower.hasSuffix(".byteimg.com") || lower.hasSuffix(".pstatp.com")
      || lower.hasSuffix(".iqiyipic.com") || lower.hasSuffix(".mgtv.com")
      || lower.hasSuffix(".ykimg.com") || lower.hasSuffix(".qiniucdn.com")
      || lower == "bgm.tv" || lower.hasSuffix(".bgm.tv")
  }

  private nonisolated static func upgradeBingTurlForHighRes(_ rawTurl: String) -> String {
    let trimmed = rawTurl.trimmingCharacters(in: .whitespacesAndNewlines)
    guard var comps = URLComponents(string: trimmed),
          let scheme = comps.scheme?.lowercased(),
          (scheme == "http" || scheme == "https"),
          let host = comps.host?.lowercased(),
          isBingDomesticCdnHost(host) else {
      return trimmed
    }
    comps.scheme = "https"
    let pathLower = comps.path.lowercased()
    guard pathLower == "/th" || pathLower.hasPrefix("/th/") else {
      return comps.url?.absoluteString ?? trimmed
    }
    var preserved: [URLQueryItem] = []
    for item in comps.queryItems ?? [] {
      let nameLower = item.name.lowercased()
      if nameLower == "id" || nameLower == "pid" {
        preserved.append(item)
      }
    }
    preserved.append(contentsOf: [
      URLQueryItem(name: "w", value: "800"),
      URLQueryItem(name: "c", value: "7"),
      URLQueryItem(name: "r", value: "0"),
      URLQueryItem(name: "o", value: "5"),
    ])
    comps.queryItems = preserved
    return comps.url?.absoluteString ?? trimmed
  }

  private nonisolated static func matchesTitleStrictlyInText(
    targetTitle: String,
    cardText: String
  ) -> Bool {
    let normTarget = normalizeMatchKey(targetTitle)
    guard !normTarget.isEmpty else { return false }
    let hasCjk = normTarget.unicodeScalars.contains { $0.value >= 0x4E00 && $0.value <= 0x9FFF }
    if hasCjk {
      let normCard = normalizeMatchKey(cardText)
      return !normCard.isEmpty && normCard.contains(normTarget)
    }
    // Latin/ASCII titles must match on whole-word boundaries (never match "db" inside "imdb"/"tmdb").
    let escaped = NSRegularExpression.escapedPattern(for: targetTitle.trimmingCharacters(in: .whitespacesAndNewlines))
    let pattern = "(?i)(?:^|[^a-z0-9])\(escaped)(?:$|[^a-z0-9])"
    guard let re = try? NSRegularExpression(pattern: pattern, options: []) else {
      return false
    }
    return re.firstMatch(in: cardText, range: NSRange(cardText.startIndex..., in: cardText)) != nil
  }

  private nonisolated static func parseBingTransparentLogoCandidates(
    html: String,
    targetTitle: String,
    year: String = ""
  ) -> [String] {
    guard !html.isEmpty, isBingEligibleTitle(targetTitle) else { return [] }
    guard let mAttrRe = try? NSRegularExpression(pattern: #"\bm="([^"]+)""#, options: []) else {
      return []
    }

    var turlCandidates: [(url: String, priority: Int, index: Int)] = []
    var murlCandidates: [(url: String, priority: Int, index: Int)] = []
    var seen = Set<String>()

    let fullRange = NSRange(html.startIndex..., in: html)
    let matches = mAttrRe.matches(in: html, range: fullRange)
    for match in matches {
      guard let attrRange = Range(match.range(at: 1), in: html) else { continue }
      let rawAttr = String(html[attrRange])
        .replacingOccurrences(of: "&quot;", with: "\"")
        .replacingOccurrences(of: "&amp;", with: "&")
        .replacingOccurrences(of: "&#39;", with: "'")
      guard let obj = (try? JSONSerialization.jsonObject(with: Data(rawAttr.utf8))) as? [String: Any] else {
        continue
      }
      let murl = ((obj["murl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let turl = ((obj["turl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let cardTitle = (obj["t"] as? String) ?? ""
      let cardDesc = (obj["desc"] as? String) ?? ""
      let cardPurl = (obj["purl"] as? String) ?? ""

      let murlLower = murl.lowercased()
      let turlLower = turl.lowercased()
      let hasValidMurl = murlLower.hasPrefix("http://") || murlLower.hasPrefix("https://")
      let hasValidTurl = turlLower.hasPrefix("http://") || turlLower.hasPrefix("https://")
      guard hasValidMurl || hasValidTurl else { continue }

      if isBlockedBingUrl(murl) || isBlockedBingUrl(cardPurl) { continue }

      let metaLower = "\(cardTitle) \(cardDesc) \(cardPurl) \(murl) \(turl)".lowercased()
      if bingSpamTokens.contains(where: { metaLower.contains($0) }) { continue }

      // Strictly require exact/word-boundary title match inside human-readable card title/desc
      // (NEVER matching inside opaque URL hex strings) AND a real film/TV cue or release year.
      let cardText = "\(cardTitle) \(cardDesc)"
      guard matchesTitleStrictlyInText(targetTitle: targetTitle, cardText: cardText) else { continue }
      let hasCue = bingEntertainmentCues.contains(where: { metaLower.contains($0) })
      let hasYearCue = !year.isEmpty && cardText.contains(year)
      guard hasCue || hasYearCue else { continue }
      let relevanceBonus = (hasCue && hasYearCue) ? 5 : (hasCue ? 3 : 2)

      let murlPathLower = hasValidMurl ? (URLComponents(string: murl)?.path ?? murlLower).lowercased() : ""
      let isPng = murlPathLower.hasSuffix(".png")
      let hasLogoHint = murlLower.contains("clearlogo") || murlLower.contains("logo") || metaLower.contains("clearlogo")
      let hasPngHint = murlLower.contains("png") || metaLower.contains("png")
      let basePriority: Int
      if isPng && hasLogoHint {
        basePriority = 3 + relevanceBonus
      } else if isPng {
        basePriority = 2 + relevanceBonus
      } else if hasLogoHint || hasPngHint {
        basePriority = 1 + relevanceBonus
      } else {
        basePriority = relevanceBonus
      }

      if hasValidTurl {
        let upgradedTurl = upgradeBingTurlForHighRes(turl)
        if seen.insert(upgradedTurl).inserted {
          let host = URLComponents(string: upgradedTurl)?.host?.lowercased() ?? ""
          let cdnBonus = isBingDomesticCdnHost(host) ? 6 : 2
          turlCandidates.append((upgradedTurl, basePriority + cdnBonus, turlCandidates.count))
        }
      }
      if hasValidMurl, seen.insert(murl).inserted {
        let host = URLComponents(string: murl)?.host?.lowercased() ?? ""
        let domesticBonus = isLikelyDomesticImageHost(host) ? 4 : 0
        murlCandidates.append((murl, basePriority + domesticBonus, murlCandidates.count))
      }
    }

    let sortedTurls = turlCandidates.sorted {
      $0.priority != $1.priority ? $0.priority > $1.priority : $0.index < $1.index
    }.map(\.url)
    let sortedMurls = murlCandidates.sorted {
      $0.priority != $1.priority ? $0.priority > $1.priority : $0.index < $1.index
    }.map(\.url)

    if sortedTurls.isEmpty { return sortedMurls }
    if sortedMurls.isEmpty { return sortedTurls }
    var interleaved: [String] = []
    let maxCount = max(sortedTurls.count, sortedMurls.count)
    for i in 0..<maxCount {
      if i < sortedTurls.count { interleaved.append(sortedTurls[i]) }
      if i < sortedMurls.count { interleaved.append(sortedMurls[i]) }
    }
    return interleaved
  }

  // MARK: - Parallel Channel Fetchers (Official TMDB / Bilibili / Bangumi First, Strict Bing Fallback)

  private nonisolated static func fetchAndValidateCandidate(
    rawUrl: String,
    headers: [String: String],
    tier: Int,
    strict: Bool,
    timeout: TimeInterval
  ) async -> MarcoTrimmedClearLogoResult? {
    guard !Task.isCancelled,
          let url = URL(string: rawUrl),
          let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https" else {
      return nil
    }
    var req = URLRequest(url: url)
    req.timeoutInterval = timeout
    req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
    req.setValue("image/png,image/webp,image/*;q=0.8", forHTTPHeaderField: "Accept")
    for (k, v) in headers {
      req.setValue(v, forHTTPHeaderField: k)
    }
    do {
      let (data, resp) = try await logoSession.data(for: req)
      guard !Task.isCancelled,
            let http = resp as? HTTPURLResponse,
            (200..<300).contains(http.statusCode),
            !data.isEmpty,
            data.count <= maxDownloadBytes else {
        return nil
      }
      return validateTrimAndEncodePng(imageData: data, strict: strict, sourceUrl: rawUrl, tier: tier)
    } catch {
      return nil
    }
  }

  private nonisolated static func resolveFromBing(
    cleanedTitle: String,
    year: String
  ) async -> MarcoTrimmedClearLogoResult? {
    guard !Task.isCancelled, isBingEligibleTitle(cleanedTitle) else { return nil }
    let yearToken = year.isEmpty ? "" : "\(year) "
    let query = "\"\(cleanedTitle)\" \(yearToken)电影 电视剧 透明 clearlogo png -wikipedia -维基百科 -教育 -培训 -公司"
    var comps = URLComponents(string: "https://cn.bing.com/images/async")
    comps?.queryItems = [
      URLQueryItem(name: "q", value: query),
      URLQueryItem(name: "first", value: "1"),
      URLQueryItem(name: "count", value: "18"),
      URLQueryItem(name: "qft", value: "+filterui:photo-transparent+filterui:aspect-wide"),
    ]
    guard let url = comps?.url else { return nil }

    var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 3.2)
    req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
    req.setValue("https://cn.bing.com/", forHTTPHeaderField: "Referer")
    req.setValue("text/html,application/xhtml+xml,*/*;q=0.8", forHTTPHeaderField: "Accept")
    req.setValue("zh-CN,zh;q=0.9,en;q=0.8", forHTTPHeaderField: "Accept-Language")

    guard let (data, resp) = try? await logoSession.data(for: req),
          !Task.isCancelled,
          let http = resp as? HTTPURLResponse,
          (200..<300).contains(http.statusCode) else {
      return nil
    }
    let html = String(decoding: data, as: UTF8.self)
    let candidates = Array(
      parseBingTransparentLogoCandidates(html: html, targetTitle: cleanedTitle, year: year)
        .prefix(maxBingCandidatesToProbe)
    )
    guard !candidates.isEmpty, !Task.isCancelled else { return nil }

    return await withTaskGroup(of: MarcoTrimmedClearLogoResult?.self) { group in
      for candidateUrl in candidates {
        group.addTask {
          await fetchAndValidateCandidate(
            rawUrl: candidateUrl,
            headers: ["Referer": "https://cn.bing.com/"],
            tier: 3,
            strict: true,
            timeout: 2.2
          )
        }
      }
      while let hit = await group.next() {
        if let valid = hit {
          group.cancelAll()
          return valid
        }
      }
      return nil
    }
  }

  private nonisolated static func extractExplicitLogoUrls(from dict: [String: Any]) -> [String] {
    let keys = ["title_logo", "logo", "logo_url", "clear_logo", "clearlogo", "horizontal_logo", "series_logo"]
    var out: [String] = []
    for k in keys {
      guard var raw = (dict[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
        continue
      }
      if raw.hasPrefix("//") { raw = "https:\(raw)" }
      if raw.hasPrefix("http://") { raw = raw.replacingOccurrences(of: "http://", with: "https://") }
      if raw.lowercased().hasPrefix("https://"), !out.contains(raw) {
        out.append(raw)
      }
    }
    return out
  }

  private nonisolated static func isStrictCatalogTitleMatch(targetNorm: String, candidateNorm: String) -> Bool {
    guard !targetNorm.isEmpty, !candidateNorm.isEmpty else { return false }
    if candidateNorm == targetNorm { return true }
    if targetNorm.count <= 3 { return false }
    if candidateNorm.hasPrefix(targetNorm) && (candidateNorm.count - targetNorm.count) <= 6 {
      return true
    }
    if targetNorm.hasPrefix(candidateNorm) && (targetNorm.count - candidateNorm.count) <= 6 {
      return true
    }
    return false
  }

  private nonisolated static func resolveFromBilibiliAndBangumi(
    cleanedTitle: String
  ) async -> MarcoTrimmedClearLogoResult? {
    guard !Task.isCancelled else { return nil }
    let targetNorm = normalizeMatchKey(cleanedTitle)
    guard !targetNorm.isEmpty else { return nil }

    var candidateUrls: [String] = []
    var topSeasonId: String? = nil

    for stype in ["media_bangumi", "media_ft"] {
      if Task.isCancelled { return nil }
      var comps = URLComponents(string: "https://api.bilibili.com/x/web-interface/search/type")
      comps?.queryItems = [
        URLQueryItem(name: "search_type", value: stype),
        URLQueryItem(name: "keyword", value: cleanedTitle),
      ]
      guard let url = comps?.url else { continue }
      var req = URLRequest(url: url, timeoutInterval: domesticTimeout)
      req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
      req.setValue("https://search.bilibili.com/", forHTTPHeaderField: "Referer")
      req.setValue(bilibiliCookie, forHTTPHeaderField: "Cookie")
      req.setValue("application/json", forHTTPHeaderField: "Accept")
      if let (data, resp) = try? await logoSession.data(for: req),
         let http = resp as? HTTPURLResponse,
         (200..<300).contains(http.statusCode),
         let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
         let dataMap = root["data"] as? [String: Any],
         let list = dataMap["result"] as? [[String: Any]] {
        for item in list.prefix(5) {
          let rawT = ((item["title"] as? String) ?? "")
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
          let candNorm = normalizeMatchKey(rawT)
          guard isStrictCatalogTitleMatch(targetNorm: targetNorm, candidateNorm: candNorm) else {
            continue
          }
          candidateUrls.append(contentsOf: extractExplicitLogoUrls(from: item))
          if topSeasonId == nil, let sid = item["season_id"] {
            let sidStr = "\(sid)".trimmingCharacters(in: .whitespacesAndNewlines)
            if !sidStr.isEmpty && sidStr != "0" { topSeasonId = sidStr }
          }
        }
      }
    }

    if candidateUrls.isEmpty, let sid = topSeasonId, !Task.isCancelled {
      var comps = URLComponents(string: "https://api.bilibili.com/pgc/view/web/season")
      comps?.queryItems = [URLQueryItem(name: "season_id", value: sid)]
      if let url = comps?.url {
        var req = URLRequest(url: url, timeoutInterval: domesticTimeout)
        req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        req.setValue(bilibiliCookie, forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let (data, resp) = try? await logoSession.data(for: req),
           let http = resp as? HTTPURLResponse,
           (200..<300).contains(http.statusCode),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let result = root["result"] as? [String: Any] {
          candidateUrls.append(contentsOf: extractExplicitLogoUrls(from: result))
        }
      }
    }

    if !Task.isCancelled,
       let encodedPath = cleanedTitle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
       let bgmUrl = URL(string: "https://api.bgm.tv/search/subject/\(encodedPath)?responseGroup=large") {
      var req = URLRequest(url: bgmUrl, timeoutInterval: domesticTimeout)
      req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
      req.setValue("application/json", forHTTPHeaderField: "Accept")
      if let (data, resp) = try? await logoSession.data(for: req),
         let http = resp as? HTTPURLResponse,
         (200..<300).contains(http.statusCode),
         let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
         let list = root["list"] as? [[String: Any]] {
        for item in list.prefix(4) {
          let nameCn = (item["name_cn"] as? String) ?? ""
          let name = (item["name"] as? String) ?? ""
          let candNormCn = normalizeMatchKey(nameCn)
          let candNormRaw = normalizeMatchKey(name)
          guard isStrictCatalogTitleMatch(targetNorm: targetNorm, candidateNorm: candNormCn)
                || isStrictCatalogTitleMatch(targetNorm: targetNorm, candidateNorm: candNormRaw) else {
            continue
          }
          candidateUrls.append(contentsOf: extractExplicitLogoUrls(from: item))
          if let images = item["images"] as? [String: Any] {
            candidateUrls.append(contentsOf: extractExplicitLogoUrls(from: images))
          }
        }
      }
    }

    var unique: [String] = []
    var seenCandidate = Set<String>()
    for u in candidateUrls where seenCandidate.insert(u).inserted {
      unique.append(u)
      if unique.count >= 4 { break }
    }
    guard !unique.isEmpty, !Task.isCancelled else { return nil }

    return await withTaskGroup(of: MarcoTrimmedClearLogoResult?.self) { group in
      for url in unique {
        let headers: [String: String] = url.contains("hdslb.com") ? ["Referer": "https://www.bilibili.com/"] : [:]
        group.addTask {
          await fetchAndValidateCandidate(
            rawUrl: url,
            headers: headers,
            tier: 2,
            strict: false,
            timeout: 2.2
          )
        }
      }
      while let hit = await group.next() {
        if let valid = hit {
          group.cancelAll()
          return valid
        }
      }
      return nil
    }
  }

  private nonisolated static func rankTmdbLogoPaths(from logos: [[String: Any]]) -> [String] {
    var scored: [(path: String, langRank: Int, isPng: Bool, voteAvg: Double, width: Int, idx: Int)] = []
    var seen = Set<String>()
    for (idx, entry) in logos.enumerated() {
      guard let rawPath = (entry["file_path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !rawPath.isEmpty else {
        continue
      }
      let lowerPath = rawPath.lowercased()
      guard !lowerPath.hasSuffix(".svg"), seen.insert(rawPath).inserted else { continue }
      let rawLang = ((entry["iso_639_1"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
      let rawRegion = ((entry["iso_3166_1"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
      let langRank: Int
      if (rawLang == "zh" && (rawRegion == "CN" || rawRegion == "SG")) || rawLang == "zh-cn" || rawLang == "zh-sg" {
        langRank = 6
      } else if (rawLang == "zh" && (rawRegion == "TW" || rawRegion == "HK")) || rawLang == "zh-tw" || rawLang == "zh-hk" {
        langRank = 5
      } else if rawLang == "zh" || rawLang.hasPrefix("zh-") {
        langRank = 4
      } else if rawLang == "en" || rawLang.hasPrefix("en-") {
        langRank = 3
      } else if rawLang == "ja" || rawLang.hasPrefix("ja-") {
        langRank = 2
      } else if rawLang.isEmpty || rawLang == "null" {
        langRank = 1
      } else {
        langRank = 0
      }
      let voteAvg = (entry["vote_average"] as? NSNumber)?.doubleValue ?? 0
      let w = (entry["width"] as? NSNumber)?.intValue ?? 0
      scored.append((rawPath, langRank, lowerPath.hasSuffix(".png"), voteAvg, w, idx))
    }
    return scored.sorted { a, b in
      if a.langRank != b.langRank { return a.langRank > b.langRank }
      if a.isPng != b.isPng { return a.isPng && !b.isPng }
      if a.voteAvg != b.voteAvg { return a.voteAvg > b.voteAvg }
      if a.width != b.width { return a.width > b.width }
      return a.idx < b.idx
    }.map(\.path)
  }

  private nonisolated static func resolveFromTmdb(
    cleanedTitle: String,
    year: String,
    tmdbConfig: MarcoTmdbConfig
  ) async -> MarcoTrimmedClearLogoResult? {
    let rawKey = tmdbConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
    guard tmdbConfig.enabled, !rawKey.isEmpty, !Task.isCancelled else { return nil }

    let apiBaseRaw = tmdbConfig.apiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let apiBase = (apiBaseRaw.isEmpty ? "https://api.themoviedb.org" : apiBaseRaw)
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    let imgBaseRaw = tmdbConfig.imageBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let imgBase = (imgBaseRaw.isEmpty ? "https://image.tmdb.org" : imgBaseRaw)
      .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

    let apiHost = URLComponents(string: apiBase)?.host?.lowercased() ?? "api.themoviedb.org"
    let imgHost = URLComponents(string: imgBase)?.host?.lowercased() ?? "image.tmdb.org"
    let isDirectApi = (apiHost == "api.themoviedb.org")
    let isDirectImg = (imgHost == "image.tmdb.org")

    if isDirectApi && tmdbCircuit.isOpen(for: apiHost) { return nil }
    if isDirectImg && tmdbCircuit.isOpen(for: imgHost) { return nil }

    let isBearer = rawKey.lowercased().hasPrefix("bearer ") || rawKey.hasPrefix("eyJ") || rawKey.count > 48
    let bearerToken = rawKey.lowercased().hasPrefix("bearer ")
      ? String(rawKey.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
      : rawKey

    func buildTmdbReq(_ path: String, extraQuery: [URLQueryItem]) -> URLRequest? {
      guard var comps = URLComponents(string: "\(apiBase)\(path)") else { return nil }
      var items = extraQuery
      if !isBearer {
        items.append(URLQueryItem(name: "api_key", value: rawKey))
      }
      comps.queryItems = items
      guard let url = comps.url else { return nil }
      var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: isDirectApi ? tmdbDirectTimeout : tmdbMirrorTimeout)
      req.setValue("application/json", forHTTPHeaderField: "Accept")
      req.setValue(desktopUserAgent, forHTTPHeaderField: "User-Agent")
      if isBearer {
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
      }
      return req
    }

    guard let searchReq = buildTmdbReq("/3/search/multi", extraQuery: [
      URLQueryItem(name: "query", value: cleanedTitle),
      URLQueryItem(name: "language", value: "zh-CN"),
      URLQueryItem(name: "include_adult", value: "false"),
    ]) else { return nil }

    let searchData: Data
    do {
      let (data, resp) = try await logoSession.data(for: searchReq)
      guard !Task.isCancelled,
            let http = resp as? HTTPURLResponse,
            (200..<300).contains(http.statusCode) else {
        return nil
      }
      if isDirectApi { tmdbCircuit.recordSuccess(for: apiHost) }
      searchData = data
    } catch {
      if isDirectApi { tmdbCircuit.trip(for: apiHost) }
      return nil
    }

    guard let searchJson = (try? JSONSerialization.jsonObject(with: searchData)) as? [String: Any],
          let results = searchJson["results"] as? [[String: Any]] else {
      return nil
    }
    let targetNorm = normalizeMatchKey(cleanedTitle)
    let targetYearInt = Int(year)
    var matchedType = ""
    var matchedId = 0
    var bestScore = -1
    for item in results.prefix(10) {
      let mediaType = ((item["media_type"] as? String) ?? "").lowercased()
      guard mediaType == "movie" || mediaType == "tv",
            let idVal = (item["id"] as? NSNumber)?.intValue, idVal > 0 else {
        continue
      }
      let titleCand = (item["title"] as? String) ?? (item["name"] as? String) ?? ""
      let origCand = (item["original_title"] as? String) ?? (item["original_name"] as? String) ?? ""
      let titleNorm = normalizeMatchKey(cleanSeriesTitle(titleCand))
      let origNorm = normalizeMatchKey(cleanSeriesTitle(origCand))

      let isExactTitle = (!targetNorm.isEmpty && (titleNorm == targetNorm || origNorm == targetNorm))
      let isCloseTitle = isStrictCatalogTitleMatch(targetNorm: targetNorm, candidateNorm: titleNorm)
        || isStrictCatalogTitleMatch(targetNorm: targetNorm, candidateNorm: origNorm)
      // Never blindly accept an unrelated results[0] whose title does not match.
      guard isExactTitle || isCloseTitle else { continue }

      let dateStr = (item["release_date"] as? String) ?? (item["first_air_date"] as? String) ?? ""
      let candYearStr = extractFourDigitYear(dateStr)
      var score = isExactTitle ? 100 : 60
      if let ty = targetYearInt, let cy = Int(candYearStr) {
        let diff = abs(ty - cy)
        if diff == 0 {
          score += 40
        } else if diff == 1 {
          score += 20
        } else if diff >= 3 {
          // Reject a completely different-era work sharing the same title.
          continue
        }
      }
      if score > bestScore {
        bestScore = score
        matchedType = mediaType
        matchedId = idVal
      }
    }
    guard matchedId > 0, !matchedType.isEmpty, !Task.isCancelled else { return nil }

    guard let imagesReq = buildTmdbReq("/3/\(matchedType)/\(matchedId)/images", extraQuery: [
      URLQueryItem(name: "include_image_language", value: "zh,en,ja,null"),
    ]) else { return nil }

    let imagesData: Data
    do {
      let (data, resp) = try await logoSession.data(for: imagesReq)
      guard !Task.isCancelled,
            let http = resp as? HTTPURLResponse,
            (200..<300).contains(http.statusCode) else {
        return nil
      }
      imagesData = data
    } catch {
      if isDirectApi { tmdbCircuit.trip(for: apiHost) }
      return nil
    }

    guard let imagesJson = (try? JSONSerialization.jsonObject(with: imagesData)) as? [String: Any],
          let logos = imagesJson["logos"] as? [[String: Any]] else {
      return nil
    }
    let rankedPaths = rankTmdbLogoPaths(from: logos)
    for path in rankedPaths.prefix(3) {
      if Task.isCancelled { return nil }
      let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
      let imgUrl = "\(imgBase)/t/p/w500\(normalizedPath)"
      if let valid = await fetchAndValidateCandidate(
        rawUrl: imgUrl,
        headers: [:],
        tier: 1,
        strict: false,
        timeout: isDirectImg ? tmdbDirectTimeout : tmdbMirrorTimeout
      ) {
        if isDirectImg { tmdbCircuit.recordSuccess(for: imgHost) }
        return valid
      } else if isDirectImg {
        tmdbCircuit.trip(for: imgHost)
        return nil
      }
    }
    return nil
  }

  private nonisolated static func resolvePayloadOffMain(
    cleanedTitle: String,
    year: String,
    diskPath: String,
    urlString: String,
    tmdbConfig: MarcoTmdbConfig,
    isPrivate: Bool
  ) async -> MarcoDecodedClearLogoPayload? {
    // 1. Direct pre-trimmed disk path from Dart core (if present)
    if !diskPath.isEmpty,
       FileManager.default.fileExists(atPath: diskPath),
       let data = try? Data(contentsOf: URL(fileURLWithPath: diskPath), options: .mappedIfSafe),
       let decoded = decodeAlreadyTrimmedPng(data, sourceUrl: diskPath, tier: 1) {
      return decoded
    }

    // 2. Native APFS persistent disk cache (`Caches/marco_macos_clearlogos_v3/`)
    let diskKey = "\(cleanedTitle.lowercased())|\(year)"
    if !isPrivate, !cleanedTitle.isEmpty {
      for candidateKey in [diskKey, "\(cleanedTitle.lowercased())|"] {
        if let fileUrl = diskCacheFileURL(for: candidateKey),
           FileManager.default.fileExists(atPath: fileUrl.path),
           let data = try? Data(contentsOf: fileUrl, options: .mappedIfSafe),
           let decoded = decodeAlreadyTrimmedPng(data, sourceUrl: fileUrl.path, tier: 1) {
          return decoded
        }
      }
    }

    // 3. Direct URL passed from core / override
    if !urlString.isEmpty {
      if let valid = await fetchAndValidateCandidate(
        rawUrl: urlString,
        headers: [:],
        tier: 1,
        strict: false,
        timeout: 3.0
      ) {
        if !isPrivate, !cleanedTitle.isEmpty, let fileUrl = diskCacheFileURL(for: diskKey) {
          try? valid.pngData.write(to: fileUrl, options: .atomic)
        }
        return valid.payload
      }
    }

    guard !isPrivate, !cleanedTitle.isEmpty, !Task.isCancelled else { return nil }

    // 4. Tiered parallel resolution:
    //    Launch Official (TMDB / Bilibili+Bangumi) and Strict Bing concurrently,
    //    but NEVER let an unverified Bing result override an in-flight Official source!
    let tmdbEnabled = tmdbConfig.enabled && !tmdbConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    let bingAllowed = isBingEligibleTitle(cleanedTitle)

    enum ChannelOutcome: Sendable {
      case tmdb(MarcoTrimmedClearLogoResult?)
      case catalog(MarcoTrimmedClearLogoResult?)
      case bing(MarcoTrimmedClearLogoResult?)
    }

    let winner: MarcoTrimmedClearLogoResult? =
      await withTaskGroup(of: ChannelOutcome.self) { group in
        var tmdbDone = !tmdbEnabled
        var catalogDone = false
        var catalogHit: MarcoTrimmedClearLogoResult? = nil
        var bingHit: MarcoTrimmedClearLogoResult? = nil

        if tmdbEnabled {
          group.addTask {
            .tmdb(await resolveFromTmdb(cleanedTitle: cleanedTitle, year: year, tmdbConfig: tmdbConfig))
          }
        }
        group.addTask {
          .catalog(await resolveFromBilibiliAndBangumi(cleanedTitle: cleanedTitle))
        }
        if bingAllowed {
          group.addTask {
            .bing(await resolveFromBing(cleanedTitle: cleanedTitle, year: year))
          }
        }

        while let outcome = await group.next() {
          switch outcome {
          case .tmdb(let hit):
            tmdbDone = true
            if let valid = hit {
              group.cancelAll()
              return valid
            }
            if let officialCatalog = catalogHit {
              group.cancelAll()
              return officialCatalog
            }
            if catalogDone, let fallbackBing = bingHit {
              group.cancelAll()
              return fallbackBing
            }
          case .catalog(let hit):
            catalogDone = true
            if let valid = hit {
              catalogHit = valid
              if tmdbDone {
                group.cancelAll()
                return valid
              }
            } else if tmdbDone, let fallbackBing = bingHit {
              group.cancelAll()
              return fallbackBing
            }
          case .bing(let hit):
            if let valid = hit {
              bingHit = valid
              if tmdbDone && catalogDone {
                group.cancelAll()
                return valid
              }
            }
          }
        }
        return catalogHit ?? bingHit
      }

    guard let resolved = winner else { return nil }
    if let fileUrl = diskCacheFileURL(for: diskKey) {
      try? resolved.pngData.write(to: fileUrl, options: .atomic)
    }
    return resolved.payload
  }

  // MARK: - Public Async Resolution & Prefetch API

  func resolveLogo(
    title: String,
    year: String = "",
    diskPath: String = "",
    urlString: String = "",
    tmdbConfig: MarcoTmdbConfig = MarcoTmdbConfig(),
    isPrivate: Bool = false
  ) async -> MarcoClearLogoEntry? {
    let cleanPath = diskPath.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanUrl = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanedTitle = Self.cleanSeriesTitle(title)
    let cleanYear = Self.extractFourDigitYear(year)

    if let hit = cachedEntrySync(diskPath: cleanPath, urlString: cleanUrl, title: title, year: cleanYear) {
      return hit
    }

    let tmdbTag = (tmdbConfig.enabled && !tmdbConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? "1" : "0"
    let dedupKey: String
    if !cleanedTitle.isEmpty {
      dedupKey = "\(isPrivate ? "priv" : "pub")|\(tmdbTag)|\(cleanedTitle.lowercased())|\(cleanYear)"
    } else if !cleanPath.isEmpty {
      dedupKey = "path|\(cleanPath)"
    } else if !cleanUrl.isEmpty {
      dedupKey = "url|\(cleanUrl)"
    } else {
      return nil
    }

    if cleanPath.isEmpty && cleanUrl.isEmpty,
       let missedAt = recentMisses[dedupKey],
       Date().timeIntervalSince(missedAt) < Self.missTtlSeconds {
      return nil
    }

    if let running = inflightResolve[dedupKey] {
      guard let payload = await running.value else { return nil }
      let img = NSImage(cgImage: payload.cgImage, size: NSSize(width: payload.width, height: payload.height))
      let entry = MarcoClearLogoEntry(
        image: img,
        averageLuminance: payload.averageLuminance,
        pixelWidth: payload.width,
        pixelHeight: payload.height,
        sourceUrl: payload.sourceUrl,
        tier: payload.tier
      )
      storeInLRU(entry, diskPath: cleanPath, urlString: cleanUrl, title: title, year: cleanYear)
      return entry
    }

    let task: Task<MarcoDecodedClearLogoPayload?, Never> = Task.detached(priority: .userInitiated) {
      await MarcoClearLogoCache.resolvePayloadOffMain(
        cleanedTitle: cleanedTitle,
        year: cleanYear,
        diskPath: cleanPath,
        urlString: cleanUrl,
        tmdbConfig: tmdbConfig,
        isPrivate: isPrivate
      )
    }

    inflightResolve[dedupKey] = task
    let decoded = await task.value
    inflightResolve[dedupKey] = nil

    guard !Task.isCancelled else { return nil }
    guard let payload = decoded else {
      if cleanPath.isEmpty && cleanUrl.isEmpty {
        recentMisses[dedupKey] = Date()
      }
      return nil
    }

    recentMisses.removeValue(forKey: dedupKey)
    let img = NSImage(cgImage: payload.cgImage, size: NSSize(width: payload.width, height: payload.height))
    let entry = MarcoClearLogoEntry(
      image: img,
      averageLuminance: payload.averageLuminance,
      pixelWidth: payload.width,
      pixelHeight: payload.height,
      sourceUrl: payload.sourceUrl,
      tier: payload.tier
    )
    storeInLRU(entry, diskPath: cleanPath, urlString: cleanUrl, title: title, year: cleanYear)
    return entry
  }

  /// Backwards-compatible wrapper used by existing prewarm hooks.
  func load(
    diskPath: String,
    urlString: String,
    title: String = ""
  ) async -> NSImage? {
    await resolveLogo(
      title: title,
      year: "",
      diskPath: diskPath,
      urlString: urlString
    )?.image
  }

  func prewarm(
    diskPath: String,
    urlString: String,
    title: String = "",
    year: String = "",
    tmdbConfig: MarcoTmdbConfig = MarcoTmdbConfig(),
    isPrivate: Bool = false
  ) {
    if cachedEntrySync(diskPath: diskPath, urlString: urlString, title: title, year: year) != nil {
      return
    }
    Task(priority: .userInitiated) { @MainActor [weak self] in
      _ = await self?.resolveLogo(
        title: title,
        year: year,
        diskPath: diskPath,
        urlString: urlString,
        tmdbConfig: tmdbConfig,
        isPrivate: isPrivate
      )
    }
  }

  func prefetchLogos(
    videos: [MarcoVideo],
    activeIndex: Int,
    tmdbConfig: MarcoTmdbConfig,
    isPrivate: Bool
  ) {
    guard !videos.isEmpty, !isPrivate else { return }
    let safeIndex = min(max(0, activeIndex), videos.count - 1)
    for offset in [0, 1, 2] {
      let idx = safeIndex + offset
      guard idx >= 0 && idx < videos.count else { continue }
      let v = videos[idx]
      prewarm(
        diskPath: v.clearLogoPath,
        urlString: v.clearLogoUrl,
        title: v.title,
        year: v.year,
        tmdbConfig: tmdbConfig,
        isPrivate: isPrivate
      )
    }
  }

  func clear() {
    memoryLRU.removeAll()
    recentMisses.removeAll()
    Self.tmdbCircuit.reset()
    for task in inflightResolve.values {
      task.cancel()
    }
    inflightResolve.removeAll()
    if let dir = Self.diskCacheDir {
      try? FileManager.default.removeItem(at: dir)
      try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
  }
}

// MARK: - 120fps Native NSScrollView Live Scroll Activity Monitor (Zero SwiftUI Tree Diffs)

extension Notification.Name {
  static let marcoLiveScrollDidStart = Notification.Name("MarcoLiveScrollDidStart")
  static let marcoLiveScrollDidEnd = Notification.Name("MarcoLiveScrollDidEnd")
}

@MainActor
final class MarcoScrollActivityMonitor {
  static let shared = MarcoScrollActivityMonitor()

  /// Intentionally NOT @Published so toggling during 120fps scroll never triggers SwiftUI tree diffs.
  private(set) var isScrolling: Bool = false

  /// Optional lightweight callback fired once on idle -> active-scroll transition.
  var onScrollStarted: (() -> Void)?

  private var isStarted: Bool = false
  private var isLiveScrollActive: Bool = false
  private var notificationObservers: [NSObjectProtocol] = []
  private var scrollWheelMonitor: Any?
  private var settleWorkItem: DispatchWorkItem?
  private let wheelCooldownInterval: TimeInterval = 0.16

  private init() {}

  func startIfNeeded() {
    guard !isStarted else { return }
    isStarted = true

    let center = NotificationCenter.default

    let willStartObs = center.addObserver(
      forName: NSScrollView.willStartLiveScrollNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      if Thread.isMainThread {
        MainActor.assumeIsolated {
          self?.handleLiveScrollWillStart()
        }
      } else {
        Task { @MainActor [weak self] in
          self?.handleLiveScrollWillStart()
        }
      }
    }

    let didScrollObs = center.addObserver(
      forName: NSScrollView.didLiveScrollNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      if Thread.isMainThread {
        MainActor.assumeIsolated {
          self?.handleLiveScrollDidScroll()
        }
      } else {
        Task { @MainActor [weak self] in
          self?.handleLiveScrollDidScroll()
        }
      }
    }

    let didEndObs = center.addObserver(
      forName: NSScrollView.didEndLiveScrollNotification,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      if Thread.isMainThread {
        MainActor.assumeIsolated {
          self?.handleLiveScrollDidEnd()
        }
      } else {
        Task { @MainActor [weak self] in
          self?.handleLiveScrollDidEnd()
        }
      }
    }

    notificationObservers = [willStartObs, didScrollObs, didEndObs]

    scrollWheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
      MainActor.assumeIsolated {
        self?.handleScrollWheelEvent(event)
      }
      return event
    }
  }

  private func handleLiveScrollWillStart() {
    isLiveScrollActive = true
    markScrollingActive(cooldown: 0.36)
  }

  private func handleLiveScrollDidScroll() {
    isLiveScrollActive = true
    markScrollingActive(cooldown: 0.24)
  }

  private func handleLiveScrollDidEnd() {
    isLiveScrollActive = false
    scheduleSettle(after: 0.06)
  }

  private func handleScrollWheelEvent(_ event: NSEvent) {
    let phase = event.phase
    let momentum = event.momentumPhase
    let hasDelta = abs(event.scrollingDeltaY) > 0.01 || abs(event.scrollingDeltaX) > 0.01
    let isEndingPhase =
      ((phase == .ended || phase == .cancelled) && momentum == [])
      || (momentum == .ended || momentum == .cancelled)
    if isEndingPhase && !hasDelta {
      return
    }
    let isActivePhase =
      phase == .began || phase == .changed || momentum == .began || momentum == .changed
    guard hasDelta || isActivePhase else { return }
    markScrollingActive(cooldown: isLiveScrollActive ? 0.24 : wheelCooldownInterval)
  }

  private func markScrollingActive(cooldown: TimeInterval) {
    let didStart = !isScrolling
    isScrolling = true
    if didStart {
      onScrollStarted?()
      NotificationCenter.default.post(name: .marcoLiveScrollDidStart, object: nil)
    }
    scheduleSettle(after: cooldown)
  }

  private func scheduleSettle(after interval: TimeInterval) {
    settleWorkItem?.cancel()
    let work = DispatchWorkItem { [weak self] in
      MainActor.assumeIsolated {
        guard let self = self else { return }
        let wasScrolling = self.isScrolling
        self.settleWorkItem = nil
        self.isLiveScrollActive = false
        self.isScrolling = false
        if wasScrolling {
          NotificationCenter.default.post(name: .marcoLiveScrollDidEnd, object: nil)
        }
      }
    }
    settleWorkItem = work
    DispatchQueue.main.asyncAfter(deadline: .now() + interval, execute: work)
  }
}

// MARK: - Decoupled Sticky Ambient Backdrop Store (Zero MarcoAppStore Hover Re-Diffs)

@MainActor
final class MarcoAmbientBackdropStore: ObservableObject {
  static let shared = MarcoAmbientBackdropStore()

  @Published var ambientGlowColor: Color = Color(red: 0.18, green: 0.34, blue: 0.62)
  @Published var secondaryGlowColor: Color = Color(red: 0.42, green: 0.22, blue: 0.56)
  @Published var highlightGlowColor: Color = Color(red: 0.14, green: 0.46, blue: 0.58)

  private(set) var lastFocusedKey: String = ""
  private var pendingFocusKey: String = ""
  private var pendingFocusTask: Task<Void, Never>?

  private init() {}

  /// Updates the 3-orb cinema ambient palette smoothly over 0.38s without touching MarcoAppStore.
  func updateColor(_ nsColor: NSColor) {
    let srgb = nsColor.usingColorSpace(.sRGB)
      ?? NSColor(srgbRed: 0.18, green: 0.34, blue: 0.62, alpha: 1.0)
    var h: CGFloat = 0
    var s: CGFloat = 0
    var b: CGFloat = 0
    var a: CGFloat = 1
    srgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

    let primarySat = min(0.92, max(0.52, s * 1.18))
    let primaryBri = min(0.78, max(0.44, b * 1.10))
    let primaryNS = NSColor(calibratedHue: h, saturation: primarySat, brightness: primaryBri, alpha: 1.0)

    let secondaryHue = (h + 0.11).truncatingRemainder(dividingBy: 1.0)
    let secondarySat = min(0.88, max(0.46, s * 1.10))
    let secondaryBri = min(0.68, max(0.36, b * 0.96))
    let secondaryNS = NSColor(
      calibratedHue: secondaryHue,
      saturation: secondarySat,
      brightness: secondaryBri,
      alpha: 1.0
    )

    let highlightHue = (h + 0.91).truncatingRemainder(dividingBy: 1.0)
    let highlightSat = min(0.84, max(0.44, s * 1.05))
    let highlightBri = min(0.82, max(0.48, b * 1.16))
    let highlightNS = NSColor(
      calibratedHue: highlightHue,
      saturation: highlightSat,
      brightness: highlightBri,
      alpha: 1.0
    )

    withAnimation(.easeInOut(duration: 0.38)) {
      self.ambientGlowColor = Color(nsColor: primaryNS)
      self.secondaryGlowColor = Color(nsColor: secondaryNS)
      self.highlightGlowColor = Color(nsColor: highlightNS)
    }
  }

  func updateColor(_ color: Color) {
    updateColor(NSColor(color))
  }

  /// Sticky poster ambient focus: ignores calls during active scrolling and debounces rapid
  /// pointer sweeps by 75ms so sweeping across cards triggers a single smooth ambient transition.
  /// Leaving hover to blank space intentionally retains lastFocusedKey.
  func focusPoster(
    siteKey: String = "",
    videoId: String = "",
    title: String = "",
    rawUrl: String
  ) {
    guard !MarcoScrollActivityMonitor.shared.isScrolling else { return }

    let trimmedUrl = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedUrl.isEmpty || !trimmedTitle.isEmpty || !videoId.isEmpty else { return }

    let focusKey = MarcoPosterImageCache.normalizedColorKey(
      siteKey: siteKey,
      videoId: videoId,
      title: trimmedTitle,
      rawUrl: trimmedUrl
    )
    if focusKey == lastFocusedKey && pendingFocusTask == nil {
      return
    }
    if focusKey == pendingFocusKey && pendingFocusTask != nil {
      return
    }

    pendingFocusKey = focusKey
    pendingFocusTask?.cancel()

    pendingFocusTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 75_000_000)
      guard !Task.isCancelled,
            let self = self,
            self.pendingFocusKey == focusKey else {
        return
      }
      guard !MarcoScrollActivityMonitor.shared.isScrolling else {
        self.pendingFocusTask = nil
        self.pendingFocusKey = ""
        return
      }

      if let cached = MarcoPosterImageCache.shared.cachedDominantColor(
        siteKey: siteKey,
        videoId: videoId,
        title: trimmedTitle,
        rawUrl: trimmedUrl
      ) {
        self.lastFocusedKey = focusKey
        self.pendingFocusTask = nil
        self.pendingFocusKey = ""
        self.updateColor(cached)
        return
      }

      guard let color = await MarcoPosterImageCache.shared.fetchOrExtractDominantColor(
        siteKey: siteKey,
        videoId: videoId,
        title: trimmedTitle,
        rawUrl: trimmedUrl
      ) else {
        if self.pendingFocusKey == focusKey {
          self.pendingFocusTask = nil
          self.pendingFocusKey = ""
        }
        return
      }
      guard !Task.isCancelled, self.pendingFocusKey == focusKey else { return }
      guard !MarcoScrollActivityMonitor.shared.isScrolling else {
        self.pendingFocusTask = nil
        self.pendingFocusKey = ""
        return
      }
      self.lastFocusedKey = focusKey
      self.pendingFocusTask = nil
      self.pendingFocusKey = ""
      self.updateColor(color)
    }
  }
}

// MARK: - QR Code Renderer (CoreImage Native)

enum MarcoQRCodeGenerator {
  static func image(from string: String, dimension: CGFloat = 220) -> NSImage? {
    guard !string.isEmpty,
          let data = string.data(using: .utf8),
          let filter = CIFilter(name: "CIQRCodeGenerator") else {
      return nil
    }
    filter.setValue(data, forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let output = filter.outputImage else { return nil }
    let scale = dimension / max(1.0, output.extent.width)
    let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let context = CIContext()
    guard let cgImage = context.createCGImage(transformed, from: transformed.extent) else {
      return nil
    }
    return NSImage(cgImage: cgImage, size: NSSize(width: dimension, height: dimension))
  }
}

// MARK: - Non-Isolated Core RPC Response Decodables

private struct MarcoBridgeCuratedModulesRes: Decodable {
  let modules: [MarcoCuratedModule]
}

private struct MarcoBridgeCastRes: Decodable {
  let cast: [MarcoCastMember]
}

private struct MarcoBridgeFavoriteToggleRes: Decodable {
  let isFavorite: Bool
  let favorites: [MarcoFavorite]
}

private struct MarcoBridgeHistoryListRes: Decodable {
  let history: [MarcoHistoryItem]
}

private struct MarcoBridgeLiveGroupsRes: Decodable {
  let groups: [MarcoLiveGroup]
  let sourceId: String
}

private struct MarcoBridgeAnime4kShadersRes: Decodable {
  let shaderPaths: [String]
}

private struct MarcoBridgeVideoSkipRes: Decodable {
  let skipIntroSec: Int?
  let skipOutroSec: Int?
  let videoSkipRecordCount: Int?
}

private struct MarcoBridgeVideoSkipClearRes: Decodable {
  let videoSkipRecordCount: Int?
}

private struct MarcoBridgeDanmuCommentsRes: Decodable {
  let comments: [MarcoDanmuComment]
}

private struct MarcoBridgeDanmuCandidatesRes: Decodable {
  let candidates: [MarcoDanmuCandidate]
}

private struct MarcoBridgeSubscriptionRefreshRes: Decodable {
  let refreshedCount: Int
  let failedCount: Int
  let message: String
  let snapshot: MarcoAppSnapshot?
}

private struct MarcoBridgeMergeDepotsRes: Decodable {
  let importedCount: Int
  let failedCount: Int
  let failedNames: [String]?
  let message: String
  let snapshot: MarcoAppSnapshot?
}

private struct MarcoBridgeDownloadEnqueueRes: Decodable {
  let addedCount: Int?
  let downloads: [MarcoDownloadTask]
}

private struct MarcoBridgeDownloadsRes: Decodable {
  let downloads: [MarcoDownloadTask]
}

private struct MarcoBridgeNetdiskStatusRes: Decodable {
  let netdiskStatus: [MarcoNetdiskDriveStatus]
  let driveOrder: [String]
}

private struct MarcoBridgeQuarkListRes: Decodable {
  let items: [MarcoQuarkFileItem]
}

private struct MarcoBridgeSettingsUpdateRes: Decodable {
  let settings: MarcoSettings
  let cacheStats: MarcoCacheStats
}

private struct MarcoBridgeCacheClearRes: Decodable {
  let cacheStats: MarcoCacheStats
}

private struct MarcoBridgeSyncRunRes: Decodable {
  let message: String
  let snapshot: MarcoAppSnapshot?
}

private struct MarcoBridgeScrapeCandidatesRes: Decodable {
  let candidates: [MarcoScrapeCandidate]
}

private struct MarcoBridgeEpisodeMetaRes: Decodable {
  let episodes: [MarcoEpisodeMeta]
  let stills: [String]?
}

private struct MarcoBridgeTmdbClearCacheRes: Decodable {
  let success: Bool?
  let cacheCount: Int?
}

private struct MarcoSearchBatchPayload: Decodable, Sendable {
  let searchId: String
  let siteKey: String
  let siteName: String
  let videos: [MarcoVideo]

  enum CodingKeys: String, CodingKey {
    case searchId, siteKey, siteName, videos
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.searchId = c.decodeString(.searchId)
    self.siteKey = c.decodeString(.siteKey)
    let fallbackSiteKey = self.siteKey
    self.siteName = c.decodeString(.siteName, default: fallbackSiteKey)
    self.videos = (try? c.decodeIfPresent([MarcoVideo].self, forKey: .videos)) ?? []
  }
}

private struct MarcoSearchBatchEventEnvelope: Decodable, Sendable {
  let event: String
  let payload: MarcoSearchBatchPayload?
}

// MARK: - Decoupled 100x Global Search Store (Zero MarcoAppStore Streaming Redraws)

@MainActor
final class MarcoSearchStore: ObservableObject {
  @Published var query: String = ""
  @Published var batches: [MarcoSearchResultBatch] = []
  @Published var isSearching: Bool = false
  @Published var selectedSiteKey: String = ""
  @Published var completedSites: Int = 0
  @Published var totalSites: Int = 0
  @Published var hitSiteCount: Int = 0
  @Published var elapsedMs: Int = 0
  @Published var localPreviewVideos: [MarcoVideo] = []

  var activeSearchId: String?

  private var pendingBatches: [String: MarcoSearchResultBatch] = [:]
  private var hasFlushedFirstBatch: Bool = false
  private var flushTask: Task<Void, Never>?
  private var inFlightDecodes: Int = 0
  private var deferredDone: (searchId: String, totalSites: Int, elapsedMs: Int)? = nil
  private var searchStartedAt: Date? = nil

  nonisolated static func titleRelevanceTier(title: String, normalizedQuery: String) -> Int {
    guard !normalizedQuery.isEmpty else { return 3 }
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if t == normalizedQuery { return 0 }
    if t.hasPrefix(normalizedQuery) { return 1 }
    if t.contains(normalizedQuery) { return 2 }
    return 3
  }

  nonisolated static func sortVideosByRelevance(_ videos: [MarcoVideo], query: String) -> [MarcoVideo] {
    let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty, videos.count > 1 else { return videos }
    return videos
      .enumerated()
      .sorted { lhs, rhs in
        let lr = titleRelevanceTier(title: lhs.element.title, normalizedQuery: q)
        let rr = titleRelevanceTier(title: rhs.element.title, normalizedQuery: q)
        if lr != rr { return lr < rr }
        return lhs.offset < rhs.offset
      }
      .map(\.element)
  }

  func resetForNewSearch(
    searchId: String,
    keyword: String,
    estimatedTotalSites: Int,
    localPreview: [MarcoVideo]
  ) {
    flushTask?.cancel()
    flushTask = nil
    pendingBatches.removeAll(keepingCapacity: true)
    deferredDone = nil
    hasFlushedFirstBatch = false
    activeSearchId = searchId
    query = keyword
    batches = []
    selectedSiteKey = ""
    completedSites = 0
    totalSites = max(0, estimatedTotalSites)
    hitSiteCount = 0
    elapsedMs = 0
    localPreviewVideos = localPreview
    searchStartedAt = Date()
    isSearching = true
  }

  func updateTotalSites(_ count: Int, forSearchId searchId: String) {
    guard searchId == activeSearchId, count > 0 else { return }
    totalSites = count
  }

  func cancelActive() -> String? {
    let sid = activeSearchId
    flushTask?.cancel()
    flushTask = nil
    pendingBatches.removeAll()
    deferredDone = nil
    activeSearchId = nil
    isSearching = false
    return sid
  }

  func clearAll() {
    flushTask?.cancel()
    flushTask = nil
    pendingBatches.removeAll()
    deferredDone = nil
    hasFlushedFirstBatch = false
    activeSearchId = nil
    query = ""
    batches = []
    selectedSiteKey = ""
    isSearching = false
    completedSites = 0
    totalSites = 0
    hitSiteCount = 0
    elapsedMs = 0
    localPreviewVideos = []
    searchStartedAt = nil
  }

  func updateProgress(
    searchId: String,
    completed: Int,
    total: Int,
    hitSites: Int,
    elapsedMs: Int
  ) {
    guard searchId == activeSearchId else { return }
    if completed > completedSites {
      completedSites = completed
    }
    if total > 0 && total != totalSites {
      totalSites = total
    }
    let effectiveHits = max(hitSiteCount, hitSites, batches.count)
    if effectiveHits != hitSiteCount {
      hitSiteCount = effectiveHits
    }
    if elapsedMs > 0 {
      self.elapsedMs = elapsedMs
    } else if let started = searchStartedAt {
      self.elapsedMs = max(self.elapsedMs, Int(Date().timeIntervalSince(started) * 1000))
    }
  }

  /// Decodes raw JSON `searchBatch` event and sorts videos off the main thread.
  func decodeAndIngestRawBatchEvent(_ jsonString: String) {
    guard let expectedSearchId = activeSearchId else { return }
    let currentQuery = query
    inFlightDecodes += 1

    Task.detached(priority: .userInitiated) { [weak self] in
      let decoded: (String, String, String, [MarcoVideo])? = {
        guard let data = jsonString.data(using: .utf8),
              let env = try? JSONDecoder().decode(MarcoSearchBatchEventEnvelope.self, from: data),
              env.event == "searchBatch",
              let payload = env.payload,
              payload.searchId == expectedSearchId,
              !payload.videos.isEmpty else {
          return nil
        }
        let sorted = Self.sortVideosByRelevance(payload.videos, query: currentQuery)
        return (payload.searchId, payload.siteKey, payload.siteName, sorted)
      }()

      await MainActor.run { [weak self] in
        guard let self = self else { return }
        self.inFlightDecodes = max(0, self.inFlightDecodes - 1)
        if let (sid, siteKey, siteName, videos) = decoded {
          self.enqueueDecodedBatch(
            searchId: sid,
            siteKey: siteKey,
            siteName: siteName,
            videos: videos
          )
        }
        if self.inFlightDecodes == 0, let done = self.deferredDone {
          self.deferredDone = nil
          self.finalizeSearchDone(
            searchId: done.searchId,
            totalSites: done.totalSites,
            elapsedMs: done.elapsedMs
          )
        }
      }
    }
  }

  /// Fallback off-main decoder when `searchBatch` arrives as serialized `Data`.
  func decodeAndIngestBatchData(
    searchId: String,
    siteKey: String,
    siteName: String,
    rawVideosData: Data
  ) {
    guard searchId == activeSearchId else { return }
    let currentQuery = query
    inFlightDecodes += 1

    Task.detached(priority: .userInitiated) { [weak self] in
      let sortedVideos: [MarcoVideo]? = {
        guard let videos = try? JSONDecoder().decode([MarcoVideo].self, from: rawVideosData),
              !videos.isEmpty else {
          return nil
        }
        return Self.sortVideosByRelevance(videos, query: currentQuery)
      }()

      await MainActor.run { [weak self] in
        guard let self = self else { return }
        self.inFlightDecodes = max(0, self.inFlightDecodes - 1)
        if let videos = sortedVideos {
          self.enqueueDecodedBatch(
            searchId: searchId,
            siteKey: siteKey,
            siteName: siteName,
            videos: videos
          )
        }
        if self.inFlightDecodes == 0, let done = self.deferredDone {
          self.deferredDone = nil
          self.finalizeSearchDone(
            searchId: done.searchId,
            totalSites: done.totalSites,
            elapsedMs: done.elapsedMs
          )
        }
      }
    }
  }

  func enqueueDecodedBatch(
    searchId: String,
    siteKey: String,
    siteName: String,
    videos: [MarcoVideo]
  ) {
    guard searchId == activeSearchId, !videos.isEmpty else { return }
    let resolvedName = siteName.isEmpty ? siteKey : siteName
    let batch = MarcoSearchResultBatch(
      id: "\(searchId)|\(siteKey)",
      siteKey: siteKey,
      siteName: resolvedName,
      videos: videos
    )
    pendingBatches[siteKey] = batch

    if !hasFlushedFirstBatch || !isSearching {
      hasFlushedFirstBatch = true
      flushTask?.cancel()
      flushTask = nil
      flushPendingBatchesNow()
    } else if flushTask == nil {
      flushTask = Task { @MainActor [weak self] in
        try? await Task.sleep(nanoseconds: 55_000_000)
        guard !Task.isCancelled, let self = self else { return }
        self.flushTask = nil
        self.flushPendingBatchesNow()
      }
    }
  }

  func markSearchDone(searchId: String, totalSites: Int, elapsedMs: Int) {
    guard searchId == activeSearchId else { return }
    if inFlightDecodes > 0 {
      deferredDone = (searchId, totalSites, elapsedMs)
      return
    }
    finalizeSearchDone(searchId: searchId, totalSites: totalSites, elapsedMs: elapsedMs)
  }

  private func finalizeSearchDone(searchId: String, totalSites: Int, elapsedMs: Int) {
    guard searchId == activeSearchId else { return }
    flushTask?.cancel()
    flushTask = nil
    flushPendingBatchesNow()

    if totalSites > 0 {
      self.totalSites = totalSites
      self.completedSites = max(self.completedSites, totalSites)
    } else if self.totalSites > 0 {
      self.completedSites = max(self.completedSites, self.totalSites)
    }
    self.hitSiteCount = max(self.hitSiteCount, batches.count)
    if elapsedMs > 0 {
      self.elapsedMs = elapsedMs
    } else if let started = searchStartedAt {
      self.elapsedMs = max(self.elapsedMs, Int(Date().timeIntervalSince(started) * 1000))
    }
    self.isSearching = false
  }

  private func flushPendingBatchesNow() {
    guard !pendingBatches.isEmpty else { return }
    var mergedBySite: [String: MarcoSearchResultBatch] = Dictionary(
      uniqueKeysWithValues: batches.map { ($0.siteKey, $0) }
    )
    for (k, v) in pendingBatches {
      mergedBySite[k] = v
    }
    pendingBatches.removeAll(keepingCapacity: true)

    let normQ = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    let ranked: [(batch: MarcoSearchResultBatch, bestTier: Int, topHits: Int)] = mergedBySite.values.map { batch in
      var best = 3
      var topHits = 0
      for video in batch.videos {
        let tier = Self.titleRelevanceTier(title: video.title, normalizedQuery: normQ)
        if tier < best { best = tier }
        if tier <= 1 { topHits += 1 }
      }
      return (batch, best, topHits)
    }

    let sorted = ranked.sorted { lhs, rhs in
      if lhs.bestTier != rhs.bestTier { return lhs.bestTier < rhs.bestTier }
      if lhs.topHits != rhs.topHits { return lhs.topHits > rhs.topHits }
      if lhs.batch.videos.count != rhs.batch.videos.count {
        return lhs.batch.videos.count > rhs.batch.videos.count
      }
      return lhs.batch.siteName.localizedCaseInsensitiveCompare(rhs.batch.siteName) == .orderedAscending
    }.map(\.batch)

    batches = sorted
    hitSiteCount = max(hitSiteCount, sorted.count)
    if elapsedMs == 0, let started = searchStartedAt {
      elapsedMs = max(1, Int(Date().timeIntervalSince(started) * 1000))
    }
  }
}

// MARK: - Decoupled Site Connectivity Probe Store (Zero Discover/RootShell Redraws)

private struct MarcoBridgeRemoveSitesBatchRes: Decodable {
  let removedCount: Int
  let selectedSiteKey: String
  let sites: [MarcoSite]
  let removedSiteKeys: [String]

  enum CodingKeys: String, CodingKey {
    case removedCount, selectedSiteKey, sites, removedSiteKeys
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.removedCount = c.decodeInt(.removedCount)
    self.selectedSiteKey = c.decodeString(.selectedSiteKey)
    self.sites = (try? c.decodeIfPresent([MarcoSite].self, forKey: .sites)) ?? []
    self.removedSiteKeys = (try? c.decodeIfPresent([String].self, forKey: .removedSiteKeys)) ?? []
  }
}

@MainActor
final class MarcoSiteProbeStore: ObservableObject {
  @Published var isProbing: Bool = false
  @Published var isCleaning: Bool = false
  @Published var completed: Int = 0
  @Published var total: Int = 0
  @Published var reachableCount: Int = 0
  @Published var unreachableCount: Int = 0
  @Published var elapsedMs: Int = 0
  @Published var results: [MarcoSiteConnectivityResult] = []
  @Published var lastCleanupMessage: String = ""

  var activeProbeId: String?

  var unreachableResults: [MarcoSiteConnectivityResult] {
    results.filter { !$0.reachable }
  }

  var reachableResults: [MarcoSiteConnectivityResult] {
    results.filter { $0.reachable }
  }

  var progressFraction: Double {
    guard total > 0 else { return 0 }
    return min(1.0, max(0.0, Double(completed) / Double(total)))
  }

  func resetForNewProbe(probeId: String, estimatedTotal: Int) {
    activeProbeId = probeId
    isProbing = true
    completed = 0
    total = max(0, estimatedTotal)
    reachableCount = 0
    unreachableCount = 0
    elapsedMs = 0
    results = []
    lastCleanupMessage = ""
  }

  func applyProgress(
    probeId: String,
    completed: Int,
    total: Int,
    reachableCount: Int,
    unreachableCount: Int,
    elapsedMs: Int,
    latest: MarcoSiteConnectivityResult?
  ) {
    guard probeId == activeProbeId else { return }
    if completed >= self.completed {
      self.completed = completed
    }
    if total > 0 {
      self.total = total
    }
    self.reachableCount = max(0, reachableCount)
    self.unreachableCount = max(0, unreachableCount)
    if elapsedMs >= 0 {
      self.elapsedMs = elapsedMs
    }
    if let latest = latest, !latest.siteKey.isEmpty {
      if let idx = results.firstIndex(where: { $0.siteKey == latest.siteKey }) {
        results[idx] = latest
      } else {
        results.append(latest)
      }
    }
  }

  func applyDone(
    probeId: String,
    total: Int,
    reachableCount: Int,
    unreachableCount: Int,
    elapsedMs: Int,
    results finalResults: [MarcoSiteConnectivityResult]
  ) {
    guard probeId == activeProbeId else { return }
    let merged = finalResults.isEmpty ? self.results : finalResults
    let sorted = merged.sorted { lhs, rhs in
      if lhs.reachable != rhs.reachable {
        return !lhs.reachable
      }
      if lhs.reachable && lhs.latencyMs != rhs.latencyMs {
        return lhs.latencyMs < rhs.latencyMs
      }
      return lhs.siteName.localizedCaseInsensitiveCompare(rhs.siteName) == .orderedAscending
    }
    self.results = sorted
    let effectiveTotal = max(total, sorted.count)
    self.total = effectiveTotal
    self.completed = max(self.completed, effectiveTotal)
    if !sorted.isEmpty {
      self.reachableCount = sorted.filter(\.reachable).count
      self.unreachableCount = sorted.filter { !$0.reachable }.count
    } else {
      self.reachableCount = max(0, reachableCount)
      self.unreachableCount = max(0, unreachableCount)
    }
    if elapsedMs >= 0 {
      self.elapsedMs = elapsedMs
    }
    self.isProbing = false
  }

  func markCancelled() -> String? {
    let pid = activeProbeId
    activeProbeId = nil
    isProbing = false
    return pid
  }

  func removeCleanedSiteKeys(_ cleanedKeys: Set<String>, message: String) {
    guard !cleanedKeys.isEmpty else { return }
    results.removeAll { cleanedKeys.contains($0.siteKey) }
    reachableCount = results.filter(\.reachable).count
    unreachableCount = results.filter { !$0.reachable }.count
    total = results.count
    completed = min(completed, results.count)
    lastCleanupMessage = message
  }
}

// MARK: - Unified App Store

@MainActor
final class MarcoAppStore: ObservableObject {
  static weak var shared: MarcoAppStore?

  let bridge: MarcoCoreBridge
  let searchStore = MarcoSearchStore()
  let siteProbeStore = MarcoSiteProbeStore()
  weak var mainWindow: MainFlutterWindow?

  // Bootstrap & Meta
  @Published var isBootstrapped = false
  @Published var isLoadingBootstrap = false
  @Published var appVersion = "0.7.1"
  @Published var buildNumber = "77"
  @Published var officialNoticeAckVersion = ""
  @Published var showOfficialNoticeSheet = false

  // Global Poster-Adaptive Ambient Glow forwarded to decoupled MarcoAmbientBackdropStore
  // (never @Published here so hover updates never re-diff MarcoAppStore observers!)
  var ambientGlowColor: Color {
    get { MarcoAmbientBackdropStore.shared.ambientGlowColor }
    set { MarcoAmbientBackdropStore.shared.updateColor(newValue) }
  }

  // Navigation & Overlays
  @Published var selectedSection: MarcoSidebarSection = .discover
  @Published var presentedDetailTarget: DetailNavigationTarget?
  @Published var activePlaybackRequest: MarcoPlaybackRequest?
  @Published var showImportConfigSheet = false
  @Published var showEmbyConnectSheet = false
  @Published var showSubscriptionManagerSheet = false
  @Published var showSiteConnectivitySheet = false
  @Published var showMultiDepotSheet = false
  @Published var multiDepotTargetSubId: String? = nil
  @Published var showNetdiskSheet = false
  @Published var netdiskInitialDrive: String = ""
  @Published var isSyncingNetdisk = false
  @Published var lastNetdiskSyncMessage: String = ""
  @Published var isAuditingNetdisk = false
  @Published var lastNetdiskSyncAudit: MarcoNetdiskSyncAudit? = nil
  @Published var showPrivacyPinSheet = false
  @Published var showUpdateSheet = false
  @Published var showAuthorContactSheet = false

  // TMDB Poster & Backdrop Scraping
  @Published var tmdbConfig = MarcoTmdbConfig()
  @Published var isSavingTmdbConfig = false
  @Published var isTestingTmdb = false
  @Published var lastTmdbTestResult: MarcoTmdbTestResult? = nil

  // Status Toast
  @Published var toastMessage: String?
  @Published var toastIsError = false
  private var toastDismissTask: Task<Void, Never>?

  // Core Snapshot Data
  @Published var settings = MarcoSettings()
  @Published var subscriptions: [MarcoSubscription] = []
  @Published var depots: [MarcoDepot] = []
  @Published var activeDepotName = ""
  @Published var activeDepotUrl = ""
  @Published var isSwitchingDepot = false
  @Published var sites: [MarcoSite] = []
  @Published var removedSiteKeys: [String] = []
  @Published var selectedSiteKey = ""
  @Published var lives: [MarcoLiveSource] = []
  @Published var favorites: [MarcoFavorite] = []
  @Published var history: [MarcoHistoryItem] = []
  @Published var downloads: [MarcoDownloadTask] = []
  @Published var searchHistory: [String] = []
  @Published var netdiskStatus: [MarcoNetdiskDriveStatus] = []
  @Published var driveOrder: [String] = [
    "quark", "uc", "baidu", "ali", "pan115", "thunder", "tianyi", "guangya", "yidong", "pikpak"
  ]
  @Published var syncConfig = MarcoSyncConfig()
  @Published var danmuSettings = MarcoDanmuSettings()
  @Published var spiderStatus = MarcoSpiderStatus()
  @Published var privacyStatus = MarcoPrivacyStatus()
  @Published var cacheStats = MarcoCacheStats()
  @Published var displayRefreshInfo = MarcoDisplayRefreshInfo(
    refreshRateHz: 60,
    vsyncPaced: true,
    isVariableRefresh: false,
    source: "init",
    screenName: ""
  )

  // Discover & Categories
  @Published var homeCategories: [MarcoCategory] = []
  @Published var homeVideos: [MarcoVideo] = []
  @Published var isLoadingHome = false
  @Published var homeError: String?
  @Published var curatedModules: [MarcoCuratedModule] = []
  @Published var isLoadingCurated = false

  @Published var selectedCategoryId = ""
  @Published var categoryVideos: [MarcoVideo] = []
  @Published var categoryPage = 1
  @Published var categoryPageCount = 1
  @Published var isLoadingCategory = false
  @Published var categoryAreaFilter = ""
  @Published var categoryYearFilter = ""

  // Live TV
  @Published var selectedLiveSourceId = ""
  @Published var liveGroups: [MarcoLiveGroup] = []
  @Published var isLoadingLive = false
  @Published var liveError: String?
  @Published var isProbingLive = false
  @Published var liveProbeProgressText = ""
  private var activeLiveProbeId: String?

  // Global Search (forwarded to decoupled searchStore so streaming causes 0 redraws on Discover/TopBar/RootShell)
  var searchQuery: String {
    get { searchStore.query }
    set { searchStore.query = newValue }
  }
  var searchBatches: [MarcoSearchResultBatch] {
    get { searchStore.batches }
    set { searchStore.batches = newValue }
  }
  var isSearching: Bool {
    get { searchStore.isSearching }
    set { searchStore.isSearching = newValue }
  }
  var searchSelectedSiteKey: String {
    get { searchStore.selectedSiteKey }
    set { searchStore.selectedSiteKey = newValue }
  }

  // Detail (optimistic seed video populated synchronously at 0ms on openDetail)
  @Published var detailSeedVideo: MarcoVideo? = nil
  @Published var detailPayload: MarcoDetailPayload?
  @Published var isLoadingDetail = false
  @Published var detailError: String?
  @Published var detailCast: [MarcoCastMember] = []
  @Published var detailEpisodeMeta: [Int: MarcoEpisodeMeta] = [:]
  @Published var isLoadingEpisodeMeta = false

  var activeDetailVideo: MarcoVideo? {
    detailPayload?.video ?? detailSeedVideo
  }

  // Quark Owned Drive
  @Published var quarkFolderStack: [(id: String, name: String)] = [("0", "夸克网盘")]
  @Published var quarkFiles: [MarcoQuarkFileItem] = []
  @Published var isLoadingQuarkFiles = false
  @Published var quarkError: String?

  // LAN Sync & Updates
  @Published var lanServerInfo = MarcoLanServerInfo()
  @Published var updateInfo: MarcoUpdateInfo?
  @Published var isCheckingUpdate = false
  @Published var updateCheckError: String? = nil
  @Published var updateDownloadProgress: Double?
  @Published var updateDownloadStatus: String = ""
  @Published var updateDownloadedFilePath: String? = nil

  // Privacy 5-tap trigger
  private var logoTapTimestamps: [Date] = []

  struct DetailNavigationTarget: Identifiable, Hashable {
    let id: String
    let siteKey: String
    let videoId: String
    let title: String
    let poster: String
    let remarks: String
    let resolveCurated: Bool

    init(
      siteKey: String,
      videoId: String,
      title: String = "",
      poster: String = "",
      remarks: String = "",
      resolveCurated: Bool = false
    ) {
      self.id = "\(siteKey)|\(videoId)"
      self.siteKey = siteKey
      self.videoId = videoId
      self.title = title
      self.poster = poster
      self.remarks = remarks
      self.resolveCurated = resolveCurated
    }
  }

  private var displayObserver: NSObjectProtocol?
  private var homeLoadGen = 0
  private var categoryLoadGen = 0
  private var detailLoadGen = 0

  init(bridge: MarcoCoreBridge, mainWindow: MainFlutterWindow? = nil) {
    self.bridge = bridge
    self.mainWindow = mainWindow
    Self.shared = self
    self.bridge.onRawSearchBatchEvent = { [weak self] rawJson in
      self?.searchStore.decodeAndIngestRawBatchEvent(rawJson)
    }
    self.bridge.onCoreEvent = { [weak self] event, payload in
      self?.handleCoreEvent(event: event, payload: payload)
    }
    self.displayObserver = NotificationCenter.default.addObserver(
      forName: Notification.Name("MarcoMovieDisplayChanged"),
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.refreshDisplayInfoFromWindow()
      }
    }
  }

  var activeSite: MarcoSite? {
    sites.first(where: { $0.key == selectedSiteKey }) ?? sites.first(where: { $0.supported }) ?? sites.first
  }

  var activeDownloadCount: Int {
    downloads.filter { $0.isActive }.count
  }

  var loggedInNetdiskCount: Int {
    netdiskStatus.filter { $0.loggedIn }.count
  }

  // MARK: - Event Handling from Headless Dart Core

  private func handleCoreEvent(event: String, payload: [String: Any]) {
    switch event {
    case "coreReady":
      if !isBootstrapped && !isLoadingBootstrap {
        Task { await bootstrap() }
      }
    case "searchProgress":
      guard let sid = payload["searchId"] as? String else { return }
      let completed = (payload["completed"] as? NSNumber)?.intValue ?? 0
      let total = (payload["total"] as? NSNumber)?.intValue ?? 0
      let hitSites = (payload["hitSites"] as? NSNumber)?.intValue ?? 0
      let elapsedMs = (payload["elapsedMs"] as? NSNumber)?.intValue ?? 0
      searchStore.updateProgress(
        searchId: sid,
        completed: completed,
        total: total,
        hitSites: hitSites,
        elapsedMs: elapsedMs
      )
    case "searchBatch":
      guard let sid = payload["searchId"] as? String, sid == searchStore.activeSearchId else { return }
      let siteKey = (payload["siteKey"] as? String) ?? ""
      let siteName = (payload["siteName"] as? String) ?? siteKey
      if let rawVideos = payload["videos"],
         JSONSerialization.isValidJSONObject(rawVideos),
         let data = try? JSONSerialization.data(withJSONObject: rawVideos) {
        searchStore.decodeAndIngestBatchData(
          searchId: sid,
          siteKey: siteKey,
          siteName: siteName,
          rawVideosData: data
        )
      }
    case "searchDone":
      if let sid = payload["searchId"] as? String {
        let total = (payload["totalSites"] as? NSNumber)?.intValue ?? 0
        let elapsed = (payload["elapsedMs"] as? NSNumber)?.intValue ?? 0
        searchStore.markSearchDone(searchId: sid, totalSites: total, elapsedMs: elapsed)
      }
    case "tmdbPostersUpdated":
      applyTmdbPosterUpdates(payload)
    case "heroArtworkUpdated":
      applyHeroArtworkUpdate(payload)
    case "downloadsUpdated":
      if let raw = payload["downloads"],
         JSONSerialization.isValidJSONObject(raw),
         let data = try? JSONSerialization.data(withJSONObject: raw),
         let decoded = try? JSONDecoder().decode([MarcoDownloadTask].self, from: data) {
        downloads = decoded
      }
    case "historyUpdated":
      if let raw = payload["history"],
         JSONSerialization.isValidJSONObject(raw),
         let data = try? JSONSerialization.data(withJSONObject: raw),
         let decoded = try? JSONDecoder().decode([MarcoHistoryItem].self, from: data) {
        history = decoded
      }
    case "liveProbeProgress":
      if let pid = payload["probeId"] as? String, pid == activeLiveProbeId {
        let done = (payload["completed"] as? NSNumber)?.intValue ?? 0
        let total = (payload["total"] as? NSNumber)?.intValue ?? 0
        liveProbeProgressText = "测速中 \(done)/\(total)"
      }
    case "liveProbeDone":
      if let pid = payload["probeId"] as? String, pid == activeLiveProbeId {
        isProbingLive = false
        liveProbeProgressText = ""
        if let raw = payload["groups"],
           JSONSerialization.isValidJSONObject(raw),
           let data = try? JSONSerialization.data(withJSONObject: raw),
           let decoded = try? JSONDecoder().decode([MarcoLiveGroup].self, from: data) {
          liveGroups = decoded
        }
        if let err = payload["error"] as? String, !err.isEmpty {
          showToast("直播源测速失败：\(err)", isError: true)
        } else {
          showToast("直播源测速完成")
        }
      }
    case "sitesProbeProgress":
      guard let pid = payload["probeId"] as? String, pid == siteProbeStore.activeProbeId else { return }
      let completed = (payload["completed"] as? NSNumber)?.intValue ?? 0
      let total = (payload["total"] as? NSNumber)?.intValue ?? 0
      let reachableCount = (payload["reachableCount"] as? NSNumber)?.intValue ?? 0
      let unreachableCount = (payload["unreachableCount"] as? NSNumber)?.intValue ?? 0
      let elapsedMs = (payload["elapsedMs"] as? NSNumber)?.intValue ?? 0
      var latestItem: MarcoSiteConnectivityResult? = nil
      if let rawLatest = payload["latest"],
         JSONSerialization.isValidJSONObject(rawLatest),
         let data = try? JSONSerialization.data(withJSONObject: rawLatest),
         let decoded = try? JSONDecoder().decode(MarcoSiteConnectivityResult.self, from: data) {
        latestItem = decoded
      }
      siteProbeStore.applyProgress(
        probeId: pid,
        completed: completed,
        total: total,
        reachableCount: reachableCount,
        unreachableCount: unreachableCount,
        elapsedMs: elapsedMs,
        latest: latestItem
      )
    case "sitesProbeDone":
      guard let pid = payload["probeId"] as? String, pid == siteProbeStore.activeProbeId else { return }
      let total = (payload["total"] as? NSNumber)?.intValue ?? 0
      let reachableCount = (payload["reachableCount"] as? NSNumber)?.intValue ?? 0
      let unreachableCount = (payload["unreachableCount"] as? NSNumber)?.intValue ?? 0
      let elapsedMs = (payload["elapsedMs"] as? NSNumber)?.intValue ?? 0
      var decodedResults: [MarcoSiteConnectivityResult] = []
      if let rawResults = payload["results"],
         JSONSerialization.isValidJSONObject(rawResults),
         let data = try? JSONSerialization.data(withJSONObject: rawResults),
         let decoded = try? JSONDecoder().decode([MarcoSiteConnectivityResult].self, from: data) {
        decodedResults = decoded
      }
      siteProbeStore.applyDone(
        probeId: pid,
        total: total,
        reachableCount: reachableCount,
        unreachableCount: unreachableCount,
        elapsedMs: elapsedMs,
        results: decodedResults
      )
      if let err = payload["error"] as? String, !err.isEmpty {
        showToast("片源联通核验失败：\(err)", isError: true)
      } else if siteProbeStore.unreachableCount > 0 {
        showToast("片源核验完成：联通 \(siteProbeStore.reachableCount) · 失联 \(siteProbeStore.unreachableCount)")
      } else if siteProbeStore.total > 0 {
        showToast("片源核验完成：全部 \(siteProbeStore.reachableCount) 个片源联通正常")
      }
    case "refreshProgress":
      if let msg = payload["message"] as? String, !msg.isEmpty {
        showToast(msg)
      }
    case "updateDownloadProgress":
      let rawProgress = (payload["progress"] as? NSNumber)?.doubleValue ?? 0
      let progress = rawProgress.isFinite ? min(1.0, max(0.0, rawProgress)) : 0
      updateDownloadProgress = progress
      let received = max(0, (payload["receivedBytes"] as? NSNumber)?.intValue ?? 0)
      let total = max(0, (payload["totalBytes"] as? NSNumber)?.intValue ?? 0)
      updateDownloadStatus = total > 0
        ? "正在下载 \(MarcoFormatters.byteSize(received)) / \(MarcoFormatters.byteSize(total))"
        : "正在下载 \(MarcoFormatters.byteSize(received))"
    case "detailEnriched":
      let evVideoId = (payload["videoId"] as? String) ?? ""
      let evSiteKey = (payload["siteKey"] as? String) ?? ""
      let evTitle = (payload["title"] as? String) ?? ""
      let currentVideoId = detailPayload?.video.id ?? detailSeedVideo?.id ?? presentedDetailTarget?.videoId ?? ""
      let currentSiteKey = detailPayload?.siteKey ?? detailSeedVideo?.siteKey ?? presentedDetailTarget?.siteKey ?? ""
      let currentTitle = detailPayload?.video.title ?? detailSeedVideo?.title ?? presentedDetailTarget?.title ?? ""
      let matchesCurrent =
        (!evVideoId.isEmpty && evVideoId == currentVideoId && (evSiteKey.isEmpty || currentSiteKey.isEmpty || evSiteKey == currentSiteKey))
        || (!evTitle.isEmpty && evTitle == currentTitle && currentVideoId.isEmpty)
      guard matchesCurrent else { return }

      if let rawCast = payload["cast"],
         JSONSerialization.isValidJSONObject(rawCast),
         let data = try? JSONSerialization.data(withJSONObject: rawCast),
         let decoded = try? JSONDecoder().decode([MarcoCastMember].self, from: data),
         !decoded.isEmpty {
        detailCast = decoded
      }
      if let rawEpisodes = payload["episodes"],
         JSONSerialization.isValidJSONObject(rawEpisodes),
         let data = try? JSONSerialization.data(withJSONObject: rawEpisodes),
         let decoded = try? JSONDecoder().decode([MarcoEpisodeMeta].self, from: data),
         !decoded.isEmpty {
        var merged = detailEpisodeMeta
        for item in decoded where item.episodeNumber > 0 {
          merged[item.episodeNumber] = item
        }
        detailEpisodeMeta = merged
        isLoadingEpisodeMeta = false
      }

      let evPoster = ((payload["poster"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let evLandscapePoster = ((payload["landscapePoster"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let evBackdropRaw = ((payload["backdrop"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let bestLandscape = !evLandscapePoster.isEmpty ? evLandscapePoster : evBackdropRaw
      let evCleanBackdrop = ((payload["cleanBackdrop"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let evCleanBackdropHeaders = (payload["cleanBackdropHeaders"] as? [String: String]) ?? [:]
      let evClearLogoPath = ((payload["clearLogoPath"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let evClearLogoUrl = ((payload["clearLogoUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let evClearLogoAspectRaw = (payload["clearLogoAspect"] as? NSNumber)?.doubleValue ?? 0
      let evClearLogoAspect: Double? = (evClearLogoAspectRaw.isFinite && evClearLogoAspectRaw > 0) ? evClearLogoAspectRaw : nil
      let evOverview = ((payload["overview"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      if !evPoster.isEmpty || !bestLandscape.isEmpty || !evCleanBackdrop.isEmpty || !evClearLogoPath.isEmpty || !evClearLogoUrl.isEmpty || !evOverview.isEmpty {
        if let cur = detailPayload {
          let nextPoster: String? = !evPoster.isEmpty
            ? evPoster
            : (cur.video.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !bestLandscape.isEmpty ? bestLandscape : nil)
          let nextBackdrop: String? = (!bestLandscape.isEmpty && bestLandscape != cur.video.backdrop) ? bestLandscape : nil
          let nextCleanBackdrop: String? = (!evCleanBackdrop.isEmpty && evCleanBackdrop != cur.video.cleanBackdrop) ? evCleanBackdrop : nil
          let nextClearLogoPath: String? = (!evClearLogoPath.isEmpty && evClearLogoPath != cur.video.clearLogoPath) ? evClearLogoPath : nil
          let nextClearLogoUrl: String? = (!evClearLogoUrl.isEmpty && evClearLogoUrl != cur.video.clearLogoUrl) ? evClearLogoUrl : nil
          let nextClearLogoAspect: Double? = (evClearLogoAspect != nil && evClearLogoAspect != cur.video.clearLogoAspect) ? evClearLogoAspect : nil
          let nextDesc: String? = (!evOverview.isEmpty && (cur.video.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || evOverview.count > cur.video.description.count))
            ? evOverview
            : nil
          if (nextPoster != nil && nextPoster != cur.video.poster)
              || nextBackdrop != nil
              || nextCleanBackdrop != nil
              || nextClearLogoPath != nil
              || nextClearLogoUrl != nil
              || nextClearLogoAspect != nil
              || nextDesc != nil {
            let upgradedVideo = cur.video.replacingArtwork(
              poster: nextPoster,
              backdrop: nextBackdrop,
              cleanBackdrop: nextCleanBackdrop,
              clearLogoPath: nextClearLogoPath,
              clearLogoUrl: nextClearLogoUrl,
              clearLogoAspect: nextClearLogoAspect,
              description: nextDesc
            )
            detailPayload = MarcoDetailPayload(
              siteKey: cur.siteKey,
              siteName: cur.siteName,
              video: upgradedVideo,
              isFavorite: cur.isFavorite,
              history: cur.history,
              skipIntroSec: cur.skipIntroSec,
              skipOutroSec: cur.skipOutroSec,
              scrapeOverride: cur.scrapeOverride,
              recommendedLineIndex: cur.recommendedLineIndex
            )
            detailSeedVideo = upgradedVideo
          }
        } else if let seed = detailSeedVideo {
          let nextPoster: String? = !evPoster.isEmpty
            ? evPoster
            : (seed.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !bestLandscape.isEmpty ? bestLandscape : nil)
          let nextBackdrop: String? = (!bestLandscape.isEmpty && bestLandscape != seed.backdrop) ? bestLandscape : nil
          let nextCleanBackdrop: String? = (!evCleanBackdrop.isEmpty && evCleanBackdrop != seed.cleanBackdrop) ? evCleanBackdrop : nil
          let nextClearLogoPath: String? = (!evClearLogoPath.isEmpty && evClearLogoPath != seed.clearLogoPath) ? evClearLogoPath : nil
          let nextClearLogoUrl: String? = (!evClearLogoUrl.isEmpty && evClearLogoUrl != seed.clearLogoUrl) ? evClearLogoUrl : nil
          let nextClearLogoAspect: Double? = (evClearLogoAspect != nil && evClearLogoAspect != seed.clearLogoAspect) ? evClearLogoAspect : nil
          let nextDesc: String? = (!evOverview.isEmpty && seed.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            ? evOverview
            : nil
          if (nextPoster != nil && nextPoster != seed.poster)
              || nextBackdrop != nil
              || nextCleanBackdrop != nil
              || nextClearLogoPath != nil
              || nextClearLogoUrl != nil
              || nextClearLogoAspect != nil
              || nextDesc != nil {
            detailSeedVideo = seed.replacingArtwork(
              poster: nextPoster,
              backdrop: nextBackdrop,
              cleanBackdrop: nextCleanBackdrop,
              clearLogoPath: nextClearLogoPath,
              clearLogoUrl: nextClearLogoUrl,
              clearLogoAspect: nextClearLogoAspect,
              description: nextDesc
            )
          }
        }
        let resolvedDetailTitle = currentTitle.isEmpty ? evTitle : currentTitle
        if !evClearLogoPath.isEmpty || !evClearLogoUrl.isEmpty {
          MarcoClearLogoCache.shared.prewarm(
            diskPath: evClearLogoPath,
            urlString: evClearLogoUrl,
            title: resolvedDetailTitle
          )
        }
        let prewarmBackdrop = !evCleanBackdrop.isEmpty ? evCleanBackdrop : bestLandscape
        if !evPoster.isEmpty || !prewarmBackdrop.isEmpty {
          MarcoPosterImageCache.shared.prewarmTmdbArtwork(
            posterUrl: evPoster,
            backdropUrl: prewarmBackdrop,
            backdropHeaders: !evCleanBackdrop.isEmpty ? evCleanBackdropHeaders : [:],
            title: resolvedDetailTitle,
            year: detailPayload?.video.year ?? detailSeedVideo?.year ?? "",
            videoId: currentVideoId.isEmpty ? evVideoId : currentVideoId,
            siteKey: currentSiteKey.isEmpty ? evSiteKey : currentSiteKey
          )
          let ambientUrl = !prewarmBackdrop.isEmpty ? prewarmBackdrop : evPoster
          if !ambientUrl.isEmpty {
            MarcoAmbientBackdropStore.shared.focusPoster(
              siteKey: currentSiteKey.isEmpty ? evSiteKey : currentSiteKey,
              videoId: currentVideoId.isEmpty ? evVideoId : currentVideoId,
              title: resolvedDetailTitle,
              rawUrl: ambientUrl
            )
          }
        }
      }
    default:
      break
    }
  }

  private func applyTmdbPosterUpdates(_ payload: [String: Any]) {
    guard let updates = payload["updates"] as? [[String: Any]], !updates.isEmpty else { return }

    struct PosterUpgrade {
      let siteKey: String
      let videoId: String
      let titleKey: String
      let rawTitle: String
      let poster: String
      let backdrop: String

      func matches(_ video: MarcoVideo) -> Bool {
        if !videoId.isEmpty && video.id == videoId {
          if siteKey.isEmpty || video.siteKey.isEmpty || video.siteKey == siteKey {
            return true
          }
        }
        if !titleKey.isEmpty && video.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == titleKey {
          if siteKey.isEmpty || video.siteKey.isEmpty || video.siteKey == siteKey {
            return true
          }
        }
        return false
      }
    }

    var parsed: [PosterUpgrade] = []
    parsed.reserveCapacity(updates.count)
    for item in updates {
      let siteKey = ((item["siteKey"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let videoId = ((item["videoId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let rawTitle = ((item["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let poster = ((item["poster"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let landscapePoster = ((item["landscapePoster"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let backdrop = ((item["backdrop"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      let bestLandscape = !landscapePoster.isEmpty ? landscapePoster : backdrop
      guard !poster.isEmpty || !bestLandscape.isEmpty else { continue }
      parsed.append(
        PosterUpgrade(
          siteKey: siteKey,
          videoId: videoId,
          titleKey: rawTitle.lowercased(),
          rawTitle: rawTitle,
          poster: poster,
          backdrop: bestLandscape
        )
      )
    }
    guard !parsed.isEmpty else { return }

    var matchedYears: [String: String] = [:]

    func upgradeVideo(_ video: MarcoVideo) -> (MarcoVideo, Bool) {
      guard let hit = parsed.first(where: { $0.matches(video) }) else {
        return (video, false)
      }
      if !video.year.isEmpty {
        matchedYears["\(hit.siteKey)|\(hit.videoId)|\(hit.titleKey)"] = video.year
      }
      let nextPoster: String
      if !hit.poster.isEmpty {
        nextPoster = hit.poster
      } else if video.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hit.backdrop.isEmpty {
        nextPoster = hit.backdrop
      } else {
        nextPoster = video.poster
      }
      let nextBackdrop: String = !hit.backdrop.isEmpty ? hit.backdrop : video.backdrop
      let posterChanged = !nextPoster.isEmpty && nextPoster != video.poster
      let backdropChanged = !nextBackdrop.isEmpty && nextBackdrop != video.backdrop
      guard posterChanged || backdropChanged else {
        return (video, false)
      }
      return (
        video.replacingArtwork(
          poster: posterChanged ? nextPoster : nil,
          backdrop: backdropChanged ? nextBackdrop : nil
        ),
        true
      )
    }

    var homeChanged = false
    let nextHome = homeVideos.map { video -> MarcoVideo in
      let (updated, changed) = upgradeVideo(video)
      if changed { homeChanged = true }
      return updated
    }
    if homeChanged {
      homeVideos = nextHome
    }

    var curatedChanged = false
    let nextCurated = curatedModules.map { module -> MarcoCuratedModule in
      var modChanged = false
      let nextVids = module.videos.map { video -> MarcoVideo in
        let (updated, changed) = upgradeVideo(video)
        if changed { modChanged = true }
        return updated
      }
      if modChanged {
        curatedChanged = true
        return MarcoCuratedModule(
          id: module.id,
          title: module.title,
          subtitle: module.subtitle,
          badgeText: module.badgeText,
          videos: nextVids
        )
      }
      return module
    }
    if curatedChanged {
      curatedModules = nextCurated
    }

    var categoryChanged = false
    let nextCategory = categoryVideos.map { video -> MarcoVideo in
      let (updated, changed) = upgradeVideo(video)
      if changed { categoryChanged = true }
      return updated
    }
    if categoryChanged {
      categoryVideos = nextCategory
    }

    if let seed = detailSeedVideo {
      let (updated, changed) = upgradeVideo(seed)
      if changed {
        detailSeedVideo = updated
      }
    }
    if let cur = detailPayload {
      let (updated, changed) = upgradeVideo(cur.video)
      if changed {
        detailPayload = MarcoDetailPayload(
          siteKey: cur.siteKey,
          siteName: cur.siteName,
          video: updated,
          isFavorite: cur.isFavorite,
          history: cur.history,
          skipIntroSec: cur.skipIntroSec,
          skipOutroSec: cur.skipOutroSec,
          scrapeOverride: cur.scrapeOverride,
          recommendedLineIndex: cur.recommendedLineIndex
        )
      }
    }

    for hit in parsed.prefix(12) {
      let year = matchedYears["\(hit.siteKey)|\(hit.videoId)|\(hit.titleKey)"] ?? ""
      MarcoPosterImageCache.shared.prewarmTmdbArtwork(
        posterUrl: hit.poster,
        backdropUrl: hit.backdrop,
        title: hit.rawTitle,
        year: year,
        videoId: hit.videoId,
        siteKey: hit.siteKey
      )
    }
  }

  private func applyHeroArtworkUpdate(_ payload: [String: Any]) {
    let siteKey = ((payload["siteKey"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let videoId = ((payload["videoId"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let rawTitle = ((payload["title"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let titleKey = rawTitle.lowercased()
    let cleanBackdrop = ((payload["cleanBackdrop"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let cleanBackdropHeaders = (payload["cleanBackdropHeaders"] as? [String: String]) ?? [:]
    let clearLogoPath = ((payload["clearLogoPath"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let clearLogoUrl = ((payload["clearLogoUrl"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let rawAspect = (payload["clearLogoAspect"] as? NSNumber)?.doubleValue ?? 0
    let clearLogoAspect: Double = (rawAspect.isFinite && rawAspect > 0) ? rawAspect : 0

    guard !cleanBackdrop.isEmpty || !clearLogoPath.isEmpty || !clearLogoUrl.isEmpty else { return }

    var matchedYear = ""

    func matches(_ video: MarcoVideo) -> Bool {
      if !videoId.isEmpty && video.id == videoId {
        if siteKey.isEmpty || video.siteKey.isEmpty || video.siteKey == siteKey {
          return true
        }
      }
      if !titleKey.isEmpty && video.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == titleKey {
        if siteKey.isEmpty || video.siteKey.isEmpty || video.siteKey == siteKey {
          return true
        }
      }
      return false
    }

    func upgradeVideo(_ video: MarcoVideo) -> (MarcoVideo, Bool) {
      guard matches(video) else { return (video, false) }
      if matchedYear.isEmpty && !video.year.isEmpty {
        matchedYear = video.year
      }
      let currentBackdrop = video.backdrop.trimmingCharacters(in: .whitespacesAndNewlines)
      let currentBackdropLower = currentBackdrop.lowercased()
      let currentBackdropLooksLowRes = currentBackdrop.isEmpty
        || currentBackdropLower.contains("/view/photo/sqxs/")
        || currentBackdropLower.contains("/view/photo/s/")
        || currentBackdropLower.contains("/view/photo/m/")
        || currentBackdropLower.contains("/t/p/w300/")
        || currentBackdropLower.contains("tse1-mm.cn.bing.net/th/id/oip")
      let nextCleanBackdrop: String? = (!cleanBackdrop.isEmpty && cleanBackdrop != video.cleanBackdrop) ? cleanBackdrop : nil
      let nextBackdrop: String? = (currentBackdropLooksLowRes && !cleanBackdrop.isEmpty && cleanBackdrop != currentBackdrop) ? cleanBackdrop : nil
      let nextLogoPath: String? = (!clearLogoPath.isEmpty && clearLogoPath != video.clearLogoPath) ? clearLogoPath : nil
      let nextLogoUrl: String? = (!clearLogoUrl.isEmpty && clearLogoUrl != video.clearLogoUrl) ? clearLogoUrl : nil
      let nextLogoAspect: Double? = (clearLogoAspect > 0 && clearLogoAspect != video.clearLogoAspect) ? clearLogoAspect : nil
      guard nextCleanBackdrop != nil
          || nextBackdrop != nil
          || nextLogoPath != nil
          || nextLogoUrl != nil
          || nextLogoAspect != nil else {
        return (video, false)
      }
      // Preserve vertical `poster` intact for grid cards while upgrading Hero/Detail artwork cleanly.
      return (
        video.replacingArtwork(
          backdrop: nextBackdrop,
          cleanBackdrop: nextCleanBackdrop,
          clearLogoPath: nextLogoPath,
          clearLogoUrl: nextLogoUrl,
          clearLogoAspect: nextLogoAspect
        ),
        true
      )
    }

    var homeChanged = false
    let nextHome = homeVideos.map { video -> MarcoVideo in
      let (updated, changed) = upgradeVideo(video)
      if changed { homeChanged = true }
      return updated
    }
    if homeChanged {
      homeVideos = nextHome
    }

    var curatedChanged = false
    let nextCurated = curatedModules.map { module -> MarcoCuratedModule in
      var modChanged = false
      let nextVids = module.videos.map { video -> MarcoVideo in
        let (updated, changed) = upgradeVideo(video)
        if changed { modChanged = true }
        return updated
      }
      if modChanged {
        curatedChanged = true
        return MarcoCuratedModule(
          id: module.id,
          title: module.title,
          subtitle: module.subtitle,
          badgeText: module.badgeText,
          videos: nextVids
        )
      }
      return module
    }
    if curatedChanged {
      curatedModules = nextCurated
    }

    var categoryChanged = false
    let nextCategory = categoryVideos.map { video -> MarcoVideo in
      let (updated, changed) = upgradeVideo(video)
      if changed { categoryChanged = true }
      return updated
    }
    if categoryChanged {
      categoryVideos = nextCategory
    }

    if let seed = detailSeedVideo {
      let (updated, changed) = upgradeVideo(seed)
      if changed {
        detailSeedVideo = updated
      }
    }
    if let cur = detailPayload {
      let (updated, changed) = upgradeVideo(cur.video)
      if changed {
        detailPayload = MarcoDetailPayload(
          siteKey: cur.siteKey,
          siteName: cur.siteName,
          video: updated,
          isFavorite: cur.isFavorite,
          history: cur.history,
          skipIntroSec: cur.skipIntroSec,
          skipOutroSec: cur.skipOutroSec,
          scrapeOverride: cur.scrapeOverride,
          recommendedLineIndex: cur.recommendedLineIndex
        )
      }
    }

    if !clearLogoPath.isEmpty || !clearLogoUrl.isEmpty {
      MarcoClearLogoCache.shared.prewarm(
        diskPath: clearLogoPath,
        urlString: clearLogoUrl,
        title: rawTitle
      )
    }
    if !cleanBackdrop.isEmpty {
      MarcoPosterImageCache.shared.prewarmTmdbArtwork(
        posterUrl: "",
        backdropUrl: cleanBackdrop,
        backdropHeaders: cleanBackdropHeaders,
        title: rawTitle,
        year: matchedYear,
        videoId: videoId,
        siteKey: siteKey
      )
    }
  }

  // MARK: - Toast

  func showToast(_ message: String, isError: Bool = false) {
    toastMessage = message
    toastIsError = isError
    toastDismissTask?.cancel()
    toastDismissTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: 3_200_000_000)
      if !Task.isCancelled {
        self?.toastMessage = nil
      }
    }
  }

  // MARK: - Bootstrap & Appearance

  func refreshDisplayInfoFromWindow() {
    guard let win = mainWindow else { return }
    let info = win.marcoBuildDisplayRefreshInfo()
    displayRefreshInfo = MarcoDisplayRefreshInfo(
      refreshRateHz: (info["refreshRateHz"] as? NSNumber)?.doubleValue ?? 60.0,
      vsyncPaced: (info["vsyncPaced"] as? Bool) ?? true,
      isVariableRefresh: (info["isVariableRefresh"] as? Bool) ?? false,
      source: (info["source"] as? String) ?? "unknown",
      screenName: (info["screenName"] as? String) ?? ""
    )
  }

  func applyThemeModeToApp(_ mode: String) {
    switch mode.lowercased() {
    case "light":
      NSApp.appearance = NSAppearance(named: NSAppearance.Name.aqua)
    case "dark":
      NSApp.appearance = NSAppearance(named: NSAppearance.Name.darkAqua)
    default:
      NSApp.appearance = nil
    }
    mainWindow?.marcoApplyThemeMode(mode)
  }

  func applySnapshot(_ snapshot: MarcoAppSnapshot) {
    appVersion = snapshot.appVersion
    buildNumber = snapshot.buildNumber
    officialNoticeAckVersion = snapshot.officialNoticeAckVersion
    selectedSiteKey = snapshot.selectedSiteKey
    activeDepotName = snapshot.activeDepotName
    activeDepotUrl = snapshot.activeDepotUrl
    settings = snapshot.settings
    subscriptions = snapshot.subscriptions
    depots = snapshot.depots
    sites = snapshot.sites
    removedSiteKeys = snapshot.removedSiteKeys
    lives = snapshot.lives
    favorites = snapshot.favorites
    history = snapshot.history
    downloads = snapshot.downloads
    searchHistory = snapshot.searchHistory
    netdiskStatus = snapshot.netdiskStatus
    driveOrder = snapshot.driveOrder
    syncConfig = snapshot.syncConfig
    danmuSettings = snapshot.danmuSettings
    spiderStatus = snapshot.spiderStatus
    privacyStatus = snapshot.privacyStatus
    cacheStats = snapshot.cacheStats

    if selectedLiveSourceId.isEmpty, let firstLive = lives.first {
      selectedLiveSourceId = firstLive.id
    }
    applyThemeModeToApp(settings.appThemeMode)
  }

  func bootstrap() async {
    guard !isLoadingBootstrap else { return }
    isLoadingBootstrap = true
    refreshDisplayInfoFromWindow()
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call("bootstrap")
      applySnapshot(snapshot)
      isBootstrapped = true
      if officialNoticeAckVersion != appVersion {
        showOfficialNoticeSheet = true
      }
      Task { @MainActor [weak self] in
        await self?.loadTmdbConfig()
      }
      async let homeTask: Void = loadHome(forceRefresh: false)
      async let curatedTask: Void = loadCuratedModules(forceRefresh: false)
      _ = await (homeTask, curatedTask)
    } catch {
      showToast("初始化核心失败：\(error.localizedDescription)", isError: true)
    }
    isLoadingBootstrap = false
  }

  func acknowledgeOfficialNotice() async {
    officialNoticeAckVersion = appVersion
    showOfficialNoticeSheet = false
    try? await bridge.callVoid("ackOfficialNotice", params: ["version": appVersion])
  }

  // MARK: - Privacy 5-Tap Trigger

  func handleBrandLogoTap() {
    let now = Date()
    logoTapTimestamps = logoTapTimestamps.filter { now.timeIntervalSince($0) < 2.5 }
    logoTapTimestamps.append(now)
    if logoTapTimestamps.count >= 5 {
      logoTapTimestamps.removeAll()
      if privacyStatus.unlocked {
        Task { await lockPrivacySpace() }
      } else {
        showPrivacyPinSheet = true
      }
    }
  }

  func unlockPrivacySpace(pin: String) async -> Bool {
    do {
      let method = privacyStatus.hasPin ? "privacyUnlock" : "privacySetPin"
      let snapshot: MarcoAppSnapshot = try await bridge.call(method, params: ["pin": pin])
      applySnapshot(snapshot)
      showPrivacyPinSheet = false
      showToast("已进入隐私空间")
      await loadHome(forceRefresh: true)
      return true
    } catch {
      showToast(error.localizedDescription, isError: true)
      return false
    }
  }

  func lockPrivacySpace() async {
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call("privacyLock")
      applySnapshot(snapshot)
      showToast("已退出隐私空间")
      await loadHome(forceRefresh: true)
    } catch {
      showToast(error.localizedDescription, isError: true)
    }
  }

  // MARK: - Home, Curated & Categories

  func selectSite(_ key: String) async {
    selectedSiteKey = key
    do {
      try await bridge.callVoid("selectSite", params: ["siteKey": key])
      selectedCategoryId = ""
      categoryVideos = []
      await loadHome(forceRefresh: false)
    } catch {
      showToast("切换片源失败：\(error.localizedDescription)", isError: true)
    }
  }

  func loadHome(forceRefresh: Bool) async {
    homeLoadGen += 1
    let gen = homeLoadGen
    guard let site = activeSite else {
      homeCategories = []
      homeVideos = []
      homeError = nil
      isLoadingHome = false
      return
    }
    isLoadingHome = true
    homeError = nil
    do {
      let payload: MarcoHomePayload = try await bridge.call(
        "fetchHome",
        params: ["siteKey": site.key, "forceRefresh": forceRefresh]
      )
      guard gen == homeLoadGen else { return }
      homeCategories = payload.categories
      homeVideos = payload.listing.videos
      if selectedCategoryId.isEmpty, let firstCat = payload.categories.first {
        selectedCategoryId = firstCat.id
      }
    } catch {
      guard gen == homeLoadGen else { return }
      homeError = error.localizedDescription
    }
    if gen == homeLoadGen {
      isLoadingHome = false
    }
  }

  func loadCuratedModules(forceRefresh: Bool) async {
    guard settings.showCuratedDiscovery else { return }
    if !forceRefresh && !curatedModules.isEmpty { return }
    isLoadingCurated = true
    if let res: MarcoBridgeCuratedModulesRes = try? await bridge.call(
      "fetchCuratedModules",
      params: ["forceRefresh": forceRefresh]
    ) {
      curatedModules = res.modules
    }
    isLoadingCurated = false
  }

  func loadCategory(categoryId: String, reset: Bool = true) async {
    guard let site = activeSite else { return }
    categoryLoadGen += 1
    let gen = categoryLoadGen
    if reset {
      selectedCategoryId = categoryId
      categoryPage = 1
      categoryPageCount = 1
      categoryVideos = []
    }
    let nextPage = reset ? 1 : (categoryPage + 1)
    if !reset && nextPage > categoryPageCount { return }
    isLoadingCategory = true
    do {
      var params: [String: Any] = [
        "siteKey": site.key,
        "categoryId": categoryId,
        "page": nextPage,
      ]
      if !categoryAreaFilter.isEmpty { params["area"] = categoryAreaFilter }
      if !categoryYearFilter.isEmpty { params["year"] = categoryYearFilter }
      let listing: MarcoListing = try await bridge.call("fetchCategory", params: params)
      guard gen == categoryLoadGen else { return }
      categoryPage = listing.page
      categoryPageCount = max(listing.pageCount, listing.page)
      if reset {
        categoryVideos = listing.videos
      } else {
        categoryVideos.append(contentsOf: listing.videos)
      }
    } catch {
      guard gen == categoryLoadGen else { return }
      showToast("加载分类失败：\(error.localizedDescription)", isError: true)
    }
    if gen == categoryLoadGen {
      isLoadingCategory = false
    }
  }

  // MARK: - Search

  private func buildLocalSearchPreview(for keyword: String) -> [MarcoVideo] {
    let q = keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    guard !q.isEmpty else { return [] }
    var seen = Set<String>()
    var scored: [(video: MarcoVideo, rank: Int, order: Int)] = []
    var order = 0

    func consider(_ video: MarcoVideo) {
      let title = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
      let actor = video.actor.trimmingCharacters(in: .whitespacesAndNewlines)
      let lowerTitle = title.lowercased()
      let lowerActor = actor.lowercased()
      let rank: Int
      if lowerTitle == q {
        rank = 0
      } else if lowerTitle.hasPrefix(q) {
        rank = 1
      } else if lowerTitle.contains(q) {
        rank = 2
      } else if !lowerActor.isEmpty && lowerActor.contains(q) {
        rank = 3
      } else {
        return
      }
      let dedupKey = video.id.isEmpty
        ? "\(video.siteKey)|\(lowerTitle)"
        : "\(video.siteKey)|\(video.id)"
      guard !seen.contains(dedupKey) else { return }
      seen.insert(dedupKey)
      scored.append((video, rank, order))
      order += 1
    }

    for video in homeVideos {
      consider(video)
    }
    for module in curatedModules {
      for video in module.videos {
        consider(video)
      }
    }
    for video in categoryVideos {
      consider(video)
    }

    return scored
      .sorted { lhs, rhs in
        if lhs.rank != rhs.rank { return lhs.rank < rhs.rank }
        return lhs.order < rhs.order
      }
      .prefix(24)
      .map(\.video)
  }

  func startGlobalSearch(_ query: String, forceRefresh: Bool = false) async {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    if let prev = searchStore.cancelActive(), !prev.isEmpty {
      Task { [weak self] in
        try? await self?.bridge.callVoid("searchCancel", params: ["searchId": prev])
      }
    }
    guard !trimmed.isEmpty else {
      searchStore.clearAll()
      return
    }
    let sid = UUID().uuidString
    let estimatedTotal = sites.filter { $0.searchable && $0.supported }.count
    let localPreview = buildLocalSearchPreview(for: trimmed)
    searchStore.resetForNewSearch(
      searchId: sid,
      keyword: trimmed,
      estimatedTotalSites: estimatedTotal,
      localPreview: localPreview
    )
    if !searchHistory.contains(trimmed) {
      searchHistory.insert(trimmed, at: 0)
    }
    do {
      let resp = try await bridge.callDictionary(
        "searchStart",
        params: [
          "searchId": sid,
          "keyword": trimmed,
          "forceRefresh": forceRefresh,
        ]
      )
      let totalSites = (resp["totalSites"] as? NSNumber)?.intValue ?? 0
      searchStore.updateTotalSites(totalSites, forSearchId: sid)
    } catch {
      if searchStore.activeSearchId == sid {
        searchStore.isSearching = false
      }
      showToast("搜索失败：\(error.localizedDescription)", isError: true)
    }
  }

  func cancelGlobalSearch() async {
    guard let sid = searchStore.cancelActive(), !sid.isEmpty else { return }
    try? await bridge.callVoid("searchCancel", params: ["searchId": sid])
  }

  func clearSearchHistory() async {
    searchHistory = []
    try? await bridge.callVoid("clearSearchHistory")
  }

  // MARK: - Detail & Cast & Scraping

  private func presentDetailOptimistically(
    target: DetailNavigationTarget,
    seedVideo: MarcoVideo
  ) {
    let isSwitchingVideo: Bool = {
      guard let existing = detailPayload else { return true }
      if existing.video.id != target.videoId { return true }
      if !target.siteKey.isEmpty && !existing.siteKey.isEmpty && existing.siteKey != target.siteKey {
        return true
      }
      return false
    }()

    detailSeedVideo = seedVideo
    if isSwitchingVideo {
      detailPayload = nil
      detailCast = []
      detailEpisodeMeta = [:]
    }
    detailError = nil
    presentedDetailTarget = target
    MarcoAmbientBackdropStore.shared.focusPoster(
      siteKey: target.siteKey,
      videoId: target.videoId,
      title: target.title,
      rawUrl: seedVideo.preferredHeroCleanBackdropUrl
    )
    Task { await loadDetail(for: target) }
  }

  func openDetail(video: MarcoVideo, resolveCurated: Bool = false) {
    let resolvedSiteKey = video.siteKey.isEmpty ? (activeSite?.key ?? "") : video.siteKey
    let resolvedSiteName = video.siteName.isEmpty
      ? (sites.first(where: { $0.key == resolvedSiteKey })?.name ?? "")
      : video.siteName
    let seed = MarcoVideo(
      id: video.id,
      siteKey: resolvedSiteKey,
      siteName: resolvedSiteName,
      title: video.title,
      poster: video.poster,
      backdrop: video.backdrop,
      posterHeaders: video.posterHeaders,
      remarks: video.remarks,
      year: video.year,
      area: video.area,
      actor: video.actor,
      description: video.description,
      tag: video.tag,
      doubanScore: video.doubanScore,
      rtScore: video.rtScore,
      lines: video.lines,
      sourceWarnings: video.sourceWarnings,
      badges: video.badges,
      cleanBackdrop: video.cleanBackdrop,
      clearLogoPath: video.clearLogoPath,
      clearLogoUrl: video.clearLogoUrl,
      clearLogoAspect: video.clearLogoAspect
    )
    let target = DetailNavigationTarget(
      siteKey: resolvedSiteKey,
      videoId: video.id,
      title: video.title,
      poster: video.poster,
      remarks: video.remarks,
      resolveCurated: resolveCurated || video.siteKey == "__curated_discovery__"
    )
    presentDetailOptimistically(target: target, seedVideo: seed)
  }

  func openDetailFromFavorite(_ fav: MarcoFavorite) {
    let resolvedSiteName = sites.first(where: { $0.key == fav.site })?.name ?? ""
    let seed = MarcoVideo(
      id: fav.videoId,
      siteKey: fav.site,
      siteName: resolvedSiteName,
      title: fav.title,
      poster: fav.poster,
      remarks: fav.remarks
    )
    let target = DetailNavigationTarget(
      siteKey: fav.site,
      videoId: fav.videoId,
      title: fav.title,
      poster: fav.poster,
      remarks: fav.remarks
    )
    presentDetailOptimistically(target: target, seedVideo: seed)
  }

  func openDetailFromHistory(_ item: MarcoHistoryItem) {
    let resolvedSiteName = sites.first(where: { $0.key == item.site })?.name ?? ""
    let seed = MarcoVideo(
      id: item.videoId,
      siteKey: item.site,
      siteName: resolvedSiteName,
      title: item.title,
      poster: item.poster,
      remarks: item.episode
    )
    let target = DetailNavigationTarget(
      siteKey: item.site,
      videoId: item.videoId,
      title: item.title,
      poster: item.poster,
      remarks: item.episode
    )
    presentDetailOptimistically(target: target, seedVideo: seed)
  }

  func prefetchHeroArtwork(videos: [MarcoVideo], activeIndex: Int) {
    guard !videos.isEmpty else { return }
    let safeIndex = min(max(0, activeIndex), videos.count - 1)
    let activeSitePrivate = sites.first(where: { $0.key == videos[safeIndex].siteKey })?.isPrivate ?? false
    let isPrivateContext = privacyStatus.unlocked || activeSitePrivate
    MarcoClearLogoCache.shared.prefetchLogos(
      videos: videos,
      activeIndex: safeIndex,
      tmdbConfig: tmdbConfig,
      isPrivate: isPrivateContext
    )
    for offset in [0, 1, 2] {
      let idx = safeIndex + offset
      guard idx >= 0 && idx < videos.count else { continue }
      let v = videos[idx]
      if !v.cleanBackdrop.isEmpty {
        MarcoPosterImageCache.shared.prewarmTmdbArtwork(
          posterUrl: "",
          backdropUrl: v.cleanBackdrop,
          title: v.title,
          year: v.year,
          videoId: v.id,
          siteKey: v.siteKey
        )
      }
    }
    let items: [[String: Any]] = videos.map { v in
      [
        "siteKey": v.siteKey,
        "videoId": v.id,
        "title": v.title,
        "year": v.year,
        "remarks": v.remarks,
        "tag": v.tag,
      ]
    }
    Task { [weak self] in
      guard let self = self else { return }
      _ = try? await self.bridge.callDictionary(
        "prefetchHeroArtwork",
        params: [
          "items": items,
          "activeIndex": safeIndex,
        ]
      )
    }
  }

  func focusAmbient(
    siteKey: String = "",
    videoId: String = "",
    title: String = "",
    rawUrl: String
  ) {
    MarcoAmbientBackdropStore.shared.focusPoster(
      siteKey: siteKey,
      videoId: videoId,
      title: title,
      rawUrl: rawUrl
    )
  }

  func updateAmbientColor(_ nsColor: NSColor) {
    MarcoAmbientBackdropStore.shared.updateColor(nsColor)
  }

  func updateAmbientGlow(_ color: Color) {
    MarcoAmbientBackdropStore.shared.updateColor(color)
  }

  func updateAmbientGlowFromPoster(
    urlString: String,
    title: String = "",
    year: String = "",
    videoId: String = "",
    siteKey: String = "",
    preferHd: Bool = false,
    isLandscape: Bool = false
  ) {
    MarcoAmbientBackdropStore.shared.focusPoster(
      siteKey: siteKey,
      videoId: videoId,
      title: title,
      rawUrl: urlString
    )
  }

  func loadDetail(for target: DetailNavigationTarget) async {
    detailLoadGen += 1
    let gen = detailLoadGen
    isLoadingDetail = true
    detailError = nil
    let shouldResetExisting: Bool = {
      guard let existing = detailPayload else { return true }
      if existing.video.id != target.videoId { return true }
      if !target.siteKey.isEmpty && !existing.siteKey.isEmpty && existing.siteKey != target.siteKey {
        return true
      }
      return false
    }()
    if shouldResetExisting {
      detailPayload = nil
      detailCast = []
      detailEpisodeMeta = [:]
    }
    if detailSeedVideo == nil || detailSeedVideo?.id != target.videoId {
      detailSeedVideo = MarcoVideo(
        id: target.videoId,
        siteKey: target.siteKey,
        siteName: sites.first(where: { $0.key == target.siteKey })?.name ?? "",
        title: target.title,
        poster: target.poster,
        remarks: target.remarks
      )
    }
    isLoadingEpisodeMeta = false
    do {
      let payload: MarcoDetailPayload = try await bridge.call(
        "fetchDetail",
        params: [
          "siteKey": target.siteKey,
          "videoId": target.videoId,
          "title": target.title,
          "poster": target.poster,
          "remarks": target.remarks,
          "resolveCurated": target.resolveCurated || target.videoId.hasPrefix("curated:"),
        ]
      )
      guard gen == detailLoadGen, presentedDetailTarget?.id == target.id else { return }
      let preservedBackdrop = payload.video.backdrop.isEmpty ? (detailSeedVideo?.backdrop ?? "") : payload.video.backdrop
      let preservedCleanBackdrop = payload.video.cleanBackdrop.isEmpty ? (detailSeedVideo?.cleanBackdrop ?? "") : payload.video.cleanBackdrop
      let preservedLogoPath = payload.video.clearLogoPath.isEmpty ? (detailSeedVideo?.clearLogoPath ?? "") : payload.video.clearLogoPath
      let preservedLogoUrl = payload.video.clearLogoUrl.isEmpty ? (detailSeedVideo?.clearLogoUrl ?? "") : payload.video.clearLogoUrl
      let preservedLogoAspect = payload.video.clearLogoAspect > 0 ? payload.video.clearLogoAspect : (detailSeedVideo?.clearLogoAspect ?? 0)
      let needsArtworkCarry =
        (!preservedBackdrop.isEmpty && preservedBackdrop != payload.video.backdrop)
        || (!preservedCleanBackdrop.isEmpty && preservedCleanBackdrop != payload.video.cleanBackdrop)
        || (!preservedLogoPath.isEmpty && preservedLogoPath != payload.video.clearLogoPath)
        || (!preservedLogoUrl.isEmpty && preservedLogoUrl != payload.video.clearLogoUrl)
        || (preservedLogoAspect > 0 && preservedLogoAspect != payload.video.clearLogoAspect)
      let effectivePayload: MarcoDetailPayload
      if needsArtworkCarry {
        effectivePayload = MarcoDetailPayload(
          siteKey: payload.siteKey,
          siteName: payload.siteName,
          video: payload.video.replacingArtwork(
            backdrop: preservedBackdrop.isEmpty ? nil : preservedBackdrop,
            cleanBackdrop: preservedCleanBackdrop.isEmpty ? nil : preservedCleanBackdrop,
            clearLogoPath: preservedLogoPath.isEmpty ? nil : preservedLogoPath,
            clearLogoUrl: preservedLogoUrl.isEmpty ? nil : preservedLogoUrl,
            clearLogoAspect: preservedLogoAspect > 0 ? preservedLogoAspect : nil
          ),
          isFavorite: payload.isFavorite,
          history: payload.history,
          skipIntroSec: payload.skipIntroSec,
          skipOutroSec: payload.skipOutroSec,
          scrapeOverride: payload.scrapeOverride,
          recommendedLineIndex: payload.recommendedLineIndex
        )
      } else {
        effectivePayload = payload
      }
      detailPayload = effectivePayload
      detailSeedVideo = effectivePayload.video
      isLoadingDetail = false
      let resolvedAmbientUrl = effectivePayload.video.preferredHeroCleanBackdropUrl.isEmpty
        ? target.poster
        : effectivePayload.video.preferredHeroCleanBackdropUrl
      if !resolvedAmbientUrl.isEmpty {
        MarcoAmbientBackdropStore.shared.focusPoster(
          siteKey: effectivePayload.siteKey.isEmpty ? target.siteKey : effectivePayload.siteKey,
          videoId: effectivePayload.video.id.isEmpty ? target.videoId : effectivePayload.video.id,
          title: effectivePayload.video.title.isEmpty ? target.title : effectivePayload.video.title,
          rawUrl: resolvedAmbientUrl
        )
      }

      // Fetch cast avatars & per-episode real synopses/stills in parallel without blocking detail display
      let resolvedTitle = payload.video.title.isEmpty ? target.title : payload.video.title
      let resolvedYear = payload.video.year
      let maxEpCount = payload.video.lines.map(\.episodes.count).max() ?? 0

      if !payload.video.actor.isEmpty {
        Task { @MainActor [weak self] in
          guard let self = self else { return }
          if let castRes: MarcoBridgeCastRes = try? await self.bridge.call(
            "fetchCastAvatars",
            params: [
              "title": resolvedTitle,
              "actorRaw": payload.video.actor,
              "year": resolvedYear,
            ]
          ) {
            guard gen == self.detailLoadGen, self.presentedDetailTarget?.id == target.id else { return }
            self.detailCast = castRes.cast
          }
        }
      }

      if !resolvedTitle.isEmpty {
        isLoadingEpisodeMeta = true
        Task { @MainActor [weak self] in
          guard let self = self else { return }
          defer {
            if gen == self.detailLoadGen {
              self.isLoadingEpisodeMeta = false
            }
          }
          if let metaRes: MarcoBridgeEpisodeMetaRes = try? await self.bridge.call(
            "fetchEpisodeMetadata",
            params: [
              "title": resolvedTitle,
              "year": resolvedYear,
              "episodeCount": maxEpCount,
            ]
          ) {
            guard gen == self.detailLoadGen, self.presentedDetailTarget?.id == target.id else { return }
            var map: [Int: MarcoEpisodeMeta] = [:]
            for item in metaRes.episodes where item.episodeNumber > 0 {
              map[item.episodeNumber] = item
            }
            self.detailEpisodeMeta = map
          }
        }
      }
      return
    } catch {
      guard gen == detailLoadGen, presentedDetailTarget?.id == target.id else { return }
      detailError = error.localizedDescription
    }
    if gen == detailLoadGen {
      isLoadingDetail = false
    }
  }

  func toggleFavorite(siteKey: String, video: MarcoVideo) async {
    do {
      let res: MarcoBridgeFavoriteToggleRes = try await bridge.call(
        "toggleFavorite",
        params: [
          "siteKey": siteKey,
          "videoId": video.id,
          "title": video.title,
          "poster": video.poster,
          "remarks": video.remarks,
        ]
      )
      favorites = res.favorites
      if let cur = detailPayload, cur.video.id == video.id {
        detailPayload = MarcoDetailPayload(
          siteKey: cur.siteKey,
          siteName: cur.siteName,
          video: cur.video,
          isFavorite: res.isFavorite,
          history: cur.history,
          skipIntroSec: cur.skipIntroSec,
          skipOutroSec: cur.skipOutroSec,
          scrapeOverride: cur.scrapeOverride,
          recommendedLineIndex: cur.recommendedLineIndex
        )
      }
      showToast(res.isFavorite ? "已加入收藏" : "已取消收藏")
    } catch {
      showToast("操作失败：\(error.localizedDescription)", isError: true)
    }
  }

  func removeHistoryItem(_ item: MarcoHistoryItem) async {
    if let res: MarcoBridgeHistoryListRes = try? await bridge.call(
      "removeHistoryItem",
      params: ["siteKey": item.site, "videoId": item.videoId]
    ) {
      history = res.history
    }
  }

  func clearHistory() async {
    try? await bridge.callVoid("clearHistory")
    history = []
    showToast("已清空观看历史")
  }

  // MARK: - Live TV

  func loadLiveGroups(sourceId: String? = nil, forceRefresh: Bool = false) async {
    let targetId = sourceId ?? (selectedLiveSourceId.isEmpty ? (lives.first?.id ?? "") : selectedLiveSourceId)
    guard !targetId.isEmpty else {
      liveGroups = []
      return
    }
    selectedLiveSourceId = targetId
    isLoadingLive = true
    liveError = nil
    do {
      let res: MarcoBridgeLiveGroupsRes = try await bridge.call(
        "fetchLiveGroups",
        params: ["sourceId": targetId, "forceRefresh": forceRefresh]
      )
      liveGroups = res.groups
    } catch {
      liveError = error.localizedDescription
    }
    isLoadingLive = false
  }

  func probeCurrentLiveSource() async {
    guard !selectedLiveSourceId.isEmpty else { return }
    if isProbingLive, let pid = activeLiveProbeId {
      try? await bridge.callVoid("cancelLiveProbe", params: ["probeId": pid])
      isProbingLive = false
      liveProbeProgressText = ""
      return
    }
    let pid = UUID().uuidString
    activeLiveProbeId = pid
    isProbingLive = true
    liveProbeProgressText = "准备测速…"
    do {
      try await bridge.callVoid(
        "probeLiveChannels",
        params: ["probeId": pid, "sourceId": selectedLiveSourceId]
      )
    } catch {
      isProbingLive = false
      liveProbeProgressText = ""
      showToast("测速失败：\(error.localizedDescription)", isError: true)
    }
  }

  func importStandaloneLive(name: String, url: String, inlineContent: String, userAgent: String) async -> Bool {
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call(
        "importStandaloneLive",
        params: [
          "name": name,
          "url": url,
          "inlineContent": inlineContent,
          "userAgent": userAgent,
          "autoCategorize": settings.liveAutoCategorize,
        ]
      )
      applySnapshot(snapshot)
      if let last = snapshot.lives.last {
        await loadLiveGroups(sourceId: last.id, forceRefresh: true)
      }
      showToast("已导入独立直播源")
      return true
    } catch {
      showToast("导入直播源失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func deleteStandaloneLive(id: String) async {
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call(
        "deleteStandaloneLive",
        params: ["id": id]
      )
      if selectedLiveSourceId == id || !snapshot.lives.contains(where: { $0.id == selectedLiveSourceId }) {
        selectedLiveSourceId = snapshot.lives.first?.id ?? ""
      }
      applySnapshot(snapshot)
      if selectedLiveSourceId.isEmpty {
        liveGroups = []
      } else {
        await loadLiveGroups(sourceId: selectedLiveSourceId, forceRefresh: true)
      }
      showToast("已删除自建直播源")
    } catch {
      showToast("删除直播源失败：\(error.localizedDescription)", isError: true)
    }
  }

  // MARK: - Playback Bridge Helpers

  func startPlayback(request: MarcoPlaybackRequest) {
    activePlaybackRequest = request
  }

  func closePlayback() {
    activePlaybackRequest = nil
  }

  func resolvePlayback(
    sessionId: String,
    siteKey: String,
    videoId: String,
    title: String,
    lineName: String,
    episodeIndex: Int,
    episode: MarcoEpisode,
    isLive: Bool
  ) async throws -> MarcoPlaybackResolution {
    var epDict: [String: Any] = [
      "name": episode.name,
      "url": episode.url,
      "headers": episode.headers,
      "externalAudioUrl": episode.externalAudioUrl,
      "sourceItemId": episode.sourceItemId,
      "originalFileName": episode.originalFileName,
      "directoryPath": episode.directoryPath,
      "cloudProvider": episode.cloudProvider,
    ]
    if let s = episode.sourceSeasonNumber { epDict["sourceSeasonNumber"] = s }
    if let e = episode.sourceEpisodeNumber { epDict["sourceEpisodeNumber"] = e }
    return try await bridge.call(
      "resolvePlayback",
      params: [
        "sessionId": sessionId,
        "siteKey": siteKey,
        "videoId": videoId,
        "title": title,
        "lineName": lineName,
        "episodeIndex": episodeIndex,
        "episode": epDict,
        "isLive": isLive,
      ]
    )
  }

  func releasePlaybackLease(sessionId: String) async {
    try? await bridge.callVoid("releasePlaybackLease", params: ["sessionId": sessionId])
  }

  func reportPlaybackProgress(
    sessionId: String,
    siteKey: String,
    videoId: String,
    title: String,
    poster: String,
    lineName: String,
    episodeName: String,
    episodeIndex: Int,
    positionMs: Int,
    durationMs: Int,
    paused: Bool
  ) async {
    try? await bridge.callVoid(
      "reportPlaybackProgress",
      params: [
        "sessionId": sessionId,
        "siteKey": siteKey,
        "videoId": videoId,
        "title": title,
        "poster": poster,
        "lineName": lineName,
        "episodeName": episodeName,
        "episodeIndex": episodeIndex,
        "positionMs": positionMs,
        "durationMs": durationMs,
        "paused": paused,
      ]
    )
  }

  func prebufferNextEpisode(siteKey: String, episode: MarcoEpisode, lineName: String) async {
    var epDict: [String: Any] = [
      "name": episode.name,
      "url": episode.url,
      "headers": episode.headers,
      "externalAudioUrl": episode.externalAudioUrl,
      "sourceItemId": episode.sourceItemId,
      "originalFileName": episode.originalFileName,
      "directoryPath": episode.directoryPath,
      "cloudProvider": episode.cloudProvider,
    ]
    if let s = episode.sourceSeasonNumber { epDict["sourceSeasonNumber"] = s }
    if let e = episode.sourceEpisodeNumber { epDict["sourceEpisodeNumber"] = e }
    try? await bridge.callVoid(
      "prebufferNextEpisode",
      params: [
        "siteKey": siteKey,
        "lineName": lineName,
        "episode": epDict,
      ]
    )
  }

  func fetchAnime4kShaderPaths(
    preset: MarcoAnime4kPreset,
    persist: Bool = false
  ) async -> [String] {
    let res: MarcoBridgeAnime4kShadersRes? = try? await bridge.call(
      "getAnime4kShaders",
      params: [
        "preset": preset.rawValue,
        "persist": persist || preset == .off,
      ]
    )
    if persist || preset == .off {
      settings.anime4kPreset = preset.rawValue
    }
    return res?.shaderPaths ?? []
  }

  func setVideoSkip(siteKey: String, videoId: String, introSec: Int?, outroSec: Int?) async {
    var params: [String: Any] = ["siteKey": siteKey, "videoId": videoId]
    if let intro = introSec { params["introSec"] = intro }
    if let outro = outroSec { params["outroSec"] = outro }
    do {
      let res: MarcoBridgeVideoSkipRes = try await bridge.call("setVideoSkip", params: params)
      let resolvedIntro = max(0, res.skipIntroSec ?? introSec ?? 0)
      let resolvedOutro = max(0, res.skipOutroSec ?? outroSec ?? 0)
      if let count = res.videoSkipRecordCount {
        settings.videoSkipRecordCount = count
      }
      if let cur = detailPayload,
         cur.video.id == videoId && (cur.siteKey == siteKey || siteKey.isEmpty) {
        detailPayload = MarcoDetailPayload(
          siteKey: cur.siteKey,
          siteName: cur.siteName,
          video: cur.video,
          isFavorite: cur.isFavorite,
          history: cur.history,
          skipIntroSec: resolvedIntro,
          skipOutroSec: resolvedOutro,
          scrapeOverride: cur.scrapeOverride,
          recommendedLineIndex: cur.recommendedLineIndex
        )
      }
      NotificationCenter.default.post(
        name: Notification.Name("MarcoVideoSkipUpdated"),
        object: nil,
        userInfo: [
          "siteKey": siteKey,
          "videoId": videoId,
          "skipIntroSec": resolvedIntro,
          "skipOutroSec": resolvedOutro,
        ]
      )
      showToast("已保存本片片头/片尾跳过设置")
    } catch {
      showToast("保存跳过设置失败：\(error.localizedDescription)", isError: true)
    }
  }

  func clearAllVideoSkips() async {
    do {
      let res: MarcoBridgeVideoSkipClearRes = try await bridge.call("clearAllVideoSkips")
      settings.videoSkipRecordCount = res.videoSkipRecordCount ?? 0
      if let cur = detailPayload {
        detailPayload = MarcoDetailPayload(
          siteKey: cur.siteKey,
          siteName: cur.siteName,
          video: cur.video,
          isFavorite: cur.isFavorite,
          history: cur.history,
          skipIntroSec: 0,
          skipOutroSec: 0,
          scrapeOverride: cur.scrapeOverride,
          recommendedLineIndex: cur.recommendedLineIndex
        )
      }
      NotificationCenter.default.post(
        name: Notification.Name("MarcoVideoSkipUpdated"),
        object: nil,
        userInfo: ["clearAll": true]
      )
      showToast("已清空全部单片跳过记录")
    } catch {
      showToast("清空跳过记录失败：\(error.localizedDescription)", isError: true)
    }
  }

  // MARK: - Danmaku

  func loadDanmuSession(
    title: String,
    episodeNumber: Int,
    seasonNumber: Int? = nil,
    fileName: String = "",
    durationSec: Double = 0,
    animeIdOverride: String? = nil,
    episodeIdOverride: Int? = nil,
    sourceOrigin: String? = nil
  ) async -> MarcoDanmuSessionPayload? {
    var params: [String: Any] = [
      "queryTitle": title,
      "episodeNumber": episodeNumber,
      "fileName": fileName,
      "durationSec": durationSec,
    ]
    if let s = seasonNumber { params["seasonNumber"] = s }
    if let aid = animeIdOverride?.trimmingCharacters(in: .whitespacesAndNewlines), !aid.isEmpty {
      params["animeIdOverride"] = aid
    }
    if let eid = episodeIdOverride, eid > 0 { params["episodeIdOverride"] = eid }
    if let origin = sourceOrigin, !origin.isEmpty { params["sourceOrigin"] = origin }
    return try? await bridge.call("danmuMatchAndOpen", params: params)
  }

  func searchDanmuCandidates(keyword: String) async -> [MarcoDanmuCandidate] {
    let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return [] }
    let res: MarcoBridgeDanmuCandidatesRes? = try? await bridge.call(
      "danmuSearchCandidates",
      params: ["keyword": trimmed]
    )
    return res?.candidates ?? []
  }

  func fetchDanmuByEpisodeId(episodeId: Int, sourceOrigin: String = "") async -> [MarcoDanmuComment] {
    var params: [String: Any] = ["episodeId": episodeId]
    if !sourceOrigin.isEmpty { params["sourceOrigin"] = sourceOrigin }
    let res: MarcoBridgeDanmuCommentsRes? = try? await bridge.call("danmuFetchByEpisodeId", params: params)
    return res?.comments ?? []
  }

  func saveDanmuSettings(_ updated: MarcoDanmuSettings) async {
    danmuSettings = updated
    do {
      let saved: MarcoDanmuSettings = try await bridge.call(
        "danmuSaveSettings",
        params: ["settings": updated.toDictionary()]
      )
      self.danmuSettings = saved
    } catch {
      showToast("保存弹幕设置失败：\(error.localizedDescription)", isError: true)
    }
  }

  // MARK: - Subscriptions, Import, Emby, Depots

  func isDepotActive(_ depot: MarcoDepot) -> Bool {
    if !depot.subscriptionId.isEmpty,
       let sub = subscriptions.first(where: { $0.id == depot.subscriptionId }) {
      if !sub.url.isEmpty && !depot.url.isEmpty {
        return sub.url == depot.url
      }
      if !sub.activeDepotName.isEmpty {
        return sub.activeDepotName == depot.name
      }
    }
    if !activeDepotUrl.isEmpty && !depot.url.isEmpty {
      return activeDepotUrl == depot.url
    }
    return !activeDepotName.isEmpty && activeDepotName == depot.name
  }

  func openMultiDepotManager(subscriptionId: String? = nil) {
    multiDepotTargetSubId = subscriptionId
    showMultiDepotSheet = true
  }

  func importConfig(
    url: String = "",
    rawText: String = "",
    filePath: String = "",
    group: String = "默认分组",
    isPrivate: Bool = false,
    name: String = ""
  ) async -> Bool {
    let priorDepotCount = depots.count
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call(
        "importConfig",
        params: [
          "url": url,
          "rawText": rawText,
          "filePath": filePath,
          "group": group,
          "isPrivate": isPrivate,
          "name": name,
        ]
      )
      applySnapshot(snapshot)
      selectedCategoryId = ""
      categoryVideos = []
      if snapshot.depots.count > priorDepotCount && !snapshot.depots.isEmpty {
        let currentLabel = snapshot.activeDepotName.isEmpty ? "默认子仓" : snapshot.activeDepotName
        showToast("已导入多仓配置（共 \(snapshot.depots.count) 个子仓库，当前：\(currentLabel)）")
      } else {
        showToast("配置源导入成功")
      }
      await loadHome(forceRefresh: true)
      return true
    } catch {
      showToast("导入失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func connectEmby(
    useHttps: Bool,
    host: String,
    port: String,
    path: String,
    username: String,
    password: String,
    group: String = "媒体库",
    isPrivate: Bool = false,
    label: String = ""
  ) async -> Bool {
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call(
        "connectEmby",
        params: [
          "useHttps": useHttps,
          "host": host,
          "port": port,
          "path": path,
          "username": username,
          "password": password,
          "group": group,
          "isPrivate": isPrivate,
          "label": label,
        ]
      )
      applySnapshot(snapshot)
      showToast("Emby 媒体库连接成功")
      await loadHome(forceRefresh: true)
      return true
    } catch {
      showToast("连接 Emby 失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func refreshSubscriptions(subscriptionId: String? = nil) async {
    do {
      var params: [String: Any] = [:]
      if let sid = subscriptionId { params["subscriptionId"] = sid }
      let res: MarcoBridgeSubscriptionRefreshRes = try await bridge.call("refreshSubscriptions", params: params)
      if let snap = res.snapshot {
        applySnapshot(snap)
      }
      showToast(res.message.isEmpty ? "已刷新 \(res.refreshedCount) 个订阅" : res.message)
      await loadHome(forceRefresh: true)
    } catch {
      showToast("刷新订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  @discardableResult
  func switchDepot(_ depot: MarcoDepot) async -> Bool {
    guard !isSwitchingDepot else { return false }
    isSwitchingDepot = true
    defer { isSwitchingDepot = false }
    showToast("正在切换子仓库：\(depot.name)…")
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call(
        "switchDepot",
        params: [
          "subscriptionId": depot.subscriptionId,
          "depotName": depot.name,
          "depotUrl": depot.url,
        ]
      )
      applySnapshot(snapshot)
      selectedCategoryId = ""
      categoryVideos = []
      showToast("已切换至子仓库：\(depot.name)")
      await loadHome(forceRefresh: true)
      return true
    } catch {
      showToast("切换失败（已保留原线路）：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func mergeDepots(_ selected: [MarcoDepot], isPrivate: Bool? = nil) async -> Bool {
    guard !selected.isEmpty, !isSwitchingDepot else { return false }
    isSwitchingDepot = true
    defer { isSwitchingDepot = false }
    let items: [[String: Any]] = selected.map { d -> [String: Any] in
      [
        "name": d.name,
        "url": d.url,
        "subscriptionId": d.subscriptionId,
      ]
    }
    var params: [String: Any] = ["depots": items]
    if let priv = isPrivate {
      params["isPrivate"] = priv
    }
    do {
      let res: MarcoBridgeMergeDepotsRes = try await bridge.call("mergeDepots", params: params)
      if let snap = res.snapshot {
        applySnapshot(snap)
      }
      selectedCategoryId = ""
      categoryVideos = []
      showToast(res.message.isEmpty ? "已合并导入 \(res.importedCount) 个子仓库" : res.message)
      await loadHome(forceRefresh: true)
      return true
    } catch {
      showToast("合并子仓库失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  @discardableResult
  func updateSubscription(
    id: String,
    name: String? = nil,
    url: String? = nil,
    enabled: Bool? = nil,
    group: String? = nil,
    isPrivate: Bool? = nil
  ) async -> Bool {
    var params: [String: Any] = ["id": id]
    if let n = name { params["name"] = n }
    if let u = url { params["url"] = u }
    if let e = enabled { params["enabled"] = e }
    if let g = group { params["group"] = g }
    if let p = isPrivate { params["isPrivate"] = p }
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call("updateSubscription", params: params)
      applySnapshot(snapshot)
      if url != nil {
        showToast("订阅名称与链接已更新")
        await loadHome(forceRefresh: true)
      } else if name != nil {
        showToast("订阅信息已更新")
      }
      return true
    } catch {
      showToast("更新订阅失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func deleteSubscription(id: String) async {
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call("deleteSubscription", params: ["id": id])
      applySnapshot(snapshot)
      showToast("已删除订阅")
      await loadHome(forceRefresh: true)
    } catch {
      showToast("删除订阅失败：\(error.localizedDescription)", isError: true)
    }
  }

  @discardableResult
  func deleteSubscriptions(ids: [String]) async -> Bool {
    let cleaned = ids.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    guard !cleaned.isEmpty else { return false }
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call("deleteSubscriptions", params: ["ids": cleaned])
      applySnapshot(snapshot)
      showToast("已删除 \(cleaned.count) 个订阅")
      await loadHome(forceRefresh: true)
      return true
    } catch {
      showToast("批量删除订阅失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func restoreAllRemovedSites() async {
    if let snapshot: MarcoAppSnapshot = try? await bridge.call("resetRemovedSites") {
      applySnapshot(snapshot)
      siteProbeStore.lastCleanupMessage = ""
      showToast("已恢复全部隐藏片源")
    }
  }

  // MARK: - Site Connectivity Probe & One-Click Cleanup

  func startSitesConnectivityProbe(siteKeys: [String]? = nil, timeoutMs: Int = 8000) async {
    if siteProbeStore.isProbing {
      await cancelSitesConnectivityProbe()
    }
    let candidateKeys: [String]? = siteKeys.map { keys in
      keys.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    let estimatedTotal = candidateKeys?.count ?? sites.count
    guard estimatedTotal > 0 else {
      showToast("当前暂无可核验的片源")
      return
    }
    let probeId = UUID().uuidString
    siteProbeStore.resetForNewProbe(probeId: probeId, estimatedTotal: estimatedTotal)

    var params: [String: Any] = [
      "probeId": probeId,
      "timeoutMs": max(1500, min(20000, timeoutMs)),
    ]
    if let keys = candidateKeys, !keys.isEmpty {
      params["siteKeys"] = keys
    }

    do {
      let resp = try await bridge.callDictionary("probeSitesConnectivity", params: params)
      if siteProbeStore.activeProbeId == probeId,
         let total = (resp["total"] as? NSNumber)?.intValue,
         total > 0 {
        siteProbeStore.total = total
      }
    } catch {
      if siteProbeStore.activeProbeId == probeId {
        siteProbeStore.isProbing = false
      }
      showToast("启动片源联通核验失败：\(error.localizedDescription)", isError: true)
    }
  }

  func cancelSitesConnectivityProbe() async {
    guard let pid = siteProbeStore.markCancelled(), !pid.isEmpty else { return }
    try? await bridge.callVoid("cancelSitesProbe", params: ["probeId": pid])
  }

  @discardableResult
  func removeUnreachableSites(siteKeys: [String]) async -> Int {
    let uniqueKeys: [String] = {
      var seen = Set<String>()
      var out: [String] = []
      for raw in siteKeys {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty && seen.insert(trimmed).inserted {
          out.append(trimmed)
        }
      }
      return out
    }()
    guard !uniqueKeys.isEmpty, !siteProbeStore.isCleaning else { return 0 }
    if siteProbeStore.isProbing {
      await cancelSitesConnectivityProbe()
    }
    siteProbeStore.isCleaning = true
    defer { siteProbeStore.isCleaning = false }

    let previousSelectedKey = selectedSiteKey
    do {
      let res: MarcoBridgeRemoveSitesBatchRes = try await bridge.call(
        "removeSitesBatch",
        params: ["siteKeys": uniqueKeys]
      )
      sites = res.sites
      removedSiteKeys = res.removedSiteKeys
      selectedSiteKey = res.selectedSiteKey
      let cleanedCount = res.removedCount > 0 ? res.removedCount : uniqueKeys.count
      let msg = "已一键清理 \(cleanedCount) 个无法联通片源"
      siteProbeStore.removeCleanedSiteKeys(Set(uniqueKeys), message: msg)
      showToast(msg)
      if selectedSiteKey != previousSelectedKey {
        Task { await loadHome(forceRefresh: false) }
      }
      return cleanedCount
    } catch {
      showToast("清理失联片源失败：\(error.localizedDescription)", isError: true)
      return 0
    }
  }

  // MARK: - Downloads

  func enqueueDownloads(siteKey: String, video: MarcoVideo, lineName: String, episodes: [(index: Int, episode: MarcoEpisode)]) async {
    let items: [[String: Any]] = episodes.map { pair -> [String: Any] in
      var epDict: [String: Any] = [
        "name": pair.episode.name,
        "url": pair.episode.url,
        "headers": pair.episode.headers,
        "externalAudioUrl": pair.episode.externalAudioUrl,
        "sourceItemId": pair.episode.sourceItemId,
        "originalFileName": pair.episode.originalFileName,
        "directoryPath": pair.episode.directoryPath,
        "cloudProvider": pair.episode.cloudProvider,
      ]
      if let s = pair.episode.sourceSeasonNumber {
        epDict["sourceSeasonNumber"] = s
      }
      if let e = pair.episode.sourceEpisodeNumber {
        epDict["sourceEpisodeNumber"] = e
      }
      let itemDict: [String: Any] = [
        "index": pair.index,
        "episode": epDict,
      ]
      return itemDict
    }
    do {
      let res: MarcoBridgeDownloadEnqueueRes = try await bridge.call(
        "downloadEnqueue",
        params: [
          "siteKey": siteKey,
          "videoId": video.id,
          "title": video.title,
          "poster": video.poster,
          "lineName": lineName,
          "episodes": items,
        ]
      )
      downloads = res.downloads
      if (res.addedCount ?? res.downloads.count) == 0 {
        showToast("所选剧集已在下载列表中")
      } else {
        showToast("已添加 \(res.addedCount ?? episodes.count) 集至离线下载")
      }
    } catch {
      showToast("添加下载失败：\(error.localizedDescription)", isError: true)
    }
  }

  func pauseDownload(id: String) async {
    if let res: MarcoBridgeDownloadsRes = try? await bridge.call("downloadPause", params: ["id": id]) {
      downloads = res.downloads
    }
  }

  func resumeDownload(id: String) async {
    if let res: MarcoBridgeDownloadsRes = try? await bridge.call("downloadResume", params: ["id": id]) {
      downloads = res.downloads
    }
  }

  func removeDownload(id: String) async {
    if let res: MarcoBridgeDownloadsRes = try? await bridge.call("downloadRemove", params: ["id": id]) {
      downloads = res.downloads
    }
  }

  func openDownloadsFolder() async {
    try? await bridge.callVoid("downloadOpenFolder")
  }

  // MARK: - Netdisk & Quark Drive

  func startNetdiskQr(drive: String) async throws -> MarcoNetdiskQrSession {
    try await bridge.call("netdiskStartQr", params: ["drive": drive])
  }

  func pollNetdiskQr(drive: String, sessionJson: String) async throws -> MarcoNetdiskPollResult {
    try await bridge.call("netdiskPollQr", params: ["drive": drive, "sessionJson": sessionJson])
  }

  func abortNetdiskPoll(drive: String) async {
    try? await bridge.callVoid("netdiskAbortPoll", params: ["drive": drive])
  }

  func saveNetdiskCredential(drive: String, credential: String) async -> Bool {
    do {
      let res: MarcoBridgeNetdiskStatusRes = try await bridge.call(
        "netdiskSaveCredential",
        params: ["drive": drive, "credential": credential]
      )
      netdiskStatus = res.netdiskStatus
      driveOrder = res.driveOrder
      showToast("网盘凭据已保存")
      return true
    } catch {
      showToast("保存网盘凭据失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func clearNetdiskCredential(drive: String) async {
    if let res: MarcoBridgeNetdiskStatusRes = try? await bridge.call("netdiskClearCredential", params: ["drive": drive]) {
      netdiskStatus = res.netdiskStatus
      driveOrder = res.driveOrder
      lastNetdiskSyncAudit = nil
      showToast("已退出网盘账号")
    }
  }

  func openNetdiskCenter(drive: String = "") {
    netdiskInitialDrive = drive
    showNetdiskSheet = true
  }

  func syncNetdiskToAllSources() async -> MarcoNetdiskSyncResult? {
    guard !isSyncingNetdisk else { return nil }
    isSyncingNetdisk = true
    defer { isSyncingNetdisk = false }
    do {
      let res: MarcoNetdiskSyncResult = try await bridge.call("netdiskSyncToAllSources")
      if !res.netdiskStatus.isEmpty {
        netdiskStatus = res.netdiskStatus
      }
      if !res.driveOrder.isEmpty {
        driveOrder = res.driveOrder
      }
      lastNetdiskSyncMessage = res.message
      if let audit = res.audit {
        lastNetdiskSyncAudit = audit
      } else if res.syncedDriveCount > 0 {
        if let fetchedAudit: MarcoNetdiskSyncAudit = try? await bridge.call("netdiskAuditSync") {
          lastNetdiskSyncAudit = fetchedAudit
        }
      }
      showToast(res.message, isError: res.syncedDriveCount == 0)
      return res
    } catch {
      let msg = "同步网盘 Cookie 失败：\(error.localizedDescription)"
      lastNetdiskSyncMessage = msg
      showToast(msg, isError: true)
      return nil
    }
  }

  func auditNetdiskSync() async -> MarcoNetdiskSyncAudit? {
    guard !isAuditingNetdisk else { return lastNetdiskSyncAudit }
    isAuditingNetdisk = true
    defer { isAuditingNetdisk = false }
    do {
      let audit: MarcoNetdiskSyncAudit = try await bridge.call("netdiskAuditSync")
      lastNetdiskSyncAudit = audit
      if !audit.summaryMessage.isEmpty {
        lastNetdiskSyncMessage = audit.summaryMessage
        showToast(audit.summaryMessage, isError: !audit.allSynced && audit.configuredDriveCount > 0)
      }
      return audit
    } catch {
      showToast("核验网盘同步状态失败：\(error.localizedDescription)", isError: true)
      return nil
    }
  }

  // MARK: - TMDB Poster & Backdrop Scraping

  func loadTmdbConfig() async {
    if let cfg: MarcoTmdbConfig = try? await bridge.call("tmdbGetConfig") {
      tmdbConfig = cfg
    }
  }

  func saveTmdbConfig(
    enabled: Bool,
    apiKey: String,
    clearApiKey: Bool = false,
    apiBaseUrl: String,
    imageBaseUrl: String,
    language: String
  ) async -> Bool {
    guard !isSavingTmdbConfig else { return false }
    isSavingTmdbConfig = true
    defer { isSavingTmdbConfig = false }
    do {
      let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
      var params: [String: Any] = [
        "enabled": enabled,
        "clearApiKey": clearApiKey,
        "apiBaseUrl": apiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines),
        "imageBaseUrl": imageBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines),
        "language": language.trimmingCharacters(in: .whitespacesAndNewlines),
      ]
      if !clearApiKey && !trimmedKey.isEmpty {
        params["apiKey"] = trimmedKey
      }
      let updated: MarcoTmdbConfig = try await bridge.call("tmdbSaveConfig", params: params)
      tmdbConfig = updated
      if clearApiKey {
        lastTmdbTestResult = nil
        showToast("已清除 TMDB 凭据")
      } else {
        showToast("TMDB 海报配置已保存")
      }
      return true
    } catch {
      showToast("保存 TMDB 配置失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func testTmdbConnection(
    apiKey: String,
    apiBaseUrl: String,
    imageBaseUrl: String,
    language: String
  ) async -> MarcoTmdbTestResult? {
    guard !isTestingTmdb else { return lastTmdbTestResult }
    isTestingTmdb = true
    defer { isTestingTmdb = false }
    do {
      let params: [String: Any] = [
        "apiKey": apiKey.trimmingCharacters(in: .whitespacesAndNewlines),
        "apiBaseUrl": apiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines),
        "imageBaseUrl": imageBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines),
        "language": language.trimmingCharacters(in: .whitespacesAndNewlines),
      ]
      let result: MarcoTmdbTestResult = try await bridge.call("tmdbTestConnection", params: params)
      lastTmdbTestResult = result
      if !result.message.isEmpty {
        showToast(result.message, isError: !result.ok)
      } else {
        showToast(result.ok ? "TMDB 连接测试通过（\(result.latencyMs) ms）" : "TMDB 连接测试失败", isError: !result.ok)
      }
      return result
    } catch {
      let failed = MarcoTmdbTestResult(
        ok: false,
        latencyMs: 0,
        statusCode: 0,
        message: error.localizedDescription,
        imageBaseUrl: ""
      )
      lastTmdbTestResult = failed
      showToast("TMDB 连接测试失败：\(error.localizedDescription)", isError: true)
      return failed
    }
  }

  func resolveTmdbPoster(
    title: String,
    year: String = "",
    preferTv: Bool = false
  ) async -> MarcoTmdbPosterResolution? {
    let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmedTitle.isEmpty else { return nil }
    return try? await bridge.call(
      "tmdbResolvePoster",
      params: [
        "title": trimmedTitle,
        "year": year.trimmingCharacters(in: .whitespacesAndNewlines),
        "preferTv": preferTv,
      ]
    )
  }

  func clearTmdbCache() async {
    do {
      let res: MarcoBridgeTmdbClearCacheRes = try await bridge.call("tmdbClearCache")
      tmdbConfig.cacheCount = res.cacheCount ?? 0
      showToast("已清空 TMDB 海报缓存")
    } catch {
      showToast("清空 TMDB 缓存失败：\(error.localizedDescription)", isError: true)
    }
  }

  func setDriveOrder(_ order: [String]) async {
    driveOrder = order
    do {
      let res: MarcoBridgeNetdiskStatusRes = try await bridge.call(
        "netdiskSetOrder",
        params: ["order": order]
      )
      netdiskStatus = res.netdiskStatus
      driveOrder = res.driveOrder
    } catch {
      showToast("更新网盘优先级失败：\(error.localizedDescription)", isError: true)
    }
  }

  func loadQuarkOwnedFolder(folderId: String = "0", folderName: String? = nil) async {
    isLoadingQuarkFiles = true
    quarkError = nil
    if folderId == "0" {
      quarkFolderStack = [("0", "夸克网盘")]
    } else if let name = folderName, !quarkFolderStack.contains(where: { $0.id == folderId }) {
      quarkFolderStack.append((folderId, name))
    }
    do {
      let res: MarcoBridgeQuarkListRes = try await bridge.call(
        "quarkListOwned",
        params: ["folderId": folderId, "page": 1]
      )
      quarkFiles = res.items
    } catch {
      quarkError = error.localizedDescription
    }
    isLoadingQuarkFiles = false
  }

  func playQuarkOwnedFile(_ item: MarcoQuarkFileItem) {
    let ep = MarcoEpisode(
      name: item.name,
      url: "mmquark://owned/\(item.id)",
      sourceItemId: item.id,
      originalFileName: item.name,
      cloudProvider: "quark"
    )
    let req = MarcoPlaybackRequest(
      siteKey: "__quark_owned__",
      siteName: "夸克网盘",
      videoId: item.id,
      title: item.name,
      lineName: "夸克原画",
      episodes: [ep],
      initialEpisodeIndex: 0
    )
    startPlayback(request: req)
  }

  // MARK: - Settings, Sync, Backup, Spider, Update & Diagnostics

  func updateSettings(_ patch: [String: Any]) async {
    do {
      let res: MarcoBridgeSettingsUpdateRes = try await bridge.call("settingsUpdate", params: ["patch": patch])
      settings = res.settings
      cacheStats = res.cacheStats
      if let mode = patch["appThemeMode"] as? String {
        applyThemeModeToApp(mode)
      }
    } catch {
      showToast("保存设置失败：\(error.localizedDescription)", isError: true)
    }
  }

  func clearCache(scope: String) async {
    if scope == "all" || scope == "poster" {
      MarcoPosterImageCache.shared.clear()
      MarcoClearLogoCache.shared.clear()
      URLCache.shared.removeAllCachedResponses()
    }
    if let res: MarcoBridgeCacheClearRes = try? await bridge.call("cacheClear", params: ["scope": scope]) {
      cacheStats = res.cacheStats
    }
    if scope == "all" || scope == "search" {
      searchHistory = []
    }
    showToast("缓存已清理")
  }

  func saveWebdavConfig(
    url: String,
    user: String,
    password: String?,
    autoSync: Bool,
    syncSubs: Bool,
    syncHistory: Bool,
    syncDanmu: Bool
  ) async {
    var params: [String: Any] = [
      "url": url,
      "user": user,
      "autoSync": autoSync,
      "syncSubs": syncSubs,
      "syncHistory": syncHistory,
      "syncDanmu": syncDanmu,
    ]
    if let pw = password, !pw.isEmpty {
      params["password"] = pw
    }
    do {
      let updated: MarcoSyncConfig = try await bridge.call("syncSaveWebdav", params: params)
      syncConfig = updated
      showToast("WebDAV 配置已保存")
    } catch {
      showToast("保存 WebDAV 失败：\(error.localizedDescription)", isError: true)
    }
  }

  func runWebdavSync() async {
    do {
      let res: MarcoBridgeSyncRunRes = try await bridge.call("syncRunWebdav")
      if let snap = res.snapshot {
        applySnapshot(snap)
      }
      showToast(res.message.isEmpty ? "WebDAV 同步完成" : res.message)
    } catch {
      showToast("WebDAV 同步失败：\(error.localizedDescription)", isError: true)
    }
  }

  func authorizeDanmuOrigin(origin: String, authorized: Bool) async {
    do {
      let updated: MarcoSyncConfig = try await bridge.call(
        "syncAuthorizeDanmuOrigin",
        params: ["origin": origin, "authorized": authorized]
      )
      syncConfig = updated
      showToast(authorized ? "已授权弹幕源：\(origin)" : "已忽略弹幕源：\(origin)")
    } catch {
      showToast("弹幕源授权更新失败：\(error.localizedDescription)", isError: true)
    }
  }

  func startLanSyncServer() async {
    do {
      lanServerInfo = try await bridge.call("lanSyncStartServer")
    } catch {
      showToast("启动局域网快传失败：\(error.localizedDescription)", isError: true)
    }
  }

  func stopLanSyncServer() async {
    try? await bridge.callVoid("lanSyncStopServer")
    lanServerInfo = MarcoLanServerInfo()
  }

  func syncWithLanPeer(_ urlOrQr: String) async {
    do {
      let res: MarcoBridgeSyncRunRes = try await bridge.call("lanSyncWithPeer", params: ["urlOrQr": urlOrQr])
      if let snap = res.snapshot {
        applySnapshot(snap)
      }
      showToast(res.message.isEmpty ? "局域网同步完成" : res.message)
    } catch {
      showToast("局域网同步失败：\(error.localizedDescription)", isError: true)
    }
  }

  func exportBackupJson() async -> String? {
    do {
      let dict = try await bridge.callDictionary("backupExportJson")
      return dict["json"] as? String
    } catch {
      showToast("导出备份失败：\(error.localizedDescription)", isError: true)
      return nil
    }
  }

  func importBackupJson(_ rawJson: String) async -> Bool {
    do {
      let snapshot: MarcoAppSnapshot = try await bridge.call("backupImportJson", params: ["json": rawJson])
      applySnapshot(snapshot)
      showToast("备份恢复成功")
      await loadHome(forceRefresh: true)
      return true
    } catch {
      showToast("恢复备份失败：\(error.localizedDescription)", isError: true)
      return false
    }
  }

  func importSpiderPack(url: String = "", rawJson: String = "") async {
    do {
      spiderStatus = try await bridge.call(
        "spiderImportPack",
        params: [
          "url": url,
          "rawJson": rawJson,
          "json": rawJson,
        ]
      )
      showToast("已导入蜘蛛扩展适配包")
    } catch {
      showToast("导入蜘蛛扩展适配包失败：\(error.localizedDescription)", isError: true)
    }
  }

  func toggleSpiderPack(packId: String, enabled: Bool) async {
    do {
      spiderStatus = try await bridge.call(
        "spiderTogglePack",
        params: [
          "packId": packId,
          "id": packId,
          "enabled": enabled,
        ]
      )
    } catch {
      showToast("切换蜘蛛扩展适配包失败：\(error.localizedDescription)", isError: true)
    }
  }

  func removeSpiderPack(packId: String) async {
    do {
      spiderStatus = try await bridge.call(
        "spiderRemovePack",
        params: [
          "packId": packId,
          "id": packId,
        ]
      )
      showToast("已移除蜘蛛扩展适配包")
    } catch {
      showToast("移除蜘蛛扩展适配包失败：\(error.localizedDescription)", isError: true)
    }
  }

  func saveSpiderGateway(enabled: Bool, url: String, token: String?, deviceName: String) async {
    var params: [String: Any] = [
      "enabled": enabled,
      "url": url,
      "deviceName": deviceName,
    ]
    if let t = token, !t.isEmpty { params["token"] = t }
    do {
      spiderStatus = try await bridge.call("spiderSaveGateway", params: params)
      showToast("Spider 网关配置已保存")
    } catch {
      showToast("保存 Spider 网关失败：\(error.localizedDescription)", isError: true)
    }
  }

  func checkSpiderGatewayHealth() async {
    do {
      let dict = try await bridge.callDictionary("spiderCheckGatewayHealth")
      let isHealthy = (dict["ok"] as? Bool) ?? true
      let msg = (dict["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !msg.isEmpty {
        showToast(msg, isError: !isHealthy)
      } else if isHealthy {
        let latency = (dict["latencyMs"] as? NSNumber)?.intValue ?? 0
        showToast(latency > 0 ? "Spider 网关连接正常（\(latency) ms）" : "Spider 网关连接正常")
      } else {
        showToast("Spider 网关连接异常", isError: true)
      }
    } catch {
      showToast("检测 Spider 网关失败：\(error.localizedDescription)", isError: true)
    }
  }

  func discoverLanSpiderGateways() async -> [String] {
    do {
      let dict = try await bridge.callDictionary("spiderDiscoverLanGateways")
      var discovered: [String] = []
      if let items = dict["gateways"] as? [[String: Any]] {
        for item in items {
          let rawUrl = ((item["baseUrl"] as? String) ?? (item["url"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
          if !rawUrl.isEmpty && !discovered.contains(rawUrl) {
            discovered.append(rawUrl)
          }
        }
      } else if let urls = dict["gateways"] as? [String] {
        for rawUrl in urls {
          let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty && !discovered.contains(trimmed) {
            discovered.append(trimmed)
          }
        }
      }
      if let extraUrls = dict["urls"] as? [String] {
        for rawUrl in extraUrls {
          let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
          if !trimmed.isEmpty && !discovered.contains(trimmed) {
            discovered.append(trimmed)
          }
        }
      }
      return discovered
    } catch {
      showToast("扫描局域网 Spider 网关失败：\(error.localizedDescription)", isError: true)
      return []
    }
  }

  func checkForUpdates(presentSheet: Bool = true) async {
    isCheckingUpdate = true
    updateCheckError = nil
    if presentSheet { showUpdateSheet = true }
    do {
      updateInfo = try await bridge.call("updateCheck")
    } catch {
      updateCheckError = error.localizedDescription
      showToast("检查更新失败：\(error.localizedDescription)", isError: true)
    }
    isCheckingUpdate = false
  }

  func downloadUpdatePackage() async {
    updateDownloadProgress = 0
    updateDownloadedFilePath = nil
    updateDownloadStatus = "正在准备下载…"
    do {
      let dict = try await bridge.callDictionary("updateDownload")
      let path = (dict["filePath"] as? String) ?? ""
      updateDownloadProgress = 1.0
      updateDownloadedFilePath = path.isEmpty ? nil : path
      updateDownloadStatus = path.isEmpty ? "下载并校验完成" : "已保存到：\(path)"
      showToast("更新包下载并 SHA-256 校验通过")
    } catch {
      updateDownloadProgress = nil
      updateDownloadStatus = ""
      showToast("下载更新失败：\(error.localizedDescription)", isError: true)
    }
  }

  func revealDownloadedUpdateInFinder() {
    guard let path = updateDownloadedFilePath, !path.isEmpty else { return }
    let fileURL = URL(fileURLWithPath: path)
    NSWorkspace.shared.activateFileViewerSelecting([fileURL])
  }

  func exportDiagnosticsBundle() async {
    do {
      let dict = try await bridge.callDictionary("diagnosticsExport")
      let path = (dict["filePath"] as? String) ?? ""
      showToast(path.isEmpty ? "已导出诊断日志包" : "已导出诊断日志：\(URL(fileURLWithPath: path).lastPathComponent)")
    } catch {
      showToast("导出诊断日志失败：\(error.localizedDescription)", isError: true)
    }
  }

  // MARK: - Series Scrape Helpers

  func searchScrapeCandidates(keyword: String) async -> [MarcoScrapeCandidate] {
    let res: MarcoBridgeScrapeCandidatesRes? = try? await bridge.call(
      "searchScrapeCandidates",
      params: ["keyword": keyword]
    )
    return res?.candidates ?? []
  }

  func saveScrapeOverride(siteKey: String, videoId: String, override: MarcoScrapeOverride) async {
    do {
      try await bridge.callVoid(
        "saveScrapeOverride",
        params: [
          "siteKey": siteKey,
          "videoId": videoId,
          "override": override.toDictionary(),
        ]
      )
      showToast("已保存剧集刮削校准")
      if let target = presentedDetailTarget, target.videoId == videoId {
        await loadDetail(for: target)
      }
    } catch {
      showToast("保存校准失败：\(error.localizedDescription)", isError: true)
    }
  }

  func clearScrapeOverride(siteKey: String, videoId: String) async {
    do {
      try await bridge.callVoid(
        "clearScrapeOverride",
        params: ["siteKey": siteKey, "videoId": videoId]
      )
      showToast("已恢复默认刮削配置")
      if let target = presentedDetailTarget,
         target.videoId == videoId && (target.siteKey == siteKey || siteKey.isEmpty) {
        await loadDetail(for: target)
      }
    } catch {
      showToast("清除刮削配置失败：\(error.localizedDescription)", isError: true)
    }
  }
}

// MARK: - Detail Payload Memberwise Helper

extension MarcoDetailPayload {
  init(
    siteKey: String,
    siteName: String,
    video: MarcoVideo,
    isFavorite: Bool,
    history: MarcoHistoryItem?,
    skipIntroSec: Int,
    skipOutroSec: Int,
    scrapeOverride: MarcoScrapeOverride?,
    recommendedLineIndex: Int = 0
  ) {
    self.siteKey = siteKey
    self.siteName = siteName
    self.video = video
    self.isFavorite = isFavorite
    self.history = history
    self.skipIntroSec = skipIntroSec
    self.skipOutroSec = skipOutroSec
    self.scrapeOverride = scrapeOverride
    self.recommendedLineIndex = recommendedLineIndex
  }
}
