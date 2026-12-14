// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — V6 Spatial Curated Discovery Showcase
// (Transparent Top Chrome + Dynamic Center-Card Ambient Glow + 5 Orderly Tactile Spatial Stages, Zero Grid Fallback)

import MarcoIOSCore
import UIKit

/// Backwards-compatible alias preserved for existing routes and simulator verification tests.
public typealias CuratedDiscoveryViewController = CuratedPosterWallViewController

// MARK: - Topic Metadata Descriptor (5 Orderly Spatial Topics, Zero Plain Grid Fallback)

private struct CuratedTopicDescriptor {
    let id: String
    let menuTitle: String
    let subtitle: String
    let stageIdentifier: String
    let accentHex: UInt32
    let symbolName: String

    var accentColor: UIColor {
        let r = CGFloat((accentHex >> 16) & 0xFF) / 255.0
        let g = CGFloat((accentHex >> 8) & 0xFF) / 255.0
        let b = CGFloat(accentHex & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }

    static let allTopics: [CuratedTopicDescriptor] = [
        CuratedTopicDescriptor(
            id: "weekly_trending",
            menuTitle: "院线热映",
            subtitle: "IMAX 弧形巨幕剧场台",
            stageIdentifier: "imax_arc",
            accentHex: 0xFF9F0A,
            symbolName: "film.fill"
        ),
        CuratedTopicDescriptor(
            id: "cn_hot",
            menuTitle: "华语强档",
            subtitle: "精装画册层叠翻页台",
            stageIdentifier: "hardcover_deck",
            accentHex: 0xFF5E3A,
            symbolName: "flame.fill"
        ),
        CuratedTopicDescriptor(
            id: "douban_top",
            menuTitle: "豆瓣高分",
            subtitle: "鎏金编年史阶梯长卷",
            stageIdentifier: "gold_chronicle",
            accentHex: 0xD4AF37,
            symbolName: "crown.fill"
        ),
        CuratedTopicDescriptor(
            id: "rotten_tomatoes",
            menuTitle: "烂番茄口碑",
            subtitle: "双面影评灯箱 · 胶片轨",
            stageIdentifier: "rotten_lightbox",
            accentHex: 0xFA320A,
            symbolName: "checkmark.seal.fill"
        ),
        CuratedTopicDescriptor(
            id: "cn_variety",
            menuTitle: "热门综艺",
            subtitle: "聚光灯舞台转盘",
            stageIdentifier: "variety_turntable",
            accentHex: 0xBF5AF2,
            symbolName: "sparkles"
        ),
    ]

    static let orderedIds: [String] = allTopics.map(\.id)
    static let validIdSet: Set<String> = Set(orderedIds)

    static func descriptor(for rawId: String?) -> CuratedTopicDescriptor {
        let normalized = normalize(rawId)
        return allTopics.first(where: { $0.id == normalized }) ?? allTopics[0]
    }

    static func normalize(_ rawId: String?) -> String {
        guard let raw = rawId?.trimmingCharacters(in: .whitespacesAndNewlines),
              validIdSet.contains(raw)
        else {
            return "weekly_trending"
        }
        return raw
    }
}

// MARK: - Weak CADisplayLink Proxy (Zero Retain Cycles Across All Spatial Stages)

private final class SpatialStageDisplayLinkProxy: NSObject {
    private let handler: (CADisplayLink) -> Void

    init(_ handler: @escaping (CADisplayLink) -> Void) {
        self.handler = handler
    }

    @objc func tick(_ link: CADisplayLink) {
        handler(link)
    }
}

// MARK: - Passthrough Container for Floating Top Chrome

private final class CuratedChromePassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

// MARK: - Common Spatial Stage Protocol & Helpers

private protocol CuratedSpatialStageView: UIView {
    var stageIdentifier: String { get }
    var interactiveStateSummary: String { get }
    var onSelectVideo: ((CmsVideo, UIView?) -> Void)? { get set }
    var onFocusedVideoChanged: ((CmsVideo, UIImage?, Bool) -> Void)? { get set }
    func updateVideos(_ videos: [CmsVideo])
    func applyPinchGesture(_ gesture: UIPinchGestureRecognizer)
    func applyPinchForTesting(scale: CGFloat)
    func triggerCreativeGestureForTesting()
    func pauseAnimations()
}

private enum CuratedStageCopyHelper {
    static func ratingText(for video: CmsVideo) -> String? {
        guard let score = video.doubanScore, score > 0 else { return nil }
        return String(format: "★ %.1f", score)
    }

    static func freshPercent(for video: CmsVideo) -> Int {
        if let rt = video.rtScore, rt > 0 {
            return min(max(rt, 50), 100)
        }
        if video.remarks.contains("%") {
            let digits = video.remarks.filter { $0.isNumber }
            if let parsed = Int(digits), parsed >= 50, parsed <= 100 {
                return parsed
            }
        }
        if let db = video.doubanScore, db > 0 {
            return min(max(Int(round(db * 10.6)), 82), 99)
        }
        return 92
    }

    static func audiencePercent(for video: CmsVideo) -> Int {
        if let db = video.doubanScore, db > 0 {
            return min(max(Int(round(db * 10.1)), 74), 98)
        }
        return max(freshPercent(for: video) - 4, 72)
    }

    static func eraBucket(for yearText: String) -> String {
        let digits = yearText.filter { $0.isNumber }
        if digits.count >= 4, let year = Int(digits.prefix(4)) {
            if year >= 2020 { return "2020s" }
            if year >= 2010 { return "2010s" }
            if year >= 2000 { return "2000s" }
            return "经典"
        }
        return "2020s"
    }

    static func conciseMeta(for video: CmsVideo) -> String {
        var parts: [String] = []
        if !video.year.isEmpty { parts.append(video.year) }
        if !video.area.isEmpty { parts.append(video.area) }
        if !video.remarks.isEmpty && !video.remarks.hasPrefix("豆瓣") && !video.remarks.contains("%") {
            parts.append(video.remarks)
        } else if !video.tag.isEmpty {
            parts.append(video.tag)
        }
        return parts.isEmpty ? "影院甄选高清片单" : parts.joined(separator: " · ")
    }

    static func conciseSynopsis(for video: CmsVideo) -> String {
        let desc = video.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !desc.isEmpty {
            return desc
        }
        var chunks: [String] = []
        if !video.director.isEmpty {
            chunks.append("导演：\(video.director)")
        }
        if !video.actor.isEmpty {
            chunks.append("主演：\(video.actor)")
        }
        if chunks.isEmpty {
            return "口碑高分甄选佳作，轻点进入详情自动匹配自有高速片源。"
        }
        return chunks.joined(separator: " · ")
    }

    static func criticConsensus(for video: CmsVideo) -> String {
        let desc = video.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !desc.isEmpty {
            return desc
        }
        if !video.actor.isEmpty {
            return "全球影评一致盛赞其视听质感与叙事张力，\(video.actor) 贡献了极具说服力的银幕表演。"
        }
        return "烂番茄新鲜认证口碑佳作，叙事节奏克制有力，摄影与配乐相得益彰。"
    }

    static func loadPoster(
        for video: CmsVideo,
        into imageView: UIImageView,
        maxDimension: CGFloat = 960,
        aspectRatio: CGFloat = 2.0 / 3.0,
        onReady: @escaping (UIImage, Bool) -> Void
    ) -> PosterImageLoadToken? {
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: video.poster,
            isPrivate: false,
            title: video.title,
            year: video.year
        ) {
            imageView.image = cached
            onReady(cached, true)
            return nil
        }

        let placeholder = PosterImageLoader.makeStudioPlaceholder(
            title: video.title,
            subtitle: video.remarks,
            seed: video.id,
            aspectRatio: aspectRatio,
            includeText: false
        )
        imageView.image = placeholder
        onReady(placeholder, false)

        return PosterImageLoader.shared.loadImage(
            urlString: video.poster,
            isPrivate: false,
            title: video.title,
            year: video.year,
            preferHighRes: false,
            maxPixelDimension: maxDimension
        ) { [weak imageView] loaded in
            guard let loaded = loaded else { return }
            imageView?.image = loaded
            onReady(loaded, true)
        }
    }
}

// MARK: - Reusable Glass Capsule Pill Selector Strip (Era & Genre Filters)

private final class SpatialCapsuleStripView: UIView {
    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private var pillButtons: [UIButton] = []
    private var titles: [String] = []
    private var accents: [UIColor] = []
    private var selectedIndex: Int = 0

    var onSelectIndex: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = .clear
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.clipsToBounds = false
        addSubview(scrollView)

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .horizontal
        stackView.alignment = .center
        stackView.spacing = 8
        scrollView.addSubview(stackView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stackView.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor, constant: 14),
            stackView.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor, constant: -14),
            stackView.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let contentW = stackView.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).width + 28.0
        let targetInset: CGFloat = contentW < bounds.width ? floor((bounds.width - contentW) * 0.5) : 0.0
        if abs(scrollView.contentInset.left - targetInset) > 0.5 {
            scrollView.contentInset = UIEdgeInsets(top: 0, left: targetInset, bottom: 0, right: targetInset)
        }
    }

    func configure(titles: [String], accents: [UIColor], selectedIndex: Int) {
        self.titles = titles
        self.accents = accents
        self.selectedIndex = min(max(selectedIndex, 0), max(titles.count - 1, 0))

        for btn in pillButtons {
            stackView.removeArrangedSubview(btn)
            btn.removeFromSuperview()
        }
        pillButtons.removeAll()

        for (idx, title) in titles.enumerated() {
            let button = UIButton(type: .system)
            button.tag = idx
            button.setTitle(title, for: .normal)
            button.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
            button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 13, bottom: 6, right: 13)
            button.layer.cornerRadius = 15
            button.layer.cornerCurve = .continuous
            button.layer.borderWidth = 0.75
            button.addTarget(self, action: #selector(handlePillTapped(_:)), for: .touchUpInside)
            stackView.addArrangedSubview(button)
            pillButtons.append(button)
        }

        updateSelectionAppearance()
        setNeedsLayout()
    }

    func select(index: Int) {
        guard index >= 0 && index < pillButtons.count else { return }
        selectedIndex = index
        updateSelectionAppearance()
    }

    private func updateSelectionAppearance() {
        for (idx, button) in pillButtons.enumerated() {
            let isSelected = idx == selectedIndex
            let accent = idx < accents.count ? accents[idx] : UIColor.white
            if isSelected {
                button.backgroundColor = accent.withAlphaComponent(0.92)
                let darkInk = !AmbientGlowView.shouldUseLightForeground(over: accent)
                button.setTitleColor(darkInk ? UIColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 1.0) : .white, for: .normal)
                button.layer.borderColor = UIColor.white.withAlphaComponent(0.42).cgColor
                button.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
            } else {
                button.backgroundColor = UIColor.white.withAlphaComponent(0.10)
                button.setTitleColor(UIColor.white.withAlphaComponent(0.76), for: .normal)
                button.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
                button.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
            }
        }
    }

    @objc private func handlePillTapped(_ sender: UIButton) {
        let idx = sender.tag
        guard idx != selectedIndex, idx >= 0, idx < titles.count else { return }
        selectedIndex = idx
        MarcoHaptics.selection()
        updateSelectionAppearance()
        onSelectIndex?(idx)
    }
}

// MARK: - Stage 1: weekly_trending (院线热映) — CuratedImaxArcStageView (IMAX 弧形巨幕剧场台)

private final class CuratedImaxArcStageView: UIView, CuratedSpatialStageView, UIGestureRecognizerDelegate {
    private final class ImaxPosterCardView: UIView {
        let posterImageView = UIImageView()
        let reflectionContainer = UIView()
        let reflectionImageView = UIImageView()
        private let reflectionMaskLayer = CAGradientLayer()
        private let sheenLayer = CAGradientLayer()
        private let xrayPill = UILabel()
        private let rankPill = UILabel()

        var loadToken: PosterImageLoadToken?
        var loadedImage: UIImage?
        var loadedImageIsReal: Bool = false
        var videoId: String = ""

        override init(frame: CGRect) {
            super.init(frame: frame)
            setup()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            loadToken?.cancel()
        }

        private func setup() {
            backgroundColor = .clear
            clipsToBounds = false

            posterImageView.contentMode = .scaleAspectFill
            posterImageView.clipsToBounds = true
            posterImageView.layer.cornerRadius = 18
            posterImageView.layer.cornerCurve = .continuous
            posterImageView.layer.borderWidth = 1.0
            posterImageView.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
            addSubview(posterImageView)

            sheenLayer.type = .axial
            sheenLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
            sheenLayer.endPoint = CGPoint(x: 0.8, y: 0.65)
            sheenLayer.colors = [
                UIColor.white.withAlphaComponent(0.18).cgColor,
                UIColor.white.withAlphaComponent(0.02).cgColor,
                UIColor.clear.cgColor,
            ]
            sheenLayer.locations = [0.0, 0.34, 0.72]
            posterImageView.layer.addSublayer(sheenLayer)

            rankPill.font = MarcoTypography.monospacedDigits(size: 11, weight: .heavy, textStyle: .caption2)
            rankPill.textColor = .white
            rankPill.backgroundColor = UIColor.black.withAlphaComponent(0.62)
            rankPill.textAlignment = .center
            rankPill.layer.cornerRadius = 8
            rankPill.layer.cornerCurve = .continuous
            rankPill.clipsToBounds = true
            rankPill.layer.borderWidth = 0.5
            rankPill.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
            posterImageView.addSubview(rankPill)

            xrayPill.font = MarcoTypography.monospacedDigits(size: 11, weight: .bold, textStyle: .caption2)
            xrayPill.textColor = UIColor(red: 0.10, green: 0.06, blue: 0.01, alpha: 1.0)
            xrayPill.backgroundColor = UIColor(red: 1.0, green: 0.78, blue: 0.24, alpha: 0.94)
            xrayPill.textAlignment = .center
            xrayPill.layer.cornerRadius = 9
            xrayPill.layer.cornerCurve = .continuous
            xrayPill.clipsToBounds = true
            xrayPill.isHidden = true
            posterImageView.addSubview(xrayPill)

            // Soft mirrored floor reflection directly beneath the upright IMAX screen
            reflectionContainer.isUserInteractionEnabled = false
            reflectionContainer.clipsToBounds = true
            reflectionContainer.alpha = 0.0
            addSubview(reflectionContainer)

            reflectionImageView.contentMode = .scaleAspectFill
            reflectionImageView.clipsToBounds = true
            reflectionImageView.layer.cornerRadius = 18
            reflectionImageView.layer.cornerCurve = .continuous
            reflectionImageView.transform = CGAffineTransform(scaleX: 1.0, y: -1.0)
            reflectionContainer.addSubview(reflectionImageView)

            reflectionMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
            reflectionMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
            reflectionMaskLayer.colors = [
                UIColor.white.withAlphaComponent(0.32).cgColor,
                UIColor.white.withAlphaComponent(0.11).cgColor,
                UIColor.clear.cgColor,
            ]
            reflectionMaskLayer.locations = [0.0, 0.44, 1.0]
            reflectionContainer.layer.mask = reflectionMaskLayer
        }

        func configure(video: CmsVideo, rank: Int, xrayEnabled: Bool, onImageReady: @escaping (UIImage, Bool) -> Void) {
            loadToken?.cancel()
            videoId = video.id
            loadedImageIsReal = false
            rankPill.text = "  #\(rank)  "
            let scorePart = CuratedStageCopyHelper.ratingText(for: video) ?? "IMAX 热映"
            xrayPill.text = "  \(scorePart) · \(video.remarks.isEmpty ? "高分" : video.remarks)  "
            xrayPill.isHidden = !xrayEnabled

            loadToken = CuratedStageCopyHelper.loadPoster(
                for: video,
                into: posterImageView,
                maxDimension: 1200
            ) { [weak self] img, isReal in
                guard let self = self, self.videoId == video.id else { return }
                self.loadedImage = img
                self.loadedImageIsReal = isReal
                self.reflectionImageView.image = img
                onImageReady(img, isReal)
            }
        }

        func setXRayEnabled(_ enabled: Bool) {
            xrayPill.isHidden = !enabled
        }

        func layoutCard(posterSize: CGSize, focusWeight: CGFloat) {
            let reflectionH = round(posterSize.height * 0.22)
            bounds = CGRect(x: 0, y: 0, width: posterSize.width, height: posterSize.height)
            posterImageView.frame = bounds
            sheenLayer.frame = bounds

            let rankSize = rankPill.sizeThatFits(CGSize(width: 120, height: 22))
            rankPill.frame = CGRect(x: 12, y: 12, width: max(rankSize.width + 8, 36), height: 22)

            let xrayW = min(max(xrayPill.sizeThatFits(CGSize(width: posterSize.width - 24, height: 22)).width + 10, 86), posterSize.width - 24)
            xrayPill.frame = CGRect(x: posterSize.width - xrayW - 12, y: 12, width: xrayW, height: 22)

            reflectionContainer.frame = CGRect(x: 0, y: posterSize.height + 6, width: posterSize.width, height: reflectionH)
            reflectionImageView.frame = CGRect(x: 0, y: 0, width: posterSize.width, height: posterSize.height)
            reflectionMaskLayer.frame = reflectionContainer.bounds
            reflectionContainer.alpha = max(0.0, (focusWeight - 0.55) / 0.45)

            let borderAlpha = 0.16 + focusWeight * 0.26
            posterImageView.layer.borderColor = UIColor.white.withAlphaComponent(borderAlpha).cgColor
        }
    }

    var stageIdentifier: String { "imax_arc" }
    var onSelectVideo: ((CmsVideo, UIView?) -> Void)?
    var onFocusedVideoChanged: ((CmsVideo, UIImage?, Bool) -> Void)?

    var interactiveStateSummary: String {
        let modeName = isSingleHeroMode ? "singleHero" : "fiveCardArc"
        return String(
            format: "weekly_trending|mode=%@|zoom=%.2f|xray=%@|idx=%d",
            modeName,
            zoomProgress,
            cinemaXRayEnabled ? "true" : "false",
            focusedIndex
        )
    }

    private static let perspectiveDistance: CGFloat = 1100.0
    private static let flankYawRadians: CGFloat = 22.0 * .pi / 180.0

    private var videos: [CmsVideo] = []
    private var cardViews: [ImaxPosterCardView] = []
    private var projectedRects: [CGRect] = []
    private var scrollOffset: CGFloat = 0.0
    private var scrollVelocity: CGFloat = 0.0
    private var targetSnapOffset: CGFloat?
    private var focusedIndex: Int = 0
    private var isPanning: Bool = false

    private var isSingleHeroMode: Bool = false
    private var zoomProgress: CGFloat = 0.0 // 0 = fiveCardArc, 1 = singleHero
    private var targetZoomProgress: CGFloat?
    private var pinchStartZoom: CGFloat = 0.0
    private var cinemaXRayEnabled: Bool = false

    private let carouselStage = UIView()
    private let floorGlowLayer = CAGradientLayer()
    private let captionStack = UIStackView()
    private let titleLabel = UILabel()
    private let metaRow = UIStackView()
    private let ratingPill = UILabel()
    private let metaLabel = UILabel()
    private let modeCaptionLabel = UILabel()

    private var panGesture: UIPanGestureRecognizer!
    private var tapGesture: UITapGestureRecognizer!
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
    }

    private func setup() {
        backgroundColor = .clear
        clipsToBounds = false
        accessibilityIdentifier = "marco.curated.stage.imax_arc"

        carouselStage.backgroundColor = .clear
        carouselStage.clipsToBounds = false
        var persp = CATransform3DIdentity
        persp.m34 = -1.0 / Self.perspectiveDistance
        carouselStage.layer.sublayerTransform = persp
        addSubview(carouselStage)

        floorGlowLayer.type = .radial
        floorGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        floorGlowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        floorGlowLayer.colors = [
            UIColor.white.withAlphaComponent(0.12).cgColor,
            UIColor.white.withAlphaComponent(0.03).cgColor,
            UIColor.clear.cgColor,
        ]
        floorGlowLayer.locations = [0.0, 0.52, 1.0]
        carouselStage.layer.addSublayer(floorGlowLayer)

        captionStack.axis = .vertical
        captionStack.alignment = .center
        captionStack.spacing = 6
        captionStack.isUserInteractionEnabled = false
        addSubview(captionStack)

        titleLabel.font = UIFont.systemFont(ofSize: 23, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.layer.shadowColor = UIColor.black.cgColor
        titleLabel.layer.shadowOpacity = 0.72
        titleLabel.layer.shadowOffset = CGSize(width: 0, height: 2)
        titleLabel.layer.shadowRadius = 10

        metaRow.axis = .horizontal
        metaRow.alignment = .center
        metaRow.spacing = 8

        ratingPill.font = MarcoTypography.monospacedDigits(size: 12, weight: .bold, textStyle: .caption1)
        ratingPill.textColor = MarcoColors.ratingGold
        ratingPill.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        ratingPill.layer.cornerRadius = 7
        ratingPill.layer.cornerCurve = .continuous
        ratingPill.clipsToBounds = true

        metaLabel.font = UIFont.systemFont(ofSize: 13, weight: .medium)
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        metaLabel.textAlignment = .center
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail

        metaRow.addArrangedSubview(ratingPill)
        metaRow.addArrangedSubview(metaLabel)

        modeCaptionLabel.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .medium, textStyle: .caption2)
        modeCaptionLabel.textColor = UIColor.white.withAlphaComponent(0.48)
        modeCaptionLabel.textAlignment = .center

        captionStack.addArrangedSubview(titleLabel)
        captionStack.addArrangedSubview(metaRow)
        captionStack.addArrangedSubview(modeCaptionLabel)

        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.maximumNumberOfTouches = 1
        panGesture.delegate = self
        addGestureRecognizer(panGesture)

        tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        addGestureRecognizer(tapGesture)
    }

    func updateVideos(_ videos: [CmsVideo]) {
        self.videos = videos
        for v in cardViews {
            v.removeFromSuperview()
        }
        cardViews.removeAll()
        projectedRects = Array(repeating: .zero, count: videos.count)

        for (idx, video) in videos.enumerated() {
            let card = ImaxPosterCardView()
            card.configure(video: video, rank: idx + 1, xrayEnabled: cinemaXRayEnabled) { [weak self] img, isReal in
                guard let self = self, idx == self.focusedIndex, idx < self.videos.count else { return }
                self.onFocusedVideoChanged?(self.videos[idx], img, isReal)
            }
            carouselStage.addSubview(card)
            cardViews.append(card)
        }

        let startIdx = min(focusedIndex, max(0, videos.count - 1))
        focusedIndex = startIdx
        scrollOffset = CGFloat(startIdx)
        targetSnapOffset = nil
        scrollVelocity = 0
        updateCaption()
        notifyFocusedVideo()
        setNeedsLayout()
        layoutCards()
    }

    func applyPinchGesture(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStartZoom = zoomProgress
            targetZoomProgress = nil
        case .changed:
            let delta = CGFloat(log2(Double(max(gesture.scale, 0.25)))) * 0.95
            zoomProgress = min(max(pinchStartZoom + delta, 0.0), 1.0)
            isSingleHeroMode = zoomProgress >= 0.5
            updateCaption()
            layoutCards()
        case .ended, .cancelled, .failed:
            let target: CGFloat = zoomProgress >= 0.48 ? 1.0 : 0.0
            let changed = (target >= 0.5) != isSingleHeroMode
            isSingleHeroMode = target >= 0.5
            if changed { MarcoHaptics.selection() }
            targetZoomProgress = target
            ensureDisplayLink()
            updateCaption()
        default:
            break
        }
    }

    func applyPinchForTesting(scale: CGFloat) {
        if scale > 1.15 {
            isSingleHeroMode = true
            zoomProgress = 1.0
        } else if scale < 0.85 {
            isSingleHeroMode = false
            zoomProgress = 0.0
        } else {
            isSingleHeroMode.toggle()
            zoomProgress = isSingleHeroMode ? 1.0 : 0.0
        }
        targetZoomProgress = nil
        updateCaption()
        layoutCards()
    }

    func triggerCreativeGestureForTesting() {
        cinemaXRayEnabled.toggle()
        MarcoHaptics.medium()
        for card in cardViews {
            card.setXRayEnabled(cinemaXRayEnabled)
        }
        updateCaption()
    }

    func pauseAnimations() {
        displayLink?.isPaused = true
        lastTimestamp = 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 1, b.height > 1 else { return }

        let isCompactV = b.height < 360
        let captionH: CGFloat = isCompactV ? 66 : 92
        carouselStage.frame = CGRect(x: 0, y: 0, width: b.width, height: max(b.height - captionH, 120))

        var persp = CATransform3DIdentity
        persp.m34 = -1.0 / Self.perspectiveDistance
        carouselStage.layer.sublayerTransform = persp

        captionStack.frame = CGRect(
            x: 20,
            y: carouselStage.frame.maxY + (isCompactV ? 2 : 6),
            width: max(b.width - 40, 120),
            height: captionH - 6
        )
        titleLabel.font = UIFont.systemFont(ofSize: b.width >= 700 ? 26 : (isCompactV ? 18 : 22), weight: .bold)

        layoutCards()
    }

    private func cardPosterSize(in stageBounds: CGRect) -> CGSize {
        let isCompactV = stageBounds.height < 260
        let maxH = max(stageBounds.height * (isCompactV ? 0.82 : 0.74), 116)
        let idealW: CGFloat = stageBounds.width >= 700
            ? min(stageBounds.width * 0.28, 250)
            : min(stageBounds.width * 0.56, 224)
        let unclampedH = round(idealW * 1.46)
        let h = min(unclampedH, maxH)
        let w = (h < unclampedH) ? round(h / 1.46) : idealW
        return CGSize(width: max(w, 86), height: max(h, 116))
    }

    private func layoutCards() {
        let stageBounds = carouselStage.bounds
        guard stageBounds.width > 1, stageBounds.height > 1, !cardViews.isEmpty else { return }

        let baseSize = cardPosterSize(in: stageBounds)
        let centerX = stageBounds.midX
        let centerY = stageBounds.midY - (stageBounds.height > 300 ? 12.0 : 4.0)
        let zMode = min(max(zoomProgress, 0.0), 1.0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let glowW = baseSize.width * (1.35 + 0.18 * zMode)
        floorGlowLayer.frame = CGRect(
            x: centerX - glowW * 0.5,
            y: centerY + baseSize.height * 0.44,
            width: glowW,
            height: 44
        )

        if projectedRects.count != cardViews.count {
            projectedRects = Array(repeating: .zero, count: cardViews.count)
        }

        for (idx, card) in cardViews.enumerated() {
            let rel = CGFloat(idx) - scrollOffset
            let absRel = abs(rel)

            if absRel > 2.65 {
                card.isHidden = true
                projectedRects[idx] = .zero
                continue
            }
            card.isHidden = false

            let focusWeight = exp(-(rel * rel) / 0.34)
            let clampedRel = min(max(rel, -2.5), 2.5)
            let sign: CGFloat = clampedRel >= 0 ? 1.0 : -1.0

            // Orderly 5-card IMAX arc spacing: +/-1 at 0.84 scale, +/-2 at 0.70 scale, curving inward at +/-22 deg
            let baseSpreadX: CGFloat = baseSize.width * (0.76 + 0.42 * zMode)
            let xOffset: CGFloat
            if absRel <= 1.0 {
                xOffset = clampedRel * baseSpreadX
            } else {
                let extra = absRel - 1.0
                xOffset = sign * (baseSpreadX + extra * baseSize.width * (0.64 + 0.30 * zMode))
            }

            let arcScale: CGFloat
            if absRel <= 1.0 {
                arcScale = 1.0 - absRel * 0.16
            } else {
                arcScale = max(0.62, 0.84 - (absRel - 1.0) * 0.14)
            }
            let heroBoost: CGFloat = focusWeight * (0.12 * zMode)
            let finalScale = arcScale + heroBoost

            // Center card stays strictly 0 deg upright; flanking cards curve inward cleanly at +/-22 deg
            let yawRamp = min(absRel, 1.0)
            let smoothYawRamp = yawRamp * yawRamp * (3.0 - 2.0 * yawRamp)
            let yaw = -sign * Self.flankYawRadians * smoothYawRamp

            let posZ = focusWeight * 52.0 - absRel * (64.0 + 36.0 * zMode)
            let yOffset = absRel * absRel * 5.0

            card.layer.transform = CATransform3DIdentity
            card.layoutCard(posterSize: baseSize, focusWeight: focusWeight)
            card.center = CGPoint(x: centerX, y: centerY)

            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, xOffset, yOffset, posZ)
            t = CATransform3DRotate(t, yaw, 0, 1, 0)
            t = CATransform3DScale(t, finalScale, finalScale, 1.0)
            card.layer.transform = t
            card.layer.zPosition = posZ + 120.0

            let baseAlpha = max(0.0, 1.0 - max(0.0, absRel - 1.65) * 0.65)
            let flankDimInHero = 1.0 - (1.0 - focusWeight) * (0.82 * zMode)
            card.alpha = min(max(baseAlpha * flankDimInHero, 0.08), 1.0)

            let persp = Self.perspectiveDistance / max(Self.perspectiveDistance - posZ, 180.0)
            let projW = baseSize.width * finalScale * persp
            let projH = baseSize.height * finalScale * persp
            let projX = centerX + xOffset * persp
            let projY = centerY + yOffset * persp
            projectedRects[idx] = CGRect(x: projX - projW * 0.5, y: projY - projH * 0.5, width: projW, height: projH)
        }

        CATransaction.commit()
    }

    private func updateCaption() {
        guard !videos.isEmpty else {
            titleLabel.text = "院线热映"
            ratingPill.isHidden = true
            metaLabel.text = "正在加载精彩影单…"
            modeCaptionLabel.text = ""
            return
        }
        let idx = min(max(focusedIndex, 0), videos.count - 1)
        let video = videos[idx]
        titleLabel.text = video.title

        if let rating = CuratedStageCopyHelper.ratingText(for: video) {
            ratingPill.text = "  \(rating)  "
            ratingPill.isHidden = false
        } else {
            ratingPill.isHidden = true
        }
        metaLabel.text = CuratedStageCopyHelper.conciseMeta(for: video)

        let modeTitle = isSingleHeroMode ? "单张巨幕" : "五卡弧形全景"
        let xrayTag = cinemaXRayEnabled ? " · 聚光灯开" : ""
        modeCaptionLabel.text = "\(idx + 1) / \(videos.count) · \(modeTitle)\(xrayTag)"
    }

    private func notifyFocusedVideo() {
        guard focusedIndex >= 0 && focusedIndex < videos.count else { return }
        let video = videos[focusedIndex]
        let card = focusedIndex < cardViews.count ? cardViews[focusedIndex] : nil
        onFocusedVideoChanged?(video, card?.loadedImage, card?.loadedImageIsReal ?? false)
    }

    // MARK: - Gestures & 120Hz Physics

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGesture {
            let startX = gestureRecognizer.location(in: self).x
            if startX < 28.0 { return false }
            let vel = panGesture.velocity(in: self)
            return abs(vel.x) >= abs(vel.y) * 0.6
        }
        return true
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard !videos.isEmpty else { return }
        let maxIdx = CGFloat(max(0, videos.count - 1))
        let unitW = max(cardPosterSize(in: carouselStage.bounds).width * 0.78, 120.0)

        switch gesture.state {
        case .began:
            isPanning = true
            scrollVelocity = 0
            targetSnapOffset = nil
            pauseAnimations()
        case .changed:
            let tx = gesture.translation(in: self).x
            gesture.setTranslation(.zero, in: self)
            var next = scrollOffset - tx / unitW
            if next < 0 {
                next *= 0.35
            } else if next > maxIdx {
                next = maxIdx + (next - maxIdx) * 0.35
            }
            scrollOffset = next
            syncFocusedIndex(haptic: true)
            layoutCards()
        case .ended, .cancelled, .failed:
            isPanning = false
            let velX = gesture.velocity(in: self).x
            let rawVel = -velX / unitW
            scrollVelocity = min(max(rawVel, -10.0), 10.0)
            if abs(scrollVelocity) < 0.45 {
                scrollVelocity = 0
                targetSnapOffset = min(max(round(scrollOffset), 0), maxIdx)
            }
            ensureDisplayLink()
        default:
            break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard !videos.isEmpty else { return }
        let pt = gesture.location(in: carouselStage)

        var bestIdx: Int?
        var highestZ: CGFloat = -CGFloat.greatestFiniteMagnitude
        for idx in 0..<min(projectedRects.count, cardViews.count) {
            guard !cardViews[idx].isHidden else { continue }
            if projectedRects[idx].insetBy(dx: -8, dy: -8).contains(pt) {
                let z = cardViews[idx].layer.zPosition
                if z > highestZ {
                    highestZ = z
                    bestIdx = idx
                }
            }
        }

        guard let hitIdx = bestIdx else { return }
        MarcoHaptics.selection()
        if hitIdx == focusedIndex {
            onSelectVideo?(videos[hitIdx], cardViews[hitIdx].posterImageView)
        } else {
            scrollVelocity = 0
            targetSnapOffset = CGFloat(hitIdx)
            ensureDisplayLink()
        }
    }

    private func syncFocusedIndex(haptic: Bool) {
        guard !videos.isEmpty else { return }
        let nearest = min(max(Int(round(scrollOffset)), 0), videos.count - 1)
        guard nearest != focusedIndex else { return }
        focusedIndex = nearest
        if haptic { MarcoHaptics.selection() }
        updateCaption()
        notifyFocusedVideo()
    }

    private func ensureDisplayLink() {
        if displayLink == nil {
            let proxy = SpatialStageDisplayLinkProxy { [weak self] link in
                self?.stepDisplayLink(link)
            }
            let link = CADisplayLink(target: proxy, selector: #selector(SpatialStageDisplayLinkProxy.tick(_:)))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        lastTimestamp = 0
        displayLink?.isPaused = false
    }

    private func stepDisplayLink(_ link: CADisplayLink) {
        guard !videos.isEmpty else {
            pauseAnimations()
            return
        }
        let dt: CGFloat = lastTimestamp > 0
            ? CGFloat(min(max(link.timestamp - lastTimestamp, 1.0 / 240.0), 1.0 / 30.0))
            : (1.0 / 120.0)
        lastTimestamp = link.timestamp
        let maxIdx = CGFloat(max(0, videos.count - 1))

        if !isPanning {
            if let snap = targetSnapOffset {
                let diff = snap - scrollOffset
                if abs(diff) < 0.002 {
                    scrollOffset = snap
                    targetSnapOffset = nil
                    scrollVelocity = 0
                } else {
                    scrollOffset += diff * (1.0 - exp(-13.0 * dt))
                }
            } else {
                scrollOffset += scrollVelocity * dt
                scrollVelocity *= pow(0.05, dt)
                if scrollOffset < 0 {
                    scrollOffset += (0 - scrollOffset) * (1.0 - exp(-16.0 * dt))
                    scrollVelocity *= 0.6
                } else if scrollOffset > maxIdx {
                    scrollOffset += (maxIdx - scrollOffset) * (1.0 - exp(-16.0 * dt))
                    scrollVelocity *= 0.6
                }
                if abs(scrollVelocity) < 0.35 {
                    scrollVelocity = 0
                    targetSnapOffset = min(max(round(scrollOffset), 0), maxIdx)
                }
            }
        }

        if let targetZ = targetZoomProgress {
            let diffZ = targetZ - zoomProgress
            if abs(diffZ) < 0.003 {
                zoomProgress = targetZ
                targetZoomProgress = nil
            } else {
                zoomProgress += diffZ * (1.0 - exp(-12.0 * dt))
            }
        }

        syncFocusedIndex(haptic: true)
        layoutCards()

        if !isPanning && targetSnapOffset == nil && abs(scrollVelocity) < 0.005 && targetZoomProgress == nil {
            pauseAnimations()
        }
    }
}

// MARK: - Stage 2: cn_hot (华语强档) — CuratedHardcoverDeckStageView (120Hz 精装画册层叠物理翻页台)

private final class HardcoverPassthroughStackView: UIStackView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

public final class CuratedHardcoverDeckStageView: UIView, UIGestureRecognizerDelegate {
    private final class HardcoverPlateView: UIView {
        let posterImageView = UIImageView()
        let spineSheenLayer = CAGradientLayer()
        let dimScrimLayer = CALayer()
        private let spineRidgeLayer = CAGradientLayer()
        private let pageEdgeLayer = CALayer()
        private let updateBadge = UILabel()

        var loadToken: PosterImageLoadToken?
        var loadedImage: UIImage?
        var loadedImageIsReal: Bool = false
        var videoId: String = ""
        var boundIndex: Int = -1

        private var cachedBadgeSize: CGSize = .zero
        private var lastShadowBoundsSize: CGSize = .zero
        private var badgeNeedsFrameUpdate: Bool = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            setup()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            loadToken?.cancel()
        }

        private func setup() {
            backgroundColor = .clear
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.56
            layer.shadowRadius = 16
            layer.shadowOffset = CGSize(width: 4, height: 10)

            posterImageView.contentMode = .scaleAspectFill
            posterImageView.clipsToBounds = true
            posterImageView.layer.cornerRadius = 14
            posterImageView.layer.cornerCurve = .continuous
            posterImageView.layer.borderWidth = 0.75
            posterImageView.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
            addSubview(posterImageView)

            // Static tactile hardcover book-spine ridge along left edge
            spineRidgeLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
            spineRidgeLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
            spineRidgeLayer.colors = [
                UIColor.black.withAlphaComponent(0.36).cgColor,
                UIColor.white.withAlphaComponent(0.22).cgColor,
                UIColor.black.withAlphaComponent(0.14).cgColor,
                UIColor.clear.cgColor,
            ]
            spineRidgeLayer.locations = [0.0, 0.28, 0.55, 1.0]
            posterImageView.layer.addSublayer(spineRidgeLayer)

            // Crisp right-edge ivory book-pages trim
            pageEdgeLayer.backgroundColor = UIColor(red: 0.94, green: 0.92, blue: 0.87, alpha: 0.42).cgColor
            posterImageView.layer.addSublayer(pageEdgeLayer)

            // Dynamic specular light sweep modulated at 120Hz as cards glide into focus or flip past
            spineSheenLayer.type = .axial
            spineSheenLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
            spineSheenLayer.endPoint = CGPoint(x: 0.96, y: 0.72)
            spineSheenLayer.colors = [
                UIColor.clear.cgColor,
                UIColor.white.withAlphaComponent(0.28).cgColor,
                UIColor.white.withAlphaComponent(0.08).cgColor,
                UIColor.clear.cgColor,
            ]
            spineSheenLayer.locations = [0.0, 0.34, 0.56, 1.0]
            spineSheenLayer.opacity = 0.16
            posterImageView.layer.addSublayer(spineSheenLayer)

            // Depth darkening scrim for receding stack cards (0.0 on front hero card)
            dimScrimLayer.backgroundColor = UIColor.black.cgColor
            dimScrimLayer.opacity = 0.0
            posterImageView.layer.addSublayer(dimScrimLayer)

            updateBadge.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
            updateBadge.textColor = .white
            updateBadge.backgroundColor = UIColor(red: 0.92, green: 0.30, blue: 0.20, alpha: 0.94)
            updateBadge.textAlignment = .center
            updateBadge.layer.cornerRadius = 8
            updateBadge.layer.cornerCurve = .continuous
            updateBadge.clipsToBounds = true
            posterImageView.addSubview(updateBadge)
        }

        func prepareForRecycle() {
            loadToken?.cancel()
            loadToken = nil
            videoId = ""
            boundIndex = -1
            loadedImage = nil
            loadedImageIsReal = false
            isHidden = true
            layer.transform = CATransform3DIdentity
            alpha = 1.0
            dimScrimLayer.opacity = 0.0
            spineSheenLayer.opacity = 0.16
        }

        func configure(video: CmsVideo, showBadge: Bool, onReady: @escaping (UIImage, Bool) -> Void) {
            loadToken?.cancel()
            videoId = video.id
            loadedImageIsReal = false

            let badgeText = video.remarks.isEmpty ? "热播中" : video.remarks
            updateBadge.text = "  \(badgeText)  "
            updateBadge.isHidden = !showBadge

            // Measure badge text ONCE during configure (never per 120Hz frame)
            if showBadge {
                let measured = updateBadge.sizeThatFits(CGSize(width: 240, height: 22))
                cachedBadgeSize = CGSize(width: max(ceil(measured.width) + 6.0, 48.0), height: 22.0)
                badgeNeedsFrameUpdate = true
                if lastShadowBoundsSize.width > 24.0 {
                    applyCachedBadgeFrame(forCardWidth: lastShadowBoundsSize.width)
                }
            } else {
                cachedBadgeSize = .zero
                badgeNeedsFrameUpdate = false
            }

            loadToken = CuratedStageCopyHelper.loadPoster(
                for: video,
                into: posterImageView,
                maxDimension: 1080
            ) { [weak self] img, isReal in
                guard let self = self, self.videoId == video.id else { return }
                self.loadedImage = img
                self.loadedImageIsReal = isReal
                onReady(img, isReal)
            }
        }

        func applyCardGeometryIfNeeded(_ size: CGSize) {
            guard size.width > 1, size.height > 1 else { return }
            let sizeChanged = abs(lastShadowBoundsSize.width - size.width) > 0.25
                || abs(lastShadowBoundsSize.height - size.height) > 0.25

            if sizeChanged {
                lastShadowBoundsSize = size
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                bounds = CGRect(origin: .zero, size: size)
                posterImageView.frame = bounds
                spineRidgeLayer.frame = CGRect(x: 0, y: 0, width: 16, height: size.height)
                pageEdgeLayer.frame = CGRect(x: size.width - 2.0, y: 4, width: 2.0, height: max(size.height - 8, 4))
                spineSheenLayer.frame = bounds
                dimScrimLayer.frame = bounds
                layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 14).cgPath
                CATransaction.commit()
                badgeNeedsFrameUpdate = true
            }

            if badgeNeedsFrameUpdate && !updateBadge.isHidden {
                applyCachedBadgeFrame(forCardWidth: size.width)
            }
        }

        private func applyCachedBadgeFrame(forCardWidth cardWidth: CGFloat) {
            let maxW = max(cardWidth - 20.0, 48.0)
            let clampedW = min(max(cachedBadgeSize.width, 48.0), maxW)
            updateBadge.frame = CGRect(x: 10, y: 10, width: clampedW, height: 22)
            badgeNeedsFrameUpdate = false
        }
    }

    // MARK: - Spatial Stage Contract & Continuous Ambient Blend Callback

    var stageIdentifier: String { "hardcover_deck" }
    var onSelectVideo: ((CmsVideo, UIView?) -> Void)?
    var onFocusedVideoChanged: ((CmsVideo, UIImage?, Bool) -> Void)?
    var onContinuousAmbientBlend: ((UIColor, UIColor, CGFloat) -> Void)?

    var interactiveStateSummary: String {
        let sortName = sortByRating ? "rating" : "heat"
        return String(format: "cn_hot|spread=%.2f|sort=%@|idx=%d", stackSpread, sortName, focusedIndex)
    }

    // MARK: - Testing & QA Inspection Hooks

    public var scrollPositionForTesting: CGFloat { scrollPosition }
    public var focusedIndexForTesting: Int { focusedIndex }
    public var isSettledForTesting: Bool { isSettled }
    public var residentPlateIndicesForTesting: [Int] { residentPlates.keys.sorted() }
    public private(set) var totalPlateConfigureCountForTesting: Int = 0

    public func residentPlateObjectIdentifierForTesting(at index: Int) -> ObjectIdentifier? {
        residentPlates[index].map(ObjectIdentifier.init)
    }

    public func simulateContinuousDragForTesting(deltaCards: CGFloat, releaseVelocityCardsPerSec: CGFloat) {
        guard !orderedVideos.isEmpty else { return }
        pauseAnimations()
        isPanning = false
        isSettled = false
        let maxIdx = max(0, orderedVideos.count - 1)
        scrollPosition = applyRubberBand(to: scrollPosition + deltaCards)
        syncDuringContinuousScroll(haptic: false)

        let clampedV = min(max(releaseVelocityCardsPerSec, -18.0), 18.0)
        let projected = scrollPosition + clampedV * 0.22
        targetIndex = min(max(Int(round(projected)), 0), maxIdx)
        velocityCardsPerSec = clampedV
        ensureDisplayLink()
    }

    public func stepSpringSimulationForTesting(steps: Int, dt: CGFloat = 1.0 / 120.0) {
        guard steps > 0, !orderedVideos.isEmpty else { return }
        let safeDt = max(dt, 1.0 / 240.0)
        for _ in 0..<steps {
            if isSettled { break }
            advanceSpring(dt: safeDt)
        }
    }

    // MARK: - 120Hz Physics & Resident Pool State

    private static let perspectiveDistance: CGFloat = 1050.0
    private static let springStiffness: CGFloat = 240.0
    private static let springDamping: CGFloat = 31.0
    private static let rubberBandFactor: CGFloat = 0.32
    private static let maxPoolCapacity: Int = 8
    private static let defaultTopicAccent: UIColor = CuratedTopicDescriptor.descriptor(for: "cn_hot").accentColor

    private var rawVideos: [CmsVideo] = []
    private var orderedVideos: [CmsVideo] = []
    private var focusedIndex: Int = 0

    private var scrollPosition: CGFloat = 0.0
    private var velocityCardsPerSec: CGFloat = 0.0
    private var targetIndex: Int = 0
    private var isPanning: Bool = false
    private var isSettled: Bool = true
    private var dragStartScrollPosition: CGFloat = 0.0

    private var stackSpread: CGFloat = 0.0 // 0.0 tight stack -> 1.0 wide fanned stack
    private var pinchStartSpread: CGFloat = 0.0
    private var sortByRating: Bool = false

    private let bookStage = UIView()
    private var residentPlates: [Int: HardcoverPlateView] = [:]
    private var recyclePool: [HardcoverPlateView] = []
    private var plateHitRectsByIndex: [Int: CGRect] = [:]
    private var cachedCardSize: CGSize = .zero
    private var preExtractedColorsByVideoId: [String: UIColor] = [:]

    private let infoContainer = HardcoverPassthroughStackView()
    private let rankAndSortRow = HardcoverPassthroughStackView()
    private let rankPill = UILabel()
    private let sortPill = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let castLabel = UILabel()
    private let introLabel = UILabel()

    private var panGesture: UIPanGestureRecognizer!
    private var tapGesture: UITapGestureRecognizer!
    private var sortPillTapGesture: UITapGestureRecognizer!
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func setup() {
        backgroundColor = .clear
        clipsToBounds = false
        accessibilityIdentifier = "marco.curated.stage.hardcover_deck"

        bookStage.backgroundColor = .clear
        bookStage.clipsToBounds = false
        var persp = CATransform3DIdentity
        persp.m34 = -1.0 / Self.perspectiveDistance
        bookStage.layer.sublayerTransform = persp
        addSubview(bookStage)

        infoContainer.axis = .vertical
        infoContainer.alignment = .leading
        infoContainer.spacing = 6
        infoContainer.isUserInteractionEnabled = true
        addSubview(infoContainer)

        rankAndSortRow.axis = .horizontal
        rankAndSortRow.alignment = .center
        rankAndSortRow.spacing = 8
        rankAndSortRow.isUserInteractionEnabled = true

        rankPill.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .heavy, textStyle: .caption2)
        rankPill.textColor = .white
        rankPill.backgroundColor = UIColor(red: 1.0, green: 0.37, blue: 0.23, alpha: 0.90)
        rankPill.layer.cornerRadius = 7
        rankPill.layer.cornerCurve = .continuous
        rankPill.clipsToBounds = true
        rankPill.isUserInteractionEnabled = false

        sortPill.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        sortPill.textColor = UIColor.white.withAlphaComponent(0.92)
        sortPill.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        sortPill.layer.cornerRadius = 7
        sortPill.layer.cornerCurve = .continuous
        sortPill.layer.borderWidth = 0.5
        sortPill.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        sortPill.clipsToBounds = true
        sortPill.isUserInteractionEnabled = true
        sortPill.isAccessibilityElement = true
        sortPill.accessibilityTraits = .button
        sortPill.accessibilityIdentifier = "marco.curated.hardcover.sort_pill"

        sortPillTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleSortPillTapped))
        sortPill.addGestureRecognizer(sortPillTapGesture)

        rankAndSortRow.addArrangedSubview(rankPill)
        rankAndSortRow.addArrangedSubview(sortPill)

        titleLabel.font = UIFont.systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.isUserInteractionEnabled = false

        metaLabel.font = MarcoTypography.monospacedDigits(size: 12.5, weight: .semibold, textStyle: .footnote)
        metaLabel.textColor = MarcoColors.ratingGold
        metaLabel.numberOfLines = 1
        metaLabel.isUserInteractionEnabled = false

        castLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        castLabel.textColor = UIColor.white.withAlphaComponent(0.82)
        castLabel.numberOfLines = 1
        castLabel.lineBreakMode = .byTruncatingTail
        castLabel.isUserInteractionEnabled = false

        introLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .regular)
        introLabel.textColor = UIColor.white.withAlphaComponent(0.66)
        introLabel.numberOfLines = 2
        introLabel.lineBreakMode = .byTruncatingTail
        introLabel.isUserInteractionEnabled = false

        infoContainer.addArrangedSubview(rankAndSortRow)
        infoContainer.addArrangedSubview(titleLabel)
        infoContainer.addArrangedSubview(metaLabel)
        infoContainer.addArrangedSubview(castLabel)
        infoContainer.addArrangedSubview(introLabel)

        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.maximumNumberOfTouches = 1
        panGesture.delegate = self
        addGestureRecognizer(panGesture)

        tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        addGestureRecognizer(tapGesture)
    }

    // MARK: - Data & Resident Card Pool Lifecycle

    func updateVideos(_ videos: [CmsVideo]) {
        rawVideos = videos
        rebuildOrdering(resetFocus: false)
    }

    private func rebuildOrdering(resetFocus: Bool) {
        let nextOrdered = sortByRating
            ? rawVideos.sorted { ($0.doubanScore ?? 0.0) > ($1.doubanScore ?? 0.0) }
            : rawVideos
        let orderChanged = nextOrdered.count != orderedVideos.count
            || zip(nextOrdered, orderedVideos).contains {
                $0.id != $1.id || $0.poster != $1.poster || $0.remarks != $1.remarks
            }
        orderedVideos = nextOrdered

        if !orderChanged && !resetFocus && !residentPlates.isEmpty && !orderedVideos.isEmpty {
            updateFocusedHudText()
            emitContinuousAmbientBlend()
            renderContinuousDeck()
            return
        }

        evictAllResidentPlates()

        if orderedVideos.isEmpty {
            focusedIndex = 0
            scrollPosition = 0
            targetIndex = 0
            velocityCardsPerSec = 0
            isSettled = true
            pauseAnimations()
            updateFocusedHudText()
            return
        }

        if resetFocus || focusedIndex >= orderedVideos.count {
            focusedIndex = 0
        }
        scrollPosition = CGFloat(focusedIndex)
        targetIndex = focusedIndex
        velocityCardsPerSec = 0
        isSettled = true
        pauseAnimations()

        syncResidentPool(around: focusedIndex)
        updateFocusedHudText()
        emitContinuousAmbientBlend()
        renderContinuousDeck()
        notifySettledFocus()
    }

    private func evictAllResidentPlates() {
        for (_, plate) in residentPlates {
            plate.prepareForRecycle()
            if recyclePool.count < Self.maxPoolCapacity {
                recyclePool.append(plate)
            } else {
                plate.removeFromSuperview()
            }
        }
        residentPlates.removeAll()
        plateHitRectsByIndex.removeAll()
    }

    private func syncResidentPool(around centerIndex: Int) {
        guard !orderedVideos.isEmpty else {
            evictAllResidentPlates()
            return
        }

        let count = orderedVideos.count
        let clampedCenter = min(max(centerIndex, 0), count - 1)
        let low = max(0, clampedCenter - 2)
        let high = min(count - 1, clampedCenter + 4)
        let activeWindow = low...high

        // 1. Evict ONLY plates outside [center - 2 ... center + 4]
        let keysToEvict = residentPlates.keys.filter { !activeWindow.contains($0) }
        for idx in keysToEvict {
            if let plate = residentPlates.removeValue(forKey: idx) {
                plate.prepareForRecycle()
                if recyclePool.count < Self.maxPoolCapacity {
                    recyclePool.append(plate)
                } else {
                    plate.removeFromSuperview()
                }
            }
            plateHitRectsByIndex.removeValue(forKey: idx)
        }

        // 2. Mount ONLY newly entering indices — existing plates inside the window are NEVER rebound!
        for idx in activeWindow where residentPlates[idx] == nil {
            let video = orderedVideos[idx]
            let plate: HardcoverPlateView
            if let reused = recyclePool.popLast() {
                plate = reused
            } else {
                plate = HardcoverPlateView()
                plate.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
                bookStage.addSubview(plate)
            }
            plate.isHidden = false
            plate.boundIndex = idx
            if cachedCardSize.width > 1 && cachedCardSize.height > 1 {
                plate.applyCardGeometryIfNeeded(cachedCardSize)
            }
            totalPlateConfigureCountForTesting += 1
            let showBadge = !video.remarks.isEmpty
            plate.configure(video: video, showBadge: showBadge) { [weak self] img, isReal in
                guard let self = self else { return }
                self.handlePlateImageReady(video: video, index: idx, image: img, isReal: isReal)
            }
            residentPlates[idx] = plate
        }
    }

    private func handlePlateImageReady(video: CmsVideo, index: Int, image: UIImage, isReal: Bool) {
        if isReal,
           let cachedColor = PosterImageLoader.shared.cachedCinemaBackdropColor(
               for: video.poster,
               isPrivate: false
           )
        {
            preExtractedColorsByVideoId[video.id] = cachedColor
            emitContinuousAmbientBlend()
        } else {
            let expectedVideoId = video.id
            PosterImageLoader.shared.cinemaBackdropColor(
                for: image,
                urlString: isReal ? video.poster : nil,
                isPrivate: false
            ) { [weak self] extracted in
                guard let self = self, let extracted = extracted else { return }
                if isReal || self.preExtractedColorsByVideoId[expectedVideoId] == nil {
                    self.preExtractedColorsByVideoId[expectedVideoId] = extracted
                    self.emitContinuousAmbientBlend()
                }
            }
        }

        // Only push settled focus notifications (never preheat while scrolling)
        if isSettled,
           isReal,
           index == focusedIndex,
           index < orderedVideos.count,
           orderedVideos[index].id == video.id
        {
            onFocusedVideoChanged?(video, image, true)
        }
    }

    // MARK: - Pinch, Creative Sort & Pause Hooks

    func applyPinchGesture(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStartSpread = stackSpread
        case .changed:
            let delta = CGFloat(log2(Double(max(gesture.scale, 0.25)))) * 0.72
            let next = min(max(pinchStartSpread + delta, 0.0), 1.0)
            if (next <= 0.01 && stackSpread > 0.01) || (next >= 0.99 && stackSpread < 0.99) {
                MarcoHaptics.light()
            }
            stackSpread = next
            renderContinuousDeck()
        default:
            break
        }
    }

    func applyPinchForTesting(scale: CGFloat) {
        let delta = CGFloat(log2(Double(max(scale, 0.25)))) * 0.72
        stackSpread = min(max(stackSpread + delta, 0.0), 1.0)
        renderContinuousDeck()
    }

    func triggerCreativeGestureForTesting() {
        sortByRating.toggle()
        MarcoHaptics.medium()
        rebuildOrdering(resetFocus: false)
    }

    @objc private func handleSortPillTapped() {
        sortByRating.toggle()
        MarcoHaptics.selection()
        rebuildOrdering(resetFocus: false)
    }

    func pauseAnimations() {
        displayLink?.isPaused = true
        lastTimestamp = 0
    }

    // MARK: - Ambient Color Interpolation & Focused HUD

    private func resolvedAmbientColor(at index: Int) -> UIColor {
        guard index >= 0 && index < orderedVideos.count else {
            return Self.defaultTopicAccent
        }
        let video = orderedVideos[index]
        if let cached = preExtractedColorsByVideoId[video.id] {
            return cached
        }
        if let loaderCached = PosterImageLoader.shared.cachedCinemaBackdropColor(
            for: video.poster,
            isPrivate: false
        ) {
            preExtractedColorsByVideoId[video.id] = loaderCached
            return loaderCached
        }
        return Self.defaultTopicAccent
    }

    private func emitContinuousAmbientBlend() {
        guard !orderedVideos.isEmpty else { return }
        let maxIdx = orderedVideos.count - 1
        let clampedPos = min(max(scrollPosition, 0.0), CGFloat(maxIdx))
        let lowIdx = Int(floor(clampedPos))
        let highIdx = min(Int(ceil(clampedPos)), maxIdx)
        let frac = clampedPos - CGFloat(lowIdx)
        let lowColor = resolvedAmbientColor(at: lowIdx)
        let highColor = resolvedAmbientColor(at: highIdx)
        onContinuousAmbientBlend?(lowColor, highColor, frac)
    }

    private func updateFocusedHudText() {
        guard !orderedVideos.isEmpty else {
            rankPill.text = "  #0 / 0  "
            sortPill.text = sortByRating ? "  口碑排序  " : "  热度排序  "
            titleLabel.text = "华语强档"
            metaLabel.text = "正在加载精装画册…"
            castLabel.isHidden = true
            introLabel.isHidden = true
            return
        }

        let idx = min(max(focusedIndex, 0), orderedVideos.count - 1)
        let current = orderedVideos[idx]

        rankPill.text = "  #\(idx + 1) / \(orderedVideos.count)  "
        sortPill.text = sortByRating ? "  口碑排序  " : "  热度排序  "
        sortPill.accessibilityLabel = sortByRating ? "当前口碑排序，轻点切换热度排序" : "当前热度排序，轻点切换口碑排序"
        titleLabel.text = current.title

        var metaParts: [String] = []
        if let score = CuratedStageCopyHelper.ratingText(for: current) { metaParts.append(score) }
        if !current.year.isEmpty { metaParts.append(current.year) }
        if !current.area.isEmpty { metaParts.append(current.area) }
        if !current.remarks.isEmpty && !current.remarks.hasPrefix("豆瓣") { metaParts.append(current.remarks) }
        metaLabel.text = metaParts.isEmpty ? "华语热播精选" : metaParts.joined(separator: " · ")

        if !current.actor.isEmpty {
            castLabel.text = "主演：\(current.actor)"
            castLabel.isHidden = false
        } else if !current.director.isEmpty {
            castLabel.text = "导演：\(current.director)"
            castLabel.isHidden = false
        } else {
            castLabel.isHidden = true
        }
        introLabel.text = CuratedStageCopyHelper.conciseSynopsis(for: current)
        introLabel.isHidden = false
    }

    private func notifySettledFocus() {
        guard isSettled, !orderedVideos.isEmpty else { return }
        let idx = min(max(focusedIndex, 0), orderedVideos.count - 1)
        let current = orderedVideos[idx]
        let plate = residentPlates[idx]
        onFocusedVideoChanged?(current, plate?.loadedImage, plate?.loadedImageIsReal ?? false)
    }

    // MARK: - Layout & Zero-Allocation 120Hz Pure-GPU Render Pass

    public override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 1, b.height > 1 else { return }

        let isCompactV = b.height < 360
        let infoH: CGFloat = isCompactV ? 98 : 136
        let stageH = max(b.height - infoH - 12, 140)
        bookStage.frame = CGRect(x: 0, y: 0, width: b.width, height: stageH)

        var persp = CATransform3DIdentity
        persp.m34 = -1.0 / Self.perspectiveDistance
        bookStage.layer.sublayerTransform = persp

        let infoPadX: CGFloat = b.width >= 700 ? 48 : 22
        let infoW = min(max(b.width - infoPadX * 2, min(160, b.width)), 620)
        infoContainer.frame = CGRect(
            x: (b.width - infoW) * 0.5,
            y: bookStage.frame.maxY + 6,
            width: infoW,
            height: infoH
        )
        introLabel.numberOfLines = isCompactV ? 1 : 2

        let nextCardSize = computeCardSize(in: bookStage.bounds)
        if abs(nextCardSize.width - cachedCardSize.width) > 0.25
            || abs(nextCardSize.height - cachedCardSize.height) > 0.25
        {
            cachedCardSize = nextCardSize
            for plate in residentPlates.values {
                plate.applyCardGeometryIfNeeded(cachedCardSize)
            }
            for plate in recyclePool {
                plate.applyCardGeometryIfNeeded(cachedCardSize)
            }
        }

        renderContinuousDeck()
    }

    private func computeCardSize(in sb: CGRect) -> CGSize {
        guard sb.width > 1, sb.height > 1 else {
            return CGSize(width: 170, height: 252)
        }
        let isWide = sb.width >= 600
        let maxH = max(sb.height * 0.88, 130)
        let idealW = isWide ? min(sb.width * 0.28, 224) : min(sb.width * 0.45, 186)
        let unclampedH = round(idealW * 1.48)
        let cardH = min(unclampedH, maxH)
        let cardW = (cardH < unclampedH) ? round(cardH / 1.48) : idealW
        return CGSize(width: max(cardW, 92), height: max(cardH, 130))
    }

    private func currentDragWidth() -> CGFloat {
        let cardW = cachedCardSize.width > 1 ? cachedCardSize.width : computeCardSize(in: bookStage.bounds).width
        return max(cardW * 0.92, 160.0)
    }

    private func renderContinuousDeck() {
        let sb = bookStage.bounds
        guard sb.width > 1, sb.height > 1, !orderedVideos.isEmpty else { return }

        let cardSize = cachedCardSize.width > 1 ? cachedCardSize : computeCardSize(in: sb)
        let deckLayout = DuoPostureLayoutMath.curatedHardcoverDeckHorizontalLayout(
            stageWidth: Double(sb.width),
            cardWidth: Double(cardSize.width),
            stackSpread: Double(stackSpread),
            itemCount: orderedVideos.count
        )
        let visibleCascadeCount = CGFloat(deckLayout.visibleCascadeCount)
        let cascadeStepX = CGFloat(deckLayout.cascadeStepX)
        let leadGap = CGFloat(deckLayout.leadGap)
        let startLeftX = CGFloat(deckLayout.startLeftX)
        let activeCenterX = max(startLeftX + cardSize.width * 0.5, CGFloat(deckLayout.activeCenterX))
        let fadeStart = max(visibleCascadeCount - 0.4, 0.6)
        let fadeEnd = visibleCascadeCount + 0.4
        let centerY = sb.midY

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        plateHitRectsByIndex.removeAll(keepingCapacity: true)

        for (index, plate) in residentPlates {
            let rel = CGFloat(index) - scrollPosition

            if rel >= 0.0 {
                // Active hero card (rel == 0) & right-side fanned hardcover cascade (rel > 0)
                let offsetX = rel * cascadeStepX + (rel > 0.0 ? leadGap * min(rel, 1.0) : 0.0)
                let scale = max(0.62, 1.0 - rel * 0.085)
                let posZ = 18.0 - rel * 30.0
                let yaw = -0.15 * min(rel, 1.0) - max(0.0, rel - 1.0) * 0.025

                var t = CATransform3DIdentity
                t = CATransform3DTranslate(t, 0, 0, posZ)
                t = CATransform3DRotate(t, yaw, 0, 1, 0)
                t = CATransform3DScale(t, scale, scale, 1.0)

                let cx = activeCenterX + offsetX
                plate.center = CGPoint(x: cx, y: centerY)
                plate.layer.transform = t
                plate.layer.zPosition = 100.0 - rel * 16.0

                let cardAlpha: CGFloat
                if rel > fadeStart {
                    cardAlpha = max(0.0, (fadeEnd - rel) / 0.8) * 0.44
                } else {
                    cardAlpha = max(0.36, 1.0 - rel * 0.15)
                }
                plate.alpha = cardAlpha

                let approachPeak = max(0.0, 1.0 - abs(rel - 0.15) * 1.4)
                plate.spineSheenLayer.opacity = Float(0.14 + approachPeak * 0.34)
                plate.dimScrimLayer.opacity = Float(min(0.46, rel * 0.14))

                if cardAlpha > 0.08 {
                    let hitW = cardSize.width * scale
                    let hitH = cardSize.height * scale
                    plateHitRectsByIndex[index] = CGRect(
                        x: cx - hitW * 0.5,
                        y: centerY - hitH * 0.5,
                        width: hitW,
                        height: hitH
                    )
                }
            } else {
                // Continuously reversible left-side departing hardcover turn (rel < 0)
                let depart = -rel
                let clampedDepart = min(depart, 2.0)
                let departX = -clampedDepart * (cardSize.width * 0.86 + 26.0)
                let liftArcZ = 18.0 + sin(min(clampedDepart, 1.0) * .pi) * 34.0 - max(0.0, clampedDepart - 1.0) * 24.0
                let turnYaw = -min(clampedDepart, 1.35) * (58.0 * .pi / 180.0)
                let scale = max(0.76, 1.0 - clampedDepart * 0.10)

                var t = CATransform3DIdentity
                t = CATransform3DTranslate(t, 0, 0, liftArcZ)
                t = CATransform3DRotate(t, turnYaw, 0, 1, 0)
                t = CATransform3DScale(t, scale, scale, 1.0)

                let cx = activeCenterX + departX
                plate.center = CGPoint(x: cx, y: centerY)
                plate.layer.transform = t
                plate.layer.zPosition = 100.0 + min(clampedDepart, 1.0) * 28.0

                let cardAlpha = max(0.0, 1.0 + rel * 0.90)
                plate.alpha = cardAlpha

                let glint = sin(min(clampedDepart, 1.0) * .pi)
                plate.spineSheenLayer.opacity = Float(0.22 + glint * 0.56)
                plate.dimScrimLayer.opacity = Float(min(0.32, clampedDepart * 0.24))

                if cardAlpha > 0.12 {
                    let hitW = cardSize.width * scale
                    let hitH = cardSize.height * scale
                    plateHitRectsByIndex[index] = CGRect(
                        x: cx - hitW * 0.5,
                        y: centerY - hitH * 0.5,
                        width: hitW,
                        height: hitH
                    )
                }
            }
        }
    }

    // MARK: - 1:1 Continuous Drag & 2nd-Order Critically Damped Spring Physics

    private func applyRubberBand(to rawPos: CGFloat) -> CGFloat {
        let maxIdx = CGFloat(max(0, orderedVideos.count - 1))
        if rawPos < 0.0 {
            return rawPos * Self.rubberBandFactor
        } else if rawPos > maxIdx {
            return maxIdx + (rawPos - maxIdx) * Self.rubberBandFactor
        }
        return rawPos
    }

    private func syncDuringContinuousScroll(haptic: Bool) {
        guard !orderedVideos.isEmpty else { return }
        let maxIdx = orderedVideos.count - 1
        let clampedPos = min(max(scrollPosition, 0.0), CGFloat(maxIdx))
        let nearest = min(max(Int(round(clampedPos)), 0), maxIdx)

        syncResidentPool(around: nearest)

        if nearest != focusedIndex {
            focusedIndex = nearest
            if haptic {
                MarcoHaptics.selection()
            }
            updateFocusedHudText()
        }

        emitContinuousAmbientBlend()
        renderContinuousDeck()
    }

    private func beginSpringRelease(velocityCardsPerSec vCards: CGFloat, maxIndex: Int) {
        let projected = scrollPosition + vCards * 0.22
        targetIndex = min(max(Int(round(projected)), 0), maxIndex)
        velocityCardsPerSec = vCards
        isSettled = false

        if UIAccessibility.isReduceMotionEnabled {
            scrollPosition = CGFloat(targetIndex)
            velocityCardsPerSec = 0
            completeSettleIfNeeded()
        } else {
            ensureDisplayLink()
        }
    }

    private func completeSettleIfNeeded() {
        let maxIdx = max(0, orderedVideos.count - 1)
        let finalIdx = min(max(targetIndex, 0), maxIdx)
        let focusChanged = (finalIdx != focusedIndex)

        scrollPosition = CGFloat(finalIdx)
        targetIndex = finalIdx
        velocityCardsPerSec = 0
        focusedIndex = finalIdx
        isSettled = true
        pauseAnimations()

        syncResidentPool(around: finalIdx)
        if focusChanged {
            MarcoHaptics.selection()
        }
        updateFocusedHudText()
        emitContinuousAmbientBlend()
        renderContinuousDeck()
        notifySettledFocus()
    }

    private func advanceSpring(dt rawDt: CGFloat) {
        guard !orderedVideos.isEmpty else {
            pauseAnimations()
            return
        }

        // Sub-step into <= 1/120s increments for unconditional numerical stability at k=240, c=31
        let totalDt = min(max(rawDt, 1.0 / 240.0), 1.0 / 30.0)
        let maxSubStep: CGFloat = 1.0 / 120.0
        var remaining = totalDt
        while remaining > 0.0001 {
            let stepDt = min(remaining, maxSubStep)
            remaining -= stepDt
            let displacement = scrollPosition - CGFloat(targetIndex)
            let accel = -Self.springStiffness * displacement - Self.springDamping * velocityCardsPerSec
            velocityCardsPerSec += accel * stepDt
            scrollPosition += velocityCardsPerSec * stepDt
        }

        let dist = abs(scrollPosition - CGFloat(targetIndex))
        let speed = abs(velocityCardsPerSec)
        if dist < 0.002 && speed < 0.015 {
            completeSettleIfNeeded()
        } else {
            syncDuringContinuousScroll(haptic: true)
        }
    }

    // MARK: - Gestures & 120Hz CADisplayLink

    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === tapGesture {
            let sortPt = gestureRecognizer.location(in: sortPill)
            if sortPill.bounds.insetBy(dx: -8, dy: -8).contains(sortPt) {
                return false
            }
        }
        if gestureRecognizer === panGesture {
            let startX = gestureRecognizer.location(in: self).x
            if startX < 28.0 { return false }
            let vel = panGesture.velocity(in: self)
            return abs(vel.x) >= abs(vel.y) * 0.6
        }
        return true
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard orderedVideos.count > 1 else { return }
        let maxIdx = orderedVideos.count - 1
        let dragWidth = currentDragWidth()

        switch gesture.state {
        case .began:
            isPanning = true
            isSettled = false
            velocityCardsPerSec = 0
            dragStartScrollPosition = scrollPosition
            pauseAnimations()

        case .changed:
            let tx = gesture.translation(in: self).x
            let rawPos = dragStartScrollPosition - tx / dragWidth
            scrollPosition = applyRubberBand(to: rawPos)
            syncDuringContinuousScroll(haptic: true)

        case .ended, .cancelled, .failed:
            isPanning = false
            let velX = gesture.velocity(in: self).x
            let vCards = min(max(-velX / dragWidth, -18.0), 18.0)
            beginSpringRelease(velocityCardsPerSec: vCards, maxIndex: maxIdx)

        default:
            break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard !orderedVideos.isEmpty else { return }
        let pt = gesture.location(in: bookStage)

        var bestHitIndex: Int?
        var bestZ: CGFloat = -CGFloat.greatestFiniteMagnitude
        for (idx, rect) in plateHitRectsByIndex where rect.contains(pt) {
            let z = residentPlates[idx]?.layer.zPosition ?? 0
            if z > bestZ {
                bestZ = z
                bestHitIndex = idx
            }
        }

        guard let tappedIdx = bestHitIndex, tappedIdx < orderedVideos.count else { return }
        MarcoHaptics.selection()

        if tappedIdx == focusedIndex && abs(scrollPosition - CGFloat(focusedIndex)) < 0.15 {
            onSelectVideo?(orderedVideos[focusedIndex], residentPlates[focusedIndex]?.posterImageView)
            return
        }

        targetIndex = tappedIdx
        velocityCardsPerSec = 0
        isSettled = false
        if UIAccessibility.isReduceMotionEnabled {
            scrollPosition = CGFloat(tappedIdx)
            completeSettleIfNeeded()
        } else {
            ensureDisplayLink()
        }
    }

    private func ensureDisplayLink() {
        if displayLink == nil {
            let proxy = SpatialStageDisplayLinkProxy { [weak self] link in
                self?.stepDisplayLink(link)
            }
            let link = CADisplayLink(target: proxy, selector: #selector(SpatialStageDisplayLinkProxy.tick(_:)))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            } else {
                link.preferredFramesPerSecond = 120
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        lastTimestamp = 0
        displayLink?.isPaused = false
    }

    private func stepDisplayLink(_ link: CADisplayLink) {
        guard !orderedVideos.isEmpty, !isPanning, !isSettled else {
            pauseAnimations()
            return
        }
        let dt: CGFloat = lastTimestamp > 0
            ? CGFloat(min(max(link.timestamp - lastTimestamp, 1.0 / 240.0), 1.0 / 30.0))
            : (1.0 / 120.0)
        lastTimestamp = link.timestamp
        advanceSpring(dt: dt)
    }
}

extension CuratedHardcoverDeckStageView: CuratedSpatialStageView {}

// MARK: - Stage 3: douban_top (豆瓣高分) — CuratedGoldChronicleStageView (鎏金编年史阶梯长卷)

private final class CuratedGoldChronicleStageView: UIView, CuratedSpatialStageView, UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegate {
    private static let goldAccent = UIColor(red: 0.87, green: 0.72, blue: 0.30, alpha: 1.0)
    private static let eraTitles = ["全部", "2020s", "2010s", "2000s", "经典"]

    private final class ChronicleSteppedCardView: UIView {
        private let cardSurface = UIView()
        let posterImageView = UIImageView()
        private let goldRankPill = UILabel()
        private let titleLabel = UILabel()
        private let metaLabel = UILabel()
        private let scoreLabel = UILabel()
        private let excerptLabel = UILabel()

        var loadToken: PosterImageLoadToken?
        var loadedImage: UIImage?
        var loadedImageIsReal: Bool = false
        var videoId: String = ""

        override init(frame: CGRect) {
            super.init(frame: frame)
            setup()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            loadToken?.cancel()
        }

        private func setup() {
            backgroundColor = .clear
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.56
            layer.shadowRadius = 18
            layer.shadowOffset = CGSize(width: 0, height: 10)

            cardSurface.backgroundColor = UIColor(red: 0.09, green: 0.095, blue: 0.125, alpha: 0.94)
            cardSurface.layer.cornerRadius = 18
            cardSurface.layer.cornerCurve = .continuous
            cardSurface.layer.borderWidth = 1.0
            cardSurface.layer.borderColor = CuratedGoldChronicleStageView.goldAccent.withAlphaComponent(0.45).cgColor
            cardSurface.clipsToBounds = true
            addSubview(cardSurface)

            posterImageView.contentMode = .scaleAspectFill
            posterImageView.clipsToBounds = true
            posterImageView.layer.cornerRadius = 12
            posterImageView.layer.cornerCurve = .continuous
            cardSurface.addSubview(posterImageView)

            goldRankPill.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .black, textStyle: .caption2)
            goldRankPill.textColor = UIColor(red: 0.10, green: 0.08, blue: 0.02, alpha: 1.0)
            goldRankPill.backgroundColor = CuratedGoldChronicleStageView.goldAccent
            goldRankPill.textAlignment = .center
            goldRankPill.layer.cornerRadius = 7
            goldRankPill.layer.cornerCurve = .continuous
            goldRankPill.clipsToBounds = true
            cardSurface.addSubview(goldRankPill)

            scoreLabel.font = MarcoTypography.monospacedDigits(size: 13.5, weight: .bold, textStyle: .footnote)
            scoreLabel.textColor = CuratedGoldChronicleStageView.goldAccent
            cardSurface.addSubview(scoreLabel)

            titleLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
            titleLabel.textColor = .white
            titleLabel.numberOfLines = 2
            titleLabel.lineBreakMode = .byTruncatingTail
            cardSurface.addSubview(titleLabel)

            metaLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
            metaLabel.textColor = UIColor.white.withAlphaComponent(0.72)
            metaLabel.numberOfLines = 1
            metaLabel.lineBreakMode = .byTruncatingTail
            cardSurface.addSubview(metaLabel)

            excerptLabel.font = UIFont.systemFont(ofSize: 12, weight: .regular)
            excerptLabel.textColor = UIColor.white.withAlphaComponent(0.64)
            excerptLabel.numberOfLines = 3
            excerptLabel.lineBreakMode = .byTruncatingTail
            cardSurface.addSubview(excerptLabel)
        }

        func configure(video: CmsVideo, rank: Int, onReady: @escaping (UIImage, Bool) -> Void) {
            loadToken?.cancel()
            videoId = video.id
            loadedImageIsReal = false
            goldRankPill.text = "  TOP #\(rank)  "
            scoreLabel.text = CuratedStageCopyHelper.ratingText(for: video) ?? "★ 9.0"
            titleLabel.text = video.title
            metaLabel.text = CuratedStageCopyHelper.conciseMeta(for: video)
            excerptLabel.text = CuratedStageCopyHelper.conciseSynopsis(for: video)

            loadToken = CuratedStageCopyHelper.loadPoster(
                for: video,
                into: posterImageView,
                maxDimension: 720
            ) { [weak self] img, isReal in
                guard let self = self, self.videoId == video.id else { return }
                self.loadedImage = img
                self.loadedImageIsReal = isReal
                onReady(img, isReal)
            }
        }

        func layoutCard(size: CGSize, focusWeight: CGFloat, expanded: Bool) {
            bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            cardSurface.frame = bounds
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 18).cgPath
            cardSurface.layer.borderColor = CuratedGoldChronicleStageView.goldAccent
                .withAlphaComponent(0.22 + focusWeight * 0.56)
                .cgColor

            let pad: CGFloat = 12
            let posterH = max(size.height - pad * 2, 72)
            let posterW = min(round(posterH * 0.68), size.width * 0.36)
            posterImageView.frame = CGRect(x: pad, y: pad, width: posterW, height: posterH)

            let textX = posterImageView.frame.maxX + 12
            let textW = max(size.width - textX - pad, 80)

            let rankW = min(max(goldRankPill.sizeThatFits(CGSize(width: 110, height: 22)).width + 6, 62), textW * 0.58)
            goldRankPill.frame = CGRect(x: textX, y: pad, width: rankW, height: 22)

            let scoreW = max(textW - rankW - 8, 40)
            scoreLabel.frame = CGRect(x: goldRankPill.frame.maxX + 8, y: pad, width: scoreW, height: 22)

            let titleH: CGFloat = size.height >= 164 ? 44 : 24
            titleLabel.numberOfLines = size.height >= 164 ? 2 : 1
            titleLabel.frame = CGRect(x: textX, y: goldRankPill.frame.maxY + 6, width: textW, height: titleH)

            metaLabel.frame = CGRect(x: textX, y: titleLabel.frame.maxY + 4, width: textW, height: 16)

            let remainH = max(size.height - metaLabel.frame.maxY - pad - 4, 0)
            excerptLabel.isHidden = remainH < 18
            excerptLabel.numberOfLines = expanded ? 4 : 2
            excerptLabel.frame = CGRect(x: textX, y: metaLabel.frame.maxY + 6, width: textW, height: remainH)
        }
    }

    private final class GoldRankWallCell: UICollectionViewCell {
        static let reuseId = "GoldRankWallCell"

        let posterImageView = UIImageView()
        private let rankPill = UILabel()
        private let scoreLabel = UILabel()
        private let titleLabel = UILabel()
        private var token: PosterImageLoadToken?
        private var currentId: String = ""

        override init(frame: CGRect) {
            super.init(frame: frame)
            contentView.backgroundColor = UIColor(red: 0.09, green: 0.095, blue: 0.125, alpha: 0.92)
            contentView.layer.cornerRadius = 14
            contentView.layer.cornerCurve = .continuous
            contentView.layer.borderWidth = 0.75
            contentView.layer.borderColor = CuratedGoldChronicleStageView.goldAccent.withAlphaComponent(0.36).cgColor
            contentView.clipsToBounds = true

            posterImageView.contentMode = .scaleAspectFill
            posterImageView.clipsToBounds = true
            posterImageView.layer.cornerRadius = 10
            posterImageView.layer.cornerCurve = .continuous
            contentView.addSubview(posterImageView)

            rankPill.font = MarcoTypography.monospacedDigits(size: 10.5, weight: .black, textStyle: .caption2)
            rankPill.textColor = UIColor(red: 0.10, green: 0.08, blue: 0.02, alpha: 1.0)
            rankPill.backgroundColor = CuratedGoldChronicleStageView.goldAccent
            rankPill.textAlignment = .center
            rankPill.layer.cornerRadius = 6
            rankPill.layer.cornerCurve = .continuous
            rankPill.clipsToBounds = true
            contentView.addSubview(rankPill)

            scoreLabel.font = MarcoTypography.monospacedDigits(size: 11, weight: .bold, textStyle: .caption2)
            scoreLabel.textColor = CuratedGoldChronicleStageView.goldAccent
            contentView.addSubview(scoreLabel)

            titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
            titleLabel.textColor = .white
            titleLabel.numberOfLines = 1
            titleLabel.lineBreakMode = .byTruncatingTail
            contentView.addSubview(titleLabel)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            token?.cancel()
            token = nil
            currentId = ""
            posterImageView.image = nil
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let b = contentView.bounds
            let pad: CGFloat = 8
            let posterH = max(b.height - 52, 60)
            posterImageView.frame = CGRect(x: pad, y: pad, width: b.width - pad * 2, height: posterH)
            rankPill.frame = CGRect(x: pad + 6, y: pad + 6, width: 52, height: 19)
            titleLabel.frame = CGRect(x: pad, y: posterImageView.frame.maxY + 6, width: b.width - pad * 2, height: 18)
            scoreLabel.frame = CGRect(x: pad, y: titleLabel.frame.maxY + 2, width: b.width - pad * 2, height: 15)
        }

        func configure(video: CmsVideo, rank: Int) {
            token?.cancel()
            currentId = video.id
            rankPill.text = "TOP #\(rank)"
            titleLabel.text = video.title
            let score = CuratedStageCopyHelper.ratingText(for: video) ?? "★ 9.0"
            scoreLabel.text = video.year.isEmpty ? score : "\(score) · \(video.year)"
            token = CuratedStageCopyHelper.loadPoster(for: video, into: posterImageView, maxDimension: 520) { _, _ in }
        }
    }

    private final class RankScrubRailView: UIView {
        private let railBackdrop = UIView()
        private let ticksLayer = CAShapeLayer()
        private let thumbDot = UIView()
        private let topLabel = UILabel()
        private let bottomLabel = UILabel()
        private let calloutPill = UILabel()

        private let haptic = UISelectionFeedbackGenerator()
        private var count: Int = 1
        private var currentIndex: Int = 0
        var onScrubIndex: ((Int) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            setup()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func setup() {
            backgroundColor = .clear
            clipsToBounds = false
            accessibilityIdentifier = "marco.curated.chronicle.rank_rail"

            railBackdrop.backgroundColor = UIColor.white.withAlphaComponent(0.09)
            railBackdrop.layer.cornerRadius = 13
            railBackdrop.layer.cornerCurve = .continuous
            railBackdrop.layer.borderWidth = 0.75
            railBackdrop.layer.borderColor = CuratedGoldChronicleStageView.goldAccent.withAlphaComponent(0.32).cgColor
            addSubview(railBackdrop)

            ticksLayer.strokeColor = CuratedGoldChronicleStageView.goldAccent.withAlphaComponent(0.45).cgColor
            ticksLayer.lineWidth = 1.0
            ticksLayer.lineCap = .round
            railBackdrop.layer.addSublayer(ticksLayer)

            topLabel.font = MarcoTypography.monospacedDigits(size: 8.5, weight: .bold, textStyle: .caption2)
            topLabel.textColor = CuratedGoldChronicleStageView.goldAccent
            topLabel.textAlignment = .center
            topLabel.text = "#1"
            railBackdrop.addSubview(topLabel)

            bottomLabel.font = MarcoTypography.monospacedDigits(size: 8.5, weight: .bold, textStyle: .caption2)
            bottomLabel.textColor = UIColor.white.withAlphaComponent(0.55)
            bottomLabel.textAlignment = .center
            bottomLabel.text = "#50"
            railBackdrop.addSubview(bottomLabel)

            thumbDot.backgroundColor = CuratedGoldChronicleStageView.goldAccent
            thumbDot.layer.cornerRadius = 4.5
            thumbDot.layer.shadowColor = CuratedGoldChronicleStageView.goldAccent.cgColor
            thumbDot.layer.shadowRadius = 6
            thumbDot.layer.shadowOpacity = 0.85
            thumbDot.layer.shadowOffset = .zero
            railBackdrop.addSubview(thumbDot)

            calloutPill.font = MarcoTypography.monospacedDigits(size: 12, weight: .black, textStyle: .caption1)
            calloutPill.textColor = UIColor(red: 0.10, green: 0.08, blue: 0.02, alpha: 1.0)
            calloutPill.backgroundColor = CuratedGoldChronicleStageView.goldAccent
            calloutPill.textAlignment = .center
            calloutPill.layer.cornerRadius = 12
            calloutPill.layer.cornerCurve = .continuous
            calloutPill.clipsToBounds = true
            calloutPill.alpha = 0.0
            calloutPill.isUserInteractionEnabled = false
            addSubview(calloutPill)

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleScrub(_:)))
            addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleRailTap(_:)))
            addGestureRecognizer(tap)
        }

        func configure(totalCount: Int, currentIndex: Int) {
            self.count = max(totalCount, 1)
            self.currentIndex = min(max(currentIndex, 0), self.count - 1)
            bottomLabel.text = "#\(max(self.count, 1))"
            updateThumbPosition()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            railBackdrop.frame = bounds
            topLabel.frame = CGRect(x: 0, y: 6, width: bounds.width, height: 12)
            bottomLabel.frame = CGRect(x: 0, y: bounds.height - 18, width: bounds.width, height: 12)

            let path = UIBezierPath()
            let topY: CGFloat = 24
            let botY: CGFloat = max(bounds.height - 24, topY + 20)
            let tickCount = 15
            for i in 0..<tickCount {
                let frac = CGFloat(i) / CGFloat(max(tickCount - 1, 1))
                let y = topY + frac * (botY - topY)
                let halfW: CGFloat = (i % 5 == 0) ? 5.5 : 3.0
                path.move(to: CGPoint(x: bounds.midX - halfW, y: y))
                path.addLine(to: CGPoint(x: bounds.midX + halfW, y: y))
            }
            ticksLayer.frame = bounds
            ticksLayer.path = path.cgPath
            updateThumbPosition()
        }

        private func updateThumbPosition() {
            let topY: CGFloat = 24
            let botY: CGFloat = max(bounds.height - 24, topY + 20)
            let frac: CGFloat = count > 1 ? CGFloat(currentIndex) / CGFloat(count - 1) : 0.0
            let y = topY + frac * (botY - topY)
            thumbDot.frame = CGRect(x: bounds.midX - 4.5, y: y - 4.5, width: 9, height: 9)
            calloutPill.frame = CGRect(x: -60, y: y - 13, width: 52, height: 26)
            calloutPill.text = "#\(currentIndex + 1)"
        }

        private func indexForPointY(_ y: CGFloat) -> Int {
            let topY: CGFloat = 24
            let botY: CGFloat = max(bounds.height - 24, topY + 20)
            let frac = min(max((y - topY) / max(botY - topY, 1.0), 0.0), 1.0)
            return min(max(Int(round(frac * CGFloat(max(count - 1, 0)))), 0), max(count - 1, 0))
        }

        @objc private func handleRailTap(_ gesture: UITapGestureRecognizer) {
            let idx = indexForPointY(gesture.location(in: self).y)
            if idx != currentIndex {
                currentIndex = idx
                haptic.selectionChanged()
                updateThumbPosition()
                onScrubIndex?(idx)
            }
        }

        @objc private func handleScrub(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                haptic.prepare()
                UIView.animate(withDuration: 0.16) { self.calloutPill.alpha = 1.0 }
                fallthrough
            case .changed:
                let idx = indexForPointY(gesture.location(in: self).y)
                if idx != currentIndex {
                    currentIndex = idx
                    haptic.selectionChanged()
                    haptic.prepare()
                    updateThumbPosition()
                    onScrubIndex?(idx)
                }
            case .ended, .cancelled, .failed:
                UIView.animate(withDuration: 0.22) { self.calloutPill.alpha = 0.0 }
            default:
                break
            }
        }
    }

    var stageIdentifier: String { "gold_chronicle" }
    var onSelectVideo: ((CmsVideo, UIView?) -> Void)?
    var onFocusedVideoChanged: ((CmsVideo, UIImage?, Bool) -> Void)?

    var interactiveStateSummary: String {
        let mode = isWallMode ? "gold_wall" : (isExpandedFocus ? "stepped_expanded" : "stepped_chronicle")
        let era = Self.eraTitles[min(max(selectedEraIndex, 0), Self.eraTitles.count - 1)]
        return "douban_top|mode=\(mode)|era=\(era)|idx=\(focusedIndex)"
    }

    private static let perspectiveDistance: CGFloat = 1000.0

    private var allVideos: [(rank: Int, video: CmsVideo)] = []
    private var filteredVideos: [(rank: Int, video: CmsVideo)] = []
    private var selectedEraIndex: Int = 0

    private var isWallMode: Bool = false
    private var isExpandedFocus: Bool = false
    private var pinchCommitted: Bool = false

    private var cardViews: [ChronicleSteppedCardView] = []
    private var projectedRects: [CGRect] = []
    private var scrollOffset: CGFloat = 0.0
    private var scrollVelocity: CGFloat = 0.0
    private var targetSnapOffset: CGFloat?
    private var focusedIndex: Int = 0
    private var isPanning: Bool = false

    private let eraStrip = SpatialCapsuleStripView()
    private let steppedStage = UIView()
    private let rankRail = RankScrubRailView()
    private var wallCollectionView: UICollectionView!

    private var panGesture: UIPanGestureRecognizer!
    private var tapGesture: UITapGestureRecognizer!
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
    }

    private func setup() {
        backgroundColor = .clear
        clipsToBounds = false
        accessibilityIdentifier = "marco.curated.stage.gold_chronicle"

        let goldColors = Array(repeating: Self.goldAccent, count: Self.eraTitles.count)
        eraStrip.configure(titles: Self.eraTitles, accents: goldColors, selectedIndex: 0)
        eraStrip.onSelectIndex = { [weak self] idx in
            self?.selectEra(index: idx, animated: true)
        }
        addSubview(eraStrip)

        steppedStage.backgroundColor = .clear
        steppedStage.clipsToBounds = true
        var persp = CATransform3DIdentity
        persp.m34 = -1.0 / Self.perspectiveDistance
        steppedStage.layer.sublayerTransform = persp
        addSubview(steppedStage)

        rankRail.onScrubIndex = { [weak self] idx in
            self?.jumpToRankIndex(idx, animated: false)
        }
        addSubview(rankRail)

        let flow = UICollectionViewFlowLayout()
        flow.minimumInteritemSpacing = 12
        flow.minimumLineSpacing = 14
        flow.sectionInset = UIEdgeInsets(top: 8, left: 16, bottom: 20, right: 16)
        wallCollectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        wallCollectionView.backgroundColor = .clear
        wallCollectionView.dataSource = self
        wallCollectionView.delegate = self
        wallCollectionView.register(GoldRankWallCell.self, forCellWithReuseIdentifier: GoldRankWallCell.reuseId)
        wallCollectionView.alpha = 0.0
        wallCollectionView.isHidden = true
        addSubview(wallCollectionView)

        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.maximumNumberOfTouches = 1
        panGesture.delegate = self
        steppedStage.addGestureRecognizer(panGesture)

        tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        steppedStage.addGestureRecognizer(tapGesture)
    }

    func updateVideos(_ videos: [CmsVideo]) {
        allVideos = videos.enumerated().map { (rank: $0.offset + 1, video: $0.element) }
        applyEraFilter(animated: false)
    }

    private func selectEra(index: Int, animated: Bool) {
        selectedEraIndex = min(max(index, 0), Self.eraTitles.count - 1)
        eraStrip.select(index: selectedEraIndex)
        applyEraFilter(animated: animated)
    }

    private func applyEraFilter(animated: Bool) {
        let era = Self.eraTitles[selectedEraIndex]
        if era == "全部" {
            filteredVideos = allVideos
        } else {
            let matches = allVideos.filter { CuratedStageCopyHelper.eraBucket(for: $0.video.year) == era }
            filteredVideos = matches.isEmpty ? allVideos : matches
        }

        for card in cardViews {
            card.removeFromSuperview()
        }
        cardViews.removeAll()
        projectedRects = Array(repeating: .zero, count: filteredVideos.count)

        for (idx, entry) in filteredVideos.enumerated() {
            let card = ChronicleSteppedCardView()
            card.configure(video: entry.video, rank: entry.rank) { [weak self] img, isReal in
                guard let self = self, idx == self.focusedIndex, idx < self.filteredVideos.count else { return }
                self.onFocusedVideoChanged?(self.filteredVideos[idx].video, img, isReal)
            }
            steppedStage.addSubview(card)
            cardViews.append(card)
        }

        focusedIndex = 0
        scrollOffset = 0
        scrollVelocity = 0
        targetSnapOffset = nil
        rankRail.configure(totalCount: filteredVideos.count, currentIndex: 0)
        wallCollectionView.reloadData()
        notifyFocusedVideo()

        if animated && !UIAccessibility.isReduceMotionEnabled {
            steppedStage.alpha = 0.0
            layoutSteppedCards()
            UIView.animate(withDuration: 0.24) {
                self.steppedStage.alpha = self.isWallMode ? 0.0 : 1.0
            }
        } else {
            layoutSteppedCards()
        }
    }

    func applyPinchGesture(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchCommitted = false
        case .changed:
            guard !pinchCommitted else { return }
            if gesture.scale < 0.80 {
                pinchCommitted = true
                if isExpandedFocus && !isWallMode {
                    isExpandedFocus = false
                    MarcoHaptics.selection()
                    UIView.animate(withDuration: 0.24) { self.layoutSteppedCards() }
                } else {
                    setWallMode(true, animated: true)
                }
            } else if gesture.scale > 1.24 {
                pinchCommitted = true
                if isWallMode {
                    setWallMode(false, animated: true)
                } else if !isExpandedFocus {
                    isExpandedFocus = true
                    MarcoHaptics.selection()
                    UIView.animate(withDuration: 0.28) { self.layoutSteppedCards() }
                }
            }
        case .ended, .cancelled, .failed:
            pinchCommitted = false
        default:
            break
        }
    }

    func applyPinchForTesting(scale: CGFloat) {
        if scale < 0.85 {
            setWallMode(true, animated: false)
        } else if scale > 1.15 {
            if isWallMode {
                setWallMode(false, animated: false)
            } else {
                isExpandedFocus.toggle()
                layoutSteppedCards()
            }
        }
    }

    func triggerCreativeGestureForTesting() {
        let nextEra = (selectedEraIndex + 1) % Self.eraTitles.count
        MarcoHaptics.selection()
        selectEra(index: nextEra, animated: false)
    }

    private func setWallMode(_ enabled: Bool, animated: Bool) {
        guard enabled != isWallMode else { return }
        isWallMode = enabled
        MarcoHaptics.selection()
        wallCollectionView.isHidden = false
        steppedStage.isHidden = false
        rankRail.isHidden = false

        let apply = {
            self.wallCollectionView.alpha = enabled ? 1.0 : 0.0
            self.steppedStage.alpha = enabled ? 0.0 : 1.0
            self.rankRail.alpha = enabled ? 0.0 : 1.0
        }
        let finalize: (Bool) -> Void = { _ in
            self.wallCollectionView.isHidden = !enabled
            self.steppedStage.isHidden = enabled
            self.rankRail.isHidden = enabled
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.28, animations: apply, completion: finalize)
        } else {
            apply()
            finalize(true)
        }
    }

    func pauseAnimations() {
        displayLink?.isPaused = true
        lastTimestamp = 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 1, b.height > 1 else { return }

        let stripH: CGFloat = 34
        eraStrip.frame = CGRect(x: 0, y: 2, width: b.width, height: stripH)

        let bodyY = eraStrip.frame.maxY + 6
        let bodyH = max(b.height - bodyY, 120)
        let railW: CGFloat = 26
        let railH = min(max(bodyH * 0.68, 120), 280)
        rankRail.frame = CGRect(
            x: b.width - railW - 8,
            y: bodyY + (bodyH - railH) * 0.5,
            width: railW,
            height: railH
        )

        steppedStage.frame = CGRect(x: 0, y: bodyY, width: max(b.width - railW - 14, 180), height: bodyH)
        var persp = CATransform3DIdentity
        persp.m34 = -1.0 / Self.perspectiveDistance
        steppedStage.layer.sublayerTransform = persp

        wallCollectionView.frame = CGRect(x: 0, y: bodyY, width: b.width, height: bodyH)
        if let flow = wallCollectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            let cols: CGFloat = b.width >= 680 ? 3 : 2
            let inset: CGFloat = 16
            let spacing: CGFloat = 12
            let itemW = floor((b.width - inset * 2 - spacing * (cols - 1)) / cols)
            flow.itemSize = CGSize(width: max(itemW, 100), height: round(itemW * 1.32) + 46)
        }

        layoutSteppedCards()
    }

    private func layoutSteppedCards() {
        let sb = steppedStage.bounds
        guard sb.width > 1, sb.height > 1, !cardViews.isEmpty else { return }

        let cardLayout = DuoPostureLayoutMath.curatedGoldChronicleCardLayout(
            stageWidth: Double(sb.width),
            perspectiveDistance: Double(Self.perspectiveDistance),
            focusZ: 44.0
        )
        let cardW = CGFloat(cardLayout.cardWidth)
        let baseCardH: CGFloat = isExpandedFocus
            ? min(max(sb.height * 0.44, 152), 232)
            : min(max(sb.height * 0.36, 134), 192)
        let stepY = baseCardH * 0.64
        let centerX = sb.midX
        let centerY = sb.midY

        if projectedRects.count != cardViews.count {
            projectedRects = Array(repeating: .zero, count: cardViews.count)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (idx, card) in cardViews.enumerated() {
            let rel = CGFloat(idx) - scrollOffset
            let absRel = abs(rel)

            if absRel > 2.55 {
                card.isHidden = true
                projectedRects[idx] = .zero
                continue
            }
            card.isHidden = false

            let focusWeight = exp(-(rel * rel) / 0.30)
            let yOffset = rel * stepY
            let scale = max(0.70, 1.0 - absRel * 0.12)
            let posZ = focusWeight * 44.0 - absRel * 54.0
            let pitch = min(max(rel * 0.22, -0.40), 0.40) * (1.0 - focusWeight)

            card.layer.transform = CATransform3DIdentity
            card.layoutCard(size: CGSize(width: cardW, height: baseCardH), focusWeight: focusWeight, expanded: isExpandedFocus)
            card.center = CGPoint(x: centerX, y: centerY)

            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, 0, yOffset, posZ)
            t = CATransform3DRotate(t, pitch, 1, 0, 0)
            t = CATransform3DScale(t, scale, scale, 1.0)
            card.layer.transform = t
            card.layer.zPosition = posZ + 120.0
            card.alpha = max(0.20, 1.0 - absRel * 0.29)

            let persp = Self.perspectiveDistance / max(Self.perspectiveDistance - posZ, 180.0)
            let projW = cardW * scale * persp
            let projH = baseCardH * scale * persp
            let projY = centerY + yOffset * persp
            projectedRects[idx] = CGRect(x: centerX - projW * 0.5, y: projY - projH * 0.5, width: projW, height: projH)
        }

        CATransaction.commit()
    }

    private func jumpToRankIndex(_ idx: Int, animated: Bool) {
        guard !filteredVideos.isEmpty else { return }
        let clamped = min(max(idx, 0), filteredVideos.count - 1)
        focusedIndex = clamped
        scrollVelocity = 0
        if animated {
            targetSnapOffset = CGFloat(clamped)
            ensureDisplayLink()
        } else {
            targetSnapOffset = nil
            scrollOffset = CGFloat(clamped)
            layoutSteppedCards()
        }
        rankRail.configure(totalCount: filteredVideos.count, currentIndex: clamped)
        notifyFocusedVideo()
    }

    private func notifyFocusedVideo() {
        guard focusedIndex >= 0 && focusedIndex < filteredVideos.count else { return }
        let video = filteredVideos[focusedIndex].video
        let card = focusedIndex < cardViews.count ? cardViews[focusedIndex] : nil
        onFocusedVideoChanged?(video, card?.loadedImage, card?.loadedImageIsReal ?? false)
    }

    // MARK: - Gestures & 120Hz Physics

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGesture {
            let startX = gestureRecognizer.location(in: self).x
            if startX < 28.0 { return false }
        }
        return true
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard !filteredVideos.isEmpty else { return }
        let maxIdx = CGFloat(max(0, filteredVideos.count - 1))
        let stepH = max(steppedStage.bounds.height * 0.24, 96.0)

        switch gesture.state {
        case .began:
            isPanning = true
            scrollVelocity = 0
            targetSnapOffset = nil
            pauseAnimations()
        case .changed:
            let ty = gesture.translation(in: steppedStage).y
            gesture.setTranslation(.zero, in: steppedStage)
            var next = scrollOffset - ty / stepH
            if next < 0 {
                next *= 0.32
            } else if next > maxIdx {
                next = maxIdx + (next - maxIdx) * 0.32
            }
            scrollOffset = next
            syncFocusedIndex(haptic: true)
            layoutSteppedCards()
        case .ended, .cancelled, .failed:
            isPanning = false
            let velY = gesture.velocity(in: steppedStage).y
            scrollVelocity = min(max(-velY / stepH, -12.0), 12.0)
            if abs(scrollVelocity) < 0.42 {
                scrollVelocity = 0
                targetSnapOffset = min(max(round(scrollOffset), 0), maxIdx)
            }
            ensureDisplayLink()
        default:
            break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard !filteredVideos.isEmpty else { return }
        let pt = gesture.location(in: steppedStage)

        var bestIdx: Int?
        var highestZ: CGFloat = -CGFloat.greatestFiniteMagnitude
        for idx in 0..<min(projectedRects.count, cardViews.count) {
            guard !cardViews[idx].isHidden else { continue }
            if projectedRects[idx].contains(pt) {
                let z = cardViews[idx].layer.zPosition
                if z > highestZ {
                    highestZ = z
                    bestIdx = idx
                }
            }
        }
        guard let hitIdx = bestIdx else { return }
        MarcoHaptics.selection()
        if hitIdx == focusedIndex {
            onSelectVideo?(filteredVideos[hitIdx].video, cardViews[hitIdx].posterImageView)
        } else {
            jumpToRankIndex(hitIdx, animated: true)
        }
    }

    private func syncFocusedIndex(haptic: Bool) {
        guard !filteredVideos.isEmpty else { return }
        let nearest = min(max(Int(round(scrollOffset)), 0), filteredVideos.count - 1)
        guard nearest != focusedIndex else { return }
        focusedIndex = nearest
        if haptic { MarcoHaptics.selection() }
        rankRail.configure(totalCount: filteredVideos.count, currentIndex: nearest)
        notifyFocusedVideo()
    }

    private func ensureDisplayLink() {
        if displayLink == nil {
            let proxy = SpatialStageDisplayLinkProxy { [weak self] link in
                self?.stepDisplayLink(link)
            }
            let link = CADisplayLink(target: proxy, selector: #selector(SpatialStageDisplayLinkProxy.tick(_:)))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        lastTimestamp = 0
        displayLink?.isPaused = false
    }

    private func stepDisplayLink(_ link: CADisplayLink) {
        guard !filteredVideos.isEmpty else {
            pauseAnimations()
            return
        }
        let dt: CGFloat = lastTimestamp > 0
            ? CGFloat(min(max(link.timestamp - lastTimestamp, 1.0 / 240.0), 1.0 / 30.0))
            : (1.0 / 120.0)
        lastTimestamp = link.timestamp
        let maxIdx = CGFloat(max(0, filteredVideos.count - 1))

        if !isPanning {
            if let snap = targetSnapOffset {
                let diff = snap - scrollOffset
                if abs(diff) < 0.002 {
                    scrollOffset = snap
                    targetSnapOffset = nil
                    scrollVelocity = 0
                } else {
                    scrollOffset += diff * (1.0 - exp(-13.0 * dt))
                }
            } else {
                scrollOffset += scrollVelocity * dt
                scrollVelocity *= pow(0.05, dt)
                if scrollOffset < 0 {
                    scrollOffset += (0 - scrollOffset) * (1.0 - exp(-16.0 * dt))
                    scrollVelocity *= 0.6
                } else if scrollOffset > maxIdx {
                    scrollOffset += (maxIdx - scrollOffset) * (1.0 - exp(-16.0 * dt))
                    scrollVelocity *= 0.6
                }
                if abs(scrollVelocity) < 0.35 {
                    scrollVelocity = 0
                    targetSnapOffset = min(max(round(scrollOffset), 0), maxIdx)
                }
            }
        }

        syncFocusedIndex(haptic: true)
        layoutSteppedCards()

        if !isPanning && targetSnapOffset == nil && abs(scrollVelocity) < 0.005 {
            pauseAnimations()
        }
    }

    // MARK: - 2-Column Gold Rank Wall DataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        filteredVideos.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: GoldRankWallCell.reuseId,
            for: indexPath
        ) as! GoldRankWallCell
        let entry = filteredVideos[indexPath.item]
        cell.configure(video: entry.video, rank: entry.rank)
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard indexPath.item < filteredVideos.count else { return }
        let size = bounds.size.width > 1 ? bounds.size : UIScreen.main.bounds.size
        PosterImageLoader.shared.preheatHighlightCard(
            video: filteredVideos[indexPath.item].video,
            headers: [:],
            tmdbApiKey: AppStateStore.shared.storage.tmdbApiKey(),
            isPrivate: false,
            preferPortrait: size.width <= size.height
        )
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < filteredVideos.count else { return }
        MarcoHaptics.selection()
        let cell = collectionView.cellForItem(at: indexPath) as? GoldRankWallCell
        onSelectVideo?(filteredVideos[indexPath.item].video, cell?.posterImageView)
    }
}

// MARK: - Stage 4: rotten_tomatoes (烂番茄口碑) — CuratedRottenLightboxStageView (双面影评聚焦灯箱 + 底栏胶片轨)

private final class CuratedRottenLightboxStageView: UIView, CuratedSpatialStageView, UIGestureRecognizerDelegate, UICollectionViewDataSource, UICollectionViewDelegate {
    private static let tomatoRed = UIColor(red: 0.98, green: 0.22, blue: 0.12, alpha: 1.0)

    private final class FilmstripScrubberBar: UIView {
        private final class FrameThumbView: UIView {
            let imageView = UIImageView()
            var token: PosterImageLoadToken?

            override init(frame: CGRect) {
                super.init(frame: frame)
                layer.cornerRadius = 6
                layer.cornerCurve = .continuous
                layer.borderWidth = 1.0
                layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
                clipsToBounds = true
                imageView.contentMode = .scaleAspectFill
                imageView.clipsToBounds = true
                addSubview(imageView)
            }

            @available(*, unavailable)
            required init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }

            deinit {
                token?.cancel()
            }

            override func layoutSubviews() {
                super.layoutSubviews()
                imageView.frame = bounds
            }
        }

        private let barContainer = UIView()
        private var thumbViews: [FrameThumbView] = []
        private var selectedIndex: Int = 0
        private let haptic = UISelectionFeedbackGenerator()
        var onSelectIndex: ((Int) -> Void)?

        override init(frame: CGRect) {
            super.init(frame: frame)
            setup()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        private func setup() {
            backgroundColor = .clear
            accessibilityIdentifier = "marco.curated.rotten.filmstrip"

            barContainer.backgroundColor = UIColor.black.withAlphaComponent(0.46)
            barContainer.layer.cornerRadius = 14
            barContainer.layer.cornerCurve = .continuous
            barContainer.layer.borderWidth = 0.75
            barContainer.layer.borderColor = UIColor.white.withAlphaComponent(0.16).cgColor
            barContainer.clipsToBounds = true
            addSubview(barContainer)

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleScrub(_:)))
            addGestureRecognizer(pan)
            let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
            addGestureRecognizer(tap)
        }

        func configure(videos: [CmsVideo], selectedIndex: Int) {
            for t in thumbViews {
                t.removeFromSuperview()
            }
            thumbViews.removeAll()
            self.selectedIndex = min(max(selectedIndex, 0), max(videos.count - 1, 0))

            for video in videos {
                let thumb = FrameThumbView()
                thumb.token = CuratedStageCopyHelper.loadPoster(
                    for: video,
                    into: thumb.imageView,
                    maxDimension: 220
                ) { _, _ in }
                barContainer.addSubview(thumb)
                thumbViews.append(thumb)
            }
            layoutThumbs(animated: false)
        }

        func select(index: Int, animated: Bool) {
            guard !thumbViews.isEmpty else { return }
            selectedIndex = min(max(index, 0), thumbViews.count - 1)
            layoutThumbs(animated: animated)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            barContainer.frame = bounds
            layoutThumbs(animated: false)
        }

        private func layoutThumbs(animated: Bool) {
            let b = barContainer.bounds
            guard b.width > 20, b.height > 20, !thumbViews.isEmpty else { return }

            let activeH = max(b.height - 10, 36)
            let activeW = round(activeH * 0.72)
            let idleH = round(activeH * 0.80)
            let idleW = round(idleH * 0.72)
            let gap: CGFloat = 5.0
            let centerX = b.midX

            let apply = {
                for (idx, thumb) in self.thumbViews.enumerated() {
                    let delta = idx - self.selectedIndex
                    let isSelected = delta == 0
                    let w = isSelected ? activeW : idleW
                    let h = isSelected ? activeH : idleH
                    let xOffset: CGFloat
                    if delta == 0 {
                        xOffset = 0
                    } else {
                        let sign: CGFloat = delta > 0 ? 1.0 : -1.0
                        xOffset = sign * ((activeW + idleW) * 0.5 + gap + CGFloat(abs(delta) - 1) * (idleW + gap))
                    }
                    let frame = CGRect(
                        x: centerX + xOffset - w * 0.5,
                        y: b.midY - h * 0.5,
                        width: w,
                        height: h
                    )
                    thumb.frame = frame
                    thumb.layer.borderWidth = isSelected ? 1.8 : 0.75
                    thumb.layer.borderColor = isSelected
                        ? CuratedRottenLightboxStageView.tomatoRed.cgColor
                        : UIColor.white.withAlphaComponent(0.18).cgColor
                    thumb.alpha = isSelected ? 1.0 : 0.64
                }
            }

            if animated && !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(
                    withDuration: 0.24,
                    delay: 0,
                    usingSpringWithDamping: 0.82,
                    initialSpringVelocity: 0.4,
                    options: [.allowUserInteraction],
                    animations: apply
                )
            } else {
                apply()
            }
        }

        private func indexForX(_ x: CGFloat) -> Int {
            guard thumbViews.count > 1 else { return 0 }
            let pad: CGFloat = 14
            let usableW = max(bounds.width - pad * 2, 20)
            let frac = min(max((x - pad) / usableW, 0.0), 1.0)
            return min(max(Int(round(frac * CGFloat(thumbViews.count - 1))), 0), thumbViews.count - 1)
        }

        @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
            let pt = gesture.location(in: barContainer)
            for (idx, thumb) in thumbViews.enumerated() {
                if thumb.frame.insetBy(dx: -3, dy: -4).contains(pt) {
                    if idx != selectedIndex {
                        selectedIndex = idx
                        haptic.selectionChanged()
                        layoutThumbs(animated: true)
                        onSelectIndex?(idx)
                    }
                    return
                }
            }
            let fallback = indexForX(pt.x)
            if fallback != selectedIndex {
                selectedIndex = fallback
                haptic.selectionChanged()
                layoutThumbs(animated: true)
                onSelectIndex?(fallback)
            }
        }

        @objc private func handleScrub(_ gesture: UIPanGestureRecognizer) {
            switch gesture.state {
            case .began:
                haptic.prepare()
                fallthrough
            case .changed:
                let idx = indexForX(gesture.location(in: self).x)
                if idx != selectedIndex {
                    selectedIndex = idx
                    haptic.selectionChanged()
                    haptic.prepare()
                    layoutThumbs(animated: true)
                    onSelectIndex?(idx)
                }
            default:
                break
            }
        }
    }

    private final class CriticWallCell: UICollectionViewCell {
        static let reuseId = "CriticWallCell"
        let posterImageView = UIImageView()
        private let freshPill = UILabel()
        private let titleLabel = UILabel()
        private let consensusLabel = UILabel()
        private var token: PosterImageLoadToken?
        private var currentId: String = ""

        override init(frame: CGRect) {
            super.init(frame: frame)
            contentView.backgroundColor = UIColor(red: 0.10, green: 0.09, blue: 0.11, alpha: 0.94)
            contentView.layer.cornerRadius = 14
            contentView.layer.cornerCurve = .continuous
            contentView.layer.borderWidth = 0.75
            contentView.layer.borderColor = CuratedRottenLightboxStageView.tomatoRed.withAlphaComponent(0.32).cgColor
            contentView.clipsToBounds = true

            posterImageView.contentMode = .scaleAspectFill
            posterImageView.clipsToBounds = true
            posterImageView.layer.cornerRadius = 10
            posterImageView.layer.cornerCurve = .continuous
            contentView.addSubview(posterImageView)

            freshPill.font = MarcoTypography.monospacedDigits(size: 10.5, weight: .heavy, textStyle: .caption2)
            freshPill.textColor = .white
            freshPill.backgroundColor = CuratedRottenLightboxStageView.tomatoRed.withAlphaComponent(0.94)
            freshPill.textAlignment = .center
            freshPill.layer.cornerRadius = 6
            freshPill.layer.cornerCurve = .continuous
            freshPill.clipsToBounds = true
            contentView.addSubview(freshPill)

            titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
            titleLabel.textColor = .white
            titleLabel.numberOfLines = 1
            titleLabel.lineBreakMode = .byTruncatingTail
            contentView.addSubview(titleLabel)

            consensusLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .regular)
            consensusLabel.textColor = UIColor.white.withAlphaComponent(0.66)
            consensusLabel.numberOfLines = 2
            consensusLabel.lineBreakMode = .byTruncatingTail
            contentView.addSubview(consensusLabel)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func prepareForReuse() {
            super.prepareForReuse()
            token?.cancel()
            token = nil
            currentId = ""
            posterImageView.image = nil
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let b = contentView.bounds
            let pad: CGFloat = 8
            let posterH = max(b.height - 68, 60)
            posterImageView.frame = CGRect(x: pad, y: pad, width: b.width - pad * 2, height: posterH)
            freshPill.frame = CGRect(x: pad + 6, y: pad + 6, width: 62, height: 20)
            titleLabel.frame = CGRect(x: pad, y: posterImageView.frame.maxY + 6, width: b.width - pad * 2, height: 18)
            consensusLabel.frame = CGRect(x: pad, y: titleLabel.frame.maxY + 3, width: b.width - pad * 2, height: 32)
        }

        func configure(video: CmsVideo) {
            token?.cancel()
            currentId = video.id
            let fresh = CuratedStageCopyHelper.freshPercent(for: video)
            freshPill.text = "\(fresh)% 新鲜"
            titleLabel.text = video.title
            consensusLabel.text = CuratedStageCopyHelper.criticConsensus(for: video)
            token = CuratedStageCopyHelper.loadPoster(for: video, into: posterImageView, maxDimension: 520) { _, _ in }
        }
    }

    var stageIdentifier: String { "rotten_lightbox" }
    var onSelectVideo: ((CmsVideo, UIView?) -> Void)?
    var onFocusedVideoChanged: ((CmsVideo, UIImage?, Bool) -> Void)?

    var interactiveStateSummary: String {
        let mode = isWallMode ? "critic_wall" : (isZoomInspected ? "lightbox_zoom" : "lightbox")
        return "rotten_tomatoes|mode=\(mode)|flipped=\(isFlipped)|idx=\(focusedIndex)"
    }

    private var videos: [CmsVideo] = []
    private var focusedIndex: Int = 0
    private var isFlipped: Bool = false
    private var isWallMode: Bool = false
    private var isZoomInspected: Bool = false
    private var pinchCommitted: Bool = false

    private let lightboxStage = UIView()
    private let cardFlipHost = UIView()

    // Front face
    private let frontFaceView = UIView()
    private let frontPosterView = UIImageView()
    private let frontBottomScrim = CAGradientLayer()
    private let frontFreshBadge = UIView()
    private let frontFreshIcon = UIImageView()
    private let frontFreshLabel = UILabel()
    private let flipToBackButton = UIButton(type: .system)
    private let frontTitleLabel = UILabel()
    private let frontMetaLabel = UILabel()

    // Back face (Critic Consensus Dossier)
    private let backFaceView = UIView()
    private let backTopBar = UIStackView()
    private let backTagLabel = UILabel()
    private let flipToFrontButton = UIButton(type: .system)
    private let backScoreLabel = UILabel()
    private let backCertLabel = UILabel()
    private let backMeterTrack = UIView()
    private let backMeterFill = UIView()
    private let backAudienceLabel = UILabel()
    private let backQuoteCard = UIView()
    private let backQuoteIcon = UIImageView()
    private let backQuoteLabel = UILabel()
    private let backCastLabel = UILabel()
    private let backDetailButton = UIButton(type: .system)

    private let filmstripBar = FilmstripScrubberBar()
    private var wallCollectionView: UICollectionView!

    private var activeImageToken: PosterImageLoadToken?
    private var currentLoadedImage: UIImage?
    private var swipePanGesture: UIPanGestureRecognizer!
    private var twoFingerSwipeLeft: UISwipeGestureRecognizer!
    private var twoFingerSwipeRight: UISwipeGestureRecognizer!
    private var twoFingerTwistGesture: UIRotationGestureRecognizer!
    private var twistCommitted: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        activeImageToken?.cancel()
    }

    private func setup() {
        backgroundColor = .clear
        clipsToBounds = false
        accessibilityIdentifier = "marco.curated.stage.rotten_lightbox"

        lightboxStage.backgroundColor = .clear
        lightboxStage.clipsToBounds = false
        addSubview(lightboxStage)

        cardFlipHost.backgroundColor = .clear
        cardFlipHost.layer.shadowColor = UIColor.black.cgColor
        cardFlipHost.layer.shadowOpacity = 0.62
        cardFlipHost.layer.shadowRadius = 24
        cardFlipHost.layer.shadowOffset = CGSize(width: 0, height: 14)
        lightboxStage.addSubview(cardFlipHost)

        // --- Front Face ---
        frontFaceView.backgroundColor = UIColor(red: 0.08, green: 0.085, blue: 0.11, alpha: 1.0)
        frontFaceView.layer.cornerRadius = 20
        frontFaceView.layer.cornerCurve = .continuous
        frontFaceView.layer.borderWidth = 1.0
        frontFaceView.layer.borderColor = UIColor.white.withAlphaComponent(0.24).cgColor
        frontFaceView.clipsToBounds = true
        cardFlipHost.addSubview(frontFaceView)

        frontPosterView.contentMode = .scaleAspectFill
        frontPosterView.clipsToBounds = true
        frontFaceView.addSubview(frontPosterView)

        frontBottomScrim.startPoint = CGPoint(x: 0.5, y: 0.0)
        frontBottomScrim.endPoint = CGPoint(x: 0.5, y: 1.0)
        frontBottomScrim.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.22).cgColor,
            UIColor.black.withAlphaComponent(0.88).cgColor,
        ]
        frontBottomScrim.locations = [0.42, 0.70, 1.0]
        frontFaceView.layer.addSublayer(frontBottomScrim)

        frontFreshBadge.backgroundColor = Self.tomatoRed.withAlphaComponent(0.92)
        frontFreshBadge.layer.cornerRadius = 13
        frontFreshBadge.layer.cornerCurve = .continuous
        frontFaceView.addSubview(frontFreshBadge)

        frontFreshIcon.image = MarcoSymbols.image("checkmark.seal.fill", pointSize: 12, weight: .bold)?
            .withRenderingMode(.alwaysTemplate)
        frontFreshIcon.tintColor = .white
        frontFreshIcon.contentMode = .scaleAspectFit
        frontFreshBadge.addSubview(frontFreshIcon)

        frontFreshLabel.font = MarcoTypography.monospacedDigits(size: 12, weight: .heavy, textStyle: .caption1)
        frontFreshLabel.textColor = .white
        frontFreshBadge.addSubview(frontFreshLabel)

        flipToBackButton.setTitle(" 影评背卡", for: .normal)
        flipToBackButton.setImage(MarcoSymbols.image("arrow.2.squarepath", pointSize: 11.5, weight: .bold), for: .normal)
        flipToBackButton.tintColor = .white
        flipToBackButton.setTitleColor(.white, for: .normal)
        flipToBackButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        flipToBackButton.backgroundColor = UIColor.black.withAlphaComponent(0.56)
        flipToBackButton.layer.cornerRadius = 14
        flipToBackButton.layer.cornerCurve = .continuous
        flipToBackButton.layer.borderWidth = 0.75
        flipToBackButton.layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor
        flipToBackButton.accessibilityIdentifier = "marco.curated.rotten.flip_button"
        flipToBackButton.addTarget(self, action: #selector(handleToggleFlipTapped), for: .touchUpInside)
        frontFaceView.addSubview(flipToBackButton)

        frontTitleLabel.font = UIFont.systemFont(ofSize: 22, weight: .bold)
        frontTitleLabel.textColor = .white
        frontTitleLabel.numberOfLines = 2
        frontTitleLabel.lineBreakMode = .byTruncatingTail
        frontFaceView.addSubview(frontTitleLabel)

        frontMetaLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        frontMetaLabel.textColor = UIColor.white.withAlphaComponent(0.80)
        frontMetaLabel.numberOfLines = 1
        frontFaceView.addSubview(frontMetaLabel)

        let frontTap = UITapGestureRecognizer(target: self, action: #selector(handleFrontCardTap))
        frontPosterView.isUserInteractionEnabled = true
        frontPosterView.addGestureRecognizer(frontTap)

        // --- Back Face (Critic Consensus Dossier) ---
        backFaceView.backgroundColor = UIColor(red: 0.085, green: 0.075, blue: 0.095, alpha: 0.98)
        backFaceView.layer.cornerRadius = 20
        backFaceView.layer.cornerCurve = .continuous
        backFaceView.layer.borderWidth = 1.0
        backFaceView.layer.borderColor = Self.tomatoRed.withAlphaComponent(0.50).cgColor
        backFaceView.clipsToBounds = true
        backFaceView.isHidden = true
        cardFlipHost.addSubview(backFaceView)

        backTopBar.axis = .horizontal
        backTopBar.alignment = .center
        backTopBar.distribution = .equalSpacing
        backFaceView.addSubview(backTopBar)

        backTagLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .heavy)
        backTagLabel.textColor = Self.tomatoRed
        backTagLabel.text = "影评档案 · CRITIC DOSSIER"

        flipToFrontButton.setTitle(" 返回海报", for: .normal)
        flipToFrontButton.setImage(MarcoSymbols.image("arrow.2.squarepath", pointSize: 11, weight: .bold), for: .normal)
        flipToFrontButton.tintColor = .white
        flipToFrontButton.setTitleColor(.white, for: .normal)
        flipToFrontButton.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        flipToFrontButton.backgroundColor = UIColor.white.withAlphaComponent(0.12)
        flipToFrontButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        flipToFrontButton.layer.cornerRadius = 12
        flipToFrontButton.layer.cornerCurve = .continuous
        flipToFrontButton.addTarget(self, action: #selector(handleToggleFlipTapped), for: .touchUpInside)

        backTopBar.addArrangedSubview(backTagLabel)
        backTopBar.addArrangedSubview(flipToFrontButton)

        backScoreLabel.font = MarcoTypography.monospacedDigits(size: 38, weight: .black, textStyle: .largeTitle)
        backScoreLabel.textColor = Self.tomatoRed
        backFaceView.addSubview(backScoreLabel)

        backCertLabel.font = UIFont.systemFont(ofSize: 12, weight: .bold)
        backCertLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        backFaceView.addSubview(backCertLabel)

        backMeterTrack.backgroundColor = UIColor.white.withAlphaComponent(0.14)
        backMeterTrack.layer.cornerRadius = 4
        backFaceView.addSubview(backMeterTrack)

        backMeterFill.backgroundColor = Self.tomatoRed
        backMeterFill.layer.cornerRadius = 4
        backMeterTrack.addSubview(backMeterFill)

        backAudienceLabel.font = MarcoTypography.monospacedDigits(size: 12.5, weight: .semibold, textStyle: .footnote)
        backAudienceLabel.textColor = MarcoColors.ratingGold
        backFaceView.addSubview(backAudienceLabel)

        backQuoteCard.backgroundColor = UIColor.white.withAlphaComponent(0.06)
        backQuoteCard.layer.cornerRadius = 14
        backQuoteCard.layer.cornerCurve = .continuous
        backQuoteCard.layer.borderWidth = 0.75
        backQuoteCard.layer.borderColor = UIColor.white.withAlphaComponent(0.12).cgColor
        backFaceView.addSubview(backQuoteCard)

        backQuoteIcon.image = MarcoSymbols.image("quote.bubble.fill", pointSize: 14, weight: .semibold)?
            .withRenderingMode(.alwaysTemplate)
        backQuoteIcon.tintColor = Self.tomatoRed.withAlphaComponent(0.88)
        backQuoteCard.addSubview(backQuoteIcon)

        backQuoteLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        backQuoteLabel.textColor = UIColor.white.withAlphaComponent(0.90)
        backQuoteLabel.numberOfLines = 5
        backQuoteLabel.lineBreakMode = .byTruncatingTail
        backQuoteCard.addSubview(backQuoteLabel)

        backCastLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        backCastLabel.textColor = UIColor.white.withAlphaComponent(0.66)
        backCastLabel.numberOfLines = 1
        backCastLabel.lineBreakMode = .byTruncatingTail
        backFaceView.addSubview(backCastLabel)

        backDetailButton.setTitle(" 查看完整片源详情", for: .normal)
        backDetailButton.setImage(MarcoSymbols.image("play.fill", pointSize: 11.5, weight: .bold), for: .normal)
        backDetailButton.tintColor = .white
        backDetailButton.setTitleColor(.white, for: .normal)
        backDetailButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        backDetailButton.backgroundColor = Self.tomatoRed
        backDetailButton.layer.cornerRadius = 18
        backDetailButton.layer.cornerCurve = .continuous
        backDetailButton.addTarget(self, action: #selector(handleBackDetailTapped), for: .touchUpInside)
        backFaceView.addSubview(backDetailButton)

        // Bottom miniature filmstrip scrubber rail
        filmstripBar.onSelectIndex = { [weak self] idx in
            self?.selectMovie(at: idx, animated: true)
        }
        lightboxStage.addSubview(filmstripBar)

        // 2-Column Critic Wall (Pinch alternate view)
        let flow = UICollectionViewFlowLayout()
        flow.minimumInteritemSpacing = 12
        flow.minimumLineSpacing = 14
        flow.sectionInset = UIEdgeInsets(top: 8, left: 16, bottom: 20, right: 16)
        wallCollectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        wallCollectionView.backgroundColor = .clear
        wallCollectionView.dataSource = self
        wallCollectionView.delegate = self
        wallCollectionView.register(CriticWallCell.self, forCellWithReuseIdentifier: CriticWallCell.reuseId)
        wallCollectionView.alpha = 0.0
        wallCollectionView.isHidden = true
        addSubview(wallCollectionView)

        // Gestures: 1-finger horizontal swipe between movies + 2-finger swipe/twist to flip 180 deg
        swipePanGesture = UIPanGestureRecognizer(target: self, action: #selector(handleCardPan(_:)))
        swipePanGesture.maximumNumberOfTouches = 1
        swipePanGesture.delegate = self
        cardFlipHost.addGestureRecognizer(swipePanGesture)

        twoFingerSwipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleTwoFingerFlipGesture))
        twoFingerSwipeLeft.numberOfTouchesRequired = 2
        twoFingerSwipeLeft.direction = .left
        twoFingerSwipeLeft.delegate = self
        lightboxStage.addGestureRecognizer(twoFingerSwipeLeft)

        twoFingerSwipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleTwoFingerFlipGesture))
        twoFingerSwipeRight.numberOfTouchesRequired = 2
        twoFingerSwipeRight.direction = .right
        twoFingerSwipeRight.delegate = self
        lightboxStage.addGestureRecognizer(twoFingerSwipeRight)

        twoFingerTwistGesture = UIRotationGestureRecognizer(target: self, action: #selector(handleTwoFingerTwist(_:)))
        twoFingerTwistGesture.delegate = self
        lightboxStage.addGestureRecognizer(twoFingerTwistGesture)
    }

    func updateVideos(_ videos: [CmsVideo]) {
        self.videos = videos
        focusedIndex = min(focusedIndex, max(0, videos.count - 1))
        filmstripBar.configure(videos: videos, selectedIndex: focusedIndex)
        wallCollectionView.reloadData()
        bindCurrentMovie(animated: false)
    }

    private func selectMovie(at index: Int, animated: Bool) {
        guard !videos.isEmpty else { return }
        let clamped = min(max(index, 0), videos.count - 1)
        guard clamped != focusedIndex else { return }
        focusedIndex = clamped
        if isFlipped {
            setFlipped(false, animated: false)
        }
        filmstripBar.select(index: clamped, animated: animated)
        bindCurrentMovie(animated: animated)
    }

    private func bindCurrentMovie(animated: Bool) {
        activeImageToken?.cancel()
        guard !videos.isEmpty else {
            frontTitleLabel.text = "烂番茄口碑"
            frontMetaLabel.text = "正在加载影评片单…"
            return
        }
        let video = videos[focusedIndex]
        let fresh = CuratedStageCopyHelper.freshPercent(for: video)
        let audience = CuratedStageCopyHelper.audiencePercent(for: video)

        frontFreshLabel.text = "\(fresh)% 新鲜"
        frontTitleLabel.text = video.title
        frontMetaLabel.text = CuratedStageCopyHelper.conciseMeta(for: video)

        backScoreLabel.text = "\(fresh)%"
        backCertLabel.text = fresh >= 90 ? "认证新鲜 · CERTIFIED FRESH" : "新鲜口碑 · FRESH"
        let doubanPart = CuratedStageCopyHelper.ratingText(for: video) ?? "★ 8.5"
        backAudienceLabel.text = "观众爆米花 \(audience)% · 豆瓣 \(doubanPart)"
        backQuoteLabel.text = CuratedStageCopyHelper.criticConsensus(for: video)
        backCastLabel.text = video.actor.isEmpty ? CuratedStageCopyHelper.conciseMeta(for: video) : "阵容：\(video.actor)"

        let expectedId = video.id
        activeImageToken = CuratedStageCopyHelper.loadPoster(
            for: video,
            into: frontPosterView,
            maxDimension: 1200
        ) { [weak self] img, isReal in
            guard let self = self,
                  self.focusedIndex < self.videos.count,
                  self.videos[self.focusedIndex].id == expectedId
            else { return }
            self.currentLoadedImage = img
            self.onFocusedVideoChanged?(video, img, isReal)
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            cardFlipHost.layer.transform = CATransform3DMakeScale(0.96, 0.96, 1.0)
            UIView.animate(
                withDuration: 0.26,
                delay: 0,
                usingSpringWithDamping: 0.80,
                initialSpringVelocity: 0.4,
                options: [.allowUserInteraction],
                animations: { self.cardFlipHost.layer.transform = CATransform3DIdentity }
            )
        }
        setNeedsLayout()
    }

    private func setFlipped(_ flipped: Bool, animated: Bool) {
        isFlipped = flipped
        if !animated || UIAccessibility.isReduceMotionEnabled {
            frontFaceView.isHidden = flipped
            backFaceView.isHidden = !flipped
            cardFlipHost.layer.transform = CATransform3DIdentity
            return
        }

        MarcoHaptics.medium()
        var p = CATransform3DIdentity
        p.m34 = -1.0 / 950.0
        let firstHalf = CATransform3DRotate(p, .pi * 0.5, 0, 1, 0)
        let secondStart = CATransform3DRotate(p, -.pi * 0.5, 0, 1, 0)

        UIView.animate(
            withDuration: 0.19,
            delay: 0,
            options: [.curveEaseIn],
            animations: {
                self.cardFlipHost.layer.transform = firstHalf
            },
            completion: { _ in
                self.frontFaceView.isHidden = flipped
                self.backFaceView.isHidden = !flipped
                self.cardFlipHost.layer.transform = secondStart
                UIView.animate(
                    withDuration: 0.25,
                    delay: 0,
                    usingSpringWithDamping: 0.82,
                    initialSpringVelocity: 0.45,
                    options: [.allowUserInteraction],
                    animations: {
                        self.cardFlipHost.layer.transform = CATransform3DIdentity
                    }
                )
            }
        )
    }

    private func setWallMode(_ enabled: Bool, animated: Bool) {
        guard enabled != isWallMode else { return }
        isWallMode = enabled
        MarcoHaptics.selection()
        wallCollectionView.isHidden = false
        lightboxStage.isHidden = false

        let apply = {
            self.wallCollectionView.alpha = enabled ? 1.0 : 0.0
            self.lightboxStage.alpha = enabled ? 0.0 : 1.0
        }
        let finish: (Bool) -> Void = { _ in
            self.wallCollectionView.isHidden = !enabled
            self.lightboxStage.isHidden = enabled
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.26, animations: apply, completion: finish)
        } else {
            apply()
            finish(true)
        }
    }

    func applyPinchGesture(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchCommitted = false
        case .changed:
            guard !pinchCommitted else { return }
            if gesture.scale < 0.80 {
                pinchCommitted = true
                if isZoomInspected && !isWallMode {
                    isZoomInspected = false
                    MarcoHaptics.selection()
                    UIView.animate(withDuration: 0.24) { self.layoutLightboxFrame() }
                } else {
                    setWallMode(true, animated: true)
                }
            } else if gesture.scale > 1.24 {
                pinchCommitted = true
                if isWallMode {
                    setWallMode(false, animated: true)
                } else if !isZoomInspected {
                    isZoomInspected = true
                    MarcoHaptics.selection()
                    UIView.animate(withDuration: 0.26) { self.layoutLightboxFrame() }
                }
            }
        case .ended, .cancelled, .failed:
            pinchCommitted = false
        default:
            break
        }
    }

    func applyPinchForTesting(scale: CGFloat) {
        if scale < 0.85 {
            setWallMode(true, animated: false)
        } else if scale > 1.15 {
            if isWallMode {
                setWallMode(false, animated: false)
            } else {
                isZoomInspected.toggle()
                layoutLightboxFrame()
            }
        }
    }

    func triggerCreativeGestureForTesting() {
        setFlipped(!isFlipped, animated: false)
    }

    func pauseAnimations() {}

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 1, b.height > 1 else { return }

        lightboxStage.frame = b
        wallCollectionView.frame = b

        let filmstripH: CGFloat = b.height < 360 ? 54 : 68
        let stripW = min(max(b.width - 28, 200), 560)
        filmstripBar.frame = CGRect(
            x: (b.width - stripW) * 0.5,
            y: b.height - filmstripH - 6,
            width: stripW,
            height: filmstripH
        )

        layoutLightboxFrame()

        if let flow = wallCollectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            let cols: CGFloat = b.width >= 680 ? 3 : 2
            let inset: CGFloat = 16
            let spacing: CGFloat = 12
            let itemW = floor((b.width - inset * 2 - spacing * (cols - 1)) / cols)
            flow.itemSize = CGSize(width: max(itemW, 100), height: round(itemW * 1.26) + 64)
        }
    }

    private func layoutLightboxFrame() {
        let b = lightboxStage.bounds
        guard b.width > 1, b.height > 1 else { return }

        let availH = max(filmstripBar.frame.minY - 14, 150)
        let zoomMult: CGFloat = isZoomInspected ? 1.07 : 1.0
        let maxCardH = min(availH * 0.94 * zoomMult, b.width >= 680 ? 480 : 440)
        let idealW = min(b.width * 0.72 * zoomMult, 316)
        let unclampedH = round(idealW * 1.42)
        let cardH = min(unclampedH, maxCardH)
        let cardW = (cardH < unclampedH) ? round(cardH / 1.42) : idealW
        let frame = CGRect(
            x: (b.width - cardW) * 0.5,
            y: (availH - cardH) * 0.5 + 4,
            width: max(cardW, 140),
            height: max(cardH, 160)
        )

        cardFlipHost.bounds = CGRect(x: 0, y: 0, width: frame.width, height: frame.height)
        cardFlipHost.center = CGPoint(x: frame.midX, y: frame.midY)
        cardFlipHost.layer.shadowPath = UIBezierPath(roundedRect: cardFlipHost.bounds, cornerRadius: 20).cgPath

        frontFaceView.frame = cardFlipHost.bounds
        backFaceView.frame = cardFlipHost.bounds

        // Layout Front Face
        let fb = frontFaceView.bounds
        frontPosterView.frame = fb
        frontBottomScrim.frame = fb

        let freshTextW = frontFreshLabel.sizeThatFits(CGSize(width: 140, height: 22)).width
        frontFreshBadge.frame = CGRect(x: 12, y: 12, width: freshTextW + 34, height: 26)
        frontFreshIcon.frame = CGRect(x: 9, y: 6, width: 14, height: 14)
        frontFreshLabel.frame = CGRect(x: 26, y: 0, width: freshTextW + 4, height: 26)

        let flipW: CGFloat = 94
        flipToBackButton.frame = CGRect(x: fb.width - flipW - 12, y: 12, width: flipW, height: 28)

        frontMetaLabel.frame = CGRect(x: 14, y: fb.height - 30, width: fb.width - 28, height: 18)
        let titleH = min(frontTitleLabel.sizeThatFits(CGSize(width: fb.width - 28, height: 60)).height, 56)
        frontTitleLabel.frame = CGRect(x: 14, y: frontMetaLabel.frame.minY - titleH - 4, width: fb.width - 28, height: titleH)

        // Layout Back Face
        let bb = backFaceView.bounds
        let pad: CGFloat = 16
        let innerW = max(bb.width - pad * 2, 100)
        backTopBar.frame = CGRect(x: pad, y: 14, width: innerW, height: 26)
        backScoreLabel.frame = CGRect(x: pad, y: backTopBar.frame.maxY + 8, width: 112, height: 42)
        backCertLabel.frame = CGRect(x: backScoreLabel.frame.maxX + 4, y: backScoreLabel.frame.midY - 10, width: max(innerW - 116, 60), height: 20)
        backMeterTrack.frame = CGRect(x: pad, y: backScoreLabel.frame.maxY + 6, width: innerW, height: 8)
        let freshPct: CGFloat = videos.isEmpty ? 0.92 : CGFloat(CuratedStageCopyHelper.freshPercent(for: videos[focusedIndex])) / 100.0
        backMeterFill.frame = CGRect(x: 0, y: 0, width: innerW * min(max(freshPct, 0.1), 1.0), height: 8)
        backAudienceLabel.frame = CGRect(x: pad, y: backMeterTrack.frame.maxY + 8, width: innerW, height: 18)

        let ctaH: CGFloat = 38
        backDetailButton.frame = CGRect(x: pad, y: bb.height - ctaH - 14, width: innerW, height: ctaH)
        backCastLabel.frame = CGRect(x: pad, y: backDetailButton.frame.minY - 22, width: innerW, height: 16)

        let quoteTop = backAudienceLabel.frame.maxY + 10
        let quoteH = max(backCastLabel.frame.minY - quoteTop - 8, 48)
        backQuoteCard.frame = CGRect(x: pad, y: quoteTop, width: innerW, height: quoteH)
        backQuoteIcon.frame = CGRect(x: 12, y: 10, width: 16, height: 16)
        backQuoteLabel.frame = CGRect(x: 12, y: 30, width: max(innerW - 24, 60), height: max(quoteH - 38, 16))
    }

    // MARK: - Gestures & Actions

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === swipePanGesture {
            let startX = gestureRecognizer.location(in: self).x
            if startX < 28.0 { return false }
            let vel = swipePanGesture.velocity(in: self)
            return abs(vel.x) >= abs(vel.y) * 0.7
        }
        return true
    }

    func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        gestureRecognizer === twoFingerTwistGesture || otherGestureRecognizer === twoFingerTwistGesture
    }

    @objc private func handleToggleFlipTapped() {
        guard !isWallMode else { return }
        setFlipped(!isFlipped, animated: true)
    }

    @objc private func handleTwoFingerFlipGesture() {
        guard !isWallMode else { return }
        setFlipped(!isFlipped, animated: true)
    }

    @objc private func handleTwoFingerTwist(_ gesture: UIRotationGestureRecognizer) {
        guard !isWallMode else { return }
        switch gesture.state {
        case .began:
            twistCommitted = false
        case .changed:
            if !twistCommitted && abs(gesture.rotation) > 0.34 {
                twistCommitted = true
                setFlipped(!isFlipped, animated: true)
            }
        case .ended, .cancelled, .failed:
            twistCommitted = false
        default:
            break
        }
    }

    @objc private func handleCardPan(_ gesture: UIPanGestureRecognizer) {
        guard videos.count > 1 else { return }
        switch gesture.state {
        case .changed:
            let tx = gesture.translation(in: lightboxStage).x
            let damped = tx * 0.42
            var t = CATransform3DIdentity
            t = CATransform3DTranslate(t, damped, 0, 0)
            t = CATransform3DRotate(t, damped / 1400.0, 0, 0, 1)
            cardFlipHost.layer.transform = t
        case .ended, .cancelled, .failed:
            let tx = gesture.translation(in: lightboxStage).x
            let vx = gesture.velocity(in: lightboxStage).x
            UIView.animate(
                withDuration: 0.30,
                delay: 0,
                usingSpringWithDamping: 0.80,
                initialSpringVelocity: 0.4,
                options: [.allowUserInteraction],
                animations: { self.cardFlipHost.layer.transform = CATransform3DIdentity }
            )
            if (tx < -64 || vx < -420) && focusedIndex < videos.count - 1 {
                MarcoHaptics.selection()
                selectMovie(at: focusedIndex + 1, animated: true)
            } else if (tx > 64 || vx > 420) && focusedIndex > 0 {
                MarcoHaptics.selection()
                selectMovie(at: focusedIndex - 1, animated: true)
            }
        default:
            break
        }
    }

    @objc private func handleFrontCardTap() {
        guard focusedIndex < videos.count else { return }
        MarcoHaptics.selection()
        onSelectVideo?(videos[focusedIndex], frontPosterView)
    }

    @objc private func handleBackDetailTapped() {
        guard focusedIndex < videos.count else { return }
        MarcoHaptics.selection()
        onSelectVideo?(videos[focusedIndex], cardFlipHost)
    }

    // MARK: - 2-Column Critic Wall DataSource & Delegate

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        videos.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CriticWallCell.reuseId,
            for: indexPath
        ) as! CriticWallCell
        cell.configure(video: videos[indexPath.item])
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard indexPath.item < videos.count else { return }
        let size = bounds.size.width > 1 ? bounds.size : UIScreen.main.bounds.size
        PosterImageLoader.shared.preheatHighlightCard(
            video: videos[indexPath.item],
            headers: [:],
            tmdbApiKey: AppStateStore.shared.storage.tmdbApiKey(),
            isPrivate: false,
            preferPortrait: size.width <= size.height
        )
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < videos.count else { return }
        MarcoHaptics.selection()
        let cell = collectionView.cellForItem(at: indexPath) as? CriticWallCell
        onSelectVideo?(videos[indexPath.item], cell?.posterImageView)
    }
}

// MARK: - Stage 5: cn_variety (热门综艺) — CuratedVarietyTurntableStageView (聚光灯舞台转盘 + 氛围分区)

private final class CuratedVarietyTurntableStageView: UIView, CuratedSpatialStageView, UIGestureRecognizerDelegate {
    private enum GenreZone: Int, CaseIterable {
        case all = 0
        case reality = 1
        case talkShow = 2
        case music = 3
        case mystery = 4

        var title: String {
            switch self {
            case .all: return "全部"
            case .reality: return "真人秀"
            case .talkShow: return "脱口秀"
            case .music: return "音综"
            case .mystery: return "推理"
            }
        }

        var auraColor: UIColor {
            switch self {
            case .all: return UIColor(red: 0.75, green: 0.35, blue: 0.96, alpha: 1.0)
            case .reality: return UIColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 1.0)
            case .talkShow: return UIColor(red: 1.00, green: 0.50, blue: 0.26, alpha: 1.0)
            case .music: return UIColor(red: 0.92, green: 0.28, blue: 0.78, alpha: 1.0)
            case .mystery: return UIColor(red: 0.16, green: 0.86, blue: 0.62, alpha: 1.0)
            }
        }

        static func classify(_ video: CmsVideo) -> GenreZone {
            let haystack = "\(video.title) \(video.remarks) \(video.tag) \(video.description)"
            if ["音乐", "歌手", "舞台", "声生", "乐队", "说唱", "唱"].contains(where: { haystack.contains($0) }) {
                return .music
            }
            if ["推理", "悬疑", "侦探", "密室", "竞技", "奔跑", "探案"].contains(where: { haystack.contains($0) }) {
                return .mystery
            }
            if ["喜剧", "脱口秀", "喜人", "星期六", "毛雪汪", "访谈", "搞笑", "笑"].contains(where: { haystack.contains($0) }) {
                return .talkShow
            }
            if ["真人秀", "旅行", "出发", "花儿", "种地", "慢综", "生活", "向往"].contains(where: { haystack.contains($0) }) {
                return .reality
            }
            let bucket = abs(video.id.hashValue) % 4
            return GenreZone(rawValue: bucket + 1) ?? .reality
        }
    }

    private final class TurntableCardView: UIView {
        let posterImageView = UIImageView()
        private let genreBadge = UILabel()
        private let spotlightHalo = CALayer()
        var loadToken: PosterImageLoadToken?
        var loadedImage: UIImage?
        var loadedImageIsReal: Bool = false
        var videoId: String = ""

        override init(frame: CGRect) {
            super.init(frame: frame)
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOpacity = 0.55
            layer.shadowRadius = 18
            layer.shadowOffset = CGSize(width: 0, height: 10)

            posterImageView.contentMode = .scaleAspectFill
            posterImageView.clipsToBounds = true
            posterImageView.layer.cornerRadius = 18
            posterImageView.layer.cornerCurve = .continuous
            posterImageView.layer.borderWidth = 1.0
            posterImageView.layer.borderColor = UIColor.white.withAlphaComponent(0.26).cgColor
            addSubview(posterImageView)

            spotlightHalo.cornerRadius = 18
            spotlightHalo.cornerCurve = .continuous
            spotlightHalo.borderWidth = 1.6
            spotlightHalo.opacity = 0.0
            posterImageView.layer.addSublayer(spotlightHalo)

            genreBadge.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
            genreBadge.textColor = .white
            genreBadge.textAlignment = .center
            genreBadge.layer.cornerRadius = 8
            genreBadge.layer.cornerCurve = .continuous
            genreBadge.clipsToBounds = true
            posterImageView.addSubview(genreBadge)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            loadToken?.cancel()
        }

        func configure(video: CmsVideo, zone: GenreZone, onReady: @escaping (UIImage, Bool) -> Void) {
            loadToken?.cancel()
            videoId = video.id
            loadedImageIsReal = false
            genreBadge.text = "  \(zone.title)  "
            genreBadge.backgroundColor = zone.auraColor.withAlphaComponent(0.88)
            spotlightHalo.borderColor = zone.auraColor.withAlphaComponent(0.82).cgColor

            loadToken = CuratedStageCopyHelper.loadPoster(
                for: video,
                into: posterImageView,
                maxDimension: 960
            ) { [weak self] img, isReal in
                guard let self = self, self.videoId == video.id else { return }
                self.loadedImage = img
                self.loadedImageIsReal = isReal
                onReady(img, isReal)
            }
        }

        func applyLayout(size: CGSize, focusWeight: CGFloat) {
            bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
            posterImageView.frame = bounds
            spotlightHalo.frame = bounds
            spotlightHalo.opacity = Float(max(0.0, (focusWeight - 0.55) / 0.45))
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 18).cgPath
            let badgeW = min(max(genreBadge.sizeThatFits(CGSize(width: 90, height: 20)).width + 6, 46), size.width - 20)
            genreBadge.frame = CGRect(x: 10, y: 10, width: badgeW, height: 20)
        }
    }

    var stageIdentifier: String { "variety_turntable" }
    var onSelectVideo: ((CmsVideo, UIView?) -> Void)?
    var onFocusedVideoChanged: ((CmsVideo, UIImage?, Bool) -> Void)?

    var interactiveStateSummary: String {
        let zone = GenreZone.allCases[min(max(selectedGenreIndex, 0), GenreZone.allCases.count - 1)]
        return String(format: "cn_variety|genre=%@|zoom=%.2f|idx=%d", zone.title, spotlightZoom, focusedIndex)
    }

    private var allVideos: [CmsVideo] = []
    private var filteredVideos: [CmsVideo] = []
    private var selectedGenreIndex: Int = 0

    private var cardViews: [TurntableCardView] = []
    private var hitRects: [CGRect] = []
    private var dialOffset: CGFloat = 0.0
    private var dialVelocity: CGFloat = 0.0
    private var targetSnapOffset: CGFloat?
    private var focusedIndex: Int = 0
    private var isPanning: Bool = false

    private var spotlightZoom: CGFloat = 0.85
    private var pinchStartZoom: CGFloat = 0.85

    private let genreStrip = SpatialCapsuleStripView()
    private let turntableStage = UIView()
    private let spotlightConeLayer = CAGradientLayer()
    private let spotlightConeMask = CAShapeLayer()
    private let turntableArcGuideLayer = CAShapeLayer()

    private let captionStack = UIStackView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let castLabel = UILabel()

    private var panGesture: UIPanGestureRecognizer!
    private var tapGesture: UITapGestureRecognizer!
    private var displayLink: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        displayLink?.invalidate()
    }

    private func setup() {
        backgroundColor = .clear
        clipsToBounds = false
        accessibilityIdentifier = "marco.curated.stage.variety_turntable"

        let zones = GenreZone.allCases
        genreStrip.configure(
            titles: zones.map(\.title),
            accents: zones.map(\.auraColor),
            selectedIndex: 0
        )
        genreStrip.onSelectIndex = { [weak self] idx in
            self?.selectGenre(index: idx, animated: true)
        }
        addSubview(genreStrip)

        turntableStage.backgroundColor = .clear
        turntableStage.clipsToBounds = true
        addSubview(turntableStage)

        // Overhead theatrical spotlight cone illuminating the 12 o'clock upright variety show card
        spotlightConeLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        spotlightConeLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        spotlightConeLayer.locations = [0.0, 0.48, 1.0]
        spotlightConeLayer.mask = spotlightConeMask
        turntableStage.layer.addSublayer(spotlightConeLayer)

        // Subtle curved stage turntable guide arc & center 12 o'clock notch
        turntableArcGuideLayer.fillColor = UIColor.clear.cgColor
        turntableArcGuideLayer.strokeColor = UIColor.white.withAlphaComponent(0.16).cgColor
        turntableArcGuideLayer.lineWidth = 1.0
        turntableStage.layer.addSublayer(turntableArcGuideLayer)

        captionStack.axis = .vertical
        captionStack.alignment = .center
        captionStack.spacing = 4
        captionStack.isUserInteractionEnabled = false
        addSubview(captionStack)

        titleLabel.font = UIFont.systemFont(ofSize: 22, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = MarcoTypography.monospacedDigits(size: 12.5, weight: .semibold, textStyle: .footnote)
        metaLabel.textColor = MarcoColors.ratingGold
        metaLabel.textAlignment = .center

        castLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        castLabel.textColor = UIColor.white.withAlphaComponent(0.70)
        castLabel.textAlignment = .center
        castLabel.numberOfLines = 1
        castLabel.lineBreakMode = .byTruncatingTail

        captionStack.addArrangedSubview(titleLabel)
        captionStack.addArrangedSubview(metaLabel)
        captionStack.addArrangedSubview(castLabel)

        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.maximumNumberOfTouches = 1
        panGesture.delegate = self
        turntableStage.addGestureRecognizer(panGesture)

        tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        turntableStage.addGestureRecognizer(tapGesture)

        updateSpotlightTint()
    }

    func updateVideos(_ videos: [CmsVideo]) {
        allVideos = videos
        applyGenreFilter(animated: false)
    }

    private func selectGenre(index: Int, animated: Bool) {
        selectedGenreIndex = min(max(index, 0), GenreZone.allCases.count - 1)
        genreStrip.select(index: selectedGenreIndex)
        updateSpotlightTint()
        applyGenreFilter(animated: animated)
    }

    private func updateSpotlightTint() {
        let zone = GenreZone.allCases[min(max(selectedGenreIndex, 0), GenreZone.allCases.count - 1)]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spotlightConeLayer.colors = [
            zone.auraColor.withAlphaComponent(0.32).cgColor,
            zone.auraColor.withAlphaComponent(0.12).cgColor,
            UIColor.clear.cgColor,
        ]
        CATransaction.commit()
    }

    private func applyGenreFilter(animated: Bool) {
        let zone = GenreZone.allCases[selectedGenreIndex]
        if zone == .all {
            filteredVideos = allVideos
        } else {
            let hits = allVideos.filter { GenreZone.classify($0) == zone }
            filteredVideos = hits.isEmpty ? allVideos : hits
        }

        for card in cardViews {
            card.removeFromSuperview()
        }
        cardViews.removeAll()
        hitRects = Array(repeating: .zero, count: filteredVideos.count)

        for (idx, video) in filteredVideos.enumerated() {
            let card = TurntableCardView()
            let cardZone = GenreZone.classify(video)
            card.configure(video: video, zone: cardZone) { [weak self] img, isReal in
                guard let self = self, idx == self.focusedIndex, idx < self.filteredVideos.count else { return }
                self.onFocusedVideoChanged?(self.filteredVideos[idx], img, isReal)
            }
            turntableStage.addSubview(card)
            cardViews.append(card)
        }

        focusedIndex = 0
        dialOffset = 0
        dialVelocity = 0
        targetSnapOffset = nil
        updateCaption()
        notifyFocusedVideo()

        if animated && !UIAccessibility.isReduceMotionEnabled {
            turntableStage.alpha = 0.0
            layoutTurntable()
            UIView.animate(withDuration: 0.26, delay: 0, options: [.curveEaseOut]) {
                self.turntableStage.alpha = 1.0
            }
        } else {
            layoutTurntable()
        }
    }

    func applyPinchGesture(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            pinchStartZoom = spotlightZoom
        case .changed:
            let next = min(max(pinchStartZoom * gesture.scale, 0.85), 1.18)
            spotlightZoom = next
            layoutTurntable()
        default:
            break
        }
    }

    func applyPinchForTesting(scale: CGFloat) {
        let next = min(max(spotlightZoom * scale, 0.85), 1.18)
        spotlightZoom = abs(next - spotlightZoom) < 0.01 ? (spotlightZoom > 1.0 ? 0.90 : 1.15) : next
        layoutTurntable()
    }

    func triggerCreativeGestureForTesting() {
        let next = (selectedGenreIndex + 1) % GenreZone.allCases.count
        MarcoHaptics.selection()
        selectGenre(index: next, animated: false)
    }

    func pauseAnimations() {
        displayLink?.isPaused = true
        lastTimestamp = 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 1, b.height > 1 else { return }

        let stripH: CGFloat = 34
        genreStrip.frame = CGRect(x: 0, y: 2, width: b.width, height: stripH)

        let isCompactV = b.height < 360
        let captionH: CGFloat = isCompactV ? 56 : 78
        let stageTop = genreStrip.frame.maxY + 4
        let stageH = max(b.height - stageTop - captionH - 4, 130)
        turntableStage.frame = CGRect(x: 0, y: stageTop, width: b.width, height: stageH)

        captionStack.frame = CGRect(
            x: 20,
            y: turntableStage.frame.maxY + 2,
            width: max(b.width - 40, 120),
            height: captionH
        )
        castLabel.isHidden = isCompactV
        layoutTurntable()
    }

    private func layoutTurntable() {
        let sb = turntableStage.bounds
        guard sb.width > 1, sb.height > 1 else { return }

        let isCompactV = sb.height < 210
        let maxCardH = max(sb.height * (isCompactV ? 0.78 : 0.70), 104)
        let idealW = min(sb.width * 0.44 * spotlightZoom, 214)
        let unclampedH = round(idealW * 1.38)
        let cardH = min(unclampedH, maxCardH)
        let cardW = (cardH < unclampedH) ? round(cardH / 1.38) : idealW
        let cardSize = CGSize(width: max(cardW, 82), height: max(cardH, 104))

        // Lower-semicircle turntable arc geometry: 12 o'clock apex holds focused show 100% upright
        let arcRadius = max(sb.width * 0.84, 290.0)
        let apexY = sb.midY - (isCompactV ? 2.0 : 8.0)
        let pivotCenter = CGPoint(x: sb.midX, y: apexY + arcRadius)
        let angleStep: CGFloat = min(max((cardSize.width * 0.96) / arcRadius, 0.24), 0.46)

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Overhead spotlight cone descending onto the 12 o'clock position
        spotlightConeLayer.frame = sb
        let conePath = UIBezierPath()
        conePath.move(to: CGPoint(x: sb.midX - 28, y: 0))
        conePath.addLine(to: CGPoint(x: sb.midX + 28, y: 0))
        conePath.addLine(to: CGPoint(x: sb.midX + cardSize.width * 0.98, y: sb.height))
        conePath.addLine(to: CGPoint(x: sb.midX - cardSize.width * 0.98, y: sb.height))
        conePath.close()
        spotlightConeMask.frame = sb
        spotlightConeMask.path = conePath.cgPath

        // Subtle curved stage rail guide below cards
        let guideRadius = arcRadius - cardSize.height * 0.56
        let guidePath = UIBezierPath(
            arcCenter: pivotCenter,
            radius: max(guideRadius, 40),
            startAngle: -.pi * 0.5 - 0.56,
            endAngle: -.pi * 0.5 + 0.56,
            clockwise: true
        )
        turntableArcGuideLayer.frame = sb
        turntableArcGuideLayer.path = guidePath.cgPath

        guard !cardViews.isEmpty else {
            CATransaction.commit()
            return
        }
        if hitRects.count != cardViews.count {
            hitRects = Array(repeating: .zero, count: cardViews.count)
        }

        for (idx, card) in cardViews.enumerated() {
            let rel = CGFloat(idx) - dialOffset
            let absRel = abs(rel)
            if absRel > 3.2 {
                card.isHidden = true
                hitRects[idx] = .zero
                continue
            }
            card.isHidden = false

            let focusWeight = exp(-(rel * rel) / 0.30)
            let theta = rel * angleStep
            let x = pivotCenter.x + sin(theta) * arcRadius
            let y = pivotCenter.y - cos(theta) * arcRadius
            let scale = max(0.56, (1.0 - absRel * 0.14) * (1.0 + focusWeight * 0.06))
            // Strict 0 deg upright at 12 o'clock (rel == 0), gentle symmetrical tangent tilt on turntable flanks
            let tangentAngle = theta * 0.58 * (1.0 - focusWeight)

            card.transform = .identity
            card.applyLayout(size: cardSize, focusWeight: focusWeight)
            card.center = CGPoint(x: x, y: y)
            card.transform = CGAffineTransform(rotationAngle: tangentAngle).scaledBy(x: scale, y: scale)
            card.layer.zPosition = focusWeight * 100.0 - absRel * 18.0
            card.alpha = max(0.22, 0.36 + focusWeight * 0.64)

            let hitW = cardSize.width * scale
            let hitH = cardSize.height * scale
            hitRects[idx] = CGRect(x: x - hitW * 0.5, y: y - hitH * 0.5, width: hitW, height: hitH)
        }

        CATransaction.commit()
    }

    private func updateCaption() {
        guard !filteredVideos.isEmpty else {
            titleLabel.text = "热门综艺"
            metaLabel.text = "正在点亮舞台聚光灯…"
            castLabel.text = ""
            return
        }
        let idx = min(max(focusedIndex, 0), filteredVideos.count - 1)
        let video = filteredVideos[idx]
        titleLabel.text = video.title
        let zone = GenreZone.classify(video)
        let score = CuratedStageCopyHelper.ratingText(for: video) ?? "热播"
        metaLabel.text = "\(zone.title) · \(score) · \(idx + 1)/\(filteredVideos.count)"
        castLabel.text = video.actor.isEmpty ? CuratedStageCopyHelper.conciseMeta(for: video) : "嘉宾：\(video.actor)"
    }

    private func notifyFocusedVideo() {
        guard focusedIndex >= 0 && focusedIndex < filteredVideos.count else { return }
        let video = filteredVideos[focusedIndex]
        let card = focusedIndex < cardViews.count ? cardViews[focusedIndex] : nil
        onFocusedVideoChanged?(video, card?.loadedImage, card?.loadedImageIsReal ?? false)
    }

    // MARK: - Gestures & 120Hz Turntable Physics

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === panGesture {
            let startX = gestureRecognizer.location(in: self).x
            if startX < 28.0 { return false }
            let vel = panGesture.velocity(in: self)
            return abs(vel.x) >= abs(vel.y) * 0.6
        }
        return true
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard !filteredVideos.isEmpty else { return }
        let maxIdx = CGFloat(max(0, filteredVideos.count - 1))
        let dragSpan = max(turntableStage.bounds.width * 0.42, 130.0)

        switch gesture.state {
        case .began:
            isPanning = true
            dialVelocity = 0
            targetSnapOffset = nil
            pauseAnimations()
        case .changed:
            let tx = gesture.translation(in: turntableStage).x
            gesture.setTranslation(.zero, in: turntableStage)
            var next = dialOffset - tx / dragSpan
            if next < 0 {
                next *= 0.34
            } else if next > maxIdx {
                next = maxIdx + (next - maxIdx) * 0.34
            }
            dialOffset = next
            syncFocusedIndex(haptic: true)
            layoutTurntable()
        case .ended, .cancelled, .failed:
            isPanning = false
            let vx = gesture.velocity(in: turntableStage).x
            dialVelocity = min(max(-vx / dragSpan, -10.0), 10.0)
            if abs(dialVelocity) < 0.45 {
                dialVelocity = 0
                targetSnapOffset = min(max(round(dialOffset), 0), maxIdx)
            }
            ensureDisplayLink()
        default:
            break
        }
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard !filteredVideos.isEmpty else { return }
        let pt = gesture.location(in: turntableStage)

        var bestIdx: Int?
        var highestZ: CGFloat = -CGFloat.greatestFiniteMagnitude
        for idx in 0..<min(hitRects.count, cardViews.count) {
            guard !cardViews[idx].isHidden else { continue }
            if hitRects[idx].contains(pt) {
                let z = cardViews[idx].layer.zPosition
                if z > highestZ {
                    highestZ = z
                    bestIdx = idx
                }
            }
        }
        guard let hitIdx = bestIdx else { return }
        MarcoHaptics.selection()
        if hitIdx == focusedIndex {
            onSelectVideo?(filteredVideos[hitIdx], cardViews[hitIdx].posterImageView)
        } else {
            dialVelocity = 0
            targetSnapOffset = CGFloat(hitIdx)
            ensureDisplayLink()
        }
    }

    private func syncFocusedIndex(haptic: Bool) {
        guard !filteredVideos.isEmpty else { return }
        let nearest = min(max(Int(round(dialOffset)), 0), filteredVideos.count - 1)
        guard nearest != focusedIndex else { return }
        focusedIndex = nearest
        if haptic { MarcoHaptics.selection() }
        updateCaption()
        notifyFocusedVideo()
    }

    private func ensureDisplayLink() {
        if displayLink == nil {
            let proxy = SpatialStageDisplayLinkProxy { [weak self] link in
                self?.stepDisplayLink(link)
            }
            let link = CADisplayLink(target: proxy, selector: #selector(SpatialStageDisplayLinkProxy.tick(_:)))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        lastTimestamp = 0
        displayLink?.isPaused = false
    }

    private func stepDisplayLink(_ link: CADisplayLink) {
        guard !filteredVideos.isEmpty else {
            pauseAnimations()
            return
        }
        let dt: CGFloat = lastTimestamp > 0
            ? CGFloat(min(max(link.timestamp - lastTimestamp, 1.0 / 240.0), 1.0 / 30.0))
            : (1.0 / 120.0)
        lastTimestamp = link.timestamp
        let maxIdx = CGFloat(max(0, filteredVideos.count - 1))

        if !isPanning {
            if let snap = targetSnapOffset {
                let diff = snap - dialOffset
                if abs(diff) < 0.002 {
                    dialOffset = snap
                    targetSnapOffset = nil
                    dialVelocity = 0
                } else {
                    dialOffset += diff * (1.0 - exp(-13.0 * dt))
                }
            } else {
                dialOffset += dialVelocity * dt
                dialVelocity *= pow(0.05, dt)
                if dialOffset < 0 {
                    dialOffset += (0 - dialOffset) * (1.0 - exp(-16.0 * dt))
                    dialVelocity *= 0.6
                } else if dialOffset > maxIdx {
                    dialOffset += (maxIdx - dialOffset) * (1.0 - exp(-16.0 * dt))
                    dialVelocity *= 0.6
                }
                if abs(dialVelocity) < 0.35 {
                    dialVelocity = 0
                    targetSnapOffset = min(max(round(dialOffset), 0), maxIdx)
                }
            }
        }

        syncFocusedIndex(haptic: true)
        layoutTurntable()

        if !isPanning && targetSnapOffset == nil && abs(dialVelocity) < 0.005 {
            pauseAnimations()
        }
    }
}

// MARK: - CuratedPosterWallViewController (V6 Spatial Discovery Host)

/// Immersive dark-cinema spatial discovery showcase hosting all 5 curated topics with zero plain grid fallback:
/// - Transparent floating top chrome (`40×40` frosted glass `<` back button + frosted glass topic switcher `UIMenu`)
/// - Dynamic full-bleed center-card ambient glow driven by the focused poster's dominant color
/// - 5 orderly, tactile 120Hz spatial stage views (`imax_arc`, `hardcover_deck`, `gold_chronicle`, `rotten_lightbox`, `variety_turntable`)
public final class CuratedPosterWallViewController: UIViewController, UIGestureRecognizerDelegate {
    private static let cinemaCanvasColor = UIColor(red: 0.035, green: 0.040, blue: 0.058, alpha: 1.0)

    private let store: AppStateStore
    private let initialPresetId: String
    private let customTitle: String?
    private let customSubtitle: String?
    private let injectedVideos: [CmsVideo]?

    public var onRequestSearch: ((String) -> Void)?
    public private(set) var activePresetId: String

    // MARK: - Chrome, Glow & Stage Host

    private let ambientGlowView = AmbientGlowView()
    private let topFeatherView = UIView()
    private let topFeatherLayer = CAGradientLayer()

    private let stageHostContainer = UIView()
    private var stageDefaultConstraints: [NSLayoutConstraint] = []
    private var stageTopConstraint: NSLayoutConstraint?
    private var stageLeadingConstraint: NSLayoutConstraint?
    private var stageTrailingConstraint: NSLayoutConstraint?
    private var stageBottomConstraint: NSLayoutConstraint?
    private var stageDuoConstraints: [NSLayoutConstraint] = []
    private var stageDuoTopConstraint: NSLayoutConstraint?
    private var stageDuoLeadingConstraint: NSLayoutConstraint?
    private var stageDuoTrailingConstraint: NSLayoutConstraint?
    private var stageDuoBottomConstraint: NSLayoutConstraint?

    private let topChromeContainer = CuratedChromePassthroughView()
    private let backGlassButton = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let backIconView = UIImageView()

    private let topicMenuButton = UIButton(type: .custom)
    private let topicMenuGlass = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let topicMenuStack = UIStackView()
    private let topicMenuTitleLabel = UILabel()
    private let topicMenuChevron = UIImageView()

    // V23 Duo vertical Liquid Glass rail (`56/52pt` width locked to `48pt` camera axis, lower-biased `0.62/0.58`)
    private let curatedVerticalRailSurface = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 26, isInteractive: true)
    private let curatedVerticalRailStack = UIStackView()
    private let curatedVerticalTopicButton = UIButton(type: .custom)
    private let curatedVerticalSearchButton = UIButton(type: .custom)
    private let curatedVerticalRefreshButton = UIButton(type: .custom)
    private var curatedVerticalRailButtonSizeConstraints: [NSLayoutConstraint] = []
    private var curatedVerticalRailTopConstraint: NSLayoutConstraint?
    private var curatedVerticalRailLeadingConstraint: NSLayoutConstraint?
    private var curatedVerticalRailTrailingConstraint: NSLayoutConstraint?
    private var curatedVerticalRailWidthConstraint: NSLayoutConstraint?

    private let captionStack = UIStackView()
    private let headerTitleLabel = UILabel()
    private let headerSubtitleLabel = UILabel()
    private var topChromeStandardConstraints: [NSLayoutConstraint] = []
    private var topChromeDuoConstraints: [NSLayoutConstraint] = []
    private var backStandardConstraints: [NSLayoutConstraint] = []
    private var backDuoCenterYConstraint: NSLayoutConstraint?
    private var backDuoLeadingConstraint: NSLayoutConstraint?
    private var backWidthConstraint: NSLayoutConstraint?
    private var backHeightConstraint: NSLayoutConstraint?
    private var topicStandardConstraints: [NSLayoutConstraint] = []
    private var topicDuoCenterYConstraint: NSLayoutConstraint?
    private var topicDuoTrailingConstraint: NSLayoutConstraint?
    private var captionRegularConstraints: [NSLayoutConstraint] = []
    private var captionCompactLandscapeConstraints: [NSLayoutConstraint] = []
    private var captionDuoTopConstraint: NSLayoutConstraint?
    private var captionDuoLeadingConstraint: NSLayoutConstraint?
    private var captionDuoTrailingConstraint: NSLayoutConstraint?
    private var captionDuoCenterXConstraint: NSLayoutConstraint?
    private var lastLayoutWasCompactVertical: Bool?
    private var lastLayoutWasRegularHorizontal: Bool?
    private var lastCuratedPostureKey: String = ""

    // MARK: - Spatial Stage Cache & Multi-Touch Gestures

    private var stageByTopicId: [String: CuratedSpatialStageView] = [:]
    private var activeStageView: CuratedSpatialStageView?

    private var stagePinchGesture: UIPinchGestureRecognizer!
    private var stageThreeFingerTapGesture: UITapGestureRecognizer!
    private var stageThreeFingerSwipeLeft: UISwipeGestureRecognizer!
    private var stageThreeFingerSwipeRight: UISwipeGestureRecognizer!

    private var videosByPreset: [String: [CmsVideo]] = [:]
    private var dominantColorByVideoId: [String: UIColor] = [:]
    private var activeFocusedVideoId: String?
    private var lastPreheatedFocusedVideoId: String?
    private var loadTask: Task<Void, Never>?

    // MARK: - Testing & QA Compatibility Hooks (V5 + V6 + V23)

    public var has3DHelixEntryForTesting: Bool { false }

    public var hasPlainGridFallbackForTesting: Bool { false }

    public var activeSpatialStageIdentifierForTesting: String {
        activeStageView?.stageIdentifier ?? CuratedTopicDescriptor.descriptor(for: activePresetId).stageIdentifier
    }

    public var topicMenuButtonForTesting: UIButton {
        topicMenuButton
    }

    public var curatedVerticalRailSurfaceForTesting: UIView {
        curatedVerticalRailSurface
    }

    public var backGlassButtonFrameForTesting: CGRect {
        backGlassButton.convert(backGlassButton.bounds, to: view)
    }

    public var captionStackFrameForTesting: CGRect {
        captionStack.convert(captionStack.bounds, to: view)
    }

    public var registeredMultiTouchGesturesForTesting: [UIGestureRecognizer] {
        var list: [UIGestureRecognizer] = []
        if let g = stagePinchGesture { list.append(g) }
        if let g = stageThreeFingerTapGesture { list.append(g) }
        if let g = stageThreeFingerSwipeLeft { list.append(g) }
        if let g = stageThreeFingerSwipeRight { list.append(g) }
        return list
    }

    public var activeTopicInteractiveStateForTesting: String {
        activeStageView?.interactiveStateSummary ?? "\(activePresetId)|stage=\(activeSpatialStageIdentifierForTesting)"
    }

    public func switchPresetForTesting(_ presetId: String) {
        let normalized = CuratedTopicDescriptor.normalize(presetId)
        activePresetId = normalized
        if isViewLoaded {
            mountStage(for: normalized, animated: false)
            view.setNeedsLayout()
            view.layoutIfNeeded()
        }
    }

    public func applyTwoFingerPinchForTesting(scale: CGFloat) {
        activeStageView?.applyPinchForTesting(scale: scale)
    }

    public var hardcoverDeckStageForTesting: CuratedHardcoverDeckStageView? {
        if let active = activeStageView as? CuratedHardcoverDeckStageView {
            return active
        }
        return stageByTopicId["cn_hot"] as? CuratedHardcoverDeckStageView
    }

    public func triggerThreeFingerCreativeGestureForTesting() {
        activeStageView?.triggerCreativeGestureForTesting()
    }

    public override var preferredStatusBarStyle: UIStatusBarStyle {
        .lightContent
    }

    // MARK: - Initializers

    public init(
        store: AppStateStore = .shared,
        initialPresetId: String? = nil,
        customTitle: String? = nil,
        customSubtitle: String? = nil,
        initialVideos: [CmsVideo]? = nil
    ) {
        self.store = store
        let normalized = CuratedTopicDescriptor.normalize(initialPresetId)
        self.initialPresetId = normalized
        self.activePresetId = normalized
        self.customTitle = customTitle
        self.customSubtitle = customSubtitle
        self.injectedVideos = initialVideos
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
        activeStageView?.pauseAnimations()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = Self.cinemaCanvasColor

        setupHierarchy()
        setupMultiTouchGestures()
        hydrateImmediateData()
        mountStage(for: activePresetId, animated: false)
        refreshLiveIfNeeded(force: false)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStateChanged),
            name: .marcoStateDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleDevicePostureDidChange),
            name: .marcoDevicePostureDidChange,
            object: nil
        )
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        marcoRootCoordinator?.setDockOwner(.curated, animated: animated)
        updateLayoutMetricsForTraits(force: true)
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        activeStageView?.pauseAnimations()
        if isMovingFromParent {
            marcoRootCoordinator?.setDockOwner(.home, animated: animated)
        }
    }

    public override func updateViewConstraints() {
        MarcoFormFactorPostureCoordinator.shared.touchReservedRegionsForUIKitTracking(on: view)
        super.updateViewConstraints()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topFeatherLayer.frame = topFeatherView.bounds
        CATransaction.commit()
        updateLayoutMetricsForTraits(force: false)
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateLayoutMetricsForTraits(targetSize: view.bounds.size, force: false)
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            updateLayoutMetricsForTraits(force: true)
        }
    }

    public override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        guard isViewLoaded else { return }
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.updateLayoutMetricsForTraits(targetSize: size, force: true)
            self.view.layoutIfNeeded()
        }) { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.updateLayoutMetricsForTraits(force: true)
        }
    }

    @objc private func handleDevicePostureDidChange() {
        guard isViewLoaded else { return }
        updateLayoutMetricsForTraits(force: true)
    }

    // MARK: - Hierarchy Setup (Transparent Immersive Top Chrome + Full-Bleed Dynamic Glow)

    private func setupHierarchy() {
        // Layer 0: Full-bleed dynamic center-card ambient glow
        ambientGlowView.translatesAutoresizingMaskIntoConstraints = false
        ambientGlowView.layer.zPosition = -900
        ambientGlowView.configureStudioRadialBackdrop(animated: false)
        view.addSubview(ambientGlowView)

        // Layer 1: Spatial stage container (mounts 1 of 5 bespoke orderly stage views)
        stageHostContainer.translatesAutoresizingMaskIntoConstraints = false
        stageHostContainer.backgroundColor = .clear
        stageHostContainer.clipsToBounds = false
        stageHostContainer.accessibilityIdentifier = "marco.curated.stage_host"
        view.addSubview(stageHostContainer)

        // Layer 2: Soft borderless top-edge feather (zero box, zero blur bar)
        topFeatherView.translatesAutoresizingMaskIntoConstraints = false
        topFeatherView.backgroundColor = .clear
        topFeatherView.isUserInteractionEnabled = false
        topFeatherView.layer.zPosition = 200
        topFeatherLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topFeatherLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topFeatherLayer.locations = [0.0, 0.60, 1.0]
        topFeatherLayer.colors = [
            Self.cinemaCanvasColor.withAlphaComponent(0.78).cgColor,
            Self.cinemaCanvasColor.withAlphaComponent(0.28).cgColor,
            Self.cinemaCanvasColor.withAlphaComponent(0.0).cgColor,
        ]
        topFeatherView.layer.addSublayer(topFeatherLayer)
        view.addSubview(topFeatherView)

        // Layer 3: Transparent Floating Top Chrome
        topChromeContainer.translatesAutoresizingMaskIntoConstraints = false
        topChromeContainer.backgroundColor = .clear
        topChromeContainer.layer.zPosition = 260
        view.addSubview(topChromeContainer)

        // Top-Left: Floating frosted glass `<` back button (40pt standard / 48 or 44pt calibrated on Duo)
        backGlassButton.translatesAutoresizingMaskIntoConstraints = false
        backGlassButton.overrideUserInterfaceStyle = .dark
        backGlassButton.isAccessibilityElement = true
        backGlassButton.accessibilityTraits = .button
        backGlassButton.accessibilityLabel = "返回"
        backGlassButton.accessibilityIdentifier = "marco.curated.back"
        let backTap = UITapGestureRecognizer(target: self, action: #selector(handleBackTapped))
        backGlassButton.addGestureRecognizer(backTap)
        topChromeContainer.addSubview(backGlassButton)

        backIconView.translatesAutoresizingMaskIntoConstraints = false
        backIconView.image = MarcoSymbols.image("chevron.backward", pointSize: 16, weight: .semibold)?
            .withRenderingMode(.alwaysTemplate)
        backIconView.tintColor = .white
        backIconView.contentMode = .scaleAspectFit
        backIconView.isUserInteractionEnabled = false
        backGlassButton.contentView.addSubview(backIconView)

        // Top-Right: Sleek frosted glass topic switcher capsule UIButton with native UIMenu
        topicMenuButton.translatesAutoresizingMaskIntoConstraints = false
        topicMenuButton.backgroundColor = .clear
        topicMenuButton.showsMenuAsPrimaryAction = true
        topicMenuButton.accessibilityIdentifier = "marco.curated.topic_menu"
        topicMenuButton.accessibilityLabel = "切换精选专题"
        topChromeContainer.addSubview(topicMenuButton)

        topicMenuGlass.translatesAutoresizingMaskIntoConstraints = false
        topicMenuGlass.overrideUserInterfaceStyle = .dark
        topicMenuGlass.isUserInteractionEnabled = false
        topicMenuButton.addSubview(topicMenuGlass)

        topicMenuStack.translatesAutoresizingMaskIntoConstraints = false
        topicMenuStack.axis = .horizontal
        topicMenuStack.alignment = .center
        topicMenuStack.spacing = 6
        topicMenuStack.isUserInteractionEnabled = false
        topicMenuGlass.contentView.addSubview(topicMenuStack)

        topicMenuTitleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        topicMenuTitleLabel.textColor = .white
        topicMenuTitleLabel.numberOfLines = 1
        topicMenuTitleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        topicMenuChevron.translatesAutoresizingMaskIntoConstraints = false
        topicMenuChevron.image = MarcoSymbols.image("chevron.up.chevron.down", pointSize: 11, weight: .bold)?
            .withRenderingMode(.alwaysTemplate)
        topicMenuChevron.tintColor = UIColor.white.withAlphaComponent(0.76)
        topicMenuChevron.contentMode = .scaleAspectFit

        topicMenuStack.addArrangedSubview(topicMenuTitleLabel)
        topicMenuStack.addArrangedSubview(topicMenuChevron)

        // Layer 4: V23 Duo vertical Liquid Glass rail (`56/52pt`, locked to `48pt` camera axis, lower-biased)
        curatedVerticalRailSurface.translatesAutoresizingMaskIntoConstraints = false
        curatedVerticalRailSurface.overrideUserInterfaceStyle = .dark
        curatedVerticalRailSurface.layer.zPosition = 280
        curatedVerticalRailSurface.isHidden = true
        curatedVerticalRailSurface.accessibilityIdentifier = "marco.curated.vertical_rail"
        view.addSubview(curatedVerticalRailSurface)

        curatedVerticalRailStack.translatesAutoresizingMaskIntoConstraints = false
        curatedVerticalRailStack.axis = .vertical
        curatedVerticalRailStack.alignment = .center
        curatedVerticalRailStack.distribution = .equalSpacing
        curatedVerticalRailStack.spacing = 4
        curatedVerticalRailSurface.contentView.addSubview(curatedVerticalRailStack)

        configureVerticalRailButton(
            curatedVerticalTopicButton,
            symbolName: "square.stack.3d.up.fill",
            accessibilityLabel: "切换精选专题",
            accessibilityIdentifier: "marco.curated.vertical_rail.topic",
            action: nil,
            isMenuPrimaryAction: true
        )
        configureVerticalRailButton(
            curatedVerticalSearchButton,
            symbolName: "magnifyingglass",
            accessibilityLabel: "搜索影片",
            accessibilityIdentifier: "marco.curated.vertical_rail.search",
            action: #selector(handleVerticalRailSearchTapped),
            isMenuPrimaryAction: false
        )
        configureVerticalRailButton(
            curatedVerticalRefreshButton,
            symbolName: "arrow.clockwise",
            accessibilityLabel: "刷新专题",
            accessibilityIdentifier: "marco.curated.vertical_rail.refresh",
            action: #selector(handleVerticalRailRefreshTapped),
            isMenuPrimaryAction: false
        )
        for btn in [curatedVerticalTopicButton, curatedVerticalSearchButton, curatedVerticalRefreshButton] {
            curatedVerticalRailStack.addArrangedSubview(btn)
        }

        // Subtle floating title + subtitle caption (zero background box)
        captionStack.translatesAutoresizingMaskIntoConstraints = false
        captionStack.axis = .vertical
        captionStack.alignment = .center
        captionStack.spacing = 2
        captionStack.isUserInteractionEnabled = false
        topChromeContainer.addSubview(captionStack)

        headerTitleLabel.font = UIFont.systemFont(ofSize: 20, weight: .bold)
        headerTitleLabel.textColor = .white
        headerTitleLabel.textAlignment = .center
        headerTitleLabel.numberOfLines = 1
        headerTitleLabel.lineBreakMode = .byTruncatingTail
        headerTitleLabel.layer.shadowColor = UIColor.black.cgColor
        headerTitleLabel.layer.shadowOpacity = 0.65
        headerTitleLabel.layer.shadowOffset = CGSize(width: 0, height: 2)
        headerTitleLabel.layer.shadowRadius = 8

        headerSubtitleLabel.font = UIFont.systemFont(ofSize: 12, weight: .medium)
        headerSubtitleLabel.textColor = UIColor.white.withAlphaComponent(0.64)
        headerSubtitleLabel.textAlignment = .center
        headerSubtitleLabel.numberOfLines = 1
        headerSubtitleLabel.lineBreakMode = .byTruncatingTail

        captionStack.addArrangedSubview(headerTitleLabel)
        captionStack.addArrangedSubview(headerSubtitleLabel)

        let topConstraint = stageHostContainer.topAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.topAnchor,
            constant: 102
        )
        let stageLead = stageHostContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor)
        let stageTrail = stageHostContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor)
        let bottomConstraint = stageHostContainer.bottomAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.bottomAnchor,
            constant: -72
        )
        stageTopConstraint = topConstraint
        stageLeadingConstraint = stageLead
        stageTrailingConstraint = stageTrail
        stageBottomConstraint = bottomConstraint
        stageDefaultConstraints = [topConstraint, stageLead, stageTrail, bottomConstraint]

        let duoTop = stageHostContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 124)
        let duoLead = stageHostContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let duoTrail = stageHostContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        let duoBottom = stageHostContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -16)
        stageDuoTopConstraint = duoTop
        stageDuoLeadingConstraint = duoLead
        stageDuoTrailingConstraint = duoTrail
        stageDuoBottomConstraint = duoBottom
        stageDuoConstraints = [duoTop, duoLead, duoTrail, duoBottom]

        topChromeStandardConstraints = [
            topChromeContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            topChromeContainer.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            topChromeContainer.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            topChromeContainer.heightAnchor.constraint(equalToConstant: 104),
        ]
        topChromeDuoConstraints = [
            topChromeContainer.topAnchor.constraint(equalTo: view.topAnchor),
            topChromeContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topChromeContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topChromeContainer.heightAnchor.constraint(equalToConstant: 168),
        ]

        let backW = backGlassButton.widthAnchor.constraint(equalToConstant: 40)
        let backH = backGlassButton.heightAnchor.constraint(equalToConstant: 40)
        backWidthConstraint = backW
        backHeightConstraint = backH

        backStandardConstraints = [
            backGlassButton.topAnchor.constraint(equalTo: topChromeContainer.topAnchor, constant: 8),
            backGlassButton.leadingAnchor.constraint(equalTo: topChromeContainer.leadingAnchor, constant: 14),
        ]
        let backDuoCenterY = backGlassButton.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 43)
        let backDuoLeading = backGlassButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20)
        backDuoCenterYConstraint = backDuoCenterY
        backDuoLeadingConstraint = backDuoLeading

        topicStandardConstraints = [
            topicMenuButton.topAnchor.constraint(equalTo: topChromeContainer.topAnchor, constant: 8),
            topicMenuButton.trailingAnchor.constraint(equalTo: topChromeContainer.trailingAnchor, constant: -14),
        ]
        let topicDuoCenterY = topicMenuButton.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 43)
        let topicDuoTrailing = topicMenuButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -156)
        topicDuoCenterYConstraint = topicDuoCenterY
        topicDuoTrailingConstraint = topicDuoTrailing

        captionRegularConstraints = [
            captionStack.topAnchor.constraint(equalTo: backGlassButton.bottomAnchor, constant: 6),
            captionStack.centerXAnchor.constraint(equalTo: topChromeContainer.centerXAnchor),
            captionStack.leadingAnchor.constraint(greaterThanOrEqualTo: topChromeContainer.leadingAnchor, constant: 20),
            captionStack.trailingAnchor.constraint(lessThanOrEqualTo: topChromeContainer.trailingAnchor, constant: -20),
        ]
        captionCompactLandscapeConstraints = [
            captionStack.centerYAnchor.constraint(equalTo: backGlassButton.centerYAnchor),
            captionStack.centerXAnchor.constraint(equalTo: topChromeContainer.centerXAnchor),
            captionStack.leadingAnchor.constraint(greaterThanOrEqualTo: backGlassButton.trailingAnchor, constant: 10),
            captionStack.trailingAnchor.constraint(lessThanOrEqualTo: topicMenuButton.leadingAnchor, constant: -10),
        ]
        let cDuoTop = captionStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 86)
        let cDuoLead = captionStack.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20)
        let cDuoTrail = captionStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20)
        let cDuoCenterX = captionStack.centerXAnchor.constraint(equalTo: view.centerXAnchor)
        cDuoCenterX.priority = .defaultHigh
        captionDuoTopConstraint = cDuoTop
        captionDuoLeadingConstraint = cDuoLead
        captionDuoTrailingConstraint = cDuoTrail
        captionDuoCenterXConstraint = cDuoCenterX

        let railTop = curatedVerticalRailSurface.topAnchor.constraint(equalTo: view.topAnchor, constant: 182)
        let railLead = curatedVerticalRailSurface.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20)
        let railTrail = curatedVerticalRailSurface.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20)
        let railWidth = curatedVerticalRailSurface.widthAnchor.constraint(equalToConstant: 56)
        curatedVerticalRailTopConstraint = railTop
        curatedVerticalRailLeadingConstraint = railLead
        curatedVerticalRailTrailingConstraint = railTrail
        curatedVerticalRailWidthConstraint = railWidth

        NSLayoutConstraint.activate([
            ambientGlowView.topAnchor.constraint(equalTo: view.topAnchor),
            ambientGlowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ambientGlowView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ambientGlowView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            topFeatherView.topAnchor.constraint(equalTo: view.topAnchor),
            topFeatherView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topFeatherView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topFeatherView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 108),

            backW,
            backH,

            backIconView.centerXAnchor.constraint(equalTo: backGlassButton.contentView.centerXAnchor, constant: -1),
            backIconView.centerYAnchor.constraint(equalTo: backGlassButton.contentView.centerYAnchor),
            backIconView.widthAnchor.constraint(equalToConstant: 18),
            backIconView.heightAnchor.constraint(equalToConstant: 18),

            topicMenuButton.heightAnchor.constraint(equalToConstant: 40),

            topicMenuGlass.topAnchor.constraint(equalTo: topicMenuButton.topAnchor),
            topicMenuGlass.leadingAnchor.constraint(equalTo: topicMenuButton.leadingAnchor),
            topicMenuGlass.trailingAnchor.constraint(equalTo: topicMenuButton.trailingAnchor),
            topicMenuGlass.bottomAnchor.constraint(equalTo: topicMenuButton.bottomAnchor),

            topicMenuStack.topAnchor.constraint(equalTo: topicMenuGlass.contentView.topAnchor, constant: 6),
            topicMenuStack.bottomAnchor.constraint(equalTo: topicMenuGlass.contentView.bottomAnchor, constant: -6),
            topicMenuStack.leadingAnchor.constraint(equalTo: topicMenuGlass.contentView.leadingAnchor, constant: 14),
            topicMenuStack.trailingAnchor.constraint(equalTo: topicMenuGlass.contentView.trailingAnchor, constant: -12),

            topicMenuChevron.widthAnchor.constraint(equalToConstant: 12),
            topicMenuChevron.heightAnchor.constraint(equalToConstant: 14),

            railTop,
            railTrail,
            railWidth,
            curatedVerticalRailStack.topAnchor.constraint(equalTo: curatedVerticalRailSurface.contentView.topAnchor, constant: 6),
            curatedVerticalRailStack.bottomAnchor.constraint(equalTo: curatedVerticalRailSurface.contentView.bottomAnchor, constant: -6),
            curatedVerticalRailStack.leadingAnchor.constraint(equalTo: curatedVerticalRailSurface.contentView.leadingAnchor, constant: 6),
            curatedVerticalRailStack.trailingAnchor.constraint(equalTo: curatedVerticalRailSurface.contentView.trailingAnchor, constant: -6),
        ])
        NSLayoutConstraint.activate(stageDefaultConstraints)
        NSLayoutConstraint.activate(topChromeStandardConstraints)
        NSLayoutConstraint.activate(backStandardConstraints)
        NSLayoutConstraint.activate(topicStandardConstraints)

        updateLayoutMetricsForTraits(force: true)
        refreshTopicMenuChrome()
    }

    private func configureVerticalRailButton(
        _ button: UIButton,
        symbolName: String,
        accessibilityLabel: String,
        accessibilityIdentifier: String,
        action: Selector?,
        isMenuPrimaryAction: Bool
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.backgroundColor = .clear
        button.tintColor = .white
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityIdentifier = accessibilityIdentifier
        button.showsMenuAsPrimaryAction = isMenuPrimaryAction
        let symbol = MarcoSymbols.image(symbolName, pointSize: 16, weight: .semibold)?.withRenderingMode(.alwaysTemplate)
        button.setImage(symbol, for: .normal)
        if let action {
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        let w = button.widthAnchor.constraint(equalToConstant: 40)
        let h = button.heightAnchor.constraint(equalToConstant: 40)
        curatedVerticalRailButtonSizeConstraints.append(contentsOf: [w, h])
        NSLayoutConstraint.activate([w, h])
    }

    @objc private func handleVerticalRailSearchTapped() {
        MarcoHaptics.selection()
        if let onRequestSearch {
            onRequestSearch("")
        } else {
            marcoRootCoordinator?.openSearch(withQuery: nil)
        }
    }

    @objc private func handleVerticalRailRefreshTapped() {
        MarcoHaptics.selection()
        refreshLiveIfNeeded(force: true)
    }

    private func updateLayoutMetricsForTraits(targetSize: CGSize? = nil, force: Bool = false) {
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: targetSize)
        let isCompactV = traitCollection.verticalSizeClass == .compact
        let isRegularH = traitCollection.horizontalSizeClass == .regular
        let effectiveW = targetSize?.width ?? (view.bounds.width > 1 ? view.bounds.width : snapshot.bounds.width)
        let effectiveH = targetSize?.height ?? (view.bounds.height > 1 ? view.bounds.height : snapshot.bounds.height)
        let tOcc = snapshot.topEdgeOcclusionUnionRect
        let bOcc = snapshot.bottomEdgeOcclusionUnionRect
        let safe = view.safeAreaInsets
        let key = "\(snapshot.posture.rawValue)|\(snapshot.partialFoldMode.rawValue)|\(snapshot.verticalBarEdge.rawValue)|\(snapshot.interfaceOrientationHint.rawValue)|\(Int(snapshot.contentBelowStatusMinY.rounded()))|\(Int(snapshot.verticalRailBottomClearance.rounded()))|\(Int((snapshot.verticalRailLowerBias * 100.0).rounded()))|\(Int(tOcc.minX.rounded())):\(Int(tOcc.minY.rounded())):\(Int(tOcc.width.rounded())):\(Int(tOcc.height.rounded()))|\(Int(bOcc.minX.rounded())):\(Int(bOcc.minY.rounded())):\(Int(bOcc.width.rounded())):\(Int(bOcc.height.rounded()))|\(Int(safe.top.rounded())):\(Int(safe.left.rounded())):\(Int(safe.right.rounded())):\(Int(safe.bottom.rounded()))|\(Int(effectiveW.rounded()))x\(Int(effectiveH.rounded()))|\(isCompactV)|\(isRegularH)"
        if !force && key == lastCuratedPostureKey && lastLayoutWasCompactVertical == isCompactV && lastLayoutWasRegularHorizontal == isRegularH {
            return
        }
        lastCuratedPostureKey = key
        lastLayoutWasCompactVertical = isCompactV
        lastLayoutWasRegularHorizontal = isRegularH

        if snapshot.isAnyDuoPosture {
            let header = snapshot.statusHeaderGeometry
            let backSize = CGFloat(header.leadingBackButtonSize)
            let rowCenterY = CGFloat(header.rowCenterY)
            let leadingAvoid = CGFloat(header.topRowLeadingAvoidance)
            let trailingAvoid = CGFloat(header.topRowTrailingAvoidance)
            let useVerticalRail = snapshot.usesVerticalSideDock
            let isLeadingEdge = useVerticalRail && snapshot.verticalBarEdge == .leading

            headerSubtitleLabel.isHidden = snapshot.isDuoOuterLandscape
            headerTitleLabel.font = UIFont.systemFont(ofSize: snapshot.isDuoOuter ? 18.0 : 21.0, weight: .bold)
            let captionHeight: CGFloat = headerSubtitleLabel.isHidden ? 24.0 : 42.0
            let duoStageSpec = DuoPostureLayoutMath.curatedDuoStageLayout(
                for: snapshot.metrics,
                boundsWidth: Double(effectiveW),
                captionHeight: Double(captionHeight)
            )

            NSLayoutConstraint.deactivate(topChromeStandardConstraints)
            NSLayoutConstraint.activate(topChromeDuoConstraints)
            NSLayoutConstraint.deactivate(backStandardConstraints)
            backWidthConstraint?.constant = backSize
            backHeightConstraint?.constant = backSize
            backDuoCenterYConstraint?.constant = rowCenterY
            backDuoLeadingConstraint?.constant = leadingAvoid
            backDuoCenterYConstraint?.isActive = true
            backDuoLeadingConstraint?.isActive = true

            NSLayoutConstraint.deactivate(captionRegularConstraints)
            NSLayoutConstraint.deactivate(captionCompactLandscapeConstraints)
            captionDuoTopConstraint?.constant = CGFloat(duoStageSpec.captionTop)
            captionDuoLeadingConstraint?.constant = CGFloat(duoStageSpec.captionLeadingInset)
            captionDuoTrailingConstraint?.constant = -CGFloat(duoStageSpec.captionTrailingInset)
            captionDuoCenterXConstraint?.constant = CGFloat(duoStageSpec.captionCenterXOffset)
            captionDuoTopConstraint?.isActive = true
            captionDuoLeadingConstraint?.isActive = true
            captionDuoTrailingConstraint?.isActive = true
            captionDuoCenterXConstraint?.isActive = true

            NSLayoutConstraint.deactivate(stageDefaultConstraints)
            NSLayoutConstraint.activate(stageDuoConstraints)
            stageDuoLeadingConstraint?.constant = CGFloat(duoStageSpec.stageLeadingInset)
            stageDuoTrailingConstraint?.constant = -CGFloat(duoStageSpec.stageTrailingInset)
            stageDuoTopConstraint?.constant = CGFloat(duoStageSpec.stageTop)

            if useVerticalRail {
                NSLayoutConstraint.deactivate(topicStandardConstraints)
                topicDuoCenterYConstraint?.isActive = false
                topicDuoTrailingConstraint?.isActive = false
                topicMenuButton.isHidden = true
                topicMenuButton.isUserInteractionEnabled = false

                curatedVerticalRailSurface.isHidden = false
                let railW = CGFloat(header.verticalRailWidth)
                let edgeOffset = CGFloat(header.verticalRailEdgeOffset)
                let isCompactRail = header.isCompactRailDensity
                let btnSize: CGFloat = isCompactRail ? 36.0 : 40.0
                for c in curatedVerticalRailButtonSizeConstraints where abs(c.constant - btnSize) > 0.1 {
                    c.constant = btnSize
                }
                curatedVerticalRailStack.spacing = isCompactRail ? 3.0 : 4.0
                curatedVerticalRailSurface.cornerRadius = railW * 0.5
                curatedVerticalRailWidthConstraint?.constant = railW

                if isLeadingEdge {
                    curatedVerticalRailTrailingConstraint?.isActive = false
                    curatedVerticalRailLeadingConstraint?.constant = edgeOffset
                    curatedVerticalRailLeadingConstraint?.isActive = true
                } else {
                    curatedVerticalRailLeadingConstraint?.isActive = false
                    curatedVerticalRailTrailingConstraint?.constant = -edgeOffset
                    curatedVerticalRailTrailingConstraint?.isActive = true
                }

                let estimatedRailH = 12.0 + btnSize * 3.0 + curatedVerticalRailStack.spacing * 2.0
                let topClearance = CGFloat(header.verticalRailTopClearance)
                let baseBottomMargin: CGFloat = isCompactRail
                    ? (max(view.safeAreaInsets.bottom, 12.0) + 8.0)
                    : (max(view.safeAreaInsets.bottom, 16.0) + 12.0)
                let bottomMargin = max(baseBottomMargin, CGFloat(header.verticalRailBottomClearance))
                let availableBandH = max(0.0, effectiveH - topClearance - bottomMargin)
                let maxRailTopY = max(8.0, effectiveH - bottomMargin - estimatedRailH)
                let rawRailTopY = topClearance + max(0.0, (availableBandH - estimatedRailH) * CGFloat(header.verticalRailLowerBias))
                let railTopY = min(rawRailTopY, maxRailTopY)
                curatedVerticalRailTopConstraint?.constant = railTopY
            } else {
                curatedVerticalRailSurface.isHidden = true
                topicMenuButton.isHidden = false
                topicMenuButton.isUserInteractionEnabled = true
                NSLayoutConstraint.deactivate(topicStandardConstraints)
                topicDuoCenterYConstraint?.constant = rowCenterY
                topicDuoTrailingConstraint?.constant = -trailingAvoid
                topicDuoCenterYConstraint?.isActive = true
                topicDuoTrailingConstraint?.isActive = true
            }

            if snapshot.usesBottomFloatingDock {
                let liftedDockMargin = CGFloat(
                    DuoPostureLayoutMath.bottomFloatingDockBottomMargin(
                        for: snapshot.metrics,
                        safeAreaBottom: Double(view.safeAreaInsets.bottom),
                        isCompactLandscape: isCompactV
                    )
                )
                let dockHeight: CGFloat = isCompactV
                    ? MarcoFloatingDockView.compactLandscapeHeight
                    : MarcoFloatingDockView.expandedHeight
                let requiredStageBottom = max(76.0 + view.safeAreaInsets.bottom, liftedDockMargin + dockHeight + 12.0)
                stageDuoBottomConstraint?.constant = -requiredStageBottom
            } else {
                stageDuoBottomConstraint?.constant = -max(14.0, view.safeAreaInsets.bottom)
            }
            return
        }

        // Standard iPhone / iPadOS layout
        curatedVerticalRailSurface.isHidden = true
        topicMenuButton.isHidden = false
        topicMenuButton.isUserInteractionEnabled = true
        NSLayoutConstraint.deactivate(topChromeDuoConstraints)
        NSLayoutConstraint.activate(topChromeStandardConstraints)
        backDuoCenterYConstraint?.isActive = false
        backDuoLeadingConstraint?.isActive = false
        backWidthConstraint?.constant = 40
        backHeightConstraint?.constant = 40
        NSLayoutConstraint.activate(backStandardConstraints)
        topicDuoCenterYConstraint?.isActive = false
        topicDuoTrailingConstraint?.isActive = false
        NSLayoutConstraint.activate(topicStandardConstraints)
        captionDuoTopConstraint?.isActive = false
        captionDuoLeadingConstraint?.isActive = false
        captionDuoTrailingConstraint?.isActive = false
        captionDuoCenterXConstraint?.isActive = false
        NSLayoutConstraint.deactivate(stageDuoConstraints)
        NSLayoutConstraint.activate(stageDefaultConstraints)
        stageLeadingConstraint?.constant = 0
        stageTrailingConstraint?.constant = 0

        if isCompactV {
            NSLayoutConstraint.deactivate(captionRegularConstraints)
            NSLayoutConstraint.activate(captionCompactLandscapeConstraints)
            headerSubtitleLabel.isHidden = true
            headerTitleLabel.font = UIFont.systemFont(ofSize: 17, weight: .bold)
            stageTopConstraint?.constant = 52
            stageBottomConstraint?.constant = isRegularH ? -12 : -50
        } else {
            NSLayoutConstraint.deactivate(captionCompactLandscapeConstraints)
            NSLayoutConstraint.activate(captionRegularConstraints)
            headerSubtitleLabel.isHidden = false
            headerTitleLabel.font = UIFont.systemFont(ofSize: isRegularH ? 22 : 19.5, weight: .bold)
            stageTopConstraint?.constant = 98
            stageBottomConstraint?.constant = isRegularH ? -16 : -72
        }
    }

    private func refreshTopicMenuChrome() {
        let descriptor = CuratedTopicDescriptor.descriptor(for: activePresetId)
        topicMenuTitleLabel.text = descriptor.menuTitle

        let actions = CuratedTopicDescriptor.allTopics.map { topic in
            UIAction(
                title: topic.menuTitle,
                image: MarcoSymbols.image(topic.symbolName, pointSize: 14, weight: .semibold),
                state: topic.id == activePresetId ? .on : .off
            ) { [weak self] _ in
                self?.switchToTopic(topic.id, animated: true)
            }
        }
        let topicMenu = UIMenu(title: "切换专题舞台", children: actions)
        topicMenuButton.menu = topicMenu
        curatedVerticalTopicButton.menu = topicMenu

        if activePresetId == initialPresetId, let customTitle = customTitle, !customTitle.isEmpty {
            headerTitleLabel.text = customTitle
            headerSubtitleLabel.text = (customSubtitle?.isEmpty == false ? customSubtitle : nil) ?? descriptor.subtitle
        } else {
            headerTitleLabel.text = descriptor.menuTitle
            headerSubtitleLabel.text = descriptor.subtitle
        }
        accessibilityLabel = headerTitleLabel.text ?? descriptor.menuTitle
    }

    // MARK: - Multi-Touch Gestures (2-Finger Pinch + 3-Finger Creative Actions)

    private func setupMultiTouchGestures() {
        stagePinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handleStagePinch(_:)))
        stagePinchGesture.delegate = self
        stageHostContainer.addGestureRecognizer(stagePinchGesture)

        stageThreeFingerSwipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleThreeFingerCreative))
        stageThreeFingerSwipeLeft.numberOfTouchesRequired = 3
        stageThreeFingerSwipeLeft.direction = .left
        stageThreeFingerSwipeLeft.cancelsTouchesInView = false
        stageThreeFingerSwipeLeft.delegate = self
        stageHostContainer.addGestureRecognizer(stageThreeFingerSwipeLeft)

        stageThreeFingerSwipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleThreeFingerCreative))
        stageThreeFingerSwipeRight.numberOfTouchesRequired = 3
        stageThreeFingerSwipeRight.direction = .right
        stageThreeFingerSwipeRight.cancelsTouchesInView = false
        stageThreeFingerSwipeRight.delegate = self
        stageHostContainer.addGestureRecognizer(stageThreeFingerSwipeRight)

        stageThreeFingerTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleThreeFingerCreative))
        stageThreeFingerTapGesture.numberOfTouchesRequired = 3
        stageThreeFingerTapGesture.numberOfTapsRequired = 1
        stageThreeFingerTapGesture.cancelsTouchesInView = false
        stageThreeFingerTapGesture.delegate = self
        stageThreeFingerTapGesture.require(toFail: stageThreeFingerSwipeLeft)
        stageThreeFingerTapGesture.require(toFail: stageThreeFingerSwipeRight)
        stageHostContainer.addGestureRecognizer(stageThreeFingerTapGesture)
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        let pt = gestureRecognizer.location(in: topChromeContainer)
        if backGlassButton.frame.insetBy(dx: -8, dy: -8).contains(pt)
            || (!topicMenuButton.isHidden && topicMenuButton.frame.insetBy(dx: -8, dy: -8).contains(pt))
        {
            return false
        }
        if !curatedVerticalRailSurface.isHidden {
            let railPt = gestureRecognizer.location(in: curatedVerticalRailSurface)
            if curatedVerticalRailSurface.bounds.insetBy(dx: -10, dy: -10).contains(railPt) {
                return false
            }
        }
        return true
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        if gestureRecognizer === stageThreeFingerTapGesture
            || gestureRecognizer === stageThreeFingerSwipeLeft
            || gestureRecognizer === stageThreeFingerSwipeRight
            || gestureRecognizer === stagePinchGesture
        {
            return !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
        }
        return false
    }

    @objc private func handleStagePinch(_ gesture: UIPinchGestureRecognizer) {
        activeStageView?.applyPinchGesture(gesture)
    }

    @objc private func handleThreeFingerCreative() {
        activeStageView?.triggerCreativeGestureForTesting()
    }

    // MARK: - Stage Mounting & Dynamic Center-Card Ambient Glow

    private func stageView(for topicId: String) -> CuratedSpatialStageView {
        if let existing = stageByTopicId[topicId] {
            return existing
        }
        let created: CuratedSpatialStageView
        switch topicId {
        case "weekly_trending":
            created = CuratedImaxArcStageView()
        case "cn_hot":
            created = CuratedHardcoverDeckStageView()
        case "douban_top":
            created = CuratedGoldChronicleStageView()
        case "rotten_tomatoes":
            created = CuratedRottenLightboxStageView()
        case "cn_variety":
            created = CuratedVarietyTurntableStageView()
        default:
            created = CuratedImaxArcStageView()
        }

        created.translatesAutoresizingMaskIntoConstraints = false
        created.onSelectVideo = { [weak self] video, sourceView in
            self?.openVideoDetail(video, sourceView: sourceView)
        }
        created.onFocusedVideoChanged = { [weak self] video, image, isRealImage in
            self?.updateAmbientGlowForFocusedVideo(video, image: image, isRealImage: isRealImage)
        }
        stageByTopicId[topicId] = created
        return created
    }

    private func switchToTopic(_ topicId: String, animated: Bool) {
        let normalized = CuratedTopicDescriptor.normalize(topicId)
        guard normalized != activePresetId else { return }
        MarcoHaptics.selection()
        activePresetId = normalized
        mountStage(for: normalized, animated: animated)
    }

    private func mountStage(for topicId: String, animated: Bool) {
        let normalized = CuratedTopicDescriptor.normalize(topicId)
        activePresetId = normalized
        refreshTopicMenuChrome()

        let previousStage = activeStageView
        previousStage?.pauseAnimations()

        let nextStage = stageView(for: normalized)
        if nextStage.superview !== stageHostContainer {
            stageHostContainer.addSubview(nextStage)
            NSLayoutConstraint.activate([
                nextStage.topAnchor.constraint(equalTo: stageHostContainer.topAnchor),
                nextStage.leadingAnchor.constraint(equalTo: stageHostContainer.leadingAnchor),
                nextStage.trailingAnchor.constraint(equalTo: stageHostContainer.trailingAnchor),
                nextStage.bottomAnchor.constraint(equalTo: stageHostContainer.bottomAnchor),
            ])
        }

        let videos = videosForTopic(normalized)
        activeStageView = nextStage
        if let hardcoverDeck = nextStage as? CuratedHardcoverDeckStageView {
            hardcoverDeck.onContinuousAmbientBlend = { [weak self] fromColor, toColor, progress in
                guard let self = self, self.activePresetId == "cn_hot" else { return }
                self.ambientGlowView.setBlendedColor(from: fromColor, to: toColor, progress: progress)
            }
        }
        nextStage.isHidden = false
        nextStage.updateVideos(videos)

        let fallbackAccent = CuratedTopicDescriptor.descriptor(for: normalized).accentColor
        if let first = videos.first {
            activeFocusedVideoId = first.id
            if let cachedColor = dominantColorByVideoId[first.id] {
                ambientGlowView.setDominantColor(cachedColor, animated: animated)
            } else {
                ambientGlowView.setDominantColor(fallbackAccent, animated: animated)
            }
        } else {
            ambientGlowView.setDominantColor(fallbackAccent, animated: animated)
        }

        if previousStage !== nextStage {
            if animated && !UIAccessibility.isReduceMotionEnabled {
                nextStage.alpha = 0.0
                UIView.animate(
                    withDuration: 0.26,
                    delay: 0,
                    options: [.curveEaseOut, .allowUserInteraction],
                    animations: {
                        nextStage.alpha = 1.0
                        previousStage?.alpha = 0.0
                    },
                    completion: { _ in
                        previousStage?.isHidden = true
                    }
                )
            } else {
                previousStage?.alpha = 0.0
                previousStage?.isHidden = true
                nextStage.alpha = 1.0
            }
        } else {
            nextStage.alpha = 1.0
        }
    }

    private func updateAmbientGlowForFocusedVideo(_ video: CmsVideo, image: UIImage?, isRealImage: Bool) {
        activeFocusedVideoId = video.id
        if lastPreheatedFocusedVideoId != video.id {
            lastPreheatedFocusedVideoId = video.id
            let size = view.bounds.size.width > 1 ? view.bounds.size : UIScreen.main.bounds.size
            PosterImageLoader.shared.preheatHighlightCard(
                video: video,
                headers: [:],
                tmdbApiKey: store.storage.tmdbApiKey(),
                isPrivate: false,
                preferPortrait: size.width <= size.height
            )
        }
        let fallbackAccent = CuratedTopicDescriptor.descriptor(for: activePresetId).accentColor

        if let cached = dominantColorByVideoId[video.id] {
            ambientGlowView.setDominantColor(cached, animated: true)
            return
        }

        if let img = image {
            let expectedVideoId = video.id
            PosterImageLoader.shared.cinemaBackdropColor(
                for: img,
                urlString: isRealImage ? video.poster : nil,
                isPrivate: false
            ) { [weak self] extracted in
                guard let self = self else { return }
                let resolved = extracted ?? fallbackAccent
                if isRealImage {
                    self.dominantColorByVideoId[expectedVideoId] = resolved
                } else if self.dominantColorByVideoId[expectedVideoId] != nil {
                    return
                }
                guard self.activeFocusedVideoId == expectedVideoId else { return }
                self.ambientGlowView.setDominantColor(resolved, animated: true)
            }
        } else {
            ambientGlowView.setDominantColor(fallbackAccent, animated: true)
        }
    }

    // MARK: - Data Hydration & Live Refresh

    private func hydrateImmediateData() {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            let demo = SimulatorDemoFixtures.videos
            let chronicleDemoYears = ["2025", "2014", "2003", "1994", "2024", "2018", "2008", "1999", "2023", "2011"]
            let varietyDemoTags = ["真人秀", "脱口秀", "音乐 舞台", "推理 悬疑", "旅行 真人秀", "喜剧 访谈", "歌手 音综", "密室 探案"]
            for (idx, topicId) in CuratedTopicDescriptor.orderedIds.enumerated() {
                let shift = idx % max(demo.count, 1)
                var rotated = Array(demo.dropFirst(shift) + demo.prefix(shift))
                if topicId == "douban_top" {
                    rotated = rotated.enumerated().map { itemIdx, video in
                        var copy = video
                        copy.year = chronicleDemoYears[itemIdx % chronicleDemoYears.count]
                        return copy
                    }
                } else if topicId == "cn_variety" {
                    rotated = rotated.enumerated().map { itemIdx, video in
                        var copy = video
                        copy.tag = varietyDemoTags[itemIdx % varietyDemoTags.count]
                        return copy
                    }
                }
                videosByPreset[topicId] = rotated
            }
            if let injected = injectedVideos, !injected.isEmpty {
                videosByPreset[initialPresetId] = injected
            }
            return
        }
        #endif

        _ = CuratedDiscoveryService.warmFromDisk()
        for spec in CuratedDiscoveryService.modules where CuratedTopicDescriptor.validIdSet.contains(spec.id) {
            videosByPreset[spec.id] = CuratedDiscoveryService.peekModule(spec)
        }
        if let injected = injectedVideos, !injected.isEmpty {
            videosByPreset[initialPresetId] = injected
        }
    }

    private func refreshLiveIfNeeded(force: Bool) {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode { return }
        #endif

        loadTask?.cancel()
        loadTask = Task { [weak self] in
            let fetched = await CuratedDiscoveryService.refreshAllModules(
                forceRefresh: force,
                onWaveCompleted: { [weak self] _, waveModules in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        var activeUpdated = false
                        for mod in waveModules where !mod.items.isEmpty && CuratedTopicDescriptor.validIdSet.contains(mod.id) {
                            self.videosByPreset[mod.id] = mod.items
                            if mod.id == self.activePresetId { activeUpdated = true }
                        }
                        if activeUpdated {
                            self.activeStageView?.updateVideos(self.videosForTopic(self.activePresetId))
                        }
                    }
                }
            )
            await MainActor.run { [weak self] in
                guard let self = self, !Task.isCancelled else { return }
                for mod in fetched where !mod.items.isEmpty && CuratedTopicDescriptor.validIdSet.contains(mod.id) {
                    self.videosByPreset[mod.id] = mod.items
                }
                self.activeStageView?.updateVideos(self.videosForTopic(self.activePresetId))
            }
        }
    }

    private func videosForTopic(_ topicId: String) -> [CmsVideo] {
        let normalized = CuratedTopicDescriptor.normalize(topicId)
        let raw: [CmsVideo]
        if let hit = videosByPreset[normalized], !hit.isEmpty {
            raw = hit
        } else if let spec = CuratedDiscoveryService.modules.first(where: { $0.id == normalized }), !spec.seedItems.isEmpty {
            raw = spec.seedItems
        } else {
            #if DEBUG || targetEnvironment(simulator)
            raw = SimulatorDemoFixtures.videos
            #else
            raw = CuratedDiscoveryService.modules.first?.seedItems ?? []
            #endif
        }
        var seen = Set<String>()
        return raw.filter { seen.insert($0.id).inserted }
    }

    // MARK: - Actions & Stage-1 Video Detail Navigation

    @objc private func handleBackTapped() {
        MarcoHaptics.light()
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else if presentingViewController != nil {
            dismiss(animated: true)
        } else {
            marcoRootCoordinator?.selectSection(.home)
        }
    }

    @objc private func handleStateChanged() {
        activeStageView?.updateVideos(videosForTopic(activePresetId))
    }

    private func openVideoDetail(_ video: CmsVideo, sourceView: UIView?) {
        let site: CmsSite
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            site = SimulatorDemoFixtures.demoSite
        } else {
            site = video.id.hasPrefix("curated:")
                ? CuratedDiscoveryService.curatedSiteSentinel
                : (store.activeSite ?? CuratedDiscoveryService.curatedSiteSentinel)
        }
        #else
        site = video.id.hasPrefix("curated:")
            ? CuratedDiscoveryService.curatedSiteSentinel
            : (store.activeSite ?? CuratedDiscoveryService.curatedSiteSentinel)
        #endif

        let detail = VideoDetailViewController(
            store: store,
            site: site,
            video: video,
            initialSources: [],
            autoResumeHistory: nil
        )
        MarcoZoomTransitionHelper.push(
            detail,
            on: navigationController,
            from: { [weak sourceView] in sourceView }
        )
    }
}
