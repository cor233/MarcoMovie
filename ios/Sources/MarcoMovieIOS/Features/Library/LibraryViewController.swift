// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Apple Settings-Style Personal Center ("我的"), Real Media Libraries & Viewing Asset Hubs

import ImageIO
import MarcoIOSCore
import PhotosUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Formatting & Grouping Helpers

private func formatHistoryClock(_ ms: Int) -> String {
    let total = max(0, ms) / 1000
    let h = total / 3600
    let m = (total % 3600) / 60
    let s = total % 60
    if h > 0 {
        return String(format: "%d:%02d:%02d", h, m, s)
    }
    return String(format: "%d:%02d", m, s)
}

private func historyCardSubtitle(_ item: WatchHistoryItem) -> String {
    let epTrim = item.episode.trimmingCharacters(in: .whitespacesAndNewlines)
    let ep = epTrim.isEmpty ? "第 \(item.index + 1) 集" : epTrim
    if item.complete {
        return "\(ep) · 已看完"
    }
    if item.position > 0 {
        return "\(ep) · 看到 \(formatHistoryClock(item.position))"
    }
    return ep
}

private func makeLibraryEmptyStateView(symbol: String, title: String, subtitle: String) -> UIView {
    let container = UIView()
    let stack = UIStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .vertical
    stack.spacing = 10
    stack.alignment = .center

    let icon = UIImageView(image: MarcoSymbols.image(
        symbol,
        pointSize: 38,
        weight: .regular,
        hierarchicalColor: MarcoColors.tertiaryText
    ))
    icon.contentMode = .scaleAspectFit

    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = MarcoTypography.sectionHeader
    titleLabel.textColor = MarcoColors.primaryText
    titleLabel.textAlignment = .center

    let subLabel = UILabel()
    subLabel.text = subtitle
    subLabel.font = MarcoTypography.body
    subLabel.textColor = MarcoColors.secondaryText
    subLabel.textAlignment = .center
    subLabel.numberOfLines = 0

    stack.addArrangedSubview(icon)
    stack.addArrangedSubview(titleLabel)
    stack.addArrangedSubview(subLabel)
    container.addSubview(stack)
    NSLayoutConstraint.activate([
        stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
        stack.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -36),
        stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 32),
        stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -32),
        stack.widthAnchor.constraint(lessThanOrEqualToConstant: 360),
    ])
    return container
}

private struct LibraryDownloadGroup: Hashable {
    let key: String
    let title: String
    let poster: String
    let siteKey: String
    let siteName: String
    let isPrivate: Bool
    let tasks: [DownloadTask]

    var episodeCount: Int { tasks.count }
    var completedCount: Int { tasks.filter { $0.status == .completed }.count }
    var downloadingCount: Int { tasks.filter { $0.status == .downloading }.count }
    var queuedCount: Int { tasks.filter { $0.status == .queued }.count }
    var pausedCount: Int { tasks.filter { $0.status == .paused }.count }
    var failedCount: Int { tasks.filter { $0.status == .failed }.count }
    var hasActive: Bool { downloadingCount + queuedCount > 0 }
    var allCompleted: Bool { !tasks.isEmpty && completedCount == tasks.count }

    var lineNames: [String] {
        var seen: [String] = []
        for t in tasks {
            let clean = t.lineName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty && !seen.contains(clean) {
                seen.append(clean)
            }
        }
        return seen
    }

    var meanProgress: Double {
        guard !tasks.isEmpty else { return 0 }
        let total = tasks.reduce(0.0) { acc, t in
            acc + (t.status == .completed ? 1.0 : min(max(t.progress, 0), 1))
        }
        return min(max(total / Double(tasks.count), 0), 1)
    }

    var completedBytes: Int64 {
        tasks
            .filter { $0.status == .completed }
            .reduce(0) { $0 + max($1.totalBytes, $1.receivedBytes) }
    }

    var aggregateStatusText: String {
        let total = episodeCount
        let done = completedCount
        if allCompleted {
            if completedBytes > 0 {
                let sz = ByteCountFormatter.string(fromByteCount: completedBytes, countStyle: .file)
                return "已完成 \(done)/\(total) 集 · \(sz)"
            }
            return "已完成 \(done)/\(total) 集 · 可离线播放"
        }
        let pct = Int((meanProgress * 100).rounded())
        var parts: [String] = []
        if downloadingCount > 0 {
            parts.append("下载中")
        } else if queuedCount > 0 {
            parts.append("等待中")
        } else if pausedCount > 0 {
            parts.append("已暂停")
        }
        parts.append("已完成 \(done)/\(total) 集")
        parts.append("\(pct)%")
        if failedCount > 0 {
            parts.append("\(failedCount) 集失败")
        }
        return parts.joined(separator: " · ")
    }

    static func buildGroups(from tasks: [DownloadTask]) -> [LibraryDownloadGroup] {
        var order: [String] = []
        var buckets: [String: [DownloadTask]] = [:]

        for task in tasks {
            let groupKey = identityKey(for: task)
            if buckets[groupKey] == nil {
                order.append(groupKey)
                buckets[groupKey] = [task]
            } else {
                buckets[groupKey]?.append(task)
            }
        }

        return order.compactMap { key -> LibraryDownloadGroup? in
            guard let rawTasks = buckets[key], !rawTasks.isEmpty else { return nil }
            let sorted = rawTasks.sorted { a, b in
                if a.lineName != b.lineName { return a.lineName < b.lineName }
                if a.episodeIndex != b.episodeIndex { return a.episodeIndex < b.episodeIndex }
                return a.createdAt < b.createdAt
            }
            let lead = sorted[0]
            let isPriv = sorted.contains(where: { $0.isPrivate })
            let poster = isPriv ? "" : (sorted.first(where: { !$0.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })?.poster ?? "")
            let resolvedSiteKey = lead.sourceKey.isEmpty ? lead.siteKey : lead.sourceKey
            return LibraryDownloadGroup(
                key: key,
                title: lead.title.isEmpty ? "未命名影片" : lead.title,
                poster: poster,
                siteKey: resolvedSiteKey,
                siteName: lead.siteName,
                isPrivate: isPriv,
                tasks: sorted
            )
        }
    }

    private static func identityKey(for task: DownloadTask) -> String {
        let priv = task.isPrivate ? "priv" : "pub"
        let subId = task.subscriptionId.trimmingCharacters(in: .whitespacesAndNewlines)
        let siteKey = task.sourceKey.isEmpty ? task.siteKey : task.sourceKey
        let siteApi = task.sourceApi.isEmpty ? task.siteApi : task.sourceApi
        let vid = task.videoId.trimmingCharacters(in: .whitespacesAndNewlines)
        if !vid.isEmpty {
            return "v|\(priv)|\(subId)|\(task.siteType)|\(siteApi)|\(siteKey)|\(vid)"
        }
        let title = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty {
            return "t|\(priv)|\(subId)|\(task.siteType)|\(siteApi)|\(siteKey)|\(title)"
        }
        return "u|\(task.id)"
    }
}

// MARK: - Procedural Cinephile Preset Avatar Artwork Renderer

private enum MineAvatarArtworkRenderer {
    private struct CacheKey: Hashable {
        let presetId: String
        let dimension: Int
        let scaleTenths: Int
    }

    @MainActor
    private static var cache: [CacheKey: UIImage] = [:]

    private static let customAvatarCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 16
        return cache
    }()

    static func invalidateCustomAvatarCache() {
        customAvatarCache.removeAllObjects()
    }

    static func displayName(for presetId: String) -> String {
        switch presetId {
        case "cinema_prism": return "光棱影院"
        case "film_reel": return "胶片卷轴"
        case "neon_director": return "霓虹导演"
        case "starlight_cat": return "星夜影猫"
        case "retro_projector": return "复古放映"
        case "midnight_owl": return "午夜猫头鹰"
        default: return "光棱影院"
        }
    }

    private static func fileModificationTimestamp(for url: URL) -> Int64 {
        if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
           let date = values.contentModificationDate
        {
            return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let date = attrs[.modificationDate] as? Date
        {
            return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
        }
        return 0
    }

    private static func decodeDownsampledAvatar(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        if let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) {
            let downsampleOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize),
            ]
            if let cgThumb = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) {
                return UIImage(cgImage: cgThumb)
            }
        }
        return UIImage(contentsOfFile: url.path)
    }

    @MainActor
    static func loadDisplayAvatar(
        for profile: UserProfile,
        storage: IOSStorageManager,
        pointSize: CGFloat = 66
    ) -> UIImage {
        if let customUrl = storage.customAvatarFileURL() {
            let scale = max(UIScreen.main.scale, 2.0)
            let targetSize = max(64, (pointSize * scale).rounded())
            let mtime = fileModificationTimestamp(for: customUrl)
            let cacheKey = "\(customUrl.path)|\(mtime)|\(Int(targetSize))" as NSString
            if let cached = customAvatarCache.object(forKey: cacheKey) {
                return cached
            }
            if let decoded = decodeDownsampledAvatar(at: customUrl, maxPixelSize: targetSize) {
                customAvatarCache.setObject(decoded, forKey: cacheKey)
                return decoded
            }
        }
        return presetImage(for: profile.presetAvatarId, pointSize: pointSize)
    }

    static func centerSquareCroppedJpegData(from image: UIImage, targetSize: CGFloat = 512) -> Data? {
        let srcSize = image.size
        guard srcSize.width > 0, srcSize.height > 0 else { return nil }
        let scale = max(targetSize / srcSize.width, targetSize / srcSize.height)
        let drawW = srcSize.width * scale
        let drawH = srcSize.height * scale
        let drawRect = CGRect(
            x: (targetSize - drawW) * 0.5,
            y: (targetSize - drawH) * 0.5,
            width: drawW,
            height: drawH
        )
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSize, height: targetSize), format: format)
        let square = renderer.image { _ in
            UIColor.black.setFill()
            UIRectFill(CGRect(x: 0, y: 0, width: targetSize, height: targetSize))
            image.draw(in: drawRect)
        }
        return square.jpegData(compressionQuality: 0.88)
    }

    @MainActor
    static func presetImage(for rawPresetId: String, pointSize: CGFloat = 66) -> UIImage {
        let presetId = UserProfile.presetAvatarIds.contains(rawPresetId) ? rawPresetId : "cinema_prism"
        let scale = max(UIScreen.main.scale, 2.0)
        let dim = max(Int(pointSize.rounded()), 44)
        let key = CacheKey(presetId: presetId, dimension: dim, scaleTenths: Int((scale * 10).rounded()))
        if let cached = cache[key] {
            return cached
        }

        let size = CGSize(width: CGFloat(dim), height: CGFloat(dim))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false

        let rendered = UIGraphicsImageRenderer(size: size, format: format).image { ctxHolder in
            let cg = ctxHolder.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let w = rect.width
            let h = rect.height
            cg.setAllowsAntialiasing(true)
            cg.setShouldAntialias(true)

            let circleClip = UIBezierPath(ovalIn: rect).cgPath
            cg.addPath(circleClip)
            cg.clip()

            let (c1, c2): (UIColor, UIColor) = {
                switch presetId {
                case "cinema_prism":
                    return (
                        UIColor(red: 0.14, green: 0.36, blue: 0.92, alpha: 1.0),
                        UIColor(red: 0.44, green: 0.18, blue: 0.84, alpha: 1.0)
                    )
                case "film_reel":
                    return (
                        UIColor(red: 0.92, green: 0.56, blue: 0.14, alpha: 1.0),
                        UIColor(red: 0.72, green: 0.28, blue: 0.12, alpha: 1.0)
                    )
                case "neon_director":
                    return (
                        UIColor(red: 0.10, green: 0.14, blue: 0.28, alpha: 1.0),
                        UIColor(red: 0.40, green: 0.14, blue: 0.58, alpha: 1.0)
                    )
                case "starlight_cat":
                    return (
                        UIColor(red: 0.12, green: 0.18, blue: 0.44, alpha: 1.0),
                        UIColor(red: 0.24, green: 0.44, blue: 0.78, alpha: 1.0)
                    )
                case "retro_projector":
                    return (
                        UIColor(red: 0.82, green: 0.24, blue: 0.32, alpha: 1.0),
                        UIColor(red: 0.94, green: 0.52, blue: 0.20, alpha: 1.0)
                    )
                case "midnight_owl":
                    return (
                        UIColor(red: 0.08, green: 0.32, blue: 0.38, alpha: 1.0),
                        UIColor(red: 0.12, green: 0.52, blue: 0.48, alpha: 1.0)
                    )
                default:
                    return (
                        UIColor(red: 0.14, green: 0.36, blue: 0.92, alpha: 1.0),
                        UIColor(red: 0.44, green: 0.18, blue: 0.84, alpha: 1.0)
                    )
                }
            }()

            if let grad = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [c1.cgColor, c2.cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                cg.drawLinearGradient(
                    grad,
                    start: CGPoint(x: 0, y: 0),
                    end: CGPoint(x: w, y: h),
                    options: []
                )
            }

            // Subtle upper-left studio sheen
            if let sheen = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(),
                colors: [UIColor.white.withAlphaComponent(0.28).cgColor, UIColor.white.withAlphaComponent(0.0).cgColor] as CFArray,
                locations: [0.0, 1.0]
            ) {
                let pt = CGPoint(x: w * 0.28, y: h * 0.22)
                cg.drawRadialGradient(sheen, startCenter: pt, startRadius: 0, endCenter: pt, endRadius: w * 0.58, options: [])
            }

            switch presetId {
            case "cinema_prism":
                // Sculpted luminous glass prism + refracted light ribbon
                let beam = CGMutablePath()
                beam.move(to: CGPoint(x: w * 0.50, y: h * 0.48))
                beam.addLine(to: CGPoint(x: w * 0.96, y: h * 0.32))
                beam.addLine(to: CGPoint(x: w * 0.96, y: h * 0.64))
                beam.closeSubpath()
                cg.setFillColor(UIColor(red: 0.50, green: 0.94, blue: 1.0, alpha: 0.32).cgColor)
                cg.addPath(beam)
                cg.fillPath()

                let tri = CGMutablePath()
                tri.move(to: CGPoint(x: w * 0.50, y: h * 0.20))
                tri.addLine(to: CGPoint(x: w * 0.77, y: h * 0.74))
                tri.addLine(to: CGPoint(x: w * 0.23, y: h * 0.74))
                tri.closeSubpath()
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.withAlphaComponent(0.28).cgColor)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor)
                cg.addPath(tri)
                cg.fillPath()
                cg.restoreGState()

                let inner = CGMutablePath()
                inner.move(to: CGPoint(x: w * 0.50, y: h * 0.34))
                inner.addLine(to: CGPoint(x: w * 0.65, y: h * 0.66))
                inner.addLine(to: CGPoint(x: w * 0.35, y: h * 0.66))
                inner.closeSubpath()
                cg.setFillColor(UIColor(red: 0.22, green: 0.44, blue: 0.96, alpha: 0.36).cgColor)
                cg.addPath(inner)
                cg.fillPath()

            case "film_reel":
                // Classic golden cinema reel with 5 sprocket holes
                let outerRect = CGRect(x: w * 0.18, y: h * 0.18, width: w * 0.64, height: h * 0.64)
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.28).cgColor)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.94).cgColor)
                cg.fillEllipse(in: outerRect)
                cg.restoreGState()

                let center = CGPoint(x: w * 0.5, y: h * 0.5)
                let orbit = w * 0.19
                let holeR = w * 0.068
                cg.setFillColor(c2.cgColor)
                for idx in 0..<5 {
                    let angle = (CGFloat(idx) * 2.0 * .pi / 5.0) - (.pi * 0.5)
                    let hx = center.x + cos(angle) * orbit
                    let hy = center.y + sin(angle) * orbit
                    cg.fillEllipse(in: CGRect(x: hx - holeR, y: hy - holeR, width: holeR * 2, height: holeR * 2))
                }
                let hubR = w * 0.055
                cg.setFillColor(c1.cgColor)
                cg.fillEllipse(in: CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2))

            case "neon_director":
                // Sleek director clapperboard with luminous cyan/pink slate stripes
                let boardRect = CGRect(x: w * 0.20, y: h * 0.38, width: w * 0.60, height: h * 0.38)
                let boardPath = UIBezierPath(roundedRect: boardRect, cornerRadius: w * 0.07).cgPath
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.withAlphaComponent(0.35).cgColor)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.94).cgColor)
                cg.addPath(boardPath)
                cg.fillPath()
                cg.restoreGState()

                cg.saveGState()
                cg.translateBy(x: w * 0.22, y: h * 0.34)
                cg.rotate(by: -0.16)
                let bar = UIBezierPath(roundedRect: CGRect(x: 0, y: -h * 0.10, width: w * 0.58, height: h * 0.12), cornerRadius: w * 0.03).cgPath
                cg.setFillColor(UIColor(red: 0.32, green: 0.90, blue: 1.0, alpha: 0.95).cgColor)
                cg.addPath(bar)
                cg.fillPath()
                cg.restoreGState()

                let play = CGMutablePath()
                play.move(to: CGPoint(x: w * 0.44, y: h * 0.47))
                play.addLine(to: CGPoint(x: w * 0.60, y: h * 0.57))
                play.addLine(to: CGPoint(x: w * 0.44, y: h * 0.67))
                play.closeSubpath()
                cg.setFillColor(UIColor(red: 0.40, green: 0.16, blue: 0.62, alpha: 0.90).cgColor)
                cg.addPath(play)
                cg.fillPath()

            case "starlight_cat":
                // Minimalist movie-buff cat silhouette under twinkling stars
                cg.setFillColor(UIColor(red: 1.0, green: 0.92, blue: 0.62, alpha: 0.90).cgColor)
                for star in [CGPoint(x: 0.24, y: 0.26), CGPoint(x: 0.76, y: 0.22), CGPoint(x: 0.80, y: 0.40)] {
                    let sr = w * 0.032
                    cg.fillEllipse(in: CGRect(x: w * star.x - sr, y: h * star.y - sr, width: sr * 2, height: sr * 2))
                }

                let cat = CGMutablePath()
                cat.move(to: CGPoint(x: w * 0.30, y: h * 0.46))
                cat.addLine(to: CGPoint(x: w * 0.33, y: h * 0.26))
                cat.addLine(to: CGPoint(x: w * 0.45, y: h * 0.38))
                cat.addLine(to: CGPoint(x: w * 0.55, y: h * 0.38))
                cat.addLine(to: CGPoint(x: w * 0.67, y: h * 0.26))
                cat.addLine(to: CGPoint(x: w * 0.70, y: h * 0.46))
                cat.addCurve(to: CGPoint(x: w * 0.50, y: h * 0.76), control1: CGPoint(x: w * 0.76, y: h * 0.64), control2: CGPoint(x: w * 0.66, y: h * 0.76))
                cat.addCurve(to: CGPoint(x: w * 0.30, y: h * 0.46), control1: CGPoint(x: w * 0.34, y: h * 0.76), control2: CGPoint(x: w * 0.24, y: h * 0.64))
                cat.closeSubpath()
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.28).cgColor)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.95).cgColor)
                cg.addPath(cat)
                cg.fillPath()
                cg.restoreGState()

                cg.setFillColor(c1.cgColor)
                let eyeR = w * 0.038
                cg.fillEllipse(in: CGRect(x: w * 0.41 - eyeR, y: h * 0.54 - eyeR, width: eyeR * 2, height: eyeR * 2))
                cg.fillEllipse(in: CGRect(x: w * 0.59 - eyeR, y: h * 0.54 - eyeR, width: eyeR * 2, height: eyeR * 2))

            case "retro_projector":
                // Vintage dual-spool cinema projector + bright light cone
                let cone = CGMutablePath()
                cone.move(to: CGPoint(x: w * 0.64, y: h * 0.54))
                cone.addLine(to: CGPoint(x: w * 0.96, y: h * 0.36))
                cone.addLine(to: CGPoint(x: w * 0.96, y: h * 0.76))
                cone.closeSubpath()
                cg.setFillColor(UIColor(red: 1.0, green: 0.95, blue: 0.72, alpha: 0.42).cgColor)
                cg.addPath(cone)
                cg.fillPath()

                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.26).cgColor)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.95).cgColor)
                cg.fillEllipse(in: CGRect(x: w * 0.22, y: h * 0.22, width: w * 0.22, height: h * 0.22))
                cg.fillEllipse(in: CGRect(x: w * 0.45, y: h * 0.24, width: w * 0.20, height: h * 0.20))
                let body = UIBezierPath(roundedRect: CGRect(x: w * 0.22, y: h * 0.44, width: w * 0.42, height: h * 0.26), cornerRadius: w * 0.06).cgPath
                cg.addPath(body)
                cg.fillPath()
                let lens = UIBezierPath(roundedRect: CGRect(x: w * 0.61, y: h * 0.49, width: w * 0.11, height: h * 0.16), cornerRadius: w * 0.03).cgPath
                cg.addPath(lens)
                cg.fillPath()
                cg.restoreGState()

                cg.setFillColor(c1.cgColor)
                cg.fillEllipse(in: CGRect(x: w * 0.29, y: h * 0.29, width: w * 0.08, height: h * 0.08))
                cg.fillEllipse(in: CGRect(x: w * 0.51, y: h * 0.30, width: w * 0.08, height: h * 0.08))

            case "midnight_owl":
                // Nocturnal cinema owl with glowing golden eyes under crescent moon
                cg.setFillColor(UIColor(red: 1.0, green: 0.90, blue: 0.54, alpha: 0.92).cgColor)
                cg.fillEllipse(in: CGRect(x: w * 0.68, y: h * 0.16, width: w * 0.16, height: h * 0.16))
                cg.setFillColor(c1.cgColor)
                cg.fillEllipse(in: CGRect(x: w * 0.73, y: h * 0.14, width: w * 0.15, height: h * 0.15))

                let owlBody = UIBezierPath(roundedRect: CGRect(x: w * 0.26, y: h * 0.30, width: w * 0.48, height: h * 0.48), cornerRadius: w * 0.22).cgPath
                cg.saveGState()
                cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.28).cgColor)
                cg.setFillColor(UIColor.white.withAlphaComponent(0.94).cgColor)
                cg.addPath(owlBody)
                cg.fillPath()
                cg.restoreGState()

                let eyeBgR = w * 0.088
                cg.setFillColor(c1.cgColor)
                cg.fillEllipse(in: CGRect(x: w * 0.40 - eyeBgR, y: h * 0.48 - eyeBgR, width: eyeBgR * 2, height: eyeBgR * 2))
                cg.fillEllipse(in: CGRect(x: w * 0.60 - eyeBgR, y: h * 0.48 - eyeBgR, width: eyeBgR * 2, height: eyeBgR * 2))
                let pupilR = w * 0.044
                cg.setFillColor(UIColor(red: 1.0, green: 0.80, blue: 0.24, alpha: 1.0).cgColor)
                cg.fillEllipse(in: CGRect(x: w * 0.40 - pupilR, y: h * 0.48 - pupilR, width: pupilR * 2, height: pupilR * 2))
                cg.fillEllipse(in: CGRect(x: w * 0.60 - pupilR, y: h * 0.48 - pupilR, width: pupilR * 2, height: pupilR * 2))

                let beak = CGMutablePath()
                beak.move(to: CGPoint(x: w * 0.50, y: h * 0.53))
                beak.addLine(to: CGPoint(x: w * 0.55, y: h * 0.60))
                beak.addLine(to: CGPoint(x: w * 0.45, y: h * 0.60))
                beak.closeSubpath()
                cg.setFillColor(UIColor(red: 0.96, green: 0.62, blue: 0.16, alpha: 1.0).cgColor)
                cg.addPath(beak)
                cg.fillPath()

            default:
                break
            }
        }

        let finalImage = rendered.withRenderingMode(.alwaysOriginal)
        cache[key] = finalImage
        return finalImage
    }
}

// MARK: - Preset Avatar Visual Picker Sheet

private final class PresetAvatarPickerCell: UICollectionViewCell {
    static let reuseIdentifier = "PresetAvatarPickerCell"

    private let ringView = UIView()
    private let avatarImageView = UIImageView()
    private let checkBadge = UIImageView()
    private let nameLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        ringView.translatesAutoresizingMaskIntoConstraints = false
        ringView.layer.cornerRadius = 39
        ringView.layer.cornerCurve = .continuous
        ringView.layer.borderWidth = 2.5
        ringView.layer.borderColor = UIColor.clear.cgColor
        contentView.addSubview(ringView)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.layer.cornerRadius = 35
        avatarImageView.layer.cornerCurve = .continuous
        avatarImageView.clipsToBounds = true
        ringView.addSubview(avatarImageView)

        checkBadge.translatesAutoresizingMaskIntoConstraints = false
        checkBadge.image = MarcoSymbols.image("checkmark.circle.fill", pointSize: 18, weight: .bold, hierarchicalColor: MarcoColors.accentTint)
        checkBadge.backgroundColor = MarcoColors.canvasBackground
        checkBadge.applyContinuousCorners(10)
        checkBadge.isHidden = true
        contentView.addSubview(checkBadge)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = MarcoTypography.caption
        nameLabel.textColor = MarcoColors.primaryText
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 1
        contentView.addSubview(nameLabel)

        NSLayoutConstraint.activate([
            ringView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            ringView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            ringView.widthAnchor.constraint(equalToConstant: 78),
            ringView.heightAnchor.constraint(equalToConstant: 78),

            avatarImageView.centerXAnchor.constraint(equalTo: ringView.centerXAnchor),
            avatarImageView.centerYAnchor.constraint(equalTo: ringView.centerYAnchor),
            avatarImageView.widthAnchor.constraint(equalToConstant: 70),
            avatarImageView.heightAnchor.constraint(equalToConstant: 70),

            checkBadge.trailingAnchor.constraint(equalTo: ringView.trailingAnchor, constant: 1),
            checkBadge.bottomAnchor.constraint(equalTo: ringView.bottomAnchor, constant: 1),
            checkBadge.widthAnchor.constraint(equalToConstant: 20),
            checkBadge.heightAnchor.constraint(equalToConstant: 20),

            nameLabel.topAnchor.constraint(equalTo: ringView.bottomAnchor, constant: 6),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(presetId: String, selected: Bool) {
        avatarImageView.image = MineAvatarArtworkRenderer.presetImage(for: presetId, pointSize: 70)
        nameLabel.text = MineAvatarArtworkRenderer.displayName(for: presetId)
        ringView.layer.borderColor = selected ? MarcoColors.accentTint.cgColor : UIColor.clear.cgColor
        checkBadge.isHidden = !selected
        nameLabel.textColor = selected ? MarcoColors.accentTint : MarcoColors.primaryText
    }
}

private final class PresetAvatarPickerViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegate {
    private let presets = UserProfile.presetAvatarIds
    private let selectedPresetId: String
    private let hasCustomPhoto: Bool
    private let onSelect: (String) -> Void
    private var collectionView: UICollectionView!

    init(selectedPresetId: String, hasCustomPhoto: Bool, onSelect: @escaping (String) -> Void) {
        self.selectedPresetId = selectedPresetId
        self.hasCustomPhoto = hasCustomPhoto
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "选择预设影迷头像"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(closeTapped)
        )

        let layout = UICollectionViewCompositionalLayout { _, _ in
            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / 3.0), heightDimension: .absolute(108))
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(108)),
                subitem: item,
                count: 3
            )
            group.interItemSpacing = .fixed(12)
            let sec = NSCollectionLayoutSection(group: group)
            sec.interGroupSpacing = 14
            sec.contentInsets = NSDirectionalEdgeInsets(top: 18, leading: 16, bottom: 20, trailing: 16)
            return sec
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(PresetAvatarPickerCell.self, forCellWithReuseIdentifier: PresetAvatarPickerCell.reuseIdentifier)
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        presets.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: PresetAvatarPickerCell.reuseIdentifier,
            for: indexPath
        ) as! PresetAvatarPickerCell
        let id = presets[indexPath.item]
        cell.configure(presetId: id, selected: !hasCustomPhoto && id == selectedPresetId)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        MarcoHaptics.selection()
        let chosen = presets[indexPath.item]
        dismiss(animated: true) { [onSelect] in
            onSelect(chosen)
        }
    }
}

// MARK: - History 2:3 Poster Wall Cell

private final class HistoryPosterWallCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "HistoryPosterWallCell"

    private let posterContainer = UIView()
    private let posterImageView = UIImageView()
    private let placeholderIcon = UIImageView()
    private let scrimView = MarcoScrimOverlayView(
        colors: [UIColor.clear, UIColor.black.withAlphaComponent(0.72)],
        locations: [0.42, 1.0]
    )
    private let episodeBadgeLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var currentProgressFraction: CGFloat = 0
    private var currentItemKey: String = ""
    private var hasLoadedRealArtwork: Bool = false
    private var needsArtworkReload: Bool = false
    private var isLoadingArtwork: Bool = false
    private var lastConfig: (item: WatchHistoryItem, headers: [String: String], isPrivate: Bool)?

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    private var imageToken: PosterImageLoadToken?

    var zoomSourceView: UIView { posterContainer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        posterContainer.translatesAutoresizingMaskIntoConstraints = false
        posterContainer.backgroundColor = MarcoColors.posterPlaceholderBase
        posterContainer.applyContinuousCorners(MarcoRadii.poster)
        posterContainer.applyHairlineBorder()
        contentView.addSubview(posterContainer)

        posterImageView.translatesAutoresizingMaskIntoConstraints = false
        posterImageView.contentMode = .scaleAspectFill
        posterImageView.clipsToBounds = true
        posterContainer.addSubview(posterImageView)

        placeholderIcon.translatesAutoresizingMaskIntoConstraints = false
        placeholderIcon.image = MarcoSymbols.image("film", pointSize: 24, weight: .regular, hierarchicalColor: MarcoColors.tertiaryText)
        placeholderIcon.contentMode = .scaleAspectFit
        posterContainer.addSubview(placeholderIcon)

        scrimView.translatesAutoresizingMaskIntoConstraints = false
        posterContainer.addSubview(scrimView)

        episodeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        episodeBadgeLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        episodeBadgeLabel.textColor = UIColor(white: 1.0, alpha: 0.94)
        episodeBadgeLabel.lineBreakMode = .byTruncatingTail
        posterContainer.addSubview(episodeBadgeLabel)

        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.backgroundColor = UIColor(white: 1.0, alpha: 0.30)
        progressTrack.applyContinuousCorners(1.75)
        posterContainer.addSubview(progressTrack)

        progressFill.translatesAutoresizingMaskIntoConstraints = true
        progressFill.backgroundColor = UIColor(white: 1.0, alpha: 0.95)
        progressFill.applyContinuousCorners(1.75)
        progressTrack.addSubview(progressFill)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(subtitleLabel)

        let aspect = posterContainer.heightAnchor.constraint(equalTo: posterContainer.widthAnchor, multiplier: 1.5)
        aspect.priority = UILayoutPriority(999)

        NSLayoutConstraint.activate([
            posterContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            posterContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            posterContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspect,

            posterImageView.topAnchor.constraint(equalTo: posterContainer.topAnchor),
            posterImageView.leadingAnchor.constraint(equalTo: posterContainer.leadingAnchor),
            posterImageView.trailingAnchor.constraint(equalTo: posterContainer.trailingAnchor),
            posterImageView.bottomAnchor.constraint(equalTo: posterContainer.bottomAnchor),

            scrimView.topAnchor.constraint(equalTo: posterContainer.topAnchor),
            scrimView.leadingAnchor.constraint(equalTo: posterContainer.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: posterContainer.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: posterContainer.bottomAnchor),

            placeholderIcon.centerXAnchor.constraint(equalTo: posterContainer.centerXAnchor),
            placeholderIcon.centerYAnchor.constraint(equalTo: posterContainer.centerYAnchor),

            progressTrack.leadingAnchor.constraint(equalTo: posterContainer.leadingAnchor, constant: 8),
            progressTrack.trailingAnchor.constraint(equalTo: posterContainer.trailingAnchor, constant: -8),
            progressTrack.bottomAnchor.constraint(equalTo: posterContainer.bottomAnchor, constant: -8),
            progressTrack.heightAnchor.constraint(equalToConstant: 3.5),

            episodeBadgeLabel.leadingAnchor.constraint(equalTo: posterContainer.leadingAnchor, constant: 8),
            episodeBadgeLabel.trailingAnchor.constraint(equalTo: posterContainer.trailingAnchor, constant: -8),
            episodeBadgeLabel.bottomAnchor.constraint(equalTo: progressTrack.topAnchor, constant: -4),

            titleLabel.topAnchor.constraint(equalTo: posterContainer.bottomAnchor, constant: 7),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 1),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -1),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateProgressFillFrame()
    }

    private func updateProgressFillFrame() {
        let trackBounds = progressTrack.bounds
        guard !progressTrack.isHidden, trackBounds.width > 0, trackBounds.height > 0 else {
            progressFill.frame = .zero
            return
        }
        let clamped = min(max(currentProgressFraction, 0), 1)
        progressFill.frame = CGRect(x: 0, y: 0, width: trackBounds.width * clamped, height: trackBounds.height)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        currentItemKey = ""
        hasLoadedRealArtwork = false
        needsArtworkReload = false
        isLoadingArtwork = false
        lastConfig = nil
        currentProgressFraction = 0
        progressFill.frame = .zero
        posterImageView.image = nil
        placeholderIcon.isHidden = false
    }

    func configure(item: WatchHistoryItem, headers: [String: String], isPrivate: Bool) {
        let expectedKey = "\(item.key)|\(item.poster)|\(isPrivate ? 1 : 0)"
        let preserveExistingArtwork = (currentItemKey == expectedKey) && hasLoadedRealArtwork && posterImageView.image != nil
        currentItemKey = expectedKey
        lastConfig = (item, headers, isPrivate)

        titleLabel.text = item.title
        subtitleLabel.text = historyCardSubtitle(item)

        let epTrim = item.episode.trimmingCharacters(in: .whitespacesAndNewlines)
        episodeBadgeLabel.text = epTrim.isEmpty ? "第 \(item.index + 1) 集" : epTrim

        let fraction = item.complete ? 1.0 : min(max(item.progressFraction, 0.0), 1.0)
        let showBar = item.duration > 0 && fraction > 0
        progressTrack.isHidden = !showBar
        currentProgressFraction = showBar ? CGFloat(max(fraction, 0.04)) : 0
        updateProgressFillFrame()

        imageToken?.cancel()
        imageToken = nil
        isLoadingArtwork = false
        placeholderIcon.isHidden = true

        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: item.poster,
            headers: headers,
            isPrivate: isPrivate,
            title: item.title,
            maxPixelDimension: 480
        ) {
            posterImageView.image = cached
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            return
        }

        if preserveExistingArtwork {
            needsArtworkReload = false
            return
        }

        hasLoadedRealArtwork = false
        needsArtworkReload = true

        posterImageView.image = PosterImageLoader.makeStudioPlaceholder(
            title: item.title,
            subtitle: item.episode,
            seed: item.key,
            aspectRatio: 2.0 / 3.0,
            includeText: false
        )

        if !item.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !item.title.isEmpty {
            isLoadingArtwork = true
            imageToken = PosterImageLoader.shared.loadImage(
                urlString: item.poster,
                headers: headers,
                isPrivate: isPrivate,
                title: item.title,
                maxPixelDimension: 480
            ) { [weak self] img in
                guard let self = self, self.currentItemKey == expectedKey else { return }
                self.isLoadingArtwork = false
                if let img = img {
                    self.hasLoadedRealArtwork = true
                    self.needsArtworkReload = false
                    self.posterImageView.image = img
                } else if !self.hasLoadedRealArtwork {
                    self.needsArtworkReload = true
                    self.posterImageView.image = PosterImageLoader.makeStudioPlaceholder(
                        title: item.title,
                        subtitle: item.episode,
                        seed: item.key,
                        aspectRatio: 2.0 / 3.0,
                        includeText: true
                    )
                }
            }
        }
    }

    func reloadArtworkIfNeeded(force: Bool = false) {
        guard needsArtworkReload,
              !hasLoadedRealArtwork,
              let cfg = lastConfig,
              currentItemKey == "\(cfg.item.key)|\(cfg.item.poster)|\(cfg.isPrivate ? 1 : 0)"
        else {
            return
        }
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: cfg.item.poster,
            headers: cfg.headers,
            isPrivate: cfg.isPrivate,
            title: cfg.item.title,
            maxPixelDimension: 480
        ) {
            imageToken?.cancel()
            imageToken = nil
            isLoadingArtwork = false
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            posterImageView.image = cached
            return
        }
        if !force && isLoadingArtwork {
            return
        }
        configure(item: cfg.item, headers: cfg.headers, isPrivate: cfg.isPrivate)
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: posterContainer)))
    }
}

// MARK: - Collapsible Download Series & Episode Cells

private final class DownloadSeriesHeaderCell: UICollectionViewCell {
    static let reuseIdentifier = "DownloadSeriesHeaderCell"

    private let card = UIView()
    private let posterImageView = UIImageView()
    private let countBadgeLabel = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let progressBar = UIProgressView(progressViewStyle: .default)
    private let statusLabel = UILabel()
    private let trailingActionsStack = UIStackView()
    private let toggleAllButton = UIButton(type: .system)
    private let deleteAllButton = UIButton(type: .system)
    private let chevronView = UIImageView()
    private var imageToken: PosterImageLoadToken?

    var onToggleAll: (() -> Void)?
    var onDeleteAll: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.cardSurface
        card.applyContinuousCorners(MarcoRadii.card)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        posterImageView.translatesAutoresizingMaskIntoConstraints = false
        posterImageView.backgroundColor = MarcoColors.posterPlaceholderBase
        posterImageView.contentMode = .scaleAspectFill
        posterImageView.applyContinuousCorners(8)
        card.addSubview(posterImageView)

        countBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        countBadgeLabel.font = UIFont.systemFont(ofSize: 10, weight: .bold)
        countBadgeLabel.textColor = .white
        countBadgeLabel.backgroundColor = MarcoColors.accentTint
        countBadgeLabel.textAlignment = .center
        countBadgeLabel.applyContinuousCorners(8)
        countBadgeLabel.layer.borderWidth = 1.5
        countBadgeLabel.layer.borderColor = MarcoColors.cardSurface.cgColor
        card.addSubview(countBadgeLabel)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.bodySemibold
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        card.addSubview(titleLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = MarcoTypography.caption
        metaLabel.textColor = MarcoColors.secondaryText
        metaLabel.numberOfLines = 1
        card.addSubview(metaLabel)

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.trackTintColor = MarcoColors.subtleFill
        card.addSubview(progressBar)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = MarcoTypography.badge
        statusLabel.numberOfLines = 1
        card.addSubview(statusLabel)

        toggleAllButton.translatesAutoresizingMaskIntoConstraints = false
        toggleAllButton.addTarget(self, action: #selector(handleToggleAll), for: .touchUpInside)

        deleteAllButton.translatesAutoresizingMaskIntoConstraints = false
        deleteAllButton.setImage(
            MarcoSymbols.image("trash", pointSize: 15, weight: .medium, hierarchicalColor: MarcoColors.tertiaryText),
            for: .normal
        )
        deleteAllButton.accessibilityLabel = "删除整部剧集"
        deleteAllButton.addTarget(self, action: #selector(handleDeleteAll), for: .touchUpInside)

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = MarcoSymbols.image(
            "chevron.right",
            pointSize: 13,
            weight: .semibold,
            hierarchicalColor: MarcoColors.tertiaryText
        )
        chevronView.contentMode = .scaleAspectFit

        trailingActionsStack.translatesAutoresizingMaskIntoConstraints = false
        trailingActionsStack.axis = .horizontal
        trailingActionsStack.spacing = 4
        trailingActionsStack.alignment = .center
        trailingActionsStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingActionsStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingActionsStack.addArrangedSubview(toggleAllButton)
        trailingActionsStack.addArrangedSubview(deleteAllButton)
        trailingActionsStack.addArrangedSubview(chevronView)
        card.addSubview(trailingActionsStack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            posterImageView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            posterImageView.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            posterImageView.widthAnchor.constraint(equalToConstant: 44),
            posterImageView.heightAnchor.constraint(equalToConstant: 62),

            countBadgeLabel.trailingAnchor.constraint(equalTo: posterImageView.trailingAnchor, constant: 4),
            countBadgeLabel.bottomAnchor.constraint(equalTo: posterImageView.bottomAnchor, constant: 4),
            countBadgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 20),
            countBadgeLabel.heightAnchor.constraint(equalToConstant: 16),

            trailingActionsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            trailingActionsStack.centerYAnchor.constraint(equalTo: card.centerYAnchor),

            chevronView.widthAnchor.constraint(equalToConstant: 14),
            chevronView.heightAnchor.constraint(equalToConstant: 14),
            deleteAllButton.widthAnchor.constraint(equalToConstant: 32),
            deleteAllButton.heightAnchor.constraint(equalToConstant: 32),
            toggleAllButton.widthAnchor.constraint(equalToConstant: 34),
            toggleAllButton.heightAnchor.constraint(equalToConstant: 34),

            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
            titleLabel.leadingAnchor.constraint(equalTo: posterImageView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingActionsStack.leadingAnchor, constant: -8),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingActionsStack.leadingAnchor, constant: -8),

            progressBar.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 8),
            progressBar.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: trailingActionsStack.leadingAnchor, constant: -10),

            statusLabel.topAnchor.constraint(equalTo: progressBar.bottomAnchor, constant: 5),
            statusLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingActionsStack.leadingAnchor, constant: -8),
            statusLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        posterImageView.image = nil
    }

    func configure(group: LibraryDownloadGroup, headers: [String: String], expanded: Bool) {
        titleLabel.text = group.title
        countBadgeLabel.text = " \(group.episodeCount) "

        var metaParts = group.lineNames
        metaParts.append("共 \(group.episodeCount) 集")
        if group.isPrivate { metaParts.append("隐私隔离") }
        metaLabel.text = metaParts.joined(separator: " · ")

        let failedOnly = group.failedCount > 0 && !group.hasActive
        let tint: UIColor = group.allCompleted
            ? MarcoColors.success
            : (failedOnly ? MarcoColors.destructive : MarcoColors.accentTint)
        progressBar.progressTintColor = tint
        progressBar.setProgress(Float(group.meanProgress), animated: false)

        statusLabel.text = group.aggregateStatusText
        statusLabel.textColor = group.allCompleted ? MarcoColors.success : (failedOnly ? MarcoColors.destructive : MarcoColors.secondaryText)

        toggleAllButton.isHidden = group.allCompleted
        if !group.allCompleted {
            let sym = group.hasActive ? "pause.circle.fill" : "arrow.clockwise.circle.fill"
            toggleAllButton.setImage(
                MarcoSymbols.image(sym, pointSize: 22, weight: .medium, hierarchicalColor: MarcoColors.accentTint),
                for: .normal
            )
            toggleAllButton.accessibilityLabel = group.hasActive ? "全部暂停" : "全部继续"
        }

        chevronView.transform = expanded ? CGAffineTransform(rotationAngle: .pi / 2) : .identity

        imageToken?.cancel()
        imageToken = nil

        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: group.poster,
            headers: headers,
            isPrivate: group.isPrivate,
            title: group.title
        ) {
            posterImageView.image = cached
            return
        }

        posterImageView.image = PosterImageLoader.makeStudioPlaceholder(
            title: group.title,
            subtitle: group.siteName,
            seed: group.key,
            aspectRatio: 2.0 / 3.0,
            includeText: false
        )
        if !group.poster.isEmpty || !group.title.isEmpty {
            imageToken = PosterImageLoader.shared.loadImage(
                urlString: group.poster,
                headers: headers,
                isPrivate: group.isPrivate,
                title: group.title
            ) { [weak self] img in
                guard let self = self, let img = img else { return }
                self.posterImageView.image = img
            }
        }
    }

    @objc private func handleToggleAll() {
        MarcoHaptics.selection()
        onToggleAll?()
    }

    @objc private func handleDeleteAll() {
        MarcoHaptics.warning()
        onDeleteAll?()
    }
}

private final class DownloadEpisodeRowCell: UICollectionViewCell {
    static let reuseIdentifier = "DownloadEpisodeRowCell"

    private let card = UIView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let progressBar = UIProgressView(progressViewStyle: .default)
    private let actionButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)

    var onActionTapped: (() -> Void)?
    var onDeleteTapped: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.elevatedSurface
        card.applyContinuousCorners(12)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText

        progressBar.translatesAutoresizingMaskIntoConstraints = false
        progressBar.progressTintColor = MarcoColors.accentTint
        progressBar.trackTintColor = MarcoColors.subtleFill

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.titleLabel?.font = MarcoTypography.badge
        actionButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        actionButton.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.12)
        actionButton.applyContinuousCorners(8)
        actionButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.addTarget(self, action: #selector(handleAction), for: .touchUpInside)

        deleteButton.translatesAutoresizingMaskIntoConstraints = false
        deleteButton.setImage(
            MarcoSymbols.image("trash", pointSize: 13.5, weight: .medium, hierarchicalColor: MarcoColors.destructive),
            for: .normal
        )
        deleteButton.addTarget(self, action: #selector(handleDelete), for: .touchUpInside)

        card.addSubview(titleLabel)
        card.addSubview(subtitleLabel)
        card.addSubview(progressBar)
        card.addSubview(actionButton)
        card.addSubview(deleteButton)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            deleteButton.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            deleteButton.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            deleteButton.widthAnchor.constraint(equalToConstant: 28),
            deleteButton.heightAnchor.constraint(equalToConstant: 28),

            actionButton.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            actionButton.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -6),

            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -8),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -8),

            progressBar.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 7),
            progressBar.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: actionButton.leadingAnchor, constant: -10),
            progressBar.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
        ])
    }

    func configure(task: DownloadTask) {
        titleLabel.text = task.episodeName.isEmpty ? task.title : task.episodeName
        let pct = Int((min(max(task.progress, 0), 1) * 100).rounded())
        progressBar.setProgress(Float(min(max(task.progress, 0), 1)), animated: false)
        progressBar.progressTintColor = task.status == .completed
            ? MarcoColors.success
            : (task.status == .failed ? MarcoColors.destructive : MarcoColors.accentTint)

        let bytes = max(task.receivedBytes, task.totalBytes)
        let sizeSuffix = bytes > 0 ? " · \(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file))" : ""

        let statusText: String
        let buttonTitle: String
        switch task.status {
        case .completed:
            statusText = "已完成\(sizeSuffix)"
            buttonTitle = "离线播放"
        case .downloading:
            statusText = "缓存中 \(pct)%\(sizeSuffix)"
            buttonTitle = "暂停"
        case .queued:
            statusText = "排队等待中"
            buttonTitle = "暂停"
        case .paused:
            statusText = "已暂停 \(pct)%"
            buttonTitle = "继续"
        case .failed:
            statusText = task.error.isEmpty ? "下载失败" : task.error
            buttonTitle = "重试"
        }
        subtitleLabel.text = statusText
        actionButton.setTitle(buttonTitle, for: .normal)
    }

    @objc private func handleAction() {
        MarcoHaptics.selection()
        onActionTapped?()
    }

    @objc private func handleDelete() {
        MarcoHaptics.warning()
        onDeleteTapped?()
    }
}

// MARK: - Pushed Sub-Page 1: Favorites Collection View Controller

public final class FavoritesCollectionViewController: UIViewController,
    UICollectionViewDelegate,
    UICollectionViewDataSourcePrefetching {

    private let store: AppStateStore
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, FavoriteItem>!
    private var needsDataRefresh = false
    private var hasLoadedInitialData = false
    private var networkObserver: NSObjectProtocol?
    private var artworkResolveObserver: NSObjectProtocol?

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = networkObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = artworkResolveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "我的收藏"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        setupCollectionView()
        configureDataSource()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoPrivacyDidChange, object: nil)
        networkObserver = nc.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadVisibleArtworkIfNeeded()
            }
        }
        artworkResolveObserver = nc.addObserver(
            forName: .marcoPosterArtworkDidResolve,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded, self.view.window != nil else { return }
                self.reloadVisibleArtworkIfNeeded()
            }
        }
        hasLoadedInitialData = true
        needsDataRefresh = false
        reloadFavorites()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if needsDataRefresh || !hasLoadedInitialData {
            hasLoadedInitialData = true
            needsDataRefresh = false
            reloadFavorites()
        }
        reloadVisibleArtworkIfNeeded()
    }

    private func reloadVisibleArtworkIfNeeded() {
        guard isViewLoaded, let cv = collectionView else { return }
        for cell in cv.visibleCells {
            if let posterCell = cell as? PosterCardCell {
                posterCell.reloadArtworkIfNeeded()
            } else if let landscapeCell = cell as? LandscapeCardCell {
                landscapeCell.reloadArtworkIfNeeded()
            }
        }
    }

    @objc private func handleStateChanged() {
        if viewIfLoaded?.window == nil {
            needsDataRefresh = true
            return
        }
        needsDataRefresh = false
        reloadFavorites()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass {
            collectionView?.collectionViewLayout.invalidateLayout()
        }
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, env in
            guard let self = self else { return nil }
            let isRegular = env.traitCollection.horizontalSizeClass == .regular
            let margin = MarcoSpacing.horizontalMargin(for: env.traitCollection)
            let availW = max(env.container.effectiveContentSize.width - margin * 2, 300)
            let density = self.store.storage.preferences().gridDensity
            let baseCompactCols = density == "comfortable" ? 2 : 3
            let baseRegularCols = density == "compact" ? 6 : (density == "comfortable" ? 4 : 5)
            let cols = isRegular ? max(4, min(6, Int(availW / 162), baseRegularCols)) : baseCompactCols
            let spacing: CGFloat = isRegular ? 16 : 12
            let itemW = (availW - spacing * CGFloat(cols - 1)) / CGFloat(cols)
            let itemH = itemW * 1.5 + 66

            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(cols)), heightDimension: .absolute(itemH))
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(itemH)),
                subitem: item,
                count: cols
            )
            group.interItemSpacing = .fixed(spacing)
            let sec = NSCollectionLayoutSection(group: group)
            sec.interGroupSpacing = 18
            sec.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: margin, bottom: 24, trailing: margin)
            return sec
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(PosterCardCell.self, forCellWithReuseIdentifier: PosterCardCell.reuseIdentifier)
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Int, FavoriteItem>(collectionView: collectionView) { [weak self] cv, ip, fav in
            guard let self = self else { return nil }
            let cell = cv.dequeueReusableCell(withReuseIdentifier: PosterCardCell.reuseIdentifier, for: ip) as! PosterCardCell
            let isPriv = self.store.isPrivacySpaceUnlocked || self.store.config.isPrivateSiteKey(fav.site)
            let subtitleMode = self.store.storage.preferences().cardSubtitleMode
            cell.configure(with: PosterCardModel(
                id: fav.key,
                title: fav.title,
                subtitle: self.subtitleText(for: fav, mode: subtitleMode),
                badge: self.store.isPrivacySpaceUnlocked && isPriv ? "私密" : nil,
                posterURL: fav.poster,
                headers: self.store.headers(forSiteKey: fav.site),
                isPrivate: isPriv
            ))
            return cell
        }
    }

    private func subtitleText(for fav: FavoriteItem, mode: String) -> String? {
        let trimmedRemarks = fav.remarks.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case "none":
            return nil
        case "site":
            if let resolved = store.storage.resolveSite(matching: fav.site, in: store.visibleAvailableSites()) {
                let siteName = resolved.name.trimmingCharacters(in: .whitespacesAndNewlines)
                if !siteName.isEmpty { return siteName }
            }
            return fav.site.isEmpty ? (trimmedRemarks.isEmpty ? nil : trimmedRemarks) : fav.site
        default:
            return trimmedRemarks.isEmpty ? nil : trimmedRemarks
        }
    }

    @objc private func reloadFavorites() {
        let items: [FavoriteItem]
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            items = SimulatorDemoFixtures.favorites
        } else if store.isPrivacySpaceUnlocked {
            items = store.storage.privateFavorites()
        } else {
            items = store.storage.favorites().filter { !store.config.isPrivateSiteKey($0.site) }
        }
        #else
        if store.isPrivacySpaceUnlocked {
            items = store.storage.privateFavorites()
        } else {
            items = store.storage.favorites().filter { !store.config.isPrivateSiteKey($0.site) }
        }
        #endif

        var snapshot = NSDiffableDataSourceSnapshot<Int, FavoriteItem>()
        snapshot.appendSections([0])
        snapshot.appendItems(items, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)

        collectionView.backgroundView = items.isEmpty
            ? makeLibraryEmptyStateView(
                symbol: "heart.slash",
                title: "暂无收藏片单",
                subtitle: "在影片详情页轻点「收藏」，您喜爱的影视作品将在此以海报墙展示。"
            )
            : nil
    }

    public func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let fav = dataSource.itemIdentifier(for: ip) else { continue }
            PosterImageLoader.shared.prefetch(
                urlString: fav.poster,
                headers: store.headers(forSiteKey: fav.site),
                isPrivate: store.isPrivacySpaceUnlocked || store.config.isPrivateSiteKey(fav.site),
                title: fav.title
            )
        }
    }

    public func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let fav = dataSource.itemIdentifier(for: ip) else { continue }
            PosterImageLoader.shared.cancelPrefetch(
                urlString: fav.poster,
                headers: store.headers(forSiteKey: fav.site),
                isPrivate: store.isPrivacySpaceUnlocked || store.config.isPrivateSiteKey(fav.site)
            )
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let fav = dataSource.itemIdentifier(for: indexPath) else { return }
        MarcoHaptics.selection()
        let cell = collectionView.cellForItem(at: indexPath) as? PosterCardCell
        openFavorite(fav, sourceView: cell?.zoomSourceView)
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let fav = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let openAction = UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { _ in
                let cell = collectionView.cellForItem(at: indexPath) as? PosterCardCell
                self?.openFavorite(fav, sourceView: cell?.zoomSourceView)
            }
            let removeAction = UIAction(title: "取消收藏", image: UIImage(systemName: "heart.slash"), attributes: .destructive) { _ in
                self?.removeFavorite(fav)
            }
            return UIMenu(title: fav.title, children: [openAction, removeAction])
        }
    }

    private func openFavorite(_ fav: FavoriteItem, sourceView: UIView?) {
        let site = store.storage.resolveSite(matching: fav.site, in: store.visibleAvailableSites())
            ?? AppStateStore.makeSyntheticPlaybackSite(
                key: fav.site,
                name: "收藏片源",
                isPrivate: store.isPrivacySpaceUnlocked
            )
        var video = CmsVideo(id: fav.id, title: fav.title, poster: fav.poster, remarks: fav.remarks)
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode,
           let demoVideo = SimulatorDemoFixtures.videos.first(where: { $0.id == fav.id })
        {
            video = demoVideo
        }
        #endif
        let detail = VideoDetailViewController(store: store, site: site, video: video, autoResumeHistory: nil)
        MarcoZoomTransitionHelper.push(detail, on: navigationController, from: { [weak sourceView] in sourceView })
    }

    private func removeFavorite(_ fav: FavoriteItem) {
        if store.isPrivacySpaceUnlocked {
            let privFavs = store.storage.privateFavorites()
            store.storage.savePrivateFavorites(privFavs.filter { $0.key != fav.key })
            NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        } else {
            store.storage.removeFavorite(site: fav.site, id: fav.id)
            store.notifyMutatedPublicData()
        }
    }
}

// MARK: - Pushed Sub-Page 2: Watch History List / Poster Wall View Controller

public final class WatchHistoryListViewController: UIViewController,
    UICollectionViewDelegate,
    UICollectionViewDataSourcePrefetching {

    private let store: AppStateStore
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, WatchHistoryItem>!
    private var needsDataRefresh = false
    private var hasLoadedInitialData = false

    private let undoToastGlass = MarcoGlassSurfaceView(style: .chrome, cornerRadius: MarcoRadii.card)
    private let undoToastLabel = UILabel()
    private let undoToastButton = UIButton(type: .system)
    private var lastDeletedHistory: WatchHistoryItem?
    private var undoHideTask: Task<Void, Never>?
    private var networkObserver: NSObjectProtocol?
    private var artworkResolveObserver: NSObjectProtocol?

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        undoHideTask?.cancel()
        if let observer = networkObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = artworkResolveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "观影记录"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        setupCollectionView()
        setupUndoToastBar()
        configureDataSource()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoPrivacyDidChange, object: nil)
        networkObserver = nc.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadVisibleArtworkIfNeeded(force: true)
            }
        }
        artworkResolveObserver = nc.addObserver(
            forName: .marcoPosterArtworkDidResolve,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded, self.view.window != nil else { return }
                self.reloadVisibleArtworkIfNeeded()
            }
        }
        hasLoadedInitialData = true
        needsDataRefresh = false
        reloadHistory()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if needsDataRefresh || !hasLoadedInitialData {
            hasLoadedInitialData = true
            needsDataRefresh = false
            reloadHistory()
        }
        reloadVisibleArtworkIfNeeded()
    }

    private func reloadVisibleArtworkIfNeeded(force: Bool = false) {
        guard isViewLoaded, let cv = collectionView else { return }
        for cell in cv.visibleCells {
            if let historyCell = cell as? HistoryPosterWallCell {
                historyCell.reloadArtworkIfNeeded(force: force)
            } else if let posterCell = cell as? PosterCardCell {
                posterCell.reloadArtworkIfNeeded()
            }
        }
    }

    @objc private func handleStateChanged() {
        if viewIfLoaded?.window == nil {
            needsDataRefresh = true
            return
        }
        needsDataRefresh = false
        reloadHistory()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass {
            collectionView?.collectionViewLayout.invalidateLayout()
        }
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] _, env in
            guard let self = self else { return nil }
            let isRegular = env.traitCollection.horizontalSizeClass == .regular
            let margin = MarcoSpacing.horizontalMargin(for: env.traitCollection)
            let availW = max(env.container.effectiveContentSize.width - margin * 2, 300)
            let density = self.store.storage.preferences().gridDensity
            let baseCompactCols = density == "comfortable" ? 2 : 3
            let baseRegularCols = density == "compact" ? 6 : (density == "comfortable" ? 4 : 5)
            let cols = isRegular ? max(4, min(6, Int(availW / 162), baseRegularCols)) : baseCompactCols
            let spacing: CGFloat = isRegular ? 16 : 12
            let itemW = (availW - spacing * CGFloat(cols - 1)) / CGFloat(cols)
            let itemH = itemW * 1.5 + 48

            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(cols)), heightDimension: .absolute(itemH))
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(itemH)),
                subitem: item,
                count: cols
            )
            group.interItemSpacing = .fixed(spacing)
            let sec = NSCollectionLayoutSection(group: group)
            sec.interGroupSpacing = 18
            sec.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: margin, bottom: 24, trailing: margin)
            return sec
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.register(HistoryPosterWallCell.self, forCellWithReuseIdentifier: HistoryPosterWallCell.reuseIdentifier)
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupUndoToastBar() {
        undoToastGlass.translatesAutoresizingMaskIntoConstraints = false
        undoToastGlass.isHidden = true
        undoToastGlass.alpha = 0
        view.addSubview(undoToastGlass)

        undoToastLabel.translatesAutoresizingMaskIntoConstraints = false
        undoToastLabel.font = MarcoTypography.cardTitle
        undoToastLabel.textColor = MarcoColors.primaryText
        undoToastLabel.numberOfLines = 1
        undoToastGlass.contentView.addSubview(undoToastLabel)

        undoToastButton.translatesAutoresizingMaskIntoConstraints = false
        undoToastButton.setTitle("撤销删除", for: .normal)
        undoToastButton.titleLabel?.font = MarcoTypography.bodySemibold
        undoToastButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        undoToastButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        undoToastButton.addTarget(self, action: #selector(handleUndoDelete), for: .touchUpInside)
        undoToastGlass.contentView.addSubview(undoToastButton)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            undoToastGlass.centerXAnchor.constraint(equalTo: guide.centerXAnchor),
            undoToastGlass.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 18),
            undoToastGlass.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -18),
            undoToastGlass.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            undoToastGlass.heightAnchor.constraint(equalToConstant: 48),
            undoToastGlass.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -16),

            undoToastLabel.leadingAnchor.constraint(equalTo: undoToastGlass.contentView.leadingAnchor, constant: 16),
            undoToastLabel.centerYAnchor.constraint(equalTo: undoToastGlass.contentView.centerYAnchor),
            undoToastLabel.trailingAnchor.constraint(lessThanOrEqualTo: undoToastButton.leadingAnchor, constant: -12),

            undoToastButton.trailingAnchor.constraint(equalTo: undoToastGlass.contentView.trailingAnchor, constant: -16),
            undoToastButton.centerYAnchor.constraint(equalTo: undoToastGlass.contentView.centerYAnchor),
        ])
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Int, WatchHistoryItem>(collectionView: collectionView) { [weak self] cv, ip, hist in
            guard let self = self else { return nil }
            let cell = cv.dequeueReusableCell(withReuseIdentifier: HistoryPosterWallCell.reuseIdentifier, for: ip) as! HistoryPosterWallCell
            cell.configure(
                item: hist,
                headers: self.store.headers(forSiteKey: hist.site),
                isPrivate: self.store.isPrivacySpaceUnlocked || self.store.config.isPrivateSiteKey(hist.site)
            )
            return cell
        }
    }

    @objc private func reloadHistory() {
        let items = store.visibleWatchHistory()
        var snapshot = NSDiffableDataSourceSnapshot<Int, WatchHistoryItem>()
        snapshot.appendSections([0])
        snapshot.appendItems(items, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)

        if !items.isEmpty && !store.isSimulatorDemoMode {
            let clearItem = UIBarButtonItem(title: "清空", style: .plain, target: self, action: #selector(confirmClearAll))
            clearItem.tintColor = MarcoColors.destructive
            navigationItem.rightBarButtonItem = clearItem
        } else {
            navigationItem.rightBarButtonItem = nil
        }

        collectionView.backgroundView = items.isEmpty
            ? makeLibraryEmptyStateView(
                symbol: "clock",
                title: "暂无观影记录",
                subtitle: "播放任意影片后，观看进度与续播断点将自动记录在这里。"
            )
            : nil
    }

    public func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let hist = dataSource.itemIdentifier(for: ip) else { continue }
            PosterImageLoader.shared.prefetch(
                urlString: hist.poster,
                headers: store.headers(forSiteKey: hist.site),
                isPrivate: store.isPrivacySpaceUnlocked || store.config.isPrivateSiteKey(hist.site),
                title: hist.title,
                maxPixelDimension: 480
            )
        }
    }

    public func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for ip in indexPaths {
            guard let hist = dataSource.itemIdentifier(for: ip) else { continue }
            PosterImageLoader.shared.cancelPrefetch(
                urlString: hist.poster,
                headers: store.headers(forSiteKey: hist.site),
                isPrivate: store.isPrivacySpaceUnlocked || store.config.isPrivateSiteKey(hist.site)
            )
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let hist = dataSource.itemIdentifier(for: indexPath) else { return }
        MarcoHaptics.selection()
        let cell = collectionView.cellForItem(at: indexPath) as? HistoryPosterWallCell
        openHistory(hist, autoResume: true, sourceView: cell?.zoomSourceView)
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let hist = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let cell = collectionView.cellForItem(at: indexPath) as? HistoryPosterWallCell
            let resumeAction = UIAction(title: "继续播放", image: UIImage(systemName: "play.fill")) { _ in
                self?.openHistory(hist, autoResume: true, sourceView: cell?.zoomSourceView)
            }
            let detailAction = UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { _ in
                self?.openHistory(hist, autoResume: false, sourceView: cell?.zoomSourceView)
            }
            let deleteAction = UIAction(title: "删除记录", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                self?.deleteHistoryWithUndo(hist)
            }
            return UIMenu(title: hist.title, children: [resumeAction, detailAction, deleteAction])
        }
    }

    private func openHistory(_ hist: WatchHistoryItem, autoResume: Bool, sourceView: UIView?) {
        let site = store.storage.resolveSite(matching: hist.site, in: store.visibleAvailableSites())
            ?? AppStateStore.makeSyntheticPlaybackSite(
                key: hist.site,
                name: "续播片源",
                isPrivate: store.isPrivacySpaceUnlocked
            )
        var video = CmsVideo(id: hist.id, title: hist.title, poster: hist.poster)
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode,
           let demoVideo = SimulatorDemoFixtures.videos.first(where: { $0.id == hist.id })
        {
            video = demoVideo
        }
        #endif
        let detail = VideoDetailViewController(
            store: store,
            site: site,
            video: video,
            autoResumeHistory: autoResume ? hist : nil
        )
        MarcoZoomTransitionHelper.push(detail, on: navigationController, from: { [weak sourceView] in sourceView })
    }

    private func deleteHistoryWithUndo(_ hist: WatchHistoryItem) {
        lastDeletedHistory = hist
        store.storage.removeWatchHistory(site: hist.site, id: hist.id)
        if store.isPrivacySpaceUnlocked {
            NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        } else {
            store.notifyMutatedPublicData()
        }
        showUndoToast(for: hist.title)
    }

    private func showUndoToast(for title: String) {
        undoHideTask?.cancel()
        undoToastLabel.text = "已删除《\(title)》观看记录"
        undoToastGlass.isHidden = false
        undoToastGlass.transform = CGAffineTransform(translationX: 0, y: 14)
        UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
            self.undoToastGlass.alpha = 1
            self.undoToastGlass.transform = .identity
        }
        undoHideTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 4_500_000_000)
            guard !Task.isCancelled else { return }
            self?.hideUndoToast()
        }
    }

    private func hideUndoToast() {
        undoHideTask?.cancel()
        UIView.animate(
            withDuration: 0.20,
            animations: {
                self.undoToastGlass.alpha = 0
                self.undoToastGlass.transform = CGAffineTransform(translationX: 0, y: 10)
            },
            completion: { _ in
                self.undoToastGlass.isHidden = true
                self.undoToastGlass.transform = .identity
            }
        )
    }

    @objc private func handleUndoDelete() {
        guard let item = lastDeletedHistory else { return }
        MarcoHaptics.success()
        lastDeletedHistory = nil
        hideUndoToast()
        store.storage.upsertWatchHistory(item)
        if store.isPrivacySpaceUnlocked {
            NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        } else {
            store.notifyMutatedPublicData()
        }
    }

    @objc private func confirmClearAll() {
        let alert = UIAlertController(
            title: "清空观影记录",
            message: "确认清空所有观看记录与续播进度？此操作不可撤销。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            self.store.storage.clearWatchHistory()
            if self.store.isPrivacySpaceUnlocked {
                NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
            } else {
                self.store.notifyMutatedPublicData()
            }
        })
        present(alert, animated: true)
    }
}

// MARK: - Pushed Sub-Page 3: Offline Downloads Manager View Controller

public final class DownloadsManagerViewController: UIViewController, UICollectionViewDelegate {
    private enum DownloadItem: Hashable {
        case seriesHeader(LibraryDownloadGroup, Bool)
        case episode(DownloadTask)
    }

    private let store: AppStateStore
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, DownloadItem>!
    private var cachedDownloads: [DownloadTask] = []
    private var expandedSeriesKeys: Set<String> = []
    private var needsDataRefresh = false
    private var hasLoadedInitialData = false

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "离线下载管理"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        setupCollectionView()
        configureDataSource()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoDownloadsDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoPrivacyDidChange, object: nil)
        hasLoadedInitialData = true
        needsDataRefresh = false
        reloadDownloads()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if needsDataRefresh || !hasLoadedInitialData {
            hasLoadedInitialData = true
            needsDataRefresh = false
            reloadDownloads()
        }
    }

    @objc private func handleStateChanged() {
        if viewIfLoaded?.window == nil {
            needsDataRefresh = true
            return
        }
        needsDataRefresh = false
        reloadDownloads()
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { _, env in
            let margin = MarcoSpacing.horizontalMargin(for: env.traitCollection)
            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(88))
            )
            let group = NSCollectionLayoutGroup.vertical(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(88)),
                subitems: [item]
            )
            let sec = NSCollectionLayoutSection(group: group)
            sec.interGroupSpacing = 10
            sec.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: margin, bottom: 24, trailing: margin)
            return sec
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.register(DownloadSeriesHeaderCell.self, forCellWithReuseIdentifier: DownloadSeriesHeaderCell.reuseIdentifier)
        collectionView.register(DownloadEpisodeRowCell.self, forCellWithReuseIdentifier: DownloadEpisodeRowCell.reuseIdentifier)
        view.addSubview(collectionView)

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func headers(for group: LibraryDownloadGroup) -> [String: String] {
        if let taskHeaders = group.tasks.first?.headers, !taskHeaders.isEmpty {
            return taskHeaders
        }
        return store.headers(forSiteKey: group.siteKey)
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<Int, DownloadItem>(collectionView: collectionView) { [weak self] cv, ip, item in
            guard let self = self else { return nil }
            switch item {
            case .seriesHeader(let group, let expanded):
                let cell = cv.dequeueReusableCell(withReuseIdentifier: DownloadSeriesHeaderCell.reuseIdentifier, for: ip) as! DownloadSeriesHeaderCell
                cell.configure(group: group, headers: self.headers(for: group), expanded: expanded)
                cell.onToggleAll = { [weak self] in self?.toggleDownloadGroup(group) }
                cell.onDeleteAll = { [weak self] in self?.confirmDeleteDownloadGroup(group) }
                return cell
            case .episode(let task):
                let cell = cv.dequeueReusableCell(withReuseIdentifier: DownloadEpisodeRowCell.reuseIdentifier, for: ip) as! DownloadEpisodeRowCell
                cell.configure(task: task)
                cell.onActionTapped = { [weak self] in self?.handleDownloadAction(task) }
                cell.onDeleteTapped = { [weak self] in self?.confirmDeleteSingleDownload(task) }
                return cell
            }
        }
    }

    @objc private func reloadDownloads() {
        Task { [weak self] in
            guard let self = self else { return }
            #if DEBUG || targetEnvironment(simulator)
            if self.store.isSimulatorDemoMode {
                self.cachedDownloads = SimulatorDemoFixtures.downloads
                self.applySnapshot()
                return
            }
            #endif
            if self.store.isPrivacySpaceUnlocked {
                self.cachedDownloads = []
                self.applySnapshot()
                return
            }
            self.cachedDownloads = await self.store.downloadManager.allTasks(includePrivate: false)
            self.applySnapshot()
        }
    }

    private func applySnapshot() {
        let groups = LibraryDownloadGroup.buildGroups(from: cachedDownloads)
        var snapshot = NSDiffableDataSourceSnapshot<Int, DownloadItem>()
        snapshot.appendSections([0])
        var items: [DownloadItem] = []
        for group in groups {
            let expanded = expandedSeriesKeys.contains(group.key)
            items.append(.seriesHeader(group, expanded))
            if expanded {
                items.append(contentsOf: group.tasks.map { .episode($0) })
            }
        }
        snapshot.appendItems(items, toSection: 0)
        dataSource.apply(snapshot, animatingDifferences: false)

        let emptySubtitle = store.isPrivacySpaceUnlocked
            ? "隐私空间不展示外部正常空间的离线下载内容。"
            : "在影片详情页选择剧集离线缓存，同一剧集将自动折叠归组管理。"
        collectionView.backgroundView = groups.isEmpty
            ? makeLibraryEmptyStateView(
                symbol: "arrow.down.circle",
                title: "暂无离线下载",
                subtitle: emptySubtitle
            )
            : nil
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        MarcoHaptics.selection()
        switch item {
        case .seriesHeader(let group, _):
            if expandedSeriesKeys.contains(group.key) {
                expandedSeriesKeys.remove(group.key)
            } else {
                expandedSeriesKeys.insert(group.key)
            }
            applySnapshot()
        case .episode(let task):
            handleDownloadAction(task)
        }
    }

    private func toggleDownloadGroup(_ group: LibraryDownloadGroup) {
        let shouldPause = group.hasActive
        Task { [weak self] in
            guard let self = self else { return }
            for task in group.tasks {
                if shouldPause {
                    if task.isActive {
                        await self.store.downloadManager.pause(taskId: task.id)
                    }
                } else {
                    if task.status == .paused || task.status == .failed {
                        await self.store.downloadManager.resume(taskId: task.id)
                    }
                }
            }
            self.reloadDownloads()
        }
    }

    private func confirmDeleteDownloadGroup(_ group: LibraryDownloadGroup) {
        let alert = UIAlertController(
            title: "删除整部离线缓存",
            message: "将删除《\(group.title)》全部 \(group.episodeCount) 集缓存记录及本地媒体文件，确认删除？",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "删除整部", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            self.expandedSeriesKeys.remove(group.key)
            Task { [weak self] in
                guard let self = self else { return }
                for task in group.tasks {
                    await self.store.downloadManager.delete(taskId: task.id, removeFiles: true)
                }
                self.reloadDownloads()
            }
        })
        present(alert, animated: true)
    }

    private func confirmDeleteSingleDownload(_ task: DownloadTask) {
        let alert = UIAlertController(
            title: "删除单集缓存",
            message: "将移除《\(task.title)》\(task.episodeName) 的下载记录与本地文件，确认删除？",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            Task { [weak self] in
                guard let self = self else { return }
                await self.store.downloadManager.delete(taskId: task.id, removeFiles: true)
                self.reloadDownloads()
            }
        })
        present(alert, animated: true)
    }

    private func handleDownloadAction(_ task: DownloadTask) {
        switch task.status {
        case .completed:
            let ep = CmsEpisode(name: task.episodeName, url: task.filePath.isEmpty ? task.sourceUrl : task.filePath, headers: task.headers)
            let line = CmsLine(name: task.lineName.isEmpty ? "本地离线" : task.lineName, episodes: [ep])
            let video = CmsVideo(id: task.videoId, title: task.title, poster: task.poster, lines: [line])
            let site = task.sourceSite ?? AppStateStore.makeSyntheticPlaybackSite(key: task.siteKey, name: task.siteName, isPrivate: task.isPrivate)
            store.presentPlayer(from: self, video: video, site: site, lines: [line])
        case .downloading, .queued:
            Task { [weak self] in
                guard let self = self else { return }
                await self.store.downloadManager.pause(taskId: task.id)
                self.reloadDownloads()
            }
        case .paused, .failed:
            Task { [weak self] in
                guard let self = self else { return }
                await self.store.downloadManager.resume(taskId: task.id)
                self.reloadDownloads()
            }
        }
    }
}

// MARK: - Personal Center ("我的") InsetGrouped Table Cells

private final class MineProfileCardCell: UITableViewCell {
    static let reuseIdentifier = "MineProfileCardCell"

    private let avatarButton = UIButton(type: .custom)
    private let avatarImageView = UIImageView()
    private let cameraBadge = UIView()
    private let cameraIcon = UIImageView()

    private let textStack = UIStackView()
    private let nicknameLabel = UILabel()
    private let bioLabel = UILabel()
    private let chevronView = UIImageView()

    private let statsPillView = UIView()
    private let statsColumnsStack = UIStackView()
    private let favoritesCountLabel = UILabel()
    private let historyCountLabel = UILabel()
    private let mediaCountLabel = UILabel()

    var onAvatarTapped: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func makeStatColumn(countLabel: UILabel, caption: String) -> UIStackView {
        countLabel.font = MarcoTypography.monospacedDigits(size: 17, weight: .bold, textStyle: .headline)
        countLabel.textColor = MarcoColors.primaryText
        countLabel.textAlignment = .center
        countLabel.numberOfLines = 1
        countLabel.text = "0"

        let captionLabel = UILabel()
        captionLabel.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        captionLabel.textColor = MarcoColors.secondaryText
        captionLabel.textAlignment = .center
        captionLabel.numberOfLines = 1
        captionLabel.text = caption

        let col = UIStackView(arrangedSubviews: [countLabel, captionLabel])
        col.translatesAutoresizingMaskIntoConstraints = false
        col.axis = .vertical
        col.spacing = 2
        col.alignment = .center
        return col
    }

    private func makeStatDivider() -> UIView {
        let divider = UIView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.backgroundColor = MarcoColors.separator
        NSLayoutConstraint.activate([
            divider.widthAnchor.constraint(equalToConstant: 0.5),
            divider.heightAnchor.constraint(equalToConstant: 26),
        ])
        return divider
    }

    private func refreshDynamicBorderColors() {
        cameraBadge.layer.borderColor = MarcoColors.cardSurface.resolvedColor(with: traitCollection).cgColor
        avatarImageView.applyHairlineBorder(color: MarcoColors.hairlineBorder.resolvedColor(with: traitCollection))
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        selectionStyle = .default
        accessibilityIdentifier = "marco.mine.profile_card"

        avatarButton.translatesAutoresizingMaskIntoConstraints = false
        avatarButton.accessibilityIdentifier = "marco.mine.avatar_button"
        avatarButton.accessibilityLabel = "更换头像"
        avatarButton.backgroundColor = .clear
        avatarButton.addTarget(self, action: #selector(handleAvatarTap), for: .touchUpInside)
        contentView.addSubview(avatarButton)

        avatarImageView.translatesAutoresizingMaskIntoConstraints = false
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.layer.cornerRadius = 33
        avatarImageView.layer.cornerCurve = .continuous
        avatarImageView.clipsToBounds = true
        avatarImageView.isUserInteractionEnabled = false
        avatarImageView.applyHairlineBorder()
        avatarButton.addSubview(avatarImageView)

        cameraBadge.translatesAutoresizingMaskIntoConstraints = false
        cameraBadge.backgroundColor = MarcoColors.accentTint
        cameraBadge.layer.cornerRadius = 11
        cameraBadge.layer.cornerCurve = .continuous
        cameraBadge.layer.borderWidth = 1.8
        cameraBadge.layer.borderColor = MarcoColors.cardSurface.resolvedColor(with: traitCollection).cgColor
        cameraBadge.isUserInteractionEnabled = false
        avatarButton.addSubview(cameraBadge)

        cameraIcon.translatesAutoresizingMaskIntoConstraints = false
        cameraIcon.image = MarcoSymbols.image("camera.fill", pointSize: 10, weight: .bold, hierarchicalColor: .white)
        cameraIcon.contentMode = .scaleAspectFit
        cameraBadge.addSubview(cameraIcon)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 4
        textStack.alignment = .fill
        contentView.addSubview(textStack)

        nicknameLabel.font = UIFontMetrics(forTextStyle: .title3).scaledFont(
            for: .systemFont(ofSize: 20, weight: .bold),
            maximumPointSize: 26
        )
        nicknameLabel.adjustsFontForContentSizeCategory = true
        nicknameLabel.textColor = MarcoColors.primaryText
        nicknameLabel.numberOfLines = 1
        nicknameLabel.lineBreakMode = .byTruncatingTail
        nicknameLabel.accessibilityIdentifier = "marco.mine.nickname_label"

        bioLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 13, weight: .regular),
            maximumPointSize: 16
        )
        bioLabel.adjustsFontForContentSizeCategory = true
        bioLabel.textColor = MarcoColors.secondaryText
        bioLabel.numberOfLines = 2
        bioLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(nicknameLabel)
        textStack.addArrangedSubview(bioLabel)

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = MarcoSymbols.image("chevron.right", pointSize: 13, weight: .semibold, hierarchicalColor: MarcoColors.tertiaryText)
        chevronView.contentMode = .scaleAspectFit
        contentView.addSubview(chevronView)

        statsPillView.translatesAutoresizingMaskIntoConstraints = false
        statsPillView.backgroundColor = MarcoColors.subtleFill
        statsPillView.applyContinuousCorners(12)
        contentView.addSubview(statsPillView)

        let favCol = makeStatColumn(countLabel: favoritesCountLabel, caption: "收藏")
        let histCol = makeStatColumn(countLabel: historyCountLabel, caption: "观影记录")
        let mediaCol = makeStatColumn(countLabel: mediaCountLabel, caption: "媒体库")
        let div1 = makeStatDivider()
        let div2 = makeStatDivider()

        statsColumnsStack.translatesAutoresizingMaskIntoConstraints = false
        statsColumnsStack.axis = .horizontal
        statsColumnsStack.spacing = 0
        statsColumnsStack.alignment = .center
        statsColumnsStack.distribution = .fill
        statsColumnsStack.addArrangedSubview(favCol)
        statsColumnsStack.addArrangedSubview(div1)
        statsColumnsStack.addArrangedSubview(histCol)
        statsColumnsStack.addArrangedSubview(div2)
        statsColumnsStack.addArrangedSubview(mediaCol)
        statsPillView.addSubview(statsColumnsStack)

        NSLayoutConstraint.activate([
            avatarButton.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 16),
            avatarButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            avatarButton.widthAnchor.constraint(equalToConstant: 66),
            avatarButton.heightAnchor.constraint(equalToConstant: 66),

            avatarImageView.topAnchor.constraint(equalTo: avatarButton.topAnchor),
            avatarImageView.leadingAnchor.constraint(equalTo: avatarButton.leadingAnchor),
            avatarImageView.trailingAnchor.constraint(equalTo: avatarButton.trailingAnchor),
            avatarImageView.bottomAnchor.constraint(equalTo: avatarButton.bottomAnchor),

            cameraBadge.trailingAnchor.constraint(equalTo: avatarButton.trailingAnchor, constant: 2),
            cameraBadge.bottomAnchor.constraint(equalTo: avatarButton.bottomAnchor, constant: 2),
            cameraBadge.widthAnchor.constraint(equalToConstant: 22),
            cameraBadge.heightAnchor.constraint(equalToConstant: 22),

            cameraIcon.centerXAnchor.constraint(equalTo: cameraBadge.centerXAnchor),
            cameraIcon.centerYAnchor.constraint(equalTo: cameraBadge.centerYAnchor),

            chevronView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            chevronView.centerYAnchor.constraint(equalTo: avatarButton.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 12),
            chevronView.heightAnchor.constraint(equalToConstant: 12),

            textStack.leadingAnchor.constraint(equalTo: avatarButton.trailingAnchor, constant: 14),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -10),
            textStack.centerYAnchor.constraint(equalTo: avatarButton.centerYAnchor),

            statsPillView.topAnchor.constraint(equalTo: avatarButton.bottomAnchor, constant: 14),
            statsPillView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            statsPillView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            statsPillView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -14),
            statsPillView.heightAnchor.constraint(greaterThanOrEqualToConstant: 54),

            statsColumnsStack.topAnchor.constraint(equalTo: statsPillView.topAnchor, constant: 10),
            statsColumnsStack.bottomAnchor.constraint(equalTo: statsPillView.bottomAnchor, constant: -10),
            statsColumnsStack.leadingAnchor.constraint(equalTo: statsPillView.leadingAnchor, constant: 6),
            statsColumnsStack.trailingAnchor.constraint(equalTo: statsPillView.trailingAnchor, constant: -6),

            histCol.widthAnchor.constraint(equalTo: favCol.widthAnchor),
            mediaCol.widthAnchor.constraint(equalTo: favCol.widthAnchor),
        ])
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        refreshDynamicBorderColors()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshDynamicBorderColors()
        }
    }

    func configure(
        profile: UserProfile,
        avatarImage: UIImage,
        favoritesCount: Int,
        historyCount: Int,
        mediaLibraryCount: Int
    ) {
        avatarImageView.image = avatarImage
        nicknameLabel.text = profile.nickname
        bioLabel.text = profile.bio
        favoritesCountLabel.text = "\(favoritesCount)"
        historyCountLabel.text = "\(historyCount)"
        mediaCountLabel.text = "\(mediaLibraryCount)"
    }

    @objc private func handleAvatarTap() {
        MarcoHaptics.selection()
        onAvatarTapped?()
    }
}

private final class RecentWatchMiniCardCell: UICollectionViewCell {
    static let reuseIdentifier = "RecentWatchMiniCardCell"

    private let thumbContainer = UIView()
    private let thumbImageView = UIImageView()
    private let scrimView = MarcoScrimOverlayView(
        colors: [.clear, UIColor.black.withAlphaComponent(0.72)],
        locations: [0.40, 1.0]
    )
    private let playBadgePill = UIView()
    private let playBadgeIcon = UIImageView()
    private let badgeLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var currentProgressFraction: CGFloat = 0
    private var currentItemKey: String = ""
    private var hasLoadedRealArtwork: Bool = false
    private var needsArtworkReload: Bool = false
    private var isLoadingArtwork: Bool = false
    private var lastConfig: (item: WatchHistoryItem, headers: [String: String], isPrivate: Bool)?
    private let titleLabel = UILabel()
    private var imageToken: PosterImageLoadToken?

    var zoomSourceView: UIView { thumbContainer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        thumbContainer.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.backgroundColor = MarcoColors.posterPlaceholderBase
        thumbContainer.applyContinuousCorners(10)
        thumbContainer.applyHairlineBorder()
        contentView.addSubview(thumbContainer)

        thumbImageView.translatesAutoresizingMaskIntoConstraints = false
        thumbImageView.contentMode = .scaleAspectFill
        thumbImageView.clipsToBounds = true
        thumbContainer.addSubview(thumbImageView)

        scrimView.translatesAutoresizingMaskIntoConstraints = false
        thumbContainer.addSubview(scrimView)

        playBadgePill.translatesAutoresizingMaskIntoConstraints = false
        playBadgePill.backgroundColor = UIColor.black.withAlphaComponent(0.52)
        playBadgePill.applyContinuousCorners(10)
        playBadgePill.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.22))
        playBadgePill.isUserInteractionEnabled = false
        thumbContainer.addSubview(playBadgePill)

        playBadgeIcon.translatesAutoresizingMaskIntoConstraints = false
        playBadgeIcon.image = MarcoSymbols.image("play.fill", pointSize: 8.5, weight: .bold, hierarchicalColor: .white)
        playBadgeIcon.contentMode = .scaleAspectFit
        playBadgePill.addSubview(playBadgeIcon)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = UIFont.systemFont(ofSize: 10, weight: .semibold)
        badgeLabel.textColor = UIColor(white: 1.0, alpha: 0.94)
        badgeLabel.numberOfLines = 1
        thumbContainer.addSubview(badgeLabel)

        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.backgroundColor = UIColor(white: 1.0, alpha: 0.30)
        progressTrack.applyContinuousCorners(1.5)
        thumbContainer.addSubview(progressTrack)

        progressFill.translatesAutoresizingMaskIntoConstraints = true
        progressFill.backgroundColor = UIColor(white: 1.0, alpha: 0.96)
        progressFill.applyContinuousCorners(1.5)
        progressTrack.addSubview(progressFill)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            thumbContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            thumbContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            thumbContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            thumbContainer.heightAnchor.constraint(equalToConstant: 80),

            thumbImageView.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
            thumbImageView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
            thumbImageView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),
            thumbImageView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor),

            scrimView.topAnchor.constraint(equalTo: thumbContainer.topAnchor),
            scrimView.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor),
            scrimView.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor),
            scrimView.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor),

            playBadgePill.topAnchor.constraint(equalTo: thumbContainer.topAnchor, constant: 6),
            playBadgePill.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -6),
            playBadgePill.widthAnchor.constraint(equalToConstant: 20),
            playBadgePill.heightAnchor.constraint(equalToConstant: 20),

            playBadgeIcon.centerXAnchor.constraint(equalTo: playBadgePill.centerXAnchor, constant: 0.5),
            playBadgeIcon.centerYAnchor.constraint(equalTo: playBadgePill.centerYAnchor),

            progressTrack.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor, constant: 6),
            progressTrack.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -6),
            progressTrack.bottomAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: -6),
            progressTrack.heightAnchor.constraint(equalToConstant: 3),

            badgeLabel.leadingAnchor.constraint(equalTo: thumbContainer.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: thumbContainer.trailingAnchor, constant: -6),
            badgeLabel.bottomAnchor.constraint(equalTo: progressTrack.topAnchor, constant: -3),

            titleLabel.topAnchor.constraint(equalTo: thumbContainer.bottomAnchor, constant: 5),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateProgressFillFrame()
    }

    private func updateProgressFillFrame() {
        let trackBounds = progressTrack.bounds
        guard !progressTrack.isHidden, trackBounds.width > 0, trackBounds.height > 0 else {
            progressFill.frame = .zero
            return
        }
        let clamped = min(max(currentProgressFraction, 0), 1)
        progressFill.frame = CGRect(x: 0, y: 0, width: trackBounds.width * clamped, height: trackBounds.height)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        currentItemKey = ""
        hasLoadedRealArtwork = false
        needsArtworkReload = false
        isLoadingArtwork = false
        lastConfig = nil
        currentProgressFraction = 0
        progressFill.frame = .zero
        thumbImageView.image = nil
    }

    func configure(item: WatchHistoryItem, headers: [String: String], isPrivate: Bool) {
        let expectedKey = "\(item.key)|\(item.poster)|\(isPrivate ? 1 : 0)"
        let preserveExistingArtwork = (currentItemKey == expectedKey) && hasLoadedRealArtwork && thumbImageView.image != nil
        currentItemKey = expectedKey
        lastConfig = (item, headers, isPrivate)

        titleLabel.text = item.title
        let epTrim = item.episode.trimmingCharacters(in: .whitespacesAndNewlines)
        badgeLabel.text = epTrim.isEmpty ? "第 \(item.index + 1) 集" : epTrim

        let fraction = item.complete ? 1.0 : min(max(item.progressFraction, 0.0), 1.0)
        let showBar = item.duration > 0 && fraction > 0
        progressTrack.isHidden = !showBar
        currentProgressFraction = showBar ? CGFloat(max(fraction, 0.06)) : 0
        updateProgressFillFrame()

        imageToken?.cancel()
        imageToken = nil
        isLoadingArtwork = false

        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: item.poster,
            headers: headers,
            isPrivate: isPrivate,
            title: item.title,
            maxPixelDimension: 420
        ) {
            thumbImageView.image = cached
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            return
        }

        if preserveExistingArtwork {
            needsArtworkReload = false
            return
        }

        hasLoadedRealArtwork = false
        needsArtworkReload = true

        thumbImageView.image = PosterImageLoader.makeStudioPlaceholder(
            title: item.title,
            subtitle: item.episode,
            seed: item.key,
            aspectRatio: 16.0 / 9.0,
            includeText: false
        )

        if !item.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !item.title.isEmpty {
            isLoadingArtwork = true
            imageToken = PosterImageLoader.shared.loadImage(
                urlString: item.poster,
                headers: headers,
                isPrivate: isPrivate,
                title: item.title,
                maxPixelDimension: 420
            ) { [weak self] img in
                guard let self = self, self.currentItemKey == expectedKey else { return }
                self.isLoadingArtwork = false
                if let img = img {
                    self.hasLoadedRealArtwork = true
                    self.needsArtworkReload = false
                    self.thumbImageView.image = img
                } else if !self.hasLoadedRealArtwork {
                    self.needsArtworkReload = true
                    self.thumbImageView.image = PosterImageLoader.makeStudioPlaceholder(
                        title: item.title,
                        subtitle: item.episode,
                        seed: item.key,
                        aspectRatio: 16.0 / 9.0,
                        includeText: true
                    )
                }
            }
        }
    }

    func reloadArtworkIfNeeded(force: Bool = false) {
        guard needsArtworkReload,
              !hasLoadedRealArtwork,
              let cfg = lastConfig,
              currentItemKey == "\(cfg.item.key)|\(cfg.item.poster)|\(cfg.isPrivate ? 1 : 0)"
        else {
            return
        }
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: cfg.item.poster,
            headers: cfg.headers,
            isPrivate: cfg.isPrivate,
            title: cfg.item.title,
            maxPixelDimension: 420
        ) {
            imageToken?.cancel()
            imageToken = nil
            isLoadingArtwork = false
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            thumbImageView.image = cached
            return
        }
        if !force && isLoadingArtwork {
            return
        }
        configure(item: cfg.item, headers: cfg.headers, isPrivate: cfg.isPrivate)
    }
}

private final class MineRecentWatchStripCell: UITableViewCell, UICollectionViewDataSource, UICollectionViewDelegate {
    static let reuseIdentifier = "MineRecentWatchStripCell"

    private let headerLabel = UILabel()
    private let hintLabel = UILabel()
    private var collectionView: UICollectionView!

    private var items: [WatchHistoryItem] = []
    private var lastItemsSignature: String = ""
    private var headersProvider: ((String) -> [String: String])?
    private var isPrivateProvider: ((String) -> Bool)?
    var onSelectHistory: ((WatchHistoryItem, UIView?) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        selectionStyle = .none
        accessibilityIdentifier = "marco.mine.recent_watch_strip"

        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.text = "最近观看"
        headerLabel.font = MarcoTypography.cardTitle
        headerLabel.textColor = MarcoColors.primaryText
        contentView.addSubview(headerLabel)

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.text = "轻点续播"
        hintLabel.font = MarcoTypography.caption
        hintLabel.textColor = MarcoColors.tertiaryText
        contentView.addSubview(hintLabel)

        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .horizontal
        layout.itemSize = CGSize(width: 142, height: 104)
        layout.minimumLineSpacing = 10
        layout.sectionInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(RecentWatchMiniCardCell.self, forCellWithReuseIdentifier: RecentWatchMiniCardCell.reuseIdentifier)
        contentView.addSubview(collectionView)

        NSLayoutConstraint.activate([
            headerLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
            headerLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),

            hintLabel.centerYAnchor.constraint(equalTo: headerLabel.centerYAnchor),
            hintLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),

            collectionView.topAnchor.constraint(equalTo: headerLabel.bottomAnchor, constant: 10),
            collectionView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            collectionView.heightAnchor.constraint(equalToConstant: 108),
            collectionView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    private static func makeItemsSignature(_ items: [WatchHistoryItem]) -> String {
        items.map { item in
            "\(item.key)|\(item.id)|\(item.episode)|\(item.index)|\(item.position)|\(item.duration)|\(item.complete ? 1 : 0)|\(item.poster)"
        }.joined(separator: "||")
    }

    func configure(
        items: [WatchHistoryItem],
        headersProvider: @escaping (String) -> [String: String],
        isPrivateProvider: @escaping (String) -> Bool
    ) {
        let sliced = Array(items.prefix(12))
        let nextSignature = Self.makeItemsSignature(sliced)
        self.headersProvider = headersProvider
        self.isPrivateProvider = isPrivateProvider
        guard nextSignature != lastItemsSignature else { return }
        self.lastItemsSignature = nextSignature
        self.items = sliced
        collectionView.reloadData()
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        items.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: RecentWatchMiniCardCell.reuseIdentifier,
            for: indexPath
        ) as! RecentWatchMiniCardCell
        let item = items[indexPath.item]
        cell.configure(
            item: item,
            headers: headersProvider?(item.site) ?? [:],
            isPrivate: isPrivateProvider?(item.site) ?? false
        )
        return cell
    }

    func reloadVisibleArtworkIfNeeded(force: Bool = false) {
        for cell in collectionView.visibleCells {
            (cell as? RecentWatchMiniCardCell)?.reloadArtworkIfNeeded(force: force)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < items.count else { return }
        MarcoHaptics.selection()
        let cell = collectionView.cellForItem(at: indexPath) as? RecentWatchMiniCardCell
        onSelectHistory?(items[indexPath.item], cell?.zoomSourceView)
    }
}

private final class MineAssetRowCell: UITableViewCell {
    static let reuseIdentifier = "MineAssetRowCell"

    private let iconBadge = MarcoGradientSquircleView(cornerRadius: 9, iconSize: 18)
    private let titleLabel = UILabel()
    private let countPillView = UIView()
    private let countLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        accessoryType = .disclosureIndicator

        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(iconBadge)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.body
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        contentView.addSubview(titleLabel)

        countPillView.translatesAutoresizingMaskIntoConstraints = false
        countPillView.applyContinuousCorners(11)
        countPillView.setContentHuggingPriority(.required, for: .horizontal)
        countPillView.setContentCompressionResistancePriority(.required, for: .horizontal)
        contentView.addSubview(countPillView)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = MarcoTypography.monospacedDigits(size: 13, weight: .semibold, textStyle: .footnote)
        countLabel.textColor = MarcoColors.secondaryText
        countLabel.textAlignment = .center
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        countPillView.addSubview(countLabel)

        let minH = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 54)
        minH.priority = .defaultHigh

        NSLayoutConstraint.activate([
            minH,
            iconBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            iconBadge.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 36),
            iconBadge.heightAnchor.constraint(equalToConstant: 36),

            countPillView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            countPillView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            countPillView.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            countPillView.widthAnchor.constraint(greaterThanOrEqualToConstant: 24),

            countLabel.topAnchor.constraint(equalTo: countPillView.topAnchor, constant: 3),
            countLabel.bottomAnchor.constraint(equalTo: countPillView.bottomAnchor, constant: -3),
            countLabel.leadingAnchor.constraint(equalTo: countPillView.leadingAnchor, constant: 8),
            countLabel.trailingAnchor.constraint(equalTo: countPillView.trailingAnchor, constant: -8),

            titleLabel.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: countPillView.leadingAnchor, constant: -10),
            titleLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    func configure(
        title: String,
        countText: String,
        symbol: String,
        colorStart: UIColor,
        colorEnd: UIColor,
        accessibilityId: String
    ) {
        accessibilityIdentifier = accessibilityId
        titleLabel.text = title
        countLabel.text = countText
        let numericCount = Int(countText.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
        let hasItems = numericCount > 0
        countPillView.backgroundColor = hasItems ? MarcoColors.subtleFill : .clear
        countLabel.textColor = hasItems ? MarcoColors.primaryText : MarcoColors.tertiaryText
        let img = MarcoSymbols.image(symbol, pointSize: 17, weight: .semibold, hierarchicalColor: .white)
        iconBadge.configure(
            colorStart: colorStart,
            colorEnd: colorEnd,
            image: img,
            iconSize: 19,
            cornerRadius: 9
        )
    }
}

private final class MineMediaLibraryRowCell: UITableViewCell {
    static let reuseIdentifier = "MineMediaLibraryRowCell"

    private let iconBadge = MarcoGradientSquircleView(cornerRadius: 9, iconSize: 22)
    private let rowStack = UIStackView()
    private let textStack = UIStackView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let statusPillView = UIView()
    private let statusLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        accessoryType = .disclosureIndicator

        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(iconBadge)

        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.spacing = 8
        rowStack.alignment = .center
        contentView.addSubview(rowStack)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.alignment = .fill
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        titleLabel.font = MarcoTypography.body
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(subtitleLabel)

        statusPillView.translatesAutoresizingMaskIntoConstraints = false
        statusPillView.backgroundColor = MarcoColors.success.withAlphaComponent(0.14)
        statusPillView.applyContinuousCorners(9)
        statusPillView.setContentHuggingPriority(.required, for: .horizontal)
        statusPillView.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusPillView.isHidden = true

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        statusLabel.textColor = MarcoColors.success
        statusLabel.numberOfLines = 1
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        statusPillView.addSubview(statusLabel)

        rowStack.addArrangedSubview(textStack)
        rowStack.addArrangedSubview(statusPillView)

        let minH = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 58)
        minH.priority = .defaultHigh

        NSLayoutConstraint.activate([
            minH,
            iconBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            iconBadge.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 36),
            iconBadge.heightAnchor.constraint(equalToConstant: 36),

            statusLabel.topAnchor.constraint(equalTo: statusPillView.topAnchor, constant: 3),
            statusLabel.bottomAnchor.constraint(equalTo: statusPillView.bottomAnchor, constant: -3),
            statusLabel.leadingAnchor.constraint(equalTo: statusPillView.leadingAnchor, constant: 7),
            statusLabel.trailingAnchor.constraint(equalTo: statusPillView.trailingAnchor, constant: -7),

            rowStack.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 12),
            rowStack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            rowStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            rowStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 9),
            rowStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -9),
        ])
    }

    func configure(
        brand: MarcoResourceBrandIcon,
        title: String,
        subtitle: String,
        statusBadgeText: String? = nil,
        accessibilityId: String? = nil
    ) {
        accessibilityIdentifier = accessibilityId
        titleLabel.text = title
        titleLabel.font = MarcoTypography.body
        titleLabel.textColor = MarcoColors.primaryText
        subtitleLabel.text = subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
        if let badge = statusBadgeText, !badge.isEmpty {
            statusLabel.text = badge
            statusPillView.isHidden = false
        } else {
            statusLabel.text = nil
            statusPillView.isHidden = true
        }
        iconBadge.configure(brand: brand, iconSize: 24, cornerRadius: 9)
        accessoryType = .disclosureIndicator
    }

    func configureAddAction() {
        accessibilityIdentifier = "marco.mine.add_resource_button"
        titleLabel.text = "添加个人资源库"
        titleLabel.font = MarcoTypography.bodySemibold
        titleLabel.textColor = MarcoColors.accentTint
        subtitleLabel.text = "Emby · Jellyfin · Plex · WebDAV · SMB · AList · 网盘"
        subtitleLabel.isHidden = false
        statusLabel.text = nil
        statusPillView.isHidden = true
        let plusImg = MarcoSymbols.image("plus.circle.fill", pointSize: 18, weight: .semibold, hierarchicalColor: .white)
        iconBadge.configure(
            colorStart: MarcoColors.accentTint,
            colorEnd: MarcoColors.accentTint.withAlphaComponent(0.78),
            image: plusImg,
            iconSize: 20,
            cornerRadius: 9
        )
        accessoryType = .disclosureIndicator
    }
}

// MARK: - Apple Settings-Style Personal Center ("我的") View Controller

public final class LibraryViewController: UIViewController,
    UITableViewDataSource,
    UITableViewDelegate,
    PHPickerViewControllerDelegate {

    private let store: AppStateStore

    private let inlineHeaderView = MarcoInlinePageHeaderView(title: "我的")
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    private var compactHeaderConstraints: [NSLayoutConstraint] = []
    private var duoHeaderCenterYConstraint: NSLayoutConstraint?
    private var duoHeaderHeightConstraint: NSLayoutConstraint?
    private var duoHeaderLeadingConstraint: NSLayoutConstraint?
    private var duoHeaderTrailingConstraint: NSLayoutConstraint?
    private var compactTableTopConstraint: NSLayoutConstraint?
    private var duoTableTopConstraint: NSLayoutConstraint?
    private var regularTableTopConstraint: NSLayoutConstraint?
    private var tableLeadingConstraint: NSLayoutConstraint?
    private var tableTrailingConstraint: NSLayoutConstraint?
    private var isRegularHeaderLayoutActive: Bool?

    private var recentWatchHistory: [WatchHistoryItem] = []
    private var favoritesCount: Int = 0
    private var downloadsCount: Int = 0
    private var mountedMediaEntries: [MountedMediaLibraryEntry] = []
    private var pendingShortcutSegment: Int?
    private var needsDataRefresh = false
    private var hasLoadedInitialData = false

    // MARK: - Testing Hooks

    public var pageTitleTopViewForTesting: UIView {
        inlineHeaderView.isHidden ? view : inlineHeaderView.titleLabelForTesting
    }

    public var tableViewForTesting: UITableView {
        tableView
    }

    public var profileNicknameForTesting: String {
        store.storage.userProfile().nickname
    }

    public var mountedMediaLibraryCountForTesting: Int {
        refreshMountedLibrariesSync()
        return mountedMediaEntries.count
    }

    @discardableResult
    public func openPersonalMediaLibraryForTesting(at index: Int) -> UIViewController? {
        refreshMountedLibrariesSync()
        guard index >= 0, index < mountedMediaEntries.count else { return nil }
        let entry = mountedMediaEntries[index]
        let vc = makeBrowserViewController(for: entry)
        navigationController?.pushViewController(vc, animated: false)
        return vc
    }

    // MARK: - Init

    private var networkObserver: NSObjectProtocol?
    private var postureObserver: NSObjectProtocol?
    private var artworkResolveObserver: NSObjectProtocol?

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = networkObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = postureObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = artworkResolveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Dock Long-Press Compatibility API

    public func selectSegment(_ index: Int) {
        guard isViewLoaded else {
            pendingShortcutSegment = index
            return
        }
        applySegmentShortcut(index)
    }

    private func applySegmentShortcut(_ index: Int) {
        switch index {
        case 0:
            pushAssetSubController(FavoritesCollectionViewController(store: store))
        case 1:
            pushAssetSubController(WatchHistoryListViewController(store: store))
        case 2:
            pushAssetSubController(DownloadsManagerViewController(store: store))
        case 3:
            navigationController?.popToViewController(self, animated: false)
            if tableView.numberOfSections > 2, tableView.numberOfRows(inSection: 2) > 0 {
                tableView.scrollToRow(at: IndexPath(row: 0, section: 2), at: .top, animated: true)
            }
        default:
            break
        }
    }

    private func pushAssetSubController(_ controller: UIViewController) {
        guard let nav = navigationController else { return }
        if nav.topViewController !== self {
            nav.popToViewController(self, animated: false)
        }
        nav.pushViewController(controller, animated: true)
    }

    public func presentAddResourceLibrary() {
        MarcoHaptics.selection()
        AddResourceLibraryViewController.presentSheet(from: self, store: store)
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "我的"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        setupViews()
        setupHeaderActions()
        if #available(iOS 15.0, *) {
            setContentScrollView(tableView, for: .all)
        }
        applyAdaptiveHeaderLayout(for: traitCollection)
        observeUpdates()
        hasLoadedInitialData = true
        needsDataRefresh = false
        reloadAllData()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyAdaptiveHeaderLayout(for: traitCollection)
        if needsDataRefresh || !hasLoadedInitialData {
            hasLoadedInitialData = true
            needsDataRefresh = false
            reloadAllData()
        }
        reloadVisibleRecentArtworkIfNeeded()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyAdaptiveHeaderLayout(for: traitCollection)
        if let pending = pendingShortcutSegment {
            pendingShortcutSegment = nil
            applySegmentShortcut(pending)
        }
    }

    public override func updateViewConstraints() {
        MarcoFormFactorPostureCoordinator.shared.touchReservedRegionsForUIKitTracking(on: view)
        super.updateViewConstraints()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyAdaptiveHeaderLayout(for: traitCollection)
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyAdaptiveHeaderLayout(for: traitCollection)
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            applyAdaptiveHeaderLayout(for: traitCollection)
        }
    }

    // MARK: - View Setup

    private func setupViews() {
        inlineHeaderView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(inlineHeaderView)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = MarcoColors.canvasBackground
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 64
        tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 6))
        tableView.contentInset.bottom = 32
        tableView.verticalScrollIndicatorInsets.bottom = 32
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(MineProfileCardCell.self, forCellReuseIdentifier: MineProfileCardCell.reuseIdentifier)
        tableView.register(MineRecentWatchStripCell.self, forCellReuseIdentifier: MineRecentWatchStripCell.reuseIdentifier)
        tableView.register(MineAssetRowCell.self, forCellReuseIdentifier: MineAssetRowCell.reuseIdentifier)
        tableView.register(MineMediaLibraryRowCell.self, forCellReuseIdentifier: MineMediaLibraryRowCell.reuseIdentifier)
        view.addSubview(tableView)

        let guide = view.safeAreaLayoutGuide
        compactTableTopConstraint = tableView.topAnchor.constraint(equalTo: inlineHeaderView.bottomAnchor, constant: 4)
        duoTableTopConstraint = tableView.topAnchor.constraint(equalTo: view.topAnchor, constant: 76.0)
        regularTableTopConstraint = tableView.topAnchor.constraint(equalTo: guide.topAnchor)

        compactHeaderConstraints = [
            inlineHeaderView.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6),
            inlineHeaderView.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            inlineHeaderView.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
        ]

        let duoCY = inlineHeaderView.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        let duoH = inlineHeaderView.heightAnchor.constraint(equalToConstant: 44.0)
        duoH.priority = UILayoutPriority(999)
        let duoLead = inlineHeaderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        let duoTrail = inlineHeaderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -116.0)
        duoHeaderCenterYConstraint = duoCY
        duoHeaderHeightConstraint = duoH
        duoHeaderLeadingConstraint = duoLead
        duoHeaderTrailingConstraint = duoTrail

        let tLead = tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let tTrail = tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        tableLeadingConstraint = tLead
        tableTrailingConstraint = tTrail

        NSLayoutConstraint.activate(compactHeaderConstraints + [
            tLead,
            tTrail,
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func setupHeaderActions() {
        let addItem = UIBarButtonItem(
            image: MarcoSymbols.image("plus", pointSize: 17, weight: .semibold),
            style: .plain,
            target: self,
            action: #selector(handleAddResourceLibraryTapped)
        )
        addItem.accessibilityLabel = "添加个人资源库"
        navigationItem.rightBarButtonItem = addItem

        let addGlassBtn = MarcoInlinePageHeaderView.makeGlassActionButton(
            symbol: "plus",
            title: nil,
            accessibilityLabel: "添加个人资源库"
        ) { [weak self] in
            self?.presentAddResourceLibrary()
        }
        inlineHeaderView.setTrailingViews([addGlassBtn])
    }

    @objc private func handleAddResourceLibraryTapped() {
        presentAddResourceLibrary()
    }

    private func applyAdaptiveHeaderLayout(for traits: UITraitCollection) {
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self)
        let isPadRegularNav = snapshot.usesTopGlassCapsuleNav
            || (!snapshot.isAnyDuoPosture && traits.horizontalSizeClass == .regular)
        isRegularHeaderLayoutActive = isPadRegularNav

        inlineHeaderView.isHidden = isPadRegularNav
        regularTableTopConstraint?.isActive = isPadRegularNav

        if snapshot.isAnyDuoPosture && !isPadRegularNav {
            NSLayoutConstraint.deactivate(compactHeaderConstraints)
            compactTableTopConstraint?.isActive = false
            let header = snapshot.statusHeaderGeometry
            let row1CenterY = CGFloat(header.rowCenterY > 0.0 ? header.rowCenterY : Double(snapshot.topRowCenterY > 0 ? snapshot.topRowCenterY : 48.0))
            let belowStatusMinY = max(CGFloat(header.contentBelowStatusMinY), row1CenterY + 22.0)
            let physSafeLeft = view.window?.safeAreaInsets.left ?? view.safeAreaInsets.left
            let physSafeRight = view.window?.safeAreaInsets.right ?? view.safeAreaInsets.right
            let dockBand = CGFloat(DuoPostureLayoutMath.defaultVerticalDockPhysicalBandWidth)

            let leadAvoid = max(20.0, CGFloat(header.topRowLeadingAvoidance))
            let trailAvoid = max(20.0, CGFloat(header.topRowTrailingAvoidance))

            if let cy = duoHeaderCenterYConstraint {
                if abs(cy.constant - row1CenterY) > 0.5 { cy.constant = row1CenterY }
                cy.isActive = true
            }
            if let h = duoHeaderHeightConstraint {
                if abs(h.constant - 44.0) > 0.5 { h.constant = 44.0 }
                h.isActive = true
            }
            if let lead = duoHeaderLeadingConstraint {
                if abs(lead.constant - leadAvoid) > 0.5 { lead.constant = leadAvoid }
                lead.isActive = true
            }
            if let trail = duoHeaderTrailingConstraint {
                if abs(trail.constant - (-trailAvoid)) > 0.5 { trail.constant = -trailAvoid }
                trail.isActive = true
            }
            if let tableTop = duoTableTopConstraint {
                if abs(tableTop.constant - belowStatusMinY) > 0.5 { tableTop.constant = belowStatusMinY }
                tableTop.isActive = true
            }

            // Guarantee non-double-indented clearance on the vertical dock edge (`max(physicalSafeEdge, 84pt) + 16pt`
            // total because `.insetGrouped` adds 16pt inner horizontal margin when `insetsContentViewsToSafeArea = false`).
            tableView.insetsContentViewsToSafeArea = false
            let tableLead: CGFloat = (snapshot.usesVerticalSideDock && snapshot.verticalBarEdge == .leading)
                ? max(physSafeLeft, dockBand)
                : 0.0
            let tableTrail: CGFloat = (snapshot.usesVerticalSideDock && snapshot.verticalBarEdge == .trailing)
                ? -max(physSafeRight, dockBand)
                : 0.0
            if let tl = tableLeadingConstraint, abs(tl.constant - tableLead) > 0.5 {
                tl.constant = tableLead
            }
            if let tt = tableTrailingConstraint, abs(tt.constant - tableTrail) > 0.5 {
                tt.constant = tableTrail
            }
        } else {
            duoHeaderCenterYConstraint?.isActive = false
            duoHeaderHeightConstraint?.isActive = false
            duoHeaderLeadingConstraint?.isActive = false
            duoHeaderTrailingConstraint?.isActive = false
            duoTableTopConstraint?.isActive = false
            compactTableTopConstraint?.isActive = !isPadRegularNav
            NSLayoutConstraint.activate(compactHeaderConstraints)
            tableView.insetsContentViewsToSafeArea = true
            if let tl = tableLeadingConstraint, abs(tl.constant - 0.0) > 0.5 {
                tl.constant = 0.0
            }
            if let tt = tableTrailingConstraint, abs(tt.constant - 0.0) > 0.5 {
                tt.constant = 0.0
            }
        }

        let bottomInset: CGFloat = snapshot.usesBottomFloatingDock ? 96.0 : (isPadRegularNav ? 24.0 : 32.0)
        if abs(tableView.contentInset.bottom - bottomInset) > 0.5 {
            tableView.contentInset.bottom = bottomInset
            tableView.verticalScrollIndicatorInsets.bottom = bottomInset
        }
    }

    private func reloadVisibleRecentArtworkIfNeeded(force: Bool = false) {
        guard isViewLoaded else { return }
        for cell in tableView.visibleCells {
            (cell as? MineRecentWatchStripCell)?.reloadVisibleArtworkIfNeeded(force: force)
        }
    }

    // MARK: - Observation & Data Loading

    private func observeUpdates() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateChanged), name: .marcoDownloadsDidChange, object: nil)
        postureObserver = nc.addObserver(
            forName: .marcoDevicePostureDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded else { return }
                self.applyAdaptiveHeaderLayout(for: self.traitCollection)
            }
        }
        networkObserver = nc.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadVisibleRecentArtworkIfNeeded(force: true)
            }
        }
        artworkResolveObserver = nc.addObserver(
            forName: .marcoPosterArtworkDidResolve,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded, self.view.window != nil else { return }
                self.reloadVisibleRecentArtworkIfNeeded()
            }
        }
    }

    @objc private func handleStateChanged() {
        if viewIfLoaded?.window == nil {
            needsDataRefresh = true
            return
        }
        needsDataRefresh = false
        reloadAllData()
    }

    private func refreshMountedLibrariesSync() {
        mountedMediaEntries = store.mountedMediaLibraries()
    }

    private func reloadAllData() {
        refreshMountedLibrariesSync()
        recentWatchHistory = store.visibleWatchHistory()

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            favoritesCount = SimulatorDemoFixtures.favorites.count
            downloadsCount = SimulatorDemoFixtures.downloads.count
            tableView.reloadData()
            return
        }
        #endif

        if store.isPrivacySpaceUnlocked {
            favoritesCount = store.storage.privateFavorites().count
            downloadsCount = 0
            tableView.reloadData()
            return
        }

        favoritesCount = store.storage.favorites().filter { !store.config.isPrivateSiteKey($0.site) }.count
        tableView.reloadData()

        Task { [weak self] in
            guard let self = self else { return }
            let tasks = await self.store.downloadManager.allTasks(includePrivate: false)
            let newDownloadsCount = self.store.isPrivacySpaceUnlocked ? 0 : tasks.count
            guard newDownloadsCount != self.downloadsCount else { return }
            self.downloadsCount = newDownloadsCount
            if self.viewIfLoaded?.window == nil {
                self.needsDataRefresh = true
                return
            }
            let downloadsRow = self.showsRecentWatchRow ? 3 : 2
            if self.tableView.numberOfSections > 1,
               downloadsRow < self.tableView.numberOfRows(inSection: 1)
            {
                self.tableView.reloadRows(at: [IndexPath(row: downloadsRow, section: 1)], with: .none)
            } else {
                self.tableView.reloadData()
            }
        }
    }

    // MARK: - Profile & Avatar Actions

    private func presentAvatarActionSheet(sourceView: UIView?) {
        let sheet = UIAlertController(title: "更换个人头像", message: nil, preferredStyle: .actionSheet)
        anchorPopover(sheet, to: sourceView)

        sheet.addAction(UIAlertAction(title: "从系统相册选取照片", style: .default) { [weak self] _ in
            self?.presentPhotoPicker()
        })
        sheet.addAction(UIAlertAction(title: "选择预设影迷头像", style: .default) { [weak self] _ in
            self?.presentPresetAvatarPicker()
        })
        if store.storage.customAvatarFileURL() != nil {
            sheet.addAction(UIAlertAction(title: "恢复默认头像", style: .destructive) { [weak self] _ in
                guard let self = self else { return }
                self.store.storage.removeCustomAvatar()
                MineAvatarArtworkRenderer.invalidateCustomAvatarCache()
                MarcoHaptics.selection()
                NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
            })
        }
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(sheet, animated: true)
    }

    private func presentPhotoPicker() {
        var config = PHPickerConfiguration()
        config.filter = .images
        config.selectionLimit = 1
        let picker = PHPickerViewController(configuration: config)
        picker.delegate = self
        present(picker, animated: true)
    }

    public func picker(_ picker: PHPickerViewController, didFinishPicking results: [PHPickerResult]) {
        picker.dismiss(animated: true)
        guard let provider = results.first?.itemProvider else { return }

        if provider.canLoadObject(ofClass: UIImage.self) {
            provider.loadObject(ofClass: UIImage.self) { [weak self] object, _ in
                guard let rawImage = object as? UIImage,
                      let jpegData = MineAvatarArtworkRenderer.centerSquareCroppedJpegData(from: rawImage, targetSize: 512)
                else { return }
                Task { @MainActor [weak self] in
                    self?.applyPickedAvatarJpegData(jpegData)
                }
            }
        } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
            provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { [weak self] data, _ in
                guard let data = data,
                      let rawImage = UIImage(data: data),
                      let jpegData = MineAvatarArtworkRenderer.centerSquareCroppedJpegData(from: rawImage, targetSize: 512)
                else { return }
                Task { @MainActor [weak self] in
                    self?.applyPickedAvatarJpegData(jpegData)
                }
            }
        }
    }

    private func applyPickedAvatarJpegData(_ jpegData: Data) {
        _ = store.storage.saveCustomAvatarImageData(jpegData)
        MineAvatarArtworkRenderer.invalidateCustomAvatarCache()
        MarcoHaptics.success()
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
    }

    private func presentPresetAvatarPicker() {
        let profile = store.storage.userProfile()
        let hasCustom = store.storage.customAvatarFileURL() != nil
        let picker = PresetAvatarPickerViewController(
            selectedPresetId: profile.presetAvatarId,
            hasCustomPhoto: hasCustom
        ) { [weak self] chosenId in
            guard let self = self else { return }
            self.store.storage.removeCustomAvatar()
            MineAvatarArtworkRenderer.invalidateCustomAvatarCache()
            self.store.storage.updateUserProfile { $0.presetAvatarId = chosenId }
            MarcoHaptics.success()
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
        }
        let options = MarcoModalOptions(
            detents: [.medium],
            preferredFormSheetSize: CGSize(width: 420, height: 340),
            prefersGrabberVisible: true,
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(picker, from: self, options: options)
    }

    private func presentEditProfileAlert() {
        let profile = store.storage.userProfile()
        let alert = UIAlertController(
            title: "编辑个人资料",
            message: "自定义您的影迷昵称与个人观影签名。",
            preferredStyle: .alert
        )
        alert.addTextField { field in
            field.placeholder = "影迷昵称"
            field.text = profile.nickname
            field.clearButtonMode = .whileEditing
        }
        alert.addTextField { field in
            field.placeholder = "个人签名"
            field.text = profile.bio
            field.clearButtonMode = .whileEditing
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self, let fields = alert?.textFields, fields.count >= 2 else { return }
            let newNick = fields[0].text ?? ""
            let newBio = fields[1].text ?? ""
            self.store.storage.updateUserProfile { next in
                next.nickname = newNick
                next.bio = newBio
            }
            MarcoHaptics.success()
            NotificationCenter.default.post(name: .marcoStateDidChange, object: self.store)
        })
        present(alert, animated: true)
    }

    // MARK: - Media Library Routing & Swipe Actions

    private static func displayHost(from rawUrl: String) -> String {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let comps = URLComponents(string: trimmed), let host = comps.host, !host.isEmpty {
            if let port = comps.port {
                return "\(host):\(port)"
            }
            return host
        }
        return trimmed
    }

    private func makeBrowserViewController(for entry: MountedMediaLibraryEntry) -> UIViewController {
        store.makeBrowserViewController(for: entry)
    }

    private func openRecentWatch(_ hist: WatchHistoryItem, sourceView: UIView?) {
        let site = store.storage.resolveSite(matching: hist.site, in: store.visibleAvailableSites())
            ?? AppStateStore.makeSyntheticPlaybackSite(
                key: hist.site,
                name: "续播片源",
                isPrivate: store.isPrivacySpaceUnlocked
            )
        var video = CmsVideo(id: hist.id, title: hist.title, poster: hist.poster)
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode,
           let demoVideo = SimulatorDemoFixtures.videos.first(where: { $0.id == hist.id })
        {
            video = demoVideo
        }
        #endif
        let detail = VideoDetailViewController(
            store: store,
            site: site,
            video: video,
            autoResumeHistory: hist
        )
        MarcoZoomTransitionHelper.push(detail, on: navigationController, from: { [weak sourceView] in sourceView })
    }

    private func removeMountedEntry(_ entry: MountedMediaLibraryEntry) {
        switch entry {
        case .emby(let acc):
            store.storage.deleteEmbyAccount(key: acc.key)
        case .mediaAccount(let acc):
            store.storage.deleteMediaLibraryAccount(kind: acc.kind, key: acc.key)
        case .netdisk:
            return
        }
        store.reloadConfig()
        MarcoHaptics.warning()
    }

    private func editMountedEntry(_ entry: MountedMediaLibraryEntry) {
        switch entry {
        case .emby(let acc):
            AddResourceLibraryViewController.presentEditSheet(from: self, store: store, emby: acc) { [weak self] in
                guard let self = self, self.needsDataRefresh else { return }
                self.needsDataRefresh = false
                self.reloadAllData()
            }
        case .mediaAccount(let acc):
            AddResourceLibraryViewController.presentEditSheet(from: self, store: store, mediaAccount: acc) { [weak self] in
                guard let self = self, self.needsDataRefresh else { return }
                self.needsDataRefresh = false
                self.reloadAllData()
            }
        case .netdisk(let provider):
            ConfigCenterViewController.presentSheet(from: self, store: store, initialDriveFilter: provider)
        }
    }

    private func testConnectivityForMountedEntry(_ entry: MountedMediaLibraryEntry) {
        let title: String
        switch entry {
        case .emby(let acc):
            title = acc.label.isEmpty ? "Emby" : acc.label
        case .mediaAccount(let acc):
            title = acc.label.isEmpty ? acc.kind.displayName : acc.label
        case .netdisk:
            return
        }

        Task { [weak self] in
            guard let self = self else { return }
            let start = Date()
            do {
                let resultMsg: String
                switch entry {
                case .emby(let acc):
                    let inline = acc.accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
                    let token = !inline.isEmpty ? inline : (self.store.storage.embyAccessToken(forAccountId: acc.id) ?? "")
                    resultMsg = try await ExternalMediaLibraryDispatcher.testConnectivity(
                        kind: .emby,
                        hostUrl: acc.baseUrl,
                        username: acc.userId.isEmpty ? acc.username : acc.userId,
                        secret: token,
                        allowInvalidCert: acc.allowInvalidCert
                    )
                case .mediaAccount(let acc):
                    let secret = self.store.storage.mediaLibrarySecret(for: acc)
                    let user = (acc.kind == .jellyfin && !acc.userId.isEmpty) ? acc.userId : acc.username
                    resultMsg = try await ExternalMediaLibraryDispatcher.testConnectivity(
                        kind: acc.kind,
                        hostUrl: acc.kind == .smb2 ? acc.host : acc.baseUrl,
                        username: user,
                        secret: secret,
                        shareName: acc.shareName,
                        rootPath: acc.path.isEmpty ? "/" : acc.path,
                        port: acc.port ?? 445,
                        allowInvalidCert: acc.allowInvalidCert
                    )
                case .netdisk:
                    return
                }
                let ms = max(1, Int(Date().timeIntervalSince(start) * 1000))
                MarcoHaptics.success()
                self.showAlert(title: "\(title) · 连通正常", message: "\(resultMsg)（耗时 \(ms) ms）")
            } catch {
                MarcoHaptics.error()
                self.showAlert(title: "\(title) · 连接失败", message: error.localizedDescription)
            }
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        present(alert, animated: true)
    }

    private func anchorPopover(_ alert: UIAlertController, to sourceView: UIView?) {
        guard let pop = alert.popoverPresentationController else { return }
        let anchor = sourceView ?? view
        pop.sourceView = anchor
        pop.sourceRect = anchor?.bounds ?? CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        pop.permittedArrowDirections = [.up, .down]
    }

    // MARK: - UITableViewDataSource

    private var showsRecentWatchRow: Bool {
        !recentWatchHistory.isEmpty
    }

    public func numberOfSections(in tableView: UITableView) -> Int {
        3
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch section {
        case 0: return nil
        case 1: return "观影资产"
        case 2: return "个人媒体资源库"
        default: return nil
        }
    }

    public func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if section == 2 {
            return mountedMediaEntries.isEmpty
                ? "暂未挂载个人媒体库或已授权网盘，轻点「添加个人资源库」立即直连 Emby、Jellyfin、Plex、WebDAV、SMB、AList 或 11 大网盘。"
                : "左滑已添加的媒体服务器条目可快速测速连通性、编辑参数或移除。"
        }
        return nil
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch section {
        case 0:
            return 1
        case 1:
            return showsRecentWatchRow ? 4 : 3
        case 2:
            return mountedMediaEntries.count + 1
        default:
            return 0
        }
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch indexPath.section {
        case 0:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: MineProfileCardCell.reuseIdentifier,
                for: indexPath
            ) as! MineProfileCardCell
            let profile = store.storage.userProfile()
            let avatarImg = MineAvatarArtworkRenderer.loadDisplayAvatar(for: profile, storage: store.storage, pointSize: 66)
            cell.configure(
                profile: profile,
                avatarImage: avatarImg,
                favoritesCount: favoritesCount,
                historyCount: recentWatchHistory.count,
                mediaLibraryCount: mountedMediaEntries.count
            )
            cell.onAvatarTapped = { [weak self, weak cell] in
                self?.presentAvatarActionSheet(sourceView: cell)
            }
            return cell

        case 1:
            if showsRecentWatchRow && indexPath.row == 0 {
                let cell = tableView.dequeueReusableCell(
                    withIdentifier: MineRecentWatchStripCell.reuseIdentifier,
                    for: indexPath
                ) as! MineRecentWatchStripCell
                cell.configure(
                    items: recentWatchHistory,
                    headersProvider: { [weak self] siteKey in self?.store.headers(forSiteKey: siteKey) ?? [:] },
                    isPrivateProvider: { [weak self] siteKey in
                        (self?.store.isPrivacySpaceUnlocked ?? false)
                            || (self?.store.config.isPrivateSiteKey(siteKey) ?? false)
                    }
                )
                cell.onSelectHistory = { [weak self] hist, sourceView in
                    self?.openRecentWatch(hist, sourceView: sourceView)
                }
                return cell
            }

            let assetIdx = showsRecentWatchRow ? (indexPath.row - 1) : indexPath.row
            let cell = tableView.dequeueReusableCell(
                withIdentifier: MineAssetRowCell.reuseIdentifier,
                for: indexPath
            ) as! MineAssetRowCell

            switch assetIdx {
            case 0:
                cell.configure(
                    title: "我的收藏",
                    countText: "\(favoritesCount)",
                    symbol: "heart.fill",
                    colorStart: UIColor(red: 0.96, green: 0.30, blue: 0.42, alpha: 1.0),
                    colorEnd: UIColor(red: 0.84, green: 0.16, blue: 0.32, alpha: 1.0),
                    accessibilityId: "marco.mine.row.favorites"
                )
            case 1:
                cell.configure(
                    title: "观影记录",
                    countText: "\(recentWatchHistory.count)",
                    symbol: "clock.fill",
                    colorStart: UIColor(red: 0.18, green: 0.54, blue: 0.96, alpha: 1.0),
                    colorEnd: UIColor(red: 0.08, green: 0.38, blue: 0.86, alpha: 1.0),
                    accessibilityId: "marco.mine.row.history"
                )
            default:
                cell.configure(
                    title: "离线下载管理",
                    countText: "\(downloadsCount)",
                    symbol: "arrow.down.circle.fill",
                    colorStart: UIColor(red: 0.16, green: 0.72, blue: 0.44, alpha: 1.0),
                    colorEnd: UIColor(red: 0.08, green: 0.56, blue: 0.34, alpha: 1.0),
                    accessibilityId: "marco.mine.row.downloads"
                )
            }
            return cell

        default:
            let cell = tableView.dequeueReusableCell(
                withIdentifier: MineMediaLibraryRowCell.reuseIdentifier,
                for: indexPath
            ) as! MineMediaLibraryRowCell
            if indexPath.row == mountedMediaEntries.count {
                cell.configureAddAction()
                return cell
            }

            let entry = mountedMediaEntries[indexPath.row]
            switch entry {
            case .emby(let acc):
                let host = Self.displayHost(from: acc.baseUrl)
                cell.configure(
                    brand: .emby,
                    title: acc.label.isEmpty ? "Emby" : acc.label,
                    subtitle: host.isEmpty ? "Emby 媒体服务器" : "Emby · \(host)",
                    statusBadgeText: "已连接",
                    accessibilityId: "marco.mine.media.emby.\(acc.key)"
                )
            case .mediaAccount(let acc):
                let addr: String = {
                    if acc.kind == .smb2 {
                        return acc.shareName.isEmpty ? acc.host : "\(acc.host)/\(acc.shareName)"
                    }
                    if acc.kind == .local {
                        return acc.path
                    }
                    let h = Self.displayHost(from: acc.baseUrl)
                    return h.isEmpty ? acc.path : h
                }()
                cell.configure(
                    brand: MarcoResourceBrandIcon.from(mediaKind: acc.kind),
                    title: acc.label.isEmpty ? acc.kind.displayName : acc.label,
                    subtitle: addr.isEmpty ? acc.kind.displayName : "\(acc.kind.displayName) · \(addr)",
                    statusBadgeText: "已连接",
                    accessibilityId: "marco.mine.media.\(acc.kind.rawValue).\(acc.key)"
                )
            case .netdisk(let provider):
                cell.configure(
                    brand: MarcoResourceBrandIcon.from(provider: provider),
                    title: provider.displayName,
                    subtitle: "\(provider.displayName) · 个人云盘",
                    statusBadgeText: "已授权",
                    accessibilityId: "marco.mine.media.netdisk.\(provider.rawValue)"
                )
            }
            return cell
        }
    }

    // MARK: - UITableViewDelegate

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)

        switch indexPath.section {
        case 0:
            MarcoHaptics.selection()
            presentEditProfileAlert()

        case 1:
            if showsRecentWatchRow && indexPath.row == 0 {
                return
            }
            MarcoHaptics.selection()
            let assetIdx = showsRecentWatchRow ? (indexPath.row - 1) : indexPath.row
            switch assetIdx {
            case 0:
                navigationController?.pushViewController(FavoritesCollectionViewController(store: store), animated: true)
            case 1:
                navigationController?.pushViewController(WatchHistoryListViewController(store: store), animated: true)
            default:
                navigationController?.pushViewController(DownloadsManagerViewController(store: store), animated: true)
            }

        case 2:
            MarcoHaptics.selection()
            if indexPath.row == mountedMediaEntries.count {
                presentAddResourceLibrary()
                return
            }
            guard indexPath.row < mountedMediaEntries.count else { return }
            let entry = mountedMediaEntries[indexPath.row]
            let browser = makeBrowserViewController(for: entry)
            navigationController?.pushViewController(browser, animated: true)

        default:
            break
        }
    }

    public func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard indexPath.section == 2, indexPath.row < mountedMediaEntries.count else { return nil }
        let entry = mountedMediaEntries[indexPath.row]

        switch entry {
        case .emby, .mediaAccount:
            let removeAction = UIContextualAction(style: .destructive, title: "移除") { [weak self] _, _, done in
                self?.removeMountedEntry(entry)
                done(true)
            }
            removeAction.image = MarcoSymbols.image("trash", pointSize: 15, weight: .semibold, hierarchicalColor: .white)

            let editAction = UIContextualAction(style: .normal, title: "编辑") { [weak self] _, _, done in
                self?.editMountedEntry(entry)
                done(true)
            }
            editAction.backgroundColor = MarcoColors.accentTint
            editAction.image = MarcoSymbols.image("pencil", pointSize: 15, weight: .semibold, hierarchicalColor: .white)

            let testAction = UIContextualAction(style: .normal, title: "测速/连通") { [weak self] _, _, done in
                self?.testConnectivityForMountedEntry(entry)
                done(true)
            }
            testAction.backgroundColor = MarcoColors.success
            testAction.image = MarcoSymbols.image("bolt.fill", pointSize: 15, weight: .semibold, hierarchicalColor: .white)

            let cfg = UISwipeActionsConfiguration(actions: [removeAction, editAction, testAction])
            cfg.performsFirstActionWithFullSwipe = false
            return cfg

        case .netdisk(let provider):
            let manageAction = UIContextualAction(style: .normal, title: "管理授权") { [weak self] _, _, done in
                guard let self = self else { done(false); return }
                ConfigCenterViewController.presentSheet(from: self, store: self.store, initialDriveFilter: provider)
                done(true)
            }
            manageAction.backgroundColor = MarcoColors.accentTint
            let cfg = UISwipeActionsConfiguration(actions: [manageAction])
            cfg.performsFirstActionWithFullSwipe = false
            return cfg
        }
    }
}
