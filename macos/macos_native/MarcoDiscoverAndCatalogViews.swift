// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import Combine
import Foundation
import SwiftUI

// MARK: - Upper-Fifth Subject Framing Alignment (0.18 vertical anchor for portrait-safe full-bleed Hero)

private enum MarcoHeroSubjectVerticalAlignment: AlignmentID {
  static func defaultValue(in context: ViewDimensions) -> CGFloat {
    context.height * 0.18
  }

  static var framing: Alignment {
    Alignment(horizontal: .center, vertical: VerticalAlignment(Self.self))
  }
}

// MARK: - Editorial Discover Models

private struct MarcoHeroShowcaseEntry: Identifiable, Equatable {
  let id: String
  let video: MarcoVideo
  let resolveCurated: Bool
  let badgeLabel: String

  static func == (lhs: MarcoHeroShowcaseEntry, rhs: MarcoHeroShowcaseEntry) -> Bool {
    lhs.id == rhs.id
      && lhs.video.backdrop == rhs.video.backdrop
      && lhs.video.cleanBackdrop == rhs.video.cleanBackdrop
      && lhs.video.clearLogoPath == rhs.video.clearLogoPath
      && lhs.video.clearLogoUrl == rhs.video.clearLogoUrl
      && lhs.video.poster == rhs.video.poster
  }
}

private struct MarcoEditorialCollection: Identifiable {
  let id: String
  let title: String
  let subtitle: String
  let badgeText: String
  let symbolName: String
  let resolveCurated: Bool
  let categoryId: String?
  let categoryName: String?
  let videos: [MarcoVideo]

  static func symbol(for title: String) -> String {
    if title.contains("动漫") || title.contains("番剧") || title.contains("动画") {
      return "sparkles.tv.fill"
    }
    if title.contains("榜") || title.contains("高分") || title.contains("口碑") || title.contains("TOP") {
      return "trophy.fill"
    }
    if title.contains("剧") || title.contains("追") || title.contains("连载") {
      return "play.tv.fill"
    }
    if title.contains("动作") || title.contains("科幻") || title.contains("视效") {
      return "bolt.fill"
    }
    if title.contains("悬疑") || title.contains("烧脑") || title.contains("推理") {
      return "eye.fill"
    }
    if title.contains("喜剧") || title.contains("治愈") || title.contains("爱情") {
      return "sun.max.fill"
    }
    if title.contains("4K") || title.contains("臻彩") || title.contains("蓝光") {
      return "4k.tv.fill"
    }
    if title.contains("电影") || title.contains("院线") || title.contains("影单") || title.contains("大片") {
      return "film.stack.fill"
    }
    if title.contains("纪录") || title.contains("人文") || title.contains("自然") {
      return "globe.asia.australia.fill"
    }
    if title.contains("综艺") || title.contains("音乐") {
      return "music.mic"
    }
    return "square.stack.3d.up.fill"
  }
}

private struct MarcoDiscoverIndexedVideo: Identifiable {
  let id: String
  let index: Int
  let video: MarcoVideo
}

private func marcoDiscoverIndexedVideos(_ videos: [MarcoVideo], prefix: String) -> [MarcoDiscoverIndexedVideo] {
  videos.enumerated().map { idx, video in
    MarcoDiscoverIndexedVideo(
      id: "\(prefix)|\(video.siteKey)|\(video.id)|\(idx)",
      index: idx,
      video: video
    )
  }
}

private func marcoDiscoverGlassFill(isDark: Bool, hovered: Bool = false) -> Color {
  if isDark {
    return Color.white.opacity(hovered ? 0.125 : 0.075)
  }
  return Color.black.opacity(hovered ? 0.075 : 0.045)
}

private func marcoDiscoverGlassBorder(isDark: Bool, hovered: Bool = false) -> Color {
  if isDark {
    return Color.white.opacity(hovered ? 0.32 : 0.14)
  }
  return Color.black.opacity(hovered ? 0.18 : 0.09)
}

// MARK: - Seamless Hero-to-Content Ambient Backdrop Wash (Zero Live Blur, Fixed-Height Bounded)

@MainActor
struct MarcoDiscoverAmbientBackdropWash: View {
  var heroHeight: CGFloat = 680

  @ObservedObject private var ambientStore = MarcoAmbientBackdropStore.shared
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let isDark = colorScheme == .dark
    let washHeight = heroHeight + 420

    ZStack(alignment: .top) {
      MarcoSafeRadialGradient(
        gradient: Gradient(stops: [
          .init(color: ambientStore.ambientGlowColor.opacity(isDark ? 0.40 : 0.22), location: 0.0),
          .init(color: ambientStore.ambientGlowColor.opacity(isDark ? 0.28 : 0.15), location: 0.24),
          .init(color: ambientStore.secondaryGlowColor.opacity(isDark ? 0.16 : 0.09), location: 0.52),
          .init(color: ambientStore.secondaryGlowColor.opacity(isDark ? 0.05 : 0.03), location: 0.78),
          .init(color: Color.clear, location: 1.0),
        ]),
        center: UnitPoint(x: 0.34, y: 0.44),
        startRadius: 20,
        endRadius: 760
      )
      .frame(height: washHeight)

      MarcoSafeRadialGradient(
        gradient: Gradient(stops: [
          .init(color: ambientStore.highlightGlowColor.opacity(isDark ? 0.28 : 0.15), location: 0.0),
          .init(color: ambientStore.highlightGlowColor.opacity(isDark ? 0.18 : 0.10), location: 0.26),
          .init(color: ambientStore.ambientGlowColor.opacity(isDark ? 0.10 : 0.05), location: 0.54),
          .init(color: ambientStore.ambientGlowColor.opacity(isDark ? 0.03 : 0.015), location: 0.80),
          .init(color: Color.clear, location: 1.0),
        ]),
        center: UnitPoint(x: 0.78, y: 0.62),
        startRadius: 16,
        endRadius: 660
      )
      .frame(height: washHeight)
    }
    .frame(maxWidth: .infinity, minHeight: washHeight, maxHeight: washHeight, alignment: .top)
    .clipped()
    .mask(
      LinearGradient(
        stops: [
          .init(color: .black.opacity(0.68), location: 0.0),
          .init(color: .black, location: 0.34),
          .init(color: .black.opacity(0.72), location: 0.68),
          .init(color: .clear, location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
    )
    .animation(.easeInOut(duration: 0.42), value: ambientStore.ambientGlowColor)
    .animation(.easeInOut(duration: 0.42), value: ambientStore.secondaryGlowColor)
    .animation(.easeInOut(duration: 0.42), value: ambientStore.highlightGlowColor)
    .allowsHitTesting(false)
  }
}

// MARK: - Spatial Cinema Discover Home View (Multi-Format Apple TV+ / Rex Editorial Flow)

@MainActor
struct MarcoDiscoverView: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.colorScheme) private var colorScheme
  @State private var presentedCollection: MarcoEditorialCollection? = nil
  @State private var cachedCuratedModules: [MarcoCuratedModule] = []
  @State private var cachedShowcaseEntries: [MarcoHeroShowcaseEntry] = []
  @State private var cachedEditorialCollections: [MarcoEditorialCollection] = []
  @State private var cachedIndexedHomeVideos: [MarcoDiscoverIndexedVideo] = []
  @State private var lastComputedSignature: String = ""

  private var discoverDataSignature: String {
    let homeFirst = store.homeVideos.first?.id ?? ""
    let homeLast = store.homeVideos.last?.id ?? ""
    let homeBackdrops = store.homeVideos.prefix(6).map(\.backdrop).joined(separator: ",")
    let homeCleanBackdrops = store.homeVideos.prefix(6).map(\.cleanBackdrop).joined(separator: ",")
    let homeClearLogos = store.homeVideos.prefix(6).map { "\($0.clearLogoPath)|\($0.clearLogoUrl)" }.joined(separator: ",")
    let curatedFirstMod = store.curatedModules.first?.id ?? ""
    let curatedFirstVid = store.curatedModules.first?.videos.first?.id ?? ""
    let curatedLastMod = store.curatedModules.last?.id ?? ""
    let curatedBackdrops = store.curatedModules.prefix(4).compactMap { $0.videos.first?.backdrop }.joined(separator: ",")
    let curatedCleanBackdrops = store.curatedModules.prefix(4).compactMap { $0.videos.first?.cleanBackdrop }.joined(separator: ",")
    let curatedClearLogos = store.curatedModules.prefix(4).compactMap { mod in
      mod.videos.first.map { "\($0.clearLogoPath)|\($0.clearLogoUrl)" }
    }.joined(separator: ",")
    let curatedVideoCount = store.curatedModules.reduce(0) { $0 + $1.videos.count }
    let catFirst = store.homeCategories.first?.id ?? ""
    return "\(store.selectedSiteKey)|h:\(store.homeVideos.count):\(homeFirst):\(homeLast):\(homeBackdrops):\(homeCleanBackdrops):\(homeClearLogos)|c:\(store.curatedModules.count):\(curatedVideoCount):\(curatedFirstMod):\(curatedFirstVid):\(curatedLastMod):\(curatedBackdrops):\(curatedCleanBackdrops):\(curatedClearLogos)|cat:\(store.homeCategories.count):\(catFirst)|cur:\(store.settings.showCuratedDiscovery)"
  }

  private func recomputeDiscoverCachesIfNeeded() {
    let signature = discoverDataSignature
    guard signature != lastComputedSignature else { return }
    let nonEmptyCurated = store.curatedModules.filter { !$0.videos.isEmpty }
    cachedCuratedModules = store.settings.showCuratedDiscovery ? nonEmptyCurated : []
    cachedShowcaseEntries = computeShowcaseEntries(nonEmptyCurated: nonEmptyCurated)
    cachedEditorialCollections = computeEditorialCollections(nonEmptyCurated: nonEmptyCurated)
    cachedIndexedHomeVideos = marcoDiscoverIndexedVideos(store.homeVideos, prefix: "home")
    lastComputedSignature = signature
  }

  private func computeShowcaseEntries(nonEmptyCurated: [MarcoCuratedModule]) -> [MarcoHeroShowcaseEntry] {
    var result: [MarcoHeroShowcaseEntry] = []
    var seenTitles = Set<String>()

    func appendUnique(_ video: MarcoVideo, curated: Bool, badge: String) {
      let key = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !key.isEmpty, !seenTitles.contains(key) else { return }
      seenTitles.insert(key)
      result.append(
        MarcoHeroShowcaseEntry(
          id: "\(curated ? "c" : "s"):\(video.siteKey):\(video.id)",
          video: video,
          resolveCurated: curated,
          badgeLabel: badge
        )
      )
    }

    for video in store.homeVideos.prefix(3) {
      appendUnique(video, curated: false, badge: "片源热映")
      if result.count >= 6 { return result }
    }
    for module in nonEmptyCurated.prefix(4) {
      if let first = module.videos.first {
        appendUnique(first, curated: true, badge: module.title)
        if result.count >= 6 { return result }
      }
    }
    for video in store.homeVideos.dropFirst(3).prefix(4) {
      appendUnique(video, curated: false, badge: "今日焦点")
      if result.count >= 6 { return result }
    }
    return result
  }

  private func computeEditorialCollections(nonEmptyCurated: [MarcoCuratedModule]) -> [MarcoEditorialCollection] {
    let targetCount = 8
    var portals: [MarcoEditorialCollection] = []
    var seenTitles = Set<String>()
    var usedLeadKeys = Set<String>()

    func videoIdentityKey(_ video: MarcoVideo) -> String {
      let trimmedTitle = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
      if !trimmedTitle.isEmpty { return trimmedTitle }
      return "\(video.siteKey)|\(video.id)"
    }

    func appendPortal(_ item: MarcoEditorialCollection) {
      guard portals.count < targetCount else { return }
      let cleanTitle = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
      guard !cleanTitle.isEmpty, !item.videos.isEmpty, !seenTitles.contains(cleanTitle) else { return }
      seenTitles.insert(cleanTitle)
      if let lead = item.videos.first {
        usedLeadKeys.insert(videoIdentityKey(lead))
      }
      portals.append(item)
    }

    // 1. Take non-empty curated modules first (up to 8)
    if store.settings.showCuratedDiscovery {
      for module in nonEmptyCurated {
        let subtitle = module.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
          ? "精选策展影单 · 支持跨源 4K 秒播"
          : module.subtitle
        appendPortal(
          MarcoEditorialCollection(
            id: "curated:\(module.id)",
            title: module.title,
            subtitle: subtitle,
            badgeText: module.badgeText.isEmpty ? "策展专题" : module.badgeText,
            symbolName: MarcoEditorialCollection.symbol(for: module.title),
            resolveCurated: true,
            categoryId: nil,
            categoryName: nil,
            videos: module.videos
          )
        )
        if portals.count >= targetCount { return portals }
      }
    }

    // 2. Build a combined, deduplicated pool from homeVideos + curated pools so all 8 portals stay rich & distinct
    var combinedPool: [MarcoVideo] = []
    var seenPoolKeys = Set<String>()
    for video in store.homeVideos {
      let key = videoIdentityKey(video)
      if seenPoolKeys.insert(key).inserted {
        combinedPool.append(video)
      }
    }
    if store.settings.showCuratedDiscovery {
      for module in nonEmptyCurated {
        for video in module.videos {
          let key = videoIdentityKey(video)
          if seenPoolKeys.insert(key).inserted {
            combinedPool.append(video)
          }
        }
      }
    }

    guard !combinedPool.isEmpty else {
      return portals
    }

    func matchesKeywords(_ video: MarcoVideo, keywords: [String]) -> Bool {
      let haystack = "\(video.title) \(video.tag) \(video.remarks) \(video.area) \(video.badges.joined(separator: " ")) \(video.description)"
      return keywords.contains { haystack.localizedCaseInsensitiveContains($0) }
    }

    func matchingCategory(keywords: [String]) -> MarcoCategory? {
      store.homeCategories.first { cat in
        keywords.contains { cat.name.localizedCaseInsensitiveContains($0) }
      }
    }

    func buildDistinctSlice(preferred: [MarcoVideo], fallbackStride: Int, limit: Int = 16) -> [MarcoVideo] {
      var ordered: [MarcoVideo] = []
      var seenInSlice = Set<String>()

      // Prefer a lead cover not yet featured on another portal card
      if let freshLeadIdx = preferred.firstIndex(where: { !usedLeadKeys.contains(videoIdentityKey($0)) }) {
        let lead = preferred[freshLeadIdx]
        ordered.append(lead)
        seenInSlice.insert(videoIdentityKey(lead))
      }
      for video in preferred {
        let key = videoIdentityKey(video)
        if seenInSlice.insert(key).inserted {
          ordered.append(video)
        }
        if ordered.count >= limit { break }
      }

      if ordered.count < min(6, combinedPool.count) {
        let start = (fallbackStride * 3) % max(1, combinedPool.count)
        let rotated = Array(combinedPool[start...]) + Array(combinedPool[..<start])
        if ordered.isEmpty,
           let freshIdx = rotated.firstIndex(where: { !usedLeadKeys.contains(videoIdentityKey($0)) }) {
          let lead = rotated[freshIdx]
          ordered.append(lead)
          seenInSlice.insert(videoIdentityKey(lead))
        }
        for video in rotated {
          let key = videoIdentityKey(video)
          if seenInSlice.insert(key).inserted {
            ordered.append(video)
          }
          if ordered.count >= min(limit, combinedPool.count) { break }
        }
      }

      return ordered
    }

    func appendThematic(
      id: String,
      title: String,
      subtitle: String,
      badge: String,
      symbol: String,
      keywords: [String]? = nil,
      explicitPreferred: [MarcoVideo]? = nil,
      categoryKeywords: [String]? = nil,
      explicitCategory: MarcoCategory? = nil,
      stride: Int
    ) {
      guard portals.count < targetCount else { return }
      guard !seenTitles.contains(title) else { return }
      let preferred: [MarcoVideo]
      if let explicitPreferred {
        preferred = explicitPreferred
      } else if let keywords {
        preferred = combinedPool.filter { matchesKeywords($0, keywords: keywords) }
      } else {
        preferred = []
      }
      let matchedCat: MarcoCategory?
      if let explicitCategory {
        matchedCat = explicitCategory
      } else if let categoryKeywords {
        matchedCat = matchingCategory(keywords: categoryKeywords)
      } else {
        matchedCat = nil
      }
      let slice = buildDistinctSlice(preferred: preferred, fallbackStride: stride + portals.count)
      let allCurated = !slice.isEmpty && slice.allSatisfy { $0.id.hasPrefix("curated:") || $0.siteKey == "__curated_discovery__" }
      appendPortal(
        MarcoEditorialCollection(
          id: id,
          title: title,
          subtitle: subtitle,
          badgeText: badge,
          symbolName: symbol,
          resolveCurated: allCurated,
          categoryId: matchedCat?.id,
          categoryName: matchedCat?.name,
          videos: slice
        )
      )
    }

    appendThematic(
      id: "synth:weekly_must_watch",
      title: "本周必看影单",
      subtitle: "严选当前片源热映新片与人气焦点佳作",
      badge: "编辑精选",
      symbol: "film.stack.fill",
      explicitPreferred: Array(store.homeVideos.prefix(16)),
      explicitCategory: store.homeCategories.first,
      stride: 0
    )

    if portals.count < targetCount {
      let ratedSorted = combinedPool.sorted { lhs, rhs in
        let lScore = (lhs.doubanScore ?? 0) * 10.0 + Double(lhs.rtScore ?? 0) * 0.1
        let rScore = (rhs.doubanScore ?? 0) * 10.0 + Double(rhs.rtScore ?? 0) * 0.1
        return lScore > rScore
      }
      let highRatedPool = ratedSorted.filter { ($0.doubanScore ?? 0) >= 6.5 || ($0.rtScore ?? 0) >= 65 }
      appendThematic(
        id: "synth:high_rated_acclaim",
        title: "高分口碑精选",
        subtitle: "豆瓣高分与影迷私藏口碑佳片合集",
        badge: "高分口碑",
        symbol: "trophy.fill",
        explicitPreferred: highRatedPool.count >= 3 ? Array(highRatedPool.prefix(16)) : Array(ratedSorted.prefix(16)),
        stride: 1
      )
    }

    appendThematic(
      id: "synth:hot_series_portal",
      title: "热播剧集专题",
      subtitle: "实时同步追更热播剧集与人气连载",
      badge: "热播追更",
      symbol: "play.tv.fill",
      keywords: ["集", "更新", "全", "剧", "连载", "季"],
      categoryKeywords: ["剧", "连续剧", "电视剧"],
      stride: 2
    )

    appendThematic(
      id: "synth:action_scifi",
      title: "院线动作科幻",
      subtitle: "高燃动作、硬核科幻与冒险巨制精选",
      badge: "视效大片",
      symbol: "bolt.fill",
      keywords: ["动作", "科幻", "冒险", "战争", "灾难", "枪战", "特效"],
      categoryKeywords: ["动作", "科幻", "电影"],
      stride: 3
    )

    appendThematic(
      id: "synth:mystery_thriller",
      title: "悬疑烧脑精选",
      subtitle: "层层反转的悬疑推理与心理惊悚佳作",
      badge: "高能反转",
      symbol: "eye.fill",
      keywords: ["悬疑", "推理", "犯罪", "惊悚", "探案", "烧脑", "心理"],
      categoryKeywords: ["悬疑", "犯罪", "惊悚"],
      stride: 4
    )

    appendThematic(
      id: "synth:comedy_romance",
      title: "治愈喜剧时光",
      subtitle: "轻松解压的高分喜剧、爱情与温情佳片",
      badge: "轻松解压",
      symbol: "sun.max.fill",
      keywords: ["喜剧", "爱情", "家庭", "温情", "青春", "治愈", "剧情"],
      categoryKeywords: ["喜剧", "爱情", "家庭"],
      stride: 5
    )

    appendThematic(
      id: "synth:anime_portal",
      title: "热门动画番剧",
      subtitle: "人气新番连载与剧场版高分动画合集",
      badge: "二次元精选",
      symbol: "sparkles.tv.fill",
      keywords: ["动漫", "动画", "番", "剧场版", "国漫", "日漫", "二次元"],
      categoryKeywords: ["动漫", "动画", "番"],
      stride: 6
    )

    appendThematic(
      id: "synth:cinema_4k",
      title: "4K 臻彩影院",
      subtitle: "高码率蓝光原盘与杜比视界沉浸观影单",
      badge: "臻彩画质",
      symbol: "4k.tv.fill",
      keywords: ["4K", "HDR", "杜比", "蓝光", "原盘", "HD", "1080", "电影"],
      categoryKeywords: ["4K", "蓝光", "电影"],
      stride: 7
    )

    // 3. If category-derived portals are still needed to hit exactly 8 full slots
    if portals.count < targetCount && !store.homeCategories.isEmpty {
      for (idx, cat) in store.homeCategories.enumerated() {
        guard portals.count < targetCount else { break }
        let catMatches = combinedPool.filter { vid in
          vid.tag.localizedCaseInsensitiveContains(cat.name) || vid.remarks.localizedCaseInsensitiveContains(cat.name)
        }
        let slice = buildDistinctSlice(preferred: catMatches, fallbackStride: idx + 8)
        let allCurated = !slice.isEmpty && slice.allSatisfy { $0.id.hasPrefix("curated:") || $0.siteKey == "__curated_discovery__" }
        appendPortal(
          MarcoEditorialCollection(
            id: "synth:cat:\(cat.id)",
            title: "\(cat.name)精选片单",
            subtitle: "按「\(cat.name)」主题聚合的高清片库入口",
            badgeText: cat.name,
            symbolName: MarcoEditorialCollection.symbol(for: cat.name),
            resolveCurated: allCurated,
            categoryId: cat.id,
            categoryName: cat.name,
            videos: slice
          )
        )
      }
    }

    return Array(portals.prefix(targetCount))
  }

  var body: some View {
    Group {
      if store.sites.isEmpty {
        MarcoFirstRunWelcomeView(store: store)
      } else {
        GeometryReader { proxy in
          let heroHeight = min(max(proxy.size.height * 0.74, 640), 780)
          discoverScrollView(heroHeight: heroHeight, viewportWidth: proxy.size.width)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
        .ignoresSafeArea(.container, edges: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .sheet(item: $presentedCollection) { collection in
          MarcoCollectionDetailSheet(store: store, collection: collection)
        }
      }
    }
    .onAppear {
      recomputeDiscoverCachesIfNeeded()
    }
    .task(id: discoverDataSignature) {
      recomputeDiscoverCachesIfNeeded()
    }
  }

  private func discoverScrollView(heroHeight: CGFloat, viewportWidth: CGFloat) -> some View {
    let curated = cachedCuratedModules
    let collections = cachedEditorialCollections
    let showcase = cachedShowcaseEntries

    return ScrollView(.vertical, showsIndicators: false) {
      LazyVStack(alignment: .leading, spacing: 38) {
        if store.settings.showHeroBanner, !showcase.isEmpty {
          MarcoImmersiveHeroStage(
            store: store,
            entries: showcase,
            heroHeight: heroHeight
          )
        } else {
          Spacer()
            .frame(height: MarcoCinemaMetrics.topBarClearance)
        }

        if store.settings.showContinueWatching && !store.history.isEmpty {
          MarcoContinueWatchingShelf(store: store)
        }

        // Band 1: Featured 16:9 Spotlight Landscape Shelf (Module 0)
        if let leadModule = curated.first {
          MarcoSpotlightLandscapeShelf(store: store, module: leadModule)
        }

        // Band 2: Rex / Apple TV+ Multi-Cover Editorial Collection Portals (8 Portals: 4x2 / 2x4 Zero Orphans)
        if !collections.isEmpty {
          MarcoCollectionPortalsSection(
            collections: collections,
            viewportWidth: viewportWidth
          ) { selected in
            presentedCollection = selected
          }
        }

        // Band 3: Refined Top 10 Ranked Medal Poster Shelf (Module 1)
        if curated.count > 1 {
          MarcoTop10RankingShelf(store: store, module: curated[1])
        }

        // Remaining curated modules: alternating crisp 2:3 Poster Shelf & 16:9 Spotlight Band
        if curated.count > 2 {
          ForEach(Array(curated.dropFirst(2).enumerated()), id: \.element.id) { offset, module in
            if offset % 2 == 0 {
              MarcoCuratedShelfView(store: store, module: module)
            } else {
              MarcoSpotlightLandscapeShelf(store: store, module: module)
            }
          }
        }

        activeSourceCatalogSection
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.top, 4)
      }
      .padding(.bottom, 54)
      .background(alignment: .top) {
        MarcoDiscoverAmbientBackdropWash(heroHeight: heroHeight)
          .frame(height: heroHeight + 420)
      }
    }
    .coordinateSpace(name: "marcoDiscoverScroll")
    .ignoresSafeArea(.container, edges: .top)
  }

  // MARK: - Active Source Latest Catalog Grid (Transparent Canvas)

  private var activeSourceCatalogSection: some View {
    let isDark = colorScheme == .dark
    return VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .center, spacing: 12) {
        VStack(alignment: .leading, spacing: 3) {
          HStack(spacing: 8) {
            Text(store.activeSite.map { "\($0.name) · 最新片库" } ?? "最新片库")
              .font(.system(size: 22, weight: .bold))
              .tracking(-0.3)
              .foregroundStyle(.primary)

            if !store.homeVideos.isEmpty {
              Text("\(store.homeVideos.count) 部")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
                .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.7))
            }

            if store.isLoadingHome {
              ProgressView()
                .controlSize(.small)
            }
          }
          Text("来自当前激活片源的实时更新目录")
            .font(.system(size: 12.5))
            .foregroundStyle(.secondary.opacity(0.86))
        }

        Spacer()

        if !store.homeCategories.isEmpty {
          Button {
            store.selectedSection = .categories
          } label: {
            HStack(spacing: 4) {
              Text("查看全部")
                .font(.system(size: 12.5, weight: .semibold))
              Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.primary.opacity(0.88))
            .padding(.horizontal, 13)
            .padding(.vertical, 6.5)
            .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
            .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.8))
          }
          .buttonStyle(.plain)
        }
      }

      if !store.homeCategories.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 8) {
            ForEach(store.homeCategories.prefix(16)) { cat in
              MarcoQuickCategoryCapsule(title: cat.name) {
                store.selectedCategoryId = cat.id
                store.selectedSection = .categories
                Task { await store.loadCategory(categoryId: cat.id, reset: true) }
              }
            }
          }
          .padding(.vertical, 4)
        }
        .scrollClipDisabled()
      }

      if let err = store.homeError, store.homeVideos.isEmpty {
        HStack {
          Spacer()
          MarcoEmptyStateCard(
            symbol: "wifi.exclamationmark",
            title: "当前片源加载异常",
            message: err,
            actionTitle: "重试加载"
          ) {
            Task { await store.loadHome(forceRefresh: true) }
          }
          Spacer()
        }
        .padding(.vertical, 24)
      } else if store.isLoadingHome && store.homeVideos.isEmpty {
        HStack {
          Spacer()
          VStack(spacing: 12) {
            ProgressView()
            Text("正在同步片源首页内容…")
              .font(.subheadline)
              .foregroundStyle(.secondary)
          }
          .padding(.vertical, 48)
          Spacer()
        }
      } else if store.homeVideos.isEmpty {
        HStack {
          Spacer()
          MarcoEmptyStateCard(
            symbol: "film.stack",
            title: "该片源暂未返回首页推荐",
            message: "有些搜索专用源或网盘源不提供首页列表，可直接前往「搜索」或切换其他子仓线路。",
            actionTitle: "前往全局搜索"
          ) {
            store.selectedSection = .search
          }
          Spacer()
        }
        .padding(.vertical, 24)
      } else {
        LazyVGrid(
          columns: MarcoGridLayoutHelper.columns(for: store.settings.gridDensity),
          spacing: 24
        ) {
          ForEach(cachedIndexedHomeVideos) { entry in
            MarcoVideoCardView(store: store, video: entry.video)
          }
        }
        .padding(.vertical, 10)
      }
    }
  }
}

// MARK: - Reusable Active-Hover Pointer Tracker (Active-Only NSTrackingArea)

final class MarcoHeroPointerTrackingNSView: NSView {
  var isTrackingEnabled: Bool = true
  var onPointerMove: ((CGPoint) -> Void)?
  var onHoverChanged: ((Bool) -> Void)?
  private var trackingArea: NSTrackingArea?
  private var scrollStartObserver: NSObjectProtocol?
  private var scrollEndObserver: NSObjectProtocol?
  private var lastReported: CGPoint = .zero

  override var isFlipped: Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    // Transparent to clicks, drag gestures, and scroll wheel events.
    return nil
  }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let existing = trackingArea {
      removeTrackingArea(existing)
      trackingArea = nil
    }
    guard isTrackingEnabled else { return }
    let area = NSTrackingArea(
      rect: bounds,
      options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
      owner: self,
      userInfo: nil
    )
    addTrackingArea(area)
    trackingArea = area
  }

  private func removeScrollObservers() {
    if let observer = scrollStartObserver {
      NotificationCenter.default.removeObserver(observer)
      scrollStartObserver = nil
    }
    if let observer = scrollEndObserver {
      NotificationCenter.default.removeObserver(observer)
      scrollEndObserver = nil
    }
  }

  func resetPointerIfDisabled() {
    if !isTrackingEnabled {
      if let existing = trackingArea {
        removeTrackingArea(existing)
        trackingArea = nil
      }
      if lastReported != .zero {
        lastReported = .zero
        onPointerMove?(.zero)
      }
    } else if trackingArea == nil && window != nil {
      updateTrackingAreas()
    }
  }

  override func viewWillMove(toWindow newWindow: NSWindow?) {
    super.viewWillMove(toWindow: newWindow)
    if newWindow == nil {
      if let existing = trackingArea {
        removeTrackingArea(existing)
        trackingArea = nil
      }
      removeScrollObservers()
      onPointerMove = nil
      onHoverChanged = nil
      lastReported = .zero
    }
  }

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    removeScrollObservers()
    guard let win = window else { return }
    MarcoScrollActivityMonitor.shared.startIfNeeded()

    scrollStartObserver = NotificationCenter.default.addObserver(
      forName: .marcoLiveScrollDidStart,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      let reset: @MainActor () -> Void = {
        guard let self = self else { return }
        if self.lastReported != .zero {
          self.lastReported = .zero
          self.onPointerMove?(.zero)
        }
      }
      if Thread.isMainThread {
        MainActor.assumeIsolated { reset() }
      } else {
        Task { @MainActor in reset() }
      }
    }

    scrollEndObserver = NotificationCenter.default.addObserver(
      forName: .marcoLiveScrollDidEnd,
      object: nil,
      queue: nil
    ) { [weak self] _ in
      let wake: @MainActor () -> Void = {
        guard let self = self,
              self.isTrackingEnabled,
              let activeWin = self.window else { return }
        self.reportWindowPointIfInside(activeWin.mouseLocationOutsideOfEventStream, force: true)
      }
      if Thread.isMainThread {
        MainActor.assumeIsolated { wake() }
      } else {
        Task { @MainActor in wake() }
      }
    }

    win.acceptsMouseMovedEvents = true
    updateTrackingAreas()
  }

  override func mouseEntered(with event: NSEvent) {
    onHoverChanged?(true)
    guard isTrackingEnabled, !MarcoScrollActivityMonitor.shared.isScrolling else { return }
    reportWindowPoint(event.locationInWindow, force: true)
  }

  override func mouseMoved(with event: NSEvent) {
    guard isTrackingEnabled, !MarcoScrollActivityMonitor.shared.isScrolling else { return }
    reportWindowPoint(event.locationInWindow, force: false)
  }

  override func mouseExited(with event: NSEvent) {
    lastReported = .zero
    onPointerMove?(.zero)
    onHoverChanged?(false)
  }

  private func reportWindowPointIfInside(_ windowPoint: NSPoint, force: Bool) {
    let w = bounds.width
    let h = bounds.height
    guard w > 1, h > 1 else { return }
    let local = convert(windowPoint, from: nil)
    guard bounds.contains(local) else { return }
    reportLocalPoint(local, width: w, height: h, force: force)
  }

  private func reportWindowPoint(_ windowPoint: NSPoint, force: Bool) {
    let w = bounds.width
    let h = bounds.height
    guard w > 1, h > 1 else { return }
    let local = convert(windowPoint, from: nil)
    reportLocalPoint(local, width: w, height: h, force: force)
  }

  private func reportLocalPoint(_ local: NSPoint, width w: CGFloat, height h: CGFloat, force: Bool) {
    let nx = max(-1.0, min(1.0, (local.x / w) * 2.0 - 1.0))
    let ny = max(-1.0, min(1.0, (local.y / h) * 2.0 - 1.0))
    if !force && hypot(nx - lastReported.x, ny - lastReported.y) < 0.010 {
      return
    }
    let pt = CGPoint(x: nx, y: ny)
    lastReported = pt
    onPointerMove?(pt)
  }
}

@MainActor
struct MarcoHeroPointerTracker: NSViewRepresentable {
  var isEnabled: Bool = true
  let onPointerMove: (CGPoint) -> Void
  var onHoverChanged: ((Bool) -> Void)? = nil

  func makeNSView(context: Context) -> MarcoHeroPointerTrackingNSView {
    let view = MarcoHeroPointerTrackingNSView(frame: .zero)
    view.wantsLayer = false
    view.isTrackingEnabled = isEnabled
    view.onPointerMove = onPointerMove
    view.onHoverChanged = onHoverChanged
    return view
  }

  func updateNSView(_ nsView: MarcoHeroPointerTrackingNSView, context: Context) {
    nsView.isTrackingEnabled = isEnabled
    nsView.onPointerMove = onPointerMove
    nsView.onHoverChanged = onHoverChanged
    nsView.resetPointerIfDisabled()
  }
}

// MARK: - iPhone-Parity Transparent PNG ClearLogo & Cinema Depth Title View (0ms Archetype Title -> 220ms ClearLogo Cross-Dissolve)

@MainActor
struct MarcoClearLogoTitleView: View {
  enum TypographyArchetype {
    case serifDrama
    case geometricSciFiAction
  }

  private static let serifDramaKeywords: [String] = [
    "古装", "武侠", "历史", "剧情", "文艺", "爱情", "悬疑", "年代",
    "传记", "纪录", "仙侠", "宫廷", "民国", "战争", "经典", "家庭",
  ]

  private static let geometricSciFiActionKeywords: [String] = [
    "科幻", "动作", "奇幻", "动漫", "动画", "冒险", "犯罪", "惊悚", "英雄", "灾难",
  ]

  let title: String
  var year: String = ""
  var tag: String = ""
  var remarks: String = ""
  var descriptionText: String = ""
  let clearLogoPath: String
  let clearLogoUrl: String
  var clearLogoAspect: Double = 0
  var tmdbConfig: MarcoTmdbConfig = MarcoTmdbConfig()
  var isPrivate: Bool = false
  var pointerMagnitude: CGFloat = 0
  var maxLogoWidth: CGFloat = 460
  var maxLogoHeight: CGFloat = 108
  var allowTextSelection: Bool = false

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var logoEntry: MarcoClearLogoEntry?
  @State private var loadedIdentity: String

  private let identityKey: String

  init(
    title: String,
    year: String = "",
    tag: String = "",
    remarks: String = "",
    descriptionText: String = "",
    clearLogoPath: String,
    clearLogoUrl: String,
    clearLogoAspect: Double = 0,
    tmdbConfig: MarcoTmdbConfig = MarcoTmdbConfig(),
    isPrivate: Bool = false,
    pointerMagnitude: CGFloat = 0,
    maxLogoWidth: CGFloat = 460,
    maxLogoHeight: CGFloat = 108,
    allowTextSelection: Bool = false
  ) {
    self.title = title
    self.year = year
    self.tag = tag
    self.remarks = remarks
    self.descriptionText = descriptionText
    self.clearLogoPath = clearLogoPath
    self.clearLogoUrl = clearLogoUrl
    self.clearLogoAspect = clearLogoAspect
    self.tmdbConfig = tmdbConfig
    self.isPrivate = isPrivate
    self.pointerMagnitude = pointerMagnitude
    self.maxLogoWidth = maxLogoWidth
    self.maxLogoHeight = maxLogoHeight
    self.allowTextSelection = allowTextSelection

    let cleanTitle = MarcoClearLogoCache.cleanSeriesTitle(title).lowercased()
    let cleanYear = MarcoClearLogoCache.extractFourDigitYear(year)
    let tmdbFlag = (tmdbConfig.enabled && !tmdbConfig.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty) ? "1" : "0"
    let idKey = "\(cleanTitle)|\(cleanYear)|\(clearLogoPath)|\(clearLogoUrl)|\(tmdbFlag)|\(isPrivate ? "p" : "o")"
    self.identityKey = idKey
    let syncHit = MarcoClearLogoCache.shared.cachedEntrySync(
      diskPath: clearLogoPath,
      urlString: clearLogoUrl,
      title: title,
      year: year
    )
    _logoEntry = State(initialValue: syncHit)
    _loadedIdentity = State(initialValue: syncHit != nil ? idKey : "")
  }

  private var activeLogoEntry: MarcoClearLogoEntry? {
    if loadedIdentity == identityKey {
      return logoEntry
    }
    return MarcoClearLogoCache.shared.cachedEntrySync(
      diskPath: clearLogoPath,
      urlString: clearLogoUrl,
      title: title,
      year: year
    )
  }

  private var typographyArchetype: TypographyArchetype {
    let corpus = "\(tag) \(remarks) \(descriptionText)"
    guard !corpus.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      return .geometricSciFiAction
    }
    var serifHits = 0
    for kw in Self.serifDramaKeywords where corpus.contains(kw) { serifHits += 1 }
    var sciFiHits = 0
    for kw in Self.geometricSciFiActionKeywords where corpus.contains(kw) { sciFiHits += 1 }
    return serifHits > sciFiHits ? .serifDrama : .geometricSciFiAction
  }

  var body: some View {
    let hoverMag = min(1.0, max(0.0, pointerMagnitude))
    let shadowRadius: CGFloat = reduceMotion ? 14 : (14 + 14 * hoverMag)
    let shadowY: CGFloat = reduceMotion ? 5 : (5 + 11 * hoverMag)
    let displayTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名影片" : title
    let resolvedEntry = activeLogoEntry

    ZStack(alignment: .bottomLeading) {
      if let entry = resolvedEntry {
        let isDarkLogo = entry.averageLuminance < 0.34
        Image(nsImage: entry.image)
          .resizable()
          .interpolation(.high)
          .scaledToFit()
          .frame(maxWidth: maxLogoWidth, maxHeight: maxLogoHeight, alignment: .leading)
          .shadow(
            color: isDarkLogo ? Color.white.opacity(0.44) : Color.black.opacity(0.70),
            radius: isDarkLogo ? 14 : shadowRadius,
            x: 0,
            y: isDarkLogo ? 0 : shadowY
          )
          .shadow(
            color: Color.black.opacity(isDarkLogo ? 0.56 : 0.36),
            radius: isDarkLogo ? 4 : 3,
            x: 0,
            y: isDarkLogo ? 2 : 1.5
          )
          .transition(.opacity)
      } else {
        editorialTitleLabel(displayTitle, shadowRadius: shadowRadius, shadowY: shadowY)
          .transition(.opacity)
      }
    }
    .frame(minHeight: 62, alignment: .bottomLeading)
    .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: resolvedEntry != nil)
    .animation(reduceMotion ? nil : .interactiveSpring(response: 0.24, dampingFraction: 0.84), value: hoverMag)
    .task(id: identityKey) {
      await resolveClearLogoIfNeeded()
    }
  }

  @ViewBuilder
  private func editorialTitleLabel(_ text: String, shadowRadius: CGFloat, shadowY: CGFloat) -> some View {
    let isSerif = typographyArchetype == .serifDrama
    let displayFont: Font = isSerif
      ? .system(size: 46, weight: .bold, design: .serif)
      : .system(size: 48, weight: .heavy, design: .default)
    let trackingValue: CGFloat = isSerif ? 1.1 : -0.8
    let titleInk = LinearGradient(
      colors: isSerif
        ? [Color.white, Color(red: 0.98, green: 0.95, blue: 0.89)]
        : [Color.white, Color(white: 0.90)],
      startPoint: .top,
      endPoint: .bottom
    )

    if allowTextSelection {
      Text(text)
        .font(displayFont)
        .tracking(trackingValue)
        .foregroundStyle(titleInk)
        .lineLimit(2)
        .shadow(color: .black.opacity(0.72), radius: 3, x: 0, y: 1.5)
        .shadow(color: .black.opacity(0.62), radius: shadowRadius, x: 0, y: shadowY)
        .textSelection(.enabled)
    } else {
      Text(text)
        .font(displayFont)
        .tracking(trackingValue)
        .foregroundStyle(titleInk)
        .lineLimit(2)
        .shadow(color: .black.opacity(0.72), radius: 3, x: 0, y: 1.5)
        .shadow(color: .black.opacity(0.62), radius: shadowRadius, x: 0, y: shadowY)
    }
  }

  private func resolveClearLogoIfNeeded() async {
    let key = identityKey
    if let syncHit = MarcoClearLogoCache.shared.cachedEntrySync(
      diskPath: clearLogoPath,
      urlString: clearLogoUrl,
      title: title,
      year: year
    ) {
      if loadedIdentity != key || logoEntry?.sourceUrl != syncHit.sourceUrl {
        logoEntry = syncHit
        loadedIdentity = key
      }
      return
    }
    if loadedIdentity != key && logoEntry != nil {
      logoEntry = nil
    }
    let resolved = await MarcoClearLogoCache.shared.resolveLogo(
      title: title,
      year: year,
      diskPath: clearLogoPath,
      urlString: clearLogoUrl,
      tmdbConfig: tmdbConfig,
      isPrivate: isPrivate
    )
    guard !Task.isCancelled else { return }
    logoEntry = resolved
    loadedIdentity = key
  }
}

// MARK: - Full-Bleed y=0 Immersive Hero Stage (3-Plane 120Hz GPU Parallax & ClearLogo Showcase)

@MainActor
private struct MarcoImmersiveHeroStage: View {
  @ObservedObject var store: MarcoAppStore
  let entries: [MarcoHeroShowcaseEntry]
  let heroHeight: CGFloat

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var activeIndex: Int = 0
  @State private var isHoveringStage = false
  @State private var heroIsPortraitOnly = false
  @State private var playBtnHovered = false
  @State private var favBtnHovered = false
  @State private var searchBtnHovered = false
  @State private var heroScrollY: CGFloat = 0
  @State private var dragTranslationX: CGFloat = 0
  @State private var pointerNorm: CGPoint = .zero
  @State private var slideEntranceProgress: CGFloat = 1.0

  private let rotationTimer = Timer.publish(every: 7.5, on: .main, in: .common).autoconnect()

  private var safeIndex: Int {
    guard !entries.isEmpty else { return 0 }
    return min(max(0, activeIndex), entries.count - 1)
  }

  private var current: MarcoHeroShowcaseEntry {
    entries[safeIndex]
  }

  private var effectiveSiteKey: String {
    current.video.siteKey.isEmpty ? (store.activeSite?.key ?? "") : current.video.siteKey
  }

  private var isFavorited: Bool {
    store.favorites.contains { $0.videoId == current.video.id && $0.site == effectiveSiteKey }
  }

  private var metadataTokens: [String] {
    var out: [String] = []
    if !current.video.year.isEmpty { out.append(current.video.year) }
    if !current.video.area.isEmpty { out.append(current.video.area) }
    if !current.video.tag.isEmpty { out.append(current.video.tag) }
    if !current.video.remarks.isEmpty && !current.video.remarks.hasPrefix("豆瓣") {
      out.append(current.video.remarks)
    }
    return Array(out.prefix(4))
  }

  private var synopsisLine: String {
    let desc = current.video.description.trimmingCharacters(in: .whitespacesAndNewlines)
    if !desc.isEmpty { return desc }
    let cast = current.video.actor.trimmingCharacters(in: .whitespacesAndNewlines)
    if !cast.isEmpty { return "主演：\(cast)" }
    return "高清流媒体与 4K 网盘原盘智能聚合播放，支持硬件解码与实时弹幕。"
  }

  private var heroBottomSoftMask: some View {
    LinearGradient(
      stops: [
        .init(color: .black, location: 0.0),
        .init(color: .black, location: 0.62),
        .init(color: .black.opacity(0.78), location: 0.76),
        .init(color: .black.opacity(0.36), location: 0.88),
        .init(color: .black.opacity(0.10), location: 0.95),
        .init(color: .clear, location: 1.0),
      ],
      startPoint: .top,
      endPoint: .bottom
    )
  }

  private var heroSideSoftMask: some View {
    LinearGradient(
      stops: [
        .init(color: .black.opacity(0.86), location: 0.0),
        .init(color: .black, location: 0.045),
        .init(color: .black, location: 0.955),
        .init(color: .black.opacity(0.86), location: 1.0),
      ],
      startPoint: .leading,
      endPoint: .trailing
    )
  }

  private var heroLegibilityScrims: some View {
    ZStack(alignment: .top) {
      // Subtle top bar legibility gradient covering traffic-light/notch zone and lowered top bar
      VStack(spacing: 0) {
        LinearGradient(
          colors: [
            Color.black.opacity(0.28),
            Color.black.opacity(0.10),
            Color.clear,
          ],
          startPoint: .top,
          endPoint: .bottom
        )
        .frame(height: 148)
        Spacer(minLength: 0)
      }

      // Gentle transparent cinema legibility scrim on leading side — smoothly masked to clear at bottom
      LinearGradient(
        stops: [
          .init(color: Color.black.opacity(0.76), location: 0.0),
          .init(color: Color.black.opacity(0.46), location: 0.34),
          .init(color: Color.black.opacity(0.14), location: 0.62),
          .init(color: Color.clear, location: 1.0),
        ],
        startPoint: .leading,
        endPoint: .trailing
      )
      .mask(
        LinearGradient(
          stops: [
            .init(color: .black.opacity(0.55), location: 0.0),
            .init(color: .black, location: 0.24),
            .init(color: .black, location: 0.72),
            .init(color: .black.opacity(0.42), location: 0.88),
            .init(color: .clear, location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      )
    }
    .allowsHitTesting(false)
  }

  var body: some View {
    let activeScrollY: CGFloat = reduceMotion ? 0 : heroScrollY
    let positiveScrollY: CGFloat = max(0, activeScrollY)
    let pullDownStretch: CGFloat = activeScrollY < 0
      ? min(1.22, 1.08 + (-activeScrollY / 260.0) * 0.14)
      : 1.08
    let backdropScale: CGFloat = reduceMotion ? 1.0 : max(1.08, pullDownStretch)
    let relOffsetX: CGFloat = reduceMotion ? 0 : dragTranslationX
    let activePointer: CGPoint = reduceMotion ? .zero : pointerNorm
    let pointerMag: CGFloat = reduceMotion ? 0 : min(1.0, hypot(activePointer.x, activePointer.y))
    let swipeFocus: CGFloat = max(0, 1.0 - min(1.0, abs(relOffsetX) / 280.0))
    let focusProgress: CGFloat = reduceMotion ? 1.0 : min(1.0, max(0.0, slideEntranceProgress * swipeFocus))
    let centerScale: CGFloat = reduceMotion ? 1.0 : (0.90 + 0.10 * focusProgress)
    let centerFloatY: CGFloat = reduceMotion ? 0 : ((1.0 - focusProgress) * 14.0)

    let plane0OffsetX: CGFloat = reduceMotion ? 0 : (relOffsetX * 0.36 - activePointer.x * 6)
    let plane0OffsetY: CGFloat = reduceMotion ? 0 : ((positiveScrollY * 0.34) - activePointer.y * 6)
    let plane1OffsetX: CGFloat = reduceMotion ? 0 : (-relOffsetX * 0.18)
    let plane1OffsetY: CGFloat = reduceMotion ? 0 : (-(positiveScrollY * 0.14))
    let plane2OffsetX: CGFloat = reduceMotion ? 0 : (-relOffsetX * 0.42 + activePointer.x * 12)
    let plane2OffsetY: CGFloat = reduceMotion ? 0 : (-(positiveScrollY * 0.28) + centerFloatY + activePointer.y * 12)

    ZStack(alignment: .bottomLeading) {
      // Plane 0: Clean Textless 16:9 w1280 Backdrop (scale 1.08 -> 1.22, +0.36x/-6pt, +0.34y/-6pt, feathered soft mask)
      MarcoPosterImageView(
        urlString: current.video.preferredHeroCleanBackdropUrl,
        headers: current.video.cleanBackdrop.isEmpty && current.video.backdrop.isEmpty ? current.video.posterHeaders : [:],
        title: current.video.title,
        year: current.video.year,
        videoId: current.video.id,
        siteKey: current.video.siteKey,
        preferHd: true,
        isLandscape: true,
        cornerRadius: 0,
        alignment: MarcoHeroSubjectVerticalAlignment.framing,
        smartHeroFraming: true,
        onDominantColor: { detected in
          if store.selectedSection == .discover && store.presentedDetailTarget == nil {
            MarcoAmbientBackdropStore.shared.updateColor(detected)
          }
        },
        onImageAspectKnown: { isPortrait in
          heroIsPortraitOnly = isPortrait
        },
        decodeTier: .hero
      )
      .id(current.id)
      .frame(maxWidth: .infinity)
      .frame(height: heroHeight)
      .scaleEffect(backdropScale)
      .offset(x: plane0OffsetX, y: plane0OffsetY)
      .clipped()
      .mask(heroBottomSoftMask)
      .mask(heroSideSoftMask)
      .animation(reduceMotion ? nil : .easeInOut(duration: 0.44), value: current.id)

      heroLegibilityScrims

      // Plane 1 (Mid-Ground) & Plane 2 (Transparent PNG ClearLogo Foreground)
      HStack(alignment: .bottom, spacing: 28) {
        editorialLockupColumn(
          plane1OffsetX: plane1OffsetX,
          plane1OffsetY: plane1OffsetY,
          plane2OffsetX: plane2OffsetX,
          plane2OffsetY: plane2OffsetY,
          centerScale: centerScale,
          pointerMagnitude: pointerMag
        )
        Spacer(minLength: 20)
        trailingShowcaseColumn
          .offset(x: plane1OffsetX, y: plane1OffsetY)
      }
      .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
      .padding(.top, 132)
      .padding(.bottom, 54)
    }
    .frame(maxWidth: .infinity)
    .frame(height: heroHeight)
    .background {
      GeometryReader { geo in
        let minY = geo.frame(in: .named("marcoDiscoverScroll")).minY
        let clampedScrollY = min(max(-minY, -220), heroHeight + 80)
        let quantized = (clampedScrollY * 2).rounded() / 2
        Color.clear
          .onAppear {
            if !reduceMotion && heroScrollY != quantized {
              heroScrollY = quantized
            }
          }
          .onChange(of: quantized) { _, next in
            if !reduceMotion && heroScrollY != next {
              heroScrollY = next
            }
          }
      }
      .allowsHitTesting(false)
    }
    .animation(reduceMotion ? nil : .interactiveSpring(response: 0.22, dampingFraction: 0.84), value: pointerNorm)
    .overlay {
      MarcoHeroPointerTracker(
        isEnabled: !reduceMotion,
        onPointerMove: { pt in
          pointerNorm = pt
        },
        onHoverChanged: { hovered in
          isHoveringStage = hovered
        }
      )
    }
    .simultaneousGesture(
      DragGesture(minimumDistance: 18)
        .onChanged { value in
          guard entries.count > 1,
                abs(value.translation.width) > abs(value.translation.height) * 1.25 else {
            return
          }
          dragTranslationX = max(-260, min(260, value.translation.width * 0.85))
        }
        .onEnded { value in
          let dx = value.translation.width
          let isHorizontal = abs(dx) > abs(value.translation.height) * 1.15
          if entries.count > 1 && isHorizontal && abs(dx) > 68 {
            withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82)) {
              if dx < 0 {
                activeIndex = (safeIndex + 1) % entries.count
              } else {
                activeIndex = (safeIndex - 1 + entries.count) % entries.count
              }
              dragTranslationX = 0
            }
          } else {
            withAnimation(reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.84)) {
              dragTranslationX = 0
            }
          }
        }
    )
    .onAppear {
      focusHeroAmbient()
      prefetchNeighborsForActiveSlide()
    }
    .onChange(of: current.id) { _, _ in
      focusHeroAmbient()
      triggerSlideEntrance()
    }
    .onChange(of: activeIndex) { _, _ in
      prefetchNeighborsForActiveSlide()
    }
    .onChange(of: current.video.backdrop) { _, _ in
      focusHeroAmbient()
    }
    .onChange(of: current.video.cleanBackdrop) { _, _ in
      focusHeroAmbient()
    }
    .onChange(of: store.selectedSection) { _, next in
      if next == .discover && store.presentedDetailTarget == nil {
        focusHeroAmbient()
      }
    }
    .onReceive(rotationTimer) { _ in
      guard entries.count > 1,
            !isHoveringStage,
            abs(dragTranslationX) < 1,
            store.selectedSection == .discover,
            store.presentedDetailTarget == nil,
            store.activePlaybackRequest == nil else {
        return
      }
      withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
        activeIndex = (safeIndex + 1) % entries.count
      }
    }
    .onChange(of: entries.first?.id) { _, _ in
      if activeIndex >= entries.count {
        activeIndex = 0
      }
      focusHeroAmbient()
      prefetchNeighborsForActiveSlide()
    }
  }

  private func triggerSlideEntrance() {
    guard !reduceMotion else {
      slideEntranceProgress = 1.0
      return
    }
    slideEntranceProgress = 0.0
    withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) {
      slideEntranceProgress = 1.0
    }
  }

  private func prefetchNeighborsForActiveSlide() {
    guard !entries.isEmpty else { return }
    store.prefetchHeroArtwork(videos: entries.map(\.video), activeIndex: safeIndex)
  }

  private func focusHeroAmbient() {
    guard store.selectedSection == .discover && store.presentedDetailTarget == nil else { return }
    MarcoAmbientBackdropStore.shared.focusPoster(
      siteKey: current.video.siteKey,
      videoId: current.video.id,
      title: current.video.title,
      rawUrl: current.video.preferredHeroCleanBackdropUrl
    )
  }

  private func editorialLockupColumn(
    plane1OffsetX: CGFloat,
    plane1OffsetY: CGFloat,
    plane2OffsetX: CGFloat,
    plane2OffsetY: CGFloat,
    centerScale: CGFloat,
    pointerMagnitude: CGFloat
  ) -> some View {
    VStack(alignment: .leading, spacing: 13) {
      heroBadgesRow
        .offset(x: plane1OffsetX, y: plane1OffsetY)

      // Plane 2: Transparent PNG ClearLogo Foreground Layer (0ms archetype typography -> 220ms ClearLogo cross-dissolve)
      MarcoClearLogoTitleView(
        title: current.video.title,
        year: current.video.year,
        tag: current.video.tag,
        remarks: current.video.remarks,
        descriptionText: current.video.description,
        clearLogoPath: current.video.clearLogoPath,
        clearLogoUrl: current.video.clearLogoUrl,
        clearLogoAspect: current.video.clearLogoAspect,
        tmdbConfig: store.tmdbConfig,
        isPrivate: store.privacyStatus.unlocked || (store.sites.first(where: { $0.key == effectiveSiteKey })?.isPrivate ?? false),
        pointerMagnitude: pointerMagnitude
      )
      .scaleEffect(centerScale, anchor: .leading)
      .offset(x: plane2OffsetX, y: plane2OffsetY)

      // Plane 1: Metadata / Synopsis / Action Buttons Mid-Ground
      VStack(alignment: .leading, spacing: 13) {
        if !metadataTokens.isEmpty {
          HStack(spacing: 7) {
            ForEach(Array(metadataTokens.enumerated()), id: \.offset) { idx, token in
              if idx > 0 {
                Text("·")
                  .font(.system(size: 13, weight: .bold))
                  .foregroundStyle(Color.white.opacity(0.46))
              }
              Text(token)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.90))
            }
          }
        }

        Text(synopsisLine)
          .font(.system(size: 14, weight: .regular))
          .lineSpacing(4)
          .foregroundStyle(Color.white.opacity(0.80))
          .lineLimit(2)
          .frame(maxWidth: 560, alignment: .leading)

        heroActionButtonsRow
          .padding(.top, 6)
      }
      .offset(x: plane1OffsetX, y: plane1OffsetY)
    }
  }

  private var heroBadgesRow: some View {
    HStack(spacing: 8) {
      HStack(spacing: 5) {
        Image(systemName: "sparkles")
          .font(.system(size: 10, weight: .bold))
        Text(current.badgeLabel.uppercased())
          .font(.system(size: 11, weight: .bold))
          .tracking(0.5)
      }
      .foregroundStyle(Color.cyan.opacity(0.96))
      .padding(.horizontal, 10.5)
      .padding(.vertical, 4.5)
      .background(Color.cyan.opacity(0.18), in: Capsule())
      .overlay(Capsule().strokeBorder(Color.cyan.opacity(0.38), lineWidth: 0.8))

      if let db = current.video.doubanScore, db > 0 {
        HStack(spacing: 4) {
          Image(systemName: "star.fill")
            .font(.system(size: 9.5, weight: .bold))
          Text("豆瓣 \(String(format: "%.1f", db))")
            .font(.system(size: 11, weight: .bold, design: .rounded))
        }
        .foregroundStyle(Color(red: 1.0, green: 0.85, blue: 0.34))
        .padding(.horizontal, 10)
        .padding(.vertical, 4.5)
        .background(Color.black.opacity(0.48), in: Capsule())
        .overlay(Capsule().strokeBorder(Color(red: 1.0, green: 0.85, blue: 0.34).opacity(0.38), lineWidth: 0.8))
      }

      if let rt = current.video.rtScore, rt > 0 {
        Text("新鲜度 \(rt)%")
          .font(.system(size: 11, weight: .bold, design: .rounded))
          .foregroundStyle(Color(red: 1.0, green: 0.56, blue: 0.48))
          .padding(.horizontal, 10)
          .padding(.vertical, 4.5)
          .background(Color.black.opacity(0.48), in: Capsule())
          .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
      }
    }
  }

  private var heroActionButtonsRow: some View {
    HStack(spacing: 11) {
      Button {
        store.openDetail(video: current.video, resolveCurated: current.resolveCurated)
      } label: {
        HStack(spacing: 8) {
          Image(systemName: "play.fill")
            .font(.system(size: 13, weight: .bold))
          Text("立即播放")
            .font(.system(size: 14.5, weight: .bold))
        }
        .foregroundStyle(.black)
        .padding(.horizontal, 28)
        .frame(height: 44)
        .background(Color.white, in: Capsule())
        .shadow(color: .white.opacity(playBtnHovered ? 0.34 : 0.16), radius: playBtnHovered ? 16 : 8, y: 4)
        .scaleEffect(playBtnHovered ? 1.04 : 1.0)
      }
      .buttonStyle(.plain)
      .onHover { playBtnHovered = $0 }
      .animation(.spring(response: 0.24, dampingFraction: 0.76), value: playBtnHovered)

      if !effectiveSiteKey.isEmpty && !current.resolveCurated {
        Button {
          Task { await store.toggleFavorite(siteKey: effectiveSiteKey, video: current.video) }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: isFavorited ? "star.fill" : "star")
              .font(.system(size: 12.5, weight: .semibold))
              .foregroundStyle(isFavorited ? Color.yellow : Color.white.opacity(0.88))
            Text(isFavorited ? "已收藏" : "收藏")
              .font(.system(size: 13.5, weight: .semibold))
              .foregroundStyle(.white.opacity(0.90))
          }
          .padding(.horizontal, 18)
          .frame(height: 44)
          .background(Color.white.opacity(favBtnHovered ? 0.16 : 0.10), in: Capsule())
          .background(.ultraThinMaterial, in: Capsule())
          .overlay(
            Capsule()
              .strokeBorder(Color.white.opacity(favBtnHovered ? 0.34 : 0.16), lineWidth: 0.85)
          )
          .scaleEffect(favBtnHovered ? 1.03 : 1.0)
        }
        .buttonStyle(.plain)
        .onHover { favBtnHovered = $0 }
        .animation(.spring(response: 0.24, dampingFraction: 0.76), value: favBtnHovered)
      }

      Button {
        store.presentedDetailTarget = nil
        store.selectedSection = .search
        Task { await store.startGlobalSearch(current.video.title) }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "magnifyingglass")
            .font(.system(size: 12.5, weight: .semibold))
          Text("全网搜源")
            .font(.system(size: 13, weight: .semibold))
        }
        .foregroundStyle(.white.opacity(0.86))
        .padding(.horizontal, 16)
        .frame(height: 44)
        .background(Color.white.opacity(searchBtnHovered ? 0.16 : 0.09), in: Capsule())
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
          Capsule()
            .strokeBorder(Color.white.opacity(searchBtnHovered ? 0.34 : 0.15), lineWidth: 0.85)
        )
        .scaleEffect(searchBtnHovered ? 1.03 : 1.0)
      }
      .buttonStyle(.plain)
      .onHover { searchBtnHovered = $0 }
      .animation(.spring(response: 0.24, dampingFraction: 0.76), value: searchBtnHovered)
    }
  }

  private var trailingShowcaseColumn: some View {
    VStack(alignment: .trailing, spacing: 14) {
      if heroIsPortraitOnly {
        MarcoPosterImageView(
          urlString: current.video.poster,
          headers: current.video.posterHeaders,
          title: current.video.title,
          year: current.video.year,
          videoId: current.video.id,
          siteKey: current.video.siteKey,
          preferHd: true,
          cornerRadius: 16,
          decodeTier: .card
        )
        .frame(width: 178, height: 256)
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.white.opacity(0.34), lineWidth: 1.0)
        )
        .shadow(color: .black.opacity(0.55), radius: 24, y: 12)
      }

      if entries.count > 1 {
        showcaseCarouselStrip
      }
    }
  }

  private var showcaseCarouselStrip: some View {
    HStack(spacing: 8) {
      ForEach(Array(entries.enumerated()), id: \.element.id) { idx, entry in
        let isSelected = idx == safeIndex
        Button {
          withAnimation(reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
            activeIndex = idx
          }
        } label: {
          VStack(alignment: .leading, spacing: 0) {
            Spacer()
            Text(entry.video.title)
              .font(.system(size: 10.5, weight: .semibold))
              .foregroundStyle(.white)
              .lineLimit(1)
              .padding(.horizontal, 7)
              .padding(.vertical, 5)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(
                LinearGradient(
                  colors: [.clear, .black.opacity(0.82)],
                  startPoint: .top,
                  endPoint: .bottom
                )
              )
          }
          .frame(width: isSelected ? 114 : 76, height: isSelected ? 66 : 50)
          .background {
            MarcoPosterImageView(
              urlString: entry.video.preferredHeroCleanBackdropUrl,
              headers: entry.video.cleanBackdrop.isEmpty && entry.video.backdrop.isEmpty ? entry.video.posterHeaders : [:],
              title: entry.video.title,
              year: entry.video.year,
              videoId: entry.video.id,
              siteKey: entry.video.siteKey,
              isLandscape: !entry.video.cleanBackdrop.isEmpty || !entry.video.backdrop.isEmpty,
              cornerRadius: 10,
              decodeTier: .card
            )
          }
          .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(
                Color.white.opacity(isSelected ? 0.84 : 0.22),
                lineWidth: isSelected ? 1.5 : 0.8
              )
          )
          .opacity(isSelected ? 1.0 : 0.70)
          .shadow(color: .black.opacity(isSelected ? 0.45 : 0.20), radius: isSelected ? 12 : 5, y: 4)
        }
        .buttonStyle(.plain)
      }
    }
  }
}

// MARK: - Rex / Apple TV+ Editorial Collection Portals Section

@MainActor
private struct MarcoCollectionPortalsSection: View {
  let collections: [MarcoEditorialCollection]
  var viewportWidth: CGFloat = 1440
  let onSelectCollection: (MarcoEditorialCollection) -> Void

  @Environment(\.colorScheme) private var colorScheme

  private var gridColumns: [GridItem] {
    let count = viewportWidth >= 1280 ? 4 : 2
    return Array(repeating: GridItem(.flexible(), spacing: 16), count: count)
  }

  var body: some View {
    let isDark = colorScheme == .dark
    VStack(alignment: .leading, spacing: 14) {
      HStack(alignment: .center, spacing: 10) {
        HStack(spacing: 8) {
          Image(systemName: "square.stack.3d.up.fill")
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(
              LinearGradient(
                colors: [Color.cyan, Color(red: 0.56, green: 0.46, blue: 0.98)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
              )
            )
          Text("专题合集")
            .font(.system(size: 22, weight: .bold))
            .tracking(-0.3)
            .foregroundStyle(.primary)
        }

        Text("精选影单策展 · 点击进入沉浸片单")
          .font(.system(size: 12.5))
          .foregroundStyle(.secondary.opacity(0.86))
          .lineLimit(1)

        Spacer()

        Text("\(collections.count) 个专题")
          .font(.system(size: 11, weight: .semibold, design: .rounded))
          .foregroundStyle(.secondary)
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
          .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.75))
      }
      .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)

      if collections.count >= 3 {
        LazyVGrid(columns: gridColumns, spacing: 16) {
          ForEach(collections) { collection in
            MarcoCollectionPortalCard(collection: collection) {
              onSelectCollection(collection)
            }
          }
        }
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
        .padding(.vertical, 6)
      } else {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 18) {
            ForEach(collections) { collection in
              MarcoCollectionPortalCard(collection: collection) {
                onSelectCollection(collection)
              }
              .frame(width: 344)
            }
          }
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.vertical, 10)
        }
        .scrollClipDisabled()
      }
    }
  }
}

@MainActor
private struct MarcoCollectionFannedPosters: View {
  let videos: [MarcoVideo]
  let isHovered: Bool
  var compact: Bool = false
  var onLeadDominantColor: ((Color) -> Void)? = nil

  private var sideWidth: CGFloat { compact ? 58 : 72 }
  private var sideHeight: CGFloat { compact ? 86 : 106 }
  private var leadWidth: CGFloat { compact ? 68 : 84 }
  private var leadHeight: CGFloat { compact ? 102 : 124 }
  private var frameWidth: CGFloat { compact ? 108 : 132 }
  private var frameHeight: CGFloat { compact ? 132 : 152 }
  private var sideOffsetRest: CGFloat { compact ? 19 : 24 }
  private var sideOffsetHover: CGFloat { compact ? 24 : 30 }

  var body: some View {
    ZStack {
      if videos.count > 1 {
        let leftVideo = videos[1]
        MarcoPosterImageView(
          urlString: leftVideo.poster,
          headers: leftVideo.posterHeaders,
          title: leftVideo.title,
          year: leftVideo.year,
          videoId: leftVideo.id,
          siteKey: leftVideo.siteKey,
          cornerRadius: compact ? 9 : 10,
          decodeTier: .card
        )
        .frame(width: sideWidth, height: sideHeight)
        .overlay(
          RoundedRectangle(cornerRadius: compact ? 9 : 10, style: .continuous)
            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
        )
        .rotationEffect(.degrees(isHovered ? -12.0 : -9.0))
        .offset(x: isHovered ? -sideOffsetHover : -sideOffsetRest, y: compact ? 8 : 10)
        .opacity(0.92)
        .zIndex(1)
      }

      if videos.count > 2 {
        let rightVideo = videos[2]
        MarcoPosterImageView(
          urlString: rightVideo.poster,
          headers: rightVideo.posterHeaders,
          title: rightVideo.title,
          year: rightVideo.year,
          videoId: rightVideo.id,
          siteKey: rightVideo.siteKey,
          cornerRadius: compact ? 9 : 10,
          decodeTier: .card
        )
        .frame(width: sideWidth, height: sideHeight)
        .overlay(
          RoundedRectangle(cornerRadius: compact ? 9 : 10, style: .continuous)
            .strokeBorder(Color.white.opacity(0.24), lineWidth: 0.8)
        )
        .rotationEffect(.degrees(isHovered ? 11.0 : 8.0))
        .offset(x: isHovered ? sideOffsetHover : sideOffsetRest, y: compact ? 10 : 12)
        .opacity(0.92)
        .zIndex(2)
      }

      if let lead = videos.first {
        MarcoPosterImageView(
          urlString: lead.poster,
          headers: lead.posterHeaders,
          title: lead.title,
          year: lead.year,
          videoId: lead.id,
          siteKey: lead.siteKey,
          cornerRadius: compact ? 10 : 12,
          onDominantColor: onLeadDominantColor,
          decodeTier: .card
        )
        .frame(width: leadWidth, height: leadHeight)
        .overlay(
          RoundedRectangle(cornerRadius: compact ? 10 : 12, style: .continuous)
            .strokeBorder(Color.white.opacity(isHovered ? 0.56 : 0.34), lineWidth: 1.0)
        )
        .shadow(color: .black.opacity(isHovered ? 0.42 : 0.0), radius: isHovered ? 12 : 0, y: 6)
        .offset(y: isHovered ? -4 : 0)
        .zIndex(3)
      }
    }
    .frame(width: frameWidth, height: frameHeight)
    .animation(.spring(response: 0.34, dampingFraction: 0.78), value: isHovered)
  }
}

@MainActor
private struct MarcoCollectionPortalCard: View {
  let collection: MarcoEditorialCollection
  let onSelect: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false
  @State private var portalAccent: Color?

  init(collection: MarcoEditorialCollection, onSelect: @escaping () -> Void) {
    self.collection = collection
    self.onSelect = onSelect
    if let lead = collection.videos.first,
       let cached = MarcoPosterImageCache.shared.cachedDominantColor(
         siteKey: lead.siteKey,
         videoId: lead.id,
         title: lead.title,
         rawUrl: lead.poster
       ) {
      _portalAccent = State(initialValue: Color(nsColor: cached))
    } else {
      _portalAccent = State(initialValue: nil)
    }
  }

  private var leadVideo: MarcoVideo? {
    collection.videos.first
  }

  private var fallbackAccent: Color {
    let palette: [Color] = [
      Color(red: 0.22, green: 0.48, blue: 0.88),
      Color(red: 0.56, green: 0.30, blue: 0.86),
      Color(red: 0.14, green: 0.58, blue: 0.68),
      Color(red: 0.78, green: 0.38, blue: 0.28),
      Color(red: 0.24, green: 0.60, blue: 0.44),
      Color(red: 0.72, green: 0.48, blue: 0.18),
      Color(red: 0.76, green: 0.28, blue: 0.54),
      Color(red: 0.30, green: 0.44, blue: 0.84),
    ]
    let idx = abs(collection.id.hashValue) % palette.count
    return palette[idx]
  }

  private var resolvedAccent: Color {
    portalAccent ?? fallbackAccent
  }

  var body: some View {
    let isDark = colorScheme == .dark

    HStack(spacing: 10) {
      VStack(alignment: .leading, spacing: 7) {
        HStack(spacing: 5) {
          Image(systemName: collection.symbolName)
            .font(.system(size: 9.5, weight: .bold))
          Text(collection.badgeText)
            .font(.system(size: 10, weight: .bold))
            .lineLimit(1)
        }
        .foregroundStyle(isDark ? Color.white.opacity(0.92) : resolvedAccent)
        .padding(.horizontal, 8.5)
        .padding(.vertical, 3.5)
        .background(
          resolvedAccent.opacity(isDark ? 0.30 : 0.15),
          in: Capsule()
        )
        .overlay(
          Capsule()
            .strokeBorder(resolvedAccent.opacity(isDark ? 0.46 : 0.30), lineWidth: 0.75)
        )

        Text(collection.title)
          .font(.system(size: 16.5, weight: .bold))
          .foregroundStyle(.primary)
          .lineLimit(2)
          .fixedSize(horizontal: false, vertical: true)

        Text(collection.subtitle)
          .font(.system(size: 11.5))
          .foregroundStyle(.secondary)
          .lineLimit(2)
          .lineSpacing(1.5)

        Spacer(minLength: 4)

        HStack(spacing: 4) {
          Image(systemName: "film.stack")
            .font(.system(size: 9.5, weight: .semibold))
          Text("共 \(collection.videos.count) 部")
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
          Text("·")
            .opacity(0.55)
          Text("浏览")
            .font(.system(size: 10.5, weight: .semibold))
          Image(systemName: "arrow.right")
            .font(.system(size: 9, weight: .bold))
            .offset(x: isHovered ? 2.5 : 0)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.82)
        .foregroundStyle(isDark ? Color.white.opacity(0.92) : Color.primary)
        .padding(.horizontal, 9.5)
        .padding(.vertical, 5)
        .background(marcoDiscoverGlassFill(isDark: isDark, hovered: isHovered), in: Capsule())
        .overlay(
          Capsule()
            .strokeBorder(marcoDiscoverGlassBorder(isDark: isDark, hovered: isHovered), lineWidth: 0.8)
        )
      }
      .frame(maxWidth: .infinity, alignment: .leading)

      MarcoCollectionFannedPosters(
        videos: Array(collection.videos.prefix(3)),
        isHovered: isHovered,
        compact: true
      )
    }
    .padding(.horizontal, 15)
    .padding(.vertical, 14)
    .frame(height: 176)
    .background {
      portalGlassBackdrop(isDark: isDark)
    }
    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .overlay(
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .strokeBorder(marcoDiscoverGlassBorder(isDark: isDark, hovered: isHovered), lineWidth: 0.85)
    )
    .marcoSpatialHoverCard(
      cornerRadius: 18,
      maxTilt: 6.0,
      liftScale: 1.04,
      liftY: -5,
      glowColor: resolvedAccent
    ) { hovering in
      withAnimation(.spring(response: 0.28, dampingFraction: 0.78)) {
        isHovered = hovering
      }
      if hovering, let lead = leadVideo {
        if portalAccent == nil,
           let cached = MarcoPosterImageCache.shared.cachedDominantColor(
             siteKey: lead.siteKey,
             videoId: lead.id,
             title: lead.title,
             rawUrl: lead.poster
           ) {
          portalAccent = Color(nsColor: cached)
        }
        MarcoAmbientBackdropStore.shared.focusPoster(
          siteKey: lead.siteKey,
          videoId: lead.id,
          title: lead.title,
          rawUrl: lead.poster
        )
      }
    }
    .zIndex(isHovered ? 30 : 0)
    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    .onTapGesture {
      onSelect()
    }
  }

  private func portalGlassBackdrop(isDark: Bool) -> some View {
    ZStack {
      RoundedRectangle(cornerRadius: 18, style: .continuous)
        .fill(marcoDiscoverGlassFill(isDark: isDark, hovered: isHovered))

      LinearGradient(
        colors: [
          resolvedAccent.opacity(isDark ? 0.30 : 0.16),
          resolvedAccent.opacity(isDark ? 0.12 : 0.06),
          resolvedAccent.opacity(isDark ? 0.22 : 0.12),
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      MarcoSafeRadialGradient(
        colors: [
          resolvedAccent.opacity(isDark ? 0.36 : 0.20),
          Color.clear,
        ],
        center: UnitPoint(x: 0.82, y: 0.50),
        startRadius: 10,
        endRadius: 168
      )
    }
  }
}

// MARK: - Immersive Collection Detail Sheet

@MainActor
private struct MarcoCollectionDetailSheet: View {
  @ObservedObject var store: MarcoAppStore
  let collection: MarcoEditorialCollection

  @Environment(\.dismiss) private var dismiss
  @Environment(\.colorScheme) private var colorScheme
  @State private var headerAccent: Color = Color(red: 0.22, green: 0.44, blue: 0.78)

  private var leadVideo: MarcoVideo? {
    collection.videos.first
  }

  var body: some View {
    let isDark = colorScheme == .dark

    ZStack(alignment: .topTrailing) {
      sheetAmbientCanvas(isDark: isDark)

      ScrollView(.vertical, showsIndicators: false) {
        VStack(alignment: .leading, spacing: 24) {
          sheetImmersiveHeader

          let indexedCollectionVideos = marcoDiscoverIndexedVideos(collection.videos, prefix: "col:\(collection.id)")
          LazyVGrid(
            columns: MarcoGridLayoutHelper.columns(for: store.settings.gridDensity),
            spacing: 22
          ) {
            ForEach(indexedCollectionVideos) { entry in
              MarcoVideoCardView(
                store: store,
                video: entry.video,
                resolveCurated: collection.resolveCurated
              )
            }
          }
          .padding(.horizontal, 28)
          .padding(.bottom, 34)
        }
      }

      Button {
        dismiss()
      } label: {
        Image(systemName: "xmark")
          .font(.system(size: 12, weight: .bold))
          .foregroundStyle(.white)
          .frame(width: 32, height: 32)
          .background(.ultraThinMaterial, in: Circle())
          .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.9))
          .shadow(color: .black.opacity(0.32), radius: 8, y: 3)
      }
      .buttonStyle(.plain)
      .keyboardShortcut(.cancelAction)
      .padding(18)
      .help("关闭专题 (Esc)")
    }
    .frame(minWidth: 880, idealWidth: 980, maxWidth: 1120, minHeight: 620, idealHeight: 720, maxHeight: 820)
    .onAppear {
      if let lead = leadVideo {
        if let cached = MarcoPosterImageCache.shared.cachedDominantColor(
          siteKey: lead.siteKey,
          videoId: lead.id,
          title: lead.title,
          rawUrl: lead.poster
        ) {
          headerAccent = Color(nsColor: cached)
        }
        MarcoAmbientBackdropStore.shared.focusPoster(
          siteKey: lead.siteKey,
          videoId: lead.id,
          title: lead.title,
          rawUrl: lead.poster
        )
      }
    }
    .onChange(of: store.presentedDetailTarget) { _, next in
      if next != nil {
        dismiss()
      }
    }
    .onChange(of: store.selectedSection) { _, next in
      if next != .discover {
        dismiss()
      }
    }
  }

  private func sheetAmbientCanvas(isDark: Bool) -> some View {
    ZStack {
      LinearGradient(
        colors: isDark
          ? [Color(red: 0.036, green: 0.042, blue: 0.062), Color(red: 0.028, green: 0.032, blue: 0.048)]
          : [Color(red: 0.955, green: 0.962, blue: 0.980), Color(red: 0.928, green: 0.938, blue: 0.964)],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
      )

      MarcoSafeRadialGradient(
        gradient: Gradient(stops: [
          .init(color: headerAccent.opacity(isDark ? 0.34 : 0.20), location: 0.0),
          .init(color: headerAccent.opacity(isDark ? 0.22 : 0.12), location: 0.28),
          .init(color: headerAccent.opacity(isDark ? 0.10 : 0.05), location: 0.56),
          .init(color: headerAccent.opacity(isDark ? 0.03 : 0.015), location: 0.80),
          .init(color: Color.clear, location: 1.0),
        ]),
        center: UnitPoint(x: 0.24, y: 0.14),
        startRadius: 16,
        endRadius: 560
      )
    }
    .marcoSafeDrawingGroup()
    .ignoresSafeArea()
    .allowsHitTesting(false)
  }

  private var sheetImmersiveHeader: some View {
    ZStack(alignment: .bottomLeading) {
      if let lead = leadVideo {
        MarcoPosterImageView(
          urlString: lead.poster,
          headers: lead.posterHeaders,
          title: lead.title,
          year: lead.year,
          videoId: lead.id,
          siteKey: lead.siteKey,
          preferHd: true,
          isLandscape: true,
          cornerRadius: 0,
          alignment: MarcoHeroSubjectVerticalAlignment.framing,
          smartHeroFraming: true,
          onDominantColor: { detected in
            headerAccent = detected
          },
          decodeTier: .hero
        )
        .frame(maxWidth: .infinity)
        .frame(height: 232)
        .opacity(0.76)
        .clipped()
        .mask(
          LinearGradient(
            stops: [
              .init(color: .black, location: 0.0),
              .init(color: .black.opacity(0.84), location: 0.62),
              .init(color: .clear, location: 1.0),
            ],
            startPoint: .top,
            endPoint: .bottom
          )
        )
      }

      ZStack {
        LinearGradient(
          colors: [
            Color.black.opacity(0.82),
            Color.black.opacity(0.46),
            headerAccent.opacity(0.22),
          ],
          startPoint: .leading,
          endPoint: .trailing
        )

        MarcoSafeRadialGradient(
          colors: [
            Color.clear,
            Color.black.opacity(0.56),
          ],
          center: UnitPoint(x: 0.72, y: 0.38),
          startRadius: 40,
          endRadius: 460
        )
      }
      .frame(height: 232)
      .mask(
        LinearGradient(
          stops: [
            .init(color: .black, location: 0.0),
            .init(color: .black, location: 0.72),
            .init(color: .clear, location: 1.0),
          ],
          startPoint: .top,
          endPoint: .bottom
        )
      )
      .allowsHitTesting(false)

      HStack(alignment: .bottom, spacing: 20) {
        VStack(alignment: .leading, spacing: 10) {
          HStack(spacing: 8) {
            HStack(spacing: 5) {
              Image(systemName: collection.symbolName)
                .font(.system(size: 10.5, weight: .bold))
              Text(collection.badgeText)
                .font(.system(size: 11, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(headerAccent.opacity(0.55), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 0.8))

            Text("共 \(collection.videos.count) 部影片")
              .font(.system(size: 11, weight: .bold, design: .rounded))
              .foregroundStyle(.white.opacity(0.92))
              .padding(.horizontal, 10)
              .padding(.vertical, 4)
              .background(Color.black.opacity(0.45), in: Capsule())
              .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.75))
          }

          Text(collection.title)
            .font(.system(size: 30, weight: .heavy))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 10, y: 4)

          Text(collection.subtitle)
            .font(.system(size: 13.5))
            .foregroundStyle(.white.opacity(0.84))
            .lineLimit(2)

          if let catId = collection.categoryId, !catId.isEmpty {
            Button {
              store.selectedCategoryId = catId
              store.selectedSection = .categories
              Task { await store.loadCategory(categoryId: catId, reset: true) }
              dismiss()
            } label: {
              HStack(spacing: 5) {
                Text("前往「\(collection.categoryName ?? "片库")」完整目录")
                  .font(.system(size: 12, weight: .semibold))
                Image(systemName: "arrow.right")
                  .font(.system(size: 10, weight: .bold))
              }
              .foregroundStyle(.black)
              .padding(.horizontal, 14)
              .padding(.vertical, 7)
              .background(Color.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 2)
          }
        }

        Spacer(minLength: 16)

        MarcoCollectionFannedPosters(
          videos: Array(collection.videos.prefix(3)),
          isHovered: true
        ) { detected in
          headerAccent = detected
        }
        .padding(.trailing, 24)
      }
      .padding(.horizontal, 28)
      .padding(.bottom, 22)
      .padding(.top, 28)
    }
    .frame(height: 232)
  }
}

// MARK: - 16:9 Spotlight Landscape Editorial Band

@MainActor
private struct MarcoSpotlightLandscapeShelf: View {
  let store: MarcoAppStore
  let module: MarcoCuratedModule
  @State private var scrollTargetIndex: Int = 0

  var body: some View {
    let indexedVideos = marcoDiscoverIndexedVideos(module.videos, prefix: "spotlight:\(module.id)")
    ScrollViewReader { reader in
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .center, spacing: 10) {
          Text(module.title)
            .font(.system(size: 22, weight: .bold))
            .tracking(-0.3)
            .foregroundStyle(.primary)

          if !module.badgeText.isEmpty {
            Text(module.badgeText)
              .font(.system(size: 10.5, weight: .bold))
              .foregroundStyle(.white)
              .padding(.horizontal, 8.5)
              .padding(.vertical, 3)
              .background(
                LinearGradient(
                  colors: [
                    Color(red: 0.16, green: 0.58, blue: 0.96),
                    Color(red: 0.44, green: 0.34, blue: 0.96),
                  ],
                  startPoint: .leading,
                  endPoint: .trailing
                ),
                in: Capsule()
              )
          }

          if !module.subtitle.isEmpty {
            Text(module.subtitle)
              .font(.system(size: 12.5))
              .foregroundStyle(.secondary.opacity(0.86))
              .lineLimit(1)
          }

          Spacer()

          if module.videos.count > 3 {
            HStack(spacing: 6) {
              MarcoShelfArrowButton(symbol: "chevron.left") {
                let next = max(0, scrollTargetIndex - 3)
                scrollTargetIndex = next
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                  reader.scrollTo("spotlight_\(module.id)_\(next)", anchor: .leading)
                }
              }
              MarcoShelfArrowButton(symbol: "chevron.right") {
                let next = min(max(0, module.videos.count - 1), scrollTargetIndex + 3)
                scrollTargetIndex = next
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                  reader.scrollTo("spotlight_\(module.id)_\(next)", anchor: .leading)
                }
              }
            }
          }
        }
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)

        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 20) {
            ForEach(indexedVideos) { entry in
              MarcoSpotlightLandscapeCard(
                store: store,
                video: entry.video,
                moduleBadge: module.badgeText,
                resolveCurated: true
              )
              .id("spotlight_\(module.id)_\(entry.index)")
            }
          }
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.vertical, 14)
        }
        .scrollClipDisabled()
      }
    }
  }
}

@MainActor
private struct MarcoSpotlightLandscapeCard: View {
  let store: MarcoAppStore
  let video: MarcoVideo
  var moduleBadge: String = ""
  var resolveCurated: Bool = true

  @State private var isHovered = false
  @State private var isPortraitOnly = false
  @State private var cardAccent: Color? = nil

  private var topRightRatingBadge: String? {
    if let db = video.doubanScore, db > 0 {
      return "豆瓣 \(String(format: "%.1f", db))"
    }
    if let rt = video.rtScore, rt > 0 {
      return "新鲜度 \(rt)%"
    }
    if let first = video.badges.first, !first.isEmpty {
      return first
    }
    if !moduleBadge.isEmpty {
      return moduleBadge
    }
    return nil
  }

  private var isDoubanScore: Bool {
    (video.doubanScore ?? 0) > 0
  }

  private var hookSubtitle: String {
    if !video.remarks.isEmpty { return video.remarks }
    if !video.tag.isEmpty { return video.tag }
    let meta = [video.year, video.area]
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " · ")
    if !meta.isEmpty { return meta }
    if !video.actor.isEmpty { return "主演：\(video.actor)" }
    return "高清精选影院"
  }

  var body: some View {
    ZStack(alignment: .bottomLeading) {
      MarcoPosterImageView(
        urlString: video.preferredLandscapeUrl,
        headers: video.backdrop.isEmpty ? video.posterHeaders : [:],
        title: video.title,
        year: video.year,
        videoId: video.id,
        siteKey: video.siteKey,
        preferHd: true,
        isLandscape: true,
        cornerRadius: 16,
        alignment: MarcoHeroSubjectVerticalAlignment.framing,
        smartHeroFraming: true,
        onImageAspectKnown: { isPortrait in
          if isPortraitOnly != isPortrait {
            isPortraitOnly = isPortrait
          }
        },
        decodeTier: .landscape
      )
      .frame(width: 304, height: 174)

      // When only a portrait poster exists, feature an uncropped framed cover on trailing side
      if isPortraitOnly {
        HStack {
          Spacer()
          MarcoPosterImageView(
            urlString: video.poster,
            headers: video.posterHeaders,
            title: video.title,
            year: video.year,
            videoId: video.id,
            siteKey: video.siteKey,
            cornerRadius: 10,
            decodeTier: .card
          )
          .frame(width: 74, height: 108)
          .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
              .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.85)
          )
          .padding(.trailing, 14)
        }
        .allowsHitTesting(false)
      }

      // Rich cinematic bottom vignette
      LinearGradient(
        stops: [
          .init(color: Color.black.opacity(0.08), location: 0.0),
          .init(color: Color.clear, location: 0.34),
          .init(color: Color.black.opacity(0.46), location: 0.66),
          .init(color: Color.black.opacity(0.88), location: 1.0),
        ],
        startPoint: .top,
        endPoint: .bottom
      )
      .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
      .allowsHitTesting(false)

      VStack(alignment: .leading, spacing: 0) {
        HStack(alignment: .top) {
          ZStack {
            Circle()
              .fill(Color.black.opacity(0.56))
              .frame(width: 30, height: 30)
              .overlay(Circle().strokeBorder(Color.white.opacity(0.42), lineWidth: 0.85))
            Image(systemName: "play.fill")
              .font(.system(size: 11, weight: .bold))
              .foregroundStyle(.white)
              .offset(x: 1)
          }
          .scaleEffect(isHovered ? 1.0 : 0.78)
          .opacity(isHovered ? 1.0 : 0.0)

          Spacer(minLength: 6)

          if let badge = topRightRatingBadge {
            HStack(spacing: 3.5) {
              if isDoubanScore {
                Image(systemName: "star.fill")
                  .font(.system(size: 8.5, weight: .bold))
                  .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.30))
              }
              Text(badge)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(isDoubanScore ? Color(red: 1.0, green: 0.88, blue: 0.42) : .white)
                .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color.black.opacity(0.62), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.20), lineWidth: 0.7))
          }
        }

        Spacer(minLength: 8)

        VStack(alignment: .leading, spacing: 3) {
          Text(video.title)
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)

          Text(hookSubtitle)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(Color.white.opacity(0.82))
            .lineLimit(1)
        }
        .padding(.trailing, isPortraitOnly ? 86 : 4)
      }
      .padding(14)
      .allowsHitTesting(false)
    }
    .frame(width: 304, height: 174)
    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .marcoSpatialHoverCard(
      cornerRadius: 16,
      maxTilt: 6.5,
      liftScale: 1.05,
      liftY: -6,
      glowColor: cardAccent
    ) { hovering in
      withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
        isHovered = hovering
      }
      if hovering {
        if cardAccent == nil,
           let cached = MarcoPosterImageCache.shared.cachedDominantColor(
             siteKey: video.siteKey,
             videoId: video.id,
             title: video.title,
             rawUrl: video.poster
           ) {
          cardAccent = Color(nsColor: cached)
        }
        MarcoAmbientBackdropStore.shared.focusPoster(
          siteKey: video.siteKey,
          videoId: video.id,
          title: video.title,
          rawUrl: video.poster
        )
      }
    }
    .zIndex(isHovered ? 30 : 0)
    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .onTapGesture {
      activateCard()
    }
    .contextMenu {
      Button {
        activateCard()
      } label: {
        Label("查看影片详情", systemImage: "info.circle")
      }

      Button {
        store.presentedDetailTarget = nil
        store.selectedSection = .search
        Task { await store.startGlobalSearch(video.title) }
      } label: {
        Label("跨源搜索「\(video.title)」", systemImage: "magnifyingglass")
      }
    }
  }

  private func activateCard() {
    let isCurated = resolveCurated || video.id.hasPrefix("curated:") || video.siteKey == "__curated_discovery__"
    store.openDetail(video: video, resolveCurated: isCurated)
  }
}

// MARK: - Top 10 Spatial Cinema Ranked Medal Poster Shelf

@MainActor
private struct MarcoTop10RankingShelf: View {
  let store: MarcoAppStore
  let module: MarcoCuratedModule
  @State private var scrollTargetIndex: Int = 0

  private var rankedVideos: [MarcoVideo] {
    Array(module.videos.prefix(10))
  }

  var body: some View {
    let indexedRanked = marcoDiscoverIndexedVideos(rankedVideos, prefix: "top10:\(module.id)")
    ScrollViewReader { reader in
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .center, spacing: 10) {
          HStack(spacing: 5) {
            Image(systemName: "trophy.fill")
              .font(.system(size: 10.5, weight: .bold))
            Text("TOP 10")
              .font(.system(size: 11, weight: .black, design: .rounded))
              .tracking(0.6)
          }
          .foregroundStyle(Color(red: 1.0, green: 0.88, blue: 0.42))
          .padding(.horizontal, 10)
          .padding(.vertical, 4)
          .background(
            LinearGradient(
              colors: [
                Color(red: 0.85, green: 0.56, blue: 0.10).opacity(0.32),
                Color(red: 0.58, green: 0.34, blue: 0.08).opacity(0.24),
              ],
              startPoint: .leading,
              endPoint: .trailing
            ),
            in: Capsule()
          )
          .overlay(
            Capsule()
              .strokeBorder(Color(red: 1.0, green: 0.84, blue: 0.36).opacity(0.45), lineWidth: 0.85)
          )

          Text(module.title)
            .font(.system(size: 22, weight: .bold))
            .tracking(-0.3)
            .foregroundStyle(.primary)

          if !module.subtitle.isEmpty {
            Text(module.subtitle)
              .font(.system(size: 12.5))
              .foregroundStyle(.secondary.opacity(0.86))
              .lineLimit(1)
          }

          Spacer()

          if rankedVideos.count > 4 {
            HStack(spacing: 6) {
              MarcoShelfArrowButton(symbol: "chevron.left") {
                let next = max(0, scrollTargetIndex - 4)
                scrollTargetIndex = next
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                  reader.scrollTo("top10_\(module.id)_\(next)", anchor: .leading)
                }
              }
              MarcoShelfArrowButton(symbol: "chevron.right") {
                let next = min(max(0, rankedVideos.count - 1), scrollTargetIndex + 4)
                scrollTargetIndex = next
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                  reader.scrollTo("top10_\(module.id)_\(next)", anchor: .leading)
                }
              }
            }
          }
        }
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)

        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 18) {
            ForEach(indexedRanked) { entry in
              MarcoTop10RankingCard(
                store: store,
                video: entry.video,
                rank: entry.index + 1,
                resolveCurated: true
              )
              .id("top10_\(module.id)_\(entry.index)")
            }
          }
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.vertical, 14)
        }
        .scrollClipDisabled()
      }
    }
  }
}

@MainActor
private struct MarcoRankMedalPill: View {
  let rank: Int

  private var isMetallicTopThree: Bool {
    rank >= 1 && rank <= 3
  }

  private var pillInkColor: Color {
    switch rank {
    case 1:
      return Color(red: 0.16, green: 0.10, blue: 0.02)
    case 2:
      return Color(red: 0.11, green: 0.13, blue: 0.18)
    case 3:
      return Color(red: 0.18, green: 0.09, blue: 0.05)
    default:
      return .white
    }
  }

  private var rimColor: Color {
    switch rank {
    case 1:
      return Color(red: 1.0, green: 0.94, blue: 0.72).opacity(0.68)
    case 2:
      return Color.white.opacity(0.65)
    case 3:
      return Color(red: 0.98, green: 0.80, blue: 0.68).opacity(0.55)
    default:
      return Color.white.opacity(0.24)
    }
  }

  @ViewBuilder
  private var pillBackground: some View {
    switch rank {
    case 1:
      Capsule()
        .fill(
          LinearGradient(
            colors: [
              Color(red: 0.965, green: 0.827, blue: 0.396),
              Color(red: 0.867, green: 0.631, blue: 0.231),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )
    case 2:
      Capsule()
        .fill(
          LinearGradient(
            colors: [
              Color(red: 0.93, green: 0.95, blue: 0.98),
              Color(red: 0.73, green: 0.77, blue: 0.84),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )
    case 3:
      Capsule()
        .fill(
          LinearGradient(
            colors: [
              Color(red: 0.92, green: 0.69, blue: 0.54),
              Color(red: 0.73, green: 0.46, blue: 0.32),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )
    default:
      Capsule()
        .fill(Color.black.opacity(0.66))
    }
  }

  var body: some View {
    HStack(spacing: 3) {
      Text("TOP")
        .font(.system(size: 9, weight: .heavy, design: .rounded))
        .tracking(0.35)
        .opacity(isMetallicTopThree ? 0.84 : 0.78)
      Text("\(rank)")
        .font(.system(size: 12, weight: .black, design: .rounded))
        .monospacedDigit()
    }
    .foregroundStyle(pillInkColor)
    .padding(.horizontal, 8)
    .padding(.vertical, 3.5)
    .background { pillBackground }
    .overlay(Capsule().strokeBorder(rimColor, lineWidth: 0.75))
  }
}

@MainActor
private struct MarcoTop10RankingCard: View {
  let store: MarcoAppStore
  let video: MarcoVideo
  let rank: Int
  var resolveCurated: Bool = true

  @State private var isHovered = false
  @State private var cardAccent: Color? = nil

  private var scoreText: String? {
    if let db = video.doubanScore, db > 0 {
      return String(format: "%.1f", db)
    }
    if let rt = video.rtScore, rt > 0 {
      return "\(rt)%"
    }
    return nil
  }

  private var subtitleText: String {
    if !video.remarks.isEmpty { return video.remarks }
    return [video.year, video.area]
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
      .filter { !$0.isEmpty }
      .joined(separator: " · ")
  }

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      posterStage

      VStack(alignment: .leading, spacing: 3) {
        Text(video.title)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(.primary)
          .lineLimit(1)

        if !subtitleText.isEmpty {
          Text(subtitleText)
            .font(.system(size: 11.5))
            .foregroundStyle(.secondary.opacity(0.82))
            .lineLimit(1)
        }
      }
      .padding(.horizontal, 2)
      .offset(y: isHovered ? -2 : 0)
    }
    .frame(width: 164, alignment: .leading)
    .zIndex(isHovered ? 30 : 0)
    .contentShape(Rectangle())
    .onTapGesture {
      activateCard()
    }
    .contextMenu {
      Button {
        activateCard()
      } label: {
        Label("查看影片详情", systemImage: "info.circle")
      }

      Button {
        store.presentedDetailTarget = nil
        store.selectedSection = .search
        Task { await store.startGlobalSearch(video.title) }
      } label: {
        Label("跨源搜索「\(video.title)」", systemImage: "magnifyingglass")
      }
    }
  }

  private var posterStage: some View {
    ZStack {
      MarcoPosterImageView(
        urlString: video.poster,
        headers: video.posterHeaders,
        title: video.title,
        year: video.year,
        videoId: video.id,
        siteKey: video.siteKey,
        cornerRadius: MarcoCinemaMetrics.posterCornerRadius,
        decodeTier: .card
      )

      LinearGradient(
        colors: [
          Color.clear,
          Color.clear,
          Color.black.opacity(isHovered ? 0.44 : 0.22),
        ],
        startPoint: .center,
        endPoint: .bottom
      )
      .clipShape(RoundedRectangle(cornerRadius: MarcoCinemaMetrics.posterCornerRadius, style: .continuous))
      .allowsHitTesting(false)

      VStack(spacing: 0) {
        HStack(alignment: .top, spacing: 6) {
          MarcoRankMedalPill(rank: rank)

          Spacer(minLength: 4)

          if let score = scoreText {
            HStack(spacing: 3) {
              Image(systemName: "star.fill")
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.28))
              Text(score)
                .font(.system(size: 10.5, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3.5)
            .background(Color.black.opacity(0.64), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.6))
          }
        }

        Spacer()

        HStack {
          Spacer()
          ZStack {
            Circle()
              .fill(Color.black.opacity(0.58))
              .frame(width: 34, height: 34)
              .overlay(Circle().strokeBorder(Color.white.opacity(0.42), lineWidth: 0.9))
            Image(systemName: "play.fill")
              .font(.system(size: 12, weight: .bold))
              .foregroundStyle(.white)
              .offset(x: 1)
          }
          .scaleEffect(isHovered ? 1.0 : 0.78)
          .opacity(isHovered ? 1.0 : 0.0)
        }
      }
      .padding(9)
      .allowsHitTesting(false)
    }
    .frame(width: 164, height: 234)
    .marcoSpatialHoverCard(
      cornerRadius: MarcoCinemaMetrics.posterCornerRadius,
      maxTilt: 7.0,
      liftScale: 1.055,
      liftY: -7,
      glowColor: cardAccent
    ) { hovering in
      withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
        isHovered = hovering
      }
      if hovering {
        if cardAccent == nil,
           let cached = MarcoPosterImageCache.shared.cachedDominantColor(
             siteKey: video.siteKey,
             videoId: video.id,
             title: video.title,
             rawUrl: video.poster
           ) {
          cardAccent = Color(nsColor: cached)
        }
        MarcoAmbientBackdropStore.shared.focusPoster(
          siteKey: video.siteKey,
          videoId: video.id,
          title: video.title,
          rawUrl: video.poster
        )
      }
    }
  }

  private func activateCard() {
    let isCurated = resolveCurated || video.id.hasPrefix("curated:") || video.siteKey == "__curated_discovery__"
    store.openDetail(video: video, resolveCurated: isCurated)
  }
}

// MARK: - Unclipped 2:3 Refined Curated Discovery Shelf

@MainActor
private struct MarcoCuratedShelfView: View {
  let store: MarcoAppStore
  let module: MarcoCuratedModule
  @State private var scrollTargetIndex: Int = 0

  var body: some View {
    let indexedVideos = marcoDiscoverIndexedVideos(module.videos, prefix: "curated:\(module.id)")
    ScrollViewReader { reader in
      VStack(alignment: .leading, spacing: 6) {
        HStack(alignment: .center, spacing: 10) {
          Text(module.title)
            .font(.system(size: 22, weight: .bold))
            .tracking(-0.3)
            .foregroundStyle(.primary)

          if !module.badgeText.isEmpty {
            Text(module.badgeText)
              .font(.system(size: 10.5, weight: .bold))
              .foregroundStyle(.white)
              .padding(.horizontal, 8)
              .padding(.vertical, 3)
              .background(
                LinearGradient(
                  colors: [
                    Color(red: 0.24, green: 0.52, blue: 0.96),
                    Color(red: 0.46, green: 0.30, blue: 0.92),
                  ],
                  startPoint: .leading,
                  endPoint: .trailing
                ),
                in: Capsule()
              )
          }

          if !module.subtitle.isEmpty {
            Text(module.subtitle)
              .font(.system(size: 12.5))
              .foregroundStyle(.secondary.opacity(0.86))
              .lineLimit(1)
          }

          Spacer()

          if module.videos.count > 5 {
            HStack(spacing: 6) {
              MarcoShelfArrowButton(symbol: "chevron.left") {
                let next = max(0, scrollTargetIndex - 4)
                scrollTargetIndex = next
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                  reader.scrollTo("\(module.id)_\(next)", anchor: .leading)
                }
              }
              MarcoShelfArrowButton(symbol: "chevron.right") {
                let next = min(max(0, module.videos.count - 1), scrollTargetIndex + 4)
                scrollTargetIndex = next
                withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                  reader.scrollTo("\(module.id)_\(next)", anchor: .leading)
                }
              }
            }
          }
        }
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)

        ScrollView(.horizontal, showsIndicators: false) {
          LazyHStack(spacing: 18) {
            ForEach(indexedVideos) { entry in
              MarcoVideoCardView(
                store: store,
                video: entry.video,
                resolveCurated: true,
                fixedWidth: 164
              )
              .id("\(module.id)_\(entry.index)")
            }
          }
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.vertical, 14)
        }
        .scrollClipDisabled()
      }
    }
  }
}

// MARK: - Unclipped Continue Watching Shelf & 3D Spatial Card

@MainActor
private struct MarcoContinueWatchingShelf: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    let isDark = colorScheme == .dark
    VStack(alignment: .leading, spacing: 6) {
      HStack(alignment: .center) {
        HStack(spacing: 8) {
          Image(systemName: "play.circle.fill")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(Color.cyan)
          Text("继续观看")
            .font(.system(size: 22, weight: .bold))
            .tracking(-0.3)
            .foregroundStyle(.primary)

          Text("\(store.history.count)")
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 2.5)
            .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
            .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.7))
        }

        Spacer()

        Button {
          store.selectedSection = .history
        } label: {
          HStack(spacing: 4) {
            Text("查看全部")
              .font(.system(size: 12.5, weight: .semibold))
            Image(systemName: "chevron.right")
              .font(.system(size: 10, weight: .bold))
          }
          .foregroundStyle(.primary.opacity(0.84))
          .padding(.horizontal, 12.5)
          .padding(.vertical, 6)
          .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
          .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
      }
      .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)

      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(spacing: 16) {
          ForEach(Array(store.history.prefix(12))) { item in
            MarcoContinueWatchingCard(item: item) {
              store.openDetailFromHistory(item)
            } onRemove: {
              Task { await store.removeHistoryItem(item) }
            }
          }
        }
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
        .padding(.vertical, 14)
      }
      .scrollClipDisabled()
    }
  }
}

@MainActor
private struct MarcoContinueWatchingCard: View {
  let item: MarcoHistoryItem
  let onTap: () -> Void
  let onRemove: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false
  @State private var cardAccent: Color? = nil

  var body: some View {
    let isDark = colorScheme == .dark
    HStack(spacing: 14) {
      ZStack {
        MarcoPosterImageView(
          urlString: item.poster,
          title: item.title,
          videoId: item.videoId,
          siteKey: item.site,
          cornerRadius: 10,
          decodeTier: .card
        )
        .frame(width: 72, height: 102)

        if isHovered {
          Circle()
            .fill(Color.black.opacity(0.62))
            .frame(width: 30, height: 30)
            .overlay(
              Image(systemName: "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .offset(x: 1)
            )
            .transition(.scale.combined(with: .opacity))
        }
      }

      VStack(alignment: .leading, spacing: 6) {
        Text(item.title.isEmpty ? "未命名影片" : item.title)
          .font(.system(size: 13.5, weight: .semibold))
          .foregroundStyle(.primary)
          .lineLimit(2)

        Text(item.episode.isEmpty ? "继续播放" : item.episode)
          .font(.system(size: 11.5, weight: .medium))
          .foregroundStyle(Color.cyan)
          .lineLimit(1)

        Spacer(minLength: 4)

        VStack(alignment: .leading, spacing: 5) {
          ZStack(alignment: .leading) {
            Capsule()
              .fill(Color.primary.opacity(0.14))
            Capsule()
              .fill(
                LinearGradient(
                  colors: [Color.cyan, Color.blue],
                  startPoint: .leading,
                  endPoint: .trailing
                )
              )
              .frame(width: max(6, 174 * CGFloat(item.progressFraction)))
          }
          .frame(width: 174, height: 4)

          HStack(spacing: 4) {
            Text(MarcoFormatters.duration(Double(item.positionMs) / 1000.0))
            if item.durationMs > 0 {
              Text("/")
              Text(MarcoFormatters.duration(Double(item.durationMs) / 1000.0))
            }
          }
          .font(.system(size: 10.5, design: .monospaced))
          .foregroundStyle(.secondary)
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .padding(12)
    .frame(width: 284, height: 126)
    .background(
      marcoDiscoverGlassFill(isDark: isDark, hovered: isHovered),
      in: RoundedRectangle(cornerRadius: 16, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(marcoDiscoverGlassBorder(isDark: isDark, hovered: isHovered), lineWidth: 0.85)
    )
    .marcoSpatialHoverCard(
      cornerRadius: 16,
      maxTilt: 5.5,
      liftScale: 1.035,
      liftY: -5,
      glowColor: cardAccent
    ) { hovering in
      withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
        isHovered = hovering
      }
      if hovering {
        if cardAccent == nil,
           let cached = MarcoPosterImageCache.shared.cachedDominantColor(
             siteKey: item.site,
             videoId: item.videoId,
             title: item.title,
             rawUrl: item.poster
           ) {
          cardAccent = Color(nsColor: cached)
        }
        MarcoAmbientBackdropStore.shared.focusPoster(
          siteKey: item.site,
          videoId: item.videoId,
          title: item.title,
          rawUrl: item.poster
        )
      }
    }
    .zIndex(isHovered ? 30 : 0)
    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    .onTapGesture {
      onTap()
    }
    .contextMenu {
      Button(action: onTap) {
        Label("继续观看", systemImage: "play.fill")
      }
      Divider()
      Button(role: .destructive, action: onRemove) {
        Label("移除该条历史记录", systemImage: "trash")
      }
    }
  }
}

@MainActor
private struct MarcoShelfArrowButton: View {
  let symbol: String
  let action: () -> Void
  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false

  var body: some View {
    let isDark = colorScheme == .dark
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 11, weight: .bold))
        .foregroundStyle(isHovered ? Color.primary : Color.secondary)
        .frame(width: 28, height: 28)
        .background(marcoDiscoverGlassFill(isDark: isDark, hovered: isHovered), in: Circle())
        .overlay(
          Circle()
            .strokeBorder(marcoDiscoverGlassBorder(isDark: isDark, hovered: isHovered), lineWidth: 0.8)
        )
        .scaleEffect(isHovered ? 1.06 : 1.0)
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .animation(.spring(response: 0.20, dampingFraction: 0.80), value: isHovered)
  }
}

@MainActor
private struct MarcoQuickCategoryCapsule: View {
  let title: String
  let action: () -> Void
  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false

  var body: some View {
    let isDark = colorScheme == .dark
    Button(action: action) {
      Text(title)
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(isHovered ? Color.primary : Color.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 6.5)
        .background(marcoDiscoverGlassFill(isDark: isDark, hovered: isHovered), in: Capsule())
        .overlay(
          Capsule()
            .strokeBorder(marcoDiscoverGlassBorder(isDark: isDark, hovered: isHovered), lineWidth: 0.8)
        )
        .scaleEffect(isHovered ? 1.03 : 1.0)
    }
    .buttonStyle(.plain)
    .onHover { isHovered = $0 }
    .animation(.spring(response: 0.20, dampingFraction: 0.80), value: isHovered)
  }
}

// MARK: - First-Run Spatial Cinema Onboarding (Official Brand Lockup)

@MainActor
private struct MarcoFirstRunWelcomeView: View {
  @ObservedObject var store: MarcoAppStore

  var body: some View {
    ScrollView(.vertical, showsIndicators: false) {
      VStack(spacing: 34) {
        Spacer()
          .frame(height: MarcoCinemaMetrics.topBarClearance + 18)

        MarcoBrandSplashHeader(
          subtitle: "纯原生 macOS 空间影院 · 支持 TVBox 多仓、Emby 直连与 4K 原盘流媒体",
          logoSize: 78,
          wordmarkHeight: 36,
          showSpinner: false
        )

        HStack(spacing: 18) {
          MarcoWelcomeActionTile(
            symbol: "shippingbox.and.arrow.backward.fill",
            accent: .cyan,
            title: "导入订阅 / 多仓接口",
            subtitle: "支持单仓、多仓目录 (/tv/dc)、Base64 与本地 JSON 一键解析"
          ) {
            store.showImportConfigSheet = true
          }

          MarcoWelcomeActionTile(
            symbol: "server.rack",
            accent: .indigo,
            title: "连接 Emby 媒体库",
            subtitle: "直连家庭 NAS / Emby 影院，享受原画海报墙与无损硬解"
          ) {
            store.showEmbyConnectSheet = true
          }

          MarcoWelcomeActionTile(
            symbol: "icloud.fill",
            accent: .blue,
            title: "4K 网盘原盘直连",
            subtitle: "授权夸克、UC、百度、阿里云盘，秒播杜比视界与蓝光原盘"
          ) {
            store.showNetdiskSheet = true
          }
        }
        .frame(maxWidth: 880)
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)

        if !store.curatedModules.isEmpty {
          VStack(alignment: .leading, spacing: 26) {
            ForEach(Array(store.curatedModules.prefix(2).enumerated()), id: \.offset) { idx, module in
              if !module.videos.isEmpty {
                if idx == 0 {
                  MarcoSpotlightLandscapeShelf(store: store, module: module)
                } else {
                  MarcoCuratedShelfView(store: store, module: module)
                }
              }
            }
          }
          .padding(.top, 10)
        }
      }
      .padding(.bottom, 54)
      .frame(maxWidth: .infinity)
    }
  }
}

@MainActor
private struct MarcoWelcomeActionTile: View {
  let symbol: String
  let accent: Color
  let title: String
  let subtitle: String
  let action: () -> Void

  @Environment(\.colorScheme) private var colorScheme
  @State private var isHovered = false

  var body: some View {
    let isDark = colorScheme == .dark
    VStack(alignment: .leading, spacing: 14) {
      ZStack {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
          .fill(accent.opacity(0.18))
          .frame(width: 44, height: 44)
        Image(systemName: symbol)
          .font(.system(size: 19, weight: .semibold))
          .foregroundStyle(accent)
      }

      VStack(alignment: .leading, spacing: 6) {
        Text(title)
          .font(.system(size: 15, weight: .bold))
          .foregroundStyle(.primary)
        Text(subtitle)
          .font(.system(size: 12))
          .foregroundStyle(.secondary)
          .lineSpacing(2)
          .fixedSize(horizontal: false, vertical: true)
      }

      Spacer(minLength: 4)

      HStack(spacing: 4) {
        Text("立即配置")
          .font(.system(size: 12, weight: .semibold))
        Image(systemName: "arrow.right")
          .font(.system(size: 10.5, weight: .bold))
          .offset(x: isHovered ? 3 : 0)
      }
      .foregroundStyle(accent)
    }
    .padding(20)
    .frame(maxWidth: .infinity, minHeight: 178, alignment: .topLeading)
    .background(
      marcoDiscoverGlassFill(isDark: isDark, hovered: isHovered),
      in: RoundedRectangle(cornerRadius: 20, style: .continuous)
    )
    .overlay(
      RoundedRectangle(cornerRadius: 20, style: .continuous)
        .strokeBorder(marcoDiscoverGlassBorder(isDark: isDark, hovered: isHovered), lineWidth: 0.85)
    )
    .marcoSpatialHoverCard(
      cornerRadius: 20,
      maxTilt: 5.5,
      liftScale: 1.03,
      liftY: -5,
      glowColor: accent
    ) { hovering in
      withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
        isHovered = hovering
      }
    }
    .zIndex(isHovered ? 25 : 0)
    .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
    .onTapGesture {
      action()
    }
  }
}

// MARK: - Borderless Spatial Glass Catalog View (片库 · Transparent Canvas)

@MainActor
struct MarcoCategoriesView: View {
  @ObservedObject var store: MarcoAppStore
  @Environment(\.colorScheme) private var colorScheme
  @Namespace private var categoryPillNamespace

  private let areaOptions = ["", "中国大陆", "中国香港", "中国台湾", "美国", "日本", "韩国", "英国", "法国", "其他"]
  private let yearOptions = ["", "2026", "2025", "2024", "2023", "2022", "2021", "2020", "2019", "更早"]

  private var hasActiveFilters: Bool {
    !store.categoryAreaFilter.isEmpty || !store.categoryYearFilter.isEmpty
  }

  var body: some View {
    VStack(spacing: 0) {
      floatingFilterDeck
        .padding(.top, MarcoCinemaMetrics.topBarClearance)
        .padding(.bottom, 8)

      categoryGridBody
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .task(id: store.selectedSiteKey) {
      await ensureInitialCategoryLoaded()
    }
  }

  private var floatingFilterDeck: some View {
    let isDark = colorScheme == .dark
    return VStack(alignment: .leading, spacing: 12) {
      if !store.homeCategories.isEmpty {
        ScrollView(.horizontal, showsIndicators: false) {
          HStack(spacing: 7) {
            ForEach(store.homeCategories) { cat in
              let isSelected = store.selectedCategoryId == cat.id
              Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                  store.selectedCategoryId = cat.id
                }
                Task { await store.loadCategory(categoryId: cat.id, reset: true) }
              } label: {
                Text(cat.name)
                  .font(.system(size: 13, weight: isSelected ? .semibold : .medium))
                  .foregroundStyle(isSelected ? Color.black : Color.primary.opacity(0.88))
                  .padding(.horizontal, 15)
                  .padding(.vertical, 7)
                  .background {
                    if isSelected {
                      Capsule()
                        .fill(Color.white)
                        .shadow(color: .black.opacity(0.20), radius: 6, y: 2)
                        .matchedGeometryEffect(id: "marcoActiveCategoryPill", in: categoryPillNamespace)
                    } else {
                      Capsule()
                        .fill(marcoDiscoverGlassFill(isDark: isDark))
                        .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.8))
                    }
                  }
              }
              .buttonStyle(.plain)
            }
          }
          .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
          .padding(.vertical, 4)
        }
        .scrollClipDisabled()
      }

      HStack(spacing: 10) {
        Menu {
          ForEach(areaOptions, id: \.self) { area in
            Button {
              store.categoryAreaFilter = area
              reloadCurrentCategory()
            } label: {
              let label = area.isEmpty ? "全部地区" : area
              if store.categoryAreaFilter == area {
                Label(label, systemImage: "checkmark")
              } else {
                Text(label)
              }
            }
          }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "globe.asia.australia")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(.secondary)
            Text(store.categoryAreaFilter.isEmpty ? "全部地区" : store.categoryAreaFilter)
              .font(.system(size: 12, weight: .medium))
            Image(systemName: "chevron.down")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 12)
          .frame(height: 30)
          .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
          .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.8))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()

        Menu {
          ForEach(yearOptions, id: \.self) { year in
            Button {
              store.categoryYearFilter = year
              reloadCurrentCategory()
            } label: {
              let label = year.isEmpty ? "全部年份" : year
              if store.categoryYearFilter == year {
                Label(label, systemImage: "checkmark")
              } else {
                Text(label)
              }
            }
          }
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "calendar")
              .font(.system(size: 11, weight: .semibold))
              .foregroundStyle(.secondary)
            Text(store.categoryYearFilter.isEmpty ? "全部年份" : store.categoryYearFilter)
              .font(.system(size: 12, weight: .medium))
            Image(systemName: "chevron.down")
              .font(.system(size: 8.5, weight: .bold))
              .foregroundStyle(.secondary)
          }
          .padding(.horizontal, 12)
          .frame(height: 30)
          .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
          .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.8))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()

        if hasActiveFilters {
          Button {
            store.categoryAreaFilter = ""
            store.categoryYearFilter = ""
            reloadCurrentCategory()
          } label: {
            HStack(spacing: 4) {
              Image(systemName: "xmark.circle.fill")
                .font(.system(size: 11))
              Text("重置筛选")
                .font(.system(size: 11.5, weight: .medium))
            }
            .foregroundStyle(Color.cyan)
            .padding(.horizontal, 11)
            .frame(height: 30)
            .background(Color.cyan.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.cyan.opacity(0.32), lineWidth: 0.8))
          }
          .buttonStyle(.plain)
        }

        Spacer()

        if !store.categoryVideos.isEmpty {
          Text("已载入 \(store.categoryVideos.count) 部 · 第 \(store.categoryPage)/\(max(1, store.categoryPageCount)) 页")
            .font(.system(size: 11.5, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(height: 28)
            .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
            .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.75))
        }
      }
      .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
    }
  }

  @ViewBuilder
  private var categoryGridBody: some View {
    if store.sites.isEmpty {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "square.grid.2x2",
          title: "尚未配置片源",
          message: "请先导入配置源或连接 Emby 媒体库，即可按分类、地区和年份浏览片库。",
          actionTitle: "导入配置源"
        ) {
          store.showImportConfigSheet = true
        }
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if store.homeCategories.isEmpty && !store.isLoadingHome {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "tray",
          title: "当前片源暂无分类列表",
          message: "可刷新首页获取分类，或在右上角切换其他子仓与片源浏览。",
          actionTitle: "刷新分类"
        ) {
          Task {
            await store.loadHome(forceRefresh: true)
            await ensureInitialCategoryLoaded()
          }
        }
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if store.isLoadingCategory && store.categoryVideos.isEmpty {
      VStack(spacing: 12) {
        Spacer()
        ProgressView("正在加载片库目录…")
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else if store.categoryVideos.isEmpty {
      VStack {
        Spacer()
        MarcoEmptyStateCard(
          symbol: "line.3.horizontal.decrease.circle",
          title: "该分类下暂无符合条件的影片",
          message: "尝试切换其他分类，或重置地区与年份筛选条件。",
          actionTitle: hasActiveFilters ? "重置筛选" : "重新加载"
        ) {
          if hasActiveFilters {
            store.categoryAreaFilter = ""
            store.categoryYearFilter = ""
          }
          reloadCurrentCategory()
        }
        Spacer()
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      ScrollView(.vertical, showsIndicators: false) {
        let indexedCatVideos = marcoDiscoverIndexedVideos(store.categoryVideos, prefix: "cat:\(store.selectedCategoryId)")
        LazyVStack(spacing: 28) {
          LazyVGrid(
            columns: MarcoGridLayoutHelper.columns(for: store.settings.gridDensity),
            spacing: 24
          ) {
            ForEach(indexedCatVideos) { entry in
              MarcoVideoCardView(store: store, video: entry.video)
            }
          }
          .padding(.top, 18)

          paginationFooter
        }
        .padding(.horizontal, MarcoCinemaMetrics.horizontalGutter)
        .padding(.bottom, 42)
      }
    }
  }

  @ViewBuilder
  private var paginationFooter: some View {
    let isDark = colorScheme == .dark
    if store.isLoadingCategory {
      HStack(spacing: 8) {
        ProgressView()
          .controlSize(.small)
        Text("正在加载更多影片…")
          .font(.subheadline)
          .foregroundStyle(.secondary)
      }
      .padding(.vertical, 16)
    } else if store.categoryPage < store.categoryPageCount && !store.selectedCategoryId.isEmpty {
      Button {
        Task { await store.loadCategory(categoryId: store.selectedCategoryId, reset: false) }
      } label: {
        HStack(spacing: 6) {
          Image(systemName: "arrow.down.circle")
          Text("加载更多（第 \(store.categoryPage + 1) 页）")
            .fontWeight(.semibold)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(marcoDiscoverGlassFill(isDark: isDark), in: Capsule())
        .overlay(Capsule().strokeBorder(marcoDiscoverGlassBorder(isDark: isDark), lineWidth: 0.8))
      }
      .buttonStyle(.plain)
      .padding(.vertical, 12)
      .onAppear {
        if !store.isLoadingCategory && store.categoryPage < store.categoryPageCount {
          Task { await store.loadCategory(categoryId: store.selectedCategoryId, reset: false) }
        }
      }
    } else {
      Text("已加载全部目录内容")
        .font(.caption)
        .foregroundStyle(.tertiary)
        .padding(.vertical, 12)
    }
  }

  private func reloadCurrentCategory() {
    let targetId = store.selectedCategoryId.isEmpty
      ? (store.homeCategories.first?.id ?? "")
      : store.selectedCategoryId
    guard !targetId.isEmpty else { return }
    Task { await store.loadCategory(categoryId: targetId, reset: true) }
  }

  private func ensureInitialCategoryLoaded() async {
    guard !store.sites.isEmpty else { return }
    if store.homeCategories.isEmpty && !store.isLoadingHome {
      await store.loadHome(forceRefresh: false)
    }
    guard store.categoryVideos.isEmpty && !store.isLoadingCategory else { return }
    let targetId = store.selectedCategoryId.isEmpty
      ? (store.homeCategories.first?.id ?? "")
      : store.selectedCategoryId
    if !targetId.isEmpty {
      await store.loadCategory(categoryId: targetId, reset: true)
    }
  }
}
