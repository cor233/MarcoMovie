// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation
import ImageIO
import MarcoTVCore
import SwiftUI

enum ArtworkRole: Hashable { case poster, backdrop, clearLogo }

struct ArtworkFilmID: Hashable {
    let site: String
    let videoID: String
    let title: String
}

struct ArtworkRequest: Hashable {
    let url: URL?
    private let headers: [String: String]
    var role: ArtworkRole = .poster
    var film: ArtworkFilmID?
    var maxPixelSize: Int?

    init(url: URL?, site: CmsSite? = nil, role: ArtworkRole = .poster, film: ArtworkFilmID? = nil) {
        self.url = url
        self.role = role
        self.film = film
        headers = MovieArtwork.catalogHeaders(for: url, site: site)
    }

    init(poster: String, site: CmsSite?) {
        self.init(url: MovieArtwork.sourceURL(poster, base: site?.api ?? ""), site: site)
    }

    var httpRequest: URLRequest? {
        guard let url, var request = MovieArtwork.anonymousImageRequest(url) else { return nil }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return request
    }

    var source: Self {
        var key = self
        key.maxPixelSize = nil
        return key
    }

    func sized(for viewportWidth: CGFloat, displayScale: CGFloat) -> Self {
        var request = self
        // Group neighboring sizes to avoid re-decoding on minor geometry changes.
        let maximum = role == .backdrop ? 3840 : 1280
        let requested = max(1, min(CGFloat(maximum), viewportWidth * displayScale))
        request.maxPixelSize = min(maximum, Int(ceil(requested / 64)) * 64)
        return request
    }
}

private final class ImageCacheKey: NSObject {
    let request: ArtworkRequest
    init(_ request: ArtworkRequest) { self.request = request }
    override var hash: Int { request.hashValue }
    override func isEqual(_ object: Any?) -> Bool { request == (object as? ImageCacheKey)?.request }
}

@MainActor
final class PosterImageLoader: ObservableObject {
    private static let decoded: NSCache<ImageCacheKey, CGImage> = {
        let cache = NSCache<ImageCacheKey, CGImage>()
        cache.totalCostLimit = 80 * 1024 * 1024
        return cache
    }()
    private static let sharedDownloader: ArtworkDownloader = {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.timeoutIntervalForRequest = 12
        return ArtworkDownloader(configuration: config, redirect: { MovieArtwork.redirectImage($0, $1, $2) })
    }()

    private var activeRequest: ArtworkRequest?
    private var revision: UInt = 0
    private var loading: Task<Void, Never>?
    private let downloader: ArtworkDownloader
    init(session: URLSession? = nil) {
        downloader = session.map { ArtworkDownloader(configuration: $0.configuration,
                                                     redirect: { MovieArtwork.redirectImage($0, $1, $2) }) } ?? Self.sharedDownloader
    }

    @Published private var current: (ArtworkRequest, CGImage)?

    func image(for request: ArtworkRequest) -> CGImage? {
        if let (key, image) = current, key == request { return image }
        return Self.decoded.object(forKey: ImageCacheKey(request))
    }

    /// Only the latest caller owns this loader, even if focus leaves and immediately
    /// returns to the same URL. A retiring view can cancel only its own transfer.
    @discardableResult
    func load(_ key: ArtworkRequest) async -> Bool {
        guard !Task.isCancelled else { return false }
        loading?.cancel()
        loading = nil
        revision &+= 1
        let attempt = revision
        activeRequest = key
        if let (old, _) = current, old != key { current = nil }
        guard let url = key.url, image(for: key) == nil else { return true }
        let task = Task { await self.fetch(key, url: url) }
        loading = task
        await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        guard revision == attempt else { return false }
        loading = nil
        return !task.isCancelled && !Task.isCancelled
    }

    private func fetch(_ key: ArtworkRequest, url: URL) async {
        do {
            let data: Data
            if url.scheme == "mmemby-image" {
                data = try await MediaLibraryClient.imageData(for: url)
            } else {
                guard let request = key.httpRequest else { return }
                data = try await downloader.data(for: request)
            }
            try Task.checkCancellation()
            guard let image = await Self.decode(data, role: key.role, maxPixelSize: key.maxPixelSize),
                  !Task.isCancelled, activeRequest == key else { return }
            Self.decoded.setObject(image, forKey: ImageCacheKey(key), cost: image.bytesPerRow * image.height)
            current = (key, image)
        } catch {
            // Each view renders its current title or ambient background while artwork is unavailable.
        }
    }

    func load(_ request: ArtworkRequest, onUnsuitable: ((ArtworkRequest) -> Void)?) async {
        guard await load(request), !Task.isCancelled, activeRequest == request,
              request.url != nil, let onUnsuitable else { return }
        if let image = image(for: request) {
            if request.role == .backdrop, let limit = request.maxPixelSize, image.width + 63 < limit {
                onUnsuitable(request.source)
            }
        } else {
            onUnsuitable(request.source)
        }
    }

    nonisolated static func decode(_ data: Data, role: ArtworkRole, maxPixelSize: Int? = nil) async -> CGImage? {
        guard data.count <= ArtworkDownloader.maximumBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else { return nil }
        let roleLimit = role == .backdrop ? 3840 : 1280
        var sampleWidth = max(1, min(maxPixelSize ?? roleLimit, roleLimit))
        if role == .backdrop {
            let ratio = Double(width) / Double(height)
            let standard = width >= 1280 && height >= 720 && abs(ratio - 16.0 / 9.0) <= 0.035
            let fullWidthCinema = width >= 3840 && height >= 1440 && (1.8...2.67).contains(ratio)
            guard standard || fullWidthCinema else { return nil }
            if fullWidthCinema && !standard {
                // Keep the HD/4K screen height for cinema masters. The same thumbnail
                // can then fill both the short Discover stage and full-screen detail.
                sampleWidth = Int(ceil(Double(sampleWidth) * 9 / 16 * ratio))
            }
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), sampleWidth),
            kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        if role == .clearLogo {
            // Alpha metadata alone also describes fully opaque PNGs. Sample actual pixel coverage.
            let sampleWidth = 96
            let sampleHeight = 48
            let bounds = CGRect(x: 0, y: 0, width: sampleWidth, height: sampleHeight)
            let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            guard let ctx = CGContext(data: nil, width: sampleWidth, height: sampleHeight, bitsPerComponent: 8,
                                      bytesPerRow: sampleWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: bitmapInfo),
                  let bytes = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
            ctx.clear(bounds)
            ctx.draw(image, in: bounds)
            var clear = 0
            var ink = 0
            let pixelCount = sampleWidth * sampleHeight
            for offset in stride(from: 3, to: pixelCount * 4, by: 4) {
                if bytes[offset] < 24 { clear += 1 }
                if bytes[offset] > 96 { ink += 1 }
            }
            guard clear > pixelCount / 50, ink > pixelCount / 100 else { return nil }
        }
        return image
    }
}

struct ArtworkImage<Content: View>: View {
    let request: ArtworkRequest
    let placeholder: ArtworkRequest?
    let onUnsuitable: ((ArtworkRequest) -> Void)?
    @ViewBuilder let content: (CGImage?) -> Content
    @StateObject private var loader = PosterImageLoader()

    init(request: ArtworkRequest, placeholder: ArtworkRequest? = nil,
         onUnsuitable: ((ArtworkRequest) -> Void)? = nil, @ViewBuilder content: @escaping (CGImage?) -> Content) {
        self.request = request
        self.placeholder = placeholder
        self.onUnsuitable = onUnsuitable
        self.content = content
    }

    var body: some View {
        ZStack {
            // A missing image can produce an EmptyView. Keep a concrete view mounted so
            // the initial fetch and later changes of request always have a task owner.
            Color.clear.frame(width: 0, height: 0).accessibilityHidden(true)
            content(loader.image(for: request) ?? placeholder.flatMap { loader.image(for: $0) })
        }
        .task(id: request) {
            await loader.load(request, onUnsuitable: onUnsuitable)
        }
    }
}
