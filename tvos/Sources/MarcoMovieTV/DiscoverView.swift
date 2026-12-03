// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import MarcoTVCore
import SwiftUI

public struct DiscoverView: View {
    @EnvironmentObject private var appModel: AppViewModel

    private enum DiscoverFocusTarget: Hashable {
        case featuredPlay
        case continueWatching(String)
        case poster(String)
    }

    private struct ReturnPoint {
        let target: DiscoverFocusTarget
        let site: String
        let videoID: String
    }

    private let homeFocusRequest: Int
    private let onOpenNavigation: () -> Void
    @State private var didFocusInitialFeature = false
    @State private var highlightedID: String?
    @State private var lastOpened: ReturnPoint?
    @FocusState private var focusedCard: DiscoverFocusTarget?

    private let posterColumns: [GridItem] = Array(
        repeating: GridItem(.flexible(), spacing: 26),
        count: 6
    )

    public init(homeFocusRequest: Int = 0, onOpenNavigation: @escaping () -> Void = {}) {
        self.homeFocusRequest = homeFocusRequest
        self.onOpenNavigation = onOpenNavigation
    }

    public var body: some View {
        GeometryReader { screen in
            let inset = max(36, screen.size.width * 0.06)
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        if let video = featuredVideo, let site = appModel.activeSite {
                            let stageSize = CGSize(width: screen.size.width, height: screen.size.height * 0.82)
                            featuredStage(site: site, video: video, inset: inset, proxy: proxy)
                                .frame(width: stageSize.width, height: stageSize.height)
                                .background(MovieStillBackdrop(mode: .hero))
                                .movieArtwork(site: site, summary: video)
                                .background {
                                    if appModel.selectedTab == .discover, appModel.selectedDetailContext == nil,
                                       !appModel.showSiteSwitcherSheet, !site.isEffectivelyPrivate {
                                        ForEach(Self.neighbors(of: video.id, in: appModel.discoverVideos)) { neighbor in
                                            NeighborArtworkPreload(viewport: stageSize)
                                                .movieArtwork(site: site, summary: neighbor)
                                                .accessibilityHidden(true)
                                                .allowsHitTesting(false)
                                        }
                                    }
                                }
                                .id("discover.hero")
                                .onAppear {
                                    guard !didFocusInitialFeature, appModel.selectedTab == .discover else { return }
                                    didFocusInitialFeature = true
                                    focus(.featuredPlay, proxy: proxy)
                                }
                        }
                        VStack(alignment: .leading, spacing: 28) {
                            if !appModel.watchHistory.isEmpty { continueWatchingRail }
                            catalogSection
                        }
                        .padding(.horizontal, inset)
                        .padding(.top, featuredVideo == nil ? 128 : 12)
                        .padding(.bottom, 62)
                    }
                }
                .onChange(of: homeFocusRequest) { _ in
                    if featuredVideo != nil { focus(.featuredPlay, proxy: proxy) }
                }
                .onChange(of: appModel.detailDismissalCount) { _ in restoreLastOpenedCardFocus(proxy) }
                .onChange(of: appModel.activeSite?.key) { _ in
                    highlightedID = nil
                    lastOpened = nil
                }
                .onChange(of: focusedCard) { target in
                    if target == .featuredPlay { proxy.scrollTo("discover.hero", anchor: .top) }
                }
            }
        }
        .background(MovieStillBackdrop.heroFloor)
        .task {
            if appModel.discoverVideos.isEmpty && appModel.activeSite != nil {
                await appModel.loadHomeForActiveSite()
            }
        }
    }

    private var catalogSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 38) {
                Text("分类片库")
                    .font(TvFont.sectionTitle)
                    .foregroundColor(.white)
                Spacer()
                categorySelector
                    .frame(maxWidth: 920)
            }
            if appModel.isLoadingDiscover && appModel.discoverVideos.isEmpty {
                ProgressView("正在加载片单…")
                    .padding(.vertical, 48)
            } else if let error = appModel.discoverError {
                Text(error)
                    .font(TvFont.body)
                    .foregroundColor(.orange)
                Button("重试") {
                    Task { await appModel.selectCategory(appModel.selectedCategoryId) }
                }
                .buttonStyle(TvPillButtonStyle(prominent: true))
            } else if appModel.discoverVideos.isEmpty {
                Text("这个分类暂无影片")
                    .font(TvFont.body)
                    .foregroundColor(TvTheme.secondaryText)
            } else {
                posterGridWall
            }
        }
    }

    private var featuredVideo: CmsVideo? {
        appModel.discoverVideos.first { $0.id == highlightedID } ?? appModel.discoverVideos.first
    }

    private func restoreLastOpenedCardFocus(_ proxy: ScrollViewProxy) {
        guard appModel.selectedTab == .discover, let origin = lastOpened else { return }
        lastOpened = nil
        switch origin.target {
        case .featuredPlay, .poster:
            guard origin.site == appModel.activeSite?.key,
                  appModel.discoverVideos.contains(where: { $0.id == origin.videoID }) else { return }
            if origin.target == .featuredPlay { highlightedID = origin.videoID }
        case .continueWatching:
            guard appModel.watchHistory.contains(where: { $0.site == origin.site && $0.id == origin.videoID }) else { return }
        }
        var available: [DiscoverFocusTarget] = appModel.watchHistory.prefix(12).map { .continueWatching($0.key) }
        available.append(contentsOf: appModel.discoverVideos.map { .poster($0.id) })
        if featuredVideo != nil { available.append(.featuredPlay) }
        guard let target = FocusRestorationPlanner.resolvePosterCardReturn(
            lastOpenedKey: origin.target, availableKeys: available
        ) else { return }
        focus(target, proxy: proxy)
    }

    private func focus(_ target: DiscoverFocusTarget, proxy: ScrollViewProxy) {
        if target == .featuredPlay {
            proxy.scrollTo("discover.hero", anchor: .top)
        } else {
            proxy.scrollTo(target, anchor: .center)
        }
        DispatchQueue.main.async { self.focusedCard = target }
    }

    static func neighbors(of id: String, in videos: [CmsVideo]) -> [CmsVideo] {
        guard videos.count > 1, let index = videos.firstIndex(where: { $0.id == id }) else { return [] }
        let next = videos[(index + 1) % videos.count]
        let previous = videos[(index + videos.count - 1) % videos.count]
        return next.id == previous.id ? [next] : [next, previous]
    }

    private func stepFeature(_ offset: Int) {
        let videos = appModel.discoverVideos
        guard videos.count > 1 else { return }
        let current = videos.firstIndex { $0.id == highlightedID } ?? 0
        highlightedID = videos[(current + offset + videos.count) % videos.count].id
    }

    private func featuredStage(site: CmsSite, video: CmsVideo, inset: CGFloat, proxy: ScrollViewProxy) -> some View {
        let history = MediaEntryResolver.matchingHistory(for: site, videoId: video.id, in: appModel.watchHistory, config: appModel.config)
        let playTitle = (history?.resumePosition ?? 0) > 0 ? "继续观看" : "播放"
        return VStack(alignment: .leading, spacing: 13) {
            Text("推荐影片")
                .accessibilityIdentifier("discover.featured.film.\(video.id)")
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white.opacity(0.86))
            MovieTitleArt(title: video.title)
            HStack(spacing: 12) {
                let metadata = [video.year, video.area, video.remarks].filter { !$0.isEmpty }
                if !metadata.isEmpty { Text(metadata.joined(separator: "  ·  ")) }
                if let score = video.doubanScore { Text(String(format: "豆瓣 %.1f", score)) }
            }
            .font(.system(size: 23, weight: .medium))
            .foregroundColor(.white.opacity(0.91))
            if !video.description.isEmpty {
                Text(video.description)
                    .font(.system(size: 25, weight: .medium))
                    .lineLimit(2)
                    .frame(maxWidth: 730, alignment: .leading)
                    .foregroundColor(.white.opacity(0.95))
                    .shadow(color: .black.opacity(0.5), radius: 3, y: 1)
            }
            HStack(spacing: 20) {
                Button {
                    lastOpened = ReturnPoint(target: .featuredPlay, site: site.key, videoID: video.id)
                    appModel.openDetail(site: site, video: video, autoPlay: true)
                } label: { Label(playTitle, systemImage: "play.fill") }
                .buttonStyle(TvPillButtonStyle(prominent: true))
                .focused($focusedCard, equals: .featuredPlay)
                .accessibilityIdentifier("discover.featured.play")
                .accessibilityValue(video.title)
                .onMoveCommand { direction in
                    switch direction {
                    case .left: stepFeature(-1)
                    case .right: stepFeature(1)
                    case .up: onOpenNavigation()
                    case .down:
                        if let item = appModel.watchHistory.first {
                            focus(.continueWatching(item.key), proxy: proxy)
                        } else if let first = appModel.discoverVideos.first {
                            focus(.poster(first.id), proxy: proxy)
                        }
                    default: break
                    }
                }

                if appModel.discoverVideos.count > 1 {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.left")
                        Text("切换推荐")
                        Image(systemName: "chevron.right")
                    }
                    .font(TvFont.buttonSmall)
                    .foregroundColor(.white.opacity(0.8))
                    .accessibilityHidden(true)
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, inset)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
    }

    private var categorySelector: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                categoryCapsule(id: "", label: "全部")
                ForEach(appModel.categories) { category in
                    categoryCapsule(id: category.id, label: category.name)
                }
                Button { appModel.openLanQrModal() } label: { Label("扫码快传", systemImage: "qrcode") }
                    .buttonStyle(TvPillButtonStyle())
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
        }
    }

    private func categoryCapsule(id: String, label: String) -> some View {
        let isSelected = appModel.selectedCategoryId == id
        return Button {
            Task { await appModel.selectCategory(id) }
        } label: {
            Text(label)
        }
        .buttonStyle(TvPillButtonStyle(active: isSelected))
    }

    private var continueWatchingRail: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("继续观看")
                .font(TvFont.sectionTitle)
                .foregroundColor(.white)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 24) {
                    ForEach(appModel.watchHistory.prefix(12), id: \.key) { item in
                        Button {
                            lastOpened = ReturnPoint(target: .continueWatching(item.key), site: item.site, videoID: item.id)
                            appModel.openWatchHistoryItem(item)
                        } label: {
                            ContinueWatchingCard(
                                item: item,
                                site: appModel.artworkSite(for: item.site),
                                sourceLabel: appModel.originSourceDisplayName(for: item.site)
                            )
                        }
                        .tvCardButtonStyle()
                        .focused($focusedCard, equals: .continueWatching(item.key))
                        .id(DiscoverFocusTarget.continueWatching(item.key))
                        .accessibilityIdentifier("discover.history.\(item.id)")
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 8)
            }
        }
    }

    private var posterGridWall: some View {
        VStack(alignment: .leading, spacing: 18) {
            LazyVGrid(columns: posterColumns, spacing: 32) {
                ForEach(appModel.discoverVideos) { video in
                    Button {
                        if let site = appModel.activeSite {
                            lastOpened = ReturnPoint(target: .poster(video.id), site: site.key, videoID: video.id)
                            appModel.openDetail(site: site, video: video)
                        }
                    } label: {
                        PosterCardCell(
                            video: video,
                            site: appModel.activeSite
                        )
                    }
                    .tvCardButtonStyle()
                    .focused($focusedCard, equals: .poster(video.id))
                    .id(DiscoverFocusTarget.poster(video.id))
                    .accessibilityIdentifier("discover.card.\(video.id)")
                    .task {
                        await appModel.loadMoreDiscoverIfNeeded(currentVideo: video)
                    }
                }
            }

            if appModel.isLoadingMore {
                HStack {
                    Spacer()
                    ProgressView()
                        .padding(.vertical, 24)
                    Spacer()
                }
            }
        }
    }
}

private struct ContinueWatchingCard: View {
    @Environment(\.tvCardFocused) private var isFocused
    let item: WatchHistoryItem
    let site: CmsSite?
    let sourceLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .bottomLeading) {
                RemotePosterView(url: item.poster, title: item.title, site: site, cornerRadius: 16)
                    .frame(width: 268, height: 150)

                ZStack(alignment: .leading) {
                    Rectangle()
                        .fill(Color.black.opacity(0.60))
                        .frame(width: 268, height: 5)
                    Rectangle()
                        .fill(TvTheme.accent)
                        .frame(width: 268 * item.progressFraction, height: 5)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : TvTheme.glassStroke,
                        lineWidth: isFocused ? 5 : 1.1
                    )
            )
            .shadow(
                color: isFocused ? Color.black.opacity(0.55) : Color.black.opacity(0.25),
                radius: isFocused ? 18 : 8,
                y: isFocused ? 8 : 4
            )

            Text(item.title)
                .font(.system(size: 18, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(width: 268, alignment: .leading)

            Text(
                item.episode.isEmpty
                    ? "\(sourceLabel) · 继续播放"
                    : "\(sourceLabel) · \(item.episode) · \(Int(item.progressFraction * 100))%"
            )
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(TvTheme.secondaryText)
                .lineLimit(1)
                .frame(width: 268, alignment: .leading)
        }
    }
}

public struct PosterCardCell: View {
    @Environment(\.tvCardFocused) private var isFocused
    public let video: CmsVideo
    public let site: CmsSite?
    public let sourceBadge: String?

    public init(video: CmsVideo, site: CmsSite? = nil, sourceBadge: String? = nil) {
        self.video = video
        self.site = site
        self.sourceBadge = sourceBadge
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack(alignment: .topTrailing) {
                RemotePosterView(
                    url: video.poster,
                    title: video.title,
                    site: site,
                    cornerRadius: 16
                )
                .aspectRatio(2.0 / 3.0, contentMode: .fit)

                if let score = video.doubanScore {
                    Text(String(format: "%.1f", score))
                        .font(TvFont.badge)
                        .foregroundColor(.black)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(TvTheme.gold)
                        .clipShape(Capsule())
                        .padding(10)
                } else if !video.remarks.isEmpty {
                    Text(video.remarks)
                        .font(TvFont.badge)
                        .foregroundColor(.white)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Color.black.opacity(0.72))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.8))
                        .clipShape(Capsule())
                        .padding(10)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(
                        isFocused ? Color.white : TvTheme.glassStroke,
                        lineWidth: isFocused ? 5 : 1.1
                    )
            )
            .shadow(
                color: isFocused ? Color.black.opacity(0.58) : Color.black.opacity(0.26),
                radius: isFocused ? 20 : 10,
                y: isFocused ? 10 : 5
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(video.title)
                    .font(TvFont.cardTitle)
                    .foregroundColor(isFocused ? .white : Color(white: 0.94))
                    .lineLimit(1)

                if let src = sourceBadge, !src.isEmpty {
                    Text(src)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(TvTheme.secondaryText)
                        .lineLimit(1)
                } else {
                    let metaParts = [video.year, video.area].filter { !$0.isEmpty }
                    if !metaParts.isEmpty {
                        Text(metaParts.joined(separator: " · "))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(TvTheme.mutedText)
                            .lineLimit(1)
                    }
                }
            }
        }
    }
}
