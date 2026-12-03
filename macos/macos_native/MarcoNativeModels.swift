// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import Foundation
import SwiftUI

// MARK: - Defensive JSON Decoding Helpers

extension KeyedDecodingContainer {
  func decodeString(_ key: K, default fallback: String = "") -> String {
    if let val = try? decodeIfPresent(String.self, forKey: key) {
      return val
    }
    if let num = try? decodeIfPresent(Int.self, forKey: key) {
      return String(num)
    }
    if let dbl = try? decodeIfPresent(Double.self, forKey: key) {
      return String(dbl)
    }
    return fallback
  }

  func decodeInt(_ key: K, default fallback: Int = 0) -> Int {
    if let val = try? decodeIfPresent(Int.self, forKey: key) {
      return val
    }
    if let dbl = try? decodeIfPresent(Double.self, forKey: key),
       dbl.isFinite && dbl >= Double(Int.min) && dbl < Double(Int.max) {
      return Int(dbl)
    }
    if let str = try? decodeIfPresent(String.self, forKey: key), let parsed = Int(str) {
      return parsed
    }
    return fallback
  }

  func decodeDouble(_ key: K, default fallback: Double = 0) -> Double {
    if let val = try? decodeIfPresent(Double.self, forKey: key) {
      return val
    }
    if let val = try? decodeIfPresent(Int.self, forKey: key) {
      return Double(val)
    }
    if let str = try? decodeIfPresent(String.self, forKey: key), let parsed = Double(str) {
      return parsed
    }
    return fallback
  }

  func decodeBool(_ key: K, default fallback: Bool = false) -> Bool {
    if let val = try? decodeIfPresent(Bool.self, forKey: key) {
      return val
    }
    if let val = try? decodeIfPresent(Int.self, forKey: key) {
      return val != 0
    }
    return fallback
  }
}

// MARK: - Navigation & Enums

enum MarcoSidebarSection: String, CaseIterable, Identifiable, Hashable {
  case discover
  case categories
  case live
  case search
  case favorites
  case history
  case downloads
  case netdisk

  var id: String { rawValue }

  var title: String {
    switch self {
    case .discover: return "发现"
    case .categories: return "分类"
    case .live: return "电视直播"
    case .search: return "全局搜索"
    case .favorites: return "我的收藏"
    case .history: return "观看历史"
    case .downloads: return "离线下载"
    case .netdisk: return "我的云盘"
    }
  }

  var symbolName: String {
    switch self {
    case .discover: return "sparkles.tv"
    case .categories: return "square.grid.2x2"
    case .live: return "dot.radiowaves.left.and.right"
    case .search: return "magnifyingglass"
    case .favorites: return "star"
    case .history: return "clock.arrow.circlepath"
    case .downloads: return "arrow.down.circle"
    case .netdisk: return "icloud"
    }
  }

  var shortcutKey: KeyEquivalent {
    switch self {
    case .discover: return "1"
    case .categories: return "2"
    case .live: return "3"
    case .search: return "4"
    case .favorites: return "5"
    case .history: return "6"
    case .downloads: return "7"
    case .netdisk: return "8"
    }
  }

  static var browseSections: [MarcoSidebarSection] {
    [.discover, .categories, .live, .search]
  }

  static var librarySections: [MarcoSidebarSection] {
    [.favorites, .history, .downloads, .netdisk]
  }
}

enum MarcoPreferencesPane: String, CaseIterable, Identifiable {
  case general
  case playback
  case danmaku
  case sources
  case netdisk
  case sync

  var id: String { rawValue }

  var title: String {
    switch self {
    case .general: return "通用"
    case .playback: return "播放与渲染"
    case .danmaku: return "弹幕"
    case .sources: return "订阅与片源"
    case .netdisk: return "4K 网盘"
    case .sync: return "同步与备份"
    }
  }

  var symbolName: String {
    switch self {
    case .general: return "gearshape"
    case .playback: return "play.rectangle"
    case .danmaku: return "text.bubble"
    case .sources: return "square.stack.3d.up"
    case .netdisk: return "externaldrive.badge.icloud"
    case .sync: return "arrow.triangle.2.circlepath.icloud"
    }
  }

  var preferredWidth: CGFloat { 680 }

  var preferredHeight: CGFloat {
    switch self {
    case .general: return 620
    case .playback: return 620
    case .danmaku: return 580
    case .sources: return 560
    case .netdisk: return 620
    case .sync: return 580
    }
  }
}

enum MarcoThemeMode: String, CaseIterable, Codable, Identifiable {
  case system
  case light
  case dark

  var id: String { rawValue }

  var title: String {
    switch self {
    case .system: return "跟随系统"
    case .light: return "浅色"
    case .dark: return "深色"
    }
  }
}

enum MarcoAspectMode: String, CaseIterable, Codable, Identifiable {
  case contain
  case cover
  case fill

  var id: String { rawValue }

  var title: String {
    switch self {
    case .contain: return "适应"
    case .cover: return "裁切填充"
    case .fill: return "拉伸铺满"
    }
  }
}

enum MarcoVideoSyncMode: String, CaseIterable, Codable, Identifiable {
  case auto
  case displayResample = "display_resample"
  case smoothInterpolation = "smooth_interpolation"
  case off

  var id: String { rawValue }

  var title: String {
    switch self {
    case .auto: return "自动帧率同步（推荐）"
    case .displayResample: return "显示器同步（无插帧）"
    case .smoothInterpolation: return "显示器同步 + 平滑插帧"
    case .off: return "音频基准同步"
    }
  }

  var shortTitle: String {
    switch self {
    case .auto: return "自动同步"
    case .displayResample: return "显示器同步"
    case .smoothInterpolation: return "平滑插帧"
    case .off: return "音频同步"
    }
  }
}

enum MarcoVideoSyncTscale: String, CaseIterable, Codable, Identifiable {
  case oversample
  case mitchell

  var id: String { rawValue }

  var title: String {
    switch self {
    case .oversample: return "Oversample（锐利电影感）"
    case .mitchell: return "Mitchell（顺滑柔和）"
    }
  }
}

enum MarcoAnime4kPreset: String, CaseIterable, Codable, Identifiable {
  case off
  case performance
  case balanced
  case quality

  var id: String { rawValue }

  var title: String {
    switch self {
    case .off: return "关闭"
    case .performance: return "性能"
    case .balanced: return "均衡"
    case .quality: return "画质"
    }
  }
}

// MARK: - Core RPC Response Envelope

struct MarcoRpcEnvelope<T: Decodable>: Decodable {
  let ok: Bool
  let data: T?
  let error: String?
  let code: String?
}

struct MarcoEmptyPayload: Codable {
  let success: Bool?
}

// MARK: - Domain Models

struct MarcoDepot: Codable, Identifiable, Hashable {
  let name: String
  let url: String
  let subscriptionId: String

  var id: String { "\(subscriptionId)|\(name)|\(url)" }

  init(name: String = "", url: String = "", subscriptionId: String = "") {
    self.name = name
    self.url = url
    self.subscriptionId = subscriptionId
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.name = c.decodeString(.name)
    self.url = c.decodeString(.url)
    self.subscriptionId = c.decodeString(.subscriptionId)
  }
}

struct MarcoSubscription: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let url: String
  let group: String
  let format: String
  let isPrivate: Bool
  let enabled: Bool
  let siteCount: Int
  let liveCount: Int
  let updatedAt: Int
  let warehouseUrl: String
  let activeDepotName: String
  let depots: [MarcoDepot]

  init(
    id: String = "",
    name: String = "",
    url: String = "",
    group: String = "默认分组",
    format: String = "JSON",
    isPrivate: Bool = false,
    enabled: Bool = true,
    siteCount: Int = 0,
    liveCount: Int = 0,
    updatedAt: Int = 0,
    warehouseUrl: String = "",
    activeDepotName: String = "",
    depots: [MarcoDepot] = []
  ) {
    self.id = id
    self.name = name
    self.url = url
    self.group = group
    self.format = format
    self.isPrivate = isPrivate
    self.enabled = enabled
    self.siteCount = siteCount
    self.liveCount = liveCount
    self.updatedAt = updatedAt
    self.warehouseUrl = warehouseUrl
    self.activeDepotName = activeDepotName
    self.depots = depots
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.name = c.decodeString(.name)
    self.url = c.decodeString(.url)
    self.group = c.decodeString(.group, default: "默认分组")
    self.format = c.decodeString(.format, default: "JSON")
    self.isPrivate = c.decodeBool(.isPrivate)
    self.enabled = c.decodeBool(.enabled, default: true)
    self.siteCount = c.decodeInt(.siteCount)
    self.liveCount = c.decodeInt(.liveCount)
    self.updatedAt = c.decodeInt(.updatedAt)
    self.warehouseUrl = c.decodeString(.warehouseUrl)
    self.activeDepotName = c.decodeString(.activeDepotName)
    self.depots = (try? c.decodeIfPresent([MarcoDepot].self, forKey: .depots)) ?? []
  }
}

struct MarcoSite: Codable, Identifiable, Hashable {
  let key: String
  let name: String
  let type: Int
  let api: String
  let group: String
  let searchable: Bool
  let supported: Bool
  let canBrowse: Bool
  let isPrivate: Bool
  let isEmby: Bool
  let isCatPaw: Bool
  let isDrpy: Bool
  let isPython: Bool
  let subscriptionId: String
  let capabilityStatus: String
  let unsupportedReason: String
  let playbackHint: String

  var id: String { key }

  init(
    key: String = "",
    name: String = "",
    type: Int = 1,
    api: String = "",
    group: String = "默认分组",
    searchable: Bool = true,
    supported: Bool = true,
    canBrowse: Bool = true,
    isPrivate: Bool = false,
    isEmby: Bool = false,
    isCatPaw: Bool = false,
    isDrpy: Bool = false,
    isPython: Bool = false,
    subscriptionId: String = "",
    capabilityStatus: String = "supported",
    unsupportedReason: String = "",
    playbackHint: String = ""
  ) {
    self.key = key
    self.name = name
    self.type = type
    self.api = api
    self.group = group
    self.searchable = searchable
    self.supported = supported
    self.canBrowse = canBrowse
    self.isPrivate = isPrivate
    self.isEmby = isEmby
    self.isCatPaw = isCatPaw
    self.isDrpy = isDrpy
    self.isPython = isPython
    self.subscriptionId = subscriptionId
    self.capabilityStatus = capabilityStatus
    self.unsupportedReason = unsupportedReason
    self.playbackHint = playbackHint
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.key = c.decodeString(.key)
    self.name = c.decodeString(.name)
    self.type = c.decodeInt(.type, default: 1)
    self.api = c.decodeString(.api)
    self.group = c.decodeString(.group, default: "默认分组")
    self.searchable = c.decodeBool(.searchable, default: true)
    self.supported = c.decodeBool(.supported, default: true)
    self.canBrowse = c.decodeBool(.canBrowse, default: true)
    self.isPrivate = c.decodeBool(.isPrivate)
    self.isEmby = c.decodeBool(.isEmby)
    self.isCatPaw = c.decodeBool(.isCatPaw)
    self.isDrpy = c.decodeBool(.isDrpy)
    self.isPython = c.decodeBool(.isPython)
    self.subscriptionId = c.decodeString(.subscriptionId)
    self.capabilityStatus = c.decodeString(.capabilityStatus, default: "supported")
    self.unsupportedReason = c.decodeString(.unsupportedReason)
    self.playbackHint = c.decodeString(.playbackHint)
  }
}

struct MarcoCategory: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let parentId: String

  init(id: String = "", name: String = "", parentId: String = "") {
    self.id = id
    self.name = name
    self.parentId = parentId
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.name = c.decodeString(.name)
    self.parentId = c.decodeString(.parentId)
  }
}

struct MarcoEpisode: Codable, Identifiable, Hashable, Sendable {
  let name: String
  let url: String
  let headers: [String: String]
  let externalAudioUrl: String
  let sourceSeasonNumber: Int?
  let sourceEpisodeNumber: Int?
  let sourceItemId: String
  let originalFileName: String
  let directoryPath: String
  let cloudProvider: String

  var id: String { "\(name)|\(url)|\(sourceItemId)" }

  init(
    name: String = "",
    url: String = "",
    headers: [String: String] = [:],
    externalAudioUrl: String = "",
    sourceSeasonNumber: Int? = nil,
    sourceEpisodeNumber: Int? = nil,
    sourceItemId: String = "",
    originalFileName: String = "",
    directoryPath: String = "",
    cloudProvider: String = ""
  ) {
    self.name = name
    self.url = url
    self.headers = headers
    self.externalAudioUrl = externalAudioUrl
    self.sourceSeasonNumber = sourceSeasonNumber
    self.sourceEpisodeNumber = sourceEpisodeNumber
    self.sourceItemId = sourceItemId
    self.originalFileName = originalFileName
    self.directoryPath = directoryPath
    self.cloudProvider = cloudProvider
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.name = c.decodeString(.name)
    self.url = c.decodeString(.url)
    self.headers = (try? c.decodeIfPresent([String: String].self, forKey: .headers)) ?? [:]
    self.externalAudioUrl = c.decodeString(.externalAudioUrl)
    self.sourceSeasonNumber = try? c.decodeIfPresent(Int.self, forKey: .sourceSeasonNumber)
    self.sourceEpisodeNumber = try? c.decodeIfPresent(Int.self, forKey: .sourceEpisodeNumber)
    self.sourceItemId = c.decodeString(.sourceItemId)
    self.originalFileName = c.decodeString(.originalFileName)
    self.directoryPath = c.decodeString(.directoryPath)
    self.cloudProvider = c.decodeString(.cloudProvider)
  }
}

struct MarcoLine: Codable, Identifiable, Hashable, Sendable {
  let name: String
  let episodes: [MarcoEpisode]

  var id: String { name }

  init(name: String = "", episodes: [MarcoEpisode] = []) {
    self.name = name
    self.episodes = episodes
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.name = c.decodeString(.name)
    self.episodes = (try? c.decodeIfPresent([MarcoEpisode].self, forKey: .episodes)) ?? []
  }
}

struct MarcoVideo: Codable, Identifiable, Hashable, Sendable {
  let id: String
  let siteKey: String
  let siteName: String
  let title: String
  let poster: String
  let backdrop: String
  let cleanBackdrop: String
  let clearLogoPath: String
  let clearLogoUrl: String
  let clearLogoAspect: Double
  let posterHeaders: [String: String]
  let remarks: String
  let year: String
  let area: String
  let actor: String
  let description: String
  let tag: String
  let doubanScore: Double?
  let rtScore: Int?
  let lines: [MarcoLine]
  let sourceWarnings: [String]
  let badges: [String]

  private enum ExtraCodingKeys: String, CodingKey {
    case landscapePoster
  }

  var preferredLandscapeUrl: String {
    let b = backdrop.trimmingCharacters(in: .whitespacesAndNewlines)
    if !b.isEmpty { return b }
    let clean = cleanBackdrop.trimmingCharacters(in: .whitespacesAndNewlines)
    if !clean.isEmpty { return clean }
    return poster
  }

  var preferredHeroCleanBackdropUrl: String {
    let clean = cleanBackdrop.trimmingCharacters(in: .whitespacesAndNewlines)
    if !clean.isEmpty { return clean }
    let b = backdrop.trimmingCharacters(in: .whitespacesAndNewlines)
    if !b.isEmpty { return b }
    return poster
  }

  init(
    id: String = "",
    siteKey: String = "",
    siteName: String = "",
    title: String = "",
    poster: String = "",
    backdrop: String = "",
    posterHeaders: [String: String] = [:],
    remarks: String = "",
    year: String = "",
    area: String = "",
    actor: String = "",
    description: String = "",
    tag: String = "",
    doubanScore: Double? = nil,
    rtScore: Int? = nil,
    lines: [MarcoLine] = [],
    sourceWarnings: [String] = [],
    badges: [String] = [],
    cleanBackdrop: String = "",
    clearLogoPath: String = "",
    clearLogoUrl: String = "",
    clearLogoAspect: Double = 0
  ) {
    self.id = id
    self.siteKey = siteKey
    self.siteName = siteName
    self.title = title
    self.poster = poster
    self.backdrop = backdrop
    self.cleanBackdrop = cleanBackdrop
    self.clearLogoPath = clearLogoPath
    self.clearLogoUrl = clearLogoUrl
    self.clearLogoAspect = clearLogoAspect
    self.posterHeaders = posterHeaders
    self.remarks = remarks
    self.year = year
    self.area = area
    self.actor = actor
    self.description = description
    self.tag = tag
    self.doubanScore = doubanScore
    self.rtScore = rtScore
    self.lines = lines
    self.sourceWarnings = sourceWarnings
    self.badges = badges
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.siteKey = c.decodeString(.siteKey)
    self.siteName = c.decodeString(.siteName)
    self.title = c.decodeString(.title)
    self.poster = c.decodeString(.poster)
    let rawBackdrop = c.decodeString(.backdrop).trimmingCharacters(in: .whitespacesAndNewlines)
    if !rawBackdrop.isEmpty {
      self.backdrop = rawBackdrop
    } else if let extra = try? decoder.container(keyedBy: ExtraCodingKeys.self) {
      self.backdrop = extra.decodeString(.landscapePoster).trimmingCharacters(in: .whitespacesAndNewlines)
    } else {
      self.backdrop = ""
    }
    self.cleanBackdrop = c.decodeString(.cleanBackdrop).trimmingCharacters(in: .whitespacesAndNewlines)
    self.clearLogoPath = c.decodeString(.clearLogoPath).trimmingCharacters(in: .whitespacesAndNewlines)
    self.clearLogoUrl = c.decodeString(.clearLogoUrl).trimmingCharacters(in: .whitespacesAndNewlines)
    let decodedAspect = c.decodeDouble(.clearLogoAspect, default: 0)
    self.clearLogoAspect = (decodedAspect.isFinite && decodedAspect > 0) ? decodedAspect : 0
    self.posterHeaders = (try? c.decodeIfPresent([String: String].self, forKey: .posterHeaders)) ?? [:]
    self.remarks = c.decodeString(.remarks)
    self.year = c.decodeString(.year)
    self.area = c.decodeString(.area)
    self.actor = c.decodeString(.actor)
    self.description = c.decodeString(.description)
    self.tag = c.decodeString(.tag)
    self.doubanScore = try? c.decodeIfPresent(Double.self, forKey: .doubanScore)
    self.rtScore = try? c.decodeIfPresent(Int.self, forKey: .rtScore)
    self.lines = (try? c.decodeIfPresent([MarcoLine].self, forKey: .lines)) ?? []
    self.sourceWarnings = (try? c.decodeIfPresent([String].self, forKey: .sourceWarnings)) ?? []
    self.badges = (try? c.decodeIfPresent([String].self, forKey: .badges)) ?? []
  }

  func replacingArtwork(
    poster newPoster: String? = nil,
    backdrop newBackdrop: String? = nil,
    cleanBackdrop newCleanBackdrop: String? = nil,
    clearLogoPath newClearLogoPath: String? = nil,
    clearLogoUrl newClearLogoUrl: String? = nil,
    clearLogoAspect newClearLogoAspect: Double? = nil,
    description newDescription: String? = nil
  ) -> MarcoVideo {
    MarcoVideo(
      id: id,
      siteKey: siteKey,
      siteName: siteName,
      title: title,
      poster: newPoster ?? poster,
      backdrop: newBackdrop ?? backdrop,
      posterHeaders: newPoster != nil ? [:] : posterHeaders,
      remarks: remarks,
      year: year,
      area: area,
      actor: actor,
      description: newDescription ?? description,
      tag: tag,
      doubanScore: doubanScore,
      rtScore: rtScore,
      lines: lines,
      sourceWarnings: sourceWarnings,
      badges: badges,
      cleanBackdrop: newCleanBackdrop ?? cleanBackdrop,
      clearLogoPath: newClearLogoPath ?? clearLogoPath,
      clearLogoUrl: newClearLogoUrl ?? clearLogoUrl,
      clearLogoAspect: newClearLogoAspect ?? clearLogoAspect
    )
  }
}

struct MarcoListing: Codable {
  let page: Int
  let pageCount: Int
  let videos: [MarcoVideo]

  init(page: Int = 1, pageCount: Int = 1, videos: [MarcoVideo] = []) {
    self.page = page
    self.pageCount = pageCount
    self.videos = videos
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.page = c.decodeInt(.page, default: 1)
    self.pageCount = c.decodeInt(.pageCount, default: 1)
    self.videos = (try? c.decodeIfPresent([MarcoVideo].self, forKey: .videos)) ?? []
  }
}

struct MarcoHomePayload: Codable {
  let siteKey: String
  let categories: [MarcoCategory]
  let listing: MarcoListing
  let fromCache: Bool

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.siteKey = c.decodeString(.siteKey)
    self.categories = (try? c.decodeIfPresent([MarcoCategory].self, forKey: .categories)) ?? []
    self.listing = (try? c.decodeIfPresent(MarcoListing.self, forKey: .listing)) ?? MarcoListing()
    self.fromCache = c.decodeBool(.fromCache)
  }
}

struct MarcoCuratedModule: Codable, Identifiable {
  let id: String
  let title: String
  let subtitle: String
  let badgeText: String
  let videos: [MarcoVideo]

  init(
    id: String = "",
    title: String = "",
    subtitle: String = "",
    badgeText: String = "",
    videos: [MarcoVideo] = []
  ) {
    self.id = id
    self.title = title
    self.subtitle = subtitle
    self.badgeText = badgeText
    self.videos = videos
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.title = c.decodeString(.title)
    self.subtitle = c.decodeString(.subtitle)
    self.badgeText = c.decodeString(.badgeText)
    self.videos = (try? c.decodeIfPresent([MarcoVideo].self, forKey: .videos)) ?? []
  }
}

struct MarcoDetailPayload: Codable {
  let siteKey: String
  let siteName: String
  let video: MarcoVideo
  let isFavorite: Bool
  let history: MarcoHistoryItem?
  let skipIntroSec: Int
  let skipOutroSec: Int
  let scrapeOverride: MarcoScrapeOverride?
  let recommendedLineIndex: Int

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.siteKey = c.decodeString(.siteKey)
    self.siteName = c.decodeString(.siteName)
    self.video = (try? c.decodeIfPresent(MarcoVideo.self, forKey: .video)) ?? MarcoVideo()
    self.isFavorite = c.decodeBool(.isFavorite)
    self.history = try? c.decodeIfPresent(MarcoHistoryItem.self, forKey: .history)
    self.skipIntroSec = c.decodeInt(.skipIntroSec)
    self.skipOutroSec = c.decodeInt(.skipOutroSec)
    self.scrapeOverride = try? c.decodeIfPresent(MarcoScrapeOverride.self, forKey: .scrapeOverride)
    self.recommendedLineIndex = c.decodeInt(.recommendedLineIndex)
  }
}

struct MarcoCastMember: Codable, Identifiable, Hashable {
  let name: String
  let role: String
  let avatarUrl: String

  var id: String { "\(name)|\(role)" }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.name = c.decodeString(.name)
    self.role = c.decodeString(.role)
    self.avatarUrl = c.decodeString(.avatarUrl)
  }
}

struct MarcoEpisodeMeta: Codable, Identifiable, Hashable {
  let episodeNumber: Int
  let title: String
  let summary: String
  let coverUrl: String

  var id: Int { episodeNumber }

  init(
    episodeNumber: Int = 0,
    title: String = "",
    summary: String = "",
    coverUrl: String = ""
  ) {
    self.episodeNumber = episodeNumber
    self.title = title
    self.summary = summary
    self.coverUrl = coverUrl
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.episodeNumber = c.decodeInt(.episodeNumber)
    self.title = c.decodeString(.title)
    self.summary = c.decodeString(.summary)
    self.coverUrl = c.decodeString(.coverUrl)
  }
}

struct MarcoNetdiskSyncResult: Decodable {
  let syncedDriveCount: Int
  let syncedSubscriptionCount: Int
  let syncedDepotCount: Int
  let syncedSiteCount: Int
  let message: String
  let netdiskStatus: [MarcoNetdiskDriveStatus]
  let driveOrder: [String]
  let audit: MarcoNetdiskSyncAudit?

  enum CodingKeys: String, CodingKey {
    case syncedDriveCount, syncedSubscriptionCount, syncedDepotCount, syncedSiteCount
    case message, netdiskStatus, driveOrder, audit
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.syncedDriveCount = c.decodeInt(.syncedDriveCount)
    self.syncedSubscriptionCount = c.decodeInt(.syncedSubscriptionCount)
    self.syncedDepotCount = c.decodeInt(.syncedDepotCount)
    self.syncedSiteCount = c.decodeInt(.syncedSiteCount)
    self.message = c.decodeString(.message)
    self.netdiskStatus = (try? c.decodeIfPresent([MarcoNetdiskDriveStatus].self, forKey: .netdiskStatus)) ?? []
    self.driveOrder = (try? c.decodeIfPresent([String].self, forKey: .driveOrder)) ?? []
    self.audit = try? c.decodeIfPresent(MarcoNetdiskSyncAudit.self, forKey: .audit)
  }
}

// MARK: - Favorites, History, Downloads

struct MarcoFavorite: Codable, Identifiable, Hashable {
  let site: String
  let videoId: String
  let title: String
  let poster: String
  let remarks: String
  let updated: Int

  var id: String { "\(site)\n\(videoId)" }

  enum CodingKeys: String, CodingKey {
    case site
    case videoId = "id"
    case title, poster, remarks, updated
  }

  init(
    site: String = "",
    videoId: String = "",
    title: String = "",
    poster: String = "",
    remarks: String = "",
    updated: Int = 0
  ) {
    self.site = site
    self.videoId = videoId
    self.title = title
    self.poster = poster
    self.remarks = remarks
    self.updated = updated
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.site = c.decodeString(.site)
    self.videoId = c.decodeString(.videoId)
    self.title = c.decodeString(.title)
    self.poster = c.decodeString(.poster)
    self.remarks = c.decodeString(.remarks)
    self.updated = c.decodeInt(.updated)
  }
}

struct MarcoHistoryItem: Codable, Identifiable, Hashable {
  let site: String
  let videoId: String
  let title: String
  let poster: String
  let line: String
  let episode: String
  let index: Int
  let positionMs: Int
  let durationMs: Int
  let updated: Int

  var id: String { "\(site)\n\(videoId)" }

  var progressFraction: Double {
    guard durationMs > 0 else { return 0 }
    return min(1.0, max(0.0, Double(positionMs) / Double(durationMs)))
  }

  enum CodingKeys: String, CodingKey {
    case site
    case videoId = "id"
    case title, poster, line, episode, index
    case positionMs = "position"
    case durationMs = "duration"
    case updated
  }

  init(
    site: String = "",
    videoId: String = "",
    title: String = "",
    poster: String = "",
    line: String = "",
    episode: String = "",
    index: Int = 0,
    positionMs: Int = 0,
    durationMs: Int = 0,
    updated: Int = 0
  ) {
    self.site = site
    self.videoId = videoId
    self.title = title
    self.poster = poster
    self.line = line
    self.episode = episode
    self.index = index
    self.positionMs = positionMs
    self.durationMs = durationMs
    self.updated = updated
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.site = c.decodeString(.site)
    self.videoId = c.decodeString(.videoId)
    self.title = c.decodeString(.title)
    self.poster = c.decodeString(.poster)
    self.line = c.decodeString(.line)
    self.episode = c.decodeString(.episode)
    self.index = c.decodeInt(.index)
    self.positionMs = c.decodeInt(.positionMs)
    self.durationMs = c.decodeInt(.durationMs)
    self.updated = c.decodeInt(.updated)
  }
}

struct MarcoDownloadTask: Codable, Identifiable, Hashable {
  let id: String
  let siteKey: String
  let siteName: String
  let videoId: String
  let title: String
  let poster: String
  let lineName: String
  let episodeName: String
  let episodeIndex: Int
  let status: String
  let progress: Double
  let receivedBytes: Int
  let totalBytes: Int
  let speed: Double
  let filePath: String
  let error: String

  var isActive: Bool {
    status == "downloading" || status == "queued"
  }

  var statusLabel: String {
    switch status {
    case "queued": return "等待中"
    case "downloading": return "下载中"
    case "paused": return "已暂停"
    case "completed": return "已完成"
    case "failed": return "下载失败"
    default: return status
    }
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.siteKey = c.decodeString(.siteKey)
    self.siteName = c.decodeString(.siteName)
    self.videoId = c.decodeString(.videoId)
    self.title = c.decodeString(.title)
    self.poster = c.decodeString(.poster)
    self.lineName = c.decodeString(.lineName)
    self.episodeName = c.decodeString(.episodeName)
    self.episodeIndex = c.decodeInt(.episodeIndex)
    self.status = c.decodeString(.status, default: "queued")
    self.progress = c.decodeDouble(.progress)
    self.receivedBytes = c.decodeInt(.receivedBytes)
    self.totalBytes = c.decodeInt(.totalBytes)
    self.speed = c.decodeDouble(.speed)
    self.filePath = c.decodeString(.filePath)
    self.error = c.decodeString(.error)
  }
}

// MARK: - Live TV

struct MarcoLiveSource: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let url: String
  let group: String
  let isPrivate: Bool
  let isStandalone: Bool

  init(
    id: String = "",
    name: String = "",
    url: String = "",
    group: String = "直播",
    isPrivate: Bool = false,
    isStandalone: Bool = false
  ) {
    self.id = id
    self.name = name
    self.url = url
    self.group = group
    self.isPrivate = isPrivate
    self.isStandalone = isStandalone
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.name = c.decodeString(.name)
    self.url = c.decodeString(.url)
    self.group = c.decodeString(.group, default: "直播")
    self.isPrivate = c.decodeBool(.isPrivate)
    self.isStandalone = c.decodeBool(.isStandalone)
  }
}

struct MarcoLiveChannel: Codable, Identifiable, Hashable {
  let name: String
  let group: String
  let logo: String
  let urls: [String]
  let streams: [MarcoEpisode]
  let health: String
  let latencyMs: Int?
  let reachableCount: Int?

  var id: String { "\(group)|\(name)|\(urls.first ?? "")" }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.name = c.decodeString(.name)
    self.group = c.decodeString(.group)
    self.logo = c.decodeString(.logo)
    self.urls = (try? c.decodeIfPresent([String].self, forKey: .urls)) ?? []
    self.streams = (try? c.decodeIfPresent([MarcoEpisode].self, forKey: .streams)) ?? []
    self.health = c.decodeString(.health, default: "unknown")
    self.latencyMs = try? c.decodeIfPresent(Int.self, forKey: .latencyMs)
    self.reachableCount = try? c.decodeIfPresent(Int.self, forKey: .reachableCount)
  }
}

struct MarcoLiveGroup: Codable, Identifiable, Hashable {
  let name: String
  let channels: [MarcoLiveChannel]

  var id: String { name }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.name = c.decodeString(.name)
    self.channels = (try? c.decodeIfPresent([MarcoLiveChannel].self, forKey: .channels)) ?? []
  }
}

// MARK: - Playback, Tracks, Chapters & Danmaku

struct MarcoTrackInfo: Identifiable, Hashable, Codable {
  let id: String
  let title: String
  let language: String
  let codec: String
  let isImage: Bool
  let isDefault: Bool
  let isSelected: Bool

  var displayLabel: String {
    var parts: [String] = []
    if !title.isEmpty {
      parts.append(title)
    }
    if !language.isEmpty && !title.localizedCaseInsensitiveContains(language) {
      parts.append(language.uppercased())
    }
    if !codec.isEmpty {
      parts.append(codec.uppercased())
    }
    if parts.isEmpty {
      return "轨道 #\(id)"
    }
    return parts.joined(separator: " · ")
  }
}

struct MarcoBlurayChapter: Codable, Identifiable, Hashable {
  let index: Int
  let title: String
  let startSec: Double
  let durationSec: Double

  var id: Int { index }

  init(index: Int = 0, title: String = "", startSec: Double = 0, durationSec: Double = 0) {
    self.index = index
    self.title = title
    self.startSec = startSec
    self.durationSec = durationSec
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.index = c.decodeInt(.index)
    self.title = c.decodeString(.title)
    self.startSec = c.decodeDouble(.startSec)
    self.durationSec = c.decodeDouble(.durationSec)
  }
}

struct MarcoPlaybackResolution: Codable {
  let sessionId: String
  let playUrl: String
  let audioFileUrl: String
  let headers: [String: String]
  let directPlayUrl: String
  let directHeaders: [String: String]
  let directAudioFileUrl: String
  let isLive: Bool
  let isNetdisk: Bool
  let isOffline: Bool
  let removedAdSegments: Int
  let skipIntroSec: Int
  let skipOutroSec: Int
  let resumePositionMs: Int
  let chapters: [MarcoBlurayChapter]
  let specBadges: [String]
  let episodeTitle: String
  let lineName: String
  let resolvedSiteKey: String

  init(
    sessionId: String = "",
    playUrl: String = "",
    audioFileUrl: String = "",
    headers: [String: String] = [:],
    directPlayUrl: String = "",
    directHeaders: [String: String] = [:],
    directAudioFileUrl: String = "",
    isLive: Bool = false,
    isNetdisk: Bool = false,
    isOffline: Bool = false,
    removedAdSegments: Int = 0,
    skipIntroSec: Int = 0,
    skipOutroSec: Int = 0,
    resumePositionMs: Int = 0,
    chapters: [MarcoBlurayChapter] = [],
    specBadges: [String] = [],
    episodeTitle: String = "",
    lineName: String = "",
    resolvedSiteKey: String = ""
  ) {
    self.sessionId = sessionId
    self.playUrl = playUrl
    self.audioFileUrl = audioFileUrl
    self.headers = headers
    self.directPlayUrl = directPlayUrl
    self.directHeaders = directHeaders
    self.directAudioFileUrl = directAudioFileUrl
    self.isLive = isLive
    self.isNetdisk = isNetdisk
    self.isOffline = isOffline
    self.removedAdSegments = removedAdSegments
    self.skipIntroSec = skipIntroSec
    self.skipOutroSec = skipOutroSec
    self.resumePositionMs = resumePositionMs
    self.chapters = chapters
    self.specBadges = specBadges
    self.episodeTitle = episodeTitle
    self.lineName = lineName
    self.resolvedSiteKey = resolvedSiteKey
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.sessionId = c.decodeString(.sessionId)
    self.playUrl = c.decodeString(.playUrl)
    self.audioFileUrl = c.decodeString(.audioFileUrl)
    self.headers = (try? c.decodeIfPresent([String: String].self, forKey: .headers)) ?? [:]
    self.directPlayUrl = c.decodeString(.directPlayUrl)
    self.directHeaders = (try? c.decodeIfPresent([String: String].self, forKey: .directHeaders)) ?? [:]
    self.directAudioFileUrl = c.decodeString(.directAudioFileUrl)
    self.isLive = c.decodeBool(.isLive)
    self.isNetdisk = c.decodeBool(.isNetdisk)
    self.isOffline = c.decodeBool(.isOffline)
    self.removedAdSegments = c.decodeInt(.removedAdSegments)
    self.skipIntroSec = c.decodeInt(.skipIntroSec)
    self.skipOutroSec = c.decodeInt(.skipOutroSec)
    self.resumePositionMs = c.decodeInt(.resumePositionMs)
    self.chapters = (try? c.decodeIfPresent([MarcoBlurayChapter].self, forKey: .chapters)) ?? []
    self.specBadges = (try? c.decodeIfPresent([String].self, forKey: .specBadges)) ?? []
    self.episodeTitle = c.decodeString(.episodeTitle)
    self.lineName = c.decodeString(.lineName)
    self.resolvedSiteKey = c.decodeString(.resolvedSiteKey)
  }
}

struct MarcoPlaybackRequest: Identifiable {
  let id: String
  let siteKey: String
  let siteName: String
  let videoId: String
  let title: String
  let poster: String
  let lineName: String
  let episodes: [MarcoEpisode]
  let initialEpisodeIndex: Int
  let isLive: Bool
  let liveChannels: [MarcoLiveChannel]
  let initialLiveChannelIndex: Int
  let initialResumeMs: Int
  let scrapeOverride: MarcoScrapeOverride?

  init(
    id: String = UUID().uuidString,
    siteKey: String,
    siteName: String,
    videoId: String,
    title: String,
    poster: String = "",
    lineName: String = "",
    episodes: [MarcoEpisode],
    initialEpisodeIndex: Int = 0,
    isLive: Bool = false,
    liveChannels: [MarcoLiveChannel] = [],
    initialLiveChannelIndex: Int = 0,
    initialResumeMs: Int = 0,
    scrapeOverride: MarcoScrapeOverride? = nil
  ) {
    self.id = id
    self.siteKey = siteKey
    self.siteName = siteName
    self.videoId = videoId
    self.title = title
    self.poster = poster
    self.lineName = lineName
    self.episodes = episodes
    self.initialEpisodeIndex = initialEpisodeIndex
    self.isLive = isLive
    self.liveChannels = liveChannels
    self.initialLiveChannelIndex = initialLiveChannelIndex
    self.initialResumeMs = initialResumeMs
    self.scrapeOverride = scrapeOverride
  }
}

struct MarcoDanmuSettings: Codable, Equatable {
  var enabled: Bool
  var serverUrls: String
  var appId: String
  var appSecret: String
  var opacity: Double
  var displayArea: Double
  var fontSize: Double
  var speedMultiplier: Double
  var timeOffsetMs: Int
  var showScroll: Bool
  var showTop: Bool
  var showBottom: Bool
  var maxRows: Int
  var blockRules: [String]

  init(
    enabled: Bool = false,
    serverUrls: String = "",
    appId: String = "",
    appSecret: String = "",
    opacity: Double = 0.85,
    displayArea: Double = 0.50,
    fontSize: Double = 20,
    speedMultiplier: Double = 1.0,
    timeOffsetMs: Int = 0,
    showScroll: Bool = true,
    showTop: Bool = true,
    showBottom: Bool = true,
    maxRows: Int = 12,
    blockRules: [String] = []
  ) {
    self.enabled = enabled
    self.serverUrls = serverUrls
    self.appId = appId
    self.appSecret = appSecret
    self.opacity = opacity
    self.displayArea = displayArea
    self.fontSize = fontSize
    self.speedMultiplier = speedMultiplier
    self.timeOffsetMs = timeOffsetMs
    self.showScroll = showScroll
    self.showTop = showTop
    self.showBottom = showBottom
    self.maxRows = maxRows
    self.blockRules = blockRules
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.enabled = c.decodeBool(.enabled)
    self.serverUrls = c.decodeString(.serverUrls)
    self.appId = c.decodeString(.appId)
    self.appSecret = c.decodeString(.appSecret)
    self.opacity = c.decodeDouble(.opacity, default: 0.85)
    self.displayArea = c.decodeDouble(.displayArea, default: 0.50)
    self.fontSize = c.decodeDouble(.fontSize, default: 20)
    self.speedMultiplier = c.decodeDouble(.speedMultiplier, default: 1.0)
    self.timeOffsetMs = c.decodeInt(.timeOffsetMs)
    self.showScroll = c.decodeBool(.showScroll, default: true)
    self.showTop = c.decodeBool(.showTop, default: true)
    self.showBottom = c.decodeBool(.showBottom, default: true)
    self.maxRows = c.decodeInt(.maxRows, default: 12)
    self.blockRules = (try? c.decodeIfPresent([String].self, forKey: .blockRules)) ?? []
  }

  func toDictionary() -> [String: Any] {
    [
      "enabled": enabled,
      "serverUrls": serverUrls,
      "appId": appId,
      "appSecret": appSecret,
      "opacity": opacity,
      "displayArea": displayArea,
      "fontSize": fontSize,
      "speedMultiplier": speedMultiplier,
      "timeOffsetMs": timeOffsetMs,
      "showScroll": showScroll,
      "showTop": showTop,
      "showBottom": showBottom,
      "maxRows": maxRows,
      "blockRules": blockRules,
    ]
  }
}

struct MarcoDanmuComment: Codable, Identifiable, Hashable {
  let id: String
  let timeSec: Double
  let text: String
  let mode: Int // 1=scroll, 4=bottom, 5=top
  let colorHex: UInt32

  init(id: String = UUID().uuidString, timeSec: Double, text: String, mode: Int = 1, colorHex: UInt32 = 0xFFFFFF) {
    self.id = id
    self.timeSec = timeSec
    self.text = text
    self.mode = mode
    self.colorHex = colorHex
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id, default: UUID().uuidString)
    self.timeSec = c.decodeDouble(.timeSec)
    self.text = c.decodeString(.text)
    self.mode = c.decodeInt(.mode, default: 1)
    let rawColor = c.decodeInt(.colorHex, default: 0xFFFFFF)
    self.colorHex = UInt32(max(0, rawColor) & 0xFFFFFF)
  }
}

struct MarcoDanmuCandidate: Codable, Identifiable, Hashable {
  let animeId: Int
  let animeTitle: String
  let episodeId: Int
  let episodeTitle: String
  let typeDescription: String
  let sourceOrigin: String

  var id: String { "\(sourceOrigin)|\(animeId)|\(episodeId)" }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.animeId = c.decodeInt(.animeId)
    self.animeTitle = c.decodeString(.animeTitle)
    self.episodeId = c.decodeInt(.episodeId)
    self.episodeTitle = c.decodeString(.episodeTitle)
    self.typeDescription = c.decodeString(.typeDescription)
    self.sourceOrigin = c.decodeString(.sourceOrigin)
  }
}

struct MarcoDanmuSessionPayload: Codable {
  let sessionId: String
  let matchedTitle: String
  let episodeTitle: String
  let totalCount: Int
  let comments: [MarcoDanmuComment]
  let candidates: [MarcoDanmuCandidate]

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.sessionId = c.decodeString(.sessionId)
    self.matchedTitle = c.decodeString(.matchedTitle)
    self.episodeTitle = c.decodeString(.episodeTitle)
    self.totalCount = c.decodeInt(.totalCount)
    self.comments = (try? c.decodeIfPresent([MarcoDanmuComment].self, forKey: .comments)) ?? []
    self.candidates = (try? c.decodeIfPresent([MarcoDanmuCandidate].self, forKey: .candidates)) ?? []
  }
}

// MARK: - Series Scraping

struct MarcoScrapeOverride: Codable, Equatable {
  var title: String
  var seasonNumber: Int?
  var episodeOffset: Int
  var hideSpecials: Bool
  var danmuAnimeId: String = ""
  var danmuAnimeTitle: String

  init(
    title: String = "",
    seasonNumber: Int? = nil,
    episodeOffset: Int = 0,
    hideSpecials: Bool = false,
    danmuAnimeId: String = "",
    danmuAnimeTitle: String = ""
  ) {
    self.title = title
    self.seasonNumber = seasonNumber
    self.episodeOffset = episodeOffset
    self.hideSpecials = hideSpecials
    self.danmuAnimeId = danmuAnimeId
    self.danmuAnimeTitle = danmuAnimeTitle
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.title = c.decodeString(.title)
    self.seasonNumber = try? c.decodeIfPresent(Int.self, forKey: .seasonNumber)
    self.episodeOffset = c.decodeInt(.episodeOffset)
    self.hideSpecials = c.decodeBool(.hideSpecials)
    self.danmuAnimeId = c.decodeString(.danmuAnimeId)
    self.danmuAnimeTitle = c.decodeString(.danmuAnimeTitle)
  }

  func toDictionary() -> [String: Any] {
    return [
      "title": title,
      "seasonNumber": seasonNumber as Any? ?? NSNull(),
      "episodeOffset": episodeOffset,
      "hideSpecials": hideSpecials,
      "danmuAnimeId": danmuAnimeId,
      "danmuAnimeTitle": danmuAnimeTitle,
    ]
  }
}

struct MarcoScrapeCandidate: Codable, Identifiable, Hashable {
  let id: String
  let title: String
  let year: String
  let mediaType: String
  let poster: String
  let subtitle: String

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.title = c.decodeString(.title)
    self.year = c.decodeString(.year)
    self.mediaType = c.decodeString(.mediaType)
    self.poster = c.decodeString(.poster)
    self.subtitle = c.decodeString(.subtitle)
  }
}

// MARK: - Netdisk, Sync, Spider, Settings, Update, Cache

struct MarcoNetdiskDriveStatus: Codable, Identifiable, Hashable {
  let drive: String
  let name: String
  let loggedIn: Bool
  let hint: String

  var id: String { drive }

  init(drive: String = "", name: String = "", loggedIn: Bool = false, hint: String = "") {
    self.drive = drive
    self.name = name
    self.loggedIn = loggedIn
    self.hint = hint
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.drive = c.decodeString(.drive)
    self.name = c.decodeString(.name)
    self.loggedIn = c.decodeBool(.loggedIn)
    self.hint = c.decodeString(.hint)
  }
}

struct MarcoNetdiskQrSession: Codable {
  let drive: String
  let qrUrl: String
  let qrImageBase64: String
  let token: String
  let statusText: String
  let sessionJson: String

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.drive = c.decodeString(.drive)
    self.qrUrl = c.decodeString(.qrUrl)
    self.qrImageBase64 = c.decodeString(.qrImageBase64)
    self.token = c.decodeString(.token)
    self.statusText = c.decodeString(.statusText)
    self.sessionJson = c.decodeString(.sessionJson)
  }
}

struct MarcoNetdiskPollResult: Codable {
  let status: String // pending | scanned | confirmed | expired | error
  let message: String
  let credential: String

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.status = c.decodeString(.status, default: "pending")
    self.message = c.decodeString(.message)
    self.credential = c.decodeString(.credential)
  }
}

struct MarcoQuarkFileItem: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let isFolder: Bool
  let sizeBytes: Int
  let updatedAt: Int
  let isVideo: Bool

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.name = c.decodeString(.name)
    self.isFolder = c.decodeBool(.isFolder)
    self.sizeBytes = c.decodeInt(.sizeBytes)
    self.updatedAt = c.decodeInt(.updatedAt)
    self.isVideo = c.decodeBool(.isVideo)
  }
}

struct MarcoSyncConfig: Codable, Equatable {
  var webdavUrl: String
  var webdavUser: String
  var hasWebdavPassword: Bool
  var autoSync: Bool
  var syncSubs: Bool
  var syncHistory: Bool
  var syncDanmu: Bool
  var lastStatus: String
  var lastTimeMs: Int
  var danmuPendingAuthOrigins: [String]

  init(
    webdavUrl: String = "",
    webdavUser: String = "",
    hasWebdavPassword: Bool = false,
    autoSync: Bool = false,
    syncSubs: Bool = true,
    syncHistory: Bool = true,
    syncDanmu: Bool = false,
    lastStatus: String = "",
    lastTimeMs: Int = 0,
    danmuPendingAuthOrigins: [String] = []
  ) {
    self.webdavUrl = webdavUrl
    self.webdavUser = webdavUser
    self.hasWebdavPassword = hasWebdavPassword
    self.autoSync = autoSync
    self.syncSubs = syncSubs
    self.syncHistory = syncHistory
    self.syncDanmu = syncDanmu
    self.lastStatus = lastStatus
    self.lastTimeMs = lastTimeMs
    self.danmuPendingAuthOrigins = danmuPendingAuthOrigins
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.webdavUrl = c.decodeString(.webdavUrl)
    self.webdavUser = c.decodeString(.webdavUser)
    self.hasWebdavPassword = c.decodeBool(.hasWebdavPassword)
    self.autoSync = c.decodeBool(.autoSync)
    self.syncSubs = c.decodeBool(.syncSubs, default: true)
    self.syncHistory = c.decodeBool(.syncHistory, default: true)
    self.syncDanmu = c.decodeBool(.syncDanmu)
    self.lastStatus = c.decodeString(.lastStatus)
    self.lastTimeMs = c.decodeInt(.lastTimeMs)
    self.danmuPendingAuthOrigins = (try? c.decodeIfPresent([String].self, forKey: .danmuPendingAuthOrigins)) ?? []
  }
}

struct MarcoLanServerInfo: Codable {
  let running: Bool
  let url: String
  let qrPayload: String
  let addresses: [String]
  let expiresAtMs: Int

  init(running: Bool = false, url: String = "", qrPayload: String = "", addresses: [String] = [], expiresAtMs: Int = 0) {
    self.running = running
    self.url = url
    self.qrPayload = qrPayload
    self.addresses = addresses
    self.expiresAtMs = expiresAtMs
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.running = c.decodeBool(.running)
    self.url = c.decodeString(.url)
    self.qrPayload = c.decodeString(.qrPayload)
    self.addresses = (try? c.decodeIfPresent([String].self, forKey: .addresses)) ?? []
    self.expiresAtMs = c.decodeInt(.expiresAtMs)
  }
}

struct MarcoSpiderPack: Codable, Identifiable, Hashable {
  let id: String
  let name: String
  let version: String
  let enabled: Bool
  let ruleCount: Int
  let sourceUrl: String

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.name = c.decodeString(.name)
    self.version = c.decodeString(.version)
    self.enabled = c.decodeBool(.enabled, default: true)
    self.ruleCount = c.decodeInt(.ruleCount)
    self.sourceUrl = c.decodeString(.sourceUrl)
  }
}

struct MarcoSpiderStatus: Codable {
  let packs: [MarcoSpiderPack]
  var gatewayEnabled: Bool
  var gatewayUrl: String
  var gatewayDeviceName: String
  var hasGatewayToken: Bool

  init(
    packs: [MarcoSpiderPack] = [],
    gatewayEnabled: Bool = false,
    gatewayUrl: String = "",
    gatewayDeviceName: String = "",
    hasGatewayToken: Bool = false
  ) {
    self.packs = packs
    self.gatewayEnabled = gatewayEnabled
    self.gatewayUrl = gatewayUrl
    self.gatewayDeviceName = gatewayDeviceName
    self.hasGatewayToken = hasGatewayToken
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.packs = (try? c.decodeIfPresent([MarcoSpiderPack].self, forKey: .packs)) ?? []
    self.gatewayEnabled = c.decodeBool(.gatewayEnabled)
    self.gatewayUrl = c.decodeString(.gatewayUrl)
    self.gatewayDeviceName = c.decodeString(.gatewayDeviceName)
    self.hasGatewayToken = c.decodeBool(.hasGatewayToken)
  }
}

struct MarcoSettings: Codable, Equatable {
  var appThemeMode: String
  var gridDensity: String
  var cardSubtitleMode: String
  var showHeroBanner: Bool
  var showContinueWatching: Bool
  var showCuratedDiscovery: Bool
  var preferredQuality: String
  var defaultAspectMode: String
  var playSpeed: Double
  var episodesDescending: Bool
  var autoNext: Bool
  var repeatMode: String
  var playerAlwaysShowClock: Bool
  var nextEpisodePrebufferEnabled: Bool
  var nextEpisodePrebufferTriggerSec: Int
  var nextEpisodePrebufferMaxMb: Int
  var skipIntroSec: Int
  var skipOutroSec: Int
  var videoSkipRecordCount: Int
  var hlsAdStripEnabled: Bool
  var diskCacheMaxMb: Int
  var macosVideoSyncMode: String
  var macosVideoSyncTscale: String
  var anime4kPreset: String
  var liveAutoCategorize: Bool
  var liveHideUnreachable: Bool

  init(
    appThemeMode: String = "system",
    gridDensity: String = "standard",
    cardSubtitleMode: String = "remarks",
    showHeroBanner: Bool = true,
    showContinueWatching: Bool = true,
    showCuratedDiscovery: Bool = true,
    preferredQuality: String = "4k_netdisk",
    defaultAspectMode: String = "contain",
    playSpeed: Double = 1.0,
    episodesDescending: Bool = false,
    autoNext: Bool = true,
    repeatMode: String = "off",
    playerAlwaysShowClock: Bool = false,
    nextEpisodePrebufferEnabled: Bool = false,
    nextEpisodePrebufferTriggerSec: Int = 45,
    nextEpisodePrebufferMaxMb: Int = 8,
    skipIntroSec: Int = 0,
    skipOutroSec: Int = 0,
    videoSkipRecordCount: Int = 0,
    hlsAdStripEnabled: Bool = true,
    diskCacheMaxMb: Int = 512,
    macosVideoSyncMode: String = "auto",
    macosVideoSyncTscale: String = "oversample",
    anime4kPreset: String = "off",
    liveAutoCategorize: Bool = true,
    liveHideUnreachable: Bool = false
  ) {
    self.appThemeMode = appThemeMode
    self.gridDensity = gridDensity
    self.cardSubtitleMode = cardSubtitleMode
    self.showHeroBanner = showHeroBanner
    self.showContinueWatching = showContinueWatching
    self.showCuratedDiscovery = showCuratedDiscovery
    self.preferredQuality = preferredQuality
    self.defaultAspectMode = defaultAspectMode
    self.playSpeed = playSpeed
    self.episodesDescending = episodesDescending
    self.autoNext = autoNext
    self.repeatMode = repeatMode
    self.playerAlwaysShowClock = playerAlwaysShowClock
    self.nextEpisodePrebufferEnabled = nextEpisodePrebufferEnabled
    self.nextEpisodePrebufferTriggerSec = nextEpisodePrebufferTriggerSec
    self.nextEpisodePrebufferMaxMb = nextEpisodePrebufferMaxMb
    self.skipIntroSec = skipIntroSec
    self.skipOutroSec = skipOutroSec
    self.videoSkipRecordCount = videoSkipRecordCount
    self.hlsAdStripEnabled = hlsAdStripEnabled
    self.diskCacheMaxMb = diskCacheMaxMb
    self.macosVideoSyncMode = macosVideoSyncMode
    self.macosVideoSyncTscale = macosVideoSyncTscale
    self.anime4kPreset = anime4kPreset
    self.liveAutoCategorize = liveAutoCategorize
    self.liveHideUnreachable = liveHideUnreachable
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.appThemeMode = c.decodeString(.appThemeMode, default: "system")
    self.gridDensity = c.decodeString(.gridDensity, default: "standard")
    self.cardSubtitleMode = c.decodeString(.cardSubtitleMode, default: "remarks")
    self.showHeroBanner = c.decodeBool(.showHeroBanner, default: true)
    self.showContinueWatching = c.decodeBool(.showContinueWatching, default: true)
    self.showCuratedDiscovery = c.decodeBool(.showCuratedDiscovery, default: true)
    self.preferredQuality = c.decodeString(.preferredQuality, default: "4k_netdisk")
    self.defaultAspectMode = c.decodeString(.defaultAspectMode, default: "contain")
    self.playSpeed = c.decodeDouble(.playSpeed, default: 1.0)
    self.episodesDescending = c.decodeBool(.episodesDescending)
    self.autoNext = c.decodeBool(.autoNext, default: true)
    self.repeatMode = c.decodeString(.repeatMode, default: "off")
    self.playerAlwaysShowClock = c.decodeBool(.playerAlwaysShowClock)
    self.nextEpisodePrebufferEnabled = c.decodeBool(.nextEpisodePrebufferEnabled)
    self.nextEpisodePrebufferTriggerSec = c.decodeInt(.nextEpisodePrebufferTriggerSec, default: 45)
    self.nextEpisodePrebufferMaxMb = c.decodeInt(.nextEpisodePrebufferMaxMb, default: 8)
    self.skipIntroSec = c.decodeInt(.skipIntroSec)
    self.skipOutroSec = c.decodeInt(.skipOutroSec)
    self.videoSkipRecordCount = c.decodeInt(.videoSkipRecordCount)
    self.hlsAdStripEnabled = c.decodeBool(.hlsAdStripEnabled, default: true)
    self.diskCacheMaxMb = c.decodeInt(.diskCacheMaxMb, default: 512)
    self.macosVideoSyncMode = c.decodeString(.macosVideoSyncMode, default: "auto")
    self.macosVideoSyncTscale = c.decodeString(.macosVideoSyncTscale, default: "oversample")
    self.anime4kPreset = c.decodeString(.anime4kPreset, default: "off")
    self.liveAutoCategorize = c.decodeBool(.liveAutoCategorize, default: true)
    self.liveHideUnreachable = c.decodeBool(.liveHideUnreachable)
  }
}

struct MarcoPrivacyStatus: Codable, Equatable {
  let hasPin: Bool
  let unlocked: Bool

  init(hasPin: Bool = false, unlocked: Bool = false) {
    self.hasPin = hasPin
    self.unlocked = unlocked
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.hasPin = c.decodeBool(.hasPin)
    self.unlocked = c.decodeBool(.unlocked)
  }
}

struct MarcoCacheStats: Codable {
  let diskCacheBytes: Int
  let diskCacheLimitMb: Int
  let searchHistoryCount: Int

  init(diskCacheBytes: Int = 0, diskCacheLimitMb: Int = 512, searchHistoryCount: Int = 0) {
    self.diskCacheBytes = diskCacheBytes
    self.diskCacheLimitMb = diskCacheLimitMb
    self.searchHistoryCount = searchHistoryCount
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.diskCacheBytes = c.decodeInt(.diskCacheBytes)
    self.diskCacheLimitMb = c.decodeInt(.diskCacheLimitMb, default: 512)
    self.searchHistoryCount = c.decodeInt(.searchHistoryCount)
  }
}

struct MarcoUpdateInfo: Codable {
  let currentVersion: String
  let remoteVersion: String
  let hasUpdate: Bool
  let isLocalNewer: Bool
  let notes: String
  let downloadUrl: String
  let releaseUrl: String
  let sizeBytes: Int
  let checksum: String
  let packageFileName: String

  init(
    currentVersion: String = "",
    remoteVersion: String = "",
    hasUpdate: Bool = false,
    isLocalNewer: Bool = false,
    notes: String = "",
    downloadUrl: String = "",
    releaseUrl: String = "",
    sizeBytes: Int = 0,
    checksum: String = "",
    packageFileName: String = ""
  ) {
    self.currentVersion = currentVersion
    self.remoteVersion = remoteVersion
    self.hasUpdate = hasUpdate
    self.isLocalNewer = isLocalNewer
    self.notes = notes
    self.downloadUrl = downloadUrl
    self.releaseUrl = releaseUrl
    self.sizeBytes = sizeBytes
    self.checksum = checksum
    self.packageFileName = packageFileName
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.currentVersion = c.decodeString(.currentVersion)
    self.remoteVersion = c.decodeString(.remoteVersion)
    self.hasUpdate = c.decodeBool(.hasUpdate)
    self.isLocalNewer = c.decodeBool(.isLocalNewer)
    self.notes = c.decodeString(.notes)
    self.downloadUrl = c.decodeString(.downloadUrl)
    self.releaseUrl = c.decodeString(.releaseUrl)
    self.sizeBytes = c.decodeInt(.sizeBytes)
    self.checksum = c.decodeString(.checksum)
    self.packageFileName = c.decodeString(.packageFileName)
  }
}

struct MarcoAppSnapshot: Codable {
  let appVersion: String
  let buildNumber: String
  let officialNoticeAckVersion: String
  let selectedSiteKey: String
  let activeDepotName: String
  let activeDepotUrl: String
  let settings: MarcoSettings
  let subscriptions: [MarcoSubscription]
  let depots: [MarcoDepot]
  let sites: [MarcoSite]
  let removedSiteKeys: [String]
  let lives: [MarcoLiveSource]
  let favorites: [MarcoFavorite]
  let history: [MarcoHistoryItem]
  let downloads: [MarcoDownloadTask]
  let searchHistory: [String]
  let netdiskStatus: [MarcoNetdiskDriveStatus]
  let driveOrder: [String]
  let syncConfig: MarcoSyncConfig
  let danmuSettings: MarcoDanmuSettings
  let spiderStatus: MarcoSpiderStatus
  let privacyStatus: MarcoPrivacyStatus
  let cacheStats: MarcoCacheStats

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.appVersion = c.decodeString(.appVersion, default: "0.7.1")
    self.buildNumber = c.decodeString(.buildNumber, default: "77")
    self.officialNoticeAckVersion = c.decodeString(.officialNoticeAckVersion)
    self.selectedSiteKey = c.decodeString(.selectedSiteKey)
    self.activeDepotName = c.decodeString(.activeDepotName)
    self.activeDepotUrl = c.decodeString(.activeDepotUrl)
    self.settings = (try? c.decodeIfPresent(MarcoSettings.self, forKey: .settings)) ?? MarcoSettings()
    self.subscriptions = (try? c.decodeIfPresent([MarcoSubscription].self, forKey: .subscriptions)) ?? []
    self.depots = (try? c.decodeIfPresent([MarcoDepot].self, forKey: .depots)) ?? []
    self.sites = (try? c.decodeIfPresent([MarcoSite].self, forKey: .sites)) ?? []
    self.removedSiteKeys = (try? c.decodeIfPresent([String].self, forKey: .removedSiteKeys)) ?? []
    self.lives = (try? c.decodeIfPresent([MarcoLiveSource].self, forKey: .lives)) ?? []
    self.favorites = (try? c.decodeIfPresent([MarcoFavorite].self, forKey: .favorites)) ?? []
    self.history = (try? c.decodeIfPresent([MarcoHistoryItem].self, forKey: .history)) ?? []
    self.downloads = (try? c.decodeIfPresent([MarcoDownloadTask].self, forKey: .downloads)) ?? []
    self.searchHistory = (try? c.decodeIfPresent([String].self, forKey: .searchHistory)) ?? []
    self.netdiskStatus = (try? c.decodeIfPresent([MarcoNetdiskDriveStatus].self, forKey: .netdiskStatus)) ?? []
    self.driveOrder = (try? c.decodeIfPresent([String].self, forKey: .driveOrder)) ?? ["quark", "uc", "baidu", "ali"]
    self.syncConfig = (try? c.decodeIfPresent(MarcoSyncConfig.self, forKey: .syncConfig)) ?? MarcoSyncConfig()
    self.danmuSettings = (try? c.decodeIfPresent(MarcoDanmuSettings.self, forKey: .danmuSettings)) ?? MarcoDanmuSettings()
    self.spiderStatus = (try? c.decodeIfPresent(MarcoSpiderStatus.self, forKey: .spiderStatus)) ?? MarcoSpiderStatus()
    self.privacyStatus = (try? c.decodeIfPresent(MarcoPrivacyStatus.self, forKey: .privacyStatus)) ?? MarcoPrivacyStatus()
    self.cacheStats = (try? c.decodeIfPresent(MarcoCacheStats.self, forKey: .cacheStats)) ?? MarcoCacheStats()
  }
}

// MARK: - TMDB Poster & Backdrop Config Models

struct MarcoTmdbConfig: Codable, Equatable, Sendable {
  var enabled: Bool
  var apiKey: String
  var apiKeyMasked: String
  var configured: Bool
  var apiBaseUrl: String
  var imageBaseUrl: String
  var language: String
  var cacheCount: Int

  init(
    enabled: Bool = true,
    apiKey: String = "",
    apiKeyMasked: String = "",
    configured: Bool = false,
    apiBaseUrl: String = "https://api.themoviedb.org",
    imageBaseUrl: String = "https://image.tmdb.org",
    language: String = "zh-CN",
    cacheCount: Int = 0
  ) {
    self.enabled = enabled
    self.apiKey = apiKey
    self.apiKeyMasked = apiKeyMasked
    self.configured = configured
    self.apiBaseUrl = apiBaseUrl
    self.imageBaseUrl = imageBaseUrl
    self.language = language
    self.cacheCount = cacheCount
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.enabled = c.decodeBool(.enabled, default: true)
    self.apiKey = c.decodeString(.apiKey)
    self.apiKeyMasked = c.decodeString(.apiKeyMasked)
    self.configured = c.decodeBool(.configured)
    self.apiBaseUrl = c.decodeString(.apiBaseUrl, default: "https://api.themoviedb.org")
    self.imageBaseUrl = c.decodeString(.imageBaseUrl, default: "https://image.tmdb.org")
    self.language = c.decodeString(.language, default: "zh-CN")
    self.cacheCount = c.decodeInt(.cacheCount)
  }
}

struct MarcoTmdbTestResult: Codable, Equatable, Sendable {
  let ok: Bool
  let latencyMs: Int
  let statusCode: Int
  let message: String
  let imageBaseUrl: String

  init(
    ok: Bool = false,
    latencyMs: Int = 0,
    statusCode: Int = 0,
    message: String = "",
    imageBaseUrl: String = ""
  ) {
    self.ok = ok
    self.latencyMs = latencyMs
    self.statusCode = statusCode
    self.message = message
    self.imageBaseUrl = imageBaseUrl
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.ok = c.decodeBool(.ok)
    self.latencyMs = c.decodeInt(.latencyMs)
    self.statusCode = c.decodeInt(.statusCode)
    self.message = c.decodeString(.message)
    self.imageBaseUrl = c.decodeString(.imageBaseUrl)
  }
}

struct MarcoTmdbPosterResolution: Codable, Equatable, Sendable {
  let found: Bool
  let posterUrl: String
  let backdropUrl: String
  let title: String
  let year: String
  let overview: String
  let rating: Double?
  let mediaType: String
  let tmdbId: Int

  init(
    found: Bool = false,
    posterUrl: String = "",
    backdropUrl: String = "",
    title: String = "",
    year: String = "",
    overview: String = "",
    rating: Double? = nil,
    mediaType: String = "",
    tmdbId: Int = 0
  ) {
    self.found = found
    self.posterUrl = posterUrl
    self.backdropUrl = backdropUrl
    self.title = title
    self.year = year
    self.overview = overview
    self.rating = rating
    self.mediaType = mediaType
    self.tmdbId = tmdbId
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.found = c.decodeBool(.found)
    self.posterUrl = c.decodeString(.posterUrl)
    self.backdropUrl = c.decodeString(.backdropUrl)
    self.title = c.decodeString(.title)
    self.year = c.decodeString(.year)
    self.overview = c.decodeString(.overview)
    self.rating = try? c.decodeIfPresent(Double.self, forKey: .rating)
    self.mediaType = c.decodeString(.mediaType)
    self.tmdbId = c.decodeInt(.tmdbId)
  }
}

// MARK: - Netdisk Sync Audit Models

struct MarcoNetdiskAuditDrive: Codable, Identifiable, Hashable, Sendable {
  let drive: String
  let configured: Bool
  let maskedPreview: String
  let fingerprint: String

  var id: String { drive }

  init(
    drive: String = "",
    configured: Bool = false,
    maskedPreview: String = "",
    fingerprint: String = ""
  ) {
    self.drive = drive
    self.configured = configured
    self.maskedPreview = maskedPreview
    self.fingerprint = fingerprint
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.drive = c.decodeString(.drive)
    self.configured = c.decodeBool(.configured)
    self.maskedPreview = c.decodeString(.maskedPreview)
    self.fingerprint = c.decodeString(.fingerprint)
  }
}

struct MarcoNetdiskAuditSubscription: Codable, Identifiable, Hashable, Sendable {
  let id: String
  let name: String
  let isMultiDepot: Bool
  let depotCount: Int
  let siteCount: Int
  let syncedSites: Int
  let runtimeInjectedSites: Int
  let configHasCommonConfig: Bool
  let allDrivesMatched: Bool
  let missingDrives: [String]

  init(
    id: String = "",
    name: String = "",
    isMultiDepot: Bool = false,
    depotCount: Int = 0,
    siteCount: Int = 0,
    syncedSites: Int = 0,
    runtimeInjectedSites: Int = 0,
    configHasCommonConfig: Bool = false,
    allDrivesMatched: Bool = false,
    missingDrives: [String] = []
  ) {
    self.id = id
    self.name = name
    self.isMultiDepot = isMultiDepot
    self.depotCount = depotCount
    self.siteCount = siteCount
    self.syncedSites = syncedSites
    self.runtimeInjectedSites = runtimeInjectedSites
    self.configHasCommonConfig = configHasCommonConfig
    self.allDrivesMatched = allDrivesMatched
    self.missingDrives = missingDrives
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.id = c.decodeString(.id)
    self.name = c.decodeString(.name)
    self.isMultiDepot = c.decodeBool(.isMultiDepot)
    self.depotCount = c.decodeInt(.depotCount)
    self.siteCount = c.decodeInt(.siteCount)
    self.syncedSites = c.decodeInt(.syncedSites)
    self.runtimeInjectedSites = c.decodeInt(.runtimeInjectedSites)
    self.configHasCommonConfig = c.decodeBool(.configHasCommonConfig)
    self.allDrivesMatched = c.decodeBool(.allDrivesMatched)
    self.missingDrives = (try? c.decodeIfPresent([String].self, forKey: .missingDrives)) ?? []
  }
}

struct MarcoNetdiskAuditEngine: Codable, Identifiable, Hashable, Sendable {
  let engine: String
  let label: String
  let siteCount: Int
  let synced: Bool
  let mode: String

  var id: String { engine }

  init(
    engine: String = "",
    label: String = "",
    siteCount: Int = 0,
    synced: Bool = false,
    mode: String = ""
  ) {
    self.engine = engine
    self.label = label
    self.siteCount = siteCount
    self.synced = synced
    self.mode = mode
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.engine = c.decodeString(.engine)
    self.label = c.decodeString(.label)
    self.siteCount = c.decodeInt(.siteCount)
    self.synced = c.decodeBool(.synced)
    self.mode = c.decodeString(.mode)
  }
}

struct MarcoNetdiskAuditCatpaw: Codable, Equatable, Sendable {
  let initialized: Bool
  let rootMatched: Bool
  let stateDirCount: Int
  let matchedStateDirs: Int
  let message: String

  init(
    initialized: Bool = false,
    rootMatched: Bool = false,
    stateDirCount: Int = 0,
    matchedStateDirs: Int = 0,
    message: String = ""
  ) {
    self.initialized = initialized
    self.rootMatched = rootMatched
    self.stateDirCount = stateDirCount
    self.matchedStateDirs = matchedStateDirs
    self.message = message
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.initialized = c.decodeBool(.initialized)
    self.rootMatched = c.decodeBool(.rootMatched)
    self.stateDirCount = c.decodeInt(.stateDirCount)
    self.matchedStateDirs = c.decodeInt(.matchedStateDirs)
    self.message = c.decodeString(.message)
  }
}

struct MarcoNetdiskSyncAudit: Codable, Equatable, Sendable {
  let allSynced: Bool
  let configuredDriveCount: Int
  let subscriptionCount: Int
  let syncedSubscriptionCount: Int
  let activeSiteCount: Int
  let verifiedSiteCount: Int
  let summaryMessage: String
  let catpawStatus: MarcoNetdiskAuditCatpaw
  let drives: [MarcoNetdiskAuditDrive]
  let subscriptions: [MarcoNetdiskAuditSubscription]
  let engines: [MarcoNetdiskAuditEngine]

  init(
    allSynced: Bool = false,
    configuredDriveCount: Int = 0,
    subscriptionCount: Int = 0,
    syncedSubscriptionCount: Int = 0,
    activeSiteCount: Int = 0,
    verifiedSiteCount: Int = 0,
    summaryMessage: String = "",
    catpawStatus: MarcoNetdiskAuditCatpaw = MarcoNetdiskAuditCatpaw(),
    drives: [MarcoNetdiskAuditDrive] = [],
    subscriptions: [MarcoNetdiskAuditSubscription] = [],
    engines: [MarcoNetdiskAuditEngine] = []
  ) {
    self.allSynced = allSynced
    self.configuredDriveCount = configuredDriveCount
    self.subscriptionCount = subscriptionCount
    self.syncedSubscriptionCount = syncedSubscriptionCount
    self.activeSiteCount = activeSiteCount
    self.verifiedSiteCount = verifiedSiteCount
    self.summaryMessage = summaryMessage
    self.catpawStatus = catpawStatus
    self.drives = drives
    self.subscriptions = subscriptions
    self.engines = engines
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.allSynced = c.decodeBool(.allSynced)
    self.configuredDriveCount = c.decodeInt(.configuredDriveCount)
    self.subscriptionCount = c.decodeInt(.subscriptionCount)
    self.syncedSubscriptionCount = c.decodeInt(.syncedSubscriptionCount)
    self.activeSiteCount = c.decodeInt(.activeSiteCount)
    self.verifiedSiteCount = c.decodeInt(.verifiedSiteCount)
    self.summaryMessage = c.decodeString(.summaryMessage)
    self.catpawStatus = (try? c.decodeIfPresent(MarcoNetdiskAuditCatpaw.self, forKey: .catpawStatus)) ?? MarcoNetdiskAuditCatpaw()
    self.drives = (try? c.decodeIfPresent([MarcoNetdiskAuditDrive].self, forKey: .drives)) ?? []
    self.subscriptions = (try? c.decodeIfPresent([MarcoNetdiskAuditSubscription].self, forKey: .subscriptions)) ?? []
    self.engines = (try? c.decodeIfPresent([MarcoNetdiskAuditEngine].self, forKey: .engines)) ?? []
  }
}

struct MarcoSearchResultBatch: Identifiable, Sendable {
  let id: String
  let siteKey: String
  let siteName: String
  let videos: [MarcoVideo]
}

struct MarcoSiteConnectivityResult: Codable, Identifiable, Hashable, Sendable {
  let siteKey: String
  let siteName: String
  let subscriptionId: String
  let api: String
  let reachable: Bool
  let latencyMs: Int
  let statusCode: Int?
  let reason: String
  let category: String

  var id: String { siteKey }

  var conciseFailureReason: String {
    let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
    if !trimmed.isEmpty {
      return trimmed
    }
    if let code = statusCode, code >= 400 {
      return "HTTP \(code)"
    }
    return "无法联通"
  }

  init(
    siteKey: String = "",
    siteName: String = "",
    subscriptionId: String = "",
    api: String = "",
    reachable: Bool = false,
    latencyMs: Int = 0,
    statusCode: Int? = nil,
    reason: String = "",
    category: String = ""
  ) {
    self.siteKey = siteKey
    self.siteName = siteName
    self.subscriptionId = subscriptionId
    self.api = api
    self.reachable = reachable
    self.latencyMs = latencyMs
    self.statusCode = statusCode
    self.reason = reason
    self.category = category
  }

  init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    self.siteKey = c.decodeString(.siteKey)
    let fallbackName = self.siteKey
    self.siteName = c.decodeString(.siteName, default: fallbackName)
    self.subscriptionId = c.decodeString(.subscriptionId)
    self.api = c.decodeString(.api)
    self.reachable = c.decodeBool(.reachable)
    self.latencyMs = c.decodeInt(.latencyMs)
    if let code = try? c.decodeIfPresent(Int.self, forKey: .statusCode) {
      self.statusCode = code
    } else if let dbl = try? c.decodeIfPresent(Double.self, forKey: .statusCode),
              dbl.isFinite && dbl >= 0 && dbl < 1000 {
      self.statusCode = Int(dbl)
    } else if let str = try? c.decodeIfPresent(String.self, forKey: .statusCode),
              let parsed = Int(str.trimmingCharacters(in: .whitespacesAndNewlines)) {
      self.statusCode = parsed
    } else {
      self.statusCode = nil
    }
    self.reason = c.decodeString(.reason)
    self.category = c.decodeString(.category)
  }
}

struct MarcoDisplayRefreshInfo {
  let refreshRateHz: Double
  let vsyncPaced: Bool
  let isVariableRefresh: Bool
  let source: String
  let screenName: String

  var formattedLabel: String {
    guard refreshRateHz >= 23.0 && refreshRateHz <= 480.0 else { return "标准刷新率" }
    let rounded = refreshRateHz.rounded()
    let hzText = abs(refreshRateHz - rounded) < 0.05
      ? "\(Int(rounded)) Hz"
      : String(format: "%.2f Hz", refreshRateHz)
    return isVariableRefresh ? "\(hzText) (ProMotion)" : hzText
  }
}

enum MarcoFormatters {
  static func duration(_ seconds: Double) -> String {
    guard seconds.isFinite && seconds >= 0 && seconds >= Double(Int.min) && seconds < Double(Int.max) else {
      return "00:00"
    }
    let total = Int(seconds)
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
      return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%02d:%02d", m, s)
  }

  static func byteSize(_ bytes: Int) -> String {
    if bytes <= 0 { return "0 B" }
    let kb = 1024.0
    let mb = kb * 1024.0
    let gb = mb * 1024.0
    let b = Double(bytes)
    if b >= gb { return String(format: "%.2f GB", b / gb) }
    if b >= mb { return String(format: "%.1f MB", b / mb) }
    if b >= kb { return String(format: "%.0f KB", b / kb) }
    return "\(bytes) B"
  }
}
