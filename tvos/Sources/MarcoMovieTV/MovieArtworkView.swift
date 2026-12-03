// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import MarcoTVCore
import SwiftUI

struct MovieArtworkQuery: Hashable {
    let site: String
    let videoID: String
    let title: String
    let year: String
    let reference: TmdbReference?
}

@MainActor
final class MovieArtworkCache {
    private var entries: [MovieArtworkQuery: MovieArtwork] = [:]
    private var unsuitableSources: Set<ArtworkRequest> = []

    func isUnsuitable(_ request: ArtworkRequest) -> Bool { unsuitableSources.contains(request) }

    func recordUnsuitable(_ request: ArtworkRequest) {
        if unsuitableSources.count >= 300, let first = unsuitableSources.first { unsuitableSources.remove(first) }
        unsuitableSources.insert(request)
    }

    subscript(key: MovieArtworkQuery) -> MovieArtwork? {
        get { entries[key] }
        set {
            if entries.count >= 150, let first = entries.keys.first { entries.removeValue(forKey: first) }
            entries[key] = newValue
        }
    }
}

private struct FilmArt: EnvironmentKey {
    static let defaultValue = FilmArt()
    var backdrop = ArtworkRequest(url: nil, role: .backdrop)
    var logo = ArtworkRequest(url: nil, role: .clearLogo)
    var nativeSizeStill: ArtworkRequest?
    var onUnsuitable: ((ArtworkRequest) -> Void)?
}

private extension EnvironmentValues {
    var filmArt: FilmArt {
        get { self[FilmArt.self] }
        set { self[FilmArt.self] = newValue }
    }
}

private struct MovieArtworkScope: ViewModifier {
    @EnvironmentObject var appModel: AppViewModel
    let site: CmsSite
    let summary: CmsVideo
    var detail: CmsVideo?
    @State private var resolved: (MovieArtworkQuery, MovieArtwork)?
    @State private var lastUnsuitable: ArtworkRequest?

    init(site: CmsSite, summary: CmsVideo, detail: CmsVideo?) {
        self.site = site
        self.summary = summary
        self.detail = detail
    }

    struct Lookup: Hashable {
        let query: MovieArtworkQuery
        let credential: String
        let needed: Bool
    }

    func body(content: Content) -> some View {
        let query = MovieArtworkQuery(site: site.key, videoID: summary.id, title: summary.title,
                                     year: summary.year.isEmpty ? detail?.year ?? "" : summary.year,
                                     reference: summary.tmdb ?? detail?.tmdb)
        let canLookUp = !appModel.artworkCredential.isEmpty && !site.isEffectivelyPrivate
        let film = ArtworkFilmID(site: site.key, videoID: summary.id, title: summary.title)
        func needsAlternative(_ source: ArtworkRequest) -> Bool {
            source.url == nil || lastUnsuitable == source || appModel.artworkCache.isUnsuitable(source)
        }
        func catalogRequest(_ summaryURL: String?, _ detailURL: String?, role: ArtworkRole) -> ArtworkRequest {
            let initial = ArtworkRequest(url: MovieArtwork.sourceURL(summaryURL, base: site.api), site: site, role: role, film: film)
            if needsAlternative(initial), let url = MovieArtwork.sourceURL(detailURL, base: site.api), url != initial.url {
                return ArtworkRequest(url: url, site: site, role: role, film: film)
            }
            return initial
        }
        let still = catalogRequest(summary.backdrop, detail?.backdrop, role: .backdrop)
        let logo = catalogRequest(summary.clearLogo, detail?.clearLogo, role: .clearLogo)
        let needsStill = needsAlternative(still)
        let needsLogo = needsAlternative(logo)
        let lookup = Lookup(query: query, credential: appModel.artworkCredential,
                            needed: canLookUp && (needsStill || needsLogo))
        // Reuse home artwork on entry even while the detail response enriches the year/provider ID.
        let summaryQuery = MovieArtworkQuery(site: site.key, videoID: summary.id, title: summary.title,
                                            year: summary.year, reference: summary.tmdb)
        let exact = resolved?.0 == query ? resolved?.1 : appModel.artworkCache[query]
        let cached = lookup.needed ? (exact ?? appModel.artworkCache[summaryQuery]) : nil
        let hasNeededLayers = (!needsStill || cached?.backdrop != nil) && (!needsLogo || cached?.clearLogo != nil)
        var art = FilmArt(backdrop: still, logo: logo)
        if needsStill, let url = cached?.backdrop, url != still.url {
            art.backdrop = ArtworkRequest(url: url, role: .backdrop, film: film)
            art.nativeSizeStill = still.url == nil ? nil : still
        }
        if needsLogo, let url = cached?.clearLogo, url != logo.url {
            art.logo = ArtworkRequest(url: url, role: .clearLogo, film: film)
        }
        art.onUnsuitable = { rejected in
            guard rejected == still || rejected == logo,
                  !appModel.artworkCache.isUnsuitable(rejected) else { return }
            appModel.artworkCache.recordUnsuitable(rejected)
            lastUnsuitable = rejected
        }
        return content.environment(\.filmArt, art)
            .task(id: lookup) {
                guard lookup.needed, exact == nil, !hasNeededLayers else { return }
                do {
                    // Suppress requests for cards crossed on the way to a distant poster.
                    try await Task.sleep(nanoseconds: 160_000_000)
                    let result = try await TmdbMovieArtwork.resolve(
                        title: query.title, year: query.year, reference: query.reference, credential: lookup.credential
                    )
                    try Task.checkCancellation()
                    appModel.artworkCache[query] = result
                    resolved = (query, result)
                } catch {}
            }
    }

}

extension View {
    func movieArtwork(site: CmsSite, summary: CmsVideo, detail: CmsVideo? = nil) -> some View {
        modifier(MovieArtworkScope(site: site, summary: summary, detail: detail))
    }
}

// Use the visible hero's source selection, validation and exact decode sizes. Adjacent
// lookups only write the decoded cache; their results never bind to the current film.
struct NeighborArtworkPreload: View {
    @Environment(\.filmArt) private var art
    @Environment(\.displayScale) private var displayScale
    let viewport: CGSize

    var body: some View {
        let logo = art.logo.sized(for: MovieTitleArt.maxWidth, displayScale: displayScale)
        let still = art.backdrop.sized(for: MovieStillBackdrop.targetWidth(for: viewport), displayScale: displayScale)
        return Color.clear
            .frame(width: 0, height: 0)
            .task(id: logo, priority: .utility) {
                await PosterImageLoader().load(logo, onUnsuitable: art.onUnsuitable)
            }
            .task(id: still, priority: .utility) {
                await PosterImageLoader().load(still, onUnsuitable: art.onUnsuitable)
            }
    }
}

struct MovieTitleArt: View {
    static let maxWidth: CGFloat = 540
    @Environment(\.filmArt) private var art
    @Environment(\.displayScale) private var displayScale
    let title: String

    var body: some View {
        ArtworkImage(request: art.logo.sized(for: Self.maxWidth, displayScale: displayScale), onUnsuitable: art.onUnsuitable) { image in
            if let image {
                Image(image, scale: 1, orientation: .up, label: Text(title))
                    .renderingMode(.original)
                    .resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: min(Self.maxWidth, CGFloat(image.width) / displayScale),
                           maxHeight: min(122, CGFloat(image.height) / displayScale), alignment: .leading)
                    .accessibilityIdentifier("movie.titleArt")
            } else {
                Text(title)
                    .font(TvFont.cinemaTitle)
                    .lineLimit(2)
                    .foregroundColor(.white)
            }
        }
        .shadow(color: .black.opacity(0.60), radius: 12, y: 4)
    }
}

struct MovieStillBackdrop: View {
    enum Mode { case detail, hero }
    static let heroFloor = Color(red: 0.045, green: 0.055, blue: 0.07)

    @Environment(\.filmArt) private var art
    @Environment(\.displayScale) private var displayScale
    @EnvironmentObject private var appModel: AppViewModel
    let mode: Mode

    init(mode: Mode = .detail) { self.mode = mode }

    static func targetWidth(for viewport: CGSize) -> CGFloat {
        max(viewport.width, viewport.height * 16 / 9)
    }

    // Wide stages crop below the upper third where faces tend to sit. A small
    // still stays at native pixel density on the right, with ambient color around it.
    static func stillFrame(pixels: CGSize, viewport: CGSize, displayScale: CGFloat) -> CGRect {
        guard pixels.width > 0, pixels.height > 0, displayScale > 0 else { return .zero }
        let scale = min(max(viewport.width / pixels.width, viewport.height / pixels.height), 1 / displayScale)
        let size = CGSize(width: pixels.width * scale, height: pixels.height * scale)
        let dx = viewport.width - size.width, dy = viewport.height - size.height
        return CGRect(x: dx >= 0 ? dx : dx * 0.5, y: dy >= 0 ? dy * 0.4 : dy * 0.18,
                      width: size.width, height: size.height)
    }

    // Fill when the decoded frame contains enough real pixels for both axes.
    // Otherwise keep the upper edge in view and blend the uncovered area.
    static func heroFrame(pixels: CGSize, viewport: CGSize, displayScale: CGFloat) -> CGRect {
        guard pixels.width > 0, pixels.height > 0, displayScale > 0 else { return .zero }
        let widthFit = viewport.width / pixels.width
        let cover = max(widthFit, viewport.height / pixels.height)
        let native = 1 / displayScale
        let scale = cover <= native ? cover : min(widthFit, native)
        let width = pixels.width * scale, height = pixels.height * scale
        return CGRect(x: max(0, viewport.width - width), y: min(0, viewport.height - height) * 0.18,
                      width: width, height: height)
    }

    var body: some View {
        GeometryReader { geo in
            let target = Self.targetWidth(for: geo.size)
            ZStack(alignment: .topLeading) {
                TvAmbientSoftGlowBackground(themeId: appModel.preferences.ambientTheme,
                                            intensity: appModel.preferences.ambientIntensity,
                                            posterUrl: "", posterSync: false)
                ArtworkImage(request: art.backdrop.sized(for: target, displayScale: displayScale),
                             placeholder: art.nativeSizeStill?.sized(for: target, displayScale: displayScale),
                             onUnsuitable: art.onUnsuitable) { image in
                    if let image {
                        if mode == .hero {
                            HeroStillPlate(image: image, viewport: geo.size, displayScale: displayScale)
                        } else {
                            let frame = Self.stillFrame(pixels: CGSize(width: image.width, height: image.height),
                                                        viewport: geo.size, displayScale: displayScale)
                            Image(decorative: image, scale: 1, orientation: .up)
                                .renderingMode(.original).resizable().interpolation(.high)
                                .frame(width: frame.width, height: frame.height)
                                .mask {
                                    LinearGradient(stops: [
                                        .init(color: frame.minX > 1 ? .clear : .white, location: 0),
                                        .init(color: .white, location: 0.18),
                                    ], startPoint: .leading, endPoint: .trailing)
                                }
                                .position(x: frame.midX, y: frame.midY)
                        }
                    }
                }
                if mode == .hero {
                    // Give the caption a readable base even on sunlit footage. Keep the
                    // entire top of the shot and the subject on the right unobscured.
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.67), location: 0),
                        .init(color: .black.opacity(0.61), location: 0.25),
                        .init(color: .black.opacity(0.34), location: 0.42),
                        .init(color: .clear, location: 0.62),
                    ], startPoint: .leading, endPoint: .trailing)
                    .mask {
                        LinearGradient(stops: [
                            .init(color: .clear, location: 0.24),
                            .init(color: .white.opacity(0.46), location: 0.49),
                            .init(color: .white, location: 0.68),
                        ], startPoint: .top, endPoint: .bottom)
                    }
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0.65),
                        .init(color: Self.heroFloor.opacity(0.18), location: 0.83),
                        .init(color: Self.heroFloor.opacity(0.59), location: 0.94),
                        .init(color: Self.heroFloor, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                } else {
                    LinearGradient(stops: [
                        .init(color: .black.opacity(0.85), location: 0),
                        .init(color: .black.opacity(0.60), location: 0.36),
                        .init(color: .clear, location: 0.76),
                    ], startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.clear, .black.opacity(0.5)], startPoint: .center, endPoint: .bottom)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
    }
}

struct HeroStillPlate: View {
    let image: CGImage
    let viewport: CGSize
    let displayScale: CGFloat

    var body: some View {
        let frame = MovieStillBackdrop.heroFrame(pixels: CGSize(width: image.width, height: image.height),
                                                 viewport: viewport, displayScale: displayScale)
        let insetLeft = frame.minX > 0.5
        let insetBottom = frame.maxY < viewport.height - 0.5
        ZStack(alignment: .topLeading) {
            if insetLeft || insetBottom {
                let colors = Self.edgeColors(of: image)
                LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)
            }
            Image(decorative: image, scale: 1, orientation: .up)
                .renderingMode(.original).resizable().interpolation(.high)
                .frame(width: frame.width, height: frame.height)
                .mask {
                    if insetLeft {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .white, location: 0.30)],
                                       startPoint: .leading, endPoint: .trailing)
                    } else { Color.white }
                }
                .mask {
                    if insetBottom {
                        LinearGradient(stops: [.init(color: .white, location: 0.74),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    } else { Color.white }
                }
                .position(x: frame.midX, y: frame.midY)
        }
        .frame(width: viewport.width, height: viewport.height)
        .clipped()
    }

    private static func edgeColors(of image: CGImage) -> [Color] {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: space, bitmapInfo: info),
              let pixel = ctx.data?.assumingMemoryBound(to: UInt8.self) else {
            return [MovieStillBackdrop.heroFloor, MovieStillBackdrop.heroFloor]
        }
        let width = CGFloat(image.width), height = CGFloat(image.height)
        let regions = [CGRect(x: 0, y: 0, width: width * 0.10, height: height * 0.22),
                       CGRect(x: 0, y: height * 0.87, width: width, height: height * 0.13)]
        ctx.interpolationQuality = .medium
        return regions.map { region in
            guard let strip = image.cropping(to: region.integral) else { return MovieStillBackdrop.heroFloor }
            ctx.draw(strip, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return Color(.sRGB, red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
        }
    }
}
