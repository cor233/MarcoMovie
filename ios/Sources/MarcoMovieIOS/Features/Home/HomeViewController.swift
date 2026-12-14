// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Immersive Full-Bleed Cinema Home (Floating Header, Rex Ambient Aura, Orthogonal Hero & 6-Archetype Curated Shelves)

import MarcoIOSCore
import UIKit

// MARK: - Floating Header Glass Pill

private final class HomeFloatingGlassPill: UIView, UIContextMenuInteractionDelegate, UIPointerInteractionDelegate {
    private let glassView = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let stack = UIStackView()
    private let iconView = UIImageView()
    private let label = UILabel()
    private let chevronView = UIImageView()

    private var normalSymbolColor: UIColor = MarcoColors.primaryText
    private var heroSymbolColor: UIColor = .white
    private var currentSymbolName: String = ""
    private var currentShowsChevron: Bool = false
    private var heightConstraint: NSLayoutConstraint?
    private var leadingPadConstraint: NSLayoutConstraint?
    private var trailingPadConstraint: NSLayoutConstraint?
    private var iconWidthConstraint: NSLayoutConstraint?
    private var iconHeightConstraint: NSLayoutConstraint?

    var isCompactOuterMode: Bool = false {
        didSet {
            guard isCompactOuterMode != oldValue else { return }
            applyDensityMetrics()
        }
    }

    var onTap: (() -> Void)?
    var menuProvider: (() -> UIMenu?)?
    var currentTitle: String { label.text ?? "" }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false

        glassView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 3.5
        stack.alignment = .center
        stack.isUserInteractionEnabled = false
        glassView.contentView.addSubview(stack)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)
        iconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        label.numberOfLines = 1
        label.lineBreakMode = .byClipping

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.contentMode = .scaleAspectFit
        chevronView.isHidden = true
        chevronView.image = MarcoSymbols.image("chevron.down", pointSize: 9.5, weight: .bold)?
            .withRenderingMode(.alwaysTemplate)
        chevronView.setContentHuggingPriority(.required, for: .horizontal)
        chevronView.setContentCompressionResistancePriority(.required, for: .horizontal)

        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(label)
        stack.addArrangedSubview(chevronView)

        let hC = glassView.heightAnchor.constraint(equalToConstant: 34)
        let lC = stack.leadingAnchor.constraint(equalTo: glassView.contentView.leadingAnchor, constant: 7)
        let tC = stack.trailingAnchor.constraint(equalTo: glassView.contentView.trailingAnchor, constant: -7)
        let iwC = iconView.widthAnchor.constraint(equalToConstant: 11.5)
        let ihC = iconView.heightAnchor.constraint(equalToConstant: 11.5)
        heightConstraint = hC
        leadingPadConstraint = lC
        trailingPadConstraint = tC
        iconWidthConstraint = iwC
        iconHeightConstraint = ihC

        NSLayoutConstraint.activate([
            glassView.topAnchor.constraint(equalTo: topAnchor),
            glassView.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassView.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassView.bottomAnchor.constraint(equalTo: bottomAnchor),
            hC,

            stack.topAnchor.constraint(equalTo: glassView.contentView.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: glassView.contentView.bottomAnchor, constant: -4),
            lC,
            tC,

            iwC,
            ihC,
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 10),
        ])

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        addGestureRecognizer(tap)
        addInteraction(UIContextMenuInteraction(delegate: self))
        addInteraction(UIPointerInteraction(delegate: self))
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    private func applyDensityMetrics() {
        let compact = isCompactOuterMode
        heightConstraint?.constant = compact ? 30.0 : 34.0
        leadingPadConstraint?.constant = compact ? 5.0 : 7.0
        trailingPadConstraint?.constant = compact ? -5.0 : -7.0
        let iconSize: CGFloat = compact ? 10.5 : 11.5
        iconWidthConstraint?.constant = iconSize
        iconHeightConstraint?.constant = iconSize
        stack.spacing = compact ? 2.5 : 3.5
        label.font = UIFont.systemFont(ofSize: compact ? 10.5 : 11.5, weight: .semibold)
        if !currentSymbolName.isEmpty {
            iconView.image = MarcoSymbols.image(currentSymbolName, pointSize: iconSize, weight: .semibold)?
                .withRenderingMode(.alwaysTemplate)
        }
        invalidateIntrinsicContentSize()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        symbol: String,
        normalSymbolColor: UIColor,
        heroSymbolColor: UIColor,
        title: String?,
        overHero: Bool,
        showsChevron: Bool = false,
        accessibilityLabel: String
    ) {
        self.normalSymbolColor = normalSymbolColor
        self.heroSymbolColor = heroSymbolColor
        self.currentShowsChevron = showsChevron

        let iconSize: CGFloat = isCompactOuterMode ? 10.5 : 11.5
        if currentSymbolName != symbol {
            currentSymbolName = symbol
            iconView.image = MarcoSymbols.image(symbol, pointSize: iconSize, weight: .semibold)?
                .withRenderingMode(.alwaysTemplate)
        }

        if let t = title, !t.isEmpty {
            label.text = t
            label.isHidden = false
        } else {
            label.text = nil
            label.isHidden = true
        }

        chevronView.isHidden = !showsChevron
        self.accessibilityLabel = accessibilityLabel
        applyInkPolarity(overHero: overHero)
    }

    func setLabelCompressionResistance(_ priority: UILayoutPriority) {
        label.setContentCompressionResistancePriority(priority, for: .horizontal)
    }

    /// Zero-allocation ink polarity flip used during 120Hz scroll transitions across the Hero threshold.
    func applyInkPolarity(overHero: Bool) {
        applyInkFadeProgress(overHero ? 0.0 : 1.0, traitCollection: traitCollection)
    }

    /// Maintains smoked obsidian dark cinema polarity permanently so top glass capsules never turn milky white.
    func applyInkFadeProgress(_ fadeProgress: CGFloat, traitCollection: UITraitCollection) {
        _ = fadeProgress
        _ = traitCollection
        overrideUserInterfaceStyle = .dark
        iconView.tintColor = heroSymbolColor
        label.textColor = .white
        if currentShowsChevron {
            chevronView.tintColor = UIColor.white.withAlphaComponent(0.78)
        }
    }

    @objc private func handleTap() {
        MarcoHaptics.selection()
        onTap?()
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let menu = menuProvider?() else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in menu }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: glassView)))
    }
}

// MARK: - Hero Capsule Badge Label

private final class PaddedBadgeLabel: UILabel {
    var contentInsets = UIEdgeInsets(top: 3, left: 10, bottom: 3, right: 10) {
        didSet {
            if oldValue != contentInsets {
                invalidateIntrinsicContentSize()
                setNeedsDisplay()
            }
        }
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: contentInsets))
    }

    override var intrinsicContentSize: CGSize {
        let base = super.intrinsicContentSize
        guard base.width > 0 || base.height > 0 else { return base }
        return CGSize(
            width: ceil(base.width + contentInsets.left + contentInsets.right),
            height: ceil(base.height + contentInsets.top + contentInsets.bottom)
        )
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let availableW = max(0, size.width - contentInsets.left - contentInsets.right)
        let availableH = max(0, size.height - contentInsets.top - contentInsets.bottom)
        let base = super.sizeThatFits(CGSize(width: availableW, height: availableH))
        return CGSize(
            width: ceil(base.width + contentInsets.left + contentInsets.right),
            height: ceil(base.height + contentInsets.top + contentInsets.bottom)
        )
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let capsuleRadius = bounds.height * 0.5
        if abs(layer.cornerRadius - capsuleRadius) > 0.25 {
            layer.cornerRadius = capsuleRadius
        }
    }
}

// MARK: - Hero Billboard Slide Cell (Full-Bleed y = 0, Native Orthogonal Section Item)

private final class HomeHeroSlideCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeHeroSlideCell"

    private static let htmlTagRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"<[^>]+>"#, options: [])
    }()
    private static let multiSpaceRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"\s+"#, options: [])
    }()
    private static let fourDigitYearRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"^(19|20)\d{2}\b"#, options: [])
    }()

    private let artworkContainer = UIView()
    private let artworkView = UIImageView()
    private let topVignetteLayer = CAGradientLayer()
    private let artworkAlphaMaskLayer = CAGradientLayer()
    private let duoTrailingBackdropContainer = UIView()
    private let duoTrailingBackdropImageView = UIImageView()
    private let duoTrailingBlurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let duoTrailingTintView = UIView()
    private let duoTrailingAlphaMaskLayer = CAGradientLayer()
    private let padLeftNarrativeScrimLayer = CAGradientLayer()
    private let editorialReadabilityScrimLayer = CAGradientLayer()
    private let editorialBackdropGlowLayer = CAGradientLayer()

    private let editorialStack = UIStackView()
    private let badgeRow = UIStackView()
    private let remarksPill = PaddedBadgeLabel()
    private let ratingPill = PaddedBadgeLabel()
    private let depthTitleView = CinemaDepthTitleView()
    private let metaLabel = UILabel()
    private let castLabel = UILabel()
    private let overviewLabel = UILabel()

    // iPad-only Apple TV+ inline CTA row (strictly detached from view hierarchy on iPhone / Duo)
    private let padHeroActionRow = UIStackView()
    private let padHeroPlayButton = UIButton(type: .system)
    private let padHeroFavoriteGlass = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let padHeroFavoriteButton = UIButton(type: .system)
    private var isPadSpatialHeroMounted: Bool = false
    private var currentIsFavorite: Bool = false
    private var lastAppliedTitleAlignment: NSTextAlignment = .center
    private var lastEditorialSpacingKey: String = ""

    private var editorialCenterXConstraint: NSLayoutConstraint?
    private var editorialLeadingConstraint: NSLayoutConstraint?
    private var editorialLeadingFixedConstraint: NSLayoutConstraint?
    private var editorialTrailingConstraint: NSLayoutConstraint?
    private var editorialMaxWidthConstraint: NSLayoutConstraint?
    private var editorialPreferredWidthConstraint: NSLayoutConstraint?
    private var editorialDuoPreferredWidthConstraint: NSLayoutConstraint?
    private var editorialBottomConstraint: NSLayoutConstraint?
    private var editorialCenterYConstraint: NSLayoutConstraint?
    private var overviewMaxWidthConstraint: NSLayoutConstraint?

    private var imageToken: PosterImageLoadToken?
    private var textlessLoadToken: UUID?
    private var textlessRequestGeneration: UInt64 = 0
    private var hasAppliedTextlessKeyArt = false
    private var currentVideoId: String?
    private var currentPosterUrl: String = ""
    private var currentPreferPortrait: Bool?
    private var currentTargetAspectRatio: Double?
    private var currentArtworkAspectBucket: HeroArtworkAspectBucket?
    private var isRotationTransitionInFlight: Bool = false
    private var currentIsPrivate: Bool = false
    private var currentIsDuoDualCabin: Bool = false
    private var currentTmdbApiKey: String = ""
    private var trailingDockClearanceOverride: CGFloat = 0
    private var hasLoadedRealImage: Bool = false
    private var needsArtworkReload: Bool = false
    private var rawArtworkImage: UIImage?
    private var widescreenCompositeTask: Task<Void, Never>?
    private var widescreenCompositeGeneration: UInt64 = 0
    private var lastWidescreenStageSize: CGSize = .zero
    private var isUsingWidescreenComposite: Bool = false
    private var lastAppliedTitleMaxWidth: CGFloat = 0
    private var lastAppliedTitleMaxHeight: CGFloat = 0
    private var lastHeroConfig: (
        video: CmsVideo,
        override: SeriesScrapeOverride?,
        headers: [String: String],
        tmdbApiKey: String,
        isPrivate: Bool,
        explicitPreferPortrait: Bool?,
        targetAspectRatio: Double?
    )?
    private var overscrollAmount: CGFloat = 0
    private var lastHorizontalRel: CGFloat = 0
    private var lastContainerWidth: CGFloat = 0
    private var lastVerticalOffset: CGFloat = 0
    private var lastTilt: DeviceTiltParallaxDriver.TiltOffset = .zero

    var onDominantColorResolved: ((String, UIColor) -> Void)?
    var onPadHeroPlayTapped: (() -> Void)?
    var onPadHeroFavoriteTapped: (() -> Void)?

    var zoomSourceView: UIView { artworkView }
    var isEditorialCentered: Bool { editorialStack.alignment == .center }
    var isPadSpatialHeroActive: Bool { isPadSpatialHeroMounted && editorialStack.alignment == .leading }
    var isDuoOuterLeftAlignedHeroActive: Bool { !isPadSpatialHeroMounted && editorialStack.alignment == .leading }
    var mountedPadHeroPlayButton: UIButton? { isPadSpatialHeroMounted ? padHeroPlayButton : nil }
    var mountedPadHeroFavoriteButton: UIButton? { isPadSpatialHeroMounted ? padHeroFavoriteButton : nil }
    var isDuoBookSplitActive: Bool { !duoTrailingBackdropContainer.isHidden }
    var artworkContainerFrameInCell: CGRect { artworkContainer.frame }
    var editorialStackFrameInCell: CGRect { editorialStack.frame }
    var depthTitleFallbackMaxFontSize: CGFloat { depthTitleView.preferredFallbackMaxFontSize }
    var currentHeroVideoId: String? { currentVideoId }
    var currentHorizontalRel: CGFloat { lastHorizontalRel }
    var currentPlane0Transform: CATransform3D { artworkView.layer.transform }
    var currentPlane1Transform: CATransform3D { metaLabel.layer.transform }
    var currentPlane2Transform: CATransform3D { depthTitleView.currentPlane2TransformForTesting }
    var currentTitleShadowRadius: CGFloat { depthTitleView.currentShadowRadiusForTesting }

    func applyTrailingDockClearance(_ inset: CGFloat) {
        let clamped = max(0.0, inset)
        guard abs(clamped - trailingDockClearanceOverride) > 0.5 else { return }
        trailingDockClearanceOverride = clamped
        updateTraitMetrics()
        setNeedsLayout()
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        imageToken?.cancel()
        widescreenCompositeTask?.cancel()
        if let token = textlessLoadToken {
            PosterImageLoader.shared.cancelTextlessKeyArtLoad(token)
        }
    }

    private func setup() {
        clipsToBounds = true
        contentView.clipsToBounds = true
        contentView.backgroundColor = .clear

        artworkContainer.backgroundColor = .clear
        artworkContainer.clipsToBounds = true
        contentView.addSubview(artworkContainer)

        artworkView.contentMode = .scaleAspectFill
        artworkView.clipsToBounds = true
        artworkContainer.addSubview(artworkView)

        topVignetteLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topVignetteLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topVignetteLayer.colors = [
            UIColor.black.withAlphaComponent(0.32).cgColor,
            UIColor.black.withAlphaComponent(0.18).cgColor,
            UIColor.black.withAlphaComponent(0.06).cgColor,
            UIColor.clear.cgColor,
        ]
        topVignetteLayer.locations = [0.0, 0.32, 0.66, 1.0]
        artworkContainer.layer.addSublayer(topVignetteLayer)

        // Seamless 8-stop alpha mask melts poster + iPad left narrative scrim directly into Layer-0
        // full-screen cinema backdrop with ZERO horizontal seam and ZERO dark edge step.
        artworkAlphaMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        artworkAlphaMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        artworkAlphaMaskLayer.colors = [
            UIColor.white.cgColor,
            UIColor.white.cgColor,
            UIColor.white.withAlphaComponent(0.92).cgColor,
            UIColor.white.withAlphaComponent(0.70).cgColor,
            UIColor.white.withAlphaComponent(0.42).cgColor,
            UIColor.white.withAlphaComponent(0.18).cgColor,
            UIColor.white.withAlphaComponent(0.04).cgColor,
            UIColor.clear.cgColor,
        ]
        artworkAlphaMaskLayer.locations = [0.0, 0.40, 0.54, 0.66, 0.77, 0.86, 0.94, 1.0]
        artworkContainer.layer.mask = artworkAlphaMaskLayer

        // Left-to-right cinema scrim active ONLY for iPad spatial left-aligned narrative Hero.
        // Mounted INSIDE `artworkContainer.layer` so `artworkAlphaMaskLayer` dissolves its bottom edge
        // identically to the poster artwork with ZERO dividing horizontal line in Portrait or Landscape!
        padLeftNarrativeScrimLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        padLeftNarrativeScrimLayer.endPoint = CGPoint(x: 0.72, y: 0.5)
        padLeftNarrativeScrimLayer.colors = [
            UIColor.black.withAlphaComponent(0.60).cgColor,
            UIColor.black.withAlphaComponent(0.36).cgColor,
            UIColor.black.withAlphaComponent(0.12).cgColor,
            UIColor.clear.cgColor,
        ]
        padLeftNarrativeScrimLayer.locations = [0.0, 0.36, 0.70, 1.0]
        padLeftNarrativeScrimLayer.isHidden = true
        artworkContainer.layer.addSublayer(padLeftNarrativeScrimLayer)

        // iPhone Duo unfolded dual-cabin trailing-pane atmospheric backdrop (visible in `.duoInnerLandscape` & `duoBookFolded`)
        duoTrailingBackdropContainer.backgroundColor = .clear
        duoTrailingBackdropContainer.clipsToBounds = true
        duoTrailingBackdropContainer.isHidden = true
        contentView.addSubview(duoTrailingBackdropContainer)

        duoTrailingBackdropImageView.contentMode = .scaleAspectFill
        duoTrailingBackdropImageView.clipsToBounds = true
        duoTrailingBackdropImageView.alpha = 0.52
        duoTrailingBackdropContainer.addSubview(duoTrailingBackdropImageView)

        duoTrailingBlurView.isUserInteractionEnabled = false
        duoTrailingBackdropContainer.addSubview(duoTrailingBlurView)

        duoTrailingTintView.backgroundColor = UIColor(red: 0.04, green: 0.05, blue: 0.09, alpha: 0.42)
        duoTrailingTintView.isUserInteractionEnabled = false
        duoTrailingBackdropContainer.addSubview(duoTrailingTintView)

        duoTrailingAlphaMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        duoTrailingAlphaMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        duoTrailingAlphaMaskLayer.colors = [
            UIColor.white.cgColor,
            UIColor.white.cgColor,
            UIColor.white.withAlphaComponent(0.86).cgColor,
            UIColor.white.withAlphaComponent(0.45).cgColor,
            UIColor.clear.cgColor,
        ]
        duoTrailingAlphaMaskLayer.locations = [0.0, 0.58, 0.78, 0.92, 1.0]
        duoTrailingBackdropContainer.layer.mask = duoTrailingAlphaMaskLayer

        // 6-stop smooth easing readability scrim mounted directly on `contentView.layer` (outside the
        // alpha-masked artworkContainer) so bright/white posters never double-attenuate text legibility,
        // fading completely to 0.0 well before the cell bottom edge for zero horizontal seam.
        editorialReadabilityScrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        editorialReadabilityScrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        editorialReadabilityScrimLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.06).cgColor,
            UIColor.black.withAlphaComponent(0.20).cgColor,
            UIColor.black.withAlphaComponent(0.32).cgColor,
            UIColor.black.withAlphaComponent(0.12).cgColor,
            UIColor.clear.cgColor,
        ]
        editorialReadabilityScrimLayer.locations = [0.0, 0.22, 0.42, 0.62, 0.78, 0.91]
        contentView.layer.addSublayer(editorialReadabilityScrimLayer)

        // Feathered radial optical cushion centered behind `editorialStack` to guarantee crystal-clear
        // contrast over bright-sky / pure-white posters without any boxy edge or bottom seam.
        editorialBackdropGlowLayer.type = .radial
        editorialBackdropGlowLayer.startPoint = CGPoint(x: 0.5, y: 0.5)
        editorialBackdropGlowLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        editorialBackdropGlowLayer.colors = [
            UIColor.black.withAlphaComponent(0.34).cgColor,
            UIColor.black.withAlphaComponent(0.24).cgColor,
            UIColor.black.withAlphaComponent(0.12).cgColor,
            UIColor.clear.cgColor,
        ]
        editorialBackdropGlowLayer.locations = [0.0, 0.42, 0.74, 1.0]
        contentView.layer.addSublayer(editorialBackdropGlowLayer)

        editorialStack.translatesAutoresizingMaskIntoConstraints = false
        editorialStack.axis = .vertical
        editorialStack.spacing = 8
        editorialStack.alignment = .center
        editorialStack.clipsToBounds = false
        contentView.addSubview(editorialStack)

        badgeRow.axis = .horizontal
        badgeRow.spacing = 7
        badgeRow.alignment = .center

        remarksPill.font = MarcoTypography.badge
        remarksPill.textColor = UIColor.white.withAlphaComponent(0.94)
        remarksPill.backgroundColor = UIColor.black.withAlphaComponent(0.44)
        remarksPill.layer.cornerCurve = .continuous
        remarksPill.clipsToBounds = true
        remarksPill.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        remarksPill.layer.borderWidth = 0.75
        remarksPill.contentInsets = UIEdgeInsets(top: 3, left: 10, bottom: 3, right: 10)
        remarksPill.textAlignment = .center
        remarksPill.lineBreakMode = .byTruncatingTail
        remarksPill.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        let heroRatingGold = UIColor(red: 0.976, green: 0.769, blue: 0.278, alpha: 1.0)
        ratingPill.overrideUserInterfaceStyle = .dark
        ratingPill.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .bold, textStyle: .caption2)
        ratingPill.textColor = MarcoColors.ratingGold
        ratingPill.backgroundColor = UIColor(red: 0.14, green: 0.10, blue: 0.03, alpha: 0.56)
        ratingPill.layer.cornerCurve = .continuous
        ratingPill.clipsToBounds = true
        ratingPill.layer.borderColor = heroRatingGold.withAlphaComponent(0.38).cgColor
        ratingPill.layer.borderWidth = 0.75
        ratingPill.contentInsets = UIEdgeInsets(top: 3, left: 9, bottom: 3, right: 9)
        ratingPill.textAlignment = .center
        ratingPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeRow.addArrangedSubview(remarksPill)
        badgeRow.addArrangedSubview(ratingPill)

        depthTitleView.translatesAutoresizingMaskIntoConstraints = false

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = MarcoTypography.cardSubtitle
        metaLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        metaLabel.textAlignment = .center
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        metaLabel.accessibilityIdentifier = "marco.home.hero.meta"
        Self.configureAtmosphericTextShadow(on: metaLabel)

        castLabel.translatesAutoresizingMaskIntoConstraints = false
        castLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        castLabel.textColor = UIColor.white.withAlphaComponent(0.88)
        castLabel.textAlignment = .center
        castLabel.numberOfLines = 1
        castLabel.lineBreakMode = .byTruncatingTail
        castLabel.isHidden = true
        castLabel.accessibilityIdentifier = "marco.home.hero.cast"
        Self.configureAtmosphericTextShadow(on: castLabel)

        overviewLabel.translatesAutoresizingMaskIntoConstraints = false
        overviewLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        overviewLabel.textColor = UIColor.white.withAlphaComponent(0.84)
        overviewLabel.textAlignment = .center
        overviewLabel.numberOfLines = 2
        overviewLabel.lineBreakMode = .byTruncatingTail
        overviewLabel.accessibilityIdentifier = "marco.home.hero.overview"
        Self.configureAtmosphericTextShadow(on: overviewLabel)

        configurePadHeroActionControls()

        editorialStack.addArrangedSubview(badgeRow)
        editorialStack.addArrangedSubview(depthTitleView)
        editorialStack.addArrangedSubview(metaLabel)
        editorialStack.addArrangedSubview(castLabel)
        editorialStack.addArrangedSubview(overviewLabel)

        let centerX = editorialStack.centerXAnchor.constraint(
            equalTo: contentView.leadingAnchor,
            constant: max(contentView.bounds.width * 0.5, 195)
        )
        centerX.priority = .defaultHigh
        let leadingC = editorialStack.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 20)
        let leadingFixedC = editorialStack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 36)
        leadingFixedC.priority = .defaultHigh
        let trailingC = editorialStack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -20)
        let maxW = editorialStack.widthAnchor.constraint(lessThanOrEqualToConstant: 540)
        let preferredStackWidth = editorialStack.widthAnchor.constraint(
            equalTo: contentView.widthAnchor,
            constant: -40
        )
        preferredStackWidth.priority = .defaultHigh
        let duoPreferredW = editorialStack.widthAnchor.constraint(equalToConstant: 360)
        duoPreferredW.priority = .defaultHigh

        let overviewMaxW = overviewLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 330)
        let bottomConstraint = editorialStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -28)
        let centerYConstraint = editorialStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor, constant: 12)
        centerYConstraint.priority = .defaultHigh

        editorialCenterXConstraint = centerX
        editorialLeadingConstraint = leadingC
        editorialLeadingFixedConstraint = leadingFixedC
        editorialTrailingConstraint = trailingC
        editorialMaxWidthConstraint = maxW
        editorialPreferredWidthConstraint = preferredStackWidth
        editorialDuoPreferredWidthConstraint = duoPreferredW
        editorialBottomConstraint = bottomConstraint
        editorialCenterYConstraint = centerYConstraint
        overviewMaxWidthConstraint = overviewMaxW

        let topGuardConstraint = editorialStack.topAnchor.constraint(
            greaterThanOrEqualTo: contentView.safeAreaLayoutGuide.topAnchor,
            constant: 50
        )
        topGuardConstraint.priority = .defaultHigh

        NSLayoutConstraint.activate([
            remarksPill.heightAnchor.constraint(equalToConstant: 23),
            ratingPill.heightAnchor.constraint(equalToConstant: 23),
            badgeRow.widthAnchor.constraint(lessThanOrEqualTo: editorialStack.widthAnchor),

            centerX,
            leadingC,
            trailingC,
            maxW,
            preferredStackWidth,
            topGuardConstraint,
            bottomConstraint,

            depthTitleView.widthAnchor.constraint(equalTo: editorialStack.widthAnchor),
            metaLabel.widthAnchor.constraint(lessThanOrEqualTo: editorialStack.widthAnchor),
            castLabel.widthAnchor.constraint(lessThanOrEqualTo: editorialStack.widthAnchor),
            overviewMaxW,
        ])
        updateTraitMetrics()
    }

    private func configurePadHeroActionControls() {
        padHeroActionRow.translatesAutoresizingMaskIntoConstraints = false
        padHeroActionRow.axis = .horizontal
        padHeroActionRow.spacing = 12
        padHeroActionRow.alignment = .center

        let obsidianInk = UIColor(red: 0.043, green: 0.047, blue: 0.063, alpha: 1.0)
        padHeroPlayButton.translatesAutoresizingMaskIntoConstraints = false
        padHeroPlayButton.accessibilityIdentifier = "marco.home.pad_hero.play_cta"
        padHeroPlayButton.accessibilityLabel = "立即播放"
        let playGlyph = MarcoSymbols.image("play.fill", pointSize: 13.5, weight: .bold)
        if #available(iOS 15.0, *) {
            var cfg = UIButton.Configuration.filled()
            cfg.title = "立即播放"
            cfg.image = playGlyph
            cfg.imagePadding = 8
            cfg.baseBackgroundColor = .white
            cfg.baseForegroundColor = obsidianInk
            cfg.cornerStyle = .capsule
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 22, bottom: 10, trailing: 24)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 15.5, weight: .semibold)
                return out
            }
            padHeroPlayButton.configuration = cfg
        } else {
            padHeroPlayButton.setTitle("立即播放", for: .normal)
            padHeroPlayButton.setImage(playGlyph?.withRenderingMode(.alwaysTemplate), for: .normal)
            padHeroPlayButton.setTitleColor(obsidianInk, for: .normal)
            padHeroPlayButton.tintColor = obsidianInk
            padHeroPlayButton.backgroundColor = .white
            padHeroPlayButton.titleLabel?.font = UIFont.systemFont(ofSize: 15.5, weight: .semibold)
            padHeroPlayButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 22, bottom: 10, right: 24)
            padHeroPlayButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -4, bottom: 0, right: 4)
            padHeroPlayButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: -4)
            padHeroPlayButton.applyContinuousCorners(22)
        }
        padHeroPlayButton.addTarget(self, action: #selector(handlePadHeroPlayTap), for: .touchUpInside)

        padHeroFavoriteGlass.translatesAutoresizingMaskIntoConstraints = false
        padHeroFavoriteGlass.overrideUserInterfaceStyle = .dark

        padHeroFavoriteButton.translatesAutoresizingMaskIntoConstraints = false
        padHeroFavoriteButton.accessibilityIdentifier = "marco.home.pad_hero.favorite_cta"
        padHeroFavoriteButton.addTarget(self, action: #selector(handlePadHeroFavoriteTap), for: .touchUpInside)
        padHeroFavoriteGlass.contentView.addSubview(padHeroFavoriteButton)

        NSLayoutConstraint.activate([
            padHeroPlayButton.heightAnchor.constraint(equalToConstant: 44),
            padHeroFavoriteGlass.heightAnchor.constraint(equalToConstant: 44),
            padHeroFavoriteButton.topAnchor.constraint(equalTo: padHeroFavoriteGlass.contentView.topAnchor),
            padHeroFavoriteButton.bottomAnchor.constraint(equalTo: padHeroFavoriteGlass.contentView.bottomAnchor),
            padHeroFavoriteButton.leadingAnchor.constraint(equalTo: padHeroFavoriteGlass.contentView.leadingAnchor),
            padHeroFavoriteButton.trailingAnchor.constraint(equalTo: padHeroFavoriteGlass.contentView.trailingAnchor),
        ])

        padHeroActionRow.addArrangedSubview(padHeroPlayButton)
        padHeroActionRow.addArrangedSubview(padHeroFavoriteGlass)
        updatePadHeroFavoriteState(isFavorite: false)
    }

    func updatePadHeroFavoriteState(isFavorite: Bool) {
        currentIsFavorite = isFavorite
        let title = isFavorite ? "已收藏" : "收藏"
        let symbolName = isFavorite ? "checkmark" : "plus"
        let glyph = MarcoSymbols.image(symbolName, pointSize: 13.5, weight: .semibold)
        let inkColor: UIColor = isFavorite ? MarcoColors.ratingGold : .white
        padHeroFavoriteButton.accessibilityLabel = title
        if #available(iOS 15.0, *) {
            var cfg = UIButton.Configuration.plain()
            cfg.title = title
            cfg.image = glyph
            cfg.imagePadding = 6
            cfg.baseForegroundColor = inkColor
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 20)
            cfg.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var out = incoming
                out.font = UIFont.systemFont(ofSize: 15.0, weight: .semibold)
                return out
            }
            padHeroFavoriteButton.configuration = cfg
        } else {
            padHeroFavoriteButton.setTitle(title, for: .normal)
            padHeroFavoriteButton.setImage(glyph?.withRenderingMode(.alwaysTemplate), for: .normal)
            padHeroFavoriteButton.setTitleColor(inkColor, for: .normal)
            padHeroFavoriteButton.tintColor = inkColor
            padHeroFavoriteButton.titleLabel?.font = UIFont.systemFont(ofSize: 15.0, weight: .semibold)
            padHeroFavoriteButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 18, bottom: 10, right: 20)
            padHeroFavoriteButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
            padHeroFavoriteButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 3, bottom: 0, right: -3)
        }
    }

    private func syncPadSpatialActionRowMounted(_ shouldMount: Bool) {
        if shouldMount {
            if !isPadSpatialHeroMounted || padHeroActionRow.superview !== editorialStack {
                editorialStack.addArrangedSubview(padHeroActionRow)
                isPadSpatialHeroMounted = true
            }
        } else {
            if isPadSpatialHeroMounted || padHeroActionRow.superview != nil {
                editorialStack.removeArrangedSubview(padHeroActionRow)
                padHeroActionRow.removeFromSuperview()
                isPadSpatialHeroMounted = false
            }
        }
    }

    @objc private func handlePadHeroPlayTap() {
        MarcoHaptics.selection()
        onPadHeroPlayTapped?()
    }

    @objc private func handlePadHeroFavoriteTap() {
        MarcoHaptics.light()
        onPadHeroFavoriteTapped?()
    }

    private func resolvedPostureSnapshot() -> MarcoPostureSnapshot {
        let b = contentView.bounds
        let resolvedWindow: UIWindow? = {
            if let attached = window {
                return attached
            }
            let activeWindows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap { $0.windows }
            return activeWindows.first(where: { $0.isKeyWindow }) ?? activeWindows.first
        }()
        let winSize = resolvedWindow?.bounds.size ?? UIScreen.main.bounds.size
        let probeW = winSize.width > 1 ? winSize.width : (b.width > 1 ? b.width : 390)
        let probeH = winSize.height > 1 ? winSize.height : (b.height > 1 ? b.height : 844)
        let physicalInsets = resolvedWindow?.safeAreaInsets ?? .zero
        let effectiveTraits = window != nil ? traitCollection : (resolvedWindow?.traitCollection ?? traitCollection)
        return MarcoFormFactorPostureCoordinator.shared.snapshot(
            for: CGSize(width: probeW, height: probeH),
            traitCollection: effectiveTraits,
            safeAreaInsets: physicalInsets,
            windowScene: resolvedWindow?.windowScene,
            window: resolvedWindow,
            rootView: resolvedWindow?.rootViewController?.view
        )
    }

    var isUsingWidescreenCompositeForTesting: Bool {
        isUsingWidescreenComposite
    }

    private func isDualCabinLayout(for snapshot: MarcoPostureSnapshot) -> Bool {
        // In V22 Book mode, Home mounts the Hero inside the dedicated leadingPaneRect split container (`0..455pt`),
        // so the cell itself only splits when hosted inside a full-width canvas wider than trailingPaneRect.minX + 160.
        let b = contentView.bounds
        let effectiveW = b.width > 1 ? b.width : snapshot.bounds.width
        return snapshot.isDuoUnfoldedDualCabin
            && snapshot.leadingPaneRect.width > 100
            && snapshot.trailingPaneRect.width > 100
            && effectiveW >= snapshot.trailingPaneRect.minX + 160.0
    }

    private func isPadSpatialHeroLayout(for snapshot: MarcoPostureSnapshot) -> Bool {
        snapshot.posture == .padLandscape || snapshot.posture == .padPortrait
    }

    private func isDuoOuterCompactLeftAlignedLayout(for snapshot: MarcoPostureSnapshot) -> Bool {
        snapshot.posture == .duoOuterCompact
    }

    private func isDuoLandscapeLeftAlignedLayout(for snapshot: MarcoPostureSnapshot) -> Bool {
        snapshot.posture == .duoInnerLandscape || snapshot.posture == .duoOuterLandscape
    }

    private func isDuoLeftAlignedEditorialLayout(for snapshot: MarcoPostureSnapshot) -> Bool {
        isDuoOuterCompactLeftAlignedLayout(for: snapshot) || isDuoLandscapeLeftAlignedLayout(for: snapshot)
    }

    private func usesLeftAlignedEditorialHero(for snapshot: MarcoPostureSnapshot) -> Bool {
        isPadSpatialHeroLayout(for: snapshot) || isDuoLeftAlignedEditorialLayout(for: snapshot)
    }

    private func effectiveLeadingDockClearance(for snapshot: MarcoPostureSnapshot) -> CGFloat {
        guard snapshot.usesVerticalSideDock, snapshot.verticalBarEdge == .leading else { return 0.0 }
        // If already hosted inside a split pane that excludes the dock edge, avoid double-insetting.
        if snapshot.isDuoBook && contentView.bounds.width > 1 && contentView.bounds.width <= snapshot.leadingPaneRect.width + 2.0 {
            return 0.0
        }
        return max(safeAreaInsets.left, snapshot.contentLeftInsetForVerticalDock)
    }

    private func effectiveTrailingDockClearance(for snapshot: MarcoPostureSnapshot) -> CGFloat {
        guard snapshot.usesVerticalSideDock, snapshot.verticalBarEdge == .trailing else { return 0.0 }
        if snapshot.isDuoBook && contentView.bounds.width > 1 && contentView.bounds.width <= snapshot.leadingPaneRect.width + 2.0 {
            return 0.0
        }
        return max(trailingDockClearanceOverride, safeAreaInsets.right, snapshot.contentRightInsetForVerticalDock)
    }

    private func titleDimensions(for snapshot: MarcoPostureSnapshot) -> (maxWidth: CGFloat, maxHeight: CGFloat, fallbackMaxFont: CGFloat) {
        let isCompactVertical = traitCollection.verticalSizeClass == .compact
        let w = contentView.bounds.width > 1 ? contentView.bounds.width : snapshot.bounds.width
        switch snapshot.posture {
        case .padLandscape:
            let availableWidth = max(280.0, w - 72.0)
            let maxW = min(580.0, availableWidth)
            return (maxW, 104.0, 42.0)
        case .padPortrait:
            let availableWidth = max(260.0, w - 56.0)
            let maxW = min(540.0, availableWidth)
            return (maxW, 96.0, 38.0)
        case .duoInnerLandscape:
            let spec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
                for: snapshot.metrics,
                containerWidth: Double(w),
                safeAreaLeft: Double(safeAreaInsets.left),
                safeAreaRight: Double(max(trailingDockClearanceOverride, safeAreaInsets.right)),
                clearsVerticalRail: true
            )
            let titleMaxWidth = min(max(CGFloat(spec.maxTitleWidth), 280.0), 560.0)
            return (titleMaxWidth, 104.0, 42.0)
        case .duoPartiallyFolded:
            if snapshot.isDuoBook {
                let paneW = isDualCabinLayout(for: snapshot) ? snapshot.trailingPaneRect.width : w
                let pad: CGFloat = paneW >= 300 ? 20.0 : 12.0
                let paneMaxW = max(160.0, min(380.0, paneW - pad * 2.0))
                return (paneMaxW, 84.0, 34.0)
            }
            let titleMaxWidth = min(max(w - 40.0, 240.0), 420.0)
            let titleMaxHeight: CGFloat = 72.0
            return (titleMaxWidth, titleMaxHeight, 34.0)
        case .duoOuterCompact:
            let insets = DuoPostureLayoutMath.duoOuterCompactEditorialHorizontalInsets(
                for: snapshot.metrics,
                safeAreaLeft: Double(safeAreaInsets.left),
                safeAreaRight: Double(max(trailingDockClearanceOverride, safeAreaInsets.right))
            )
            let usableW = max(160.0, w - CGFloat(insets.leading) - CGFloat(insets.trailing))
            let titleMaxWidth = min(max(usableW, 160.0), 356.0)
            let titleMaxHeight: CGFloat = isCompactVertical ? 64.0 : 96.0
            return (titleMaxWidth, titleMaxHeight, 38.0)
        case .duoOuterLandscape:
            let spec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
                for: snapshot.metrics,
                containerWidth: Double(w),
                safeAreaLeft: Double(safeAreaInsets.left),
                safeAreaRight: Double(max(trailingDockClearanceOverride, safeAreaInsets.right)),
                clearsVerticalRail: true
            )
            let titleMaxWidth = min(max(CGFloat(spec.maxTitleWidth), 220.0), 440.0)
            return (titleMaxWidth, 104.0, 42.0)
        case .duoInnerPortrait:
            let titleMaxWidth = min(max(w - 40.0, 260.0), 480.0)
            let titleMaxHeight: CGFloat = isCompactVertical ? 48.0 : 88.0
            return (titleMaxWidth, titleMaxHeight, 36.0)
        case .compactPhone:
            let titleMaxWidth = min(max(w - 40.0, 260.0), 350.0)
            let titleMaxHeight: CGFloat = isCompactVertical ? 48.0 : 74.0
            return (titleMaxWidth, titleMaxHeight, 32.0)
        }
    }

    private static func configureAtmosphericTextShadow(on label: UILabel) {
        label.clipsToBounds = false
        label.layer.masksToBounds = false
        label.layer.shadowColor = UIColor.black.cgColor
        label.layer.shadowOffset = CGSize(width: 0, height: 2)
        label.layer.shadowRadius = 7.0
        label.layer.shadowOpacity = 0.62
    }

    private static func makeEditorialAttributedText(
        _ text: String,
        font: UIFont,
        color: UIColor,
        lineSpacing: CGFloat = 0,
        alignment: NSTextAlignment = .center
    ) -> NSAttributedString {
        let contactShadow = NSShadow()
        contactShadow.shadowColor = UIColor.black.withAlphaComponent(0.72)
        contactShadow.shadowOffset = CGSize(width: 0, height: 1)
        contactShadow.shadowBlurRadius = 2.0

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = alignment
        paragraph.lineBreakMode = .byTruncatingTail
        if lineSpacing > 0 {
            paragraph.lineSpacing = lineSpacing
        }

        return NSAttributedString(
            string: text,
            attributes: [
                .font: font,
                .foregroundColor: color,
                .shadow: contactShadow,
                .paragraphStyle: paragraph,
            ]
        )
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        widescreenCompositeTask?.cancel()
        widescreenCompositeTask = nil
        widescreenCompositeGeneration &+= 1
        if let token = textlessLoadToken {
            PosterImageLoader.shared.cancelTextlessKeyArtLoad(token)
            textlessLoadToken = nil
        }
        textlessRequestGeneration &+= 1
        hasAppliedTextlessKeyArt = false
        currentVideoId = nil
        currentPosterUrl = ""
        currentPreferPortrait = nil
        currentTargetAspectRatio = nil
        currentArtworkAspectBucket = nil
        isRotationTransitionInFlight = false
        currentIsPrivate = false
        currentIsDuoDualCabin = false
        currentTmdbApiKey = ""
        trailingDockClearanceOverride = 0
        hasLoadedRealImage = false
        needsArtworkReload = false
        rawArtworkImage = nil
        isUsingWidescreenComposite = false
        lastWidescreenStageSize = .zero
        lastAppliedTitleMaxWidth = 0
        lastAppliedTitleMaxHeight = 0
        lastHeroConfig = nil
        artworkView.image = nil
        duoTrailingBackdropImageView.image = nil
        overscrollAmount = 0
        lastHorizontalRel = 0
        lastContainerWidth = 0
        lastVerticalOffset = 0
        lastTilt = .zero
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artworkView.layer.contentsRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        artworkView.layer.transform = CATransform3DIdentity
        badgeRow.layer.transform = CATransform3DIdentity
        metaLabel.layer.transform = CATransform3DIdentity
        castLabel.layer.transform = CATransform3DIdentity
        overviewLabel.layer.transform = CATransform3DIdentity
        padHeroActionRow.layer.transform = CATransform3DIdentity
        CATransaction.commit()
        metaLabel.attributedText = nil
        metaLabel.text = nil
        castLabel.attributedText = nil
        castLabel.text = nil
        castLabel.isHidden = true
        overviewLabel.attributedText = nil
        overviewLabel.text = nil
        overviewLabel.isHidden = true
        depthTitleView.prepareForReuse()
        onDominantColorResolved = nil
        onPadHeroPlayTapped = nil
        onPadHeroFavoriteTapped = nil
    }

    override func layoutSubviews() {
        updateTraitMetrics()
        super.layoutSubviews()
        layoutArtworkBaseGeometry()
        reevaluateWidescreenCompositeIfNeeded()
        applyThreePlaneParallax(
            horizontalRelativeOffset: lastHorizontalRel,
            containerWidth: max(lastContainerWidth, contentView.bounds.width),
            verticalScrollOffset: lastVerticalOffset,
            tilt: lastTilt
        )
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            refreshForPostureChange()
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            updateTraitMetrics()
            setNeedsLayout()
        }
    }

    func refreshForPostureChange() {
        updateTraitMetrics()
        layoutArtworkBaseGeometry()
        reevaluateWidescreenCompositeIfNeeded()
        applyThreePlaneParallax(
            horizontalRelativeOffset: lastHorizontalRel,
            containerWidth: max(lastContainerWidth, contentView.bounds.width),
            verticalScrollOffset: lastVerticalOffset,
            tilt: lastTilt
        )
        setNeedsLayout()
    }

    private func updateTraitMetrics() {
        let snapshot = resolvedPostureSnapshot()
        let isCompactVertical = traitCollection.verticalSizeClass == .compact || snapshot.isDuoOuterLandscape
        let isPadSpatial = isPadSpatialHeroLayout(for: snapshot)
        let isDuoLeftAligned = isDuoLeftAlignedEditorialLayout(for: snapshot)
        let usesLeftAligned = isPadSpatial || isDuoLeftAligned
        let targetTitleAlignment: NSTextAlignment = usesLeftAligned ? .left : .center
        let targetTextAlignment: NSTextAlignment = usesLeftAligned ? .left : .center
        let b = contentView.bounds
        let effectiveW = b.width > 1 ? b.width : snapshot.bounds.width
        let titleSpec = titleDimensions(for: snapshot)

        syncPadSpatialActionRowMounted(isPadSpatial)

        let targetStackAlignment: UIStackView.Alignment = usesLeftAligned ? .leading : .center
        let alignmentFlipped = (editorialStack.alignment != targetStackAlignment)
        if alignmentFlipped {
            editorialStack.alignment = targetStackAlignment
            metaLabel.textAlignment = targetTextAlignment
            castLabel.textAlignment = targetTextAlignment
            overviewLabel.textAlignment = targetTextAlignment
        }

        if abs(depthTitleView.preferredFallbackMaxFontSize - titleSpec.fallbackMaxFont) > 0.1 {
            depthTitleView.preferredFallbackMaxFontSize = titleSpec.fallbackMaxFont
        }
        if let cfg = lastHeroConfig,
           currentVideoId == cfg.video.id
        {
            if abs(lastAppliedTitleMaxWidth - titleSpec.maxWidth) > 2.0
                || abs(lastAppliedTitleMaxHeight - titleSpec.maxHeight) > 2.0
                || lastAppliedTitleAlignment != targetTitleAlignment
            {
                lastAppliedTitleMaxWidth = titleSpec.maxWidth
                lastAppliedTitleMaxHeight = titleSpec.maxHeight
                lastAppliedTitleAlignment = targetTitleAlignment
                depthTitleView.configure(
                    video: cfg.video,
                    override: cfg.override,
                    headers: cfg.headers,
                    tmdbApiKey: cfg.tmdbApiKey,
                    isPrivate: cfg.isPrivate,
                    maxWidth: titleSpec.maxWidth,
                    maxHeight: titleSpec.maxHeight,
                    alignment: targetTitleAlignment
                )
            }
            if alignmentFlipped {
                applyEditorialMetadata(video: cfg.video)
            }
        }

        if isDualCabinLayout(for: snapshot) {
            let trailing = snapshot.trailingPaneRect
            let pad: CGFloat = trailing.width >= 300 ? 20.0 : 12.0
            let availableInBounds = max(120.0, effectiveW - trailing.minX - pad * 2.0)
            let paneMaxW = max(120.0, min(420.0, min(trailing.width - pad * 2.0, availableInBounds)))
            let trailingEdgeClearance = max(pad, effectiveW - trailing.maxX + pad)
            let safeLead = min(trailing.minX + pad, max(12.0, effectiveW - trailingEdgeClearance - 120.0))
            let safeCenterX = min(max(trailing.midX, safeLead + paneMaxW * 0.5), effectiveW - trailingEdgeClearance - paneMaxW * 0.5)

            if editorialLeadingFixedConstraint?.isActive == true {
                editorialLeadingFixedConstraint?.isActive = false
            }
            if editorialCenterXConstraint?.isActive == false {
                editorialCenterXConstraint?.isActive = true
            }
            if editorialPreferredWidthConstraint?.isActive == true {
                editorialPreferredWidthConstraint?.isActive = false
            }
            if let c = editorialDuoPreferredWidthConstraint, abs(c.constant - paneMaxW) > 0.5 {
                c.constant = paneMaxW
            }
            if editorialDuoPreferredWidthConstraint?.isActive == false {
                editorialDuoPreferredWidthConstraint?.isActive = true
            }
            if let c = editorialMaxWidthConstraint, abs(c.constant - paneMaxW) > 0.5 {
                c.constant = paneMaxW
            }
            if let c = editorialCenterXConstraint, abs(c.constant - safeCenterX) > 0.5 {
                c.constant = safeCenterX
            }
            if let c = editorialLeadingConstraint, abs(c.constant - safeLead) > 0.5 {
                c.constant = safeLead
            }
            if let c = editorialTrailingConstraint, abs(c.constant - (-trailingEdgeClearance)) > 0.5 {
                c.constant = -trailingEdgeClearance
            }
            if editorialBottomConstraint?.isActive == true {
                editorialBottomConstraint?.isActive = false
            }
            if editorialCenterYConstraint?.isActive == false {
                editorialCenterYConstraint?.isActive = true
            }

            let targetOverviewW = min(360.0, paneMaxW)
            if let c = overviewMaxWidthConstraint, abs(c.constant - targetOverviewW) > 0.5 {
                c.constant = targetOverviewW
            }
        } else if isPadSpatial {
            let leadingMargin: CGFloat = (snapshot.posture == .padLandscape) ? 36.0 : 28.0
            let targetStackMaxW: CGFloat = (snapshot.posture == .padLandscape) ? 580.0 : 540.0
            let targetOverviewW: CGFloat = (snapshot.posture == .padLandscape) ? 520.0 : 480.0

            if editorialDuoPreferredWidthConstraint?.isActive == true {
                editorialDuoPreferredWidthConstraint?.isActive = false
            }
            if editorialCenterXConstraint?.isActive == true {
                editorialCenterXConstraint?.isActive = false
            }
            if let c = editorialLeadingFixedConstraint, abs(c.constant - leadingMargin) > 0.5 {
                c.constant = leadingMargin
            }
            if editorialLeadingFixedConstraint?.isActive == false {
                editorialLeadingFixedConstraint?.isActive = true
            }
            if let c = editorialLeadingConstraint, abs(c.constant - leadingMargin) > 0.5 {
                c.constant = leadingMargin
            }
            if let c = editorialTrailingConstraint, abs(c.constant - (-leadingMargin)) > 0.5 {
                c.constant = -leadingMargin
            }
            let preferredWidthDelta = -(leadingMargin * 2.0)
            if let c = editorialPreferredWidthConstraint, abs(c.constant - preferredWidthDelta) > 0.5 {
                c.constant = preferredWidthDelta
            }
            if editorialPreferredWidthConstraint?.isActive == false {
                editorialPreferredWidthConstraint?.isActive = true
            }
            if let c = editorialMaxWidthConstraint, abs(c.constant - targetStackMaxW) > 0.5 {
                c.constant = targetStackMaxW
            }
            if editorialCenterYConstraint?.isActive == true {
                editorialCenterYConstraint?.isActive = false
            }
            if editorialBottomConstraint?.isActive == false {
                editorialBottomConstraint?.isActive = true
            }
            if let c = overviewMaxWidthConstraint, abs(c.constant - targetOverviewW) > 0.5 {
                c.constant = targetOverviewW
            }
        } else if isDuoLeftAligned {
            // V24/V25 folded outer (`.duoOuterCompact`, `.duoOuterLandscape`) & unfolded inner landscape
            // (`.duoInnerLandscape`) left-aligned editorial typography:
            // collinear with top-left Logo (`leading = 20.0pt`, or rail-mirrored when `.leading`), opposite edge
            // strictly clearing the vertical control rail band + `12pt` buffer.
            let insets = DuoPostureLayoutMath.duoOuterCompactEditorialHorizontalInsets(
                for: snapshot.metrics,
                safeAreaLeft: Double(safeAreaInsets.left),
                safeAreaRight: Double(max(trailingDockClearanceOverride, safeAreaInsets.right))
            )
            let leadingMargin = CGFloat(insets.leading)
            let trailingMargin = CGFloat(insets.trailing)
            let usableW = max(160.0, effectiveW - leadingMargin - trailingMargin)
            let targetStackMaxW: CGFloat
            let targetOverviewW: CGFloat
            switch snapshot.posture {
            case .duoInnerLandscape:
                targetStackMaxW = max(280.0, min(560.0, usableW))
                targetOverviewW = max(240.0, min(500.0, usableW))
            case .duoOuterLandscape:
                targetStackMaxW = max(220.0, min(460.0, usableW))
                targetOverviewW = max(200.0, min(420.0, usableW))
            default:
                targetStackMaxW = max(160.0, min(420.0, usableW))
                targetOverviewW = max(160.0, min(356.0, usableW))
            }

            if editorialDuoPreferredWidthConstraint?.isActive == true {
                editorialDuoPreferredWidthConstraint?.isActive = false
            }
            if editorialCenterXConstraint?.isActive == true {
                editorialCenterXConstraint?.isActive = false
            }
            if let c = editorialLeadingFixedConstraint, abs(c.constant - leadingMargin) > 0.5 {
                c.constant = leadingMargin
            }
            if editorialLeadingFixedConstraint?.isActive == false {
                editorialLeadingFixedConstraint?.isActive = true
            }
            if let c = editorialLeadingConstraint, abs(c.constant - leadingMargin) > 0.5 {
                c.constant = leadingMargin
            }
            if let c = editorialTrailingConstraint, abs(c.constant - (-trailingMargin)) > 0.5 {
                c.constant = -trailingMargin
            }
            let preferredWidthDelta = -(leadingMargin + trailingMargin)
            if let c = editorialPreferredWidthConstraint, abs(c.constant - preferredWidthDelta) > 0.5 {
                c.constant = preferredWidthDelta
            }
            if editorialPreferredWidthConstraint?.isActive == false {
                editorialPreferredWidthConstraint?.isActive = true
            }
            if let c = editorialMaxWidthConstraint, abs(c.constant - targetStackMaxW) > 0.5 {
                c.constant = targetStackMaxW
            }
            if editorialCenterYConstraint?.isActive == true {
                editorialCenterYConstraint?.isActive = false
            }
            if editorialBottomConstraint?.isActive == false {
                editorialBottomConstraint?.isActive = true
            }
            if let c = overviewMaxWidthConstraint, abs(c.constant - targetOverviewW) > 0.5 {
                c.constant = targetOverviewW
            }
        } else {
            let leftClearance: CGFloat = snapshot.usesVerticalSideDock ? effectiveLeadingDockClearance(for: snapshot) : 0.0
            let rightClearance: CGFloat = snapshot.usesVerticalSideDock ? effectiveTrailingDockClearance(for: snapshot) : 0.0
            let horizontalPad: CGFloat = snapshot.isDuoOuter ? 16.0 : 20.0
            let usableW = max(160.0, effectiveW - leftClearance - rightClearance)

            let targetStackMaxW: CGFloat
            let targetOverviewW: CGFloat
            switch snapshot.posture {
            case .duoInnerPortrait:
                targetStackMaxW = 540.0
                targetOverviewW = 440.0
            case .duoInnerLandscape:
                targetStackMaxW = max(220.0, min(560.0, usableW - horizontalPad * 2.0))
                targetOverviewW = max(220.0, min(460.0, usableW - horizontalPad * 2.0))
            case .duoOuterCompact, .duoOuterLandscape:
                targetStackMaxW = max(160.0, min(540.0, usableW - horizontalPad * 2.0))
                targetOverviewW = max(160.0, min(isCompactVertical ? 360.0 : 320.0, usableW - horizontalPad * 2.0))
            case .compactPhone, .duoPartiallyFolded, .padLandscape, .padPortrait:
                targetStackMaxW = min(540.0, max(180.0, usableW - horizontalPad * 2.0))
                targetOverviewW = min(isCompactVertical ? 420.0 : 330.0, max(180.0, usableW - horizontalPad * 2.0))
            }

            if editorialLeadingFixedConstraint?.isActive == true {
                editorialLeadingFixedConstraint?.isActive = false
            }
            if editorialCenterXConstraint?.isActive == false {
                editorialCenterXConstraint?.isActive = true
            }
            if editorialDuoPreferredWidthConstraint?.isActive == true {
                editorialDuoPreferredWidthConstraint?.isActive = false
            }
            let preferredWidthDelta = -(leftClearance + rightClearance + horizontalPad * 2.0)
            if let c = editorialPreferredWidthConstraint, abs(c.constant - preferredWidthDelta) > 0.5 {
                c.constant = preferredWidthDelta
            }
            if editorialPreferredWidthConstraint?.isActive == false {
                editorialPreferredWidthConstraint?.isActive = true
            }
            if let c = editorialMaxWidthConstraint, abs(c.constant - targetStackMaxW) > 0.5 {
                c.constant = targetStackMaxW
            }
            let targetCenterX = leftClearance + usableW * 0.5
            if let c = editorialCenterXConstraint, abs(c.constant - targetCenterX) > 0.5 {
                c.constant = targetCenterX
            }
            let targetLeading = leftClearance + horizontalPad
            if let c = editorialLeadingConstraint, abs(c.constant - targetLeading) > 0.5 {
                c.constant = targetLeading
            }
            let targetTrailing = -(rightClearance + horizontalPad)
            if let c = editorialTrailingConstraint, abs(c.constant - targetTrailing) > 0.5 {
                c.constant = targetTrailing
            }
            if editorialCenterYConstraint?.isActive == true {
                editorialCenterYConstraint?.isActive = false
            }
            if editorialBottomConstraint?.isActive == false {
                editorialBottomConstraint?.isActive = true
            }

            if let c = overviewMaxWidthConstraint, abs(c.constant - targetOverviewW) > 0.5 {
                c.constant = targetOverviewW
            }
        }

        let targetBottom: CGFloat = isCompactVertical
            ? -16
            : ((snapshot.posture == .duoOuterCompact || snapshot.posture == .duoInnerLandscape)
                ? -12
                : (snapshot.posture == .padLandscape ? -38 : -28))
        if editorialBottomConstraint?.constant != targetBottom {
            editorialBottomConstraint?.constant = targetBottom
        }

        let targetSpacing: CGFloat = isCompactVertical ? 5 : 8
        if abs(editorialStack.spacing - targetSpacing) > 0.1 {
            editorialStack.spacing = targetSpacing
        }

        let targetLines = isCompactVertical ? 1 : 2
        if overviewLabel.numberOfLines != targetLines {
            overviewLabel.numberOfLines = targetLines
        }
        updateEditorialCustomSpacing()
    }

    private func updateEditorialCustomSpacing() {
        let isCompactVertical = traitCollection.verticalSizeClass == .compact
        let key = "\(isCompactVertical ? 1 : 0)|\(isPadSpatialHeroMounted ? 1 : 0)"
        guard key != lastEditorialSpacingKey else { return }
        lastEditorialSpacingKey = key
        editorialStack.setCustomSpacing(isCompactVertical ? 4 : 6, after: badgeRow)
        editorialStack.setCustomSpacing(isCompactVertical ? 6 : 9, after: depthTitleView)
        editorialStack.setCustomSpacing(isCompactVertical ? 3 : 5, after: metaLabel)
        editorialStack.setCustomSpacing(isCompactVertical ? 4 : 6, after: castLabel)
        if isPadSpatialHeroMounted {
            editorialStack.setCustomSpacing(14, after: overviewLabel)
        }
    }

    /// Zeroes all 3-Plane CATransform3D parallax layers and synchronizes artwork `scaleAspectFill` /
    /// `contentsRect` / mask frames inside `CATransaction.setDisableActions(true)` during rotation so folded
    /// outer screen and unfolded transitions never stretch, squash, or bounce.
    func prepareForRotationTransition(
        targetBoundsSize: CGSize,
        targetSnapshot: MarcoPostureSnapshot
    ) {
        isRotationTransitionInFlight = true
        lastHorizontalRel = 0
        lastVerticalOffset = 0
        lastTilt = .zero
        overscrollAmount = 0

        let effectiveW = targetBoundsSize.width > 1.0 ? targetBoundsSize.width : max(contentView.bounds.width, 1.0)
        let effectiveH = targetBoundsSize.height > 1.0 ? targetBoundsSize.height : max(contentView.bounds.height, 1.0)
        let isDualCabin = isDualCabinLayout(for: targetSnapshot)
        let artworkW = isDualCabin ? targetSnapshot.leadingPaneRect.width : effectiveW
        let stageSize = CGSize(width: artworkW, height: effectiveH)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        artworkView.layer.transform = CATransform3DIdentity
        badgeRow.layer.transform = CATransform3DIdentity
        metaLabel.layer.transform = CATransform3DIdentity
        castLabel.layer.transform = CATransform3DIdentity
        overviewLabel.layer.transform = CATransform3DIdentity
        if isPadSpatialHeroMounted {
            padHeroActionRow.layer.transform = CATransform3DIdentity
        }
        depthTitleView.applyPlane2Motion(
            horizontalRelativeOffset: 0,
            containerWidth: effectiveW,
            verticalScrollOffset: 0,
            tiltOffset: .zero,
            tiltShadowOffset: .zero
        )

        artworkContainer.frame = CGRect(x: 0, y: 0, width: artworkW, height: effectiveH)
        artworkView.bounds = CGRect(origin: .zero, size: stageSize)
        artworkView.center = CGPoint(x: artworkW * 0.5, y: effectiveH * 0.5)
        artworkAlphaMaskLayer.frame = artworkContainer.bounds
        let safeTop = max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0)
        topVignetteLayer.frame = CGRect(x: 0, y: 0, width: artworkW, height: safeTop + 86.0)
        artworkView.contentMode = .scaleAspectFill
        let stageBucket = HeroArtworkAspectBucket.classify(
            aspectRatio: Double(max(stageSize.width, 1.0) / max(stageSize.height, 1.0))
        )
        let usesUpperThirdLandscapeCrop = (targetSnapshot.posture == .padLandscape
            || targetSnapshot.posture == .duoInnerLandscape
            || targetSnapshot.posture == .duoOuterLandscape
            || stageBucket == .landscape)
        if usesUpperThirdLandscapeCrop, let raw = rawArtworkImage {
            PosterImageLoader.applyUpperThirdCinematicCrop(
                to: artworkView,
                image: raw,
                stageSize: stageSize
            )
        } else {
            let unitRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
            if artworkView.layer.contentsRect != unitRect {
                artworkView.layer.contentsRect = unitRect
            }
        }
        updateTraitMetrics()
    }

    func endRotationTransition() {
        isRotationTransitionInFlight = false
    }

    /// Pure-GPU 120Hz 3-plane CATransform3D parallax (Plane 0 poster, Plane 1 metadata, Plane 2 depth title + gyro tilt).
    func applyThreePlaneParallax(
        horizontalRelativeOffset clampedRel: CGFloat,
        containerWidth: CGFloat,
        verticalScrollOffset offsetY: CGFloat,
        tilt: DeviceTiltParallaxDriver.TiltOffset
    ) {
        let effectiveWidth = max(containerWidth, contentView.bounds.width, 1.0)
        let boundedRel = max(-effectiveWidth, min(effectiveWidth, clampedRel))
        lastHorizontalRel = boundedRel
        lastContainerWidth = effectiveWidth
        lastVerticalOffset = offsetY
        lastTilt = tilt

        let snapshot = resolvedPostureSnapshot()
        let isDualCabin = isDualCabinLayout(for: snapshot)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let nextOverscroll = max(0, -offsetY)
        let b = contentView.bounds
        if b.width > 1 && b.height > 1 && abs(nextOverscroll - overscrollAmount) > 0.25 {
            overscrollAmount = nextOverscroll
            let artworkW = isDualCabin ? snapshot.leadingPaneRect.width : b.width
            artworkContainer.frame = CGRect(x: 0, y: -nextOverscroll, width: artworkW, height: b.height + nextOverscroll)
            artworkView.bounds = CGRect(origin: .zero, size: CGSize(width: artworkW, height: b.height))
            artworkView.center = CGPoint(x: artworkW * 0.5, y: nextOverscroll + b.height * 0.5)
            artworkAlphaMaskLayer.frame = artworkContainer.bounds
            let safeTop = max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0)
            topVignetteLayer.frame = CGRect(x: 0, y: 0, width: artworkW, height: safeTop + 86.0)
            if isDualCabin {
                let trailingX = snapshot.trailingPaneRect.minX
                let trailingW = snapshot.trailingPaneRect.width
                duoTrailingBackdropContainer.frame = CGRect(
                    x: trailingX,
                    y: -nextOverscroll,
                    width: trailingW,
                    height: b.height + nextOverscroll
                )
                duoTrailingBackdropImageView.frame = duoTrailingBackdropContainer.bounds
                duoTrailingBlurView.frame = duoTrailingBackdropContainer.bounds
                duoTrailingTintView.frame = duoTrailingBackdropContainer.bounds
                duoTrailingAlphaMaskLayer.frame = duoTrailingBackdropContainer.bounds
            }
        }

        if UIAccessibility.isReduceMotionEnabled || isRotationTransitionInFlight {
            artworkView.layer.transform = CATransform3DIdentity
            badgeRow.layer.transform = CATransform3DIdentity
            metaLabel.layer.transform = CATransform3DIdentity
            castLabel.layer.transform = CATransform3DIdentity
            overviewLabel.layer.transform = CATransform3DIdentity
            if isPadSpatialHeroMounted {
                padHeroActionRow.layer.transform = CATransform3DIdentity
            }
            depthTitleView.applyPlane2Motion(
                horizontalRelativeOffset: 0,
                containerWidth: effectiveWidth,
                verticalScrollOffset: 0,
                tiltOffset: .zero,
                tiltShadowOffset: .zero
            )
            return
        }

        // Plane 0 (artworkView.layer, z = 0): 0.36x horizontal lag & top-anchored pull elastic zoom.
        // On iPad spatial Hero, keep resting overscan minimal (1.01x) so hero key-art subjects/heads
        // are not unnecessarily zoomed and clipped at rest, while ramping smoothly during horizontal
        // swipe to at least max(1.08, edge-safe overscan) so parallax lag never exposes an edge gap.
        let tx = boundedRel * (isDualCabin ? 0.22 : 0.36)
        let edgeSafeScale = min(1.24, 1.0 + (2.0 * abs(tx) + 8.0) / max(effectiveWidth, 1.0))
        let baseScale: CGFloat
        if isPadSpatialHeroMounted {
            let swipeRamp = min(abs(boundedRel) / 96.0, 1.0)
            baseScale = max(1.01 + 0.07 * swipeRamp, edgeSafeScale)
        } else {
            baseScale = max(1.08, edgeSafeScale)
        }
        let finalScale: CGFloat
        let ty: CGFloat
        if offsetY < 0 {
            let pull = min(abs(offsetY) / 220.0, 1.0)
            let elasticScale = 1.0 + pull * 0.32
            finalScale = baseScale * elasticScale
            ty = offsetY * 0.5
        } else {
            finalScale = baseScale
            ty = offsetY * 0.34
        }
        let scaleTransform = CATransform3DMakeScale(finalScale, finalScale, 1.0)
        let translateTransform = CATransform3DMakeTranslation(tx, ty, 0)
        artworkView.layer.transform = CATransform3DConcat(scaleTransform, translateTransform)

        // Plane 1 (midground metadata, z = +18)
        let midTx = -boundedRel * (isDualCabin ? 0.10 : 0.18)
        let midTy: CGFloat = offsetY < 0 ? (-offsetY * 0.06) : (-offsetY * 0.14)
        let midTransform = CATransform3DMakeTranslation(midTx, midTy, 0)
        badgeRow.layer.transform = midTransform
        metaLabel.layer.transform = midTransform
        castLabel.layer.transform = midTransform
        overviewLabel.layer.transform = midTransform
        if isPadSpatialHeroMounted {
            padHeroActionRow.layer.transform = midTransform
        }

        // Plane 2 (depthTitleView, z = +40)
        depthTitleView.applyPlane2Motion(
            horizontalRelativeOffset: boundedRel,
            containerWidth: effectiveWidth,
            verticalScrollOffset: offsetY,
            tiltOffset: tilt.titleOffset,
            tiltShadowOffset: tilt.shadowOffset
        )
    }

    private func layoutArtworkBaseGeometry() {
        let b = contentView.bounds
        let snapshot = resolvedPostureSnapshot()
        let isDualCabin = isDualCabinLayout(for: snapshot)
        let isPadSpatial = isPadSpatialHeroLayout(for: snapshot)
        let usesLeftAligned = usesLeftAlignedEditorialHero(for: snapshot)
        let overscroll = max(0, -lastVerticalOffset)
        overscrollAmount = overscroll
        let stretchedH = b.height + overscroll
        let artworkW = isDualCabin ? snapshot.leadingPaneRect.width : b.width

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        artworkContainer.frame = CGRect(x: 0, y: -overscroll, width: artworkW, height: stretchedH)
        artworkView.bounds = CGRect(origin: .zero, size: CGSize(width: artworkW, height: b.height))
        artworkView.center = CGPoint(x: artworkW * 0.5, y: overscroll + b.height * 0.5)
        let safeTop = max(safeAreaInsets.top, window?.safeAreaInsets.top ?? 0)
        topVignetteLayer.frame = CGRect(x: 0, y: 0, width: artworkW, height: safeTop + 86.0)
        artworkAlphaMaskLayer.frame = artworkContainer.bounds

        if isDualCabin {
            let trailingX = snapshot.trailingPaneRect.minX
            let trailingW = snapshot.trailingPaneRect.width
            duoTrailingBackdropContainer.isHidden = false
            duoTrailingBackdropContainer.frame = CGRect(
                x: trailingX,
                y: -overscroll,
                width: trailingW,
                height: stretchedH
            )
            duoTrailingBackdropImageView.frame = duoTrailingBackdropContainer.bounds
            duoTrailingBlurView.frame = duoTrailingBackdropContainer.bounds
            duoTrailingTintView.frame = duoTrailingBackdropContainer.bounds
            duoTrailingAlphaMaskLayer.frame = duoTrailingBackdropContainer.bounds
            padLeftNarrativeScrimLayer.isHidden = true
            editorialReadabilityScrimLayer.frame = CGRect(
                x: trailingX,
                y: 0,
                width: trailingW,
                height: b.height
            )
        } else {
            duoTrailingBackdropContainer.isHidden = true
            editorialReadabilityScrimLayer.frame = b
            if isPadSpatial && b.width > 1 && b.height > 1 {
                padLeftNarrativeScrimLayer.isHidden = false
                padLeftNarrativeScrimLayer.frame = artworkContainer.bounds
            } else {
                padLeftNarrativeScrimLayer.isHidden = true
            }
        }

        let stackFrame = editorialStack.frame
        if stackFrame.width > 1, stackFrame.height > 1, b.width > 1, b.height > 1 {
            let boundMinX: CGFloat = isDualCabin
                ? snapshot.trailingPaneRect.minX
                : (snapshot.usesVerticalSideDock ? effectiveLeadingDockClearance(for: snapshot) : 0)
            let boundMaxX: CGFloat = isDualCabin
                ? snapshot.trailingPaneRect.maxX
                : (snapshot.usesVerticalSideDock ? max(1.0, b.width - effectiveTrailingDockClearance(for: snapshot)) : b.width)
            let boundWidth = max(1.0, boundMaxX - boundMinX)
            var glowRect = stackFrame.insetBy(dx: -44, dy: -28)
            if glowRect.minX < boundMinX || glowRect.maxX > boundMaxX {
                let clampedWidth = min(glowRect.width, boundWidth)
                glowRect.origin.x = usesLeftAligned ? boundMinX : (boundMinX + floor((boundWidth - clampedWidth) * 0.5))
                glowRect.size.width = clampedWidth
            }
            let maxSafeGlowY = max(stackFrame.maxY, b.height - 8.0)
            if glowRect.maxY > maxSafeGlowY {
                let overflow = glowRect.maxY - maxSafeGlowY
                glowRect.size.height = max(stackFrame.height, glowRect.height - overflow)
            }
            editorialBackdropGlowLayer.frame = glowRect
            editorialBackdropGlowLayer.isHidden = false
        } else {
            editorialBackdropGlowLayer.isHidden = true
        }
        CATransaction.commit()
    }

    private func currentArtworkStageSize(for snapshot: MarcoPostureSnapshot) -> CGSize {
        let b = contentView.bounds
        if isDualCabinLayout(for: snapshot) {
            let h = b.height > 1 ? b.height : max(snapshot.bounds.height * 0.70, 420.0)
            return CGSize(width: snapshot.leadingPaneRect.width, height: h)
        }
        if b.width > 1 && b.height > 1 {
            return b.size
        }
        let fallbackW = max(snapshot.bounds.width, 390.0)
        let fallbackH = max(snapshot.bounds.height * 0.70, 420.0)
        return CGSize(width: fallbackW, height: fallbackH)
    }

    private func applyArtworkImage(
        _ rawImage: UIImage,
        animated: Bool,
        duration: TimeInterval = 0.22,
        isPlaceholder: Bool = false
    ) {
        rawArtworkImage = rawImage
        duoTrailingBackdropImageView.image = rawImage

        widescreenCompositeTask?.cancel()
        widescreenCompositeTask = nil
        widescreenCompositeGeneration &+= 1
        let expectedGen = widescreenCompositeGeneration
        let expectedId = currentVideoId

        let snapshot = resolvedPostureSnapshot()
        let stageSize = currentArtworkStageSize(for: snapshot)
        let stageBucket = HeroArtworkAspectBucket.classify(
            aspectRatio: Double(max(stageSize.width, 1.0) / max(stageSize.height, 1.0))
        )
        let usesUpperThirdLandscapeCrop = (snapshot.posture == .padLandscape
            || snapshot.posture == .duoInnerLandscape
            || snapshot.posture == .duoOuterLandscape
            || stageBucket == .landscape)
        // V22/V24 fix: NEVER run 3-panel widescreen collage compositing on iPhone Duo or landscape-bucket stages
        // (iPad Portrait `~1.46` & Tabletop `~1.47` use full-bleed upper-third crop on fallback while pulling
        // aspect-matched widescreen artwork; Duo portrait/near-square renders direct full-bleed `.scaleAspectFill`).
        let shouldComposite = !isPlaceholder
            && !snapshot.isAnyDuoPosture
            && !usesUpperThirdLandscapeCrop
            && PosterImageLoader.shouldUseWidescreenCinemaComposite(
                imageSize: rawImage.size,
                stageSize: stageSize
            )

        let unitRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        if shouldComposite {
            isUsingWidescreenComposite = true
            lastWidescreenStageSize = stageSize
            if artworkView.image == nil {
                artworkView.contentMode = .scaleAspectFill
                if artworkView.layer.contentsRect != unitRect {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    artworkView.layer.contentsRect = unitRect
                    CATransaction.commit()
                }
                artworkView.image = rawImage
            }
            widescreenCompositeTask = Task { @MainActor [weak self] in
                let composed = await PosterImageLoader.composeWidescreenCinemaImageAsync(
                    portraitImage: rawImage,
                    targetSize: stageSize
                )
                guard let self = self,
                      !Task.isCancelled,
                      self.widescreenCompositeGeneration == expectedGen,
                      self.currentVideoId == expectedId
                else { return }
                self.widescreenCompositeTask = nil
                let applyComposedState = {
                    self.artworkView.contentMode = .scaleAspectFill
                    if self.artworkView.layer.contentsRect != unitRect {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.artworkView.layer.contentsRect = unitRect
                        CATransaction.commit()
                    }
                    self.artworkView.image = composed
                }
                if composed !== self.artworkView.image {
                    if animated && !UIAccessibility.isReduceMotionEnabled {
                        UIView.transition(
                            with: self.artworkView,
                            duration: duration,
                            options: [.transitionCrossDissolve, .allowUserInteraction],
                            animations: applyComposedState
                        )
                    } else {
                        applyComposedState()
                    }
                } else {
                    self.artworkView.contentMode = .scaleAspectFill
                    if self.artworkView.layer.contentsRect != unitRect {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.artworkView.layer.contentsRect = unitRect
                        CATransaction.commit()
                    }
                }
            }
        } else {
            isUsingWidescreenComposite = false
            lastWidescreenStageSize = stageSize
            let applyCropAndMode = {
                if usesUpperThirdLandscapeCrop {
                    PosterImageLoader.applyUpperThirdCinematicCrop(
                        to: self.artworkView,
                        image: rawImage,
                        stageSize: stageSize
                    )
                } else {
                    self.artworkView.contentMode = .scaleAspectFill
                    if self.artworkView.layer.contentsRect != unitRect {
                        CATransaction.begin()
                        CATransaction.setDisableActions(true)
                        self.artworkView.layer.contentsRect = unitRect
                        CATransaction.commit()
                    }
                }
            }
            if rawImage !== artworkView.image {
                if animated && !UIAccessibility.isReduceMotionEnabled {
                    UIView.transition(
                        with: artworkView,
                        duration: duration,
                        options: [.transitionCrossDissolve, .allowUserInteraction],
                        animations: {
                            applyCropAndMode()
                            self.artworkView.image = rawImage
                        }
                    )
                } else {
                    applyCropAndMode()
                    artworkView.image = rawImage
                }
            } else {
                applyCropAndMode()
            }
        }
    }

    private func reevaluateWidescreenCompositeIfNeeded() {
        guard hasLoadedRealImage, let raw = rawArtworkImage else { return }
        let snapshot = resolvedPostureSnapshot()
        let stageSize = currentArtworkStageSize(for: snapshot)
        let stageBucket = HeroArtworkAspectBucket.classify(
            aspectRatio: Double(max(stageSize.width, 1.0) / max(stageSize.height, 1.0))
        )
        let usesUpperThirdLandscapeCrop = (snapshot.posture == .padLandscape
            || snapshot.posture == .duoInnerLandscape
            || snapshot.posture == .duoOuterLandscape
            || stageBucket == .landscape)
        if usesUpperThirdLandscapeCrop {
            PosterImageLoader.applyUpperThirdCinematicCrop(
                to: artworkView,
                image: raw,
                stageSize: stageSize
            )
            if isUsingWidescreenComposite {
                applyArtworkImage(raw, animated: false, isPlaceholder: false)
            }
            return
        }
        if snapshot.isAnyDuoPosture {
            let unitRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
            artworkView.contentMode = .scaleAspectFill
            if artworkView.layer.contentsRect != unitRect {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                artworkView.layer.contentsRect = unitRect
                CATransaction.commit()
            }
            if isUsingWidescreenComposite {
                applyArtworkImage(raw, animated: false, isPlaceholder: false)
            }
            return
        }
        let shouldCompositeNow = PosterImageLoader.shouldUseWidescreenCinemaComposite(
            imageSize: raw.size,
            stageSize: stageSize
        )
        let sizeShifted = abs(stageSize.width - lastWidescreenStageSize.width) > 24.0
            || abs(stageSize.height - lastWidescreenStageSize.height) > 24.0
        if shouldCompositeNow != isUsingWidescreenComposite || (shouldCompositeNow && sizeShifted) {
            applyArtworkImage(raw, animated: false, isPlaceholder: false)
        }
    }

    static func mergeDoubanMetadataOverride(
        base: SeriesScrapeOverride?,
        doubanMeta: StylizedTitleLogoService.DoubanFastMetadataResult?
    ) -> SeriesScrapeOverride? {
        guard let meta = doubanMeta else { return base }
        let canonical = meta.canonicalTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let year = meta.year.trimmingCharacters(in: .whitespacesAndNewlines)
        let hdPoster = meta.hdPosterUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !canonical.isEmpty || !year.isEmpty || !hdPoster.isEmpty else { return base }
        if var existing = base {
            if existing.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !canonical.isEmpty {
                existing.matchedTitle = canonical
            }
            if existing.matchedYear.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !year.isEmpty {
                existing.matchedYear = year
            }
            if existing.subjectId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !meta.subjectId.isEmpty {
                existing.subjectId = meta.subjectId
                if existing.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    existing.source = "douban"
                }
            }
            if existing.posterUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !hdPoster.isEmpty {
                existing.posterUrl = hdPoster
            }
            return existing
        }
        return SeriesScrapeOverride(
            matchedTitle: canonical,
            matchedYear: year,
            source: "douban",
            subjectId: meta.subjectId,
            posterUrl: hdPoster
        )
    }

    func updateEnrichedMetadata(
        video: CmsVideo,
        doubanMeta: StylizedTitleLogoService.DoubanFastMetadataResult? = nil
    ) {
        guard currentVideoId == video.id else { return }
        let previousCfg = lastHeroConfig
        let effectiveOverride = Self.mergeDoubanMetadataOverride(
            base: previousCfg?.override,
            doubanMeta: doubanMeta
        )
        if var cfg = previousCfg, cfg.video.id == video.id {
            cfg.video = video
            cfg.override = effectiveOverride
            lastHeroConfig = cfg
        }
        applyEditorialMetadata(video: video)

        guard let cfg = lastHeroConfig, cfg.video.id == video.id, !cfg.isPrivate else { return }

        let cleanedBaseTitle = CanonicalTitleCleaner.clean(video.title).trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalTitle = doubanMeta?.canonicalTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let originalTitle = doubanMeta?.originalTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prevYear = previousCfg?.video.year.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let prevArea = previousCfg?.video.area.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let newYear = video.year.trimmingCharacters(in: .whitespacesAndNewlines)
        let newArea = video.area.trimmingCharacters(in: .whitespacesAndNewlines)
        let hdPosterUrl = doubanMeta?.hdPosterUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let canonicalChanged = !canonicalTitle.isEmpty && canonicalTitle != cleanedBaseTitle
        let hasOriginalTitle = !originalTitle.isEmpty
        let yearOrAreaUpdated = (!newYear.isEmpty && newYear != prevYear) || (!newArea.isEmpty && newArea != prevArea)
        let hasEnrichedLookupSignal = canonicalChanged || hasOriginalTitle || yearOrAreaUpdated

        // 1. Immediately re-trigger ClearLogo resolution with enriched canonical/original/year/area metadata
        //    if ClearLogo has not yet displayed.
        if !depthTitleView.isShowingClearLogo && hasEnrichedLookupSignal {
            StylizedTitleLogoService.shared.clearMissCache(for: video, override: nil)
            StylizedTitleLogoService.shared.clearMissCache(for: cfg.video, override: effectiveOverride)
            let snapshot = resolvedPostureSnapshot()
            let usesLeftAligned = usesLeftAlignedEditorialHero(for: snapshot)
            let titleSpec = titleDimensions(for: snapshot)
            let titleAlignment: NSTextAlignment = usesLeftAligned ? .left : .center
            depthTitleView.configure(
                video: cfg.video,
                override: effectiveOverride,
                headers: cfg.headers,
                tmdbApiKey: cfg.tmdbApiKey,
                isPrivate: cfg.isPrivate,
                maxWidth: titleSpec.maxWidth,
                maxHeight: titleSpec.maxHeight,
                alignment: titleAlignment,
                forceRetryWithEnrichedMetadata: true
            )
        }

        // 2. Re-trigger clean textless key-art / HD poster upgrade when enriched canonical title or HD poster arrives.
        let snapshot = resolvedPostureSnapshot()
        let isPad = snapshot.isPad || UIDevice.current.userInterfaceIdiom == .pad
        let heroMaxPixelDim: CGFloat = isPad ? 2800 : 2600
        let preferPortrait = currentPreferPortrait ?? (bounds.width <= bounds.height)
        let targetAspectRatio = currentTargetAspectRatio ?? {
            let stageSize = currentArtworkStageSize(for: snapshot)
            return Double(max(stageSize.width, 1.0) / max(stageSize.height, 1.0))
        }()
        let expectedId = video.id

        let animeDecision = AnimeContextResolver.resolve(video: video, override: effectiveOverride)
        let wantMotionComic = animeDecision.isMotionComic
        let isAnime = animeDecision.isAnime

        if !hasAppliedTextlessKeyArt && (hasEnrichedLookupSignal || !hasLoadedRealImage) {
            let overrideTitle = effectiveOverride?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lookupTitle = !overrideTitle.isEmpty ? overrideTitle : cleanedBaseTitle
            let overrideYear = effectiveOverride?.matchedYear.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let lookupYear: String? = !overrideYear.isEmpty
                ? overrideYear
                : CanonicalTitleCleaner.extractYear(from: video.title, fallbackYear: video.year)

            if !lookupTitle.isEmpty {
                if let existingToken = textlessLoadToken {
                    PosterImageLoader.shared.cancelTextlessKeyArtLoad(existingToken)
                    textlessLoadToken = nil
                }
                textlessRequestGeneration &+= 1
                let expectedTextlessGen = textlessRequestGeneration
                let directBackdrop = video.backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                let overrideBackdrop = effectiveOverride?.backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                let rawBackdrop = !directBackdrop.isEmpty ? directBackdrop : overrideBackdrop
                let trimmedPoster = video.poster.trimmingCharacters(in: .whitespacesAndNewlines)
                let cleanBackdrop: String? = (!rawBackdrop.isEmpty && rawBackdrop != trimmedPoster) ? rawBackdrop : nil

                let token = PosterImageLoader.shared.loadTextlessKeyArt(
                    title: lookupTitle,
                    year: lookupYear,
                    preferPortrait: preferPortrait,
                    tmdbApiKey: cfg.tmdbApiKey,
                    maxPixelDimension: heroMaxPixelDim,
                    videoId: video.id,
                    videoBackdropUrl: cleanBackdrop,
                    hasOriginalPoster: !trimmedPoster.isEmpty || !hdPosterUrl.isEmpty,
                    wantMotionComic: wantMotionComic,
                    isAnime: isAnime,
                    targetAspectRatio: targetAspectRatio
                ) { @MainActor [weak self] cleanImage in
                    guard let self = self,
                          self.currentVideoId == expectedId,
                          self.textlessRequestGeneration == expectedTextlessGen,
                          let cleanImage = cleanImage
                    else { return }
                    self.textlessLoadToken = nil
                    self.hasAppliedTextlessKeyArt = true
                    self.hasLoadedRealImage = true
                    self.needsArtworkReload = false
                    self.applyArtworkImage(cleanImage, animated: true, duration: 0.22, isPlaceholder: false)
                    self.resolveCinemaBackdropColor(
                        for: cleanImage,
                        videoId: expectedId,
                        posterUrl: video.poster,
                        headers: cfg.headers,
                        isPrivate: false,
                        forceExtract: true
                    )
                }
                if textlessRequestGeneration == expectedTextlessGen {
                    textlessLoadToken = token
                }
            }
        }

        if !hasLoadedRealImage && !hdPosterUrl.isEmpty {
            let doubanFallbackPreferPortrait = (HeroArtworkAspectBucket.classify(aspectRatio: targetAspectRatio) != .landscape)
            imageToken?.cancel()
            imageToken = PosterImageLoader.shared.loadImage(
                urlString: hdPosterUrl,
                headers: [:],
                isPrivate: false,
                title: canonicalTitle.isEmpty ? video.title : canonicalTitle,
                year: newYear.isEmpty ? nil : newYear,
                preferHighRes: true,
                maxPixelDimension: heroMaxPixelDim,
                priority: .heroImmediate,
                preferPortrait: doubanFallbackPreferPortrait,
                wantMotionComic: wantMotionComic,
                isAnime: isAnime,
                completion: { [weak self] loaded in
                    guard let self = self,
                          self.currentVideoId == expectedId,
                          !self.hasAppliedTextlessKeyArt,
                          let loaded = loaded
                    else { return }
                    self.hasLoadedRealImage = true
                    self.needsArtworkReload = false
                    self.applyArtworkImage(loaded, animated: true, duration: 0.22, isPlaceholder: false)
                    self.resolveCinemaBackdropColor(
                        for: loaded,
                        videoId: expectedId,
                        posterUrl: hdPosterUrl,
                        headers: [:],
                        isPrivate: false,
                        forceExtract: true
                    )
                }
            )
        }
    }

    private func applyEditorialMetadata(video: CmsVideo) {
        let snapshot = resolvedPostureSnapshot()
        let textAlignment: NSTextAlignment = usesLeftAlignedEditorialHero(for: snapshot) ? .left : .center
        metaLabel.textAlignment = textAlignment
        castLabel.textAlignment = textAlignment
        overviewLabel.textAlignment = textAlignment

        if let score = video.doubanScore, score > 0 {
            ratingPill.text = String(format: "★ %.1f", score)
            ratingPill.isHidden = false
        } else {
            ratingPill.text = nil
            ratingPill.isHidden = true
        }

        let cardSubParsed = Self.parseDoubanCardSubtitleIfPresent(video.description)

        let resolvedYear = Self.firstNonEmpty(video.year, cardSubParsed?.year)
        let resolvedArea = Self.firstNonEmpty(video.area, cardSubParsed?.area)
        let cleanRemarks = video.sanitizedRemarks
        let rawGenre = Self.firstNonEmpty(
            video.sanitizedTag,
            CuratedDiscoveryService.genreFor(video),
            cardSubParsed?.genre,
            Self.looksLikeGenreRemarks(cleanRemarks) ? cleanRemarks : nil
        )
        let resolvedGenre = Self.formatGenreTokens(rawGenre)

        var metaParts: [String] = []
        if !resolvedYear.isEmpty { metaParts.append(resolvedYear) }
        if !resolvedArea.isEmpty { metaParts.append(resolvedArea) }
        if !resolvedGenre.isEmpty { metaParts.append(resolvedGenre) }
        let metaText = metaParts.isEmpty ? "精选高清影院" : metaParts.joined(separator: " · ")
        metaLabel.attributedText = Self.makeEditorialAttributedText(
            metaText,
            font: MarcoTypography.cardSubtitle,
            color: UIColor.white.withAlphaComponent(0.92),
            alignment: textAlignment
        )

        let rawActor = Self.firstNonEmpty(video.actor, cardSubParsed?.actor)
        let rawDirector = Self.firstNonEmpty(video.director, cardSubParsed?.director)
        let actors = Self.parsePersonNames(from: rawActor, limit: 4)
        let directors = Self.parsePersonNames(from: rawDirector, limit: 3)

        if !actors.isEmpty {
            castLabel.attributedText = Self.makeEditorialAttributedText(
                "主演：" + actors.joined(separator: " · "),
                font: UIFont.systemFont(ofSize: 12.5, weight: .medium),
                color: UIColor.white.withAlphaComponent(0.88),
                alignment: textAlignment
            )
            castLabel.isHidden = false
        } else if !directors.isEmpty {
            castLabel.attributedText = Self.makeEditorialAttributedText(
                "导演：" + directors.joined(separator: " · "),
                font: UIFont.systemFont(ofSize: 12.5, weight: .medium),
                color: UIColor.white.withAlphaComponent(0.88),
                alignment: textAlignment
            )
            castLabel.isHidden = false
        } else {
            castLabel.attributedText = nil
            castLabel.text = nil
            castLabel.isHidden = true
        }

        let cleanSynopsis = Self.extractCleanPlotSynopsis(
            from: video.description,
            isDoubanCardSubtitle: cardSubParsed != nil,
            metaText: metaText,
            actorRaw: rawActor,
            directorRaw: rawDirector
        )
        if !cleanSynopsis.isEmpty {
            overviewLabel.attributedText = Self.makeEditorialAttributedText(
                cleanSynopsis,
                font: UIFont.systemFont(ofSize: 13.5, weight: .regular),
                color: UIColor.white.withAlphaComponent(0.84),
                lineSpacing: 2.0,
                alignment: textAlignment
            )
            overviewLabel.isHidden = false
        } else {
            overviewLabel.attributedText = nil
            overviewLabel.text = nil
            overviewLabel.isHidden = true
        }

        updateEditorialCustomSpacing()
        setNeedsLayout()
    }

    func configure(
        video: CmsVideo,
        override: SeriesScrapeOverride? = nil,
        headers: [String: String],
        tmdbApiKey: String,
        isPrivate: Bool,
        preferPortrait explicitPreferPortrait: Bool? = nil,
        trailingDockInset: CGFloat = 0,
        isFavorite: Bool = false,
        targetAspectRatio explicitTargetAspectRatio: Double? = nil,
        forceReload: Bool = false
    ) {
        trailingDockClearanceOverride = max(0.0, trailingDockInset)
        let snapshot = resolvedPostureSnapshot()
        let isDualCabin = snapshot.isDuoUnfoldedDualCabin
        let usesLeftAligned = usesLeftAlignedEditorialHero(for: snapshot)
        let stageSize = currentArtworkStageSize(for: snapshot)
        let resolvedAspectSpec: HeroArtworkAspectSpec = {
            if let ratio = explicitTargetAspectRatio, ratio.isFinite, ratio > 0.0 {
                return HeroArtworkAspectSpec(stageWidth: ratio * 1000.0, stageHeight: 1000.0)
            }
            return HeroArtworkAspectSpec(
                stageWidth: Double(max(stageSize.width, 1.0)),
                stageHeight: Double(max(stageSize.height, 1.0))
            )
        }()
        let targetAspectRatio = resolvedAspectSpec.targetAspectRatio
        let targetBucket = resolvedAspectSpec.bucket
        let preferPortrait: Bool = {
            if let explicit = explicitPreferPortrait {
                return explicit
            }
            if isDualCabin { return true }
            return resolvedAspectSpec.preferPortrait
        }()
        let isPad = snapshot.isPad || UIDevice.current.userInterfaceIdiom == .pad
        let heroMaxPixelDim: CGFloat = isPad ? 2800 : 2600

        let normalizedTmdbApiKey = tmdbApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSameVideoIdentity = !forceReload
            && (currentVideoId == video.id)
            && (currentPosterUrl == video.poster)
            && (currentPreferPortrait == preferPortrait)
            && (currentArtworkAspectBucket == targetBucket)
            && (currentIsPrivate == isPrivate)
            && (currentIsDuoDualCabin == isDualCabin)
            && (currentTmdbApiKey == normalizedTmdbApiKey)
        let tmdbKeyChanged = !(currentVideoId ?? "").isEmpty && (currentTmdbApiKey != normalizedTmdbApiKey)

        lastHeroConfig = (video, override, headers, tmdbApiKey, isPrivate, explicitPreferPortrait, targetAspectRatio)
        updatePadHeroFavoriteState(isFavorite: isFavorite)

        let rawBadge = video.sanitizedRemarks
        remarksPill.text = rawBadge.isEmpty ? "影院推荐" : rawBadge

        let titleSpec = titleDimensions(for: snapshot)
        let titleAlignment: NSTextAlignment = usesLeftAligned ? .left : .center
        depthTitleView.preferredFallbackMaxFontSize = titleSpec.fallbackMaxFont
        lastAppliedTitleMaxWidth = titleSpec.maxWidth
        lastAppliedTitleMaxHeight = titleSpec.maxHeight
        lastAppliedTitleAlignment = titleAlignment
        depthTitleView.configure(
            video: video,
            override: override,
            headers: headers,
            tmdbApiKey: tmdbApiKey,
            isPrivate: isPrivate,
            maxWidth: titleSpec.maxWidth,
            maxHeight: titleSpec.maxHeight,
            alignment: titleAlignment,
            forceRetryWithEnrichedMetadata: forceReload,
            ignoreMissCache: tmdbKeyChanged || forceReload
        )

        applyEditorialMetadata(video: video)
        updateTraitMetrics()

        // Zero in-flight cancellation guard: if video identity, poster URL, aspect bucket, orientation mode,
        // privacy, Duo dual-cabin posture, and TMDB key are unchanged (and not an explicit force reload),
        // keep existing loaded artwork or in-flight requests alive!
        if isSameVideoIdentity && (hasLoadedRealImage || imageToken != nil || textlessLoadToken != nil) {
            currentTmdbApiKey = normalizedTmdbApiKey
            reevaluateWidescreenCompositeIfNeeded()
            return
        }

        let preserveExistingArtwork = (currentVideoId == video.id) && hasLoadedRealImage && artworkView.image != nil

        imageToken?.cancel()
        imageToken = nil
        widescreenCompositeTask?.cancel()
        widescreenCompositeTask = nil
        if let token = textlessLoadToken {
            PosterImageLoader.shared.cancelTextlessKeyArtLoad(token)
            textlessLoadToken = nil
        }
        textlessRequestGeneration &+= 1
        let expectedTextlessGen = textlessRequestGeneration
        if !preserveExistingArtwork {
            hasAppliedTextlessKeyArt = false
            hasLoadedRealImage = false
            needsArtworkReload = true
        } else if forceReload || currentArtworkAspectBucket != targetBucket || tmdbKeyChanged {
            hasAppliedTextlessKeyArt = false
        }
        currentVideoId = video.id
        currentPosterUrl = video.poster
        currentPreferPortrait = preferPortrait
        currentTargetAspectRatio = targetAspectRatio
        currentArtworkAspectBucket = targetBucket
        currentIsPrivate = isPrivate
        currentIsDuoDualCabin = isDualCabin
        currentTmdbApiKey = normalizedTmdbApiKey
        lastHorizontalRel = 0

        let expectedId = video.id
        let posterUrl = video.poster
        let overrideTitle = override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lookupTitle = !overrideTitle.isEmpty
            ? overrideTitle
            : CanonicalTitleCleaner.clean(video.title)
        let overrideYear = override?.matchedYear.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lookupYear: String? = !overrideYear.isEmpty
            ? overrideYear
            : CanonicalTitleCleaner.extractYear(from: video.title, fallbackYear: video.year)

        let animeDecision = AnimeContextResolver.resolve(video: video, override: override)
        let wantMotionComic = animeDecision.isMotionComic
        let isAnime = animeDecision.isAnime

        // 0. 0ms Clean Textless Key-Art memory cache fast-path (bucketed by P/S/L; ZERO flicker, ZERO second network request)
        if !isPrivate,
           !lookupTitle.isEmpty,
           let cachedTextless = PosterImageLoader.shared.cachedTextlessKeyArt(
               title: lookupTitle,
               year: lookupYear,
               preferPortrait: preferPortrait,
               wantMotionComic: wantMotionComic,
               isAnime: isAnime,
               targetAspectRatio: targetAspectRatio
           )
        {
            hasAppliedTextlessKeyArt = true
            hasLoadedRealImage = true
            needsArtworkReload = false
            applyArtworkImage(cachedTextless, animated: preserveExistingArtwork, isPlaceholder: false)
            resolveCinemaBackdropColor(
                for: cachedTextless,
                videoId: expectedId,
                posterUrl: posterUrl,
                headers: headers,
                isPrivate: isPrivate,
                forceExtract: true
            )
            return
        }

        // 1. Kick off background clean textless key-art resolution with 0.20s cross-dissolve swap
        if !isPrivate && !lookupTitle.isEmpty {
            let directBackdrop = video.backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            let overrideBackdrop = override?.backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let rawBackdrop = !directBackdrop.isEmpty ? directBackdrop : overrideBackdrop
            let trimmedPoster = video.poster.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanBackdrop: String? = (!rawBackdrop.isEmpty && rawBackdrop != trimmedPoster) ? rawBackdrop : nil
            let token = PosterImageLoader.shared.loadTextlessKeyArt(
                title: lookupTitle,
                year: lookupYear,
                preferPortrait: preferPortrait,
                tmdbApiKey: tmdbApiKey,
                maxPixelDimension: heroMaxPixelDim,
                videoId: video.id,
                videoBackdropUrl: cleanBackdrop,
                hasOriginalPoster: !trimmedPoster.isEmpty,
                wantMotionComic: wantMotionComic,
                isAnime: isAnime,
                targetAspectRatio: targetAspectRatio
            ) { @MainActor [weak self] cleanImage in
                guard let self = self,
                      self.currentVideoId == expectedId,
                      self.textlessRequestGeneration == expectedTextlessGen
                else { return }
                self.textlessLoadToken = nil
                guard let cleanImage = cleanImage else { return }
                self.hasAppliedTextlessKeyArt = true
                self.hasLoadedRealImage = true
                self.needsArtworkReload = false
                self.applyArtworkImage(cleanImage, animated: true, duration: 0.22, isPlaceholder: false)
                self.resolveCinemaBackdropColor(
                    for: cleanImage,
                    videoId: expectedId,
                    posterUrl: posterUrl,
                    headers: headers,
                    isPrivate: isPrivate,
                    forceExtract: true
                )
            }
            if textlessRequestGeneration == expectedTextlessGen {
                textlessLoadToken = token
            }
        }

        // If loadTextlessKeyArt resolved synchronously, skip fallback poster painting
        guard !hasAppliedTextlessKeyArt else { return }

        // 2. Strict `.heroUhd` (2800px iPad / 2600px iPhone) memory cache fast-path for initial poster
        let fallbackPreferPortrait = (targetBucket == .nearSquare)
            ? true
            : (explicitPreferPortrait ?? (isDualCabin || targetBucket != .landscape))
        if let cachedUhd = PosterImageLoader.shared.cachedImage(
            urlString: posterUrl,
            headers: headers,
            isPrivate: isPrivate,
            title: video.title,
            year: video.year,
            preferHighRes: true,
            maxPixelDimension: heroMaxPixelDim,
            preferPortrait: fallbackPreferPortrait,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime
        ) {
            hasLoadedRealImage = true
            needsArtworkReload = false
            applyArtworkImage(cachedUhd, animated: false, isPlaceholder: false)
            resolveCinemaBackdropColor(
                for: cachedUhd,
                videoId: expectedId,
                posterUrl: posterUrl,
                headers: headers,
                isPrivate: isPrivate,
                forceExtract: false
            )
            return
        }

        // 3. Display lower-bucket preview immediately if cached (zero blank flash),
        //    or preserve existing real artwork for the same video.id, else studio placeholder.
        if let cachedPreview = PosterImageLoader.shared.cachedImage(
            urlString: posterUrl,
            headers: headers,
            isPrivate: isPrivate,
            title: video.title,
            year: video.year,
            preferHighRes: false,
            maxPixelDimension: 1280,
            preferPortrait: fallbackPreferPortrait,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime
        ) {
            hasLoadedRealImage = true
            needsArtworkReload = false
            applyArtworkImage(cachedPreview, animated: false, isPlaceholder: false)
            resolveCinemaBackdropColor(
                for: cachedPreview,
                videoId: expectedId,
                posterUrl: posterUrl,
                headers: headers,
                isPrivate: isPrivate,
                forceExtract: false
            )
        } else if preserveExistingArtwork {
            needsArtworkReload = false
            reevaluateWidescreenCompositeIfNeeded()
        } else {
            let placeholder = PosterImageLoader.makeStudioPlaceholder(
                title: video.title,
                subtitle: video.sanitizedRemarks,
                seed: video.id,
                aspectRatio: targetBucket == .landscape ? (16.0 / 9.0) : (4.0 / 5.0),
                includeText: false
            )
            applyArtworkImage(placeholder, animated: false, isPlaceholder: true)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                if let dom = MarcoDominantColorExtractor.extractCinemaBackdropColor(from: placeholder) {
                    DispatchQueue.main.async {
                        guard let self = self,
                              self.currentVideoId == expectedId,
                              !self.hasLoadedRealImage
                        else { return }
                        self.onDominantColorResolved?(expectedId, dom)
                    }
                }
            }
        }

        // 4. Fetch full UHD fallback poster on Lane 0 (`.heroImmediate`) with explicit `preferPortrait`
        imageToken = PosterImageLoader.shared.loadImage(
            urlString: posterUrl,
            headers: headers,
            isPrivate: isPrivate,
            title: video.title,
            year: video.year,
            preferHighRes: true,
            maxPixelDimension: heroMaxPixelDim,
            priority: .heroImmediate,
            preferPortrait: fallbackPreferPortrait,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime,
            onHighResUpgrade: { [weak self] upgraded in
                guard let self = self,
                      self.currentVideoId == expectedId,
                      !self.hasAppliedTextlessKeyArt
                else { return }
                self.hasLoadedRealImage = true
                self.needsArtworkReload = false
                self.applyArtworkImage(upgraded, animated: true, duration: 0.22, isPlaceholder: false)
                self.resolveCinemaBackdropColor(
                    for: upgraded,
                    videoId: expectedId,
                    posterUrl: posterUrl,
                    headers: headers,
                    isPrivate: isPrivate,
                    forceExtract: true
                )
            },
            completion: { [weak self] loaded in
                guard let self = self,
                      self.currentVideoId == expectedId
                else { return }
                self.imageToken = nil
                guard !self.hasAppliedTextlessKeyArt else { return }
                guard let loaded = loaded else {
                    if !self.hasLoadedRealImage {
                        self.needsArtworkReload = true
                    }
                    return
                }
                let wasPlaceholder = !self.hasLoadedRealImage
                self.hasLoadedRealImage = true
                self.needsArtworkReload = false
                self.applyArtworkImage(loaded, animated: true, duration: wasPlaceholder ? 0.24 : 0.22, isPlaceholder: false)
                self.resolveCinemaBackdropColor(
                    for: loaded,
                    videoId: expectedId,
                    posterUrl: posterUrl,
                    headers: headers,
                    isPrivate: isPrivate,
                    forceExtract: false
                )
            }
        )
    }

    private func hasCachedArtworkInMemory(for cfg: (
        video: CmsVideo,
        override: SeriesScrapeOverride?,
        headers: [String: String],
        tmdbApiKey: String,
        isPrivate: Bool,
        explicitPreferPortrait: Bool?,
        targetAspectRatio: Double?
    )) -> Bool {
        let snapshot = resolvedPostureSnapshot()
        let isDualCabin = snapshot.isDuoUnfoldedDualCabin
        let isPad = snapshot.isPad || UIDevice.current.userInterfaceIdiom == .pad
        let heroMaxPixelDim: CGFloat = isPad ? 2800 : 2600
        let targetBucket = currentArtworkAspectBucket ?? .portrait
        let preferPortrait = currentPreferPortrait ?? (cfg.explicitPreferPortrait ?? (isDualCabin || targetBucket != .landscape))
        let fallbackPreferPortrait = (targetBucket == .nearSquare)
            ? true
            : (cfg.explicitPreferPortrait ?? (isDualCabin || targetBucket != .landscape))
        let overrideTitle = cfg.override?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lookupTitle = !overrideTitle.isEmpty ? overrideTitle : CanonicalTitleCleaner.clean(cfg.video.title)
        let overrideYear = cfg.override?.matchedYear.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lookupYear: String? = !overrideYear.isEmpty
            ? overrideYear
            : CanonicalTitleCleaner.extractYear(from: cfg.video.title, fallbackYear: cfg.video.year)
        let animeDecision = AnimeContextResolver.resolve(video: cfg.video, override: cfg.override)
        let wantMotionComic = animeDecision.isMotionComic
        let isAnime = animeDecision.isAnime

        if !cfg.isPrivate,
           !lookupTitle.isEmpty,
           PosterImageLoader.shared.cachedTextlessKeyArt(
               title: lookupTitle,
               year: lookupYear,
               preferPortrait: preferPortrait,
               wantMotionComic: wantMotionComic,
               isAnime: isAnime,
               targetAspectRatio: cfg.targetAspectRatio
           ) != nil
        {
            return true
        }
        if PosterImageLoader.shared.cachedImage(
            urlString: cfg.video.poster,
            headers: cfg.headers,
            isPrivate: cfg.isPrivate,
            title: cfg.video.title,
            year: cfg.video.year,
            preferHighRes: true,
            maxPixelDimension: heroMaxPixelDim,
            preferPortrait: fallbackPreferPortrait,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime
        ) != nil {
            return true
        }
        if PosterImageLoader.shared.cachedImage(
            urlString: cfg.video.poster,
            headers: cfg.headers,
            isPrivate: cfg.isPrivate,
            title: cfg.video.title,
            year: cfg.video.year,
            preferHighRes: false,
            maxPixelDimension: 1280,
            preferPortrait: fallbackPreferPortrait,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime
        ) != nil {
            return true
        }
        return false
    }

    func reloadArtworkIfNeeded(forceRestartInFlight: Bool = false) {
        guard let cfg = lastHeroConfig,
              currentVideoId == cfg.video.id
        else {
            return
        }

        // Always allow missing ClearLogo or missing textless key-art to self-heal when network recovers
        // or the user returns to Home / manually refreshes — never block on `hasLoadedRealImage`,
        // and never cancel an active in-flight ClearLogo fetch during passive `.marcoPosterArtworkDidResolve` reloads.
        let missingClearLogo = !cfg.isPrivate && !depthTitleView.isShowingClearLogo && (forceRestartInFlight || !depthTitleView.isResolvingClearLogo)
        let missingCleanKeyArt = !cfg.isPrivate && !hasAppliedTextlessKeyArt && (forceRestartInFlight || textlessLoadToken == nil)
        let needsAnyArtwork = (needsArtworkReload && !hasLoadedRealImage) || missingClearLogo || missingCleanKeyArt
        guard needsAnyArtwork else {
            return
        }

        if forceRestartInFlight {
            configure(
                video: cfg.video,
                override: cfg.override,
                headers: cfg.headers,
                tmdbApiKey: cfg.tmdbApiKey,
                isPrivate: cfg.isPrivate,
                preferPortrait: cfg.explicitPreferPortrait,
                trailingDockInset: trailingDockClearanceOverride,
                isFavorite: currentIsFavorite,
                targetAspectRatio: cfg.targetAspectRatio,
                forceReload: true
            )
            return
        }

        if needsArtworkReload && !hasLoadedRealImage {
            if imageToken != nil || textlessLoadToken != nil {
                if hasCachedArtworkInMemory(for: cfg) {
                    currentPosterUrl = ""
                    configure(
                        video: cfg.video,
                        override: cfg.override,
                        headers: cfg.headers,
                        tmdbApiKey: cfg.tmdbApiKey,
                        isPrivate: cfg.isPrivate,
                        preferPortrait: cfg.explicitPreferPortrait,
                        trailingDockInset: trailingDockClearanceOverride,
                        isFavorite: currentIsFavorite,
                        targetAspectRatio: cfg.targetAspectRatio
                    )
                }
            } else {
                currentPosterUrl = ""
                configure(
                    video: cfg.video,
                    override: cfg.override,
                    headers: cfg.headers,
                    tmdbApiKey: cfg.tmdbApiKey,
                    isPrivate: cfg.isPrivate,
                    preferPortrait: cfg.explicitPreferPortrait,
                    trailingDockInset: trailingDockClearanceOverride,
                    isFavorite: currentIsFavorite,
                    targetAspectRatio: cfg.targetAspectRatio
                )
            }
            return
        }

        if missingClearLogo {
            let snapshot = resolvedPostureSnapshot()
            let usesLeftAligned = usesLeftAlignedEditorialHero(for: snapshot)
            let titleSpec = titleDimensions(for: snapshot)
            let titleAlignment: NSTextAlignment = usesLeftAligned ? .left : .center
            depthTitleView.configure(
                video: cfg.video,
                override: cfg.override,
                headers: cfg.headers,
                tmdbApiKey: cfg.tmdbApiKey,
                isPrivate: cfg.isPrivate,
                maxWidth: titleSpec.maxWidth,
                maxHeight: titleSpec.maxHeight,
                alignment: titleAlignment,
                forceRetryWithEnrichedMetadata: true,
                ignoreMissCache: true
            )
        }

        if missingCleanKeyArt && textlessLoadToken == nil {
            configure(
                video: cfg.video,
                override: cfg.override,
                headers: cfg.headers,
                tmdbApiKey: cfg.tmdbApiKey,
                isPrivate: cfg.isPrivate,
                preferPortrait: cfg.explicitPreferPortrait,
                trailingDockInset: trailingDockClearanceOverride,
                isFavorite: currentIsFavorite,
                targetAspectRatio: cfg.targetAspectRatio,
                forceReload: true
            )
        }
    }

    func forceReloadArtworkAndLogo() {
        guard let cfg = lastHeroConfig,
              currentVideoId == cfg.video.id
        else {
            return
        }
        configure(
            video: cfg.video,
            override: cfg.override,
            headers: cfg.headers,
            tmdbApiKey: cfg.tmdbApiKey,
            isPrivate: cfg.isPrivate,
            preferPortrait: cfg.explicitPreferPortrait,
            trailingDockInset: trailingDockClearanceOverride,
            isFavorite: currentIsFavorite,
            targetAspectRatio: cfg.targetAspectRatio,
            forceReload: true
        )
    }

    /// Re-fetches aspect-matched Hero artwork when a posture/rotation transition crosses aspect buckets
    /// (`P` / `S` / `L`), keeping existing artwork on screen during the cross-dissolve for zero blank flash.
    func refreshArtworkIfAspectBucketChanged(targetAspectRatio: Double, preferPortrait: Bool) {
        guard targetAspectRatio.isFinite, targetAspectRatio > 0.0 else { return }
        let nextBucket = HeroArtworkAspectBucket.classify(aspectRatio: targetAspectRatio)
        guard nextBucket != currentArtworkAspectBucket,
              let cfg = lastHeroConfig,
              currentVideoId == cfg.video.id
        else {
            return
        }
        configure(
            video: cfg.video,
            override: cfg.override,
            headers: cfg.headers,
            tmdbApiKey: cfg.tmdbApiKey,
            isPrivate: cfg.isPrivate,
            preferPortrait: preferPortrait,
            trailingDockInset: trailingDockClearanceOverride,
            isFavorite: currentIsFavorite,
            targetAspectRatio: targetAspectRatio
        )
    }

    private func resolveCinemaBackdropColor(
        for image: UIImage,
        videoId expectedId: String,
        posterUrl: String,
        headers: [String: String],
        isPrivate: Bool,
        forceExtract: Bool
    ) {
        if forceExtract {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let color = MarcoDominantColorExtractor.extractCinemaBackdropColor(from: image) else { return }
                DispatchQueue.main.async {
                    guard let self = self, self.currentVideoId == expectedId else { return }
                    self.onDominantColorResolved?(expectedId, color)
                }
            }
            return
        }
        PosterImageLoader.shared.cinemaBackdropColor(
            for: image,
            urlString: posterUrl,
            headers: headers,
            isPrivate: isPrivate
        ) { [weak self] color in
            guard let self = self, self.currentVideoId == expectedId, let color = color else { return }
            self.onDominantColorResolved?(expectedId, color)
        }
    }

    // MARK: - Structured Metadata Formatting Helpers

    private struct ParsedCardSubtitle {
        let year: String
        let area: String
        let genre: String
        let director: String
        let actor: String
    }

    private static func firstNonEmpty(_ values: String?...) -> String {
        for v in values {
            if let s = v?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
                return s
            }
        }
        return ""
    }

    private static func looksLikeGenreRemarks(_ raw: String) -> Bool {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.contains("/") else { return false }
        let blockedPrefixes = ["豆瓣", "新鲜度", "更新", "全", "第", "HD", "TC", "TS", "BD", "完结"]
        for p in blockedPrefixes where s.hasPrefix(p) {
            return false
        }
        return s.count <= 20
    }

    private static func parseDoubanCardSubtitleIfPresent(_ raw: String) -> ParsedCardSubtitle? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.contains("/") else { return nil }
        let parts = trimmed
            .components(separatedBy: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard parts.count >= 3 else { return nil }
        let firstRange = NSRange(parts[0].startIndex..., in: parts[0])
        let startsWithYear = fourDigitYearRegex.firstMatch(in: parts[0], range: firstRange) != nil
        guard startsWithYear || (parts.count >= 4 && trimmed.count <= 140) else { return nil }

        let year = startsWithYear ? String(parts[0].prefix(4)) : ""
        let area = parts.count >= 2 ? parts[1] : ""
        let genre = parts.count >= 3 ? parts[2] : ""
        let director = parts.count >= 4 ? parts[3] : ""
        let actor = parts.count >= 5 ? parts[4] : ""
        return ParsedCardSubtitle(year: year, area: area, genre: genre, director: director, actor: actor)
    }

    private static func formatGenreTokens(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let separators = CharacterSet(charactersIn: "/,，、;|\t\n ")
        var seen = Set<String>()
        let tokens = trimmed
            .components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
        return tokens.prefix(2).joined(separator: " / ")
    }

    private static func parsePersonNames(from raw: String, limit: Int) -> [String] {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return [] }
        for prefix in ["主演：", "主演:", "演员：", "演员:", "导演：", "导演:"] {
            if cleaned.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !cleaned.isEmpty else { return [] }

        var parts = cleaned
            .components(separatedBy: CharacterSet(charactersIn: ",，/、;|\n\t"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Handle space-separated CJK actor lists (e.g. Douban `card_subtitle`: "沈腾 白敬亭 金晨")
        if parts.count == 1, let only = parts.first, only.contains(" ") {
            let hasCjk = only.unicodeScalars.contains { scalar in
                (0x4E00...0x9FFF).contains(scalar.value)
            }
            if hasCjk {
                parts = only
                    .components(separatedBy: .whitespacesAndNewlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            }
        }

        var seen = Set<String>()
        let unique = parts.filter { name in
            let lower = name.lowercased()
            return lower != "未知" && lower != "暂无" && seen.insert(name).inserted
        }
        return Array(unique.prefix(max(1, limit)))
    }

    private static func extractCleanPlotSynopsis(
        from raw: String,
        isDoubanCardSubtitle: Bool,
        metaText: String,
        actorRaw: String,
        directorRaw: String
    ) -> String {
        guard !isDoubanCardSubtitle else { return "" }
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        text = htmlTagRegex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: " "
        )
        text = text
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&ldquo;", with: "“")
            .replacingOccurrences(of: "&rdquo;", with: "”")
            .replacingOccurrences(of: "&#39;", with: "'")
        text = multiSpaceRegex.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: " "
        ).trimmingCharacters(in: .whitespacesAndNewlines)

        guard !text.isEmpty else { return "" }
        let junkValues: Set<String> = ["暂无简介", "暂无剧情", "暂无", "暂无介绍", "无"]
        if junkValues.contains(text) { return "" }

        let normText = text.replacingOccurrences(of: " ", with: "")
        let normMeta = metaText.replacingOccurrences(of: " ", with: "")
        if normText == normMeta { return "" }

        let trimmedActor = actorRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedActor.isEmpty {
            let normActor = trimmedActor.replacingOccurrences(of: " ", with: "")
            if normText == normActor || normText == "主演：\(normActor)" || normText == "主演:\(normActor)" {
                return ""
            }
        }
        let trimmedDirector = directorRaw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDirector.isEmpty {
            let normDir = trimmedDirector.replacingOccurrences(of: " ", with: "")
            if normText == normDir || normText == "导演：\(normDir)" || normText == "导演:\(normDir)" {
                return ""
            }
        }
        return text
    }
}

// MARK: - Hero Supplementary Page Indicator Footer

private final class HomeHeroPageIndicatorFooterView: UICollectionReusableView {
    enum AlignmentMode: Equatable {
        case center
        case leading(CGFloat)
        case trailing(CGFloat)
    }

    static let reuseIdentifier = "HomeHeroPageIndicatorFooterView"
    static let elementKind = "HomeHeroPageIndicatorFooter"

    private let pageControl = UIPageControl()
    private var centerXConstraint: NSLayoutConstraint?
    private var leadingConstraint: NSLayoutConstraint?
    private var trailingConstraint: NSLayoutConstraint?
    var onPageSelected: ((Int) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        pageControl.translatesAutoresizingMaskIntoConstraints = false
        pageControl.hidesForSinglePage = true
        pageControl.addTarget(self, action: #selector(handlePageChanged), for: .valueChanged)
        addSubview(pageControl)

        let centerC = pageControl.centerXAnchor.constraint(equalTo: centerXAnchor)
        let leadingC = pageControl.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20)
        leadingC.isActive = false
        let trailingC = pageControl.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor, constant: -36)
        trailingC.isActive = false
        centerXConstraint = centerC
        leadingConstraint = leadingC
        trailingConstraint = trailingC

        NSLayoutConstraint.activate([
            centerC,
            pageControl.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        numberOfPages: Int,
        currentPage: Int,
        useLightInk: Bool,
        alignment: AlignmentMode = .center
    ) {
        pageControl.numberOfPages = numberOfPages
        pageControl.currentPage = min(max(currentPage, 0), max(0, numberOfPages - 1))
        updateAlignment(alignment)
        updateForegroundPolarity(useLightInk: useLightInk)
    }

    func updateAlignment(_ mode: AlignmentMode) {
        switch mode {
        case .center:
            leadingConstraint?.isActive = false
            trailingConstraint?.isActive = false
            centerXConstraint?.isActive = true
        case .leading(let inset):
            centerXConstraint?.isActive = false
            trailingConstraint?.isActive = false
            let clamped = max(0.0, inset)
            if let c = leadingConstraint, abs(c.constant - clamped) > 0.25 {
                c.constant = clamped
            }
            leadingConstraint?.isActive = true
        case .trailing(let inset):
            centerXConstraint?.isActive = false
            leadingConstraint?.isActive = false
            let clamped = -max(0.0, inset)
            if let c = trailingConstraint, abs(c.constant - clamped) > 0.25 {
                c.constant = clamped
            }
            trailingConstraint?.isActive = true
        }
    }

    func updateAlignment(alignsTrailing: Bool) {
        updateAlignment(alignsTrailing ? .trailing(36.0) : .center)
    }

    func updateCurrentPage(_ page: Int) {
        guard page >= 0 && page < pageControl.numberOfPages else { return }
        if pageControl.currentPage != page {
            pageControl.currentPage = page
        }
    }

    func updateForegroundPolarity(useLightInk: Bool) {
        let base: UIColor = useLightInk ? .white : MarcoColors.primaryText
        pageControl.currentPageIndicatorTintColor = base
        pageControl.pageIndicatorTintColor = base.withAlphaComponent(0.32)
    }

    func applyInkFadeProgress(_ fadeProgress: CGFloat, traitCollection: UITraitCollection) {
        let clamped = min(max(fadeProgress, 0.0), 1.0)
        let t: CGFloat = clamped <= 0.40 ? 0.0 : AmbientGlowView.smoothstep((clamped - 0.40) / 0.60)
        let base: UIColor
        if t <= 0.001 {
            base = .white
        } else if t >= 0.999 {
            base = MarcoColors.primaryText
        } else {
            let target = MarcoColors.primaryText.resolvedColor(with: traitCollection)
            base = AmbientGlowView.interpolateColor(from: .white, to: target, progress: t)
        }
        pageControl.currentPageIndicatorTintColor = base
        pageControl.pageIndicatorTintColor = base.withAlphaComponent(0.32)
    }

    @objc private func handlePageChanged() {
        onPageSelected?(pageControl.currentPage)
    }
}

// MARK: - iPad Cinematic 16:9 Bento Feature Cell (Separate from 2:3 PosterCardCell)

private final class HomeBentoFeatureCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "HomeBentoFeatureCell"

    private let cardContainer = UIView()
    private let artworkImageView = UIImageView()
    private let scrimLayer = CAGradientLayer()
    private let badgeLabel = PaddedBadgeLabel()
    private let playCircle = UIView()
    private let playGlyphView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var progressFillWidthConstraint: NSLayoutConstraint?

    private var imageToken: PosterImageLoadToken?
    private var currentModelID: String?
    private var rawArtwork: UIImage?
    private var hasLoadedRealArtwork = false

    var zoomSourceView: UIView { cardContainer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        imageToken?.cancel()
    }

    private func setup() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        cardContainer.translatesAutoresizingMaskIntoConstraints = false
        cardContainer.backgroundColor = MarcoColors.posterPlaceholderBase
        cardContainer.applyContinuousCorners(MarcoRadii.card)
        cardContainer.applyHairlineBorder()
        contentView.addSubview(cardContainer)

        artworkImageView.translatesAutoresizingMaskIntoConstraints = false
        artworkImageView.contentMode = .scaleAspectFill
        artworkImageView.clipsToBounds = true
        cardContainer.addSubview(artworkImageView)

        scrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        scrimLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.14).cgColor,
            UIColor.black.withAlphaComponent(0.56).cgColor,
            UIColor.black.withAlphaComponent(0.84).cgColor,
        ]
        scrimLayer.locations = [0.0, 0.36, 0.70, 1.0]
        cardContainer.layer.addSublayer(scrimLayer)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = MarcoTypography.badge
        badgeLabel.textColor = .white
        badgeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.52)
        badgeLabel.layer.cornerCurve = .continuous
        badgeLabel.clipsToBounds = true
        badgeLabel.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        badgeLabel.layer.borderWidth = 0.75
        badgeLabel.contentInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        badgeLabel.isHidden = true
        cardContainer.addSubview(badgeLabel)

        playCircle.translatesAutoresizingMaskIntoConstraints = false
        playCircle.backgroundColor = UIColor.white.withAlphaComponent(0.92)
        playCircle.applyContinuousCorners(16)
        playCircle.isHidden = true
        cardContainer.addSubview(playCircle)

        playGlyphView.translatesAutoresizingMaskIntoConstraints = false
        playGlyphView.contentMode = .scaleAspectFit
        playGlyphView.image = MarcoSymbols.image("play.fill", pointSize: 12, weight: .bold)?
            .withRenderingMode(.alwaysTemplate)
        playGlyphView.tintColor = UIColor(red: 0.043, green: 0.047, blue: 0.063, alpha: 1.0)
        playCircle.addSubview(playGlyphView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 16.0, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        cardContainer.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .medium)
        subtitleLabel.textColor = UIColor.white.withAlphaComponent(0.82)
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true
        cardContainer.addSubview(subtitleLabel)

        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.backgroundColor = UIColor.white.withAlphaComponent(0.24)
        progressTrack.applyContinuousCorners(2)
        progressTrack.isHidden = true
        cardContainer.addSubview(progressTrack)

        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressFill.backgroundColor = .white
        progressFill.applyContinuousCorners(2)
        progressTrack.addSubview(progressFill)

        let pWidth = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.01)
        progressFillWidthConstraint = pWidth

        NSLayoutConstraint.activate([
            cardContainer.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardContainer.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardContainer.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardContainer.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            artworkImageView.topAnchor.constraint(equalTo: cardContainer.topAnchor),
            artworkImageView.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor),
            artworkImageView.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor),
            artworkImageView.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor),

            badgeLabel.topAnchor.constraint(equalTo: cardContainer.topAnchor, constant: 10),
            badgeLabel.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -10),
            badgeLabel.heightAnchor.constraint(equalToConstant: 21),

            playCircle.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -12),
            playCircle.bottomAnchor.constraint(equalTo: progressTrack.topAnchor, constant: -10),
            playCircle.widthAnchor.constraint(equalToConstant: 32),
            playCircle.heightAnchor.constraint(equalToConstant: 32),

            playGlyphView.centerXAnchor.constraint(equalTo: playCircle.centerXAnchor, constant: 1),
            playGlyphView.centerYAnchor.constraint(equalTo: playCircle.centerYAnchor),
            playGlyphView.widthAnchor.constraint(equalToConstant: 12),
            playGlyphView.heightAnchor.constraint(equalToConstant: 12),

            progressTrack.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 14),
            progressTrack.trailingAnchor.constraint(equalTo: cardContainer.trailingAnchor, constant: -14),
            progressTrack.bottomAnchor.constraint(equalTo: cardContainer.bottomAnchor, constant: -10),
            progressTrack.heightAnchor.constraint(equalToConstant: 3.5),

            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            pWidth,

            subtitleLabel.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 14),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: playCircle.leadingAnchor, constant: -10),
            subtitleLabel.bottomAnchor.constraint(equalTo: progressTrack.topAnchor, constant: -8),

            titleLabel.leadingAnchor.constraint(equalTo: cardContainer.leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: playCircle.leadingAnchor, constant: -10),
            titleLabel.bottomAnchor.constraint(equalTo: subtitleLabel.topAnchor, constant: -2),
        ])

        addInteraction(UIPointerInteraction(delegate: self))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrimLayer.frame = cardContainer.bounds
        CATransaction.commit()
        if let raw = rawArtwork {
            PosterImageLoader.applyUpperThirdCinematicCrop(
                to: artworkImageView,
                image: raw,
                stageSize: cardContainer.bounds.size
            )
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        currentModelID = nil
        rawArtwork = nil
        hasLoadedRealArtwork = false
        artworkImageView.image = nil
        artworkImageView.layer.contentsRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        badgeLabel.isHidden = true
        playCircle.isHidden = true
        progressTrack.isHidden = true
    }

    func configure(with model: PosterCardModel, showPlayGlyph: Bool) {
        imageToken?.cancel()
        imageToken = nil
        currentModelID = model.id
        hasLoadedRealArtwork = false

        titleLabel.text = CanonicalTitleCleaner.clean(model.title)
        if let sub = model.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !sub.isEmpty {
            subtitleLabel.text = sub
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
        }

        if let badge = model.badge?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty {
            badgeLabel.text = badge
            badgeLabel.isHidden = false
        } else {
            badgeLabel.text = nil
            badgeLabel.isHidden = true
        }

        playCircle.isHidden = !showPlayGlyph
        if let progress = model.progressFraction, progress > 0.005 {
            progressTrack.isHidden = false
            let clamped = CGFloat(min(max(progress, 0.02), 1.0))
            progressFillWidthConstraint?.isActive = false
            let next = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: clamped)
            progressFillWidthConstraint = next
            next.isActive = true
        } else {
            progressTrack.isHidden = true
        }

        let animeDecision = AnimeContextResolver.resolve(
            title: model.title,
            tag: model.subtitle,
            remarks: model.badge,
            wantMotionComic: model.wantMotionComic ? true : nil
        )
        let effectiveMotionComic = model.wantMotionComic || animeDecision.isMotionComic
        let effectiveAnime = !effectiveMotionComic && (model.isAnime || animeDecision.isAnime)

        let stageSize = cardContainer.bounds.width > 1 ? cardContainer.bounds.size : CGSize(width: 360, height: 202)
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            preferHighRes: false,
            maxPixelDimension: 960,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) {
            rawArtwork = cached
            hasLoadedRealArtwork = true
            PosterImageLoader.applyUpperThirdCinematicCrop(to: artworkImageView, image: cached, stageSize: stageSize)
            artworkImageView.image = cached
            return
        }

        let placeholder = PosterImageLoader.makeStudioPlaceholder(
            title: model.title,
            subtitle: model.subtitle,
            seed: model.id,
            aspectRatio: 16.0 / 9.0,
            includeText: false
        )
        rawArtwork = placeholder
        artworkImageView.layer.contentsRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        artworkImageView.image = placeholder

        let expectedID = model.id
        imageToken = PosterImageLoader.shared.loadImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            preferHighRes: false,
            maxPixelDimension: 960,
            priority: .visibleCard,
            preferPortrait: false,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) { [weak self] loaded in
            guard let self = self, self.currentModelID == expectedID, let loaded = loaded else { return }
            self.rawArtwork = loaded
            self.hasLoadedRealArtwork = true
            let currentSize = self.cardContainer.bounds.width > 1 ? self.cardContainer.bounds.size : stageSize
            PosterImageLoader.applyUpperThirdCinematicCrop(to: self.artworkImageView, image: loaded, stageSize: currentSize)
            if UIAccessibility.isReduceMotionEnabled {
                self.artworkImageView.image = loaded
            } else {
                UIView.transition(
                    with: self.artworkImageView,
                    duration: 0.20,
                    options: [.transitionCrossDissolve, .allowUserInteraction]
                ) {
                    self.artworkImageView.image = loaded
                }
            }
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            UIView.animate(
                withDuration: isHighlighted ? 0.14 : 0.28,
                delay: 0,
                usingSpringWithDamping: 0.76,
                initialSpringVelocity: 0.25,
                options: [.allowUserInteraction, .beginFromCurrentState]
            ) {
                self.cardContainer.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.972, y: 0.972)
                    : .identity
            }
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: cardContainer)))
    }
}

// MARK: - Curated Archetype Cells (Editorial / Mood Capsule / Studio Gallery / Poster Mosaic)

private final class CuratedEditorialCardCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "CuratedEditorialCardCell"

    private let card = MarcoGradientCardView(cornerRadius: MarcoRadii.card)
    private let posterBackView = UIImageView()
    private let posterFrontView = UIImageView()
    private let badgeLabel = UILabel()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var tokens: [PosterImageLoadToken] = []
    private var currentCardId: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.applyHairlineBorder()
        contentView.addSubview(card)

        posterBackView.translatesAutoresizingMaskIntoConstraints = false
        posterBackView.contentMode = .scaleAspectFill
        posterBackView.applyContinuousCorners(8)
        posterBackView.transform = CGAffineTransform(rotationAngle: 0.11)
        card.addSubview(posterBackView)

        posterFrontView.translatesAutoresizingMaskIntoConstraints = false
        posterFrontView.contentMode = .scaleAspectFill
        posterFrontView.applyContinuousCorners(9)
        posterFrontView.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.28))
        card.addSubview(posterFrontView)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = MarcoTypography.badge
        badgeLabel.textColor = .white
        badgeLabel.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        badgeLabel.applyContinuousCorners(6)
        card.addSubview(badgeLabel)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 16.5, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.numberOfLines = 2
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.86
        card.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = UIColor.white.withAlphaComponent(0.84)
        subtitleLabel.numberOfLines = 2
        card.addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            badgeLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 14),
            badgeLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            badgeLabel.heightAnchor.constraint(equalToConstant: 20),

            titleLabel.topAnchor.constraint(equalTo: badgeLabel.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: posterFrontView.leadingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 14),
            subtitleLabel.trailingAnchor.constraint(equalTo: posterFrontView.leadingAnchor, constant: -12),

            posterFrontView.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),
            posterFrontView.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            posterFrontView.widthAnchor.constraint(equalToConstant: 66),
            posterFrontView.heightAnchor.constraint(equalToConstant: 96),

            posterBackView.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -8),
            posterBackView.centerYAnchor.constraint(equalTo: card.centerYAnchor, constant: 4),
            posterBackView.widthAnchor.constraint(equalToConstant: 58),
            posterBackView.heightAnchor.constraint(equalToConstant: 86),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        tokens.forEach { $0.cancel() }
        tokens.removeAll()
        currentCardId = nil
        posterFrontView.image = nil
        posterBackView.image = nil
    }

    func configure(cardId: String, title: String, subtitle: String, badge: String, tint: UIColor, videos: [CmsVideo]) {
        tokens.forEach { $0.cancel() }
        tokens.removeAll()
        currentCardId = cardId

        badgeLabel.text = "  \(badge)  "
        titleLabel.text = title
        subtitleLabel.text = subtitle
        card.configure(tint: tint)
        loadThumbnail(into: posterFrontView, video: videos.first, expectedCardId: cardId)
        loadThumbnail(into: posterBackView, video: videos.dropFirst().first ?? videos.first, expectedCardId: cardId)
    }

    private func loadThumbnail(into view: UIImageView, video: CmsVideo?, expectedCardId: String) {
        guard let v = video else {
            view.image = nil
            return
        }
        let decision = AnimeContextResolver.resolve(video: v)
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: v.poster,
            isPrivate: false,
            title: v.title,
            year: v.year,
            wantMotionComic: decision.isMotionComic,
            isAnime: decision.isAnime
        ) {
            view.image = cached
            return
        }
        view.image = PosterImageLoader.makeStudioPlaceholder(title: v.title, subtitle: v.remarks, seed: v.id, includeText: false)
        if let token = PosterImageLoader.shared.loadImage(
            urlString: v.poster,
            isPrivate: false,
            title: v.title,
            year: v.year,
            maxPixelDimension: 360,
            wantMotionComic: decision.isMotionComic,
            isAnime: decision.isAnime
        ) { [weak self, weak view] img in
            guard let self = self, self.currentCardId == expectedCardId, let img = img else { return }
            view?.image = img
        } {
            tokens.append(token)
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: card)))
    }
}

private final class CuratedMoodCapsuleCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "CuratedMoodCapsuleCell"

    private let pill = UIView()
    private let thumbView = UIImageView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let textStack = UIStackView()
    private var token: PosterImageLoadToken?
    private var currentCardId: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.backgroundColor = MarcoColors.cardSurface
        pill.applyContinuousCorners(16)
        pill.applyHairlineBorder()
        contentView.addSubview(pill)

        thumbView.translatesAutoresizingMaskIntoConstraints = false
        thumbView.contentMode = .scaleAspectFill
        thumbView.applyContinuousCorners(10)
        pill.addSubview(thumbView)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2
        pill.addSubview(textStack)

        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1

        countLabel.font = MarcoTypography.caption
        countLabel.textColor = MarcoColors.secondaryText
        countLabel.numberOfLines = 1

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(countLabel)

        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: contentView.topAnchor),
            pill.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pill.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            thumbView.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 8),
            thumbView.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
            thumbView.widthAnchor.constraint(equalToConstant: 42),
            thumbView.heightAnchor.constraint(equalToConstant: 56),

            textStack.leadingAnchor.constraint(equalTo: thumbView.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
            textStack.centerYAnchor.constraint(equalTo: pill.centerYAnchor),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        token?.cancel()
        token = nil
        currentCardId = nil
        thumbView.image = nil
    }

    func configure(cardId: String, title: String, subtitle: String, video: CmsVideo?) {
        token?.cancel()
        token = nil
        currentCardId = cardId

        titleLabel.text = title
        countLabel.text = subtitle
        guard let v = video else {
            thumbView.image = nil
            return
        }
        let decision = AnimeContextResolver.resolve(video: v)
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: v.poster,
            isPrivate: false,
            title: v.title,
            year: v.year,
            wantMotionComic: decision.isMotionComic,
            isAnime: decision.isAnime
        ) {
            thumbView.image = cached
            return
        }
        thumbView.image = PosterImageLoader.makeStudioPlaceholder(title: v.title, subtitle: v.remarks, seed: v.id, includeText: false)
        token = PosterImageLoader.shared.loadImage(
            urlString: v.poster,
            isPrivate: false,
            title: v.title,
            year: v.year,
            maxPixelDimension: 240,
            wantMotionComic: decision.isMotionComic,
            isAnime: decision.isAnime
        ) { [weak self] img in
            guard let self = self, self.currentCardId == cardId, let img = img else { return }
            self.thumbView.image = img
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .highlight(UITargetedPreview(view: pill)))
    }
}

private final class CuratedMosaicCardCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "CuratedMosaicCardCell"

    private let card = UIView()
    private let mosaicStack = UIStackView()
    private var posterViews: [UIImageView] = []
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private var tokens: [PosterImageLoadToken] = []
    private var currentCardId: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.cardSurface
        card.applyContinuousCorners(MarcoRadii.card)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        mosaicStack.translatesAutoresizingMaskIntoConstraints = false
        mosaicStack.axis = .horizontal
        mosaicStack.spacing = 6
        mosaicStack.distribution = .fillEqually
        card.addSubview(mosaicStack)

        for _ in 0..<3 {
            let iv = UIImageView()
            iv.contentMode = .scaleAspectFill
            iv.applyContinuousCorners(8)
            mosaicStack.addArrangedSubview(iv)
            posterViews.append(iv)
        }

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.setContentHuggingPriority(.required, for: .vertical)
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        card.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.setContentHuggingPriority(.required, for: .vertical)
        subtitleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        card.addSubview(subtitleLabel)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            mosaicStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            mosaicStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            mosaicStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            mosaicStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 96),

            titleLabel.topAnchor.constraint(equalTo: mosaicStack.bottomAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            subtitleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            subtitleLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -10),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        tokens.forEach { $0.cancel() }
        tokens.removeAll()
        currentCardId = nil
        posterViews.forEach { $0.image = nil }
    }

    func configure(cardId: String, title: String, subtitle: String, videos: [CmsVideo]) {
        tokens.forEach { $0.cancel() }
        tokens.removeAll()
        currentCardId = cardId

        titleLabel.text = title
        subtitleLabel.text = subtitle
        for (idx, iv) in posterViews.enumerated() {
            guard idx < videos.count else {
                iv.image = nil
                iv.backgroundColor = MarcoColors.posterPlaceholderBase
                continue
            }
            let v = videos[idx]
            let decision = AnimeContextResolver.resolve(video: v)
            if let cached = PosterImageLoader.shared.cachedImage(
                urlString: v.poster,
                isPrivate: false,
                title: v.title,
                year: v.year,
                wantMotionComic: decision.isMotionComic,
                isAnime: decision.isAnime
            ) {
                iv.image = cached
                continue
            }
            iv.image = PosterImageLoader.makeStudioPlaceholder(title: v.title, subtitle: v.remarks, seed: v.id, includeText: false)
            if let t = PosterImageLoader.shared.loadImage(
                urlString: v.poster,
                isPrivate: false,
                title: v.title,
                year: v.year,
                maxPixelDimension: 320,
                wantMotionComic: decision.isMotionComic,
                isAnime: decision.isAnime
            ) { [weak self, weak iv] img in
                guard let self = self, self.currentCardId == cardId, let img = img else { return }
                iv?.image = img
            } {
                tokens.append(t)
            }
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: card)))
    }
}

// MARK: - Empty / No-Source Compliance Card Cell

private final class HomeEmptySourceCardCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeEmptySourceCardCell"

    private let card = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let bodyLabel = UILabel()
    private let btnStack = UIStackView()
    private let primaryRowStack = UIStackView()
    private let importButton = MarcoPrimaryButton(title: "+ 导入片源订阅")
    private let qrButton = MarcoSecondaryGlassButton(title: "扫码配置", symbolName: "qrcode.viewfinder")
    private let connectMediaLibraryButton = MarcoSecondaryGlassButton(
        title: "+ 连接 Emby / NAS / 网盘资源库",
        symbolName: "externaldrive.connected.to.line.below"
    )
    private let importOuterButton = MarcoSecondaryGlassButton(
        title: "一键读取外部空间设置",
        symbolName: "square.and.arrow.down"
    )

    var onImportSubscription: (() -> Void)?
    var onQrTapped: (() -> Void)?
    var onConnectMediaLibrary: (() -> Void)?
    var onImportOuterSettings: (() -> Void)?
    var importOuterSettingsSourceView: UIView { importOuterButton }

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onImportSubscription = nil
        onQrTapped = nil
        onConnectMediaLibrary = nil
        onImportOuterSettings = nil
    }

    private func setup() {
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.cardSurface
        card.applyContinuousCorners(MarcoRadii.hero)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        card.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.sectionHeader
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 0
        card.addSubview(titleLabel)

        bodyLabel.translatesAutoresizingMaskIntoConstraints = false
        bodyLabel.font = MarcoTypography.cardSubtitle
        bodyLabel.textColor = MarcoColors.secondaryText
        bodyLabel.numberOfLines = 0
        card.addSubview(bodyLabel)

        importButton.addTarget(self, action: #selector(handleImport), for: .touchUpInside)
        qrButton.addTarget(self, action: #selector(handleQr), for: .touchUpInside)
        connectMediaLibraryButton.accessibilityIdentifier = "marco.home.empty.connect_media_library_button"
        connectMediaLibraryButton.addTarget(self, action: #selector(handleConnectMediaLibrary), for: .touchUpInside)
        importOuterButton.accessibilityIdentifier = "marco.privacy.import_outer_settings_button"
        importOuterButton.addTarget(self, action: #selector(handleImportOuterSettings), for: .touchUpInside)

        primaryRowStack.translatesAutoresizingMaskIntoConstraints = false
        primaryRowStack.axis = .horizontal
        primaryRowStack.spacing = 10
        primaryRowStack.alignment = .center
        primaryRowStack.addArrangedSubview(importButton)
        primaryRowStack.addArrangedSubview(qrButton)

        btnStack.translatesAutoresizingMaskIntoConstraints = false
        btnStack.axis = .vertical
        btnStack.spacing = 10
        btnStack.alignment = .leading
        btnStack.addArrangedSubview(primaryRowStack)
        btnStack.addArrangedSubview(connectMediaLibraryButton)
        btnStack.addArrangedSubview(importOuterButton)
        card.addSubview(btnStack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            iconView.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            iconView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            iconView.widthAnchor.constraint(equalToConstant: 28),
            iconView.heightAnchor.constraint(equalToConstant: 28),

            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            bodyLabel.topAnchor.constraint(greaterThanOrEqualTo: iconView.bottomAnchor, constant: 10),
            bodyLabel.topAnchor.constraint(greaterThanOrEqualTo: titleLabel.bottomAnchor, constant: 10),
            bodyLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            bodyLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),

            btnStack.topAnchor.constraint(equalTo: bodyLabel.bottomAnchor, constant: 14),
            btnStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            btnStack.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -18),
            btnStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),
        ])

        configure(isPrivacySpace: false)
    }

    func configure(isPrivacySpace: Bool) {
        if isPrivacySpace {
            iconView.image = MarcoSymbols.image(
                "lock.fill",
                pointSize: 26,
                weight: .semibold,
                hierarchicalColor: MarcoColors.ratingGold
            )
            titleLabel.text = "隐私空间尚未添加专属片源"
            bodyLabel.text = "此处添加的片源仅保存在隐私空间内，退出即隐身且绝不云同步；也可以直接挂载隐私专属媒体库或一键读取外部空间设置。"
            importButton.setContent(title: "+ 添加隐私专属片源", symbolName: nil)
            qrButton.isHidden = true
            connectMediaLibraryButton.isHidden = false
            importOuterButton.isHidden = false
        } else {
            iconView.image = MarcoSymbols.image(
                "film.fill",
                pointSize: 26,
                weight: .semibold,
                hierarchicalColor: MarcoColors.accentTint
            )
            titleLabel.text = "欢迎使用 Marco Movie"
            bodyLabel.text = "本工具不内置、不提供、不托管任何影视内容或片源。请先导入您自有的合规订阅源、连接个人网盘或局域网媒体库（Emby / Jellyfin / Plex / WebDAV / SMB）。"
            importButton.setContent(title: "+ 导入片源订阅", symbolName: nil)
            qrButton.isHidden = false
            connectMediaLibraryButton.isHidden = false
            importOuterButton.isHidden = true
        }
    }

    @objc private func handleImport() {
        MarcoHaptics.medium()
        onImportSubscription?()
    }

    @objc private func handleQr() {
        MarcoHaptics.selection()
        onQrTapped?()
    }

    @objc private func handleConnectMediaLibrary() {
        MarcoHaptics.selection()
        onConnectMediaLibrary?()
    }

    @objc private func handleImportOuterSettings() {
        MarcoHaptics.selection()
        onImportOuterSettings?()
    }
}

// MARK: - Home Mounted Media Library Quick-Launch Pill Cell

private final class HomeMountedLibraryPillCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "HomeMountedLibraryPillCell"

    private let card = UIView()
    private let brandIconView = MarcoGradientSquircleView(cornerRadius: 11, iconSize: 22)
    private let addIconCircle = UIView()
    private let addIconImageView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let chevronView = UIImageView()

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
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.cardSurface
        card.applyContinuousCorners(16)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        brandIconView.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(brandIconView)

        addIconCircle.translatesAutoresizingMaskIntoConstraints = false
        addIconCircle.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.14)
        addIconCircle.applyContinuousCorners(11)
        addIconCircle.isHidden = true
        card.addSubview(addIconCircle)

        addIconImageView.translatesAutoresizingMaskIntoConstraints = false
        addIconImageView.image = MarcoSymbols.image(
            "plus.circle.fill",
            pointSize: 20,
            weight: .semibold,
            hierarchicalColor: MarcoColors.accentTint
        )
        addIconImageView.contentMode = .scaleAspectFit
        addIconCircle.addSubview(addIconImageView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.lineBreakMode = .byTruncatingTail

        let textStack = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2
        card.addSubview(textStack)

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = MarcoSymbols.image(
            "chevron.right",
            pointSize: 11,
            weight: .semibold,
            hierarchicalColor: MarcoColors.tertiaryText
        )
        chevronView.contentMode = .scaleAspectFit
        card.addSubview(chevronView)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            brandIconView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            brandIconView.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            brandIconView.widthAnchor.constraint(equalToConstant: 38),
            brandIconView.heightAnchor.constraint(equalToConstant: 38),

            addIconCircle.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            addIconCircle.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            addIconCircle.widthAnchor.constraint(equalToConstant: 38),
            addIconCircle.heightAnchor.constraint(equalToConstant: 38),

            addIconImageView.centerXAnchor.constraint(equalTo: addIconCircle.centerXAnchor),
            addIconImageView.centerYAnchor.constraint(equalTo: addIconCircle.centerYAnchor),
            addIconImageView.widthAnchor.constraint(equalToConstant: 22),
            addIconImageView.heightAnchor.constraint(equalToConstant: 22),

            textStack.leadingAnchor.constraint(equalTo: brandIconView.trailingAnchor, constant: 9),
            textStack.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -6),

            chevronView.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            chevronView.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 10),
            chevronView.heightAnchor.constraint(equalToConstant: 12),
        ])
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14, delay: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.card.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
                self.card.alpha = self.isHighlighted ? 0.86 : 1.0
            }
        }
    }

    func configure(entry: MountedMediaLibraryEntry) {
        brandIconView.isHidden = false
        addIconCircle.isHidden = true
        brandIconView.configure(brand: entry.brandIcon, iconSize: 22, cornerRadius: 11)
        titleLabel.text = entry.displayTitle
        subtitleLabel.text = entry.protocolBadge
        chevronView.isHidden = false
        accessibilityIdentifier = "marco.home.mounted_library.\(entry.stableId)"
    }

    func configureAddTrigger() {
        brandIconView.isHidden = true
        addIconCircle.isHidden = false
        titleLabel.text = "添加资源库"
        subtitleLabel.text = "Emby / NAS / 网盘"
        chevronView.isHidden = true
        accessibilityIdentifier = "marco.home.mounted_library.add_trigger"
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: card)))
    }
}

// MARK: - Category / Filter Bar Chip Cell

private final class HomeCategoryPillCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "HomeCategoryPillCell"

    private let pill = UIView()
    private let stack = UIStackView()
    private let iconView = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.applyContinuousCorners(17)
        contentView.addSubview(pill)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.spacing = 5
        stack.alignment = .center
        pill.addSubview(stack)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.isHidden = true

        label.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        label.textAlignment = .center

        stack.addArrangedSubview(iconView)
        stack.addArrangedSubview(label)

        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: contentView.topAnchor),
            pill.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pill.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),

            stack.topAnchor.constraint(equalTo: pill.topAnchor, constant: 7),
            stack.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -7),
            stack.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -14),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        title: String,
        selected: Bool,
        symbolName: String? = nil,
        accentActive: Bool = false,
        isSecondary: Bool = false
    ) {
        label.text = title
        label.font = isSecondary
            ? UIFont.systemFont(ofSize: 12.5, weight: selected ? .semibold : .medium)
            : UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        pill.applyContinuousCorners(isSecondary ? 15 : 17)
        if let sym = symbolName {
            iconView.isHidden = false
            let fg: UIColor = (selected || accentActive) ? .white : MarcoColors.primaryText
            iconView.image = MarcoSymbols.image(sym, pointSize: 12.5, weight: .semibold, hierarchicalColor: fg)
            iconView.tintColor = fg
        } else {
            iconView.isHidden = true
        }

        if accentActive {
            pill.backgroundColor = MarcoColors.accentTint
            label.textColor = .white
            pill.layer.borderWidth = 0
        } else if selected && isSecondary {
            pill.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.18)
            label.textColor = MarcoColors.accentTint
            pill.layer.borderColor = MarcoColors.accentTint.withAlphaComponent(0.55).cgColor
            pill.layer.borderWidth = 1.0
        } else if selected {
            pill.backgroundColor = MarcoColors.primaryActionFill
            label.textColor = MarcoColors.primaryActionForeground
            pill.layer.borderWidth = 0
        } else {
            pill.backgroundColor = isSecondary
                ? MarcoColors.subtleFill.withAlphaComponent(0.75)
                : MarcoColors.subtleFill
            label.textColor = isSecondary ? MarcoColors.secondaryText : MarcoColors.primaryText
            pill.applyHairlineBorder()
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .highlight(UITargetedPreview(view: pill)))
    }
}

// MARK: - Catalog Loading Skeleton & Native Status Card Cells

private final class HomeCatalogSkeletonCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeCatalogSkeletonCell"

    private let posterSkeleton = UIView()
    private let titleSkeleton = UIView()
    private let subtitleSkeleton = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        contentView.backgroundColor = .clear
        isUserInteractionEnabled = false

        posterSkeleton.translatesAutoresizingMaskIntoConstraints = false
        posterSkeleton.backgroundColor = MarcoColors.subtleFill
        posterSkeleton.applyContinuousCorners(MarcoRadii.poster)
        contentView.addSubview(posterSkeleton)

        titleSkeleton.translatesAutoresizingMaskIntoConstraints = false
        titleSkeleton.backgroundColor = MarcoColors.subtleFill
        titleSkeleton.applyContinuousCorners(5)
        contentView.addSubview(titleSkeleton)

        subtitleSkeleton.translatesAutoresizingMaskIntoConstraints = false
        subtitleSkeleton.backgroundColor = MarcoColors.subtleFill
        subtitleSkeleton.applyContinuousCorners(4)
        contentView.addSubview(subtitleSkeleton)

        NSLayoutConstraint.activate([
            posterSkeleton.topAnchor.constraint(equalTo: contentView.topAnchor),
            posterSkeleton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            posterSkeleton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            posterSkeleton.heightAnchor.constraint(equalTo: posterSkeleton.widthAnchor, multiplier: 1.5),

            titleSkeleton.topAnchor.constraint(equalTo: posterSkeleton.bottomAnchor, constant: 9),
            titleSkeleton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            titleSkeleton.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.80),
            titleSkeleton.heightAnchor.constraint(equalToConstant: 13),

            subtitleSkeleton.topAnchor.constraint(equalTo: titleSkeleton.bottomAnchor, constant: 6),
            subtitleSkeleton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            subtitleSkeleton.widthAnchor.constraint(equalTo: contentView.widthAnchor, multiplier: 0.54),
            subtitleSkeleton.heightAnchor.constraint(equalToConstant: 10),
        ])
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startPulseAnimation()
        } else {
            stopPulseAnimation()
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stopPulseAnimation()
    }

    func startPulseAnimation() {
        stopPulseAnimation()
        if UIAccessibility.isReduceMotionEnabled {
            contentView.alpha = 0.70
            return
        }
        contentView.alpha = 1.0
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.fromValue = 0.45
        pulse.toValue = 0.92
        pulse.duration = 0.95
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        posterSkeleton.layer.add(pulse, forKey: "marco.skeleton.pulse")
        titleSkeleton.layer.add(pulse, forKey: "marco.skeleton.pulse")
        subtitleSkeleton.layer.add(pulse, forKey: "marco.skeleton.pulse")
    }

    private func stopPulseAnimation() {
        posterSkeleton.layer.removeAnimation(forKey: "marco.skeleton.pulse")
        titleSkeleton.layer.removeAnimation(forKey: "marco.skeleton.pulse")
        subtitleSkeleton.layer.removeAnimation(forKey: "marco.skeleton.pulse")
    }
}

private final class HomeCatalogStatusCardCell: UICollectionViewCell {
    static let reuseIdentifier = "HomeCatalogStatusCardCell"

    private let card = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let messageLabel = UILabel()
    private let retryButton = MarcoPrimaryButton(title: "重新加载")
    private let switchSiteButton = MarcoSecondaryGlassButton(title: "切换片源", symbolName: "globe")

    var onRetry: (() -> Void)?
    var onSwitchSite: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        contentView.backgroundColor = .clear
        accessibilityIdentifier = "marco.home.catalog.status_card"

        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.cardSurface
        card.applyContinuousCorners(MarcoRadii.hero)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        card.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.sectionHeader
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 2
        card.addSubview(titleLabel)

        messageLabel.translatesAutoresizingMaskIntoConstraints = false
        messageLabel.font = MarcoTypography.cardSubtitle
        messageLabel.textColor = MarcoColors.secondaryText
        messageLabel.numberOfLines = 0
        card.addSubview(messageLabel)

        retryButton.accessibilityIdentifier = "marco.home.catalog.retry_button"
        retryButton.addTarget(self, action: #selector(handleRetry), for: .touchUpInside)

        switchSiteButton.accessibilityIdentifier = "marco.home.catalog.switch_site_button"
        switchSiteButton.addTarget(self, action: #selector(handleSwitchSite), for: .touchUpInside)

        let btnStack = UIStackView(arrangedSubviews: [retryButton, switchSiteButton])
        btnStack.translatesAutoresizingMaskIntoConstraints = false
        btnStack.axis = .horizontal
        btnStack.spacing = 10
        btnStack.alignment = .center
        card.addSubview(btnStack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            iconView.topAnchor.constraint(equalTo: card.topAnchor, constant: 18),
            iconView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            iconView.widthAnchor.constraint(equalToConstant: 24),
            iconView.heightAnchor.constraint(equalToConstant: 24),

            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            messageLabel.topAnchor.constraint(greaterThanOrEqualTo: iconView.bottomAnchor, constant: 10),
            messageLabel.topAnchor.constraint(greaterThanOrEqualTo: titleLabel.bottomAnchor, constant: 10),
            messageLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            messageLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -18),

            btnStack.topAnchor.constraint(equalTo: messageLabel.bottomAnchor, constant: 14),
            btnStack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 18),
            btnStack.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -18),
            btnStack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),
        ])
    }

    func configure(title: String, message: String, isError: Bool) {
        let symbolName = isError ? "exclamationmark.triangle" : "film"
        let symbolColor: UIColor = isError ? MarcoColors.ratingGold : MarcoColors.accentTint
        iconView.image = MarcoSymbols.image(
            symbolName,
            pointSize: 22,
            weight: .semibold,
            hierarchicalColor: symbolColor
        )
        titleLabel.text = title
        messageLabel.text = message
    }

    @objc private func handleRetry() {
        MarcoHaptics.medium()
        onRetry?()
    }

    @objc private func handleSwitchSite() {
        MarcoHaptics.selection()
        onSwitchSite?()
    }
}

private enum HomeUiTimeoutError: Error, LocalizedError {
    case timedOut

    var errorDescription: String? {
        "当前片源响应超时，请重新加载或切换其他片源。"
    }
}

private final class HomeTimeoutRaceGate<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Error>?
    private var finished = false
    private var pendingResult: Result<T, Error>?

    func install(_ continuation: CheckedContinuation<T, Error>) {
        var immediate: Result<T, Error>?
        lock.lock()
        if finished {
            immediate = pendingResult
            pendingResult = nil
        } else {
            self.continuation = continuation
        }
        lock.unlock()
        if let immediate = immediate {
            continuation.resume(with: immediate)
        }
    }

    func complete(_ result: Result<T, Error>) {
        var cont: CheckedContinuation<T, Error>?
        lock.lock()
        if !finished {
            finished = true
            cont = continuation
            continuation = nil
            if cont == nil {
                pendingResult = result
            }
        }
        lock.unlock()
        cont?.resume(with: result)
    }
}

// MARK: - Home View Controller

public final class HomeViewController: UIViewController,
    UICollectionViewDelegate,
    UICollectionViewDataSourcePrefetching,
    MarcoVerticalDockContextActionHandler
{
    private enum SectionKind: Hashable {
        case hero
        case emptySource
        case mountedLibraries
        case continueWatching
        case curatedWidescreenRadar
        case curatedEditorialPicks
        case curatedHotStream
        case curatedMoodCapsules
        case curatedStudioGalleries
        case curatedPosterMosaics
        case categoryFilterBar
        case subCategoryFilterBar
        case sourceUpdatesGrid
    }

    private struct CuratedCardSpec: Hashable {
        let id: String
        let presetId: String
        let title: String
        let subtitle: String
        let badge: String
        let accentHex: UInt32
        let contentFingerprint: Int
    }

    private enum CatalogLoadState: Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
        case empty
    }

    private struct FallbackProbeWinner: Sendable {
        let site: CmsSite
        let payload: SiteHomePayload
        let videos: [CmsVideo]
    }

    private enum HomeItem: Hashable {
        case heroSlide(index: Int, version: Int, video: CmsVideo)
        case emptySource(isPrivacySpace: Bool)
        case mountedLibrary(MountedMediaLibraryEntry)
        case addMountedLibraryTrigger
        case history(WatchHistoryItem)
        case radarVideo(CmsVideo)
        case editorialCard(CuratedCardSpec)
        case hotStreamVideo(rank: Int, video: CmsVideo)
        case moodCapsule(CuratedCardSpec)
        case studioCard(CuratedCardSpec)
        case mosaicCard(CuratedCardSpec)
        case categoryChip(id: String, name: String, selected: Bool)
        case subCategoryChip(id: String, name: String, selected: Bool)
        case subFilterChip(key: String, value: String, name: String, selected: Bool)
        case filterTriggerChip(activeCount: Int)
        case gridVideo(CmsVideo)
        case gridSkeleton(Int)
        case gridStatusCard(title: String, message: String, isError: Bool)

        static func == (lhs: HomeItem, rhs: HomeItem) -> Bool {
            switch (lhs, rhs) {
            case let (.heroSlide(i1, v1, vid1), .heroSlide(i2, v2, vid2)):
                // Key hero slide identity strictly on (index, version, video.id) so async metadata enrichment
                // (year / area / actor / description) NEVER triggers diffable cell delete+reinsert cancellation.
                return i1 == i2 && v1 == v2 && vid1.id == vid2.id
            case let (.emptySource(a), .emptySource(b)):
                return a == b
            case let (.mountedLibrary(a), .mountedLibrary(b)):
                return a == b
            case (.addMountedLibraryTrigger, .addMountedLibraryTrigger):
                return true
            case let (.history(a), .history(b)):
                return a == b
            case let (.radarVideo(a), .radarVideo(b)):
                return a == b
            case let (.editorialCard(a), .editorialCard(b)):
                return a == b
            case let (.hotStreamVideo(r1, v1), .hotStreamVideo(r2, v2)):
                return r1 == r2 && v1 == v2
            case let (.moodCapsule(a), .moodCapsule(b)):
                return a == b
            case let (.studioCard(a), .studioCard(b)):
                return a == b
            case let (.mosaicCard(a), .mosaicCard(b)):
                return a == b
            case let (.categoryChip(id1, n1, s1), .categoryChip(id2, n2, s2)):
                return id1 == id2 && n1 == n2 && s1 == s2
            case let (.subCategoryChip(id1, n1, s1), .subCategoryChip(id2, n2, s2)):
                return id1 == id2 && n1 == n2 && s1 == s2
            case let (.subFilterChip(k1, v1, n1, s1), .subFilterChip(k2, v2, n2, s2)):
                return k1 == k2 && v1 == v2 && n1 == n2 && s1 == s2
            case let (.filterTriggerChip(a), .filterTriggerChip(b)):
                return a == b
            case let (.gridVideo(a), .gridVideo(b)):
                return a == b
            case let (.gridSkeleton(a), .gridSkeleton(b)):
                return a == b
            case let (.gridStatusCard(t1, m1, e1), .gridStatusCard(t2, m2, e2)):
                return t1 == t2 && m1 == m2 && e1 == e2
            default:
                return false
            }
        }

        func hash(into hasher: inout Hasher) {
            switch self {
            case let .heroSlide(index, version, video):
                hasher.combine(0)
                hasher.combine(index)
                hasher.combine(version)
                hasher.combine(video.id)
            case let .emptySource(isPrivacySpace):
                hasher.combine(1)
                hasher.combine(isPrivacySpace)
            case let .mountedLibrary(entry):
                hasher.combine(2)
                hasher.combine(entry)
            case .addMountedLibraryTrigger:
                hasher.combine(3)
            case let .history(item):
                hasher.combine(4)
                hasher.combine(item)
            case let .radarVideo(video):
                hasher.combine(5)
                hasher.combine(video)
            case let .editorialCard(spec):
                hasher.combine(6)
                hasher.combine(spec)
            case let .hotStreamVideo(rank, video):
                hasher.combine(7)
                hasher.combine(rank)
                hasher.combine(video)
            case let .moodCapsule(spec):
                hasher.combine(8)
                hasher.combine(spec)
            case let .studioCard(spec):
                hasher.combine(9)
                hasher.combine(spec)
            case let .mosaicCard(spec):
                hasher.combine(10)
                hasher.combine(spec)
            case let .categoryChip(id, name, selected):
                hasher.combine(11)
                hasher.combine(id)
                hasher.combine(name)
                hasher.combine(selected)
            case let .filterTriggerChip(activeCount):
                hasher.combine(12)
                hasher.combine(activeCount)
            case let .gridVideo(video):
                hasher.combine(13)
                hasher.combine(video)
            case let .gridSkeleton(idx):
                hasher.combine(14)
                hasher.combine(idx)
            case let .gridStatusCard(title, message, isError):
                hasher.combine(15)
                hasher.combine(title)
                hasher.combine(message)
                hasher.combine(isError)
            case let .subCategoryChip(id, name, selected):
                hasher.combine(16)
                hasher.combine(id)
                hasher.combine(name)
                hasher.combine(selected)
            case let .subFilterChip(key, value, name, selected):
                hasher.combine(17)
                hasher.combine(key)
                hasher.combine(value)
                hasher.combine(name)
                hasher.combine(selected)
            }
        }
    }

    private let store: AppStateStore

    public var onRequestSearch: (() -> Void)?
    public var onRequestOpenSettings: (() -> Void)?
    public var onRequestOpenCurated: (() -> Void)?

    public var mountedMediaLibraryCountForTesting: Int {
        store.mountedMediaLibraries().count
    }

    // Layer-0 Rex Ambient Glow
    private let ambientGlowView = AmbientGlowView()

    // Floating Inline Top Header (NO UINavigationBar, NO UIBarButtonItem; progressive borderless blur shield on scroll)
    private let topHeaderBlurShieldView = UIVisualEffectView(effect: UIBlurEffect(style: .systemChromeMaterial))
    private let topHeaderScrimGradientLayer = CAGradientLayer()
    private let topHeaderBlurMaskLayer = CAGradientLayer()
    private let topEdgeFeatherView = UIView()
    private let topEdgeFeatherLayer = CAGradientLayer()
    private let floatingHeaderBar = UIView()
    private let leftHeaderStack = UIStackView()
    private let brandHeaderView = MarcoBrandHeaderView()
    private let rightPillsContainer = MarcoGlassContainerView(spacing: 4)
    private let rightPillsStack = UIStackView()
    private let depotPill = HomeFloatingGlassPill()
    private let sitePill = HomeFloatingGlassPill()
    private let configPill = HomeFloatingGlassPill()
    private var leftHeaderTopConstraint: NSLayoutConstraint?
    private var leftHeaderMinTopConstraint: NSLayoutConstraint?
    private var leftHeaderLeadingConstraint: NSLayoutConstraint?
    private var rightPillsTopConstraint: NSLayoutConstraint?
    private var rightPillsMinTopConstraint: NSLayoutConstraint?
    private var rightPillsTrailingConstraint: NSLayoutConstraint?
    private var headerMidGapConstraint: NSLayoutConstraint?
    // V22 iPhone Duo Row-1 exact centerY + physical edge constraints & Book left/right split guards
    private var leftHeaderDuoCenterYConstraint: NSLayoutConstraint?
    private var rightPillsDuoCenterYConstraint: NSLayoutConstraint?
    private var leftHeaderDuoLeadingConstraint: NSLayoutConstraint?
    private var leftHeaderDuoTrailingAvoidConstraint: NSLayoutConstraint?
    private var rightPillsDuoTrailingConstraint: NSLayoutConstraint?
    private var duoBookLeftMaxXConstraint: NSLayoutConstraint?
    private var duoBookRightMinXConstraint: NSLayoutConstraint?

    // Floating Pull-to-Refresh Pill
    private let pullRefreshPill = MarcoGlassSurfaceView(style: .capsule, isInteractive: false)
    private let pullRefreshSpinner = UIActivityIndicatorView(style: .medium)
    private let pullRefreshLabel = UILabel()

    // V22 Hover Dual-Posture Split Hero Host (Tabletop 455pt top showcase / Book 0..455pt left Hero)
    private let duoSplitHeroHostView = UIView()
    private let duoSplitHeroSlideView = HomeHeroSlideCell(frame: .zero)
    private let duoSplitHeroPageControl = UIPageControl()
    private var duoSplitHeroTopConstraint: NSLayoutConstraint?
    private var duoSplitHeroLeadingConstraint: NSLayoutConstraint?
    private var duoSplitHeroWidthConstraint: NSLayoutConstraint?
    private var duoSplitHeroHeightConstraint: NSLayoutConstraint?
    private var isDuoSplitStageActive: Bool = false

    // CollectionView & Diffable DataSource
    private var collectionView: UICollectionView!
    private var collectionViewTopConstraint: NSLayoutConstraint?
    private var collectionViewLeadingConstraint: NSLayoutConstraint?
    private var collectionViewTrailingConstraint: NSLayoutConstraint?
    private var collectionViewBottomConstraint: NSLayoutConstraint?
    private var dataSource: UICollectionViewDiffableDataSource<SectionKind, HomeItem>!
    private weak var heroPageIndicatorView: HomeHeroPageIndicatorFooterView?
    private var lastBuiltHeroScrollingBehavior: UICollectionLayoutSectionOrthogonalScrollingBehavior = .groupPaging

    // Catalog & Filter State
    private var categories: [CmsCategory] = []
    private var filtersByCategory: [String: [CmsFilterGroup]] = [:]
    private var selectedCategoryId: String = ""
    private var activeFilters: [String: String] = [:]
    private var isShowingSubCategoryBar: Bool = false
    private var siteHeroSlides: [CmsVideo] = []
    private var heroSlides: [CmsVideo] = []
    private var heroSlidesAreCuratedFallback: Bool = false
    private var heroDataVersion: Int = 0
    private var catalogVideos: [CmsVideo] = []
    private var watchHistory: [WatchHistoryItem] = []
    private var curatedItemsByModule: [String: [CmsVideo]] = [:]
    private var lastLoadedSiteKey: String?
    private var loadGeneration: UInt64 = 0
    private var isHomeFetchInFlight: Bool = false
    private var attemptedInitialLoadSiteKey: String?
    private var lastManuallySelectedSiteKey: String?
    private var catalogLoadState: CatalogLoadState = .idle
    private var lastSourceGridWasStatusCard: Bool = false
    private var cachedTmdbApiKey: String = ""
    private var needsStateRefreshWhenVisible: Bool = false
    private var lastAppliedTmdbApiKey: String = ""
    private var lastAppliedTmdbMirrors: String = ""

    // Hero Dominant Color Cache, Orthogonal Paging, 3-Plane Parallax & Auto-Scroll Timer
    private var dominantColorByVideoId: [String: UIColor] = [:]
    private var activeHeroSlideIndex: Int = 0
    private var currentVerticalScrollOffset: CGFloat = 0
    private var currentHeroTiltOffset: DeviceTiltParallaxDriver.TiltOffset = .zero
    private var lastHeroHorizontalOffsetX: CGFloat = 0
    private var lastHeroPageWidth: CGFloat = 0
    private var lastPrefetchedHeroSlideIndex: Int?
    private var lastPrefetchedHeroVersion: Int = -1
    private var isRegisteredWithTiltDriver: Bool = false
    private var isRotationTransitionInFlight: Bool = false
    private var heroAutoScrollTimer: Timer?
    private var isHomeScreenVisible: Bool = false
    private var lastManualHeroSwipeAt: CFTimeInterval = 0

    // Scroll & Layout Caches (Zero-Allocation 120Hz Path)
    private var isOverHeroHeaderLightInk: Bool?
    private var currentBackdropFadeProgress: CGFloat = 0.0
    private var lastAppliedBackdropFadeProgress: CGFloat = -1.0
    private var lastAppliedTopFeatherProgress: CGFloat = -1.0
    private var lastSafeAreaTop: CGFloat = 0
    private var lastSafeAreaRight: CGFloat = 0
    private var lastLayoutHeroHeight: CGFloat = 0
    private var lastLayoutBoundsWidth: CGFloat = 0
    private var lastAppliedGridDensity: String = ""
    private var lastAppliedCardSubtitleMode: String = ""

    // Paging, Refresh & Silent Hero Metadata Enrichment State
    private var currentPage = 1
    private var pageCount = 1
    private var isLoadingMore = false
    private var isRefreshing = false
    private var pullRefreshArmed = false
    private var loadTask: Task<Void, Never>?
    private var curatedTask: Task<Void, Never>?
    private var heroEnrichmentTask: Task<Void, Never>?
    private var studioLogoPrewarmTask: Task<Void, Never>?
    private var hasScheduledStudioLogoPrewarm = false
    private var enrichedHeroVideoKeys = Set<String>()
    private var enrichedHeroDoubanMetaById: [String: StylizedTitleLogoService.DoubanFastMetadataResult] = [:]
    private var heroEnrichmentSession: URLSession = HomeViewController.makeHeroEnrichmentSession()

    private static func makeHeroEnrichmentSession() -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 5
        cfg.timeoutIntervalForResource = 8
        cfg.urlCache = nil
        return URLSession(configuration: cfg)
    }

    private var networkObserver: NSObjectProtocol?
    private var artworkResolveObserver: NSObjectProtocol?
    private var isArtworkResolveReloadPending: Bool = false
    private var isReloadingVisibleArtwork: Bool = false

    private func rotateHeroEnrichmentSession() {
        let previous = heroEnrichmentSession
        heroEnrichmentSession = Self.makeHeroEnrichmentSession()
        previous.marcoCancelTasksAndGracefullyInvalidate()
    }

    public var heroEnrichmentSessionIdentityForTesting: ObjectIdentifier {
        ObjectIdentifier(heroEnrichmentSession)
    }

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        heroAutoScrollTimer?.invalidate()
        loadTask?.cancel()
        curatedTask?.cancel()
        heroEnrichmentTask?.cancel()
        studioLogoPrewarmTask?.cancel()
        if isRegisteredWithTiltDriver {
            Task { @MainActor in
                DeviceTiltParallaxDriver.shared.unregister(id: "home.hero")
            }
        }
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
        view.backgroundColor = MarcoColors.canvasBackground
        cachedTmdbApiKey = store.storage.tmdbApiKey()
        lastAppliedTmdbApiKey = cachedTmdbApiKey
        lastAppliedTmdbMirrors = "\(store.storage.tmdbApiMirror())|\(store.storage.tmdbImageMirror())"
        let initialPrefs = store.storage.preferences()
        lastAppliedGridDensity = initialPrefs.gridDensity
        lastAppliedCardSubtitleMode = initialPrefs.cardSubtitleMode
        setupHierarchy()
        configureDataSource()
        observeStore()
        hydrateCuratedDiscovery(forceRefresh: false)
        loadInitialData()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        isHomeScreenVisible = true
        if needsStateRefreshWhenVisible {
            needsStateRefreshWhenVisible = false
            syncTmdbConfigurationChangesIfNeeded()
            performStoreStateRefresh()
        } else {
            updateFloatingHeaderControls()
        }
        reloadVisibleArtworkIfNeeded()
        updateBrandTitleVisibility()
        restartHeroAutoScrollTimer()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isRegisteredWithTiltDriver = true
        DeviceTiltParallaxDriver.shared.register(id: "home.hero") { @MainActor [weak self] tilt in
            guard let self = self else { return }
            self.currentHeroTiltOffset = tilt
            guard self.hasActiveHero, !self.isRotationTransitionInFlight else { return }
            self.pushHeroThreePlaneParallaxToVisibleCells()
        }
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isHomeScreenVisible = false
        stopHeroAutoScrollTimer()
        if isRegisteredWithTiltDriver {
            isRegisteredWithTiltDriver = false
            DeviceTiltParallaxDriver.shared.unregister(id: "home.hero")
        }
        currentHeroTiltOffset = .zero
    }

    public override func updateViewConstraints() {
        MarcoFormFactorPostureCoordinator.shared.touchReservedRegionsForUIKitTracking(on: view)
        super.updateViewConstraints()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topHeaderBlurMaskLayer.frame = topHeaderBlurShieldView.bounds
        topHeaderScrimGradientLayer.frame = topHeaderBlurShieldView.bounds
        topEdgeFeatherLayer.frame = topEdgeFeatherView.bounds
        CATransaction.commit()

        if isRotationTransitionInFlight {
            return
        }

        applyDuoSplitStageLayoutIfNeeded(targetSize: nil)
        updateCollectionInsets()
        updateBrandTitleVisibility()

        let currentSafeTop = view.safeAreaInsets.top
        let currentHeroH = heroHeightForCurrentTraits
        let currentWidth = view.bounds.width
        var needsLayoutInvalidation = false
        var widthChanged = false
        if currentWidth > 1.0 && abs(currentWidth - lastLayoutBoundsWidth) > 1.0 {
            lastLayoutBoundsWidth = currentWidth
            lastHeroPageWidth = currentWidth
            lastHeroHorizontalOffsetX = CGFloat(activeHeroSlideIndex) * currentWidth
            updateFloatingHeaderControls()
            needsLayoutInvalidation = true
            widthChanged = true
        }
        if abs(currentSafeTop - lastSafeAreaTop) > 0.5 || abs(currentHeroH - lastLayoutHeroHeight) > 1.0 {
            lastSafeAreaTop = currentSafeTop
            lastLayoutHeroHeight = currentHeroH
            needsLayoutInvalidation = true
        }
        if needsLayoutInvalidation {
            collectionView.collectionViewLayout.invalidateLayout()
        }
        if widthChanged {
            heroPageIndicatorView?.updateAlignment(heroPageIndicatorAlignment(for: currentHomePostureSnapshot()))
            realignVisibleHeroCellsAfterWidthChange(targetWidth: currentWidth, scrollToActiveSlide: false)
        }
        syncRexAtmosphereConfiguration()
    }

    public override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        guard isViewLoaded else { return }
        isRotationTransitionInFlight = true
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self, self.isViewLoaded, size.width > 1.0 else { return }
            let targetSnapshot = self.currentHomePostureSnapshot(overrideSize: size)
            let targetHeroH = self.heroHeight(forViewportSize: size)
            self.lastLayoutBoundsWidth = size.width
            self.lastHeroPageWidth = size.width
            self.lastHeroHorizontalOffsetX = CGFloat(self.activeHeroSlideIndex) * size.width
            self.lastLayoutHeroHeight = targetHeroH
            self.applyDuoSplitStageLayoutIfNeeded(targetSize: size)
            self.updateBrandTitleVisibility(targetSize: size)
            self.updateCollectionInsets(targetSize: size)
            self.updateFloatingHeaderControls()
            self.heroPageIndicatorView?.updateAlignment(self.heroPageIndicatorAlignment(for: targetSnapshot))
            self.collectionView?.collectionViewLayout.invalidateLayout()
            self.view.layoutIfNeeded()
            if self.isDuoSplitStageActive {
                let stageSize = self.duoSplitHeroHostView.bounds.size.width > 1.0
                    ? self.duoSplitHeroHostView.bounds.size
                    : CGSize(width: size.width, height: targetHeroH)
                self.duoSplitHeroSlideView.prepareForRotationTransition(
                    targetBoundsSize: stageSize,
                    targetSnapshot: targetSnapshot
                )
            } else if let cv = self.collectionView {
                let stageSize = CGSize(width: size.width, height: targetHeroH)
                for cell in cv.visibleCells {
                    if let heroCell = cell as? HomeHeroSlideCell {
                        heroCell.applyTrailingDockClearance(self.view.safeAreaInsets.right)
                        heroCell.prepareForRotationTransition(
                            targetBoundsSize: stageSize,
                            targetSnapshot: targetSnapshot
                        )
                    }
                }
            }
        }) { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.isRotationTransitionInFlight = false
            self.duoSplitHeroSlideView.endRotationTransition()
            if let cv = self.collectionView {
                for cell in cv.visibleCells {
                    if let heroCell = cell as? HomeHeroSlideCell {
                        heroCell.endRotationTransition()
                    }
                }
            }
            let finalSize: CGSize = (size.width > 1.0 && size.height > 1.0)
                ? size
                : self.view.bounds.size
            let finalWidth = finalSize.width
            guard finalWidth > 1.0 else { return }
            let finalSnapshot = self.currentHomePostureSnapshot(overrideSize: finalSize)
            self.lastLayoutBoundsWidth = finalWidth
            self.lastHeroPageWidth = finalWidth
            self.lastHeroHorizontalOffsetX = CGFloat(self.activeHeroSlideIndex) * finalWidth
            self.lastLayoutHeroHeight = self.heroHeight(forViewportSize: finalSize)
            self.applyDuoSplitStageLayoutIfNeeded(targetSize: finalSize)
            self.updateBrandTitleVisibility(targetSize: finalSize)
            self.updateCollectionInsets(targetSize: finalSize)
            self.heroPageIndicatorView?.updateAlignment(self.heroPageIndicatorAlignment(for: finalSnapshot))
            self.collectionView?.collectionViewLayout.invalidateLayout()
            self.collectionView?.layoutIfNeeded()
            self.realignVisibleHeroCellsAfterWidthChange(targetWidth: finalWidth, scrollToActiveSlide: true)
            self.refreshVisibleHeroArtworkIfAspectBucketChanged(viewportSize: finalSize)
        }
    }

    private func realignVisibleHeroCellsAfterWidthChange(targetWidth: CGFloat, scrollToActiveSlide: Bool) {
        guard let cv = collectionView, targetWidth > 1.0 else { return }
        if isDuoSplitStageActive {
            refreshDuoSplitHeroSlide()
            return
        }
        if scrollToActiveSlide,
           cv.window != nil,
           hasActiveHero,
           let sections = dataSource?.snapshot().sectionIdentifiers,
           let heroSectionIdx = sections.firstIndex(of: .hero)
        {
            let count = cv.numberOfItems(inSection: heroSectionIdx)
            if count > 0 {
                let safeIdx = min(max(activeHeroSlideIndex, 0), count - 1)
                activeHeroSlideIndex = safeIdx
                if safeIdx > 0 {
                    cv.scrollToItem(
                        at: IndexPath(item: safeIdx, section: heroSectionIdx),
                        at: .left,
                        animated: false
                    )
                }
            }
        }
        for cell in cv.visibleCells {
            guard let heroCell = cell as? HomeHeroSlideCell else { continue }
            let ip = cv.indexPath(for: heroCell)
            let rel: CGFloat
            if let ip {
                rel = (ip.item == activeHeroSlideIndex) ? 0.0 : CGFloat(ip.item - activeHeroSlideIndex) * targetWidth
            } else {
                rel = 0.0
            }
            heroCell.applyTrailingDockClearance(view.safeAreaInsets.right)
            heroCell.refreshForPostureChange()
            heroCell.applyThreePlaneParallax(
                horizontalRelativeOffset: rel,
                containerWidth: targetWidth,
                verticalScrollOffset: currentVerticalScrollOffset,
                tilt: currentHeroTiltOffset
            )
        }
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyDuoSplitStageLayoutIfNeeded(targetSize: nil)
        updateCollectionInsets()
        let topChanged = abs(view.safeAreaInsets.top - lastSafeAreaTop) > 0.5
        let rightChanged = abs(view.safeAreaInsets.right - lastSafeAreaRight) > 0.5
        if topChanged || rightChanged {
            lastSafeAreaTop = view.safeAreaInsets.top
            lastSafeAreaRight = view.safeAreaInsets.right
            updateBrandTitleVisibility()
            collectionView?.collectionViewLayout.invalidateLayout()
            if rightChanged, let cv = collectionView {
                for cell in cv.visibleCells {
                    if let heroCell = cell as? HomeHeroSlideCell {
                        heroCell.applyTrailingDockClearance(view.safeAreaInsets.right)
                        heroCell.refreshForPostureChange()
                    }
                }
            }
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            lastLayoutHeroHeight = heroHeightForCurrentTraits
            applyDuoSplitStageLayoutIfNeeded(targetSize: nil)
            collectionView?.collectionViewLayout.invalidateLayout()
            updateCollectionInsets()
            updateBrandTitleVisibility()
            updateFloatingHeaderControls()
            applySnapshot()
        }
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            isOverHeroHeaderLightInk = nil
            lastAppliedBackdropFadeProgress = -1.0
            lastAppliedTopFeatherProgress = -1.0
            topHeaderBlurShieldView.effect = UIBlurEffect(style: .systemChromeMaterial)
            updateTopHeaderScrimColors()
            updateTopEdgeFeatherColors(fadeProgress: hasActiveHero ? currentBackdropFadeProgress : 1.0, force: true)
            updateFloatingHeaderInkForCurrentOffset()
            updateHeroPageIndicatorPolarity()
        }
    }

    private var physicalSafeAreaInsets: UIEdgeInsets {
        if let winInsets = viewIfLoaded?.window?.safeAreaInsets {
            return winInsets
        }
        guard isViewLoaded else { return .zero }
        let v = view.safeAreaInsets
        let navAdd = navigationController?.additionalSafeAreaInsets ?? .zero
        let selfAdd = additionalSafeAreaInsets
        return UIEdgeInsets(
            top: max(0, v.top - navAdd.top - selfAdd.top),
            left: max(0, v.left - navAdd.left - selfAdd.left),
            bottom: max(0, v.bottom - navAdd.bottom - selfAdd.bottom),
            right: max(0, v.right - navAdd.right - selfAdd.right)
        )
    }

    private func resolvedPadStatusBarClearance() -> CGFloat {
        let physicalTop = physicalSafeAreaInsets.top
        let statusBarH = viewIfLoaded?.window?.windowScene?.statusBarManager?.statusBarFrame.height ?? 24.0
        let hidden = viewIfLoaded?.window?.windowScene?.statusBarManager?.isStatusBarHidden ?? false
        return CGFloat(DuoPostureLayoutMath.padStatusBarClearance(
            physicalSafeAreaTop: Double(physicalTop),
            statusBarFrameHeight: Double(statusBarH),
            isStatusBarHidden: hidden
        ))
    }

    private func currentHomePostureSnapshot(
        overrideSize: CGSize? = nil,
        overrideWidth: CGFloat? = nil,
        traits: UITraitCollection? = nil
    ) -> MarcoPostureSnapshot {
        let physicalInsets = physicalSafeAreaInsets
        let win = viewIfLoaded?.window
        let scene = win?.windowScene
        let rootV = win?.rootViewController?.view ?? (isViewLoaded ? view : nil)
        if let overrideSize, overrideSize.width > 1.0, overrideSize.height > 1.0 {
            return MarcoFormFactorPostureCoordinator.shared.snapshot(
                for: overrideSize,
                traitCollection: traits ?? traitCollection,
                safeAreaInsets: physicalInsets,
                windowScene: scene,
                window: win,
                rootView: rootV
            )
        }
        if let overrideWidth, overrideWidth > 1.0 {
            let h: CGFloat
            if view.bounds.height > 1.0 {
                h = view.bounds.height
            } else if let winH = win?.bounds.height, winH > 1.0 {
                h = winH
            } else {
                h = UIScreen.main.bounds.height
            }
            return MarcoFormFactorPostureCoordinator.shared.snapshot(
                for: CGSize(width: overrideWidth, height: h),
                traitCollection: traits ?? traitCollection,
                safeAreaInsets: physicalInsets,
                windowScene: scene,
                window: win,
                rootView: rootV
            )
        }
        return MarcoFormFactorPostureCoordinator.shared.snapshot(for: self)
    }

    // MARK: - V22 Hover Dual-Posture Split Stage (Tabletop 455pt Top Hero / Book Left Hero + Right Scroll List)

    private func applyDuoSplitStageLayoutIfNeeded(targetSize: CGSize?) {
        guard collectionView != nil else { return }
        let snapshot = currentHomePostureSnapshot(overrideSize: targetSize)
        let wantTabletop = snapshot.isDuoTabletop && snapshot.topCinemaPaneRect.height > 120.0 && snapshot.bottomDeckPaneRect.height > 120.0
        let wantBook = snapshot.isDuoBook && snapshot.leadingPaneRect.width > 120.0 && snapshot.trailingPaneRect.width > 120.0
        let wantSplit = (wantTabletop || wantBook) && hasActiveHero
        let splitModeFlipped = (wantSplit != isDuoSplitStageActive)
        isDuoSplitStageActive = wantSplit

        if wantSplit {
            duoSplitHeroHostView.isHidden = false
            let heroRect = wantTabletop ? snapshot.topCinemaPaneRect : snapshot.leadingPaneRect
            let listRect = wantTabletop ? snapshot.bottomDeckPaneRect : snapshot.trailingPaneRect
            let totalW = max(targetSize?.width ?? view.bounds.width, snapshot.bounds.width)
            let totalH = max(targetSize?.height ?? view.bounds.height, snapshot.bounds.height)

            duoSplitHeroTopConstraint?.constant = heroRect.minY
            duoSplitHeroLeadingConstraint?.constant = heroRect.minX
            duoSplitHeroWidthConstraint?.constant = heroRect.width
            duoSplitHeroHeightConstraint?.constant = heroRect.height

            collectionViewTopConstraint?.constant = listRect.minY
            collectionViewLeadingConstraint?.constant = listRect.minX
            collectionViewTrailingConstraint?.constant = -(max(0.0, totalW - listRect.maxX))
            collectionViewBottomConstraint?.constant = -(max(0.0, totalH - listRect.maxY))
            collectionView.clipsToBounds = true
            refreshDuoSplitHeroSlide()
        } else {
            duoSplitHeroHostView.isHidden = true
            collectionViewTopConstraint?.constant = 0.0
            collectionViewLeadingConstraint?.constant = 0.0
            collectionViewTrailingConstraint?.constant = 0.0
            collectionViewBottomConstraint?.constant = 0.0
            collectionView.clipsToBounds = false
        }

        if splitModeFlipped, dataSource != nil {
            applySnapshot()
        }
    }

    private func refreshDuoSplitHeroSlide() {
        guard isDuoSplitStageActive, !heroSlides.isEmpty else {
            duoSplitHeroPageControl.numberOfPages = 0
            duoSplitHeroPageControl.isHidden = true
            return
        }
        let safeIdx = min(max(activeHeroSlideIndex, 0), heroSlides.count - 1)
        activeHeroSlideIndex = safeIdx
        let video = heroSlides[safeIdx]
        let isPrivate = store.activeSite?.isEffectivelyPrivate ?? false
        let activeHeaders = store.activeSite?.headers ?? [:]
        let slideIsCurated = heroSlidesAreCuratedFallback || video.id.hasPrefix("curated:")
        let effectivePrivate = slideIsCurated ? false : isPrivate
        let userSeriesOverride: SeriesScrapeOverride?
        if !slideIsCurated, !effectivePrivate, let site = store.activeSite {
            userSeriesOverride = SeriesScrapeSheetViewController.loadSeriesOverride(
                storage: store.storage,
                site: site,
                video: video
            )
        } else {
            userSeriesOverride = nil
        }
        let seriesOverride: SeriesScrapeOverride? = effectivePrivate
            ? userSeriesOverride
            : HomeHeroSlideCell.mergeDoubanMetadataOverride(
                base: userSeriesOverride,
                doubanMeta: enrichedHeroDoubanMetaById[video.id]
            )
        let isFav = isHeroVideoFavorite(video, isCurated: slideIsCurated, isPrivate: effectivePrivate)
        let aspectSpec = currentHeroArtworkAspectSpec()
        duoSplitHeroSlideView.configure(
            video: video,
            override: seriesOverride,
            headers: slideIsCurated ? [:] : activeHeaders,
            tmdbApiKey: cachedTmdbApiKey,
            isPrivate: effectivePrivate,
            preferPortrait: aspectSpec.preferPortrait,
            trailingDockInset: 0.0,
            isFavorite: isFav,
            targetAspectRatio: aspectSpec.targetAspectRatio
        )
        duoSplitHeroSlideView.onDominantColorResolved = { [weak self] videoId, color in
            self?.handleHeroSlideDominantColor(videoId: videoId, color: color)
        }
        duoSplitHeroSlideView.refreshForPostureChange()
        duoSplitHeroPageControl.numberOfPages = heroSlides.count
        duoSplitHeroPageControl.currentPage = safeIdx
        duoSplitHeroPageControl.isHidden = heroSlides.count <= 1
    }

    @objc private func handleDuoSplitHeroTapped() {
        guard isDuoSplitStageActive, !heroSlides.isEmpty else { return }
        let idx = min(max(activeHeroSlideIndex, 0), heroSlides.count - 1)
        let video = heroSlides[idx]
        let slideIsCurated = heroSlidesAreCuratedFallback || video.id.hasPrefix("curated:")
        if slideIsCurated {
            openCuratedVideo(video, sourceView: duoSplitHeroSlideView)
        } else {
            openDetail(for: video, site: nil, sourceView: duoSplitHeroSlideView)
        }
    }

    @objc private func handleDuoSplitHeroSwipeLeft() {
        guard isDuoSplitStageActive, heroSlides.count > 1 else { return }
        lastManualHeroSwipeAt = CACurrentMediaTime()
        let nextIndex = (activeHeroSlideIndex + 1) % heroSlides.count
        handleActiveHeroSlideChanged(index: nextIndex)
        refreshDuoSplitHeroSlide()
    }

    @objc private func handleDuoSplitHeroSwipeRight() {
        guard isDuoSplitStageActive, heroSlides.count > 1 else { return }
        lastManualHeroSwipeAt = CACurrentMediaTime()
        let prevIndex = (activeHeroSlideIndex - 1 + heroSlides.count) % heroSlides.count
        handleActiveHeroSlideChanged(index: prevIndex)
        refreshDuoSplitHeroSlide()
    }

    // MARK: - Public Controls (Called by Coordinator & Dock Long-Press Menus)

    public func updateBrandTitleVisibility(
        sidebarVisibleBesideSecondary: Bool? = nil,
        targetSize: CGSize? = nil
    ) {
        _ = sidebarVisibleBesideSecondary
        let snapshot = currentHomePostureSnapshot(overrideSize: targetSize)
        let isRegular = traitCollection.horizontalSizeClass == .regular
        let effectiveW: CGFloat = {
            if let targetSize, targetSize.width > 1.0 {
                return targetSize.width
            }
            if view.bounds.width > 1.0 {
                return view.bounds.width
            }
            return snapshot.bounds.width
        }()
        let physicalInsets = physicalSafeAreaInsets
        let usesTopCapsuleShell = snapshot.isPad || snapshot.usesTopGlassCapsuleNav
        let statusBarClearance = resolvedPadStatusBarClearance()
        let currentSafeTop = view.safeAreaInsets.top
        let padHeaderLayout = DuoPostureLayoutMath.homeHeaderLayout(
            isPad: usesTopCapsuleShell,
            effectiveWidth: Double(effectiveW),
            statusBarClearance: Double(statusBarClearance)
        )

        let compactOuterPills = snapshot.isDuoOuter
        depotPill.isCompactOuterMode = compactOuterPills
        sitePill.isCompactOuterMode = compactOuterPills
        configPill.isCompactOuterMode = compactOuterPills

        if snapshot.isAnyDuoPosture {
            // V24 calibrated 6-Posture Row-1 alignment (`48.0pt` Wi-Fi/clock hardware grid axis):
            // - Folded Outer Portrait/Landscape (`isDuoOuter`): hide horizontal `[多仓][源管理][配置]` pills and route
            //   them into `MarcoVerticalSideDockView`; keep Logo optical midline aligned to `48.0/40.0pt` and clear
            //   of `topRowTrailingAvoidance` (`208/100pt`).
            // - Unfolded Inner Landscape, Inner Portrait, Book & Tabletop: align `[多仓][源管理][配置]` capsules
            //   strictly to `48.0pt` and apply official wordmark optical centerY compensation (`+2.5pt` compact /
            //   `+3.0pt` standard) to `leftHeaderDuoCenterYConstraint` so `MarcoMovie` optical midline matches
            //   system `10:07` / Wi-Fi / capsules within `< 0.5pt`.
            let header = snapshot.statusHeaderGeometry
            let hideHorizontalRightPills = snapshot.isDuoOuter

            brandHeaderView.isHidden = false
            brandHeaderView.compact = snapshot.isDuoOuter || snapshot.isDuoBook || (effectiveW > 0 && effectiveW < 480)
            brandHeaderView.showsWordmark = (effectiveW <= 0 || effectiveW >= 360)

            rightPillsContainer.isHidden = hideHorizontalRightPills
            rightPillsContainer.isUserInteractionEnabled = !hideHorizontalRightPills

            let targetCenterY = CGFloat(header.rowCenterY > 0.0 ? header.rowCenterY : DuoPostureLayoutMath.duoTopRowTargetCenterY(for: snapshot.metrics))
            let logoOpticalOffset = CGFloat(DuoPostureLayoutMath.duoBrandLogoOpticalCenterYOffset(
                isCompact: brandHeaderView.compact,
                usesOfficialWordmark: brandHeaderView.showsWordmark
            ))
            let targetLogoCenterY = targetCenterY + logoOpticalOffset
            let targetLeading = CGFloat(DuoPostureLayoutMath.duoTopRowLeadingAvoidance(
                for: snapshot.metrics,
                safeAreaLeft: Double(physicalInsets.left)
            ))
            let targetTrailing = CGFloat(DuoPostureLayoutMath.duoTopRowTrailingAvoidance(
                for: snapshot.metrics,
                boundsWidth: Double(effectiveW),
                safeAreaRight: Double(physicalInsets.right)
            ))

            leftHeaderTopConstraint?.isActive = false
            leftHeaderMinTopConstraint?.isActive = false
            rightPillsTopConstraint?.isActive = false
            rightPillsMinTopConstraint?.isActive = false
            leftHeaderLeadingConstraint?.isActive = false
            rightPillsTrailingConstraint?.isActive = false

            if let c = leftHeaderDuoCenterYConstraint {
                if abs(c.constant - targetLogoCenterY) > 0.25 { c.constant = targetLogoCenterY }
                c.isActive = true
            }
            if let c = rightPillsDuoCenterYConstraint {
                if abs(c.constant - targetCenterY) > 0.25 { c.constant = targetCenterY }
                c.isActive = true
            }
            if let c = leftHeaderDuoLeadingConstraint {
                if abs(c.constant - targetLeading) > 0.25 { c.constant = targetLeading }
                c.isActive = true
            }
            if let c = rightPillsDuoTrailingConstraint {
                if abs(c.constant - (-targetTrailing)) > 0.25 { c.constant = -targetTrailing }
                c.isActive = true
            }

            if hideHorizontalRightPills {
                headerMidGapConstraint?.isActive = false
                if let c = leftHeaderDuoTrailingAvoidConstraint {
                    if abs(c.constant - (-targetTrailing)) > 0.25 { c.constant = -targetTrailing }
                    c.isActive = true
                }
            } else {
                leftHeaderDuoTrailingAvoidConstraint?.isActive = false
                headerMidGapConstraint?.isActive = true
            }

            // Book mode splits top bar cleanly across left (`0..455pt`) and right (`495..867pt`) pages without crossing crease.
            if !hideHorizontalRightPills, snapshot.isDuoBook, snapshot.leadingPaneRect.width > 120.0, snapshot.trailingPaneRect.width > 120.0 {
                let leftMaxX = max(120.0, snapshot.leadingPaneRect.maxX - 16.0)
                let rightMinX = snapshot.trailingPaneRect.minX + 12.0
                if let c = duoBookLeftMaxXConstraint {
                    if abs(c.constant - leftMaxX) > 0.5 { c.constant = leftMaxX }
                    c.isActive = true
                }
                if let c = duoBookRightMinXConstraint {
                    if abs(c.constant - rightMinX) > 0.5 { c.constant = rightMinX }
                    c.isActive = true
                }
            } else {
                duoBookLeftMaxXConstraint?.isActive = false
                duoBookRightMinXConstraint?.isActive = false
            }

            let pillGap: CGFloat = snapshot.isDuoOuter ? 4.0 : 6.0
            let midGap: CGFloat = snapshot.isDuoOuter ? -6.0 : -10.0
            if headerMidGapConstraint?.constant != midGap {
                headerMidGapConstraint?.constant = midGap
            }
            if abs(rightPillsStack.spacing - pillGap) > 0.1 {
                rightPillsStack.spacing = pillGap
                rightPillsContainer.spacing = pillGap
            }
            brandHeaderView.refreshState()
            if snapshot.usesVerticalSideDock {
                marcoRootCoordinator?.refreshVerticalSideDockContext()
            }
            return
        }

        // Standard iPhone & iPadOS header placement (restores standard safeArea top/edge constraints)
        rightPillsContainer.isHidden = false
        rightPillsContainer.isUserInteractionEnabled = true
        leftHeaderDuoCenterYConstraint?.isActive = false
        rightPillsDuoCenterYConstraint?.isActive = false
        leftHeaderDuoLeadingConstraint?.isActive = false
        leftHeaderDuoTrailingAvoidConstraint?.isActive = false
        rightPillsDuoTrailingConstraint?.isActive = false
        duoBookLeftMaxXConstraint?.isActive = false
        duoBookRightMinXConstraint?.isActive = false
        headerMidGapConstraint?.isActive = true
        leftHeaderTopConstraint?.isActive = true
        leftHeaderMinTopConstraint?.isActive = true
        rightPillsTopConstraint?.isActive = true
        rightPillsMinTopConstraint?.isActive = true
        leftHeaderLeadingConstraint?.isActive = true
        rightPillsTrailingConstraint?.isActive = true

        brandHeaderView.isHidden = false
        let isPadPortraitNarrow = snapshot.posture == .padPortrait
        brandHeaderView.compact = (traitCollection.horizontalSizeClass == .compact
            || traitCollection.verticalSizeClass == .compact
            || isPadPortraitNarrow)
        brandHeaderView.showsWordmark = (effectiveW <= 0 || effectiveW >= 380)
        if usesTopCapsuleShell {
            let leftTargetTop: CGFloat
            let rightTargetTop: CGFloat
            if padHeaderLayout.isSingleRow {
                let dockTop = Double(statusBarClearance) + 8.0
                let dockHeight = Double(MarcoPadTopTabBarView.standardHeight)
                let logoHeight: Double = brandHeaderView.compact ? 36.0 : 40.0
                let pillHeight: Double = compactOuterPills ? 30.0 : 34.0
                leftTargetTop = CGFloat(DuoPostureLayoutMath.padHeaderAlignedTopOffset(
                    dockTop: dockTop,
                    dockHeight: dockHeight,
                    itemHeight: logoHeight
                ))
                rightTargetTop = CGFloat(DuoPostureLayoutMath.padHeaderAlignedTopOffset(
                    dockTop: dockTop,
                    dockHeight: dockHeight,
                    itemHeight: pillHeight
                ))
            } else {
                let baseRow2Top = CGFloat(padHeaderLayout.topFromPhysicalEdge)
                leftTargetTop = baseRow2Top
                let logoH: CGFloat = brandHeaderView.compact ? 36.0 : 40.0
                let pillH: CGFloat = compactOuterPills ? 30.0 : 34.0
                rightTargetTop = baseRow2Top + round((logoH - pillH) * 0.5)
            }
            let leftSafeConstant = leftTargetTop - currentSafeTop
            let rightSafeConstant = rightTargetTop - currentSafeTop
            if let minC = leftHeaderMinTopConstraint, abs(minC.constant - leftTargetTop) > 0.5 {
                minC.constant = leftTargetTop
            }
            if let c = leftHeaderTopConstraint, abs(c.constant - leftSafeConstant) > 0.5 {
                c.constant = leftSafeConstant
            }
            if let minC = rightPillsMinTopConstraint, abs(minC.constant - rightTargetTop) > 0.5 {
                minC.constant = rightTargetTop
            }
            if let c = rightPillsTopConstraint, abs(c.constant - rightSafeConstant) > 0.5 {
                c.constant = rightSafeConstant
            }
        } else {
            if let minC = leftHeaderMinTopConstraint, abs(minC.constant - 6.0) > 0.5 {
                minC.constant = 6.0
            }
            if let c = leftHeaderTopConstraint, abs(c.constant - (-2.0)) > 0.5 {
                c.constant = -2.0
            }
            if let minC = rightPillsMinTopConstraint, abs(minC.constant - 6.0) > 0.5 {
                minC.constant = 6.0
            }
            if let c = rightPillsTopConstraint, abs(c.constant - (-2.0)) > 0.5 {
                c.constant = -2.0
            }
        }
        brandHeaderView.refreshState()

        let leadingInset: CGFloat = isPadPortraitNarrow ? 14 : (isRegular ? 16 : 10)
        let pillGap: CGFloat = isPadPortraitNarrow ? 5 : (isRegular ? 6 : 4)
        let midGap: CGFloat = isPadPortraitNarrow ? -6 : (isRegular ? -10 : -6)
        if leftHeaderLeadingConstraint?.constant != leadingInset {
            leftHeaderLeadingConstraint?.constant = leadingInset
        }
        if rightPillsTrailingConstraint?.constant != -leadingInset {
            rightPillsTrailingConstraint?.constant = -leadingInset
        }
        if headerMidGapConstraint?.constant != midGap {
            headerMidGapConstraint?.constant = midGap
        }
        if abs(rightPillsStack.spacing - pillGap) > 0.1 {
            rightPillsStack.spacing = pillGap
            rightPillsContainer.spacing = pillGap
        }
    }

    // MARK: - MarcoVerticalDockContextActionHandler (V23 Folded Outer Cover Vertical Action Rail)

    public func verticalDockCustomTopActionItems(for snapshot: MarcoPostureSnapshot) -> [MarcoVerticalDockActionItem] {
        if snapshot.isDuoOuterCompact {
            // Outer Cover Portrait (standard 56pt vertical rail): 4 buttons (`多仓 / 源管理 / 配置 / 搜索`)
            return [
                MarcoVerticalDockActionItem(
                    id: "home.depot",
                    symbolName: "archivebox.fill",
                    accessibilityLabel: "多仓管理",
                    accessibilityIdentifier: "marco.home.vertical_dock.depot",
                    onTap: { [weak self] in
                        self?.presentMultiDepotPicker()
                    }
                ),
                MarcoVerticalDockActionItem(
                    id: "home.site",
                    symbolName: "rectangle.stack.badge.play",
                    accessibilityLabel: "源管理",
                    accessibilityIdentifier: "marco.home.vertical_dock.site",
                    onTap: { [weak self] in
                        self?.presentSitePicker()
                    }
                ),
                MarcoVerticalDockActionItem(
                    id: "home.config",
                    symbolName: "slider.horizontal.3",
                    accessibilityLabel: "配置中心",
                    accessibilityIdentifier: "marco.home.vertical_dock.config",
                    onTap: { [weak self] in
                        guard let self = self else { return }
                        ConfigCenterViewController.presentSheet(from: self, store: self.store)
                    }
                ),
                MarcoVerticalDockActionItem(
                    id: "home.search",
                    symbolName: "magnifyingglass",
                    accessibilityLabel: "搜索影片",
                    accessibilityIdentifier: "marco.home.vertical_dock.search",
                    onTap: { [weak self] in
                        if let onRequestSearch = self?.onRequestSearch {
                            onRequestSearch()
                        } else {
                            self?.marcoRootCoordinator?.openSearch(withQuery: nil)
                        }
                    }
                ),
            ]
        }

        if snapshot.isDuoOuterLandscape {
            // Outer Cover Landscape (compact 52pt vertical rail, total cluster <= 310pt):
            // 3 compact buttons (`源管理 / 搜索 / 更多 UIMenu`)
            let moreActions: [UIAction] = [
                UIAction(
                    title: "多仓管理",
                    image: MarcoSymbols.image("archivebox.fill", pointSize: 15, weight: .medium)
                ) { [weak self] _ in
                    self?.presentMultiDepotPicker()
                },
                UIAction(
                    title: "配置中心",
                    image: MarcoSymbols.image("slider.horizontal.3", pointSize: 15, weight: .medium)
                ) { [weak self] _ in
                    guard let self = self else { return }
                    ConfigCenterViewController.presentSheet(from: self, store: self.store)
                },
                UIAction(
                    title: "刷新首页",
                    image: MarcoSymbols.image("arrow.clockwise", pointSize: 15, weight: .medium)
                ) { [weak self] _ in
                    self?.refreshHomeContent()
                },
            ]
            return [
                MarcoVerticalDockActionItem(
                    id: "home.site",
                    symbolName: "rectangle.stack.badge.play",
                    accessibilityLabel: "源管理",
                    accessibilityIdentifier: "marco.home.vertical_dock.site",
                    onTap: { [weak self] in
                        self?.presentSitePicker()
                    }
                ),
                MarcoVerticalDockActionItem(
                    id: "home.search",
                    symbolName: "magnifyingglass",
                    accessibilityLabel: "搜索影片",
                    accessibilityIdentifier: "marco.home.vertical_dock.search",
                    onTap: { [weak self] in
                        if let onRequestSearch = self?.onRequestSearch {
                            onRequestSearch()
                        } else {
                            self?.marcoRootCoordinator?.openSearch(withQuery: nil)
                        }
                    }
                ),
                MarcoVerticalDockActionItem(
                    id: "home.more",
                    symbolName: "ellipsis",
                    accessibilityLabel: "更多首页操作",
                    accessibilityIdentifier: "marco.home.vertical_dock.more",
                    menu: UIMenu(title: "首页操作", children: moreActions)
                ),
            ]
        }

        return []
    }

    public func refreshHomeContent() {
        heroEnrichmentTask?.cancel()
        studioLogoPrewarmTask?.cancel()
        enrichedHeroVideoKeys.removeAll()
        enrichedHeroDoubanMetaById.removeAll()
        TmdbNetworkCoordinator.shared.resetCircuitBreakers()
        StylizedTitleLogoService.shared.resetTransientStateForSiteChangeOrRefresh()
        PosterImageLoader.shared.clearTransientFailureCachesForRefresh()
        CinemaDepthTitleView.clearAllDecodedLogoCaches()

        // Invalidate current Hero slides' cached ClearLogo & textless key-art entries so explicit
        // user pull-to-refresh genuinely pulls fresh official posters and transparent title logos.
        let aspectSpec = currentHeroArtworkAspectSpec()
        for slide in heroSlides {
            let slideIsCurated = heroSlidesAreCuratedFallback || slide.id.hasPrefix("curated:")
            let isPrivateSlide = slideIsCurated ? false : (store.activeSite?.isEffectivelyPrivate ?? false)
            guard !isPrivateSlide else { continue }
            StylizedTitleLogoService.shared.invalidateCachedLogo(for: slide, override: nil, isPrivate: false)
            let animeDecision = AnimeContextResolver.resolve(video: slide, override: nil)
            let cleanTitle = CanonicalTitleCleaner.clean(slide.title)
            let lookupTitle = cleanTitle.isEmpty ? slide.title : cleanTitle
            let lookupYear = CanonicalTitleCleaner.extractYear(from: slide.title, fallbackYear: slide.year)
            PosterImageLoader.shared.invalidateTextlessKeyArt(
                title: lookupTitle,
                year: lookupYear,
                preferPortrait: aspectSpec.preferPortrait,
                wantMotionComic: animeDecision.isMotionComic,
                isAnime: animeDecision.isAnime,
                targetAspectRatio: aspectSpec.targetAspectRatio
            )
        }
        heroDataVersion &+= 1
        forceRefreshVisibleHeroCells()

        hydrateCuratedDiscovery(forceRefresh: true)
        if (!selectedCategoryId.isEmpty && selectedCategoryId != "all") || !activeFilters.isEmpty {
            loadCategory(categoryId: selectedCategoryId, filters: activeFilters, page: 1)
        } else {
            loadInitialData()
        }
    }

    private func forceRefreshVisibleHeroCells() {
        if isDuoSplitStageActive {
            duoSplitHeroSlideView.forceReloadArtworkAndLogo()
        }
        guard let cv = collectionView else { return }
        for cell in cv.visibleCells {
            if let heroCell = cell as? HomeHeroSlideCell {
                heroCell.forceReloadArtworkAndLogo()
            }
        }
    }

    public func presentSitePicker() {
        SitePickerViewController.presentSheet(from: self, store: store) { [weak self] selectedSite in
            guard let self = self else { return }
            self.lastManuallySelectedSiteKey = selectedSite.key
            // Avoid double reload: `store.selectSite(site)` already posted `.marcoSiteDidChange` -> `handleSiteChanged()`.
            if self.lastLoadedSiteKey == selectedSite.key
                && (self.isHomeFetchInFlight || self.attemptedInitialLoadSiteKey == selectedSite.key)
            {
                return
            }
            self.selectedCategoryId = ""
            self.activeFilters.removeAll()
            self.catalogVideos = []
            self.loadInitialData(isManualSelection: true)
        }
    }

    public func presentMultiDepotPicker() {
        MultiDepotPickerViewController.presentManagementSheet(from: self, store: store) { [weak self] in
            self?.loadInitialData()
        }
    }

    public func scrollToTop(animated: Bool = true) {
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.contentInset.top), animated: animated)
    }

    /// QA verification accessors confirming centered Rex Hero on iPhone/unfolded Duo, left-aligned editorial
    /// Hero on folded Duo outer portrait (`.duoOuterCompact`), or Apple TV+ spatial Hero on iPad.
    public var isHeroCenteredForTesting: Bool {
        if isDuoSplitStageActive {
            return duoSplitHeroSlideView.isEditorialCentered
        }
        if let heroCell = collectionView?.visibleCells.compactMap({ $0 as? HomeHeroSlideCell }).first {
            return heroCell.isEditorialCentered || heroCell.isPadSpatialHeroActive || heroCell.isDuoOuterLeftAlignedHeroActive
        }
        return true
    }

    public var isDuoOuterLeftAlignedHeroActiveForTesting: Bool {
        if let heroCell = activeHeroSlideCellForTesting as? HomeHeroSlideCell {
            return heroCell.isDuoOuterLeftAlignedHeroActive
        }
        let posture = currentHomePostureSnapshot().posture
        return posture == .duoOuterCompact
            || posture == .duoInnerLandscape
            || posture == .duoOuterLandscape
    }

    public var currentHeroArtworkAspectSpecForTesting: HeroArtworkAspectSpec {
        currentHeroArtworkAspectSpec()
    }

    public var isPadSpatialHeroActiveForTesting: Bool {
        if let heroCell = activeHeroSlideCellForTesting as? HomeHeroSlideCell {
            return heroCell.isPadSpatialHeroActive
        }
        let posture = currentHomePostureSnapshot().posture
        return posture == .padLandscape || posture == .padPortrait
    }

    public var padHeroPlayButtonForTesting: UIButton? {
        (activeHeroSlideCellForTesting as? HomeHeroSlideCell)?.mountedPadHeroPlayButton
    }

    public var padHeroFavoriteButtonForTesting: UIButton? {
        (activeHeroSlideCellForTesting as? HomeHeroSlideCell)?.mountedPadHeroFavoriteButton
    }

    public var activeHeroSlideCellForTesting: UICollectionViewCell? {
        if isDuoSplitStageActive {
            return duoSplitHeroSlideView
        }
        guard let cv = collectionView else { return nil }
        if let sections = dataSource?.snapshot().sectionIdentifiers,
           let heroSec = sections.firstIndex(of: .hero)
        {
            let targetIP = IndexPath(item: activeHeroSlideIndex, section: heroSec)
            if let cell = cv.cellForItem(at: targetIP) {
                return cell
            }
        }
        return cv.visibleCells.compactMap { $0 as? HomeHeroSlideCell }.first
    }

    public var isDuoTabletopSplitActiveForTesting: Bool {
        isDuoSplitStageActive && currentHomePostureSnapshot().isDuoTabletop
    }

    public var isDuoBookSplitActiveForTesting: Bool {
        isDuoSplitStageActive && currentHomePostureSnapshot().isDuoBook
    }

    public var duoSplitHeroFrameForTesting: CGRect {
        duoSplitHeroHostView.frame
    }

    public var mainCollectionViewFrameForTesting: CGRect {
        collectionView?.frame ?? .zero
    }

    public var leftHeaderStackFrameForTesting: CGRect {
        leftHeaderStack.convert(leftHeaderStack.bounds, to: view)
    }

    public var rightPillsContainerFrameForTesting: CGRect {
        guard !rightPillsContainer.isHidden else { return .zero }
        return rightPillsContainer.convert(rightPillsContainer.bounds, to: view)
    }

    public var isHeroUsingWidescreenCompositeForTesting: Bool {
        (activeHeroSlideCellForTesting as? HomeHeroSlideCell)?.isUsingWidescreenCompositeForTesting ?? false
    }

    public var heroSectionUsesGroupPagingForTesting: Bool {
        lastBuiltHeroScrollingBehavior == .groupPaging
    }

    public var currentHomePostureForTesting: MarcoDevicePosture {
        currentHomePostureSnapshot().posture
    }

    public var heroHasBottomDissolveLayerForTesting: Bool { false }

    public var hasHeaderBlurBarForTesting: Bool { false }

    public var topRightPillTitlesForTesting: [String] {
        [depotPill.currentTitle, sitePill.currentTitle, configPill.currentTitle]
    }

    public var topRightPillViewsForTesting: [UIView] {
        [depotPill, sitePill, configPill]
    }

    public var heroHeightForTesting: CGFloat {
        heroHeightForCurrentTraits
    }

    public var heroHasDetailButtonForTesting: Bool { false }

    public var heroPlayButtonTitleForTesting: String? { nil }

    // MARK: - V8 Header Shield, Z-Order & Pull-to-Refresh Testing Hooks

    public var topHeaderScrimViewForTesting: UIView {
        topHeaderBlurShieldView
    }

    public var topHeaderBlurShieldAlphaForTesting: CGFloat {
        topHeaderBlurShieldView.alpha
    }

    public var headerLayerZPositionsForTesting: [String: CGFloat] {
        [
            "ambientGlow": ambientGlowView.layer.zPosition,
            "collectionView": collectionView?.layer.zPosition ?? 0,
            "topHeaderBlurShield": topHeaderBlurShieldView.layer.zPosition,
            "topEdgeFeather": topEdgeFeatherView.layer.zPosition,
            "pullRefreshPill": pullRefreshPill.layer.zPosition,
            "floatingHeaderBar": floatingHeaderBar.layer.zPosition,
        ]
    }

    public var leftHeaderTopOffsetFromSafeAreaForTesting: CGFloat {
        if view.bounds.height > 1, view.safeAreaInsets.top >= 8, leftHeaderStack.frame.height > 1 {
            return leftHeaderStack.frame.minY - view.safeAreaInsets.top
        }
        return leftHeaderTopConstraint?.constant ?? 0
    }

    public var isPullRefreshVisibleForTesting: Bool {
        isRefreshing || pullRefreshPill.alpha > 0.05
    }

    public func triggerPullRefreshForTesting() {
        triggerPullRefresh()
    }

    public func simulateScrollOffsetForTesting(_ effectiveOffsetY: CGFloat) {
        guard collectionView != nil else { return }
        view.layoutIfNeeded()
        let targetY = effectiveOffsetY - collectionView.contentInset.top
        collectionView.contentOffset = CGPoint(x: collectionView.contentOffset.x, y: targetY)
        scrollViewDidScroll(collectionView)
    }

    public func simulateHeroParallaxForTesting(
        horizontalRel: CGFloat,
        verticalOffset: CGFloat
    ) -> (plane0Transform: CATransform3D, plane1Transform: CATransform3D, plane2Transform: CATransform3D, shadowRadius: CGFloat)? {
        guard let cv = collectionView else { return nil }
        view.layoutIfNeeded()
        cv.layoutIfNeeded()
        guard let heroCell = cv.visibleCells.compactMap({ $0 as? HomeHeroSlideCell }).first else {
            return nil
        }
        let width = max(cv.bounds.width, view.bounds.width, 390.0)
        currentVerticalScrollOffset = verticalOffset
        heroCell.applyThreePlaneParallax(
            horizontalRelativeOffset: horizontalRel,
            containerWidth: width,
            verticalScrollOffset: verticalOffset,
            tilt: currentHeroTiltOffset
        )
        return (
            plane0Transform: heroCell.currentPlane0Transform,
            plane1Transform: heroCell.currentPlane1Transform,
            plane2Transform: heroCell.currentPlane2Transform,
            shadowRadius: heroCell.currentTitleShadowRadius
        )
    }

    internal var collectionViewForTesting: UICollectionView { collectionView }

    internal func injectCuratedModulesForTesting(_ updated: [String: [CmsVideo]]) {
        for (moduleId, videos) in updated where !videos.isEmpty {
            curatedItemsByModule[moduleId] = videos
        }
        applySnapshot()
    }

    internal func curatedSectionCountForTesting() -> Int {
        guard dataSource != nil else { return 0 }
        let curatedSections: Set<SectionKind> = [
            .curatedWidescreenRadar,
            .curatedEditorialPicks,
            .curatedHotStream,
            .curatedMoodCapsules,
            .curatedStudioGalleries,
            .curatedPosterMosaics,
        ]
        return dataSource.snapshot().sectionIdentifiers.filter { curatedSections.contains($0) }.count
    }

    internal func curatedCardFingerprintsForTesting() -> [String: Int] {
        guard dataSource != nil else { return [:] }
        var out: [String: Int] = [:]
        for item in dataSource.snapshot().itemIdentifiers {
            switch item {
            case .editorialCard(let spec),
                 .moodCapsule(let spec),
                 .studioCard(let spec),
                 .mosaicCard(let spec):
                out[spec.id] = spec.contentFingerprint
            default:
                break
            }
        }
        return out
    }

    // MARK: - Hierarchy Setup

    private func setupHierarchy() {
        // Layer 0 (z = -10): Full-bleed continuous Rex Ambient Glow behind ScrollView
        ambientGlowView.translatesAutoresizingMaskIntoConstraints = false
        ambientGlowView.layer.zPosition = -10
        view.addSubview(ambientGlowView)

        // Layer 1 (z = 0): Full-bleed CollectionView starting at y = 0
        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.showsVerticalScrollIndicator = false
        collectionView.automaticallyAdjustsScrollIndicatorInsets = false
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.layer.zPosition = 0

        collectionView.register(HomeHeroSlideCell.self, forCellWithReuseIdentifier: HomeHeroSlideCell.reuseIdentifier)
        collectionView.register(
            HomeHeroPageIndicatorFooterView.self,
            forSupplementaryViewOfKind: HomeHeroPageIndicatorFooterView.elementKind,
            withReuseIdentifier: HomeHeroPageIndicatorFooterView.reuseIdentifier
        )
        collectionView.register(HomeEmptySourceCardCell.self, forCellWithReuseIdentifier: HomeEmptySourceCardCell.reuseIdentifier)
        collectionView.register(HomeMountedLibraryPillCell.self, forCellWithReuseIdentifier: HomeMountedLibraryPillCell.reuseIdentifier)
        collectionView.register(HomeBentoFeatureCell.self, forCellWithReuseIdentifier: HomeBentoFeatureCell.reuseIdentifier)
        collectionView.register(LandscapeCardCell.self, forCellWithReuseIdentifier: LandscapeCardCell.reuseIdentifier)
        collectionView.register(PosterCardCell.self, forCellWithReuseIdentifier: PosterCardCell.reuseIdentifier)
        collectionView.register(CuratedEditorialCardCell.self, forCellWithReuseIdentifier: CuratedEditorialCardCell.reuseIdentifier)
        collectionView.register(CuratedMoodCapsuleCell.self, forCellWithReuseIdentifier: CuratedMoodCapsuleCell.reuseIdentifier)
        collectionView.register(CuratedMosaicCardCell.self, forCellWithReuseIdentifier: CuratedMosaicCardCell.reuseIdentifier)
        collectionView.register(HomeCategoryPillCell.self, forCellWithReuseIdentifier: HomeCategoryPillCell.reuseIdentifier)
        collectionView.register(HomeCatalogSkeletonCell.self, forCellWithReuseIdentifier: HomeCatalogSkeletonCell.reuseIdentifier)
        collectionView.register(HomeCatalogStatusCardCell.self, forCellWithReuseIdentifier: HomeCatalogStatusCardCell.reuseIdentifier)
        collectionView.register(
            ShelfHeaderReusableView.self,
            forSupplementaryViewOfKind: ShelfHeaderReusableView.elementKind,
            withReuseIdentifier: ShelfHeaderReusableView.reuseIdentifier
        )
        view.addSubview(collectionView)

        // Layer 1b (z = 10): V22 Hover Dual-Posture Split Hero Host (Tabletop 455pt top showcase / Book 0..455pt left Hero)
        duoSplitHeroHostView.translatesAutoresizingMaskIntoConstraints = false
        duoSplitHeroHostView.backgroundColor = .clear
        duoSplitHeroHostView.clipsToBounds = true
        duoSplitHeroHostView.isHidden = true
        duoSplitHeroHostView.layer.zPosition = 10
        duoSplitHeroHostView.accessibilityIdentifier = "marco.home.duo_split_hero_host"
        view.addSubview(duoSplitHeroHostView)

        duoSplitHeroSlideView.translatesAutoresizingMaskIntoConstraints = false
        duoSplitHeroHostView.addSubview(duoSplitHeroSlideView)

        duoSplitHeroPageControl.translatesAutoresizingMaskIntoConstraints = false
        duoSplitHeroPageControl.hidesForSinglePage = true
        duoSplitHeroPageControl.isUserInteractionEnabled = false
        duoSplitHeroPageControl.currentPageIndicatorTintColor = .white
        duoSplitHeroPageControl.pageIndicatorTintColor = UIColor.white.withAlphaComponent(0.36)
        duoSplitHeroHostView.addSubview(duoSplitHeroPageControl)

        let splitTap = UITapGestureRecognizer(target: self, action: #selector(handleDuoSplitHeroTapped))
        duoSplitHeroHostView.addGestureRecognizer(splitTap)
        let splitSwipeLeft = UISwipeGestureRecognizer(target: self, action: #selector(handleDuoSplitHeroSwipeLeft))
        splitSwipeLeft.direction = .left
        duoSplitHeroHostView.addGestureRecognizer(splitSwipeLeft)
        let splitSwipeRight = UISwipeGestureRecognizer(target: self, action: #selector(handleDuoSplitHeroSwipeRight))
        splitSwipeRight.direction = .right
        duoSplitHeroHostView.addGestureRecognizer(splitSwipeRight)

        let splitTop = duoSplitHeroHostView.topAnchor.constraint(equalTo: view.topAnchor)
        let splitLead = duoSplitHeroHostView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let splitWidth = duoSplitHeroHostView.widthAnchor.constraint(equalToConstant: 455.0)
        let splitHeight = duoSplitHeroHostView.heightAnchor.constraint(equalToConstant: 455.0)
        duoSplitHeroTopConstraint = splitTop
        duoSplitHeroLeadingConstraint = splitLead
        duoSplitHeroWidthConstraint = splitWidth
        duoSplitHeroHeightConstraint = splitHeight

        // Layer 2 (z = 150): Progressive borderless frosted scrim shield (alpha 0 at Hero rest -> 1.0 on scroll; soft vertical feather mask)
        topHeaderBlurShieldView.translatesAutoresizingMaskIntoConstraints = false
        topHeaderBlurShieldView.isUserInteractionEnabled = false
        topHeaderBlurShieldView.alpha = 0.0
        topHeaderBlurShieldView.layer.zPosition = 150
        topHeaderScrimGradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topHeaderScrimGradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topHeaderScrimGradientLayer.locations = [0.0, 0.52, 0.84, 1.0]
        topHeaderBlurShieldView.contentView.layer.addSublayer(topHeaderScrimGradientLayer)
        updateTopHeaderScrimColors()
        topHeaderBlurMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topHeaderBlurMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topHeaderBlurMaskLayer.locations = [0.0, 0.62, 0.86, 1.0]
        topHeaderBlurMaskLayer.colors = [
            UIColor.white.withAlphaComponent(1.0).cgColor,
            UIColor.white.withAlphaComponent(0.94).cgColor,
            UIColor.white.withAlphaComponent(0.38).cgColor,
            UIColor.white.withAlphaComponent(0.0).cgColor,
        ]
        topHeaderBlurShieldView.layer.mask = topHeaderBlurMaskLayer
        view.addSubview(topHeaderBlurShieldView)

        // Layer 3 (z = 160): Borderless 4-stop top-edge readability feather gradient
        topEdgeFeatherView.translatesAutoresizingMaskIntoConstraints = false
        topEdgeFeatherView.backgroundColor = .clear
        topEdgeFeatherView.isUserInteractionEnabled = false
        topEdgeFeatherView.alpha = 1.0
        topEdgeFeatherView.layer.zPosition = 160
        topEdgeFeatherLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topEdgeFeatherLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topEdgeFeatherLayer.locations = [0.0, 0.36, 0.70, 1.0]
        topEdgeFeatherView.layer.addSublayer(topEdgeFeatherLayer)
        view.addSubview(topEdgeFeatherView)
        updateTopEdgeFeatherColors(fadeProgress: 0.0, force: true)

        // Layer 4 (z = 190): Floating Pull-to-Refresh Capsule Indicator
        pullRefreshPill.translatesAutoresizingMaskIntoConstraints = false
        pullRefreshPill.alpha = 0
        pullRefreshPill.isUserInteractionEnabled = false
        pullRefreshPill.layer.zPosition = 190
        view.addSubview(pullRefreshPill)

        pullRefreshSpinner.translatesAutoresizingMaskIntoConstraints = false
        pullRefreshSpinner.hidesWhenStopped = false
        pullRefreshLabel.translatesAutoresizingMaskIntoConstraints = false
        pullRefreshLabel.text = "下拉刷新"
        pullRefreshLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        pullRefreshLabel.textColor = MarcoColors.primaryText

        let refreshStack = UIStackView(arrangedSubviews: [pullRefreshSpinner, pullRefreshLabel])
        refreshStack.translatesAutoresizingMaskIntoConstraints = false
        refreshStack.axis = .horizontal
        refreshStack.spacing = 6
        refreshStack.alignment = .center
        pullRefreshPill.contentView.addSubview(refreshStack)

        // Layer 5 (z = 200): Floating Inline Top Header overlaid at top safe area (NO UINavigationBar!)
        floatingHeaderBar.translatesAutoresizingMaskIntoConstraints = false
        floatingHeaderBar.backgroundColor = .clear
        floatingHeaderBar.layer.zPosition = 200
        view.addSubview(floatingHeaderBar)

        leftHeaderStack.translatesAutoresizingMaskIntoConstraints = false
        leftHeaderStack.axis = .horizontal
        leftHeaderStack.spacing = 8
        leftHeaderStack.alignment = .center
        floatingHeaderBar.addSubview(leftHeaderStack)

        brandHeaderView.translatesAutoresizingMaskIntoConstraints = false
        brandHeaderView.presenter = self
        brandHeaderView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        brandHeaderView.onExitPrivacyTapped = { [weak self] in
            self?.loadInitialData()
        }

        leftHeaderStack.addArrangedSubview(brandHeaderView)

        rightPillsContainer.translatesAutoresizingMaskIntoConstraints = false
        floatingHeaderBar.addSubview(rightPillsContainer)

        rightPillsStack.translatesAutoresizingMaskIntoConstraints = false
        rightPillsStack.axis = .horizontal
        rightPillsStack.spacing = 4
        rightPillsStack.alignment = .center
        rightPillsContainer.contentView.addSubview(rightPillsStack)

        depotPill.translatesAutoresizingMaskIntoConstraints = false
        depotPill.accessibilityIdentifier = "marco.home.pill.depot"
        depotPill.setContentHuggingPriority(.required, for: .horizontal)
        depotPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        depotPill.setLabelCompressionResistance(.required)
        depotPill.onTap = { [weak self] in self?.presentMultiDepotPicker() }
        depotPill.menuProvider = { [weak self] in self?.makeQuickDepotMenu() }

        sitePill.translatesAutoresizingMaskIntoConstraints = false
        sitePill.accessibilityIdentifier = "marco.home.pill.site"
        sitePill.setContentHuggingPriority(.required, for: .horizontal)
        sitePill.setContentCompressionResistancePriority(.required, for: .horizontal)
        sitePill.setLabelCompressionResistance(.required)
        sitePill.onTap = { [weak self] in self?.presentSitePicker() }
        sitePill.menuProvider = { [weak self] in self?.makeQuickSiteMenu() }

        configPill.translatesAutoresizingMaskIntoConstraints = false
        configPill.accessibilityIdentifier = "marco.home.pill.config"
        configPill.setContentHuggingPriority(.required, for: .horizontal)
        configPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        configPill.setLabelCompressionResistance(.required)
        configPill.onTap = { [weak self] in
            guard let self = self else { return }
            ConfigCenterViewController.presentSheet(from: self, store: self.store)
        }
        configPill.menuProvider = { [weak self] in self?.makeConfigCenterMenu() }

        rightPillsStack.addArrangedSubview(depotPill)
        rightPillsStack.addArrangedSubview(sitePill)
        rightPillsStack.addArrangedSubview(configPill)

        let isPadIdiom = UIDevice.current.userInterfaceIdiom == .pad
        let initialClearance = resolvedPadStatusBarClearance()
        let initialMinTop: CGFloat = isPadIdiom ? (initialClearance + 10.0) : 6.0
        let topSafeConstant: CGFloat = isPadIdiom ? 10.0 : -2.0
        let leftTop = leftHeaderStack.topAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.topAnchor,
            constant: topSafeConstant
        )
        leftTop.priority = .defaultHigh
        let leftMinTop = leftHeaderStack.topAnchor.constraint(
            greaterThanOrEqualTo: view.topAnchor,
            constant: initialMinTop
        )
        leftMinTop.priority = .required
        let leftLeading = leftHeaderStack.leadingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.leadingAnchor,
            constant: 10
        )
        let rightTop = rightPillsContainer.topAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.topAnchor,
            constant: topSafeConstant
        )
        rightTop.priority = .defaultHigh
        let rightMinTop = rightPillsContainer.topAnchor.constraint(
            greaterThanOrEqualTo: view.topAnchor,
            constant: initialMinTop
        )
        rightMinTop.priority = .required
        let rightTrailing = rightPillsContainer.trailingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.trailingAnchor,
            constant: -10
        )
        let midGap = leftHeaderStack.trailingAnchor.constraint(
            lessThanOrEqualTo: rightPillsContainer.leadingAnchor,
            constant: -6
        )

        // V24 iPhone Duo Row-1 exact centerY + physical edge constraints (calibrated 48.0pt Wi-Fi/clock axis)
        let duoLeftCenterY = leftHeaderStack.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        duoLeftCenterY.isActive = false
        let duoRightCenterY = rightPillsContainer.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        duoRightCenterY.isActive = false
        let duoLeftLeading = leftHeaderStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        duoLeftLeading.isActive = false
        let duoLeftTrailingAvoid = leftHeaderStack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -208.0)
        duoLeftTrailingAvoid.isActive = false
        let duoRightTrailing = rightPillsContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -156.0)
        duoRightTrailing.isActive = false
        let bookLeftMaxX = leftHeaderStack.trailingAnchor.constraint(lessThanOrEqualTo: view.leadingAnchor, constant: 439.0)
        bookLeftMaxX.isActive = false
        let bookRightMinX = rightPillsContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 507.0)
        bookRightMinX.isActive = false

        leftHeaderTopConstraint = leftTop
        leftHeaderMinTopConstraint = leftMinTop
        leftHeaderLeadingConstraint = leftLeading
        rightPillsTopConstraint = rightTop
        rightPillsMinTopConstraint = rightMinTop
        rightPillsTrailingConstraint = rightTrailing
        headerMidGapConstraint = midGap
        leftHeaderDuoCenterYConstraint = duoLeftCenterY
        rightPillsDuoCenterYConstraint = duoRightCenterY
        leftHeaderDuoLeadingConstraint = duoLeftLeading
        leftHeaderDuoTrailingAvoidConstraint = duoLeftTrailingAvoid
        rightPillsDuoTrailingConstraint = duoRightTrailing
        duoBookLeftMaxXConstraint = bookLeftMaxX
        duoBookRightMinXConstraint = bookRightMinX

        let cvTop = collectionView.topAnchor.constraint(equalTo: view.topAnchor)
        let cvLead = collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let cvTrail = collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        let cvBottom = collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        collectionViewTopConstraint = cvTop
        collectionViewLeadingConstraint = cvLead
        collectionViewTrailingConstraint = cvTrail
        collectionViewBottomConstraint = cvBottom

        let headerBottomHug = floatingHeaderBar.bottomAnchor.constraint(
            equalTo: rightPillsContainer.bottomAnchor,
            constant: 4
        )
        headerBottomHug.priority = .defaultLow

        NSLayoutConstraint.activate([
            ambientGlowView.topAnchor.constraint(equalTo: view.topAnchor),
            ambientGlowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ambientGlowView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ambientGlowView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            cvTop,
            cvLead,
            cvTrail,
            cvBottom,

            splitTop,
            splitLead,
            splitWidth,
            splitHeight,

            duoSplitHeroSlideView.topAnchor.constraint(equalTo: duoSplitHeroHostView.topAnchor),
            duoSplitHeroSlideView.leadingAnchor.constraint(equalTo: duoSplitHeroHostView.leadingAnchor),
            duoSplitHeroSlideView.trailingAnchor.constraint(equalTo: duoSplitHeroHostView.trailingAnchor),
            duoSplitHeroSlideView.bottomAnchor.constraint(equalTo: duoSplitHeroHostView.bottomAnchor),

            duoSplitHeroPageControl.centerXAnchor.constraint(equalTo: duoSplitHeroHostView.centerXAnchor),
            duoSplitHeroPageControl.bottomAnchor.constraint(equalTo: duoSplitHeroHostView.bottomAnchor, constant: -6),

            topHeaderBlurShieldView.topAnchor.constraint(equalTo: view.topAnchor),
            topHeaderBlurShieldView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topHeaderBlurShieldView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topHeaderBlurShieldView.bottomAnchor.constraint(equalTo: floatingHeaderBar.bottomAnchor, constant: 32),

            topEdgeFeatherView.topAnchor.constraint(equalTo: view.topAnchor),
            topEdgeFeatherView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topEdgeFeatherView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topEdgeFeatherView.bottomAnchor.constraint(equalTo: floatingHeaderBar.bottomAnchor, constant: 42),

            floatingHeaderBar.topAnchor.constraint(equalTo: view.topAnchor),
            floatingHeaderBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            floatingHeaderBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),

            leftTop,
            leftMinTop,
            leftLeading,
            floatingHeaderBar.bottomAnchor.constraint(greaterThanOrEqualTo: leftHeaderStack.bottomAnchor, constant: 4),
            floatingHeaderBar.bottomAnchor.constraint(greaterThanOrEqualTo: rightPillsContainer.bottomAnchor, constant: 4),
            headerBottomHug,
            midGap,

            rightTop,
            rightMinTop,
            rightTrailing,

            rightPillsStack.topAnchor.constraint(equalTo: rightPillsContainer.contentView.topAnchor),
            rightPillsStack.leadingAnchor.constraint(equalTo: rightPillsContainer.contentView.leadingAnchor),
            rightPillsStack.trailingAnchor.constraint(equalTo: rightPillsContainer.contentView.trailingAnchor),
            rightPillsStack.bottomAnchor.constraint(equalTo: rightPillsContainer.contentView.bottomAnchor),

            pullRefreshPill.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            pullRefreshPill.topAnchor.constraint(equalTo: floatingHeaderBar.bottomAnchor, constant: 8),

            refreshStack.topAnchor.constraint(equalTo: pullRefreshPill.contentView.topAnchor, constant: 6),
            refreshStack.bottomAnchor.constraint(equalTo: pullRefreshPill.contentView.bottomAnchor, constant: -6),
            refreshStack.leadingAnchor.constraint(equalTo: pullRefreshPill.contentView.leadingAnchor, constant: 12),
            refreshStack.trailingAnchor.constraint(equalTo: pullRefreshPill.contentView.trailingAnchor, constant: -14),
        ])

        updateFloatingHeaderControls()
    }

    private func updateTopHeaderScrimColors() {
        let isDark = traitCollection.userInterfaceStyle != .light
        let canvas = MarcoColors.canvasBackground.resolvedColor(with: traitCollection)
        let base = isDark ? UIColor.black : canvas
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topHeaderScrimGradientLayer.colors = [
            base.withAlphaComponent(isDark ? 0.90 : 0.94).cgColor,
            base.withAlphaComponent(isDark ? 0.68 : 0.78).cgColor,
            base.withAlphaComponent(isDark ? 0.30 : 0.36).cgColor,
            base.withAlphaComponent(0.0).cgColor,
        ]
        CATransaction.commit()
    }

    private func updateTopEdgeFeatherColors(fadeProgress: CGFloat, force: Bool = false) {
        let t = min(max(fadeProgress, 0.0), 1.0)
        if !force && abs(t - lastAppliedTopFeatherProgress) < 0.004 {
            return
        }
        lastAppliedTopFeatherProgress = t
        let canvas = MarcoColors.canvasBackground.resolvedColor(with: traitCollection)
        let stop0 = AmbientGlowView.interpolateColor(
            from: UIColor.black.withAlphaComponent(0.76),
            to: canvas.withAlphaComponent(0.94),
            progress: t
        )
        let stop1 = AmbientGlowView.interpolateColor(
            from: UIColor.black.withAlphaComponent(0.52),
            to: canvas.withAlphaComponent(0.70),
            progress: t
        )
        let stop2 = AmbientGlowView.interpolateColor(
            from: UIColor.black.withAlphaComponent(0.24),
            to: canvas.withAlphaComponent(0.32),
            progress: t
        )
        let stop3 = AmbientGlowView.interpolateColor(
            from: UIColor.black.withAlphaComponent(0.0),
            to: canvas.withAlphaComponent(0.0),
            progress: t
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topEdgeFeatherLayer.colors = [stop0.cgColor, stop1.cgColor, stop2.cgColor, stop3.cgColor]
        CATransaction.commit()
    }

    private func updateCollectionInsets(targetSize: CGSize? = nil) {
        guard collectionView != nil else { return }
        let snapshot = currentHomePostureSnapshot(overrideSize: targetSize)
        let isCompact = snapshot.usesBottomFloatingDock
        let usesTopCapsuleShell = snapshot.isPad || snapshot.usesTopGlassCapsuleNav
        let topInset: CGFloat
        if isDuoSplitStageActive {
            if snapshot.isDuoBook {
                // Right pane starts at y=0 beneath right-page Row-1 pills (centerY = 38pt, bottom ~56pt).
                topInset = 68.0
            } else {
                // Tabletop lower pane starts directly below 40pt horizontal crease (y = 495pt).
                topInset = 10.0
            }
        } else if hasActiveHero {
            topInset = 0
        } else if usesTopCapsuleShell {
            let clearance = resolvedPadStatusBarClearance()
            let effectiveW: CGFloat = {
                if let targetSize, targetSize.width > 1.0 {
                    return targetSize.width
                }
                if view.bounds.width > 1.0 {
                    return view.bounds.width
                }
                return snapshot.bounds.width
            }()
            let headerLayout = DuoPostureLayoutMath.homeHeaderLayout(
                isPad: true,
                effectiveWidth: Double(effectiveW),
                statusBarClearance: Double(clearance)
            )
            // Clears both single-row (landscape) and two-row (portrait / narrow split) iPad headers without overlap.
            topInset = CGFloat(headerLayout.topFromPhysicalEdge) + (headerLayout.isSingleRow ? 50.0 : 52.0)
        } else if snapshot.isAnyDuoPosture {
            topInset = max(snapshot.topRowCenterY + 26.0, 62.0)
        } else {
            topInset = max(view.safeAreaInsets.top, 20.0) + 58.0
        }
        let bottomInset: CGFloat = isCompact
            ? (112 + view.safeAreaInsets.bottom)
            : (36 + view.safeAreaInsets.bottom)
        let oldTop = collectionView.contentInset.top
        let contentInsetsChanged = abs(oldTop - topInset) > 0.5
            || abs(collectionView.contentInset.bottom - bottomInset) > 0.5
        if contentInsetsChanged {
            let wasAtTop = collectionView.contentOffset.y <= -oldTop + 4
            collectionView.contentInset = UIEdgeInsets(top: topInset, left: 0, bottom: bottomInset, right: 0)
            if wasAtTop {
                collectionView.contentOffset = CGPoint(x: 0, y: -topInset)
            }
        }
    }

    /// Immersive full-bleed Hero height per posture (Tabletop `455pt` upper pane, Book full left pane, iPad, Duo, iPhone).
    private var heroHeightForCurrentTraits: CGFloat {
        let size = view.bounds.height > 0 ? view.bounds.size : UIScreen.main.bounds.size
        return heroHeight(forViewportSize: size)
    }

    private func heroHeight(forViewportSize size: CGSize) -> CGFloat {
        let h = size.height > 0 ? size.height : UIScreen.main.bounds.height
        let w = size.width > 0 ? size.width : UIScreen.main.bounds.width
        let effectiveSize = CGSize(width: w, height: h)
        let snapshot = currentHomePostureSnapshot(overrideSize: effectiveSize)
        if snapshot.isDuoTabletop, snapshot.topCinemaPaneRect.height > 120.0 {
            return snapshot.topCinemaPaneRect.height
        }
        if snapshot.isDuoBook {
            return h
        }
        if snapshot.isDuoOuterLandscape {
            return min(max(floor(h * 0.78), 280), 380)
        }
        if snapshot.posture == .duoOuterCompact {
            return floor(h * 0.89)
        }
        if snapshot.isDuoInnerLandscape {
            return round(h * 0.86)
        }
        if snapshot.isDuoInnerPortrait {
            return min(max(round(h * 0.72), 540.0), 700.0)
        }
        if traitCollection.verticalSizeClass == .compact {
            return min(max(floor(h * 0.80), 290), 360)
        }
        if snapshot.posture == .padPortrait {
            return min(max(round(w / 1.62), 440.0), min(round(h * 0.48), 540.0))
        }
        if snapshot.posture == .padLandscape {
            return min(max(round(w / 1.82), round(h * 0.72)), round(h * 0.78))
        }
        if traitCollection.horizontalSizeClass == .regular {
            return round(h * 0.70)
        }
        let target = floor(h * 0.76)
        return h >= 820 ? min(max(target, 630), 710) : target
    }

    private var cinemaBackdropFadeSpan: CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad ? 340.0 : 280.0
    }

    private var hasActiveHero: Bool {
        let prefs = store.storage.preferences()
        return prefs.showHeroBanner && !heroSlides.isEmpty
    }

    /// Computes the true rendered Hero artwork stage aspect spec (`stageW / stageH`) and aspect bucket
    /// (`P` / `S` / `L`) for the current posture/viewport, eliminating posture-to-aspect mismatches across
    /// Tabletop (`~1.47`), iPad portrait Home (`~1.46`), Book Home (`~0.67`), Duo inner/outer portrait
    /// (`~0.83–1.09`), straight iPhone portrait (`~0.61`), and widescreen landscapes (`~1.8–2.7`).
    private func currentHeroArtworkAspectSpec(forViewportSize overrideSize: CGSize? = nil) -> HeroArtworkAspectSpec {
        let viewportSize: CGSize = {
            if let s = overrideSize, s.width > 1.0, s.height > 1.0 {
                return s
            }
            if isViewLoaded, view.bounds.width > 1.0, view.bounds.height > 1.0 {
                return view.bounds.size
            }
            return UIScreen.main.bounds.size
        }()
        let snapshot = currentHomePostureSnapshot(overrideSize: viewportSize)
        if snapshot.isDuoTabletop,
           snapshot.topCinemaPaneRect.width > 120.0,
           snapshot.topCinemaPaneRect.height > 120.0
        {
            return HeroArtworkAspectSpec(
                stageWidth: Double(snapshot.topCinemaPaneRect.width),
                stageHeight: Double(snapshot.topCinemaPaneRect.height)
            )
        }
        if snapshot.isDuoBook,
           snapshot.leadingPaneRect.width > 120.0,
           snapshot.leadingPaneRect.height > 120.0
        {
            return HeroArtworkAspectSpec(
                stageWidth: Double(snapshot.leadingPaneRect.width),
                stageHeight: Double(snapshot.leadingPaneRect.height)
            )
        }
        let stageW = max(viewportSize.width, 1.0)
        let stageH = max(heroHeight(forViewportSize: viewportSize), 1.0)
        return HeroArtworkAspectSpec(stageWidth: Double(stageW), stageHeight: Double(stageH))
    }

    private func heroPageIndicatorAlignment(
        for snapshot: MarcoPostureSnapshot
    ) -> HomeHeroPageIndicatorFooterView.AlignmentMode {
        if snapshot.posture == .padLandscape {
            return .trailing(36.0)
        }
        if snapshot.posture == .duoOuterCompact
            || snapshot.posture == .duoInnerLandscape
            || snapshot.posture == .duoOuterLandscape
        {
            let insets = DuoPostureLayoutMath.duoOuterCompactEditorialHorizontalInsets(
                for: snapshot.metrics,
                safeAreaLeft: Double(physicalSafeAreaInsets.left),
                safeAreaRight: Double(physicalSafeAreaInsets.right)
            )
            return .leading(CGFloat(insets.leading))
        }
        return .center
    }

    private func refreshVisibleHeroArtworkIfAspectBucketChanged(viewportSize: CGSize?) {
        let spec = currentHeroArtworkAspectSpec(forViewportSize: viewportSize)
        if isDuoSplitStageActive {
            duoSplitHeroSlideView.refreshArtworkIfAspectBucketChanged(
                targetAspectRatio: spec.targetAspectRatio,
                preferPortrait: spec.preferPortrait
            )
        }
        if let cv = collectionView {
            for cell in cv.visibleCells {
                if let heroCell = cell as? HomeHeroSlideCell {
                    heroCell.refreshArtworkIfAspectBucketChanged(
                        targetAspectRatio: spec.targetAspectRatio,
                        preferPortrait: spec.preferPortrait
                    )
                }
            }
        }
        if hasActiveHero {
            prefetchAdjacentHeroSlides(around: activeHeroSlideIndex)
        }
    }

    /// Unified portrait/landscape preference derived from the real rendered Hero stage aspect ratio (`HeroArtworkAspectSpec`).
    private var isPortraitHeroLayout: Bool {
        currentHeroArtworkAspectSpec().bucket != .landscape
    }

    /// Rebuilds the 3 fixed uniform top-right glass pills (`多仓`, `源管理`, `配置`) on state or trait changes (NEVER called per-frame during scroll!).
    private func updateFloatingHeaderControls() {
        let effectiveFade = hasActiveHero ? currentBackdropFadeProgress : 1.0
        let overHero = effectiveFade < 0.55
        let heroAccent = UIColor(red: 0.353, green: 0.784, blue: 0.980, alpha: 1.0)

        // 1. Multi-depot pill (ALWAYS visible, fixed title "多仓")
        let multiSub = store.activeMultiDepotSubscription()
        let activeDepotName = multiSub?.activeDepotName.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let depotA11y = activeDepotName.isEmpty ? "多仓管理" : "多仓管理：当前 \(activeDepotName)"
        depotPill.isHidden = false
        depotPill.configure(
            symbol: "square.stack.3d.up.fill",
            normalSymbolColor: MarcoColors.accentTint,
            heroSymbolColor: heroAccent,
            title: "多仓",
            overHero: overHero,
            showsChevron: false,
            accessibilityLabel: depotA11y
        )

        // 2. Source manager pill (ALWAYS visible, fixed title "源管理", crisp compact capsule without chevron)
        let isPrivateSite = store.isPrivacySpaceUnlocked || (store.activeSite?.isEffectivelyPrivate == true)
        let siteName = store.activeSite?.name ?? (store.visibleAvailableSites().isEmpty ? "未配置" : "选择片源")
        sitePill.isHidden = false
        sitePill.configure(
            symbol: isPrivateSite ? "lock.fill" : "globe",
            normalSymbolColor: isPrivateSite ? MarcoColors.ratingGold : MarcoColors.primaryText,
            heroSymbolColor: isPrivateSite ? MarcoColors.ratingGold : .white,
            title: "源管理",
            overHero: overHero,
            showsChevron: false,
            accessibilityLabel: "源管理：当前 \(siteName)"
        )

        // 3. Config Center / Netdisk pill (ALWAYS visible, fixed title "配置")
        let count = store.loggedInNetdiskCount
        configPill.isHidden = false
        configPill.configure(
            symbol: count > 0 ? "cloud.fill" : "slider.horizontal.3",
            normalSymbolColor: count > 0 ? MarcoColors.success : MarcoColors.accentTint,
            heroSymbolColor: count > 0 ? MarcoColors.success : heroAccent,
            title: "配置",
            overHero: overHero,
            showsChevron: false,
            accessibilityLabel: count > 0 ? "配置中心，已登录 \(count) 个网盘" : "配置中心"
        )

        applyBackdropFadeInk(effectiveFade, force: true)
    }

    private static func inkTransitionFactor(for fadeProgress: CGFloat) -> CGFloat {
        let clamped = min(max(fadeProgress, 0.0), 1.0)
        guard clamped > 0.40 else { return 0.0 }
        return AmbientGlowView.smoothstep((clamped - 0.40) / 0.60)
    }

    /// Smoothly interpolates top floating header, page indicator, and visible shelf headers across `fadeProgress` (`0...1`).
    private func applyBackdropFadeInk(_ fadeProgress: CGFloat, force: Bool) {
        let effectiveFade = hasActiveHero ? min(max(fadeProgress, 0.0), 1.0) : 1.0
        if !force && abs(effectiveFade - lastAppliedBackdropFadeProgress) < 0.004 {
            return
        }
        lastAppliedBackdropFadeProgress = effectiveFade

        let useLightInk = effectiveFade < 0.55

        depotPill.applyInkFadeProgress(effectiveFade, traitCollection: traitCollection)
        sitePill.applyInkFadeProgress(effectiveFade, traitCollection: traitCollection)
        configPill.applyInkFadeProgress(effectiveFade, traitCollection: traitCollection)

        if isOverHeroHeaderLightInk != useLightInk || force {
            isOverHeroHeaderLightInk = useLightInk
            brandHeaderView.forceLightInk = useLightInk
        }

        heroPageIndicatorView?.applyInkFadeProgress(effectiveFade, traitCollection: traitCollection)

        if let cv = collectionView {
            for view in cv.visibleSupplementaryViews(ofKind: ShelfHeaderReusableView.elementKind) {
                if let header = view as? ShelfHeaderReusableView {
                    applyBackdropInk(to: header, fadeProgress: effectiveFade)
                }
            }
            for cell in cv.visibleCells where !(cell is HomeHeroSlideCell) {
                cell.overrideUserInterfaceStyle = useLightInk ? .dark : .unspecified
            }
        }
    }

    /// Smoothly interpolates `ShelfHeaderReusableView` typography and action button ink against the full-screen cinema backdrop.
    private func applyBackdropInk(to header: ShelfHeaderReusableView, fadeProgress: CGFloat) {
        let effectiveFade = hasActiveHero ? min(max(fadeProgress, 0.0), 1.0) : 1.0
        let useLightInk = effectiveFade < 0.55
        let t = Self.inkTransitionFactor(for: effectiveFade)

        header.overrideUserInterfaceStyle = useLightInk ? .dark : .unspecified

        let primaryInk: UIColor
        let secondaryInk: UIColor
        if t <= 0.001 {
            primaryInk = .white
            secondaryInk = UIColor.white.withAlphaComponent(0.76)
        } else if t >= 0.999 {
            primaryInk = MarcoColors.primaryText
            secondaryInk = MarcoColors.secondaryText
        } else {
            let resolvedPrimary = MarcoColors.primaryText.resolvedColor(with: traitCollection)
            let resolvedSecondary = MarcoColors.secondaryText.resolvedColor(with: traitCollection)
            primaryInk = AmbientGlowView.interpolateColor(from: .white, to: resolvedPrimary, progress: t)
            secondaryInk = AmbientGlowView.interpolateColor(
                from: UIColor.white.withAlphaComponent(0.76),
                to: resolvedSecondary,
                progress: t
            )
        }

        header.applyBackdropInk(primary: primaryInk, secondary: secondaryInk)
    }

    /// Drives progressive borderless header blur shield (`alpha 0` at Hero rest -> `1.0` across `4...56pt` scroll)
    /// preventing Hero titles/badges from colliding visually with the floating top bar.
    private func updateTopHeaderBlurShield(forEffectiveOffsetY effectiveOffsetY: CGFloat) {
        let blurProgress = min(max((effectiveOffsetY - 4.0) / (56.0 - 4.0), 0.0), 1.0)
        let targetAlpha = AmbientGlowView.smoothstep(blurProgress)
        if abs(topHeaderBlurShieldView.alpha - targetAlpha) > 0.002 {
            topHeaderBlurShieldView.alpha = targetAlpha
        }
    }

    /// 120Hz-safe scroll header update: drives progressive blur shield, borderless 4-stop top-edge readability gradient, and smooth cinema backdrop ink fade.
    private func updateFloatingHeaderInkForCurrentOffset() {
        guard collectionView != nil else { return }
        let effectiveOffsetY = collectionView.contentOffset.y + collectionView.contentInset.top
        updateTopHeaderBlurShield(forEffectiveOffsetY: effectiveOffsetY)
        if hasActiveHero {
            let fadeProgress = ambientGlowView.currentBackdropFadeProgress
            currentBackdropFadeProgress = fadeProgress
            topEdgeFeatherView.alpha = 1.0
            updateTopEdgeFeatherColors(fadeProgress: fadeProgress, force: false)
            applyBackdropFadeInk(fadeProgress, force: false)
        } else {
            let progress = min(max(effectiveOffsetY / 36.0, 0.0), 1.0)
            topEdgeFeatherView.alpha = 0.50 + 0.50 * progress
            currentBackdropFadeProgress = 1.0
            updateTopEdgeFeatherColors(fadeProgress: 1.0, force: false)
            applyBackdropFadeInk(1.0, force: false)
        }
    }

    // MARK: - Header Quick Menus

    private func makeQuickDepotMenu() -> UIMenu? {
        guard let sub = store.activeMultiDepotSubscription() else {
            let openManage = UIAction(title: "打开多仓管理", image: UIImage(systemName: "square.stack.3d.up.fill")) { [weak self] _ in
                self?.presentMultiDepotPicker()
            }
            let importMulti = UIAction(title: "导入多仓 / 订阅配置", image: UIImage(systemName: "plus.circle")) { [weak self] _ in
                guard let self = self else { return }
                AddResourceLibraryViewController.presentSubscriptionImportSheet(from: self, store: self.store) { [weak self] in
                    self?.loadInitialData()
                }
            }
            let openConfig = UIAction(title: "前往配置与网盘中心", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
                guard let self = self else { return }
                ConfigCenterViewController.presentSheet(from: self, store: self.store)
            }
            return UIMenu(title: "多仓管理", children: [openManage, importMulti, openConfig])
        }
        let depots = Array(sub.depots.prefix(12))
        let actions: [UIAction] = depots.map { depot in
            let isCurrent = (!sub.activeDepotUrl.isEmpty && depot.url == sub.activeDepotUrl)
                || (!sub.activeDepotName.isEmpty && depot.name == sub.activeDepotName)
            return UIAction(
                title: depot.name,
                image: UIImage(systemName: isCurrent ? "checkmark.circle.fill" : "folder"),
                state: isCurrent ? .on : .off
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    self.loadTask?.cancel()
                    self.heroEnrichmentTask?.cancel()
                    self.store.cmsClient.abortInFlightScriptHosts(resetRuntimePools: false)
                    let storeRef = self.store
                    do {
                        _ = try await marcoWithHardTimeout(
                            seconds: 6.5,
                            timeoutError: MarcoError.networkFailure("子仓库切换超时（6.5s），请稍后重试或切换网络。")
                        ) {
                            try await storeRef.switchDepot(depot, for: sub)
                        }
                        self.loadInitialData()
                    } catch {
                        let alert = UIAlertController(
                            title: "切换子仓库失败",
                            message: error.localizedDescription,
                            preferredStyle: .alert
                        )
                        alert.addAction(UIAlertAction(title: "好的", style: .default))
                        MarcoModalPresenter.topPresenter(from: self).present(alert, animated: true)
                    }
                }
            }
        }
        let openAll = UIAction(title: "展开全部子仓库（共 \(sub.depots.count) 个）…", image: UIImage(systemName: "ellipsis.circle")) { [weak self] _ in
            self?.presentMultiDepotPicker()
        }
        let inlineList = UIMenu(title: "", options: .displayInline, children: actions)
        return UIMenu(title: "切换子仓库", children: [inlineList, openAll])
    }

    private func makeQuickSiteMenu() -> UIMenu {
        let sites = store.visibleAvailableSites()
            .filter { !$0.isPickerHiddenUtilitySite && !$0.isBannerNoticeSite }
        let pool = Array((sites.isEmpty ? store.visibleAvailableSites() : sites).prefix(12))
        let currentKey = store.activeSite?.key

        let actions: [UIAction] = pool.map { site in
            UIAction(
                title: site.name,
                image: site.isEffectivelyPrivate ? UIImage(systemName: "lock.fill") : nil,
                state: (site.key == currentKey) ? .on : .off
            ) { [weak self] _ in
                self?.store.selectSite(site)
            }
        }
        let openPicker = UIAction(title: "打开源管理…", image: UIImage(systemName: "list.bullet")) { [weak self] _ in
            self?.presentSitePicker()
        }
        let inlineList = UIMenu(title: "", options: .displayInline, children: actions)
        return UIMenu(title: "源管理", children: [inlineList, openPicker])
    }

    private func makeConfigCenterMenu() -> UIMenu {
        let openConfig = UIAction(title: "配置中心", image: UIImage(systemName: "slider.horizontal.3")) { [weak self] _ in
            guard let self = self else { return }
            ConfigCenterViewController.presentSheet(from: self, store: self.store)
        }
        let addMediaLib = UIAction(
            title: "连接 Emby / NAS / 网盘资源库",
            image: UIImage(systemName: "externaldrive.connected.to.line.below")
        ) { [weak self] _ in
            guard let self = self else { return }
            AddResourceLibraryViewController.presentSheet(from: self, store: self.store)
        }
        let importSub = UIAction(title: "导入片源订阅", image: UIImage(systemName: "plus.circle")) { [weak self] _ in
            guard let self = self else { return }
            AddResourceLibraryViewController.presentSubscriptionImportSheet(from: self, store: self.store) { [weak self] in
                self?.loadInitialData()
            }
        }
        let openScan = UIAction(title: "扫码导入 / 快传", image: UIImage(systemName: "qrcode.viewfinder")) { [weak self] _ in
            self?.presentQrBindScanner()
        }
        return UIMenu(title: "配置中心", children: [openConfig, addMediaLib, importSub, openScan])
    }

    // MARK: - Compositional Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] sectionIndex, env in
            guard let self = self else { return nil }
            let sections = self.dataSource?.snapshot().sectionIdentifiers ?? []
            guard sectionIndex < sections.count else { return nil }
            let kind = sections[sectionIndex]
            let isFirstSection = (sectionIndex == 0)
            let isRegular = env.traitCollection.horizontalSizeClass == .regular
            let rawMargin = MarcoSpacing.horizontalMargin(for: env.traitCollection)
            let containerSize = env.container.effectiveContentSize
            let physicalContainerWidth = env.container.contentSize.width
            let effectiveLayoutSize: CGSize = {
                if self.view.bounds.width > 1.0 && self.view.bounds.height > 1.0 {
                    return self.view.bounds.size
                }
                if containerSize.width > 1.0 && containerSize.height > 1.0 {
                    return containerSize
                }
                return UIScreen.main.bounds.size
            }()
            let posture = self.currentHomePostureSnapshot(
                overrideSize: effectiveLayoutSize,
                overrideWidth: effectiveLayoutSize.width,
                traits: env.traitCollection
            )
            let physicalInsets = self.physicalSafeAreaInsets
            let usesPhysicalDuoInsets = posture.usesVerticalSideDock || posture.isDuoBook || posture.isDuoTabletop
            let rawEffectiveWidth = usesPhysicalDuoInsets ? physicalContainerWidth : containerSize.width
            let fullWidth = max(rawEffectiveWidth, 1.0)
            let margin: CGFloat
            let trailingMargin: CGFloat
            if rawEffectiveWidth < 120.0 {
                margin = 0.0
                trailingMargin = 0.0
            } else if posture.isDuoBook && self.isDuoSplitStageActive {
                // collectionView is pinned inside trailingPaneRect (`495..867pt`), clearing both 40pt crease and 84pt right dock.
                margin = 16.0
                trailingMargin = 16.0
            } else if posture.usesVerticalSideDock {
                let baseM = min(rawMargin, max(12.0, (rawEffectiveWidth - 100.0) * 0.25))
                if posture.verticalBarEdge == .leading {
                    margin = max(posture.contentLeftInsetForVerticalDock, max(physicalInsets.left, 84.0) + 16.0)
                    trailingMargin = max(baseM, physicalInsets.right)
                } else {
                    margin = max(baseM, physicalInsets.left)
                    trailingMargin = max(posture.contentRightInsetForVerticalDock, max(physicalInsets.right, 84.0) + 16.0)
                }
            } else if posture.isDuoTabletop {
                let baseM = min(rawMargin, max(12.0, (rawEffectiveWidth - 100.0) * 0.25))
                margin = max(baseM, physicalInsets.left)
                trailingMargin = max(baseM, physicalInsets.right)
            } else {
                margin = min(rawMargin, max(8.0, (rawEffectiveWidth - 100.0) * 0.25))
                trailingMargin = margin
            }

            let builtSection: NSCollectionLayoutSection = {
                switch kind {
            case .hero:
                let heroViewportSize = effectiveLayoutSize
                let height = self.heroHeight(forViewportSize: heroViewportSize)
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(height))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(height)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.contentInsetsReference = .none
                sec.orthogonalScrollingBehavior = .groupPaging
                self.lastBuiltHeroScrollingBehavior = sec.orthogonalScrollingBehavior
                sec.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0)
                let footer = NSCollectionLayoutBoundarySupplementaryItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(24)),
                    elementKind: HomeHeroPageIndicatorFooterView.elementKind,
                    alignment: .bottom
                )
                sec.boundarySupplementaryItems = [footer]
                sec.visibleItemsInvalidationHandler = { [weak self] visibleItems, contentOffset, layoutEnv in
                    self?.handleHeroOrthogonalScroll(
                        visibleItems: visibleItems,
                        offsetX: contentOffset.x,
                        pageWidth: layoutEnv.container.effectiveContentSize.width
                    )
                }
                return sec

            case .emptySource:
                let topPad: CGFloat = isFirstSection ? 10 : 6
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(210))
                )
                let group = NSCollectionLayoutGroup.vertical(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(210)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.contentInsets = NSDirectionalEdgeInsets(top: topPad, leading: margin, bottom: 20, trailing: trailingMargin)
                return sec

            case .mountedLibraries:
                let cardW: CGFloat = isRegular ? 182 : 160
                let cardH: CGFloat = isRegular ? 64 : 60
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuous
                sec.interGroupSpacing = 10
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 20, trailing: trailingMargin)
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .continueWatching:
                let usableW = max(fullWidth - margin - trailingMargin, 280.0)
                if posture.isPad {
                    let isLand = fullWidth > effectiveLayoutSize.height || fullWidth >= 960.0
                    let spacing: CGFloat = isLand ? 16.0 : 14.0
                    let cardW = floor(CGFloat(DuoPostureLayoutMath.continueWatchingCardWidth(
                        usableWidth: Double(usableW),
                        isLandscape: isLand
                    )))
                    let cardH = round(cardW * (9.0 / 16.0))
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                    )
                    let group = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                        subitems: [item]
                    )
                    let sec = NSCollectionLayoutSection(group: group)
                    sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                    sec.interGroupSpacing = spacing
                    sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 26, trailing: trailingMargin)
                    sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    return sec
                }
                let cardW: CGFloat = isRegular ? 292 : 248
                let cardH: CGFloat = cardW * (9.0 / 16.0) + 52
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                sec.interGroupSpacing = 14
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 24, trailing: trailingMargin)
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .curatedWidescreenRadar:
                let usableW = max(fullWidth - margin - trailingMargin, 280.0)
                if posture.isPad || (isRegular && usableW >= 680.0) {
                    // Responsive Bento topic shelf: >= 960pt -> 4 cols, 680..<960pt -> 3 cols, < 680pt -> 2 cols
                    let cols = CGFloat(DuoPostureLayoutMath.curatedTopicBentoColumns(usableWidth: Double(usableW)))
                    let spacing: CGFloat = cols >= 4.0 ? 16.0 : 14.0
                    let cardW = floor((usableW - spacing * (cols - 1.0)) / cols)
                    let cardH = round(cardW * (9.0 / 16.0))
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                    )
                    let group = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                        subitems: [item]
                    )
                    let sec = NSCollectionLayoutSection(group: group)
                    sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                    sec.interGroupSpacing = spacing
                    sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 26, trailing: trailingMargin)
                    sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    return sec
                }
                let cardW: CGFloat = isRegular ? 292 : 248
                let cardH: CGFloat = cardW * (9.0 / 16.0) + 52
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                sec.interGroupSpacing = 14
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 24, trailing: trailingMargin)
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .curatedEditorialPicks, .curatedStudioGalleries:
                let itemCount = self.dataSource?.snapshot().numberOfItems(inSection: kind) ?? 0
                if posture.isPad && itemCount >= 1 {
                    let usableW = max(fullWidth - margin - trailingMargin, 320.0)
                    let metrics = DuoPostureLayoutMath.padEditorialOrStudioMetrics(
                        usableWidth: Double(usableW),
                        itemCount: itemCount
                    )
                    let cols = max(1, metrics.columns)
                    let rowH = CGFloat(metrics.cardHeight)
                    let itemGap = CGFloat(metrics.interItemSpacing)
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                            heightDimension: .fractionalHeight(1.0)
                        )
                    )
                    let rowGroup = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1.0),
                            heightDimension: .absolute(rowH)
                        ),
                        subitem: item,
                        count: cols
                    )
                    rowGroup.interItemSpacing = .fixed(itemGap)
                    let sec = NSCollectionLayoutSection(group: rowGroup)
                    sec.interGroupSpacing = CGFloat(metrics.interRowSpacing)
                    sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 26, trailing: trailingMargin)
                    sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    return sec
                }
                let cardW: CGFloat = isRegular ? 296 : 264
                let cardH: CGFloat = 132
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                sec.interGroupSpacing = 12
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 24, trailing: trailingMargin)
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .curatedHotStream:
                let itemCount = self.dataSource?.snapshot().numberOfItems(inSection: kind) ?? 0
                if posture.isPad && itemCount >= 1 {
                    // Single horizontal rank-ordered row (`TOP 1, 2, 3, 4...`) filling exact columns across viewport
                    let usableW = max(fullWidth - margin - trailingMargin, 320.0)
                    let isLand = fullWidth > effectiveLayoutSize.height || fullWidth >= 960.0
                    let metrics = DuoPostureLayoutMath.padHotStreamMetrics(
                        usableWidth: Double(usableW),
                        isLandscape: isLand
                    )
                    let cardW = CGFloat(metrics.cardWidth)
                    let cardH = CGFloat(metrics.cardHeight)
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                    )
                    let group = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                        subitems: [item]
                    )
                    let sec = NSCollectionLayoutSection(group: group)
                    sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                    sec.interGroupSpacing = CGFloat(metrics.interItemSpacing)
                    sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 26, trailing: trailingMargin)
                    sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    return sec
                }
                let cardW: CGFloat = isRegular ? 162 : 128
                let cardH: CGFloat = cardW * 1.5 + 68
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                sec.interGroupSpacing = 12
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 24, trailing: trailingMargin)
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .curatedMoodCapsules:
                let itemCount = self.dataSource?.snapshot().numberOfItems(inSection: kind) ?? 0
                if posture.isPad && itemCount >= 1 {
                    let usableW = max(fullWidth - margin - trailingMargin, 320.0)
                    let metrics = DuoPostureLayoutMath.padMoodCapsuleMetrics(
                        usableWidth: Double(usableW),
                        itemCount: itemCount
                    )
                    let cols = max(1, metrics.columns)
                    let rowH = CGFloat(metrics.cardHeight)
                    let itemGap = CGFloat(metrics.interItemSpacing)
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                            heightDimension: .fractionalHeight(1.0)
                        )
                    )
                    let rowGroup = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1.0),
                            heightDimension: .absolute(rowH)
                        ),
                        subitem: item,
                        count: cols
                    )
                    rowGroup.interItemSpacing = .fixed(itemGap)
                    let sec = NSCollectionLayoutSection(group: rowGroup)
                    sec.interGroupSpacing = CGFloat(metrics.interRowSpacing)
                    sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 26, trailing: trailingMargin)
                    sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    return sec
                }
                let cardW: CGFloat = isRegular ? 176 : 156
                let cardH: CGFloat = 72
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuous
                sec.interGroupSpacing = 10
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 24, trailing: trailingMargin)
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .curatedPosterMosaics:
                let itemCount = self.dataSource?.snapshot().numberOfItems(inSection: kind) ?? 0
                if posture.isPad && itemCount >= 1 {
                    let usableW = max(fullWidth - margin - trailingMargin, 320.0)
                    let metrics = DuoPostureLayoutMath.padMosaicMetrics(
                        usableWidth: Double(usableW),
                        itemCount: itemCount
                    )
                    let cols = max(1, metrics.columns)
                    let rowH = CGFloat(metrics.cardHeight)
                    let itemGap = CGFloat(metrics.interItemSpacing)
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                            heightDimension: .fractionalHeight(1.0)
                        )
                    )
                    let rowGroup = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .fractionalWidth(1.0),
                            heightDimension: .absolute(rowH)
                        ),
                        subitem: item,
                        count: cols
                    )
                    rowGroup.interItemSpacing = .fixed(itemGap)
                    let sec = NSCollectionLayoutSection(group: rowGroup)
                    sec.interGroupSpacing = CGFloat(metrics.interRowSpacing)
                    sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 26, trailing: trailingMargin)
                    sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    return sec
                }
                let cardW: CGFloat = isRegular ? 276 : 244
                let cardH: CGFloat = 172
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .fractionalHeight(1.0))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .absolute(cardW), heightDimension: .absolute(cardH)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuousGroupLeadingBoundary
                sec.interGroupSpacing = 14
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 24, trailing: trailingMargin)
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .categoryFilterBar:
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .estimated(82), heightDimension: .absolute(34))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .estimated(82), heightDimension: .absolute(34)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuous
                sec.interGroupSpacing = 8
                sec.contentInsets = NSDirectionalEdgeInsets(
                    top: 4,
                    leading: margin,
                    bottom: self.isShowingSubCategoryBar ? 6 : 14,
                    trailing: trailingMargin
                )
                sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                return sec

            case .subCategoryFilterBar:
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .estimated(68), heightDimension: .absolute(30))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .estimated(68), heightDimension: .absolute(30)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.orthogonalScrollingBehavior = .continuous
                sec.interGroupSpacing = 7
                sec.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: margin, bottom: 14, trailing: trailingMargin)
                return sec

            case .sourceUpdatesGrid:
                if self.lastSourceGridWasStatusCard {
                    let item = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(170))
                    )
                    let group = NSCollectionLayoutGroup.vertical(
                        layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(170)),
                        subitems: [item]
                    )
                    let sec = NSCollectionLayoutSection(group: group)
                    sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 28, trailing: trailingMargin)
                    if self.categories.isEmpty && self.activeFilters.isEmpty {
                        sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    }
                    return sec
                }

                let rawSectionAvailableWidth = rawEffectiveWidth - margin - trailingMargin
                let bookOuterMargin: CGFloat = min(
                    posture.leadingPaneRect.width >= 300 ? posture.horizontalContentMargin : 10.0,
                    max(8.0, (rawEffectiveWidth - 200.0) * 0.25)
                )
                let bookAvailableRowWidth = rawEffectiveWidth - bookOuterMargin * 2.0

                if posture.isDuoBook,
                   !self.isDuoSplitStageActive,
                   posture.leadingPaneRect.width > 120,
                   posture.trailingPaneRect.width > 120,
                   bookAvailableRowWidth >= 240.0
                {
                    // iPhone Duo Book Folded: 2+2 symmetric 4-column dual-pane grid with wider center hinge bridge gap
                    // guaranteeing ZERO poster cards ever cross `hingeOcclusionRect` AND group width <= available width.
                    let colsPerPane = max(2, posture.duoGridColumnsPerPane)
                    let effectiveOuterMargin = bookOuterMargin
                    let innerGap: CGFloat = posture.leadingPaneRect.width >= 300 ? 12.0 : 8.0
                    let desiredHingeW = max(
                        posture.hingeOcclusionRect.width,
                        CGFloat(DuoPostureLayoutMath.defaultVerticalHingeWidth)
                    )
                    let hingeW = min(desiredHingeW, max(24.0, floor(bookAvailableRowWidth * 0.20)))
                    let maxPaneBudget = floor((bookAvailableRowWidth - hingeW) * 0.5)
                    let mathColWidth = CGFloat(DuoPostureLayoutMath.splitDualGridColumnWidth(
                        paneWidth: Double(posture.leadingPaneRect.width),
                        outerMargin: Double(effectiveOuterMargin),
                        interItemSpacing: Double(innerGap),
                        columnsPerPane: colsPerPane
                    ))
                    let boundedColWidth = floor((maxPaneBudget - innerGap * CGFloat(colsPerPane - 1)) / CGFloat(colsPerPane))
                    let colWidth = max(44.0, min(floor(mathColWidth), boundedColWidth))
                    let itemHeight = colWidth * 1.5 + 68.0
                    let paneGroupWidth = colWidth * CGFloat(colsPerPane) + innerGap * CGFloat(colsPerPane - 1)
                    let maxBridgeGap = max(0.0, floor(bookAvailableRowWidth - paneGroupWidth * 2.0))
                    let centerBridgeGap = min(max(hingeW, maxBridgeGap), maxBridgeGap)
                    let outerRowWidth = paneGroupWidth * 2.0 + centerBridgeGap

                    let cardItem = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .absolute(colWidth),
                            heightDimension: .absolute(itemHeight)
                        )
                    )
                    let paneSize = NSCollectionLayoutSize(
                        widthDimension: .absolute(paneGroupWidth),
                        heightDimension: .absolute(itemHeight)
                    )
                    let leftPaneGroup = NSCollectionLayoutGroup.horizontal(
                        layoutSize: paneSize,
                        subitem: cardItem,
                        count: colsPerPane
                    )
                    leftPaneGroup.interItemSpacing = .fixed(innerGap)

                    let rightPaneGroup = NSCollectionLayoutGroup.horizontal(
                        layoutSize: paneSize,
                        subitem: cardItem,
                        count: colsPerPane
                    )
                    rightPaneGroup.interItemSpacing = .fixed(innerGap)

                    let outerRowGroup = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .absolute(outerRowWidth),
                            heightDimension: .absolute(itemHeight)
                        ),
                        subitems: [leftPaneGroup, rightPaneGroup]
                    )
                    outerRowGroup.interItemSpacing = .fixed(centerBridgeGap)

                    let sec = NSCollectionLayoutSection(group: outerRowGroup)
                    sec.interGroupSpacing = 18
                    sec.contentInsets = NSDirectionalEdgeInsets(
                        top: 4,
                        leading: effectiveOuterMargin,
                        bottom: 28,
                        trailing: effectiveOuterMargin
                    )
                    if self.categories.isEmpty && self.activeFilters.isEmpty {
                        sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    }
                    return sec
                } else if posture.evenGridColumns == 4, !self.isDuoSplitStageActive, rawSectionAvailableWidth >= 240.0 {
                    // iPhone Duo Inner Landscape & Inner Portrait: even 4-column (2+2) crease-avoiding grid
                    // staying strictly clear of the right vertical dock on `.duoInnerLandscape`,
                    // and mathematically bounded so `outerRowWidth <= rawSectionAvailableWidth` ALWAYS.
                    let usableWidth = rawSectionAvailableWidth
                    let innerGap: CGFloat = usableWidth >= 560.0 ? 12.0 : 8.0
                    let centerCreaseGap: CGFloat = usableWidth >= 560.0 ? 18.0 : 12.0
                    let colWidth = floor((usableWidth - innerGap * 2.0 - centerCreaseGap) / 4.0)
                    let itemHeight = colWidth * 1.5 + 68.0
                    let halfWidth = colWidth * 2.0 + innerGap
                    let outerRowWidth = halfWidth * 2.0 + centerCreaseGap

                    let cardItem = NSCollectionLayoutItem(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .absolute(colWidth),
                            heightDimension: .absolute(itemHeight)
                        )
                    )
                    let halfSize = NSCollectionLayoutSize(
                        widthDimension: .absolute(halfWidth),
                        heightDimension: .absolute(itemHeight)
                    )
                    let leftHalf = NSCollectionLayoutGroup.horizontal(
                        layoutSize: halfSize,
                        subitem: cardItem,
                        count: 2
                    )
                    leftHalf.interItemSpacing = .fixed(innerGap)

                    let rightHalf = NSCollectionLayoutGroup.horizontal(
                        layoutSize: halfSize,
                        subitem: cardItem,
                        count: 2
                    )
                    rightHalf.interItemSpacing = .fixed(innerGap)

                    let outerRow = NSCollectionLayoutGroup.horizontal(
                        layoutSize: NSCollectionLayoutSize(
                            widthDimension: .absolute(outerRowWidth),
                            heightDimension: .absolute(itemHeight)
                        ),
                        subitems: [leftHalf, rightHalf]
                    )
                    outerRow.interItemSpacing = .fixed(centerCreaseGap)

                    let sec = NSCollectionLayoutSection(group: outerRow)
                    sec.interGroupSpacing = 18
                    sec.contentInsets = NSDirectionalEdgeInsets(
                        top: 4,
                        leading: margin,
                        bottom: 28,
                        trailing: trailingMargin
                    )
                    if self.categories.isEmpty && self.activeFilters.isEmpty {
                        sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                    }
                    return sec
                }

                let containerWidth = max(fullWidth - margin - trailingMargin, 120)
                let useRegularCols = isRegular && containerWidth >= 480
                let density = self.store.storage.preferences().gridDensity
                let cols: Int
                if posture.isDuoBook && self.isDuoSplitStageActive {
                    cols = 2
                } else if posture.posture == .padLandscape {
                    switch density {
                    case "compact": cols = 7
                    case "comfortable": cols = 5
                    default: cols = 6
                    }
                } else if posture.posture == .padPortrait {
                    let portraitBase = fullWidth >= 900 ? 5 : 4
                    switch density {
                    case "compact": cols = portraitBase + 1
                    case "comfortable": cols = max(3, portraitBase - 1)
                    default: cols = portraitBase
                    }
                } else {
                    switch density {
                    case "compact":
                        cols = useRegularCols ? 6 : (containerWidth >= 320 ? 4 : 3)
                    case "comfortable":
                        cols = useRegularCols ? 4 : 2
                    default:
                        cols = useRegularCols ? 5 : (containerWidth >= 260 ? 3 : 2)
                    }
                }
                let spacing: CGFloat = (posture.isPad || useRegularCols) ? 16 : (cols >= 4 ? 9 : 11)
                let itemWidth = max(44.0, floor((containerWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols)))
                let itemHeight = itemWidth * 1.5 + (posture.isPad ? 76 : 68)

                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(
                        widthDimension: .fractionalWidth(1.0 / CGFloat(cols)),
                        heightDimension: .absolute(itemHeight)
                    )
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(itemHeight)),
                    subitem: item,
                    count: cols
                )
                group.interItemSpacing = .fixed(spacing)

                let sec = NSCollectionLayoutSection(group: group)
                sec.interGroupSpacing = 18
                sec.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: margin, bottom: 28, trailing: trailingMargin)
                if self.categories.isEmpty && self.activeFilters.isEmpty {
                    sec.boundarySupplementaryItems = [Self.makeHeaderItem()]
                }
                return sec
            }
            }()
            if usesPhysicalDuoInsets && kind != .hero {
                builtSection.contentInsetsReference = .none
            }
            return builtSection
        }
    }

    private static func makeHeaderItem() -> NSCollectionLayoutBoundarySupplementaryItem {
        NSCollectionLayoutBoundarySupplementaryItem(
            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(44)),
            elementKind: ShelfHeaderReusableView.elementKind,
            alignment: .top
        )
    }

    private func formattedCardSubtitle(for video: CmsVideo, siteName: String?, mode: String) -> String? {
        let cleanRemarks = video.sanitizedRemarks
        let cleanTag = video.sanitizedTag
        switch mode {
        case "none":
            return nil
        case "remarks":
            if !cleanRemarks.isEmpty { return cleanRemarks }
            let ya = [video.year, video.area].filter { !$0.isEmpty }.joined(separator: " · ")
            return ya.isEmpty ? (cleanTag.isEmpty ? nil : cleanTag) : ya
        case "site":
            let s = siteName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !s.isEmpty { return s }
            let ya = [video.year, video.area].filter { !$0.isEmpty }.joined(separator: " · ")
            return ya.isEmpty ? nil : ya
        case "year_area":
            let ya = [video.year, video.area].filter { !$0.isEmpty }.joined(separator: " · ")
            if !ya.isEmpty { return ya }
            return cleanTag.isEmpty ? (cleanRemarks.isEmpty ? nil : cleanRemarks) : cleanTag
        default:
            if !cleanRemarks.isEmpty { return cleanRemarks }
            let ya = [video.year, video.area].filter { !$0.isEmpty }.joined(separator: " · ")
            return ya.isEmpty ? (cleanTag.isEmpty ? nil : cleanTag) : ya
        }
    }

    private func resolvedHeroVideo(at index: Int, fallback: CmsVideo) -> CmsVideo {
        if index >= 0 && index < heroSlides.count && heroSlides[index].id == fallback.id {
            return heroSlides[index]
        }
        return heroSlides.first(where: { $0.id == fallback.id }) ?? fallback
    }

    // MARK: - Data Source

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<SectionKind, HomeItem>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, item in
            guard let self = self else { return nil }
            let isPrivate = self.store.activeSite?.isEffectivelyPrivate ?? false
            let activeHeaders = self.store.activeSite?.headers ?? [:]
            let activeSiteName = self.store.activeSite?.name
            let subtitleMode = self.store.storage.preferences().cardSubtitleMode

            switch item {
            case .heroSlide(let slideIndex, _, let snapshotVideo):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeHeroSlideCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeHeroSlideCell
                let video = self.resolvedHeroVideo(at: slideIndex, fallback: snapshotVideo)
                let slideIsCurated = self.heroSlidesAreCuratedFallback || video.id.hasPrefix("curated:")
                let effectivePrivate = slideIsCurated ? false : isPrivate
                let userSeriesOverride: SeriesScrapeOverride?
                if !slideIsCurated, !effectivePrivate, let site = self.store.activeSite {
                    userSeriesOverride = SeriesScrapeSheetViewController.loadSeriesOverride(
                        storage: self.store.storage,
                        site: site,
                        video: video
                    )
                } else {
                    userSeriesOverride = nil
                }
                let seriesOverride: SeriesScrapeOverride? = effectivePrivate
                    ? userSeriesOverride
                    : HomeHeroSlideCell.mergeDoubanMetadataOverride(
                        base: userSeriesOverride,
                        doubanMeta: self.enrichedHeroDoubanMetaById[video.id]
                    )
                let isFav = self.isHeroVideoFavorite(video, isCurated: slideIsCurated, isPrivate: effectivePrivate)
                let aspectSpec = self.currentHeroArtworkAspectSpec()
                cell.configure(
                    video: video,
                    override: seriesOverride,
                    headers: slideIsCurated ? [:] : activeHeaders,
                    tmdbApiKey: self.cachedTmdbApiKey,
                    isPrivate: effectivePrivate,
                    preferPortrait: aspectSpec.preferPortrait,
                    trailingDockInset: self.view.safeAreaInsets.right,
                    isFavorite: isFav,
                    targetAspectRatio: aspectSpec.targetAspectRatio
                )
                let heroWidth = max(self.lastHeroPageWidth, collectionView.bounds.width, 1.0)
                let initialRel: CGFloat
                if self.lastHeroPageWidth > 1 {
                    let itemCenterX = (CGFloat(slideIndex) + 0.5) * heroWidth
                    let visibleCenterX = self.lastHeroHorizontalOffsetX + heroWidth * 0.5
                    initialRel = max(-heroWidth, min(heroWidth, itemCenterX - visibleCenterX))
                } else {
                    initialRel = 0
                }
                cell.applyThreePlaneParallax(
                    horizontalRelativeOffset: initialRel,
                    containerWidth: heroWidth,
                    verticalScrollOffset: self.currentVerticalScrollOffset,
                    tilt: self.currentHeroTiltOffset
                )
                cell.onDominantColorResolved = { [weak self] videoId, color in
                    self?.handleHeroSlideDominantColor(videoId: videoId, color: color)
                }
                cell.onPadHeroPlayTapped = { [weak self, weak cell] in
                    self?.handlePadHeroPlay(
                        video: video,
                        slideIsCurated: slideIsCurated,
                        sourceView: cell?.zoomSourceView
                    )
                }
                cell.onPadHeroFavoriteTapped = { [weak self, weak cell] in
                    self?.handlePadHeroFavorite(
                        video: video,
                        slideIsCurated: slideIsCurated,
                        isPrivate: effectivePrivate,
                        cell: cell
                    )
                }
                return cell

            case .emptySource(let isPrivacySpace):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeEmptySourceCardCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeEmptySourceCardCell
                cell.configure(isPrivacySpace: isPrivacySpace)
                cell.onImportSubscription = { [weak self] in
                    guard let self = self else { return }
                    AddResourceLibraryViewController.presentSubscriptionImportSheet(from: self, store: self.store) { [weak self] in
                        self?.loadInitialData()
                    }
                }
                cell.onQrTapped = { [weak self] in self?.presentQrBindScanner() }
                cell.onConnectMediaLibrary = { [weak self] in
                    guard let self = self else { return }
                    AddResourceLibraryViewController.presentSheet(from: self, store: self.store)
                }
                cell.onImportOuterSettings = { [weak self, weak cell] in
                    guard let self = self else { return }
                    self.store.presentImportOuterSettingsSheet(
                        from: self,
                        sourceView: cell?.importOuterSettingsSourceView
                    ) { [weak self] _ in
                        self?.loadInitialData()
                    }
                }
                return cell

            case .mountedLibrary(let entry):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeMountedLibraryPillCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeMountedLibraryPillCell
                cell.configure(entry: entry)
                return cell

            case .addMountedLibraryTrigger:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeMountedLibraryPillCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeMountedLibraryPillCell
                cell.configureAddTrigger()
                return cell

            case .history(let hist):
                let histDecision = AnimeContextResolver.resolve(title: hist.title)
                let model = PosterCardModel(
                    id: hist.key,
                    title: hist.title,
                    subtitle: hist.episode.isEmpty ? "继续观看" : "续播 · \(hist.episode)",
                    badge: hist.line.isEmpty ? nil : hist.line,
                    posterURL: hist.poster,
                    headers: self.store.headers(forSiteKey: hist.site),
                    isPrivate: self.store.config.isPrivateSiteKey(hist.site),
                    progressFraction: hist.progressFraction > 0.01 ? hist.progressFraction : 0.08,
                    wantMotionComic: histDecision.isMotionComic,
                    isAnime: histDecision.isAnime
                )
                if self.currentHomePostureSnapshot().isPad {
                    let cell = collectionView.dequeueReusableCell(
                        withReuseIdentifier: HomeBentoFeatureCell.reuseIdentifier,
                        for: indexPath
                    ) as! HomeBentoFeatureCell
                    cell.configure(with: model, showPlayGlyph: true)
                    return cell
                }
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: LandscapeCardCell.reuseIdentifier,
                    for: indexPath
                ) as! LandscapeCardCell
                cell.configure(with: model, showPlayGlyph: true)
                return cell

            case .radarVideo(let video):
                let sub = self.formattedCardSubtitle(for: video, siteName: "精选发现", mode: subtitleMode)
                let backdrop = CuratedDiscoveryService.backdropFor(video)
                let radarDecision = AnimeContextResolver.resolve(video: video)
                let radarRemarks = video.sanitizedRemarks
                let model = PosterCardModel(
                    id: "radar|\(video.id)",
                    title: video.title,
                    subtitle: sub,
                    badge: video.doubanScore.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil } ?? (radarRemarks.isEmpty ? nil : radarRemarks),
                    posterURL: backdrop.isEmpty ? video.poster : backdrop,
                    isPrivate: false,
                    year: video.year,
                    wantMotionComic: radarDecision.isMotionComic,
                    isAnime: radarDecision.isAnime
                )
                let radarSnapshot = self.currentHomePostureSnapshot()
                let radarMargin = MarcoSpacing.horizontalMargin(for: self.traitCollection)
                let radarUsableW = max(radarSnapshot.bounds.width - radarMargin * 2.0, 0.0)
                if radarSnapshot.isPad || (self.traitCollection.horizontalSizeClass == .regular && radarUsableW >= 680.0) {
                    let cell = collectionView.dequeueReusableCell(
                        withReuseIdentifier: HomeBentoFeatureCell.reuseIdentifier,
                        for: indexPath
                    ) as! HomeBentoFeatureCell
                    cell.configure(with: model, showPlayGlyph: false)
                    return cell
                }
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: LandscapeCardCell.reuseIdentifier,
                    for: indexPath
                ) as! LandscapeCardCell
                cell.configure(with: model, showPlayGlyph: false)
                return cell

            case .editorialCard(let spec), .studioCard(let spec):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: CuratedEditorialCardCell.reuseIdentifier,
                    for: indexPath
                ) as! CuratedEditorialCardCell
                let items = self.curatedItems(for: spec.presetId)
                cell.configure(
                    cardId: "\(spec.id)|\(spec.contentFingerprint)",
                    title: spec.title,
                    subtitle: spec.subtitle,
                    badge: spec.badge,
                    tint: Self.color(fromHex: spec.accentHex),
                    videos: items
                )
                return cell

            case .hotStreamVideo(let rank, let video):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: PosterCardCell.reuseIdentifier,
                    for: indexPath
                ) as! PosterCardCell
                let rating = video.doubanScore.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
                let sub = self.formattedCardSubtitle(for: video, siteName: "精选发现", mode: subtitleMode)
                let hotDecision = AnimeContextResolver.resolve(video: video)
                cell.configure(with: PosterCardModel(
                    id: "hot|\(video.id)",
                    title: video.title,
                    subtitle: sub,
                    badge: "TOP \(rank)",
                    rating: rating,
                    posterURL: video.poster,
                    isPrivate: false,
                    year: video.year,
                    wantMotionComic: hotDecision.isMotionComic,
                    isAnime: hotDecision.isAnime
                ))
                return cell

            case .moodCapsule(let spec):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: CuratedMoodCapsuleCell.reuseIdentifier,
                    for: indexPath
                ) as! CuratedMoodCapsuleCell
                cell.configure(
                    cardId: "\(spec.id)|\(spec.contentFingerprint)",
                    title: spec.title,
                    subtitle: spec.subtitle,
                    video: self.curatedItems(for: spec.presetId).first
                )
                return cell

            case .mosaicCard(let spec):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: CuratedMosaicCardCell.reuseIdentifier,
                    for: indexPath
                ) as! CuratedMosaicCardCell
                cell.configure(
                    cardId: "\(spec.id)|\(spec.contentFingerprint)",
                    title: spec.title,
                    subtitle: spec.subtitle,
                    videos: self.curatedItems(for: spec.presetId)
                )
                return cell

            case .categoryChip(_, let name, let selected):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeCategoryPillCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeCategoryPillCell
                cell.configure(title: name, selected: selected, isSecondary: false)
                return cell

            case .subCategoryChip(_, let name, let selected):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeCategoryPillCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeCategoryPillCell
                cell.configure(title: name, selected: selected, isSecondary: true)
                return cell

            case .subFilterChip(_, _, let name, let selected):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeCategoryPillCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeCategoryPillCell
                cell.configure(title: name, selected: selected, isSecondary: true)
                return cell

            case .filterTriggerChip(let activeCount):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeCategoryPillCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeCategoryPillCell
                cell.configure(
                    title: activeCount > 0 ? "筛选 · \(activeCount)" : "筛选",
                    selected: false,
                    symbolName: "line.horizontal.3.decrease",
                    accentActive: activeCount > 0
                )
                return cell

            case .gridVideo(let video):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: PosterCardCell.reuseIdentifier,
                    for: indexPath
                ) as! PosterCardCell
                let rating = video.doubanScore.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
                let sub = self.formattedCardSubtitle(for: video, siteName: activeSiteName, mode: subtitleMode)
                let gridDecision = AnimeContextResolver.resolve(video: video)
                let gridRemarks = video.sanitizedRemarks
                cell.configure(with: PosterCardModel(
                    id: "grid|\(video.id)",
                    title: video.title,
                    subtitle: sub,
                    badge: gridRemarks.isEmpty ? nil : gridRemarks,
                    rating: rating,
                    posterURL: video.poster,
                    headers: activeHeaders,
                    isPrivate: isPrivate,
                    year: video.year,
                    wantMotionComic: gridDecision.isMotionComic,
                    isAnime: gridDecision.isAnime
                ))
                return cell

            case .gridSkeleton:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeCatalogSkeletonCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeCatalogSkeletonCell
                cell.startPulseAnimation()
                return cell

            case .gridStatusCard(let title, let message, let isError):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: HomeCatalogStatusCardCell.reuseIdentifier,
                    for: indexPath
                ) as! HomeCatalogStatusCardCell
                cell.configure(title: title, message: message, isError: isError)
                cell.onRetry = { [weak self] in
                    guard let self = self else { return }
                    if !self.selectedCategoryId.isEmpty || !self.activeFilters.isEmpty {
                        self.loadCategory(categoryId: self.selectedCategoryId, filters: self.activeFilters, page: 1)
                    } else {
                        self.loadInitialData(isManualSelection: true)
                    }
                }
                cell.onSwitchSite = { [weak self] in
                    self?.presentSitePicker()
                }
                return cell
            }
        }

        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard let self = self else { return nil }
            if kind == HomeHeroPageIndicatorFooterView.elementKind {
                guard let footer = collectionView.dequeueReusableSupplementaryView(
                    ofKind: kind,
                    withReuseIdentifier: HomeHeroPageIndicatorFooterView.reuseIdentifier,
                    for: indexPath
                ) as? HomeHeroPageIndicatorFooterView else { return nil }
                let useLight = AmbientGlowView.shouldUseLightForeground(over: self.ambientGlowView.currentAtmosphericEdgeColor)
                footer.configure(
                    numberOfPages: self.heroSlides.count,
                    currentPage: self.activeHeroSlideIndex,
                    useLightInk: useLight,
                    alignment: self.heroPageIndicatorAlignment(for: self.currentHomePostureSnapshot())
                )
                footer.applyInkFadeProgress(self.currentBackdropFadeProgress, traitCollection: self.traitCollection)
                footer.onPageSelected = { [weak self] page in
                    self?.lastManualHeroSwipeAt = CACurrentMediaTime()
                    self?.scrollToHeroSlide(index: page, animated: true)
                }
                self.heroPageIndicatorView = footer
                return footer
            }

            guard kind == ShelfHeaderReusableView.elementKind,
                  let header = collectionView.dequeueReusableSupplementaryView(
                      ofKind: kind,
                      withReuseIdentifier: ShelfHeaderReusableView.reuseIdentifier,
                      for: indexPath
                  ) as? ShelfHeaderReusableView
            else { return nil }

            let sections = self.dataSource.snapshot().sectionIdentifiers
            guard indexPath.section < sections.count else { return header }
            switch sections[indexPath.section] {
            case .mountedLibraries:
                let count = self.store.mountedMediaLibraries().count
                let manageAction = UIAction(
                    title: "管理资源库",
                    image: UIImage(systemName: "folder.badge.plus")
                ) { [weak self] _ in
                    guard let self = self else { return }
                    MarcoHaptics.selection()
                    AddResourceLibraryViewController.presentSheet(from: self, store: self.store)
                }
                let reorderAction = UIAction(
                    title: "调整首页板块顺序",
                    image: UIImage(systemName: "arrow.up.arrow.down")
                ) { [weak self] _ in
                    guard let self = self else { return }
                    MarcoHaptics.selection()
                    let orderVC = HomeSectionsOrderViewController(store: self.store)
                    if let nav = self.navigationController {
                        nav.pushViewController(orderVC, animated: true)
                    } else {
                        HomeSectionsOrderViewController.presentSheet(from: self, store: self.store)
                    }
                }
                let hideAction = UIAction(
                    title: "在首页隐藏此板块",
                    image: UIImage(systemName: "eye.slash"),
                    attributes: .destructive
                ) { [weak self] _ in
                    guard let self = self else { return }
                    MarcoHaptics.warning()
                    self.store.savePlaybackPreferences { $0.setMountedLibrariesVisibleOnHome(false) }
                }
                let menu = UIMenu(title: "", children: [manageAction, reorderAction, hideAction])
                header.configure(
                    title: "我的资源库",
                    subtitle: "已挂载 \(count) 个媒体服务器 / NAS / 网盘",
                    actionTitle: "管理",
                    menu: menu
                )
            case .continueWatching:
                header.configure(title: "继续观看", subtitle: "从上次中断的位置无缝续播", actionTitle: "我的") { [weak self] in
                    self?.marcoRootCoordinator?.selectSection(.library)
                }
            case .curatedWidescreenRadar:
                header.configure(title: "光影风向标", subtitle: "宽银幕雷达 · 院线热映与近期飙升", actionTitle: "查看全部") { [weak self, weak header] in
                    self?.openCuratedWall(
                        presetId: "weekly_trending",
                        title: "光影风向标",
                        sourceViewProvider: { [weak header] in header }
                    )
                }
            case .curatedEditorialPicks:
                header.configure(title: "口碑严选", subtitle: "月度策划 · 影迷必刷主题特辑", actionTitle: "查看全部") { [weak self, weak header] in
                    self?.openCuratedWall(
                        presetId: "douban_top",
                        title: "口碑严选",
                        sourceViewProvider: { [weak header] in header }
                    )
                }
            case .curatedHotStream:
                header.configure(title: "热播剧影榜", subtitle: "近期国内热门 · 口碑新剧与热播流", actionTitle: "查看全部") { [weak self, weak header] in
                    self?.openCuratedWall(
                        presetId: "cn_hot",
                        title: "热播剧影榜",
                        sourceViewProvider: { [weak header] in header }
                    )
                }
            case .curatedMoodCapsules:
                header.configure(title: "心情胶囊", subtitle: "按当下观影灵感探索片单", actionTitle: "查看全部") { [weak self, weak header] in
                    self?.openStudioRibbonHelix(
                        presetId: "disney",
                        title: "制片厂画廊",
                        subtitle: "迪士尼 · 漫威 · DC",
                        sourceViewProvider: { [weak header] in header }
                    )
                }
            case .curatedStudioGalleries:
                header.configure(title: "制片厂画廊", subtitle: "影业档案室 · 经典厂牌巡礼", actionTitle: "查看全部") { [weak self, weak header] in
                    self?.openStudioRibbonHelix(
                        presetId: "marvel",
                        title: "制片厂画廊",
                        subtitle: "影业档案室 · 经典厂牌巡礼",
                        sourceViewProvider: { [weak header] in header }
                    )
                }
            case .curatedPosterMosaics:
                header.configure(title: "精选海报墙", subtitle: "口碑典藏馆 · 全球高分片单合集", actionTitle: "查看全部") { [weak self, weak header] in
                    self?.openCuratedWall(
                        presetId: "rotten_tomatoes",
                        title: "精选海报墙",
                        sourceViewProvider: { [weak header] in header }
                    )
                }
            case .categoryFilterBar, .sourceUpdatesGrid:
                let sanitized = CatalogFilterSheetViewController.sanitizeCategories(self.categories)
                let topId = CatalogCategoryHierarchy.activeTopLevelCategoryId(for: self.selectedCategoryId, in: sanitized)
                let headerTitle: String
                if !topId.isEmpty {
                    let topName = sanitized.first(where: { $0.id == topId })?.name
                        ?? self.categories.first(where: { $0.id == topId })?.name
                        ?? "片源最新更新"
                    if !self.selectedCategoryId.isEmpty && self.selectedCategoryId != topId,
                       let childName = sanitized.first(where: { $0.id == self.selectedCategoryId })?.name
                    {
                        headerTitle = "\(topName) · \(childName)"
                    } else {
                        headerTitle = topName
                    }
                } else {
                    headerTitle = "片源最新更新"
                }
                header.configure(title: headerTitle, subtitle: self.store.activeSite?.name)
            default:
                header.configure(title: "")
            }
            self.applyBackdropInk(to: header, fadeProgress: self.currentBackdropFadeProgress)
            return header
        }
    }

    // MARK: - UICollectionViewDataSourcePrefetching

    public func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        let activeHeaders = store.activeSite?.headers ?? [:]
        let isPrivate = store.activeSite?.isEffectivelyPrivate ?? false
        for indexPath in indexPaths {
            guard let item = dataSource.itemIdentifier(for: indexPath) else { continue }
            switch item {
            case .heroSlide(_, _, let video):
                let isCurated = heroSlidesAreCuratedFallback || video.id.hasPrefix("curated:")
                let heroPrefetchDim: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 2800 : 2600
                let decision = AnimeContextResolver.resolve(video: video)
                PosterImageLoader.shared.prefetch(
                    urlString: video.poster,
                    headers: isCurated ? [:] : activeHeaders,
                    isPrivate: isCurated ? false : isPrivate,
                    title: video.title,
                    year: video.year,
                    preferHighRes: true,
                    maxPixelDimension: heroPrefetchDim,
                    preferPortrait: self.isPortraitHeroLayout,
                    wantMotionComic: decision.isMotionComic,
                    isAnime: decision.isAnime
                )
            case .history(let hist):
                let decision = AnimeContextResolver.resolve(title: hist.title)
                PosterImageLoader.shared.prefetch(
                    urlString: hist.poster,
                    headers: store.headers(forSiteKey: hist.site),
                    isPrivate: store.config.isPrivateSiteKey(hist.site),
                    title: hist.title,
                    maxPixelDimension: 960,
                    wantMotionComic: decision.isMotionComic,
                    isAnime: decision.isAnime
                )
            case .radarVideo(let video):
                let backdrop = CuratedDiscoveryService.backdropFor(video)
                let decision = AnimeContextResolver.resolve(video: video)
                PosterImageLoader.shared.prefetch(
                    urlString: backdrop.isEmpty ? video.poster : backdrop,
                    isPrivate: false,
                    title: video.title,
                    year: video.year,
                    maxPixelDimension: 960,
                    preferPortrait: false,
                    wantMotionComic: decision.isMotionComic,
                    isAnime: decision.isAnime
                )
            case .hotStreamVideo(_, let video):
                let decision = AnimeContextResolver.resolve(video: video)
                PosterImageLoader.shared.prefetch(
                    urlString: video.poster,
                    isPrivate: false,
                    title: video.title,
                    year: video.year,
                    maxPixelDimension: 720,
                    wantMotionComic: decision.isMotionComic,
                    isAnime: decision.isAnime
                )
            case .gridVideo(let video):
                let decision = AnimeContextResolver.resolve(video: video)
                PosterImageLoader.shared.prefetch(
                    urlString: video.poster,
                    headers: activeHeaders,
                    isPrivate: isPrivate,
                    title: video.title,
                    year: video.year,
                    maxPixelDimension: 720,
                    wantMotionComic: decision.isMotionComic,
                    isAnime: decision.isAnime
                )
            case .editorialCard(let spec), .studioCard(let spec):
                for v in curatedItems(for: spec.presetId).prefix(2) {
                    let decision = AnimeContextResolver.resolve(video: v)
                    PosterImageLoader.shared.prefetch(
                        urlString: v.poster,
                        isPrivate: false,
                        title: v.title,
                        year: v.year,
                        maxPixelDimension: 360,
                        wantMotionComic: decision.isMotionComic,
                        isAnime: decision.isAnime
                    )
                }
            case .moodCapsule(let spec):
                if let v = curatedItems(for: spec.presetId).first {
                    let decision = AnimeContextResolver.resolve(video: v)
                    PosterImageLoader.shared.prefetch(
                        urlString: v.poster,
                        isPrivate: false,
                        title: v.title,
                        year: v.year,
                        maxPixelDimension: 240,
                        wantMotionComic: decision.isMotionComic,
                        isAnime: decision.isAnime
                    )
                }
            case .mosaicCard(let spec):
                for v in curatedItems(for: spec.presetId).prefix(3) {
                    let decision = AnimeContextResolver.resolve(video: v)
                    PosterImageLoader.shared.prefetch(
                        urlString: v.poster,
                        isPrivate: false,
                        title: v.title,
                        year: v.year,
                        maxPixelDimension: 320,
                        wantMotionComic: decision.isMotionComic,
                        isAnime: decision.isAnime
                    )
                }
            case .emptySource, .mountedLibrary, .addMountedLibraryTrigger, .categoryChip, .subCategoryChip, .subFilterChip, .filterTriggerChip, .gridSkeleton, .gridStatusCard:
                break
            }
        }
    }

    public func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        let activeHeaders = store.activeSite?.headers ?? [:]
        let isPrivate = store.activeSite?.isEffectivelyPrivate ?? false
        let heroPrefetchDim: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 2800 : 2600
        for indexPath in indexPaths {
            guard let item = dataSource.itemIdentifier(for: indexPath) else { continue }
            switch item {
            case .heroSlide(_, _, let video):
                let isCurated = heroSlidesAreCuratedFallback || video.id.hasPrefix("curated:")
                PosterImageLoader.shared.cancelPrefetch(
                    urlString: video.poster,
                    headers: isCurated ? [:] : activeHeaders,
                    isPrivate: isCurated ? false : isPrivate,
                    preferHighRes: true,
                    maxPixelDimension: heroPrefetchDim
                )
            case .history(let hist):
                PosterImageLoader.shared.cancelPrefetch(
                    urlString: hist.poster,
                    headers: store.headers(forSiteKey: hist.site),
                    isPrivate: store.config.isPrivateSiteKey(hist.site)
                )
            case .radarVideo(let video):
                let backdrop = CuratedDiscoveryService.backdropFor(video)
                PosterImageLoader.shared.cancelPrefetch(
                    urlString: backdrop.isEmpty ? video.poster : backdrop,
                    isPrivate: false
                )
            case .hotStreamVideo(_, let video):
                PosterImageLoader.shared.cancelPrefetch(urlString: video.poster, isPrivate: false)
            case .gridVideo(let video):
                PosterImageLoader.shared.cancelPrefetch(
                    urlString: video.poster,
                    headers: activeHeaders,
                    isPrivate: isPrivate
                )
            default:
                break
            }
        }
    }

    // MARK: - Hero Orthogonal Paging, Cinema Backdrop Blend, Horizontal Parallax & Silent Enrichment

    private static let defaultCinemaSlideColor = UIColor(hue: 0.60, saturation: 0.46, brightness: 0.21, alpha: 1.0)

    private func handleHeroOrthogonalScroll(
        visibleItems: [NSCollectionLayoutVisibleItem],
        offsetX: CGFloat,
        pageWidth: CGFloat
    ) {
        let width = max(pageWidth, collectionView.bounds.width, 1.0)
        guard width > 1, !heroSlides.isEmpty else { return }

        lastHeroHorizontalOffsetX = offsetX
        lastHeroPageWidth = width
        let visibleCenterX = offsetX + width * 0.5

        var centerXByIndexPath: [IndexPath: CGFloat] = [:]
        for layoutItem in visibleItems where layoutItem.representedElementCategory == .cell {
            centerXByIndexPath[layoutItem.indexPath] = layoutItem.center.x
        }

        // Pure-GPU 3-plane parallax across visible Hero slides (NEVER mutates constraints)
        for cell in collectionView.visibleCells {
            guard let heroCell = cell as? HomeHeroSlideCell,
                  let ip = collectionView.indexPath(for: heroCell)
            else { continue }
            let itemCenterX = centerXByIndexPath[ip] ?? ((CGFloat(ip.item) + 0.5) * width)
            let clampedRel = max(-width, min(width, itemCenterX - visibleCenterX))
            heroCell.applyThreePlaneParallax(
                horizontalRelativeOffset: clampedRel,
                containerWidth: width,
                verticalScrollOffset: currentVerticalScrollOffset,
                tilt: currentHeroTiltOffset
            )
        }

        guard heroSlides.count > 1 else { return }
        let rawPage = offsetX / width
        let clamped = min(max(rawPage, 0), CGFloat(heroSlides.count - 1))
        let lower = Int(floor(clamped))
        let upper = min(lower + 1, heroSlides.count - 1)
        let frac = clamped - CGFloat(lower)
        let nearest = min(max(Int(round(clamped)), 0), heroSlides.count - 1)

        heroPageIndicatorView?.updateCurrentPage(nearest)

        if frac > 0.005 && frac < 0.995 {
            lastManualHeroSwipeAt = CACurrentMediaTime()
            handleHeroHorizontalSwipe(fromIndex: lower, toIndex: upper, progress: frac)
            if nearest != lastPrefetchedHeroSlideIndex {
                prefetchAdjacentHeroSlides(around: nearest)
            }
        } else if nearest != activeHeroSlideIndex {
            handleActiveHeroSlideChanged(index: nearest)
        }
    }

    private func pushHeroThreePlaneParallaxToVisibleCells() {
        guard collectionView != nil else { return }
        let width = max(lastHeroPageWidth, collectionView.bounds.width, 1.0)
        for cell in collectionView.visibleCells {
            guard let heroCell = cell as? HomeHeroSlideCell else { continue }
            heroCell.applyThreePlaneParallax(
                horizontalRelativeOffset: heroCell.currentHorizontalRel,
                containerWidth: width,
                verticalScrollOffset: currentVerticalScrollOffset,
                tilt: currentHeroTiltOffset
            )
        }
    }

    private func prefetchAdjacentHeroSlides(around index: Int) {
        let count = heroSlides.count
        guard count > 1, hasActiveHero else { return }
        lastPrefetchedHeroSlideIndex = index
        lastPrefetchedHeroVersion = heroDataVersion

        let isPrivateSite = store.activeSite?.isEffectivelyPrivate ?? false
        let aspectSpec = currentHeroArtworkAspectSpec()
        let preferPortrait = aspectSpec.preferPortrait
        let tmdbKey = cachedTmdbApiKey
        var prefetchedIndices = Set<Int>([index])

        for offset in [1, 2] {
            let targetIndex = (index + offset) % count
            guard targetIndex >= 0,
                  targetIndex < count,
                  prefetchedIndices.insert(targetIndex).inserted
            else { continue }
            let item = heroSlides[targetIndex]
            let slideIsCurated = heroSlidesAreCuratedFallback || item.id.hasPrefix("curated:")
            let effectivePrivate = slideIsCurated ? false : isPrivateSite
            guard !effectivePrivate else { continue }
            let cleanTitle = CanonicalTitleCleaner.clean(item.title)
            guard !cleanTitle.isEmpty else { continue }
            let cleanYear = CanonicalTitleCleaner.extractYear(from: item.title, fallbackYear: item.year)
            let rawBackdrop = item.backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedPoster = item.poster.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanBackdrop: String? = (!rawBackdrop.isEmpty && rawBackdrop != trimmedPoster) ? rawBackdrop : nil
            let animeDecision = AnimeContextResolver.resolve(video: item)
            PosterImageLoader.shared.prefetchTextlessKeyArtAndLogo(
                title: cleanTitle,
                year: cleanYear,
                preferPortrait: preferPortrait,
                tmdbApiKey: tmdbKey,
                videoId: item.id,
                videoBackdropUrl: cleanBackdrop,
                videoArea: item.area,
                videoTag: item.tag,
                hasOriginalPoster: !trimmedPoster.isEmpty,
                wantMotionComic: animeDecision.isMotionComic,
                isAnime: animeDecision.isAnime,
                targetAspectRatio: aspectSpec.targetAspectRatio
            )
        }
    }

    private func handleHeroSlideDominantColor(videoId: String, color: UIColor) {
        dominantColorByVideoId[videoId] = color
        if activeHeroSlideIndex < heroSlides.count && heroSlides[activeHeroSlideIndex].id == videoId {
            ambientGlowView.setDominantColor(color, animated: true)
            updateHeroPageIndicatorPolarity()
        }
    }

    private func handleHeroHorizontalSwipe(fromIndex: Int, toIndex: Int, progress: CGFloat) {
        guard fromIndex < heroSlides.count, toIndex < heroSlides.count else { return }
        let c1 = dominantColorByVideoId[heroSlides[fromIndex].id] ?? Self.defaultCinemaSlideColor
        let c2 = dominantColorByVideoId[heroSlides[toIndex].id] ?? Self.defaultCinemaSlideColor
        ambientGlowView.setBlendedColor(from: c1, to: c2, progress: progress)
        updateHeroPageIndicatorPolarity()
    }

    private func handleActiveHeroSlideChanged(index: Int) {
        activeHeroSlideIndex = index
        heroPageIndicatorView?.updateCurrentPage(index)
        prefetchAdjacentHeroSlides(around: index)
        guard index < heroSlides.count else { return }
        if let cached = dominantColorByVideoId[heroSlides[index].id] {
            ambientGlowView.setDominantColor(cached, animated: true)
            updateHeroPageIndicatorPolarity()
        }
    }

    private func updateHeroPageIndicatorPolarity() {
        heroPageIndicatorView?.applyInkFadeProgress(currentBackdropFadeProgress, traitCollection: traitCollection)
    }

    private func syncRexAtmosphereConfiguration() {
        let prefs = store.storage.preferences()
        // Never hide ambientGlowView even when ambientGlowEnabled == false; full-screen cinema backdrop
        // always provides the seamless Hero atmosphere and fades out cleanly on vertical scroll.
        ambientGlowView.isHidden = false
        if hasActiveHero {
            ambientGlowView.intensityMultiplier = 1.0
            ambientGlowView.configureFullScreenCinemaBackdrop(
                fadeSpan: cinemaBackdropFadeSpan,
                animated: false
            )
            let effectiveOffsetY = collectionView.contentOffset.y + collectionView.contentInset.top
            let fadeProgress = ambientGlowView.updateCinemaBackdropScrollOffset(effectiveOffsetY)
            currentBackdropFadeProgress = fadeProgress
        } else {
            ambientGlowView.intensityMultiplier = prefs.ambientGlowEnabled ? 1.0 : 0.0
            ambientGlowView.configureRexAtmosphere(heroHeight: 0, animated: false)
            currentBackdropFadeProgress = 1.0
        }
    }

    private func restartHeroAutoScrollTimer() {
        stopHeroAutoScrollTimer()
        guard isHomeScreenVisible,
              hasActiveHero,
              heroSlides.count > 1,
              !UIAccessibility.isReduceMotionEnabled
        else { return }

        heroAutoScrollTimer = Timer.scheduledTimer(withTimeInterval: 6.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.advanceHeroSlideIfAppropriate()
            }
        }
    }

    private func stopHeroAutoScrollTimer() {
        heroAutoScrollTimer?.invalidate()
        heroAutoScrollTimer = nil
    }

    private func advanceHeroSlideIfAppropriate() {
        guard isHomeScreenVisible,
              hasActiveHero,
              heroSlides.count > 1,
              !UIAccessibility.isReduceMotionEnabled,
              collectionView.contentOffset.y <= 8,
              !collectionView.isDragging,
              !collectionView.isTracking,
              !collectionView.isDecelerating,
              (CACurrentMediaTime() - lastManualHeroSwipeAt) > 4.5
        else { return }

        let sections = dataSource.snapshot().sectionIdentifiers
        guard let heroSectionIdx = sections.firstIndex(of: .hero) else { return }
        let count = collectionView.numberOfItems(inSection: heroSectionIdx)
        guard count > 1 else { return }

        let next = (activeHeroSlideIndex + 1) % count
        scrollToHeroSlide(index: next, animated: true)
    }

    private func scrollToHeroSlide(index: Int, animated: Bool) {
        let sections = dataSource.snapshot().sectionIdentifiers
        guard let heroSectionIdx = sections.firstIndex(of: .hero) else { return }
        let count = collectionView.numberOfItems(inSection: heroSectionIdx)
        guard index >= 0 && index < count else { return }

        collectionView.scrollToItem(
            at: IndexPath(item: index, section: heroSectionIdx),
            at: .left,
            animated: animated
        )
        handleActiveHeroSlideChanged(index: index)
    }

    // MARK: - Zero-Delay Concurrent Hero Douban Fast Metadata Enrichment (Top 6 Slides)

    private func enrichHeroSlidesMetadataIfNeeded() {
        guard !store.isSimulatorDemoMode, hasActiveHero, !heroSlides.isEmpty else { return }

        let isCuratedFallback = heroSlidesAreCuratedFallback
        let activeSite = store.activeSite
        if !isCuratedFallback, activeSite?.isEffectivelyPrivate == true {
            return
        }

        let scopePrefix = isCuratedFallback ? "curated" : (activeSite?.key ?? "curated")
        // Enrich all top 6 Hero slides once per scope (even if CMS already filled year/area/actor)
        // so alias titles (`被杀的那天` -> `诱拐之日`, `神之乐团` -> `神的乐团`) and foreign original
        // titles (`后室` -> `Backrooms`) are resolved at t = 0ms for ClearLogo + HD poster matching.
        let candidates = Array(heroSlides.prefix(6)).filter { video in
            let dedupKey = "\(scopePrefix)|\(video.id)"
            return !enrichedHeroVideoKeys.contains(dedupKey)
        }
        guard !candidates.isEmpty else { return }

        for v in candidates {
            enrichedHeroVideoKeys.insert("\(scopePrefix)|\(v.id)")
        }

        let expectedSiteKey = activeSite?.key
        let activeIsPrivate = activeSite?.isEffectivelyPrivate == true
        let session = heroEnrichmentSession

        heroEnrichmentTask?.cancel()
        heroEnrichmentTask = Task { [weak self] in
            guard !Task.isCancelled, let self = self else { return }
            await withTaskGroup(of: Void.self) { group in
                for slide in candidates {
                    group.addTask { [weak self] in
                        guard !Task.isCancelled, let self = self else { return }
                        let slideIsCurated = isCuratedFallback || slide.id.hasPrefix("curated:")
                        if !slideIsCurated && activeIsPrivate {
                            return
                        }
                        var subjectIdHint: String?
                        if slide.id.hasPrefix("curated:") {
                            let tail = slide.id.components(separatedBy: ":").last ?? ""
                            if !tail.isEmpty && tail.allSatisfy(\.isNumber) {
                                subjectIdHint = tail
                            }
                        }

                        guard let doubanMeta = await StylizedTitleLogoService.resolveDoubanFastMetadata(
                            title: slide.title,
                            year: slide.year,
                            subjectIdHint: subjectIdHint,
                            session: session
                        ), !Task.isCancelled else {
                            return
                        }

                        let enrichedPatch = CmsVideo(
                            id: slide.id,
                            title: slide.title,
                            poster: doubanMeta.hdPosterUrl,
                            year: doubanMeta.year,
                            area: doubanMeta.area,
                            actor: doubanMeta.actors,
                            director: doubanMeta.directors,
                            description: doubanMeta.intro,
                            tag: doubanMeta.genres,
                            doubanScore: doubanMeta.rating
                        )
                        let updatedVideo = Self.mergeEnrichedHeroVideo(base: slide, enriched: enrichedPatch)
                        await MainActor.run { [weak self] in
                            guard let self = self, self.store.activeSite?.key == expectedSiteKey else { return }
                            self.applyEnrichedHeroVideoInPlace(updatedVideo, doubanMeta: doubanMeta)
                        }
                    }
                }
            }
        }
    }

    private func applyEnrichedHeroVideoInPlace(
        _ updated: CmsVideo,
        doubanMeta: StylizedTitleLogoService.DoubanFastMetadataResult? = nil
    ) {
        if let meta = doubanMeta {
            enrichedHeroDoubanMetaById[updated.id] = meta
        }
        if let idx = heroSlides.firstIndex(where: { $0.id == updated.id }) {
            heroSlides[idx] = Self.mergeEnrichedHeroVideo(base: heroSlides[idx], enriched: updated)
        }
        if let sIdx = siteHeroSlides.firstIndex(where: { $0.id == updated.id }) {
            siteHeroSlides[sIdx] = Self.mergeEnrichedHeroVideo(base: siteHeroSlides[sIdx], enriched: updated)
        }
        if let cIdx = catalogVideos.firstIndex(where: { $0.id == updated.id }) {
            catalogVideos[cIdx] = Self.mergeEnrichedHeroVideo(base: catalogVideos[cIdx], enriched: updated)
        }
        for cell in collectionView.visibleCells {
            if let heroCell = cell as? HomeHeroSlideCell, heroCell.currentHeroVideoId == updated.id {
                let latest = heroSlides.first(where: { $0.id == updated.id }) ?? updated
                heroCell.updateEnrichedMetadata(video: latest, doubanMeta: doubanMeta)
            }
        }
    }

    private static func mergeEnrichedHeroVideo(base: CmsVideo, enriched: CmsVideo) -> CmsVideo {
        var merged = base
        if merged.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !enriched.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            merged.poster = enriched.poster
        }
        if merged.year.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !enriched.year.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            merged.year = enriched.year
        }
        if merged.area.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !enriched.area.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            merged.area = enriched.area
        }
        if merged.tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !enriched.tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            merged.tag = enriched.tag
        }
        if merged.director.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !enriched.director.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            merged.director = enriched.director
        }
        if merged.actor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !enriched.actor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            merged.actor = enriched.actor
        }
        let baseDesc = merged.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let enrichedDesc = enriched.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseLooksLikeCardSub = baseDesc.contains(" / ") && baseDesc.components(separatedBy: "/").count >= 3
        if (baseDesc.isEmpty || baseLooksLikeCardSub), !enrichedDesc.isEmpty {
            merged.description = enrichedDesc
        }
        if merged.doubanScore == nil, let score = enriched.doubanScore, score > 0 {
            merged.doubanScore = score
        }
        if merged.lines.isEmpty && !enriched.lines.isEmpty {
            merged.lines = enriched.lines
        }
        return merged
    }

    // MARK: - Store Observation & Data Loading

    private func observeStore() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleStoreChanged), name: .marcoStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleSiteChanged), name: .marcoSiteDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStoreChanged), name: .marcoPrivacyDidChange, object: nil)
        networkObserver = nc.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.rotateHeroEnrichmentSession()
                self.reloadVisibleArtworkIfNeeded(forceRestartInFlight: true)
                if self.viewIfLoaded?.window != nil,
                   case .failed = self.catalogLoadState,
                   !self.isHomeFetchInFlight
                {
                    self.loadInitialData()
                }
            }
        }
        artworkResolveObserver = nc.addObserver(
            forName: .marcoPosterArtworkDidResolve,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded, self.view.window != nil else { return }
                self.scheduleVisibleArtworkReloadIfNeeded()
            }
        }
        nc.addObserver(self, selector: #selector(handleDevicePostureDidChange), name: .marcoDevicePostureDidChange, object: nil)
    }

    @objc private func handleDevicePostureDidChange() {
        guard isViewLoaded, view.window != nil else { return }
        let width = max(view.bounds.width, 1.0)
        lastLayoutHeroHeight = heroHeightForCurrentTraits
        lastHeroPageWidth = width
        lastHeroHorizontalOffsetX = CGFloat(activeHeroSlideIndex) * width
        applyDuoSplitStageLayoutIfNeeded(targetSize: nil)
        updateCollectionInsets()
        updateBrandTitleVisibility()
        updateFloatingHeaderControls()
        heroPageIndicatorView?.updateAlignment(heroPageIndicatorAlignment(for: currentHomePostureSnapshot()))
        realignVisibleHeroCellsAfterWidthChange(targetWidth: width, scrollToActiveSlide: false)
        refreshVisibleHeroArtworkIfAspectBucketChanged(viewportSize: nil)
        collectionView?.collectionViewLayout.invalidateLayout()
        view.setNeedsLayout()
    }

    private func scheduleVisibleArtworkReloadIfNeeded() {
        guard !isArtworkResolveReloadPending else { return }
        isArtworkResolveReloadPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.isArtworkResolveReloadPending = false
            guard self.isViewLoaded, self.view.window != nil else { return }
            self.reloadVisibleArtworkIfNeeded()
        }
    }

    private func reloadVisibleArtworkIfNeeded(forceRestartInFlight: Bool = false) {
        guard !isReloadingVisibleArtwork else { return }
        isReloadingVisibleArtwork = true
        defer { isReloadingVisibleArtwork = false }
        if isDuoSplitStageActive {
            duoSplitHeroSlideView.reloadArtworkIfNeeded(forceRestartInFlight: forceRestartInFlight)
        }
        guard let cv = collectionView else { return }
        for cell in cv.visibleCells {
            if let posterCell = cell as? PosterCardCell {
                posterCell.reloadArtworkIfNeeded()
            } else if let landscapeCell = cell as? LandscapeCardCell {
                landscapeCell.reloadArtworkIfNeeded()
            } else if let heroCell = cell as? HomeHeroSlideCell {
                heroCell.reloadArtworkIfNeeded(forceRestartInFlight: forceRestartInFlight)
            }
        }
    }

    private func syncTmdbConfigurationChangesIfNeeded() {
        let currentTmdbKey = store.storage.tmdbApiKey()
        let currentTmdbMirrors = "\(store.storage.tmdbApiMirror())|\(store.storage.tmdbImageMirror())"
        cachedTmdbApiKey = currentTmdbKey
        if currentTmdbKey != lastAppliedTmdbApiKey || currentTmdbMirrors != lastAppliedTmdbMirrors {
            lastAppliedTmdbApiKey = currentTmdbKey
            lastAppliedTmdbMirrors = currentTmdbMirrors
            TmdbNetworkCoordinator.shared.resetCircuitBreakers()
            StylizedTitleLogoService.shared.clearAllCaches()
            CinemaDepthTitleView.clearAllDecodedLogoCaches()
            PosterImageLoader.shared.clearTransientFailureCachesForRefresh()
            heroDataVersion &+= 1
        }
    }

    @objc private func handleStoreChanged() {
        syncTmdbConfigurationChangesIfNeeded()

        if viewIfLoaded?.window == nil {
            needsStateRefreshWhenVisible = true
            return
        }

        needsStateRefreshWhenVisible = false
        performStoreStateRefresh()
    }

    private func performStoreStateRefresh() {
        guard dataSource != nil else {
            needsStateRefreshWhenVisible = true
            return
        }
        let prefs = store.storage.preferences()
        let densityChanged = prefs.gridDensity != lastAppliedGridDensity
        let subtitleModeChanged = prefs.cardSubtitleMode != lastAppliedCardSubtitleMode
        if densityChanged || subtitleModeChanged {
            lastAppliedGridDensity = prefs.gridDensity
            lastAppliedCardSubtitleMode = prefs.cardSubtitleMode
            collectionView?.collectionViewLayout.invalidateLayout()
        }

        let currentSiteKey = store.activeSite?.key
        let siteKeyChanged = (currentSiteKey != lastLoadedSiteKey)
        updateFloatingHeaderControls()
        brandHeaderView.refreshState()
        watchHistory = store.visibleWatchHistory()

        let shouldKickInitialLoad: Bool
        if siteKeyChanged {
            shouldKickInitialLoad = true
        } else if catalogVideos.isEmpty,
                  let key = currentSiteKey,
                  !isHomeFetchInFlight,
                  attemptedInitialLoadSiteKey != key
        {
            shouldKickInitialLoad = true
        } else {
            shouldKickInitialLoad = false
        }

        if shouldKickInitialLoad {
            selectedCategoryId = ""
            activeFilters.removeAll()
            loadInitialData()
        } else {
            applySnapshot()
            if subtitleModeChanged {
                var reloadSnap = dataSource.snapshot()
                let posterSections = reloadSnap.sectionIdentifiers.filter {
                    $0 == .sourceUpdatesGrid || $0 == .curatedHotStream || $0 == .curatedWidescreenRadar
                }
                if !posterSections.isEmpty {
                    reloadSnap.reloadSections(posterSections)
                    dataSource.apply(reloadSnap, animatingDifferences: false)
                }
            }
        }
    }

    @objc private func handleSiteChanged() {
        guard dataSource != nil else {
            needsStateRefreshWhenVisible = true
            return
        }
        loadTask?.cancel()
        heroEnrichmentTask?.cancel()
        studioLogoPrewarmTask?.cancel()
        enrichedHeroVideoKeys.removeAll()
        enrichedHeroDoubanMetaById.removeAll()
        StylizedTitleLogoService.shared.resetTransientStateForSiteChangeOrRefresh()
        PosterImageLoader.shared.clearTransientFailureCachesForRefresh()
        if !store.isSimulatorDemoMode {
            store.cmsClient.abortInFlightScriptHosts(resetRuntimePools: false)
        }
        updateFloatingHeaderControls()
        let nextSiteKey = store.activeSite?.key
        if let nextSiteKey = nextSiteKey {
            lastManuallySelectedSiteKey = nextSiteKey
            if nextSiteKey == lastLoadedSiteKey && isHomeFetchInFlight {
                return
            }
        }
        selectedCategoryId = ""
        activeFilters.removeAll()
        catalogVideos = []
        loadInitialData(isManualSelection: true)
    }

    private func hydrateCuratedDiscovery(forceRefresh: Bool) {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            let demo = SimulatorDemoFixtures.videos
            for (idx, spec) in CuratedDiscoveryService.modules.enumerated() {
                let shift = idx % max(demo.count, 1)
                curatedItemsByModule[spec.id] = Array(demo.dropFirst(shift) + demo.prefix(shift))
            }
            return
        }
        #endif

        _ = CuratedDiscoveryService.warmFromDisk()
        for spec in CuratedDiscoveryService.modules {
            curatedItemsByModule[spec.id] = CuratedDiscoveryService.peekModule(spec)
        }

        curatedTask?.cancel()
        curatedTask = Task { [weak self] in
            let fetched = await CuratedDiscoveryService.refreshAllModules(
                forceRefresh: forceRefresh,
                onWaveCompleted: { [weak self] _, waveModules in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        var changed = false
                        var trendingChanged = false
                        for mod in waveModules where !mod.items.isEmpty {
                            self.curatedItemsByModule[mod.id] = mod.items
                            changed = true
                            if mod.id == "weekly_trending" {
                                trendingChanged = true
                            }
                        }
                        if trendingChanged && self.siteHeroSlides.isEmpty {
                            self.heroDataVersion &+= 1
                        }
                        if changed {
                            self.applySnapshot()
                        }
                    }
                }
            )
            await MainActor.run { [weak self] in
                guard let self = self, !Task.isCancelled else { return }
                var trendingChanged = false
                for mod in fetched where !mod.items.isEmpty {
                    self.curatedItemsByModule[mod.id] = mod.items
                    if mod.id == "weekly_trending" {
                        trendingChanged = true
                    }
                }
                if trendingChanged && self.siteHeroSlides.isEmpty {
                    self.heroDataVersion &+= 1
                }
                self.applySnapshot()
            }
        }
    }

    private func curatedItems(for moduleId: String) -> [CmsVideo] {
        if let hit = curatedItemsByModule[moduleId], !hit.isEmpty {
            return hit
        }
        return CuratedDiscoveryService.modules.first(where: { $0.id == moduleId })?.seedItems ?? []
    }

    private func curatedContentFingerprint(for moduleId: String) -> Int {
        let items = curatedItems(for: moduleId)
        var hasher = Hasher()
        hasher.combine(items.count)
        for v in items.prefix(3) {
            hasher.combine(v.id)
            hasher.combine(v.poster)
        }
        return hasher.finalize()
    }

    private nonisolated static func runWithUiTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let gate = HomeTimeoutRaceGate<T>()
        let nanos = UInt64(max(seconds, 0.2) * 1_000_000_000)

        let workTask = Task<Void, Never> {
            do {
                let value = try await operation()
                gate.complete(.success(value))
            } catch {
                gate.complete(.failure(error))
            }
        }
        let timerTask = Task<Void, Never> {
            try? await Task.sleep(nanoseconds: nanos)
            if !Task.isCancelled {
                workTask.cancel()
                gate.complete(.failure(HomeUiTimeoutError.timedOut))
            }
        }

        defer {
            timerTask.cancel()
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                gate.install(continuation)
            }
        } onCancel: {
            workTask.cancel()
            timerTask.cancel()
            gate.complete(.failure(CancellationError()))
        }
    }

    private nonisolated static func probeFallbackSites(
        candidates: [CmsSite],
        cmsClient: CmsClient,
        storage: IOSStorageManager,
        timeoutSeconds: Double = 3.0
    ) async -> FallbackProbeWinner? {
        guard !candidates.isEmpty else { return nil }
        let boundedTimeout = max(0.8, timeoutSeconds)
        return await withTaskGroup(of: FallbackProbeWinner?.self) { group in
            for candidate in candidates {
                group.addTask {
                    let probeStart = CFAbsoluteTimeGetCurrent()
                    do {
                        let probePayload = try await Self.runWithUiTimeout(seconds: boundedTimeout) {
                            try await cmsClient.fetchHome(site: candidate, storage: storage)
                        }
                        let probeVideos = Self.deduplicateVideos(probePayload.listing.videos)
                        let probeMs = max(1.0, (CFAbsoluteTimeGetCurrent() - probeStart) * 1000.0)
                        SiteLatencyTracker.shared.record(
                            siteKey: candidate.key,
                            latencyMs: probeMs,
                            succeeded: !probeVideos.isEmpty
                        )
                        guard !probeVideos.isEmpty else { return nil }
                        return FallbackProbeWinner(site: candidate, payload: probePayload, videos: probeVideos)
                    } catch {
                        if !(error is CancellationError) {
                            let probeMs = max(1.0, (CFAbsoluteTimeGetCurrent() - probeStart) * 1000.0)
                            SiteLatencyTracker.shared.record(
                                siteKey: candidate.key,
                                latencyMs: probeMs,
                                succeeded: false
                            )
                        }
                        return nil
                    }
                }
            }

            for await result in group {
                if let hit = result {
                    group.cancelAll()
                    return hit
                }
            }
            return nil
        }
    }

    private func applyLoadedHomePayload(_ payload: SiteHomePayload, videos: [CmsVideo]) {
        categories = payload.categories
        filtersByCategory = payload.filters
        selectedCategoryId = ""
        activeFilters.removeAll()
        catalogVideos = videos
        let heroCandidates = videos.filter { $0.tag != ExternalMediaLibraryDispatcher.folderTag }
        siteHeroSlides = Array(heroCandidates.prefix(6))
        heroDataVersion &+= 1
        currentPage = payload.listing.page
        pageCount = payload.listing.pageCount
        // Cache home videos so Search zero-state (`本源热播`) is always populated immediately.
        store.activeSiteHomeVideos = videos
        catalogLoadState = videos.isEmpty ? .empty : .loaded
    }

    private func loadInitialData(isManualSelection: Bool = false) {
        loadTask?.cancel()
        heroEnrichmentTask?.cancel()
        loadGeneration &+= 1
        let generation = loadGeneration
        watchHistory = store.visibleWatchHistory()
        lastLoadedSiteKey = store.activeSite?.key

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            isHomeFetchInFlight = false
            attemptedInitialLoadSiteKey = store.activeSite?.key
            categories = SimulatorDemoFixtures.categories
            filtersByCategory = [:]
            if selectedCategoryId.isEmpty { selectedCategoryId = "all" }
            catalogVideos = SimulatorDemoFixtures.videos
            siteHeroSlides = Array(SimulatorDemoFixtures.videos.prefix(6))
            heroDataVersion &+= 1
            store.activeSiteHomeVideos = SimulatorDemoFixtures.videos
            catalogLoadState = .loaded
            hydrateCuratedDiscovery(forceRefresh: false)
            endPullRefresh()
            applySnapshot()
            return
        }
        #endif

        guard let site = store.activeSite else {
            isHomeFetchInFlight = false
            attemptedInitialLoadSiteKey = nil
            categories = []
            filtersByCategory = [:]
            catalogVideos = []
            siteHeroSlides = []
            heroDataVersion &+= 1
            store.activeSiteHomeVideos = []
            catalogLoadState = .idle
            ambientGlowView.resetToDefault(animated: true)
            endPullRefresh()
            applySnapshot()
            return
        }

        let expectedSiteKey = site.key
        let storage = store.storage
        let cmsClient = store.cmsClient
        attemptedInitialLoadSiteKey = expectedSiteKey
        isHomeFetchInFlight = true
        catalogLoadState = .loading
        if catalogVideos.isEmpty {
            applySnapshot()
        }

        let allowFallbackProbe = !isManualSelection && (expectedSiteKey != lastManuallySelectedSiteKey)
        let fallbackCandidates: [CmsSite]
        if allowFallbackProbe {
            let eligible = store.visibleAvailableSites().filter { candidate in
                candidate.key != expectedSiteKey
                    && candidate.supported
                    && !candidate.isPickerHiddenUtilitySite
                    && !candidate.isBannerNoticeSite
                    && !CuratedDiscoveryService.isCuratedSite(candidate)
                    && candidate.isEffectivelyPrivate == site.isEffectivelyPrivate
            }
            fallbackCandidates = Array(SiteLatencyTracker.shared.sortBySpeed(eligible).prefix(3))
        } else {
            fallbackCandidates = []
        }

        loadTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer {
                if self.loadGeneration == generation {
                    self.isHomeFetchInFlight = false
                    self.endPullRefresh()
                }
            }

            let hardCeilingSeconds: Double = 6.0
            let startedAt = CFAbsoluteTimeGetCurrent()
            let primaryBudgetSeconds: Double = (allowFallbackProbe && !fallbackCandidates.isEmpty) ? 3.5 : hardCeilingSeconds
            var emptyPayload: SiteHomePayload?
            var failureMessage: String?

            do {
                let payload = try await Self.runWithUiTimeout(seconds: primaryBudgetSeconds) {
                    try await cmsClient.fetchHome(site: site, storage: storage)
                }
                let elapsedMs = max(1.0, (CFAbsoluteTimeGetCurrent() - startedAt) * 1000.0)
                let videos = Self.deduplicateVideos(payload.listing.videos)
                SiteLatencyTracker.shared.record(
                    siteKey: site.key,
                    latencyMs: elapsedMs,
                    succeeded: !videos.isEmpty
                )
                guard !Task.isCancelled, self.loadGeneration == generation, self.store.activeSite?.key == expectedSiteKey else {
                    return
                }
                if !videos.isEmpty {
                    self.applyLoadedHomePayload(payload, videos: videos)
                    self.applySnapshot()
                    return
                }
                emptyPayload = payload
            } catch {
                if error is CancellationError || Task.isCancelled {
                    return
                }
                let elapsedMs = max(1.0, (CFAbsoluteTimeGetCurrent() - startedAt) * 1000.0)
                SiteLatencyTracker.shared.record(
                    siteKey: site.key,
                    latencyMs: elapsedMs,
                    succeeded: false
                )
                failureMessage = error.localizedDescription
            }

            guard !Task.isCancelled, self.loadGeneration == generation, self.store.activeSite?.key == expectedSiteKey else {
                return
            }

            let remainingSeconds = hardCeilingSeconds - (CFAbsoluteTimeGetCurrent() - startedAt)
            if allowFallbackProbe && !fallbackCandidates.isEmpty && remainingSeconds >= 1.0 {
                if let winner = await Self.probeFallbackSites(
                    candidates: fallbackCandidates,
                    cmsClient: cmsClient,
                    storage: storage,
                    timeoutSeconds: min(remainingSeconds, 2.5)
                ) {
                    guard !Task.isCancelled, self.loadGeneration == generation else { return }
                    self.store.selectSite(winner.site, postStateNotification: false)
                    self.lastLoadedSiteKey = winner.site.key
                    self.attemptedInitialLoadSiteKey = winner.site.key
                    self.updateFloatingHeaderControls()
                    self.applyLoadedHomePayload(winner.payload, videos: winner.videos)
                    self.applySnapshot()
                    return
                }
            }

            guard !Task.isCancelled, self.loadGeneration == generation else { return }
            if let payload = emptyPayload {
                self.applyLoadedHomePayload(payload, videos: [])
            } else {
                let msg = (failureMessage ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                self.catalogLoadState = .failed(
                    msg.isEmpty ? "当前片源响应超时或不可用，请重新加载或切换其他片源。" : msg
                )
            }
            self.applySnapshot()
        }
    }

    private func loadCategory(categoryId: String, filters: [String: String], page: Int = 1) {
        selectedCategoryId = categoryId
        activeFilters = filters

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            if categoryId == "all" || categoryId.isEmpty {
                catalogVideos = SimulatorDemoFixtures.videos
            } else {
                catalogVideos = SimulatorDemoFixtures.videos.filter { video in
                    switch categoryId {
                    case "movie": return !video.tag.contains("剧集") && !video.tag.contains("纪录片") && !video.tag.contains("动画")
                    case "series": return video.tag.contains("剧集")
                    case "doc": return video.tag.contains("纪录片")
                    case "anime": return video.tag.contains("动画")
                    default: return true
                    }
                }
            }
            catalogLoadState = catalogVideos.isEmpty ? .empty : .loaded
            endPullRefresh()
            applySnapshot()
            return
        }
        #endif

        guard let site = store.activeSite else {
            endPullRefresh()
            return
        }
        if page == 1 {
            loadTask?.cancel()
            loadGeneration &+= 1
            isHomeFetchInFlight = true
            catalogLoadState = .loading
            catalogVideos = []
            applySnapshot()
        }

        let generation = loadGeneration
        let expectedSiteKey = site.key
        let storage = store.storage
        let cmsClient = store.cmsClient
        let targetCat = categoryId.isEmpty ? (categories.first?.id ?? "") : categoryId
        isLoadingMore = true

        loadTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer {
                self.isLoadingMore = false
                if page == 1 && self.loadGeneration == generation {
                    self.isHomeFetchInFlight = false
                    self.endPullRefresh()
                }
            }
            do {
                let listing = try await Self.runWithUiTimeout(seconds: 6.0) {
                    try await cmsClient.fetchCategory(
                        site: site,
                        categoryId: targetCat,
                        page: page,
                        filters: filters,
                        storage: storage
                    )
                }
                guard !Task.isCancelled, self.store.activeSite?.key == expectedSiteKey else { return }
                if page == 1, self.loadGeneration != generation { return }

                self.currentPage = listing.page
                self.pageCount = listing.pageCount
                if !listing.filters.isEmpty {
                    self.filtersByCategory.merge(listing.filters) { _, new in new }
                }
                if page == 1 {
                    self.catalogVideos = Self.deduplicateVideos(listing.videos)
                    self.catalogLoadState = self.catalogVideos.isEmpty ? .empty : .loaded
                } else {
                    let existing = Set(self.catalogVideos.map(\.id))
                    let merged = Self.deduplicateVideos(listing.videos).filter { !existing.contains($0.id) }
                    self.catalogVideos.append(contentsOf: merged)
                }
                self.applySnapshot()
            } catch {
                if error is CancellationError || Task.isCancelled {
                    return
                }
                if page == 1 && self.loadGeneration == generation {
                    let msg = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.catalogLoadState = .failed(
                        msg.isEmpty ? "当前分类加载失败或响应超时，请重试或切换其他片源。" : msg
                    )
                    self.applySnapshot()
                }
            }
        }
    }

    private nonisolated static func deduplicateVideos(_ videos: [CmsVideo]) -> [CmsVideo] {
        var seen = Set<String>()
        var out: [CmsVideo] = []
        out.reserveCapacity(videos.count)
        for v in videos {
            if seen.insert(v.id).inserted {
                out.append(v)
            }
        }
        return out
    }

    // MARK: - Dynamic Ordered Snapshot Builder

    private func applySnapshot() {
        let prefs = store.storage.preferences()
        let hidden = Set(prefs.homeSectionHidden)
        var snapshot = NSDiffableDataSourceSnapshot<SectionKind, HomeItem>()

        let isPrivacySpace = store.isPrivacySpaceUnlocked
        let hasConfiguredSources = !store.visibleAvailableSites().isEmpty || store.isSimulatorDemoMode
        let isPrivacyEmptyWithoutSources = isPrivacySpace
            && store.visibleAvailableSites().isEmpty
            && !store.isSimulatorDemoMode

        // Resolve Hero slides: active site slides first, falling back to curated `weekly_trending` when enabled
        let resolvedSlides: [CmsVideo]
        if hasConfiguredSources && !siteHeroSlides.isEmpty {
            resolvedSlides = Self.deduplicateVideos(siteHeroSlides)
            heroSlidesAreCuratedFallback = false
        } else if isPrivacyEmptyWithoutSources && !prefs.showCuratedDiscovery {
            resolvedSlides = []
            heroSlidesAreCuratedFallback = false
        } else if prefs.showCuratedDiscovery {
            resolvedSlides = Self.deduplicateVideos(Array(curatedItems(for: "weekly_trending").prefix(6)))
            heroSlidesAreCuratedFallback = !resolvedSlides.isEmpty
        } else {
            resolvedSlides = []
            heroSlidesAreCuratedFallback = false
        }
        let previousHeroIds = heroSlides.map(\.id)
        heroSlides = resolvedSlides
        let heroSlidesChanged = (previousHeroIds != resolvedSlides.map(\.id))
        if heroSlidesChanged || activeHeroSlideIndex >= heroSlides.count {
            activeHeroSlideIndex = 0
            lastHeroHorizontalOffsetX = 0
        }

        if prefs.showHeroBanner && !heroSlides.isEmpty {
            if isDuoSplitStageActive {
                refreshDuoSplitHeroSlide()
            } else {
                snapshot.appendSections([.hero])
                snapshot.appendItems(
                    heroSlides.enumerated().map { .heroSlide(index: $0.offset, version: heroDataVersion, video: $0.element) },
                    toSection: .hero
                )
            }
            if !hasConfiguredSources {
                snapshot.appendSections([.emptySource])
                snapshot.appendItems([.emptySource(isPrivacySpace: isPrivacySpace)], toSection: .emptySource)
            }
        } else {
            if isDuoSplitStageActive {
                isDuoSplitStageActive = false
                duoSplitHeroHostView.isHidden = true
                collectionViewTopConstraint?.constant = 0.0
                collectionViewLeadingConstraint?.constant = 0.0
                collectionViewTrailingConstraint?.constant = 0.0
                collectionViewBottomConstraint?.constant = 0.0
                collectionView.clipsToBounds = false
            }
            if !hasConfiguredSources {
                snapshot.appendSections([.emptySource])
                snapshot.appendItems([.emptySource(isPrivacySpace: isPrivacySpace)], toSection: .emptySource)
            }
        }

        let mountedEntries = store.mountedMediaLibraries()

        // Dynamic ordered sections driven by prefs.effectiveHomeSectionOrder() & prefs.homeSectionHidden
        let orderedKeys = prefs.effectiveHomeSectionOrder()
        let isViewingAllCategory = (selectedCategoryId.isEmpty || selectedCategoryId == "all") && activeFilters.isEmpty
        var emittedKeys = Set<String>()

        func appendSection(for key: String) {
            guard emittedKeys.insert(key).inserted, !hidden.contains(key) else { return }
            switch key {
            case "mounted_libraries":
                guard prefs.isMountedLibrariesVisibleOnHome && !mountedEntries.isEmpty else { return }
                snapshot.appendSections([.mountedLibraries])
                var mountedItems = mountedEntries.map { HomeItem.mountedLibrary($0) }
                mountedItems.append(.addMountedLibraryTrigger)
                snapshot.appendItems(mountedItems, toSection: .mountedLibraries)

            case "watch_history":
                guard prefs.showContinueWatching && !watchHistory.isEmpty else { return }
                var seenHist = Set<String>()
                let dedupedHist = watchHistory.filter { seenHist.insert($0.key).inserted }
                guard !dedupedHist.isEmpty else { return }
                snapshot.appendSections([.continueWatching])
                snapshot.appendItems(dedupedHist.prefix(12).map { .history($0) }, toSection: .continueWatching)

            case "disc_widescreen_radar":
                guard prefs.showCuratedDiscovery && isViewingAllCategory else { return }
                let items = Self.deduplicateVideos(Array(curatedItems(for: "weekly_trending").prefix(10)))
                guard !items.isEmpty else { return }
                snapshot.appendSections([.curatedWidescreenRadar])
                snapshot.appendItems(items.map { .radarVideo($0) }, toSection: .curatedWidescreenRadar)

            case "disc_editorial_picks":
                guard prefs.showCuratedDiscovery && isViewingAllCategory else { return }
                let cards: [CuratedCardSpec] = [
                    CuratedCardSpec(id: "ed_variety", presetId: "cn_variety", title: "当月欢笑 · 热门综艺", subtitle: "真人秀与下饭口碑综艺", badge: "月度特辑", accentHex: 0x6E56CF, contentFingerprint: curatedContentFingerprint(for: "cn_variety")),
                    CuratedCardSpec(id: "ed_drama", presetId: "cn_hot", title: "当月热追 · 精选剧集", subtitle: "华语口碑新作实时榜单", badge: "热播推荐", accentHex: 0x2B6F68, contentFingerprint: curatedContentFingerprint(for: "cn_hot")),
                    CuratedCardSpec(id: "ed_douban", presetId: "douban_top", title: "高分必刷 · 影迷片单", subtitle: "豆瓣影史高分必看佳片", badge: "经典殿堂", accentHex: 0x1E6A3A, contentFingerprint: curatedContentFingerprint(for: "douban_top")),
                    CuratedCardSpec(id: "ed_rt", presetId: "rotten_tomatoes", title: "口碑风向 · 全球严选", subtitle: "海外影评新鲜认证佳作", badge: "国际严选", accentHex: 0x9F2E43, contentFingerprint: curatedContentFingerprint(for: "rotten_tomatoes")),
                ]
                snapshot.appendSections([.curatedEditorialPicks])
                snapshot.appendItems(cards.map { .editorialCard($0) }, toSection: .curatedEditorialPicks)

            case "disc_hot_stream":
                guard prefs.showCuratedDiscovery && isViewingAllCategory else { return }
                let items = Self.deduplicateVideos(Array(curatedItems(for: "cn_hot").prefix(12)))
                guard !items.isEmpty else { return }
                snapshot.appendSections([.curatedHotStream])
                snapshot.appendItems(
                    items.enumerated().map { .hotStreamVideo(rank: $0.offset + 1, video: $0.element) },
                    toSection: .curatedHotStream
                )

            case "disc_mood_capsules":
                guard prefs.showCuratedDiscovery && isViewingAllCategory else { return }
                let moods: [CuratedCardSpec] = [
                    CuratedCardSpec(id: "mood_relax", presetId: "disney", title: "轻松解压", subtitle: "治愈合家欢", badge: "灵感", accentHex: 0x1D6BFF, contentFingerprint: curatedContentFingerprint(for: "disney")),
                    CuratedCardSpec(id: "mood_drama", presetId: "cn_hot", title: "高能热剧", subtitle: "连载追更中", badge: "灵感", accentHex: 0xFF5E3A, contentFingerprint: curatedContentFingerprint(for: "cn_hot")),
                    CuratedCardSpec(id: "mood_var", presetId: "cn_variety", title: "下饭综艺", subtitle: "轻松一刻", badge: "灵感", accentHex: 0xBF5AF2, contentFingerprint: curatedContentFingerprint(for: "cn_variety")),
                    CuratedCardSpec(id: "mood_cine", presetId: "weekly_trending", title: "院线新片", subtitle: "近期高热", badge: "灵感", accentHex: 0xFF9F0A, contentFingerprint: curatedContentFingerprint(for: "weekly_trending")),
                    CuratedCardSpec(id: "mood_hero", presetId: "marvel", title: "热血超英", subtitle: "动作视效", badge: "灵感", accentHex: 0xE62429, contentFingerprint: curatedContentFingerprint(for: "marvel")),
                    CuratedCardSpec(id: "mood_noir", presetId: "dc", title: "暗黑悬疑", subtitle: "硬核质感", badge: "灵感", accentHex: 0x0476F2, contentFingerprint: curatedContentFingerprint(for: "dc")),
                ]
                snapshot.appendSections([.curatedMoodCapsules])
                snapshot.appendItems(moods.map { .moodCapsule($0) }, toSection: .curatedMoodCapsules)

            case "disc_studio_galleries":
                guard prefs.showCuratedDiscovery && isViewingAllCategory else { return }
                let studios: [CuratedCardSpec] = [
                    CuratedCardSpec(id: "studio_disney", presetId: "disney", title: "迪士尼 · 皮克斯", subtitle: "奇幻动画与合家欢经典", badge: "DISNEY", accentHex: 0x1D6BFF, contentFingerprint: curatedContentFingerprint(for: "disney")),
                    CuratedCardSpec(id: "studio_marvel", presetId: "marvel", title: "漫威宇宙", subtitle: "超级英雄史诗与联动剧集", badge: "MARVEL", accentHex: 0xC62128, contentFingerprint: curatedContentFingerprint(for: "marvel")),
                    CuratedCardSpec(id: "studio_dc", presetId: "dc", title: "DC 宇宙", subtitle: "哥谭暗黑质感与正义联盟", badge: "DC", accentHex: 0x1756B8, contentFingerprint: curatedContentFingerprint(for: "dc")),
                ]
                snapshot.appendSections([.curatedStudioGalleries])
                snapshot.appendItems(studios.map { .studioCard($0) }, toSection: .curatedStudioGalleries)

            case "disc_poster_mosaics":
                guard prefs.showCuratedDiscovery && isViewingAllCategory else { return }
                let mosaics: [CuratedCardSpec] = [
                    CuratedCardSpec(id: "mos_douban", presetId: "douban_top", title: "高分殿堂", subtitle: "影迷严选年度口碑佳作", badge: "典藏", accentHex: 0x00B51D, contentFingerprint: curatedContentFingerprint(for: "douban_top")),
                    CuratedCardSpec(id: "mos_rt", presetId: "rotten_tomatoes", title: "口碑新片", subtitle: "全球影评新鲜直击", badge: "典藏", accentHex: 0xFA320A, contentFingerprint: curatedContentFingerprint(for: "rotten_tomatoes")),
                    CuratedCardSpec(id: "mos_trend", presetId: "weekly_trending", title: "本周趋势", subtitle: "院线与流媒体热门飙升", badge: "典藏", accentHex: 0xFF9F0A, contentFingerprint: curatedContentFingerprint(for: "weekly_trending")),
                ]
                snapshot.appendSections([.curatedPosterMosaics])
                snapshot.appendItems(mosaics.map { .mosaicCard($0) }, toSection: .curatedPosterMosaics)

            case "source_updates":
                isShowingSubCategoryBar = false
                if !categories.isEmpty || !activeFilters.isEmpty {
                    let sanitizedCats = CatalogFilterSheetViewController.sanitizeCategories(categories)
                    let topLevelCats = CatalogCategoryHierarchy.topLevelCategories(from: sanitizedCats)
                    let activeTopId = CatalogCategoryHierarchy.activeTopLevelCategoryId(
                        for: selectedCategoryId,
                        in: sanitizedCats
                    )

                    snapshot.appendSections([.categoryFilterBar])
                    var seenCat = Set<String>([""])
                    var catItems: [HomeItem] = [
                        .filterTriggerChip(activeCount: activeFilterBadgeCount),
                        .categoryChip(
                            id: "",
                            name: "全部",
                            selected: selectedCategoryId.isEmpty || selectedCategoryId == "all"
                        ),
                    ]
                    for cat in topLevelCats where cat.id != "all" && seenCat.insert(cat.id).inserted {
                        catItems.append(.categoryChip(
                            id: cat.id,
                            name: cat.name,
                            selected: cat.id == activeTopId
                        ))
                    }
                    snapshot.appendItems(catItems, toSection: .categoryFilterBar)

                    // Inline Secondary Category Bar (`二级分类`):
                    // 1) Direct child categories (`type_pid` hierarchy) under the selected top-level category;
                    // 2) Otherwise the primary secondary-classification filter dimension (e.g. `剧情`/`类型`/`分类`)
                    //    from `filtersByCategory` for the active category or global wildcard filters.
                    var subItems: [HomeItem] = []
                    if !activeTopId.isEmpty {
                        let childCats = CatalogCategoryHierarchy.childCategories(of: activeTopId, in: sanitizedCats)
                        if !childCats.isEmpty {
                            subItems.append(.subCategoryChip(
                                id: activeTopId,
                                name: "全部",
                                selected: selectedCategoryId == activeTopId
                            ))
                            var seenChild = Set<String>([activeTopId])
                            for child in childCats where child.id != "all" && seenChild.insert(child.id).inserted {
                                subItems.append(.subCategoryChip(
                                    id: child.id,
                                    name: child.name,
                                    selected: child.id == selectedCategoryId
                                ))
                            }
                        }
                    }

                    if subItems.isEmpty {
                        let resolvedGroups = CatalogCategoryHierarchy.resolveFilterGroups(
                            forCategoryId: selectedCategoryId,
                            categories: sanitizedCats,
                            filtersByCategory: filtersByCategory,
                            allowFirstCategoryFallback: false
                        )
                        if let primaryGroup = CatalogCategoryHierarchy.primaryInlineSubFilterGroup(from: resolvedGroups) {
                            let activeVal = activeFilters[primaryGroup.key] ?? ""
                            var seenOptVals = Set<String>([""])
                            var dynamicSubItems: [HomeItem] = [
                                .subFilterChip(
                                    key: primaryGroup.key,
                                    value: "",
                                    name: "全部",
                                    selected: activeVal.isEmpty
                                ),
                            ]
                            for opt in primaryGroup.options {
                                let cleanName = CatalogFilterSheetViewController.cleanLabel(opt.name)
                                let cleanVal = opt.value.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !cleanName.isEmpty, cleanName != "全部", !cleanVal.isEmpty else { continue }
                                if seenOptVals.insert(cleanVal).inserted {
                                    dynamicSubItems.append(.subFilterChip(
                                        key: primaryGroup.key,
                                        value: cleanVal,
                                        name: cleanName,
                                        selected: activeVal == cleanVal
                                    ))
                                }
                            }
                            if dynamicSubItems.count > 1 {
                                subItems = dynamicSubItems
                            }
                        }
                    }

                    if !subItems.isEmpty {
                        isShowingSubCategoryBar = true
                        snapshot.appendSections([.subCategoryFilterBar])
                        snapshot.appendItems(subItems, toSection: .subCategoryFilterBar)
                    }
                }
                let dedupedCatalog = Self.deduplicateVideos(catalogVideos)
                if !dedupedCatalog.isEmpty {
                    snapshot.appendSections([.sourceUpdatesGrid])
                    snapshot.appendItems(dedupedCatalog.map { .gridVideo($0) }, toSection: .sourceUpdatesGrid)
                } else if hasConfiguredSources && store.activeSite != nil {
                    snapshot.appendSections([.sourceUpdatesGrid])
                    switch catalogLoadState {
                    case .loading, .idle:
                        snapshot.appendItems((0..<6).map { .gridSkeleton($0) }, toSection: .sourceUpdatesGrid)
                    case .failed(let message):
                        let siteLabel = store.activeSite?.name ?? "当前片源"
                        snapshot.appendItems(
                            [.gridStatusCard(
                                title: "\(siteLabel)加载失败",
                                message: message.isEmpty ? "当前片源响应超时或不可用，可点击重新加载或切换其他片源。" : message,
                                isError: true
                            )],
                            toSection: .sourceUpdatesGrid
                        )
                    case .empty, .loaded:
                        let siteLabel = store.activeSite?.name ?? "当前片源"
                        snapshot.appendItems(
                            [.gridStatusCard(
                                title: "暂无片源内容",
                                message: "\(siteLabel)当前分类暂未返回影片列表，可重新加载或切换其他片源。",
                                isError: false
                            )],
                            toSection: .sourceUpdatesGrid
                        )
                    }
                }

            default:
                break
            }
        }

        for key in orderedKeys {
            appendSection(for: key)
        }
        // Guarantee source_updates renders even if custom order omitted it
        appendSection(for: "source_updates")

        let sourceGridIsStatusCard: Bool
        if snapshot.sectionIdentifiers.contains(.sourceUpdatesGrid) {
            sourceGridIsStatusCard = snapshot.itemIdentifiers(inSection: .sourceUpdatesGrid).contains {
                if case .gridStatusCard = $0 { return true }
                return false
            }
        } else {
            sourceGridIsStatusCard = false
        }
        let sourceGridLayoutModeChanged = (sourceGridIsStatusCard != lastSourceGridWasStatusCard)
        lastSourceGridWasStatusCard = sourceGridIsStatusCard

        dataSource.apply(snapshot, animatingDifferences: false)
        if sourceGridLayoutModeChanged {
            collectionView.collectionViewLayout.invalidateLayout()
        }
        updateCollectionInsets()
        syncRexAtmosphereConfiguration()
        lastAppliedBackdropFadeProgress = -1.0
        lastAppliedTopFeatherProgress = -1.0
        updateFloatingHeaderInkForCurrentOffset()
        heroPageIndicatorView?.configure(
            numberOfPages: heroSlides.count,
            currentPage: activeHeroSlideIndex,
            useLightInk: currentBackdropFadeProgress < 0.55,
            alignment: heroPageIndicatorAlignment(for: currentHomePostureSnapshot())
        )
        heroPageIndicatorView?.applyInkFadeProgress(currentBackdropFadeProgress, traitCollection: traitCollection)
        restartHeroAutoScrollTimer()
        if hasActiveHero && (lastPrefetchedHeroVersion != heroDataVersion || lastPrefetchedHeroSlideIndex != activeHeroSlideIndex) {
            prefetchAdjacentHeroSlides(around: activeHeroSlideIndex)
        }
        enrichHeroSlidesMetadataIfNeeded()
        scheduleIdleStudioLogoPrewarmIfNeeded()
    }

    /// Deterministic top-N ClearLogo prewarm batch across the 3 studio galleries (`disney`, `marvel`, `dc`),
    /// deduplicated by video ID. Exposed for deterministic unit & simulator testing.
    public nonisolated static func studioPrewarmBatch(
        from itemsByModule: [String: [CmsVideo]],
        limitPerStudio: Int = 8
    ) -> [CmsVideo] {
        let limit = max(0, limitPerStudio)
        guard limit > 0 else { return [] }
        let studioIds = ["disney", "marvel", "dc"]
        var result: [CmsVideo] = []
        var seenIds = Set<String>()
        for studioId in studioIds {
            guard let items = itemsByModule[studioId], !items.isEmpty else { continue }
            var addedForStudio = 0
            for video in items {
                guard addedForStudio < limit else { break }
                if seenIds.insert(video.id).inserted {
                    result.append(video)
                    addedForStudio += 1
                }
            }
        }
        return result
    }

    private func scheduleIdleStudioLogoPrewarmIfNeeded() {
        guard !hasScheduledStudioLogoPrewarm else { return }
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode { return }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-MarcoSimVerifyMode") {
            return
        }

        hasScheduledStudioLogoPrewarm = true
        studioLogoPrewarmTask?.cancel()
        studioLogoPrewarmTask = Task.detached(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            guard !Task.isCancelled else { return }

            let payload: (batch: [CmsVideo], tmdbKey: String, scale: CGFloat)? = await MainActor.run { [weak self] in
                guard let self = self else { return nil }
                #if DEBUG || targetEnvironment(simulator)
                if self.store.isSimulatorDemoMode { return nil }
                #endif
                let studioMap: [String: [CmsVideo]] = [
                    "disney": self.curatedItems(for: "disney"),
                    "marvel": self.curatedItems(for: "marvel"),
                    "dc": self.curatedItems(for: "dc"),
                ]
                let batch = Self.studioPrewarmBatch(from: studioMap, limitPerStudio: 8)
                guard !batch.isEmpty else { return nil }
                let key = self.cachedTmdbApiKey.isEmpty ? self.store.storage.tmdbApiKey() : self.cachedTmdbApiKey
                let scale = max((self.isViewLoaded ? self.view.window?.screen.scale : nil) ?? UIScreen.main.scale, 1.0)
                return (batch, key, scale)
            }
            guard !Task.isCancelled, let payload = payload else { return }

            await Self.runStudioLogoPrewarmBatch(
                payload.batch,
                tmdbApiKey: payload.tmdbKey,
                scale: payload.scale,
                maxConcurrency: 3
            )
        }
    }

    private nonisolated static func runStudioLogoPrewarmBatch(
        _ batch: [CmsVideo],
        tmdbApiKey: String,
        scale: CGFloat,
        maxConcurrency: Int
    ) async {
        guard !batch.isEmpty else { return }
        let concurrency = max(1, maxConcurrency)
        await withTaskGroup(of: Void.self) { group in
            var nextIndex = 0
            let initialCount = min(concurrency, batch.count)
            while nextIndex < initialCount {
                let video = batch[nextIndex]
                nextIndex += 1
                group.addTask {
                    await Self.prewarmStudioLogo(video: video, tmdbApiKey: tmdbApiKey, scale: scale)
                }
            }
            while await group.next() != nil {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if nextIndex < batch.count {
                    let video = batch[nextIndex]
                    nextIndex += 1
                    group.addTask {
                        await Self.prewarmStudioLogo(video: video, tmdbApiKey: tmdbApiKey, scale: scale)
                    }
                }
            }
        }
    }

    private nonisolated static func prewarmStudioLogo(
        video: CmsVideo,
        tmdbApiKey: String,
        scale: CGFloat
    ) async {
        guard !Task.isCancelled else { return }
        let resolved: StylizedLogoResolved?
        if let cached = StylizedTitleLogoService.shared.cachedLogo(for: video, isPrivate: false) {
            resolved = cached
        } else {
            resolved = await StylizedTitleLogoService.shared.resolveLogo(
                for: video,
                tmdbApiKey: tmdbApiKey,
                isPrivate: false
            )
        }
        guard !Task.isCancelled, let resolved = resolved else { return }
        await CinemaDepthTitleView.prewarmDecodedLogo(
            for: video,
            resolved: resolved,
            isPrivate: false,
            scale: scale
        )
    }

    private var activeFilterBadgeCount: Int {
        var count = activeFilters.filter { !$0.value.isEmpty }.count
        if !selectedCategoryId.isEmpty && selectedCategoryId != "all" {
            count += 1
        }
        return count
    }

    // MARK: - Scroll Handling (120Hz Zero-Allocation Path: Full-Screen Backdrop Fade, Smooth Ink, Overscroll & Dock Morph)

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        let offsetY = scrollView.contentOffset.y
        let effectiveOffsetY = offsetY + scrollView.contentInset.top

        // 1. Update full-viewport cinema backdrop scroll fade (`0.0` at top -> `1.0` faded into theme canvas)
        let fadeProgress: CGFloat
        if hasActiveHero {
            fadeProgress = ambientGlowView.updateCinemaBackdropScrollOffset(effectiveOffsetY)
        } else {
            fadeProgress = 1.0
        }
        currentBackdropFadeProgress = fadeProgress

        // 2. Smoothly interpolate top floating header, page indicator, and visible shelf headers across `fadeProgress`
        updateFloatingHeaderInkForCurrentOffset()

        // 3. Forward scroll offset to compact floating dock scroll-shrink morph
        marcoRootCoordinator?.updateHomeScrollOffset(
            effectiveOffsetY,
            isDragging: scrollView.isDragging || scrollView.isTracking || scrollView.isDecelerating
        )

        // 4. Hero 3-plane 120Hz pure-GPU CATransform3D vertical parallax + top-anchored pull elastic zoom
        let overscroll = max(0, -effectiveOffsetY)
        let heroRangeLimit = heroHeightForCurrentTraits + 120.0
        if hasActiveHero && (effectiveOffsetY <= heroRangeLimit || currentVerticalScrollOffset <= heroRangeLimit) {
            currentVerticalScrollOffset = effectiveOffsetY
            pushHeroThreePlaneParallaxToVisibleCells()
        }

        // 5. Floating pull-to-refresh capsule
        if !isRefreshing && (overscroll > 0 || pullRefreshPill.alpha > 0.001) {
            let pullProgress = min(max((overscroll - 14.0) / 62.0, 0.0), 1.0)
            pullRefreshPill.alpha = pullProgress
            pullRefreshPill.transform = CGAffineTransform(scaleX: 0.88 + 0.12 * pullProgress, y: 0.88 + 0.12 * pullProgress)
            if overscroll >= 76.0 {
                if !pullRefreshArmed {
                    pullRefreshArmed = true
                    MarcoHaptics.light()
                }
                pullRefreshLabel.text = "松手刷新"
                pullRefreshSpinner.startAnimating()
            } else {
                pullRefreshArmed = false
                pullRefreshLabel.text = "下拉刷新"
                if pullProgress < 0.05 {
                    pullRefreshSpinner.stopAnimating()
                }
            }
        }
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if pullRefreshArmed && !isRefreshing {
            triggerPullRefresh()
        }
        if !decelerate {
            marcoRootCoordinator?.settleHomeDockAfterDrag()
        }
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        marcoRootCoordinator?.settleHomeDockAfterDrag()
    }

    private func triggerPullRefresh() {
        isRefreshing = true
        pullRefreshArmed = false
        pullRefreshPill.alpha = 1
        pullRefreshLabel.text = "正在刷新…"
        pullRefreshSpinner.startAnimating()
        refreshHomeContent()
    }

    private func endPullRefresh() {
        guard isRefreshing || pullRefreshPill.alpha > 0.01 else { return }
        isRefreshing = false
        pullRefreshArmed = false
        UIView.animate(withDuration: 0.25) {
            self.pullRefreshPill.alpha = 0
        } completion: { _ in
            if !self.isRefreshing {
                self.pullRefreshSpinner.stopAnimating()
            }
        }
    }

    // MARK: - Selection, Touch-Down Preheat, Pagination & Continue Watching Long-Press Menu

    public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        let activeHeaders = store.activeSite?.headers ?? [:]
        let isPrivateSite = store.activeSite?.isEffectivelyPrivate ?? false
        let tmdbKey = cachedTmdbApiKey
        let preferPortrait = isPortraitHeroLayout

        switch item {
        case .heroSlide(let slideIndex, _, let snapshotVideo):
            let video = resolvedHeroVideo(at: slideIndex, fallback: snapshotVideo)
            let slideIsCurated = heroSlidesAreCuratedFallback || video.id.hasPrefix("curated:")
            PosterImageLoader.shared.preheatHighlightCard(
                video: video,
                headers: slideIsCurated ? [:] : activeHeaders,
                tmdbApiKey: tmdbKey,
                isPrivate: slideIsCurated ? false : isPrivateSite,
                preferPortrait: preferPortrait
            )
        case .history(let hist):
            let video = CmsVideo(id: hist.id, title: hist.title, poster: hist.poster)
            PosterImageLoader.shared.preheatHighlightCard(
                video: video,
                headers: store.headers(forSiteKey: hist.site),
                tmdbApiKey: tmdbKey,
                isPrivate: store.config.isPrivateSiteKey(hist.site),
                preferPortrait: preferPortrait
            )
        case .radarVideo(let video), .hotStreamVideo(_, let video):
            PosterImageLoader.shared.preheatHighlightCard(
                video: video,
                headers: [:],
                tmdbApiKey: tmdbKey,
                isPrivate: false,
                preferPortrait: preferPortrait
            )
        case .gridVideo(let video):
            PosterImageLoader.shared.preheatHighlightCard(
                video: video,
                headers: activeHeaders,
                tmdbApiKey: tmdbKey,
                isPrivate: isPrivateSite,
                preferPortrait: preferPortrait
            )
        default:
            break
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }

        switch item {
        case .heroSlide(let slideIndex, _, let snapshotVideo):
            MarcoHaptics.selection()
            let video = resolvedHeroVideo(at: slideIndex, fallback: snapshotVideo)
            let cell = collectionView.cellForItem(at: indexPath) as? HomeHeroSlideCell
            if heroSlidesAreCuratedFallback || video.id.hasPrefix("curated:") {
                openCuratedVideo(video, sourceView: cell?.zoomSourceView)
            } else {
                openDetail(for: video, site: nil, sourceView: cell?.zoomSourceView)
            }
        case .emptySource, .gridSkeleton, .gridStatusCard:
            break
        case .mountedLibrary(let entry):
            MarcoHaptics.selection()
            let browser = store.makeBrowserViewController(for: entry)
            navigationController?.pushViewController(browser, animated: true)
        case .addMountedLibraryTrigger:
            MarcoHaptics.selection()
            AddResourceLibraryViewController.presentSheet(from: self, store: store)
        case .history(let hist):
            MarcoHaptics.selection()
            let rawCell = collectionView.cellForItem(at: indexPath)
            let zoomView = (rawCell as? HomeBentoFeatureCell)?.zoomSourceView
                ?? (rawCell as? LandscapeCardCell)?.zoomSourceView
            resumeHistory(hist, autoResume: true, sourceView: zoomView)
        case .radarVideo(let video):
            MarcoHaptics.selection()
            let rawCell = collectionView.cellForItem(at: indexPath)
            let zoomView = (rawCell as? HomeBentoFeatureCell)?.zoomSourceView
                ?? (rawCell as? LandscapeCardCell)?.zoomSourceView
            openCuratedVideo(video, sourceView: zoomView)
        case .hotStreamVideo(_, let video):
            MarcoHaptics.selection()
            let cell = collectionView.cellForItem(at: indexPath) as? PosterCardCell
            openCuratedVideo(video, sourceView: cell?.zoomSourceView)
        case .editorialCard(let spec):
            MarcoHaptics.selection()
            let cell = collectionView.cellForItem(at: indexPath)
            openCuratedWall(
                presetId: spec.presetId,
                title: spec.title,
                subtitle: spec.subtitle,
                sourceViewProvider: { [weak cell] in cell }
            )
        case .moodCapsule(let spec):
            MarcoHaptics.selection()
            let cell = collectionView.cellForItem(at: indexPath)
            if ["disney", "marvel", "dc"].contains(spec.presetId) {
                openStudioRibbonHelix(
                    presetId: spec.presetId,
                    title: spec.title,
                    subtitle: spec.subtitle,
                    sourceViewProvider: { [weak cell] in cell }
                )
            } else {
                openCuratedWall(
                    presetId: spec.presetId,
                    title: spec.title,
                    subtitle: spec.subtitle,
                    sourceViewProvider: { [weak cell] in cell }
                )
            }
        case .mosaicCard(let spec):
            MarcoHaptics.selection()
            let cell = collectionView.cellForItem(at: indexPath)
            openCuratedWall(
                presetId: spec.presetId,
                title: spec.title,
                subtitle: spec.subtitle,
                sourceViewProvider: { [weak cell] in cell }
            )
        case .studioCard(let spec):
            MarcoHaptics.selection()
            let cell = collectionView.cellForItem(at: indexPath)
            openStudioRibbonHelix(
                presetId: spec.presetId,
                title: spec.title,
                subtitle: spec.subtitle,
                sourceViewProvider: { [weak cell] in cell }
            )
        case .filterTriggerChip:
            MarcoHaptics.selection()
            presentCatalogFilterSheet()
        case .categoryChip(let id, _, _):
            MarcoHaptics.selection()
            if id.isEmpty {
                selectedCategoryId = ""
                activeFilters.removeAll()
                loadInitialData()
            } else {
                // Switching top-level category resets stale secondary filters from the previous category
                // so unrelated filter keys never produce empty listings.
                let sanitized = CatalogFilterSheetViewController.sanitizeCategories(categories)
                let previousTopId = CatalogCategoryHierarchy.activeTopLevelCategoryId(
                    for: selectedCategoryId,
                    in: sanitized
                )
                let nextFilters: [String: String] = (previousTopId == id && selectedCategoryId == id)
                    ? activeFilters
                    : [:]
                loadCategory(categoryId: id, filters: nextFilters, page: 1)
            }
        case .subCategoryChip(let id, _, _):
            MarcoHaptics.selection()
            let sanitized = CatalogFilterSheetViewController.sanitizeCategories(categories)
            let validKeys = Set(
                CatalogCategoryHierarchy.resolveFilterGroups(
                    forCategoryId: id,
                    categories: sanitized,
                    filtersByCategory: filtersByCategory,
                    allowFirstCategoryFallback: false
                ).map(\.key)
            )
            let prunedFilters = activeFilters.filter { validKeys.contains($0.key) && !$0.value.isEmpty }
            loadCategory(categoryId: id, filters: prunedFilters, page: 1)
        case .subFilterChip(let key, let value, _, _):
            MarcoHaptics.selection()
            var nextFilters = activeFilters
            if value.isEmpty {
                nextFilters.removeValue(forKey: key)
            } else {
                nextFilters[key] = value
            }
            if selectedCategoryId.isEmpty && nextFilters.isEmpty {
                activeFilters.removeAll()
                loadInitialData()
            } else {
                loadCategory(categoryId: selectedCategoryId, filters: nextFilters, page: 1)
            }
        case .gridVideo(let video):
            MarcoHaptics.selection()
            let cell = collectionView.cellForItem(at: indexPath) as? PosterCardCell
            openDetail(for: video, site: nil, sourceView: cell?.zoomSourceView)
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return nil }
        guard case .history(let hist) = item else { return nil }

        // Exact 3-action Continue Watching context menu (`继续播放`, `查看详情`, `移出记录`)
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let resume = UIAction(title: "继续播放", image: UIImage(systemName: "play.fill")) { _ in
                self?.resumeHistory(hist, autoResume: true)
            }
            let detail = UIAction(title: "查看详情", image: UIImage(systemName: "info.circle")) { _ in
                self?.resumeHistory(hist, autoResume: false)
            }
            let remove = UIAction(
                title: "移出记录",
                image: UIImage(systemName: "trash"),
                attributes: .destructive
            ) { _ in
                guard let self = self else { return }
                self.store.storage.removeWatchHistory(site: hist.site, id: hist.id)
                self.store.notifyMutatedPublicData()
                self.watchHistory = self.store.visibleWatchHistory()
                self.applySnapshot()
            }
            return UIMenu(title: hist.title, children: [resume, detail, remove])
        }
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        willDisplay cell: UICollectionViewCell,
        forItemAt indexPath: IndexPath
    ) {
        if !(cell is HomeHeroSlideCell) {
            let useDarkBackdropStyle = hasActiveHero && currentBackdropFadeProgress < 0.55
            cell.overrideUserInterfaceStyle = useDarkBackdropStyle ? .dark : .unspecified
        }
        let sections = dataSource.snapshot().sectionIdentifiers
        guard indexPath.section < sections.count,
              sections[indexPath.section] == .sourceUpdatesGrid,
              !isLoadingMore,
              currentPage < pageCount,
              (!selectedCategoryId.isEmpty || !activeFilters.isEmpty),
              !store.isSimulatorDemoMode
        else { return }

        if indexPath.item >= max(0, catalogVideos.count - 6) {
            loadCategory(categoryId: selectedCategoryId, filters: activeFilters, page: currentPage + 1)
        }
    }

    // MARK: - Navigation & Sheet Helpers

    private func presentCatalogFilterSheet() {
        CatalogFilterSheetViewController.presentSheet(
            from: self,
            categories: categories,
            selectedCategoryId: selectedCategoryId,
            filtersByCategory: filtersByCategory,
            selectedFilters: activeFilters
        ) { [weak self] nextCategoryId, nextFilters in
            guard let self = self else { return }
            if nextCategoryId.isEmpty && nextFilters.isEmpty {
                self.selectedCategoryId = ""
                self.activeFilters.removeAll()
                self.loadInitialData()
            } else {
                self.loadCategory(categoryId: nextCategoryId, filters: nextFilters, page: 1)
            }
        }
    }

    private func openCuratedWall(
        presetId: String,
        title: String,
        subtitle: String? = nil,
        sourceViewProvider: (() -> UIView?)? = nil
    ) {
        let resolvedProvider: () -> UIView? = sourceViewProvider ?? { nil }
        let items = curatedItems(for: presetId)
        if let coord = marcoRootCoordinator {
            coord.pushCuratedPosterWall(
                initialPresetId: presetId,
                customTitle: title,
                customSubtitle: subtitle,
                initialVideos: items,
                sourceViewProvider: resolvedProvider
            )
        } else {
            let wall = CuratedPosterWallViewController(
                store: store,
                initialPresetId: presetId,
                customTitle: title,
                customSubtitle: subtitle,
                initialVideos: items
            )
            MarcoZoomTransitionHelper.push(
                wall,
                on: navigationController,
                from: resolvedProvider
            )
        }
    }

    private func openStudioRibbonHelix(
        presetId: String,
        title: String,
        subtitle: String? = nil,
        sourceViewProvider: (() -> UIView?)? = nil
    ) {
        let resolvedProvider: () -> UIView? = sourceViewProvider ?? { nil }
        let items = curatedItems(for: presetId)
        if let coord = marcoRootCoordinator {
            coord.pushStudioRibbonHelix(
                initialPresetId: presetId,
                customTitle: title,
                customSubtitle: subtitle,
                initialVideos: items,
                sourceViewProvider: resolvedProvider
            )
        } else {
            let helix = StudioRibbonHelixViewController(
                store: store,
                initialPresetId: presetId,
                initialTitle: title,
                initialSubtitle: subtitle,
                initialVideos: items
            )
            MarcoZoomTransitionHelper.push(
                helix,
                on: navigationController,
                from: resolvedProvider
            )
        }
    }

    private func resolveActiveSite() -> CmsSite? {
        if let active = store.activeSite {
            return active
        }
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            return SimulatorDemoFixtures.demoSite
        }
        #endif
        return nil
    }

    private func resolveHeroSite(for video: CmsVideo, slideIsCurated: Bool) -> CmsSite? {
        if slideIsCurated {
            #if DEBUG || targetEnvironment(simulator)
            if store.isSimulatorDemoMode {
                return SimulatorDemoFixtures.demoSite
            }
            #endif
            return video.id.hasPrefix("curated:")
                ? CuratedDiscoveryService.curatedSiteSentinel
                : (store.activeSite ?? CuratedDiscoveryService.curatedSiteSentinel)
        }
        return resolveActiveSite()
    }

    private func isHeroVideoFavorite(_ video: CmsVideo, isCurated: Bool, isPrivate: Bool) -> Bool {
        guard let site = resolveHeroSite(for: video, slideIsCurated: isCurated) else { return false }
        let isPrivateContext = isPrivate || site.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        return store.storage.isFavorite(site: site.key, id: video.id, isPrivateSpace: isPrivateContext)
    }

    private func handlePadHeroPlay(video: CmsVideo, slideIsCurated: Bool, sourceView: UIView?) {
        MarcoHaptics.selection()
        if slideIsCurated {
            openCuratedVideo(video, sourceView: sourceView)
        } else {
            openDetail(for: video, site: nil, sourceView: sourceView)
        }
    }

    private func handlePadHeroFavorite(
        video: CmsVideo,
        slideIsCurated: Bool,
        isPrivate: Bool,
        cell: HomeHeroSlideCell?
    ) {
        guard let site = resolveHeroSite(for: video, slideIsCurated: slideIsCurated) else { return }
        MarcoHaptics.light()
        let isPrivateContext = isPrivate || site.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        let nowFav = store.storage.toggleFavorite(
            site: site.key,
            video: video,
            isPrivateSpace: isPrivateContext
        )
        if isPrivateContext {
            NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        } else {
            store.notifyMutatedPublicData()
        }
        cell?.updatePadHeroFavoriteState(isFavorite: nowFav)
        if let window = view.window {
            FavoritePostcardFlightOverlay.play(
                in: window,
                video: video,
                posterImage: (cell?.zoomSourceView as? UIImageView)?.image,
                isFavorite: nowFav
            )
        }
    }

    private func openCuratedVideo(_ video: CmsVideo, sourceView: UIView?) {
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
        openDetail(for: video, site: site, sourceView: sourceView)
    }

    private func openDetail(for video: CmsVideo, site explicitSite: CmsSite?, sourceView: UIView?) {
        guard let site = explicitSite ?? resolveActiveSite() else { return }
        if video.tag == ExternalMediaLibraryDispatcher.folderTag {
            let browser = NetdiskAndMediaBrowserViewController(
                mode: .mediaLibrary(site: site, categoryId: video.id, title: video.title)
            )
            navigationController?.pushViewController(browser, animated: true)
            return
        }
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

    private func resumeHistory(_ item: WatchHistoryItem, autoResume: Bool, sourceView: UIView? = nil) {
        let site = store.storage.resolveSite(matching: item.site, in: store.visibleAvailableSites())
            ?? store.activeSite
            ?? AppStateStore.makeSyntheticPlaybackSite(key: item.site, name: "续播片源")
        var video = CmsVideo(id: item.id, title: item.title, poster: item.poster)
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode,
           let demoVideo = SimulatorDemoFixtures.videos.first(where: { $0.id == item.id })
        {
            video = demoVideo
        }
        #endif
        let detail = VideoDetailViewController(
            store: store,
            site: site,
            video: video,
            initialSources: [],
            autoResumeHistory: autoResume ? item : nil
        )
        MarcoZoomTransitionHelper.push(
            detail,
            on: navigationController,
            from: { [weak sourceView] in sourceView }
        )
    }

    private func presentQrBindScanner() {
        QrScannerViewController.present(
            from: self,
            title: "扫码导入配置",
            subtitle: "扫描电视或电脑端接收码 / 订阅二维码"
        ) { [weak self] scanned in
            guard let self = self,
                  let raw = scanned?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty
            else { return }
            if let parsed = WebdavBindCrypto.parseBindQrInput(raw) {
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    do {
                        let msg = try await self.store.executeBindTarget(parsed)
                        self.loadInitialData()
                        self.showToastAlert(title: "扫码绑定成功", message: msg)
                    } catch {
                        self.showToastAlert(title: "扫码绑定失败", message: error.localizedDescription)
                    }
                }
                return
            }
            if let url = URL(string: raw), url.scheme?.lowercased() == "marcomovie" {
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    do {
                        if let msg = try await self.store.handleDeepLink(url) {
                            self.loadInitialData()
                            self.showToastAlert(title: "扫码绑定成功", message: msg)
                        } else {
                            self.showToastAlert(title: "未识别的链接", message: raw)
                        }
                    } catch {
                        self.showToastAlert(title: "扫码绑定失败", message: error.localizedDescription)
                    }
                }
                return
            }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                do {
                    _ = try await self.store.addSubscriptionFromUrl(raw)
                    self.loadInitialData()
                } catch {
                    self.showToastAlert(title: "导入失败", message: error.localizedDescription)
                }
            }
        }
    }

    private func showToastAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        present(alert, animated: true)
    }

    private static func color(fromHex hex: UInt32) -> UIColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}
