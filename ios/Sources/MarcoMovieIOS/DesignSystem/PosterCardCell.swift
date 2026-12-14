// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Apple TV+ Poster Cards (2:3 Portrait & 16:9 Landscape) & Shelf Headers

import MarcoIOSCore
import UIKit

// MARK: - Card Value Model

public struct PosterCardModel: Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let badge: String?
    public let rating: String?
    public let posterURL: String?
    public let headers: [String: String]
    public let isPrivate: Bool
    public let progressFraction: Double?
    public let year: String?
    public let wantMotionComic: Bool
    public let isAnime: Bool

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        badge: String? = nil,
        rating: String? = nil,
        posterURL: String? = nil,
        headers: [String: String] = [:],
        isPrivate: Bool = false,
        progressFraction: Double? = nil,
        year: String? = nil,
        wantMotionComic: Bool = false,
        isAnime: Bool = false
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.badge = badge
        self.rating = rating
        self.posterURL = posterURL
        self.headers = headers
        self.isPrivate = isPrivate
        self.progressFraction = progressFraction
        self.year = year
        self.wantMotionComic = wantMotionComic
        self.isAnime = wantMotionComic ? false : isAnime
    }
}

// MARK: - Vertical 2:3 Poster Card Cell

/// Clean 2:3 vertical cinema poster cell with full-bleed continuous-corner artwork,
/// zero-blur lightweight capsule badges, self-sizing `MarcoScrimOverlayView`,
/// sync memory cache fast-path (no flash on scroll), optional bottom playback progress bar,
/// crisp 2-line title + 1-line subtitle, highlight spring animation, and iPad pointer lift.
public final class PosterCardCell: UICollectionViewCell, UIPointerInteractionDelegate {
    public static let reuseIdentifier = "PosterCardCell"

    private let shadowContainerView = UIView()
    private let posterContainerView = UIView()
    private let posterImageView = UIImageView()
    private let bottomScrimView = MarcoScrimOverlayView(
        colors: [.clear, UIColor.black.withAlphaComponent(0.62)],
        locations: [0.45, 1.0]
    )

    private let badgeContainerView = UIView()
    private let badgeLabel = UILabel()

    private let ratingContainerView = UIView()
    private let ratingStarView = UIImageView()
    private let ratingLabel = UILabel()

    private let progressTrackView = UIView()
    private let progressFillView = UIView()
    private var currentProgressFraction: CGFloat = 0
    private var ratingBottomWithProgressConstraint: NSLayoutConstraint?
    private var ratingBottomNoProgressConstraint: NSLayoutConstraint?

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    private var imageToken: PosterImageLoadToken?
    private var currentModelID: String?
    private var lastConfiguredModel: PosterCardModel?
    private var hasLoadedRealArtwork: Bool = false
    private var isLoadingArtwork: Bool = false
    public private(set) var needsArtworkReload: Bool = false
    private var lastShadowBounds: CGRect = .zero

    /// Source view used by `MarcoZoomTransitionHelper` on iOS 18+ to zoom smoothly out of the poster.
    public var zoomSourceView: UIView {
        posterContainerView
    }

    public var hasLoadedRealArtworkForTesting: Bool {
        hasLoadedRealArtwork
    }

    public var displayedPosterImageForTesting: UIImage? {
        posterImageView.image
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupHierarchy() {
        contentView.backgroundColor = .clear
        clipsToBounds = false
        contentView.clipsToBounds = false

        shadowContainerView.translatesAutoresizingMaskIntoConstraints = false
        shadowContainerView.backgroundColor = .clear
        shadowContainerView.layer.shadowColor = UIColor.black.cgColor
        shadowContainerView.layer.shadowOffset = CGSize(width: 0, height: 8)
        shadowContainerView.layer.shadowRadius = 14
        contentView.addSubview(shadowContainerView)

        posterContainerView.translatesAutoresizingMaskIntoConstraints = false
        posterContainerView.backgroundColor = MarcoColors.posterPlaceholderBase
        posterContainerView.applyContinuousCorners(MarcoRadii.poster)
        shadowContainerView.addSubview(posterContainerView)

        posterImageView.translatesAutoresizingMaskIntoConstraints = false
        posterImageView.contentMode = .scaleAspectFill
        posterImageView.clipsToBounds = true
        posterContainerView.addSubview(posterImageView)

        bottomScrimView.translatesAutoresizingMaskIntoConstraints = false
        bottomScrimView.isHidden = true
        posterContainerView.addSubview(bottomScrimView)

        // Lightweight translucent top-right badge capsule (zero offscreen Gaussian blur)
        badgeContainerView.translatesAutoresizingMaskIntoConstraints = false
        badgeContainerView.backgroundColor = UIColor(white: 0.08, alpha: 0.78)
        badgeContainerView.applyContinuousCorners(7)
        badgeContainerView.layer.borderWidth = 0.5
        badgeContainerView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        badgeContainerView.isHidden = true
        posterContainerView.addSubview(badgeContainerView)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = MarcoTypography.badge
        badgeLabel.textColor = .white
        badgeLabel.lineBreakMode = .byTruncatingTail
        badgeContainerView.addSubview(badgeLabel)

        // Lightweight translucent bottom-left rating capsule (zero offscreen Gaussian blur)
        ratingContainerView.translatesAutoresizingMaskIntoConstraints = false
        ratingContainerView.backgroundColor = UIColor(white: 0.08, alpha: 0.78)
        ratingContainerView.applyContinuousCorners(7)
        ratingContainerView.layer.borderWidth = 0.5
        ratingContainerView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        ratingContainerView.isHidden = true
        posterContainerView.addSubview(ratingContainerView)

        ratingStarView.translatesAutoresizingMaskIntoConstraints = false
        ratingStarView.image = MarcoSymbols.image(
            "star.fill",
            pointSize: 9.5,
            weight: .semibold,
            hierarchicalColor: MarcoColors.ratingGold
        )
        ratingStarView.contentMode = .scaleAspectFit
        ratingContainerView.addSubview(ratingStarView)

        ratingLabel.translatesAutoresizingMaskIntoConstraints = false
        ratingLabel.font = MarcoTypography.monospacedDigits(size: 11, weight: .semibold, textStyle: .caption2)
        ratingLabel.textColor = .white
        ratingContainerView.addSubview(ratingLabel)

        // Optional bottom playback progress bar
        progressTrackView.translatesAutoresizingMaskIntoConstraints = false
        progressTrackView.backgroundColor = UIColor.white.withAlphaComponent(0.28)
        progressTrackView.applyContinuousCorners(1.75)
        progressTrackView.isHidden = true
        posterContainerView.addSubview(progressTrackView)

        progressFillView.translatesAutoresizingMaskIntoConstraints = true
        progressFillView.backgroundColor = .white
        progressFillView.applyContinuousCorners(1.75)
        progressTrackView.addSubview(progressFillView)

        // Crisp 2-line title & 1-line subtitle below poster (enlarged on iPad for comfortable reading distance)
        let isPadIdiom = UIDevice.current.userInterfaceIdiom == .pad
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = isPadIdiom
            ? UIFontMetrics(forTextStyle: .callout).scaledFont(
                for: UIFont.systemFont(ofSize: 16.5, weight: .semibold),
                maximumPointSize: 21.0
            )
            : MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = isPadIdiom
            ? UIFontMetrics(forTextStyle: .footnote).scaledFont(
                for: UIFont.systemFont(ofSize: 13.5, weight: .regular),
                maximumPointSize: 17.0
            )
            : MarcoTypography.cardSubtitle
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(subtitleLabel)

        let aspectConstraint = shadowContainerView.heightAnchor.constraint(
            equalTo: shadowContainerView.widthAnchor,
            multiplier: 1.5
        )
        aspectConstraint.priority = UILayoutPriority(999)

        let subtitleBottomConstraint = subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor)
        subtitleBottomConstraint.priority = UILayoutPriority(950)

        let ratingWithProgress = ratingContainerView.bottomAnchor.constraint(equalTo: progressTrackView.topAnchor, constant: -6)
        let ratingNoProgress = ratingContainerView.bottomAnchor.constraint(equalTo: posterContainerView.bottomAnchor, constant: -8)
        ratingBottomWithProgressConstraint = ratingWithProgress
        ratingBottomNoProgressConstraint = ratingNoProgress

        NSLayoutConstraint.activate([
            shadowContainerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            shadowContainerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shadowContainerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspectConstraint,

            posterContainerView.topAnchor.constraint(equalTo: shadowContainerView.topAnchor),
            posterContainerView.leadingAnchor.constraint(equalTo: shadowContainerView.leadingAnchor),
            posterContainerView.trailingAnchor.constraint(equalTo: shadowContainerView.trailingAnchor),
            posterContainerView.bottomAnchor.constraint(equalTo: shadowContainerView.bottomAnchor),

            posterImageView.topAnchor.constraint(equalTo: posterContainerView.topAnchor),
            posterImageView.leadingAnchor.constraint(equalTo: posterContainerView.leadingAnchor),
            posterImageView.trailingAnchor.constraint(equalTo: posterContainerView.trailingAnchor),
            posterImageView.bottomAnchor.constraint(equalTo: posterContainerView.bottomAnchor),

            bottomScrimView.topAnchor.constraint(equalTo: posterContainerView.topAnchor),
            bottomScrimView.leadingAnchor.constraint(equalTo: posterContainerView.leadingAnchor),
            bottomScrimView.trailingAnchor.constraint(equalTo: posterContainerView.trailingAnchor),
            bottomScrimView.bottomAnchor.constraint(equalTo: posterContainerView.bottomAnchor),

            badgeContainerView.topAnchor.constraint(equalTo: posterContainerView.topAnchor, constant: 8),
            badgeContainerView.trailingAnchor.constraint(equalTo: posterContainerView.trailingAnchor, constant: -8),
            badgeContainerView.leadingAnchor.constraint(greaterThanOrEqualTo: posterContainerView.leadingAnchor, constant: 8),

            badgeLabel.topAnchor.constraint(equalTo: badgeContainerView.topAnchor, constant: 3),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainerView.bottomAnchor, constant: -3),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainerView.leadingAnchor, constant: 6.5),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainerView.trailingAnchor, constant: -6.5),

            ratingContainerView.leadingAnchor.constraint(equalTo: posterContainerView.leadingAnchor, constant: 8),
            ratingNoProgress,

            ratingStarView.leadingAnchor.constraint(equalTo: ratingContainerView.leadingAnchor, constant: 5.5),
            ratingStarView.centerYAnchor.constraint(equalTo: ratingContainerView.centerYAnchor),
            ratingStarView.widthAnchor.constraint(equalToConstant: 10),
            ratingStarView.heightAnchor.constraint(equalToConstant: 10),

            ratingLabel.leadingAnchor.constraint(equalTo: ratingStarView.trailingAnchor, constant: 3),
            ratingLabel.trailingAnchor.constraint(equalTo: ratingContainerView.trailingAnchor, constant: -6),
            ratingLabel.topAnchor.constraint(equalTo: ratingContainerView.topAnchor, constant: 3),
            ratingLabel.bottomAnchor.constraint(equalTo: ratingContainerView.bottomAnchor, constant: -3),

            progressTrackView.leadingAnchor.constraint(equalTo: posterContainerView.leadingAnchor, constant: 8),
            progressTrackView.trailingAnchor.constraint(equalTo: posterContainerView.trailingAnchor, constant: -8),
            progressTrackView.bottomAnchor.constraint(equalTo: posterContainerView.bottomAnchor, constant: -8),
            progressTrackView.heightAnchor.constraint(equalToConstant: 3.5),

            titleLabel.topAnchor.constraint(equalTo: shadowContainerView.bottomAnchor, constant: 8),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 1),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -1),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 1),
            subtitleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -1),
            subtitleBottomConstraint,
        ])

        updateSurfaceStyle()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let shadowBounds = shadowContainerView.bounds
        if shadowBounds != lastShadowBounds && shadowBounds.width > 0 && shadowBounds.height > 0 {
            lastShadowBounds = shadowBounds
            shadowContainerView.layer.shadowPath = UIBezierPath(
                roundedRect: shadowBounds,
                cornerRadius: MarcoRadii.poster
            ).cgPath
        }
        layoutProgressFill()
    }

    private func layoutProgressFill() {
        guard !progressTrackView.isHidden, currentProgressFraction > 0 else {
            if progressFillView.frame.width > 0 {
                progressFillView.frame = .zero
            }
            return
        }
        let trackBounds = progressTrackView.bounds
        guard trackBounds.width > 0, trackBounds.height > 0 else { return }
        let targetWidth = min(max(3.5, round(trackBounds.width * currentProgressFraction)), trackBounds.width)
        let targetFrame = CGRect(x: 0, y: 0, width: targetWidth, height: trackBounds.height)
        if progressFillView.frame != targetFrame {
            progressFillView.frame = targetFrame
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateSurfaceStyle()
        }
    }

    private func updateSurfaceStyle() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        shadowContainerView.layer.shadowOpacity = isDark ? 0.34 : 0.12
        posterContainerView.applyHairlineBorder(
            color: MarcoColors.hairlineBorder.resolvedColor(with: traitCollection)
        )
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        currentModelID = nil
        lastConfiguredModel = nil
        hasLoadedRealArtwork = false
        isLoadingArtwork = false
        needsArtworkReload = false
        shadowContainerView.transform = .identity
        posterImageView.image = nil
        badgeContainerView.isHidden = true
        ratingContainerView.isHidden = true
        currentProgressFraction = 0
        progressTrackView.isHidden = true
        progressFillView.frame = .zero
        if ratingBottomWithProgressConstraint?.isActive == true {
            ratingBottomWithProgressConstraint?.isActive = false
            ratingBottomNoProgressConstraint?.isActive = true
        }
        bottomScrimView.isHidden = true
        titleLabel.text = nil
        subtitleLabel.text = nil
    }

    public func configure(with model: PosterCardModel) {
        let previousModel = lastConfiguredModel
        let isSameModel = (currentModelID == model.id)
        let preserveExistingArtwork = isSameModel && hasLoadedRealArtwork && posterImageView.image != nil

        imageToken?.cancel()
        imageToken = nil
        isLoadingArtwork = false
        currentModelID = model.id
        lastConfiguredModel = model
        shadowContainerView.transform = .identity

        titleLabel.text = model.title
        if let subtitle = model.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
            subtitleLabel.text = subtitle
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
        }

        if let badge = model.badge?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty {
            badgeLabel.text = badge
            badgeContainerView.isHidden = false
        } else {
            badgeContainerView.isHidden = true
        }

        let hasRating: Bool
        if let rating = model.rating?.trimmingCharacters(in: .whitespacesAndNewlines), !rating.isEmpty {
            ratingLabel.text = rating
            ratingContainerView.isHidden = false
            hasRating = true
        } else {
            ratingContainerView.isHidden = true
            hasRating = false
        }

        let hasProgress: Bool
        if let progress = model.progressFraction, progress > 0.005 {
            currentProgressFraction = CGFloat(min(max(progress, 0.02), 1.0))
            progressTrackView.isHidden = false
            hasProgress = true
        } else {
            currentProgressFraction = 0
            progressTrackView.isHidden = true
            hasProgress = false
        }
        layoutProgressFill()

        if ratingBottomWithProgressConstraint?.isActive != hasProgress {
            ratingBottomWithProgressConstraint?.isActive = hasProgress
            ratingBottomNoProgressConstraint?.isActive = !hasProgress
        }
        bottomScrimView.isHidden = !(hasProgress || hasRating)

        let animeDecision = AnimeContextResolver.resolve(
            title: model.title,
            tag: model.subtitle,
            remarks: model.badge,
            wantMotionComic: model.wantMotionComic ? true : nil
        )
        let effectiveMotionComic = model.wantMotionComic || animeDecision.isMotionComic
        let effectiveAnime = !effectiveMotionComic && (model.isAnime || animeDecision.isAnime)

        // Synchronous memory cache fast-path: skip placeholder & cross-dissolve flash on instant hits.
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            maxPixelDimension: 540,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) {
            posterImageView.image = cached
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            return
        }

        // V11 Zero-Loss Guard: never flash a cell holding real artwork for the same model back to a blank placeholder.
        if preserveExistingArtwork {
            needsArtworkReload = false
            let prevUrl = (previousModel?.posterURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let nextUrl = (model.posterURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !nextUrl.isEmpty, nextUrl != prevUrl else {
                return
            }
            let expectedID = model.id
            imageToken = PosterImageLoader.shared.loadImage(
                urlString: model.posterURL,
                headers: model.headers,
                isPrivate: model.isPrivate,
                title: model.title,
                year: model.year,
                maxPixelDimension: 540,
                wantMotionComic: effectiveMotionComic,
                isAnime: effectiveAnime
            ) { [weak self] image in
                guard let self = self, self.currentModelID == expectedID, let image = image else { return }
                self.hasLoadedRealArtwork = true
                self.needsArtworkReload = false
                self.applyLoadedArtwork(image)
            }
            return
        }

        hasLoadedRealArtwork = false
        needsArtworkReload = true

        // Instant editorial studio placeholder prevents gray boxes during initial load.
        let placeholder = PosterImageLoader.makeStudioPlaceholder(
            title: model.title,
            subtitle: model.subtitle,
            seed: model.id,
            aspectRatio: 2.0 / 3.0,
            includeText: false
        )
        posterImageView.image = placeholder

        let expectedID = model.id
        isLoadingArtwork = true
        imageToken = PosterImageLoader.shared.loadImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            maxPixelDimension: 540,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) { [weak self] image in
            guard let self = self, self.currentModelID == expectedID else { return }
            self.isLoadingArtwork = false
            self.imageToken = nil
            if let image = image {
                self.hasLoadedRealArtwork = true
                self.needsArtworkReload = false
                self.applyLoadedArtwork(image)
            } else if !self.hasLoadedRealArtwork {
                self.needsArtworkReload = true
                let titledFallback = PosterImageLoader.makeStudioPlaceholder(
                    title: model.title,
                    subtitle: model.subtitle,
                    seed: model.id,
                    aspectRatio: 2.0 / 3.0,
                    includeText: true
                )
                self.posterImageView.image = titledFallback
            }
        }
    }

    private func applyLoadedArtwork(_ image: UIImage) {
        if UIAccessibility.isReduceMotionEnabled {
            posterImageView.image = image
        } else {
            UIView.transition(
                with: posterImageView,
                duration: 0.22,
                options: [.transitionCrossDissolve, .allowUserInteraction],
                animations: {
                    self.posterImageView.image = image
                }
            )
        }
    }

    /// Instantly adopts mirrored RAM artwork (from Hero / Detail / Scrape backfill) or retries
    /// loading artwork on `viewWillAppear`, `.marcoPosterArtworkDidResolve`, or network hot-switch.
    public func reloadArtworkIfNeeded(force: Bool = false) {
        guard !hasLoadedRealArtwork,
              let model = lastConfiguredModel,
              currentModelID == model.id
        else {
            return
        }
        let animeDecision = AnimeContextResolver.resolve(
            title: model.title,
            tag: model.subtitle,
            remarks: model.badge,
            wantMotionComic: model.wantMotionComic ? true : nil
        )
        let effectiveMotionComic = model.wantMotionComic || animeDecision.isMotionComic
        let effectiveAnime = !effectiveMotionComic && (model.isAnime || animeDecision.isAnime)
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            maxPixelDimension: 540,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) {
            imageToken?.cancel()
            imageToken = nil
            isLoadingArtwork = false
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            applyLoadedArtwork(cached)
            return
        }
        guard needsArtworkReload, (force || !isLoadingArtwork) else {
            return
        }
        configure(with: model)
    }

    /// Triggers subtle SF Symbol bounce feedback on the rating star icon.
    public func bounceRatingSymbol() {
        guard !ratingContainerView.isHidden else { return }
        MarcoSymbols.bounce(ratingStarView)
    }

    public override var isHighlighted: Bool {
        didSet {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            UIView.animate(
                withDuration: isHighlighted ? 0.14 : 0.28,
                delay: 0,
                usingSpringWithDamping: 0.76,
                initialSpringVelocity: 0.25,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: {
                    self.shadowContainerView.transform = self.isHighlighted
                        ? CGAffineTransform(scaleX: 0.962, y: 0.962)
                        : .identity
                }
            )
        }
    }

    public func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        let preview = UITargetedPreview(view: posterContainerView)
        return UIPointerStyle(effect: .lift(preview))
    }
}

// MARK: - Widescreen 16:9 Landscape Card Cell (Hero / Continue Watching / Episodes)

/// 16:9 widescreen artwork card engineered for iPad cinema shelves, Continue Watching strips,
/// and multi-column 16:9 episode still grids.
public final class LandscapeCardCell: UICollectionViewCell, UIPointerInteractionDelegate {
    public static let reuseIdentifier = "LandscapeCardCell"

    private let shadowContainerView = UIView()
    private let artworkContainerView = UIView()
    private let artworkImageView = UIImageView()
    private let bottomScrimView = MarcoScrimOverlayView(
        colors: [.clear, UIColor.black.withAlphaComponent(0.64)],
        locations: [0.42, 1.0]
    )

    private let badgeContainerView = UIView()
    private let badgeLabel = UILabel()

    private let playGlyphContainer = UIView()
    private let playGlyphView = UIImageView()

    private let progressTrackView = UIView()
    private let progressFillView = UIView()
    private var currentProgressFraction: CGFloat = 0
    private var playGlyphBottomWithProgressConstraint: NSLayoutConstraint?
    private var playGlyphBottomNoProgressConstraint: NSLayoutConstraint?

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()

    private var imageToken: PosterImageLoadToken?
    private var currentModelID: String?
    private var lastConfiguredModel: PosterCardModel?
    private var lastShowPlayGlyph: Bool = false
    private var hasLoadedRealArtwork: Bool = false
    private var isLoadingArtwork: Bool = false
    public private(set) var needsArtworkReload: Bool = false
    private var lastShadowBounds: CGRect = .zero

    public var zoomSourceView: UIView {
        artworkContainerView
    }

    public var hasLoadedRealArtworkForTesting: Bool {
        hasLoadedRealArtwork
    }

    public var displayedPosterImageForTesting: UIImage? {
        artworkImageView.image
    }

    /// Controls whether the understated bottom-right play glyph chip is displayed (ideal for episodes/continue watching).
    public var showsPlayGlyph: Bool = false {
        didSet {
            playGlyphContainer.isHidden = !showsPlayGlyph
        }
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupHierarchy() {
        contentView.backgroundColor = .clear
        clipsToBounds = false
        contentView.clipsToBounds = false

        shadowContainerView.translatesAutoresizingMaskIntoConstraints = false
        shadowContainerView.backgroundColor = .clear
        shadowContainerView.layer.shadowColor = UIColor.black.cgColor
        shadowContainerView.layer.shadowOffset = CGSize(width: 0, height: 8)
        shadowContainerView.layer.shadowRadius = 16
        contentView.addSubview(shadowContainerView)

        artworkContainerView.translatesAutoresizingMaskIntoConstraints = false
        artworkContainerView.backgroundColor = MarcoColors.posterPlaceholderBase
        artworkContainerView.applyContinuousCorners(MarcoRadii.card)
        shadowContainerView.addSubview(artworkContainerView)

        artworkImageView.translatesAutoresizingMaskIntoConstraints = false
        artworkImageView.contentMode = .scaleAspectFill
        artworkImageView.clipsToBounds = true
        artworkContainerView.addSubview(artworkImageView)

        bottomScrimView.translatesAutoresizingMaskIntoConstraints = false
        bottomScrimView.isHidden = true
        artworkContainerView.addSubview(bottomScrimView)

        // Lightweight translucent badge capsule (zero offscreen Gaussian blur)
        badgeContainerView.translatesAutoresizingMaskIntoConstraints = false
        badgeContainerView.backgroundColor = UIColor(white: 0.08, alpha: 0.78)
        badgeContainerView.applyContinuousCorners(8)
        badgeContainerView.layer.borderWidth = 0.5
        badgeContainerView.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        badgeContainerView.isHidden = true
        artworkContainerView.addSubview(badgeContainerView)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = MarcoTypography.badge
        badgeLabel.textColor = .white
        badgeLabel.lineBreakMode = .byTruncatingTail
        badgeContainerView.addSubview(badgeLabel)

        // Lightweight translucent play chip (zero offscreen Gaussian blur)
        playGlyphContainer.translatesAutoresizingMaskIntoConstraints = false
        playGlyphContainer.backgroundColor = UIColor(white: 0.08, alpha: 0.78)
        playGlyphContainer.applyContinuousCorners(16)
        playGlyphContainer.layer.borderWidth = 0.5
        playGlyphContainer.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
        playGlyphContainer.isHidden = true
        artworkContainerView.addSubview(playGlyphContainer)

        playGlyphView.translatesAutoresizingMaskIntoConstraints = false
        playGlyphView.image = MarcoSymbols.image("play.fill", pointSize: 12, weight: .semibold, hierarchicalColor: .white)
        playGlyphView.contentMode = .scaleAspectFit
        playGlyphContainer.addSubview(playGlyphView)

        progressTrackView.translatesAutoresizingMaskIntoConstraints = false
        progressTrackView.backgroundColor = UIColor.white.withAlphaComponent(0.28)
        progressTrackView.applyContinuousCorners(2)
        progressTrackView.isHidden = true
        artworkContainerView.addSubview(progressTrackView)

        progressFillView.translatesAutoresizingMaskIntoConstraints = true
        progressFillView.backgroundColor = .white
        progressFillView.applyContinuousCorners(2)
        progressTrackView.addSubview(progressFillView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(titleLabel)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = MarcoTypography.cardSubtitle
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(subtitleLabel)

        let aspectConstraint = shadowContainerView.heightAnchor.constraint(
            equalTo: shadowContainerView.widthAnchor,
            multiplier: 9.0 / 16.0
        )
        aspectConstraint.priority = UILayoutPriority(999)

        let subtitleBottomConstraint = subtitleLabel.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor)
        subtitleBottomConstraint.priority = UILayoutPriority(950)

        let playWithProgress = playGlyphContainer.bottomAnchor.constraint(equalTo: progressTrackView.topAnchor, constant: -8)
        let playNoProgress = playGlyphContainer.bottomAnchor.constraint(equalTo: artworkContainerView.bottomAnchor, constant: -10)
        playGlyphBottomWithProgressConstraint = playWithProgress
        playGlyphBottomNoProgressConstraint = playNoProgress

        NSLayoutConstraint.activate([
            shadowContainerView.topAnchor.constraint(equalTo: contentView.topAnchor),
            shadowContainerView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            shadowContainerView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            aspectConstraint,

            artworkContainerView.topAnchor.constraint(equalTo: shadowContainerView.topAnchor),
            artworkContainerView.leadingAnchor.constraint(equalTo: shadowContainerView.leadingAnchor),
            artworkContainerView.trailingAnchor.constraint(equalTo: shadowContainerView.trailingAnchor),
            artworkContainerView.bottomAnchor.constraint(equalTo: shadowContainerView.bottomAnchor),

            artworkImageView.topAnchor.constraint(equalTo: artworkContainerView.topAnchor),
            artworkImageView.leadingAnchor.constraint(equalTo: artworkContainerView.leadingAnchor),
            artworkImageView.trailingAnchor.constraint(equalTo: artworkContainerView.trailingAnchor),
            artworkImageView.bottomAnchor.constraint(equalTo: artworkContainerView.bottomAnchor),

            bottomScrimView.topAnchor.constraint(equalTo: artworkContainerView.topAnchor),
            bottomScrimView.leadingAnchor.constraint(equalTo: artworkContainerView.leadingAnchor),
            bottomScrimView.trailingAnchor.constraint(equalTo: artworkContainerView.trailingAnchor),
            bottomScrimView.bottomAnchor.constraint(equalTo: artworkContainerView.bottomAnchor),

            badgeContainerView.topAnchor.constraint(equalTo: artworkContainerView.topAnchor, constant: 10),
            badgeContainerView.trailingAnchor.constraint(equalTo: artworkContainerView.trailingAnchor, constant: -10),
            badgeContainerView.leadingAnchor.constraint(greaterThanOrEqualTo: artworkContainerView.leadingAnchor, constant: 10),

            badgeLabel.topAnchor.constraint(equalTo: badgeContainerView.topAnchor, constant: 3.5),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainerView.bottomAnchor, constant: -3.5),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainerView.leadingAnchor, constant: 7.5),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainerView.trailingAnchor, constant: -7.5),

            playGlyphContainer.trailingAnchor.constraint(equalTo: artworkContainerView.trailingAnchor, constant: -10),
            playNoProgress,
            playGlyphContainer.widthAnchor.constraint(equalToConstant: 32),
            playGlyphContainer.heightAnchor.constraint(equalToConstant: 32),

            playGlyphView.centerXAnchor.constraint(equalTo: playGlyphContainer.centerXAnchor, constant: 1),
            playGlyphView.centerYAnchor.constraint(equalTo: playGlyphContainer.centerYAnchor),

            progressTrackView.leadingAnchor.constraint(equalTo: artworkContainerView.leadingAnchor, constant: 10),
            progressTrackView.trailingAnchor.constraint(equalTo: artworkContainerView.trailingAnchor, constant: -10),
            progressTrackView.bottomAnchor.constraint(equalTo: artworkContainerView.bottomAnchor, constant: -10),
            progressTrackView.heightAnchor.constraint(equalToConstant: 4),

            titleLabel.topAnchor.constraint(equalTo: shadowContainerView.bottomAnchor, constant: 9),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            subtitleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            subtitleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -2),
            subtitleBottomConstraint,
        ])

        updateSurfaceStyle()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let shadowBounds = shadowContainerView.bounds
        if shadowBounds != lastShadowBounds && shadowBounds.width > 0 && shadowBounds.height > 0 {
            lastShadowBounds = shadowBounds
            shadowContainerView.layer.shadowPath = UIBezierPath(
                roundedRect: shadowBounds,
                cornerRadius: MarcoRadii.card
            ).cgPath
        }
        layoutProgressFill()
    }

    private func layoutProgressFill() {
        guard !progressTrackView.isHidden, currentProgressFraction > 0 else {
            if progressFillView.frame.width > 0 {
                progressFillView.frame = .zero
            }
            return
        }
        let trackBounds = progressTrackView.bounds
        guard trackBounds.width > 0, trackBounds.height > 0 else { return }
        let targetWidth = min(max(4.0, round(trackBounds.width * currentProgressFraction)), trackBounds.width)
        let targetFrame = CGRect(x: 0, y: 0, width: targetWidth, height: trackBounds.height)
        if progressFillView.frame != targetFrame {
            progressFillView.frame = targetFrame
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateSurfaceStyle()
        }
    }

    private func updateSurfaceStyle() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        shadowContainerView.layer.shadowOpacity = isDark ? 0.36 : 0.13
        artworkContainerView.applyHairlineBorder(
            color: MarcoColors.hairlineBorder.resolvedColor(with: traitCollection)
        )
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        currentModelID = nil
        lastConfiguredModel = nil
        lastShowPlayGlyph = false
        hasLoadedRealArtwork = false
        isLoadingArtwork = false
        needsArtworkReload = false
        shadowContainerView.transform = .identity
        artworkImageView.image = nil
        badgeContainerView.isHidden = true
        currentProgressFraction = 0
        progressTrackView.isHidden = true
        progressFillView.frame = .zero
        if playGlyphBottomWithProgressConstraint?.isActive == true {
            playGlyphBottomWithProgressConstraint?.isActive = false
            playGlyphBottomNoProgressConstraint?.isActive = true
        }
        bottomScrimView.isHidden = true
        showsPlayGlyph = false
        titleLabel.text = nil
        subtitleLabel.text = nil
    }

    public func configure(with model: PosterCardModel, showPlayGlyph: Bool = false) {
        let previousModel = lastConfiguredModel
        let isSameModel = (currentModelID == model.id)
        let preserveExistingArtwork = isSameModel && hasLoadedRealArtwork && artworkImageView.image != nil

        imageToken?.cancel()
        imageToken = nil
        isLoadingArtwork = false
        currentModelID = model.id
        lastConfiguredModel = model
        lastShowPlayGlyph = showPlayGlyph
        shadowContainerView.transform = .identity
        showsPlayGlyph = showPlayGlyph

        titleLabel.text = model.title
        if let subtitle = model.subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
            subtitleLabel.text = subtitle
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
        }

        if let badge = model.badge?.trimmingCharacters(in: .whitespacesAndNewlines), !badge.isEmpty {
            badgeLabel.text = badge
            badgeContainerView.isHidden = false
        } else {
            badgeContainerView.isHidden = true
        }

        let hasProgress: Bool
        if let progress = model.progressFraction, progress > 0.005 {
            currentProgressFraction = CGFloat(min(max(progress, 0.02), 1.0))
            progressTrackView.isHidden = false
            hasProgress = true
        } else {
            currentProgressFraction = 0
            progressTrackView.isHidden = true
            hasProgress = false
        }
        layoutProgressFill()

        if playGlyphBottomWithProgressConstraint?.isActive != hasProgress {
            playGlyphBottomWithProgressConstraint?.isActive = hasProgress
            playGlyphBottomNoProgressConstraint?.isActive = !hasProgress
        }
        bottomScrimView.isHidden = !(hasProgress || showPlayGlyph)

        let animeDecision = AnimeContextResolver.resolve(
            title: model.title,
            tag: model.subtitle,
            remarks: model.badge,
            wantMotionComic: model.wantMotionComic ? true : nil
        )
        let effectiveMotionComic = model.wantMotionComic || animeDecision.isMotionComic
        let effectiveAnime = !effectiveMotionComic && (model.isAnime || animeDecision.isAnime)

        // Synchronous memory cache fast-path: skip placeholder & cross-dissolve flash on instant hits.
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            maxPixelDimension: 780,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) {
            artworkImageView.image = cached
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            return
        }

        // V11 Zero-Loss Guard: preserve loaded real artwork for the same model across rebinds or network switches.
        if preserveExistingArtwork {
            needsArtworkReload = false
            let prevUrl = (previousModel?.posterURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let nextUrl = (model.posterURL ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !nextUrl.isEmpty, nextUrl != prevUrl else {
                return
            }
            let expectedID = model.id
            imageToken = PosterImageLoader.shared.loadImage(
                urlString: model.posterURL,
                headers: model.headers,
                isPrivate: model.isPrivate,
                title: model.title,
                year: model.year,
                maxPixelDimension: 780,
                wantMotionComic: effectiveMotionComic,
                isAnime: effectiveAnime
            ) { [weak self] image in
                guard let self = self, self.currentModelID == expectedID, let image = image else { return }
                self.hasLoadedRealArtwork = true
                self.needsArtworkReload = false
                self.applyLoadedArtwork(image)
            }
            return
        }

        hasLoadedRealArtwork = false
        needsArtworkReload = true

        let placeholder = PosterImageLoader.makeStudioPlaceholder(
            title: model.title,
            subtitle: model.subtitle,
            seed: model.id,
            aspectRatio: 16.0 / 9.0,
            includeText: false
        )
        artworkImageView.image = placeholder

        let expectedID = model.id
        isLoadingArtwork = true
        imageToken = PosterImageLoader.shared.loadImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            maxPixelDimension: 780,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) { [weak self] image in
            guard let self = self, self.currentModelID == expectedID else { return }
            self.isLoadingArtwork = false
            self.imageToken = nil
            if let image = image {
                self.hasLoadedRealArtwork = true
                self.needsArtworkReload = false
                self.applyLoadedArtwork(image)
            } else if !self.hasLoadedRealArtwork {
                self.needsArtworkReload = true
                let titledFallback = PosterImageLoader.makeStudioPlaceholder(
                    title: model.title,
                    subtitle: model.subtitle,
                    seed: model.id,
                    aspectRatio: 16.0 / 9.0,
                    includeText: true
                )
                self.artworkImageView.image = titledFallback
            }
        }
    }

    private func applyLoadedArtwork(_ image: UIImage) {
        if UIAccessibility.isReduceMotionEnabled {
            artworkImageView.image = image
        } else {
            UIView.transition(
                with: artworkImageView,
                duration: 0.22,
                options: [.transitionCrossDissolve, .allowUserInteraction],
                animations: {
                    self.artworkImageView.image = image
                }
            )
        }
    }

    /// Instantly adopts mirrored RAM artwork or retries loading on `viewWillAppear`, `.marcoPosterArtworkDidResolve`, or network switch.
    public func reloadArtworkIfNeeded(force: Bool = false) {
        guard !hasLoadedRealArtwork,
              let model = lastConfiguredModel,
              currentModelID == model.id
        else {
            return
        }
        let animeDecision = AnimeContextResolver.resolve(
            title: model.title,
            tag: model.subtitle,
            remarks: model.badge,
            wantMotionComic: model.wantMotionComic ? true : nil
        )
        let effectiveMotionComic = model.wantMotionComic || animeDecision.isMotionComic
        let effectiveAnime = !effectiveMotionComic && (model.isAnime || animeDecision.isAnime)
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: model.posterURL,
            headers: model.headers,
            isPrivate: model.isPrivate,
            title: model.title,
            year: model.year,
            maxPixelDimension: 780,
            wantMotionComic: effectiveMotionComic,
            isAnime: effectiveAnime
        ) {
            imageToken?.cancel()
            imageToken = nil
            isLoadingArtwork = false
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            applyLoadedArtwork(cached)
            return
        }
        guard needsArtworkReload, (force || !isLoadingArtwork) else {
            return
        }
        configure(with: model, showPlayGlyph: lastShowPlayGlyph)
    }

    public func bouncePlayGlyph() {
        guard !playGlyphContainer.isHidden else { return }
        MarcoSymbols.bounce(playGlyphView)
    }

    public override var isHighlighted: Bool {
        didSet {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            UIView.animate(
                withDuration: isHighlighted ? 0.14 : 0.28,
                delay: 0,
                usingSpringWithDamping: 0.76,
                initialSpringVelocity: 0.25,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: {
                    self.shadowContainerView.transform = self.isHighlighted
                        ? CGAffineTransform(scaleX: 0.968, y: 0.968)
                        : .identity
                }
            )
        }
    }

    public func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        let preview = UITargetedPreview(view: artworkContainerView)
        return UIPointerStyle(effect: .lift(preview))
    }
}

// MARK: - Apple TV+ Shelf Section Header

/// Editorial section header featuring bold title, optional subtitle, and "查看全部" chevron action button.
public final class ShelfHeaderReusableView: UICollectionReusableView, UIPointerInteractionDelegate {
    public static let reuseIdentifier = "ShelfHeaderReusableView"
    public static let elementKind = UICollectionView.elementKindSectionHeader

    private let titleStack = UIStackView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let actionButton = UIButton(type: .system)

    private var actionHandler: (() -> Void)?
    private var currentBackdropPrimaryInk: UIColor?
    private var currentBackdropSecondaryInk: UIColor?

    private static var actionFont: UIFont {
        UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 12.5, weight: .semibold),
            maximumPointSize: 16
        )
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = .clear

        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.axis = .vertical
        titleStack.spacing = 2
        titleStack.alignment = .leading
        addSubview(titleStack)

        titleLabel.font = MarcoTypography.sectionHeader
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleStack.addArrangedSubview(titleLabel)

        subtitleLabel.font = MarcoTypography.cardSubtitle
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail
        subtitleLabel.isHidden = true
        titleStack.addArrangedSubview(subtitleLabel)

        actionButton.translatesAutoresizingMaskIntoConstraints = false
        actionButton.isHidden = true
        actionButton.addTarget(self, action: #selector(handleActionTap), for: .touchUpInside)
        actionButton.addInteraction(UIPointerInteraction(delegate: self))
        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(actionButton)

        NSLayoutConstraint.activate([
            titleStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleStack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            titleStack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            titleStack.trailingAnchor.constraint(lessThanOrEqualTo: actionButton.leadingAnchor, constant: -12),

            actionButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            actionButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if #available(iOS 15.0, *) {
            // Capsule corner geometry is managed by UIButton.Configuration.
        } else if !actionButton.isHidden, actionButton.bounds.height > 0 {
            actionButton.layer.cornerRadius = actionButton.bounds.height * 0.5
            actionButton.layer.cornerCurve = .continuous
            actionButton.clipsToBounds = true
        }
    }

    public override func prepareForReuse() {
        super.prepareForReuse()
        titleLabel.text = nil
        subtitleLabel.text = nil
        subtitleLabel.isHidden = true
        currentBackdropPrimaryInk = nil
        currentBackdropSecondaryInk = nil
        titleLabel.textColor = MarcoColors.primaryText
        subtitleLabel.textColor = MarcoColors.secondaryText
        actionHandler = nil
        actionButton.menu = nil
        actionButton.showsMenuAsPrimaryAction = false
        clearActionButtonContent()
        actionButton.isHidden = true
    }

    public func configure(
        title: String,
        subtitle: String? = nil,
        actionTitle: String = "查看全部",
        menu: UIMenu? = nil,
        onAction: (() -> Void)? = nil
    ) {
        titleLabel.text = title
        titleLabel.textColor = currentBackdropPrimaryInk ?? MarcoColors.primaryText
        if let subtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines), !subtitle.isEmpty {
            subtitleLabel.text = subtitle
            subtitleLabel.textColor = currentBackdropSecondaryInk ?? MarcoColors.secondaryText
            subtitleLabel.isHidden = false
        } else {
            subtitleLabel.text = nil
            subtitleLabel.isHidden = true
        }

        actionHandler = onAction
        actionButton.menu = nil
        actionButton.showsMenuAsPrimaryAction = false
        let hasAction = (menu != nil) || (onAction != nil)
        actionButton.isHidden = !hasAction
        if hasAction {
            configureActionButton(title: actionTitle)
            if let menu = menu {
                actionButton.menu = menu
                actionButton.showsMenuAsPrimaryAction = true
            }
            if let secondary = currentBackdropSecondaryInk {
                applyActionButtonInk(secondary)
            }
        } else {
            clearActionButtonContent()
        }
    }

    /// Directly updates header typography and trailing action capsule ink against a dynamic cinema backdrop
    /// with zero subview hierarchy scanning during 120Hz scrolling.
    public func applyBackdropInk(primary: UIColor, secondary: UIColor) {
        currentBackdropPrimaryInk = primary
        currentBackdropSecondaryInk = secondary
        titleLabel.textColor = primary
        subtitleLabel.textColor = secondary
        guard !actionButton.isHidden else { return }
        applyActionButtonInk(secondary)
    }

    private func clearActionButtonContent() {
        if #available(iOS 15.0, *) {
            actionButton.configuration = nil
        }
        actionButton.setTitle(nil, for: .normal)
        actionButton.setImage(nil, for: .normal)
        actionButton.backgroundColor = .clear
    }

    private func configureActionButton(title: String) {
        let ink = currentBackdropSecondaryInk ?? MarcoColors.secondaryText
        let chevron = MarcoSymbols.image(
            "chevron.right",
            pointSize: 11.5,
            weight: .semibold
        )

        if #available(iOS 15.0, *) {
            var cfg = UIButton.Configuration.plain()
            var attr = AttributedString(title)
            attr.font = Self.actionFont
            cfg.attributedTitle = attr
            cfg.image = chevron
            cfg.imagePlacement = .trailing
            cfg.imagePadding = 3.5
            cfg.baseForegroundColor = ink
            cfg.cornerStyle = .capsule
            cfg.background.backgroundColor = MarcoColors.subtleFill
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 8)
            actionButton.configuration = cfg
        } else {
            actionButton.setTitle(title, for: .normal)
            actionButton.setTitleColor(ink, for: .normal)
            actionButton.titleLabel?.font = Self.actionFont
            actionButton.setImage(chevron, for: .normal)
            actionButton.tintColor = ink
            actionButton.backgroundColor = MarcoColors.subtleFill
            actionButton.semanticContentAttribute = .forceRightToLeft
            actionButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 8)
            actionButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: 4, bottom: 0, right: -4)
            setNeedsLayout()
        }
    }

    private func applyActionButtonInk(_ ink: UIColor) {
        let capsuleFill = ink.withAlphaComponent(0.11)
        if #available(iOS 15.0, *) {
            if var cfg = actionButton.configuration {
                cfg.baseForegroundColor = ink
                cfg.background.backgroundColor = capsuleFill
                actionButton.configuration = cfg
            }
        } else {
            actionButton.tintColor = ink
            actionButton.setTitleColor(ink, for: .normal)
            actionButton.backgroundColor = capsuleFill
        }
    }

    @objc private func handleActionTap() {
        MarcoHaptics.selection()
        actionHandler?()
    }

    public func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        let preview = UITargetedPreview(view: actionButton)
        return UIPointerStyle(effect: .highlight(preview))
    }
}
