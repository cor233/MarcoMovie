// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Stage 1 Full-Bleed Immersive Poster Detail Page, Unified 52pt Route Control Card,
// < 2.0s Fast First-Paint & Stage 2 Split Mini-Player Handoff

import MarcoIOSCore
import UIKit

private final class DetailCapsulePillButton: UIButton {
    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.65 : 1.0
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerCurve = .continuous
        layer.cornerRadius = bounds.height * 0.5
    }
}

// MARK: - Shared Detail Franchise Season Item

internal struct DetailSiblingSeasonItem: Hashable, Sendable {
    let seasonNumber: Int
    let label: String
    let site: CmsSite
    let video: CmsVideo
}

// MARK: - Shared Compact Episode Index Pill Cell (Row 1)

internal final class EpisodeIndexPillCell: UICollectionViewCell {
    static let reuseIdentifier = "EpisodeIndexPillCell"

    static var titleFont: UIFont {
        MarcoTypography.monospacedDigits(size: 13.5, weight: .semibold, textStyle: .footnote)
    }

    private let pillView = UIView()
    private let label = UILabel()
    private let watchedDot = UIView()
    private var lastIsFocused: Bool = false
    private var lastIsWatched: Bool = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        pillView.translatesAutoresizingMaskIntoConstraints = false
        pillView.clipsToBounds = true
        pillView.layer.cornerCurve = .continuous
        pillView.layer.cornerRadius = 17.0
        contentView.addSubview(pillView)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = Self.titleFont
        label.textAlignment = .center
        label.lineBreakMode = .byTruncatingTail
        pillView.addSubview(label)

        watchedDot.translatesAutoresizingMaskIntoConstraints = false
        watchedDot.layer.cornerRadius = 2.5
        watchedDot.backgroundColor = MarcoColors.ratingGold
        watchedDot.isHidden = true
        pillView.addSubview(watchedDot)

        NSLayoutConstraint.activate([
            pillView.topAnchor.constraint(equalTo: contentView.topAnchor),
            pillView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pillView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            label.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            label.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -10),

            watchedDot.topAnchor.constraint(equalTo: pillView.topAnchor, constant: 5),
            watchedDot.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -5),
            watchedDot.widthAnchor.constraint(equalToConstant: 5),
            watchedDot.heightAnchor.constraint(equalToConstant: 5),
        ])
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        contentView.layoutIfNeeded()
        let h = pillView.bounds.height > 1.0 ? pillView.bounds.height : 34.0
        pillView.layer.cornerCurve = .continuous
        pillView.layer.cornerRadius = h * 0.5
        pillView.clipsToBounds = true
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) {
            applyPillAppearance()
        }
    }

    func configure(text: String, isFocused: Bool, isWatched: Bool) {
        label.text = text
        lastIsFocused = isFocused
        lastIsWatched = isWatched
        watchedDot.isHidden = !isWatched
        applyPillAppearance()
    }

    private func applyPillAppearance() {
        pillView.clipsToBounds = true
        if lastIsFocused {
            pillView.backgroundColor = MarcoColors.accentTint
            label.textColor = .white
            pillView.layer.borderWidth = 0
            pillView.layer.borderColor = nil
        } else {
            pillView.backgroundColor = MarcoColors.cardSurface
            label.textColor = lastIsWatched ? MarcoColors.accentTint : MarcoColors.primaryText
            let borderColor = lastIsWatched
                ? MarcoColors.accentTint.withAlphaComponent(0.42)
                : MarcoColors.hairlineBorder
            pillView.applyHairlineBorder(color: borderColor.resolvedColor(with: traitCollection))
        }
    }
}

// MARK: - Shared Rich 16:9 Episode Still Card Cell (Row 2, responsive 220pt iPhone / 256pt iPad / Duo 2-col)

internal final class EpisodeStillCardCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "EpisodeStillCardCell"

    private let card = UIView()
    private let stillView = UIImageView()
    private var stillHeightConstraint: NSLayoutConstraint?
    private var verticalCardConstraints: [NSLayoutConstraint] = []
    private var horizontalCardConstraints: [NSLayoutConstraint] = []
    private var isHorizontalSingleMode: Bool = false
    private let stillBottomScrimLayer = CAGradientLayer()
    private let episodeFallbackBadgeLabel = UILabel()
    private let focusedPlayBadge = UIView()
    private let focusedPlayIconView = UIImageView()
    private let techBadgeLabel = UILabel()
    private let progressTrack = UIView()
    private let progressFill = UIView()
    private var progressWidthConstraint: NSLayoutConstraint?
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let overviewLabel = UILabel()
    private var imageToken: PosterImageLoadToken?
    private var configuredEpisodeKey: String = ""
    private var configuredIsFocused: Bool = false

    var hasVisibleStillImage: Bool {
        guard let img = stillView.image else { return false }
        return img.size.width > 0 && img.size.height > 0
    }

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
        card.applyContinuousCorners(MarcoRadii.card)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        stillView.translatesAutoresizingMaskIntoConstraints = false
        stillView.contentMode = .scaleAspectFill
        stillView.clipsToBounds = true
        stillView.backgroundColor = MarcoColors.posterPlaceholderBase
        card.addSubview(stillView)

        stillBottomScrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        stillBottomScrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        stillBottomScrimLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.24).cgColor,
            UIColor.black.withAlphaComponent(0.58).cgColor,
        ]
        stillBottomScrimLayer.locations = [0.0, 0.52, 1.0]
        stillView.layer.addSublayer(stillBottomScrimLayer)

        episodeFallbackBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        episodeFallbackBadgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        episodeFallbackBadgeLabel.textColor = UIColor.white.withAlphaComponent(0.84)
        episodeFallbackBadgeLabel.textAlignment = .center
        episodeFallbackBadgeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.32)
        episodeFallbackBadgeLabel.applyContinuousCorners(9)
        episodeFallbackBadgeLabel.layer.borderWidth = 0.6
        episodeFallbackBadgeLabel.layer.borderColor = UIColor.white.withAlphaComponent(0.18).cgColor
        episodeFallbackBadgeLabel.isUserInteractionEnabled = false
        episodeFallbackBadgeLabel.isHidden = true
        stillView.addSubview(episodeFallbackBadgeLabel)

        focusedPlayBadge.translatesAutoresizingMaskIntoConstraints = false
        focusedPlayBadge.backgroundColor = UIColor.black.withAlphaComponent(0.56)
        focusedPlayBadge.layer.cornerCurve = .continuous
        focusedPlayBadge.layer.cornerRadius = 16
        focusedPlayBadge.layer.borderWidth = 0.75
        focusedPlayBadge.layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor
        focusedPlayBadge.isUserInteractionEnabled = false
        focusedPlayBadge.isHidden = true
        stillView.addSubview(focusedPlayBadge)

        focusedPlayIconView.translatesAutoresizingMaskIntoConstraints = false
        focusedPlayIconView.image = MarcoSymbols.image("play.fill", pointSize: 12, weight: .bold)?
            .withRenderingMode(.alwaysTemplate)
        focusedPlayIconView.tintColor = .white
        focusedPlayIconView.contentMode = .scaleAspectFit
        focusedPlayIconView.isUserInteractionEnabled = false
        focusedPlayBadge.addSubview(focusedPlayIconView)

        techBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        techBadgeLabel.font = MarcoTypography.badge
        techBadgeLabel.textColor = .white
        techBadgeLabel.backgroundColor = UIColor.black.withAlphaComponent(0.64)
        techBadgeLabel.applyContinuousCorners(6)
        techBadgeLabel.isHidden = true
        stillView.addSubview(techBadgeLabel)

        progressTrack.translatesAutoresizingMaskIntoConstraints = false
        progressTrack.backgroundColor = UIColor.white.withAlphaComponent(0.28)
        progressTrack.applyContinuousCorners(1.5)
        progressTrack.isHidden = true
        stillView.addSubview(progressTrack)

        progressFill.translatesAutoresizingMaskIntoConstraints = false
        progressFill.backgroundColor = MarcoColors.accentTint
        progressFill.applyContinuousCorners(1.5)
        progressTrack.addSubview(progressFill)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(titleLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = MarcoTypography.caption
        metaLabel.textColor = MarcoColors.tertiaryText
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(metaLabel)

        overviewLabel.translatesAutoresizingMaskIntoConstraints = false
        overviewLabel.font = MarcoTypography.cardSubtitle
        overviewLabel.textColor = MarcoColors.secondaryText
        overviewLabel.numberOfLines = 2
        overviewLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(overviewLabel)

        let pw = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: 0.01)
        progressWidthConstraint = pw

        let stillH = stillView.heightAnchor.constraint(equalToConstant: 124)
        stillHeightConstraint = stillH

        verticalCardConstraints = [
            stillView.topAnchor.constraint(equalTo: card.topAnchor),
            stillView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stillView.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            stillH,

            titleLabel.topAnchor.constraint(equalTo: stillView.bottomAnchor, constant: 9),
            titleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 11),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -11),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 2),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            overviewLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 4),
            overviewLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            overviewLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            overviewLabel.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -9),
        ]

        horizontalCardConstraints = [
            stillView.topAnchor.constraint(equalTo: card.topAnchor),
            stillView.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            stillView.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            stillView.widthAnchor.constraint(equalToConstant: 218),

            titleLabel.topAnchor.constraint(equalTo: card.topAnchor, constant: 16),
            titleLabel.leadingAnchor.constraint(equalTo: stillView.trailingAnchor, constant: 16),
            titleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 5),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            overviewLabel.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 6),
            overviewLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            overviewLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            overviewLabel.bottomAnchor.constraint(lessThanOrEqualTo: card.bottomAnchor, constant: -14),
        ]

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            episodeFallbackBadgeLabel.centerXAnchor.constraint(equalTo: stillView.centerXAnchor),
            episodeFallbackBadgeLabel.centerYAnchor.constraint(equalTo: stillView.centerYAnchor),
            episodeFallbackBadgeLabel.heightAnchor.constraint(equalToConstant: 26),
            episodeFallbackBadgeLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            episodeFallbackBadgeLabel.leadingAnchor.constraint(greaterThanOrEqualTo: stillView.leadingAnchor, constant: 12),
            episodeFallbackBadgeLabel.trailingAnchor.constraint(lessThanOrEqualTo: stillView.trailingAnchor, constant: -12),

            focusedPlayBadge.centerXAnchor.constraint(equalTo: stillView.centerXAnchor),
            focusedPlayBadge.centerYAnchor.constraint(equalTo: stillView.centerYAnchor),
            focusedPlayBadge.widthAnchor.constraint(equalToConstant: 32),
            focusedPlayBadge.heightAnchor.constraint(equalToConstant: 32),

            focusedPlayIconView.centerXAnchor.constraint(equalTo: focusedPlayBadge.centerXAnchor, constant: 1),
            focusedPlayIconView.centerYAnchor.constraint(equalTo: focusedPlayBadge.centerYAnchor),
            focusedPlayIconView.widthAnchor.constraint(equalToConstant: 13),
            focusedPlayIconView.heightAnchor.constraint(equalToConstant: 13),

            techBadgeLabel.topAnchor.constraint(equalTo: stillView.topAnchor, constant: 8),
            techBadgeLabel.trailingAnchor.constraint(equalTo: stillView.trailingAnchor, constant: -8),
            techBadgeLabel.heightAnchor.constraint(equalToConstant: 20),

            progressTrack.leadingAnchor.constraint(equalTo: stillView.leadingAnchor, constant: 8),
            progressTrack.trailingAnchor.constraint(equalTo: stillView.trailingAnchor, constant: -8),
            progressTrack.bottomAnchor.constraint(equalTo: stillView.bottomAnchor, constant: -7),
            progressTrack.heightAnchor.constraint(equalToConstant: 3),

            progressFill.topAnchor.constraint(equalTo: progressTrack.topAnchor),
            progressFill.leadingAnchor.constraint(equalTo: progressTrack.leadingAnchor),
            progressFill.bottomAnchor.constraint(equalTo: progressTrack.bottomAnchor),
            pw,
        ])
        NSLayoutConstraint.activate(verticalCardConstraints)
    }

    private func applyHorizontalSingleMode(_ horizontal: Bool) {
        guard isHorizontalSingleMode != horizontal else { return }
        isHorizontalSingleMode = horizontal
        if horizontal {
            NSLayoutConstraint.deactivate(verticalCardConstraints)
            NSLayoutConstraint.activate(horizontalCardConstraints)
            titleLabel.font = UIFont.systemFont(ofSize: 16.5, weight: .semibold)
            titleLabel.numberOfLines = 2
            overviewLabel.numberOfLines = 3
        } else {
            NSLayoutConstraint.deactivate(horizontalCardConstraints)
            NSLayoutConstraint.activate(verticalCardConstraints)
            titleLabel.font = MarcoTypography.cardTitle
            titleLabel.numberOfLines = 1
            overviewLabel.numberOfLines = 2
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !isHorizontalSingleMode, bounds.width > 1.0 {
            let targetStillH: CGFloat
            if bounds.width >= 200.0 && bounds.width <= 228.0 {
                // Standard iPhone / horizontal carousel 220pt card keeps exact 124pt 16:9 still height
                targetStillH = 124.0
            } else {
                // Match exact 16:9 still height to card width so iPad multi-column cards never have an internal black void
                targetStillH = max(86.0, min(196.0, round(bounds.width * 9.0 / 16.0)))
            }
            if let sh = stillHeightConstraint, abs(sh.constant - targetStillH) > 0.5 {
                sh.constant = targetStillH
            }
        }
        contentView.layoutIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let stillBounds = stillView.bounds
        let scrimH = stillBounds.height * 0.58
        stillBottomScrimLayer.frame = CGRect(
            x: 0,
            y: stillBounds.height - scrimH,
            width: stillBounds.width,
            height: scrimH
        )
        CATransaction.commit()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        configuredEpisodeKey = ""
        configuredIsFocused = false
        applyHorizontalSingleMode(false)
        stillView.image = nil
        episodeFallbackBadgeLabel.text = nil
        episodeFallbackBadgeLabel.isHidden = true
        overviewLabel.text = nil
        overviewLabel.isHidden = true
        progressTrack.isHidden = true
        focusedPlayBadge.isHidden = true
    }

    func configure(
        episode: CmsEpisode,
        lineName: String,
        meta: EpisodeRichMetadata?,
        fallbackStillUrl: String?,
        seriesTitle: String,
        seriesBackdropFallbackUrl: String,
        headers: [String: String] = [:],
        isFocused: Bool,
        watchProgress: Double?,
        isPrivate: Bool,
        isHorizontalSingleCard: Bool = false
    ) {
        _ = seriesBackdropFallbackUrl
        applyHorizontalSingleMode(isHorizontalSingleCard)
        let parsed = EpisodeScraperService.parseEpisodeBadges(
            name: episode.name,
            url: episode.url,
            lineName: lineName
        )

        let richTitle = meta?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !richTitle.isEmpty && richTitle != episode.name {
            titleLabel.text = "\(episode.name) · \(richTitle)"
        } else {
            titleLabel.text = episode.name
        }
        titleLabel.textColor = isFocused ? MarcoColors.accentTint : MarcoColors.primaryText
        configuredIsFocused = isFocused
        focusedPlayBadge.isHidden = !isFocused

        card.applyHairlineBorder(
            color: isFocused ? MarcoColors.accentTint.withAlphaComponent(0.78) : MarcoColors.hairlineBorder,
            width: isFocused ? 1.35 : nil
        )

        var metaBits: [String] = []
        if let mins = meta?.runtimeMinutes, mins > 0 { metaBits.append("\(mins) 分钟") }
        if let air = meta?.airDate, !air.isEmpty { metaBits.append(air) }
        if metaBits.isEmpty { metaBits.append(lineName) }
        metaLabel.text = metaBits.joined(separator: " · ")

        if let ov = meta?.overview.trimmingCharacters(in: .whitespacesAndNewlines), !ov.isEmpty {
            overviewLabel.text = ov
            overviewLabel.isHidden = false
        } else {
            overviewLabel.text = nil
            overviewLabel.isHidden = true
        }

        let techTags = [parsed.resolution, parsed.hdrBadge, parsed.audioBadge].filter { !$0.isEmpty }
        if !techTags.isEmpty {
            techBadgeLabel.text = "  \(techTags.joined(separator: " · "))  "
            techBadgeLabel.isHidden = false
        } else {
            techBadgeLabel.isHidden = true
        }

        if let prog = watchProgress, prog > 0.01 {
            let clamped = CGFloat(min(max(prog, 0.03), 1.0))
            progressTrack.isHidden = false
            progressWidthConstraint?.isActive = false
            let next = progressFill.widthAnchor.constraint(equalTo: progressTrack.widthAnchor, multiplier: clamped)
            next.isActive = true
            progressWidthConstraint = next
        } else {
            progressTrack.isHidden = true
        }

        imageToken?.cancel()
        imageToken = nil

        let episodeKey = "\(seriesTitle)|\(lineName)|\(episode.name)|\(episode.url)"
        configuredEpisodeKey = episodeKey
        let loaderTitle = "\(seriesTitle) \(episode.name)".trimmingCharacters(in: .whitespacesAndNewlines)

        let badgeText: String = {
            if let epNum = meta?.episodeNumber ?? parsed.episodeNumber, epNum > 0 {
                return String(format: "  EP %02d  ", epNum)
            }
            let trimmed = episode.name.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "  EP  " : "  \(trimmed.prefix(10))  "
        }()
        episodeFallbackBadgeLabel.text = badgeText

        // Zero-hallucination stills priority: ONLY verified per-episode stills (`meta?.stillUrl`) or
        // verified authoritative official stills (`fallbackStillUrl`). When neither exists, render
        // a clean restrained studio gradient card with the episode-number badge.
        var candidateUrls: [String] = []
        for raw in [meta?.stillUrl, fallbackStillUrl] {
            if let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
               !trimmed.isEmpty,
               !candidateUrls.contains(trimmed)
            {
                candidateUrls.append(trimmed)
            }
        }

        if let firstUrl = candidateUrls.first,
           let cached = PosterImageLoader.shared.cachedImage(
               urlString: firstUrl,
               headers: headers,
               isPrivate: isPrivate,
               title: loaderTitle
           )
        {
            stillView.image = cached
            episodeFallbackBadgeLabel.isHidden = true
            return
        }

        let placeholder = PosterImageLoader.makeStudioPlaceholder(
            title: episode.name,
            subtitle: seriesTitle,
            seed: "\(seriesTitle)|\(episode.name)",
            aspectRatio: 16.0 / 9.0,
            includeText: false
        )
        stillView.image = placeholder
        episodeFallbackBadgeLabel.isHidden = isFocused

        if !candidateUrls.isEmpty {
            loadStillCandidate(
                at: 0,
                candidates: candidateUrls,
                episodeKey: episodeKey,
                loaderTitle: loaderTitle,
                headers: headers,
                isPrivate: isPrivate
            )
        }
    }

    private func loadStillCandidate(
        at index: Int,
        candidates: [String],
        episodeKey: String,
        loaderTitle: String,
        headers: [String: String],
        isPrivate: Bool
    ) {
        guard configuredEpisodeKey == episodeKey, index < candidates.count else { return }
        let urlStr = candidates[index]
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: urlStr,
            headers: headers,
            isPrivate: isPrivate,
            title: loaderTitle
        ) {
            stillView.image = cached
            episodeFallbackBadgeLabel.isHidden = true
            return
        }

        imageToken = PosterImageLoader.shared.loadImage(
            urlString: urlStr,
            headers: headers,
            isPrivate: isPrivate,
            title: loaderTitle,
            maxPixelDimension: 640
        ) { [weak self] img in
            guard let self = self, self.configuredEpisodeKey == episodeKey else { return }
            if let img = img {
                self.stillView.image = img
                self.episodeFallbackBadgeLabel.isHidden = true
            } else if index + 1 < candidates.count {
                self.loadStillCandidate(
                    at: index + 1,
                    candidates: candidates,
                    episodeKey: episodeKey,
                    loaderTitle: loaderTitle,
                    headers: headers,
                    isPrivate: isPrivate
                )
            } else {
                self.episodeFallbackBadgeLabel.isHidden = self.configuredIsFocused
            }
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: card)))
    }
}

// MARK: - Shared Offline Episode Download Picker Sheet

internal final class EpisodeDownloadPickerViewController: UITableViewController {
    private let videoTitle: String
    private let lineName: String
    private let episodes: [CmsEpisode]
    private var selectedIndices: Set<Int> = []
    private let onConfirm: ([Int]) -> Void

    private lazy var confirmButton = UIBarButtonItem(
        title: "下载所选",
        style: .done,
        target: self,
        action: #selector(confirmSelectedTapped)
    )

    init(
        videoTitle: String,
        lineName: String,
        episodes: [CmsEpisode],
        onConfirm: @escaping ([Int]) -> Void
    ) {
        self.videoTitle = videoTitle
        self.lineName = lineName
        self.episodes = episodes
        self.onConfirm = onConfirm
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "选择离线剧集"
        navigationItem.prompt = "\(videoTitle) · \(lineName)"
        tableView.backgroundColor = MarcoColors.canvasBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "取消",
            style: .plain,
            target: self,
            action: #selector(cancelTapped)
        )
        let downloadAllButton = UIBarButtonItem(
            title: "全部下载",
            style: .plain,
            target: self,
            action: #selector(downloadAllTapped)
        )
        navigationItem.rightBarButtonItems = [confirmButton, downloadAllButton]
        updateConfirmButtonState()
    }

    private func updateConfirmButtonState() {
        if selectedIndices.isEmpty {
            confirmButton.title = "下载所选"
            confirmButton.isEnabled = false
        } else {
            confirmButton.title = "下载(\(selectedIndices.count))"
            confirmButton.isEnabled = true
        }
    }

    @objc private func cancelTapped() { dismiss(animated: true) }

    @objc private func downloadAllTapped() {
        MarcoHaptics.medium()
        let allIndices = Array(episodes.indices)
        dismiss(animated: true) { [onConfirm] in onConfirm(allIndices) }
    }

    @objc private func confirmSelectedTapped() {
        let sorted = selectedIndices.sorted()
        guard !sorted.isEmpty else { return }
        MarcoHaptics.medium()
        dismiss(animated: true) { [onConfirm] in onConfirm(sorted) }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        "共 \(episodes.count) 集 · 轻点多选剧集，或点右上角「全部下载」"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        episodes.count
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "epDownloadRow")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "epDownloadRow")
        let ep = episodes[indexPath.row]
        let isPicked = selectedIndices.contains(indexPath.row)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.textLabel?.text = ep.name
        cell.textLabel?.font = MarcoTypography.cardTitle
        cell.textLabel?.textColor = isPicked ? MarcoColors.accentTint : MarcoColors.primaryText
        cell.detailTextLabel?.text = "第 \(indexPath.row + 1) 集"
        cell.detailTextLabel?.font = MarcoTypography.caption
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.accessoryType = isPicked ? .checkmark : .none
        cell.tintColor = MarcoColors.accentTint
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        MarcoHaptics.selection()
        if selectedIndices.contains(indexPath.row) {
            selectedIndices.remove(indexPath.row)
        } else {
            selectedIndices.insert(indexPath.row)
        }
        updateConfirmButtonState()
        tableView.reloadRows(at: [indexPath], with: .automatic)
    }
}

// MARK: - Shared Compact Header Action Pill Button (Download / Favorite)

internal final class DetailCompactActionButton: UIButton, UIPointerInteractionDelegate {
    private var titleText: String
    private var symbolName: String
    private var isActiveHighlight: Bool = false

    init(title: String, symbolName: String) {
        self.titleText = title
        self.symbolName = symbolName
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        layer.cornerCurve = .continuous
        layer.cornerRadius = 17
        clipsToBounds = true
        setContentCompressionResistancePriority(.required, for: .horizontal)
        setContentHuggingPriority(.required, for: .horizontal)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
        ])
        addInteraction(UIPointerInteraction(delegate: self))
        rebuildStyle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setContent(title: String, symbolName: String, active: Bool = false) {
        titleText = title
        self.symbolName = symbolName
        isActiveHighlight = active
        rebuildStyle()
    }

    override var isHighlighted: Bool {
        didSet {
            alpha = isHighlighted ? 0.72 : 1.0
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            rebuildStyle()
        }
    }

    private func rebuildStyle() {
        let fg: UIColor = isActiveHighlight ? MarcoColors.destructive : MarcoColors.primaryText
        let bg: UIColor = isActiveHighlight
            ? MarcoColors.destructive.withAlphaComponent(0.12)
            : MarcoColors.cardSurface
        let border: UIColor = isActiveHighlight
            ? MarcoColors.destructive.withAlphaComponent(0.35)
            : MarcoColors.hairlineBorder
        let icon = MarcoSymbols.image(symbolName, pointSize: 13, weight: .semibold, hierarchicalColor: fg)

        backgroundColor = bg
        applyHairlineBorder(color: border)
        tintColor = fg

        if #available(iOS 15.0, *) {
            var attr = AttributedString(titleText)
            attr.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
            var cfg = UIButton.Configuration.plain()
            cfg.attributedTitle = attr
            cfg.titleLineBreakMode = .byClipping
            cfg.image = icon
            cfg.imagePadding = 4
            cfg.baseForegroundColor = fg
            cfg.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
            self.configuration = cfg
        } else {
            setTitle(titleText, for: .normal)
            setTitleColor(fg, for: .normal)
            titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
            titleLabel?.numberOfLines = 1
            titleLabel?.lineBreakMode = .byClipping
            setImage(icon, for: .normal)
            contentEdgeInsets = UIEdgeInsets(top: 0, left: 10, bottom: 0, right: 10)
            imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
            titleEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: -2)
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: self)))
    }
}

// MARK: - Stage 1 Floating Glass Capsule Action View

private final class FloatingGlassActionCapsule: UIView, UIPointerInteractionDelegate {
    private let glassSurface = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let onTap: () -> Void

    private var isActiveHighlight: Bool = false
    private var isOverDarkBackdrop: Bool = true
    private var currentSymbolName: String

    init(title: String, symbolName: String, onTap: @escaping () -> Void) {
        self.currentSymbolName = symbolName
        self.onTap = onTap
        super.init(frame: .zero)
        setup(title: title, symbolName: symbolName)
        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup(title: String, symbolName: String) {
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = title
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)

        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        glassSurface.overrideUserInterfaceStyle = .dark
        addSubview(glassSurface)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.isUserInteractionEnabled = false

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byClipping
        titleLabel.isUserInteractionEnabled = false

        let row = UIStackView(arrangedSubviews: [iconView, titleLabel])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 5
        row.isUserInteractionEnabled = false
        glassSurface.contentView.addSubview(row)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTapped))
        addGestureRecognizer(tap)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 40),

            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),

            iconView.widthAnchor.constraint(equalToConstant: 15),
            iconView.heightAnchor.constraint(equalToConstant: 15),

            row.centerYAnchor.constraint(equalTo: glassSurface.contentView.centerYAnchor),
            row.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor, constant: -12),
        ])

        setContent(title: title, symbolName: symbolName, active: false)
    }

    func setContent(title: String, symbolName: String, active: Bool) {
        currentSymbolName = symbolName
        isActiveHighlight = active
        titleLabel.text = title
        accessibilityLabel = title
        applyVisualStyle()
    }

    func setOverDarkBackdrop(_ overDark: Bool) {
        guard isOverDarkBackdrop != overDark else { return }
        isOverDarkBackdrop = overDark
        glassSurface.overrideUserInterfaceStyle = overDark ? .dark : .unspecified
        applyVisualStyle()
    }

    private func applyVisualStyle() {
        let activeColor = UIColor(red: 1.0, green: 0.271, blue: 0.349, alpha: 1.0)
        let normalColor: UIColor = isOverDarkBackdrop ? .white : MarcoColors.primaryText
        let iconTint = isActiveHighlight ? activeColor : normalColor
        iconView.image = MarcoSymbols.image(currentSymbolName, pointSize: 13.5, weight: .semibold)?
            .withRenderingMode(.alwaysTemplate)
        iconView.tintColor = iconTint
        titleLabel.textColor = isActiveHighlight && !isOverDarkBackdrop ? MarcoColors.destructive : normalColor
    }

    @objc private func handleTapped() {
        onTap()
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: self)))
    }
}

// MARK: - Stage 1: Full-Bleed Immersive Poster Detail View Controller

/// Stage 1 native iOS / iPadOS full-bleed immersive cinema detail controller:
/// - Edge-to-edge full-bleed ultra-HD poster hero (`y = 0`, `77%` viewport height on iPhone portrait /
///   `min(76%, 680pt)` on iPad & landscape) with hidden `UINavigationBar` and preserved left-edge pop gesture.
/// - Bottom `34%` smoothstep 9-stop Alpha mask dissolving seamlessly into the poster-extracted dynamic
///   full-screen cinema backdrop (`AmbientGlowView`), which smoothly fades back to `MarcoColors.canvasBackground`
///   as the user scrolls down.
/// - Floating Liquid Glass top controls pinned to top safe area: left `40×40` `<` back circle, right `下载` & `收藏` capsules.
/// - Strictly centered lower-middle Hero Content Stack:
///   1. `CinemaDepthTitleView` (single-plane clearlogo / white bold title)
///   2. `MediaBadgeRowView` (`.center` aligned, `onDarkBackdrop: true`)
///   3. Metadata line (`年代 · 国家/地区 · 类型`)
///   4. 2-line centered synopsis (tap to expand/collapse, tight spacing)
///   5. Compact centered primary CTA pill (`44pt`, `"播放"` / `"继续播放"`)
///   6. Centered `12pt` matched source filename directly below CTA
/// - Below Hero (tight vertical rhythm):
///   1. `演职员` (`CastAvatarSectionView`, id `"cast"`)
///   2. `一体化路由收纳栏` (`PlaybackRouteControlCardView`, id `"route"`, default collapsed `52pt`)
///   3. `选集` (`episodesSection`, id `"episodes"`)
/// - `< 2.0s` Fast First-Paint (`onFirstMatchedCard` + `1.5s` watchdog + `fetchDetailFastTwoStage(..., primaryLimit: 1, stage1TimeoutSeconds: 1.1)`).
/// - Pushes Stage 2 (`SplitMiniPlayerViewController`) ONLY when user taps `播放`/`继续播放` or any episode pill/still card!
public final class VideoDetailViewController: UIViewController,
    MarcoFixedDarkAppearance,
    UICollectionViewDataSource,
    UICollectionViewDelegateFlowLayout,
    UIGestureRecognizerDelegate,
    UIPointerInteractionDelegate,
    MarcoVerticalDockContextActionHandler
{
    // MARK: - Dependencies & State

    private let store: AppStateStore
    private var activeSite: CmsSite
    private var video: CmsVideo
    private var aggregatedSources: [WorkSourceRef]
    private var activeSourceId: String
    private let autoResumeHistory: WatchHistoryItem?
    private let onActorSearch: ((String) -> Void)?

    /// Preserved only for rare legacy handoffs (`existingSharedSession != nil`), immediately forwarded to Stage 2.
    private var pendingLegacySharedSession: MarcoSharedPlaybackSession?
    private var hasHandedOffLegacySession: Bool = false

    private var sourceDetailCache: [String: CmsVideo] = [:]
    private var selectedLineIndex: Int = 0
    private var hasUserExplicitlySelectedLine: Bool = false
    private var userSelectedLineSnapshot: SelectedLineSnapshot?
    private var detailFetchGeneration: Int = 0
    private var isDescending: Bool = false
    private var isSynopsisExpanded: Bool = false
    private var selectedInLineSeasonNumber: Int?
    private var inLineSeasons: [InLineSeason] = []
    private var siblingSeasons: [DetailSiblingSeasonItem] = []

    private var scrapedLineResult = LineEpisodeScrapeResult()
    private var orderedEpisodeIndices: [Int] = []
    private var selectedPage: Int = 0
    private var focusedVisibleIndex: Int = 0

    private var episodeMetaByNumber: [Int: EpisodeRichMetadata] = [:]
    private var fallbackStillUrls: [String] = []
    private var currentPosterImage: UIImage?
    private var currentRawHeroImage: UIImage?
    private var hasLoadedRealPosterImage: Bool = false
    private var activeSeriesOverride: SeriesScrapeOverride?
    private var activeEpisodeOverride: EpisodeScrapeOverride?

    private var selectedDepotOptionId: String = ""
    private var depotSourcePools: [String: [WorkSourceRef]] = [:]
    private var searchedDepotOptionIds: Set<String> = []
    private var isLoadingSelectedSourceLines: Bool = false
    private var loadingSourceName: String?

    private var isDiscoveringSources = false
    private var isResolvingCurated = false
    private var curatedResolutionFailed = false
    private var isExpandingPlaceholder = false
    private var hasReceivedFirstPlayableDetail = false
    private var isSwitchingDepot = false
    private var currentPrimaryPlayButtonTitle: String = "播放"
    private var isHeroOverCinemaBackdrop: Bool = true
    private var currentHeroStageHeight: CGFloat = 620.0
    private var currentHorizontalMargin: CGFloat = 16.0
    private var isDuoDualPaneActive: Bool = false
    private var isDuoTabletopActive: Bool = false
    private var isPadControlDeckActive: Bool = false
    private var lastHeroTitleLayoutWidth: CGFloat = 0
    private var lastHeroTitleIsPad: Bool = false
    private var lastHeroTitleLeftAligned: Bool = false
    private var lastHeroTitlePosture: MarcoDevicePosture?
    private var lastLoadedHeroAspectBucket: HeroArtworkAspectBucket?
    private var lastHeroCompositeStageSize: CGSize = .zero
    private var autoFallbackAttemptedSourceIds = Set<String>()

    private var detailTask: Task<Void, Never>?
    private var firstPaintWatchdogTask: Task<Void, Never>?
    private var aggregationTask: Task<Void, Never>?
    private var metadataScrapeTask: Task<Void, Never>?
    private var depotSwitchTask: Task<Void, Never>?
    private var depotSearchTask: Task<Void, Never>?
    private var widescreenCompositeTask: Task<Void, Never>?
    private var posterToken: PosterImageLoadToken?
    private var textlessKeyArtToken: UUID?
    private var hasAppliedTextlessKeyArt = false
    private var artworkLoadGeneration: UInt64 = 0
    private var textlessKeyArtGeneration: UInt64 = 0
    private var heroCompositeGeneration: UInt64 = 0
    private var currentTiltOffset: DeviceTiltParallaxDriver.TiltOffset = .zero
    private var currentDetailScrollY: CGFloat = 0
    private let tiltDriverId: String = "detail.hero.\(UUID().uuidString)"
    private var isRegisteredWithTiltDriver: Bool = false
    private var isRotationTransitionInFlight: Bool = false
    private var stateObserver: NSObjectProtocol?
    private var postureObserver: NSObjectProtocol?
    private var networkObserver: NSObjectProtocol?
    private var networkRecoveryDebounceTask: Task<Void, Never>?
    private weak var previousPopGestureDelegate: UIGestureRecognizerDelegate?

    // MARK: - Layer 0 Full-Screen Dynamic Backdrop & Scroll Hierarchy

    private let ambientGlowView = AmbientGlowView()
    private let duoTabletopTopHostView = UIView()
    private var duoTabletopTopHeightConstraint: NSLayoutConstraint?
    private var heroTabletopPinConstraints: [NSLayoutConstraint] = []
    private let scrollView = UIScrollView()
    private let mainStack = UIStackView()
    private var scrollViewTopConstraint: NSLayoutConstraint?
    private var scrollViewLeadingConstraint: NSLayoutConstraint?
    private var scrollViewTrailingConstraint: NSLayoutConstraint?

    // Duo Book Trailing Pane (Route + Episodes 2-Column Grid)
    private let duoTrailingScrollView = UIScrollView()
    private let duoTrailingStack = UIStackView()
    private var duoTrailingLeadingConstraint: NSLayoutConstraint?
    private var duoTrailingTrailingConstraint: NSLayoutConstraint?

    // Tracked Unified Horizontal Margin (Safe-Area vs Physical Symmetric) & Duo Row-1 Top Constraints
    private var marginLeadingConstraints: [NSLayoutConstraint] = []
    private var marginTrailingConstraints: [NSLayoutConstraint] = []
    private var marginPhysicalLeadingConstraints: [NSLayoutConstraint] = []
    private var marginPhysicalTrailingConstraints: [NSLayoutConstraint] = []
    private var wrapperSafeLeadingConstraints: [NSLayoutConstraint] = []
    private var wrapperSafeTrailingConstraints: [NSLayoutConstraint] = []
    private var floatingBackLeadingConstraint: NSLayoutConstraint?
    private var floatingBackTopConstraint: NSLayoutConstraint?
    private var floatingBackMinTopConstraint: NSLayoutConstraint?
    private var floatingBackWidthConstraint: NSLayoutConstraint?
    private var floatingBackHeightConstraint: NSLayoutConstraint?
    private var topRightGlassTrailingConstraint: NSLayoutConstraint?
    private var floatingBackDuoCenterYConstraint: NSLayoutConstraint?
    private var floatingBackDuoLeadingConstraint: NSLayoutConstraint?
    private var topRightGlassDuoTrailingConstraint: NSLayoutConstraint?

    // Floating Top Safe-Area Glass Controls (Left Back + Right Download & Favorite)
    private let floatingBackGlass = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let floatingBackIconView = UIImageView()
    private let topRightGlassContainer = MarcoGlassContainerView(spacing: 8)
    private lazy var floatingDownloadGlass = FloatingGlassActionCapsule(
        title: "下载",
        symbolName: "arrow.down.circle"
    ) { [weak self] in
        self?.handleOpenDownloadPicker()
    }
    private lazy var floatingFavoriteGlass = FloatingGlassActionCapsule(
        title: "收藏",
        symbolName: "heart"
    ) { [weak self] in
        self?.handleToggleFavorite()
    }

    // V23 Folded Outer Screen lightweight right vertical action rail (`56/52pt`, locked to `48pt` camera axis, lower-biased)
    private let detailVerticalActionRail = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 26, isInteractive: true)
    private let detailVerticalActionStack = UIStackView()
    private let detailVerticalDownloadButton = UIButton(type: .custom)
    private let detailVerticalFavoriteButton = UIButton(type: .custom)
    private let detailVerticalMoreButton = UIButton(type: .custom)
    private var detailVerticalRailButtonSizeConstraints: [NSLayoutConstraint] = []
    private var detailVerticalRailTopConstraint: NSLayoutConstraint?
    private var detailVerticalRailLeadingConstraint: NSLayoutConstraint?
    private var detailVerticalRailTrailingConstraint: NSLayoutConstraint?
    private var detailVerticalRailWidthConstraint: NSLayoutConstraint?

    // MARK: - Full-Bleed Hero Subviews

    private let heroContainer = UIView()
    private let heroArtworkContainer = UIView()
    private var heroStageHeightConstraint: NSLayoutConstraint?
    private let heroPosterImageView = UIImageView()
    private let heroArtworkAlphaMaskLayer = CAGradientLayer()
    private let heroTopVignetteLayer = CAGradientLayer()
    private let heroReadabilityScrimLayer = CAGradientLayer()

    private let heroContentStack = UIStackView()
    private var heroContentCenterXConstraint: NSLayoutConstraint?
    private var heroContentLeadingPadConstraint: NSLayoutConstraint?
    private var heroContentSafeWidthConstraints: [NSLayoutConstraint] = []
    private var heroContentPhysicalCenterXConstraint: NSLayoutConstraint?
    private var heroContentPhysicalLeadingFixedConstraint: NSLayoutConstraint?
    private var heroContentPhysicalLeadingConstraint: NSLayoutConstraint?
    private var heroContentPhysicalTrailingConstraint: NSLayoutConstraint?
    private var heroContentPhysicalMaxWidthConstraint: NSLayoutConstraint?
    private var heroContentPhysicalFillWidthConstraint: NSLayoutConstraint?
    private var heroContentTopMinConstraint: NSLayoutConstraint?
    private var heroContentBottomConstraint: NSLayoutConstraint?
    private let depthTitleView = CinemaDepthTitleView()
    private let mediaBadgeRow = MediaBadgeRowView(layoutMode: .wrappingFlow)
    private let heroMetaLabel = UILabel()
    private let synopsisLabel = UILabel()
    private let synopsisToggleHintLabel = UILabel()
    private let primaryPlayButton = MarcoPrimaryButton(
        title: "播放",
        symbolName: "play.fill",
        appearance: .heroWhite,
        isPill: true
    )
    private let matchedFileNameLabel = UILabel()

    // Tabletop Lower-Pane Synopsis Card (keeps Upper 455pt Showcase strictly clean above 455..495pt crease)
    private var tabletopSynopsisWrapper: UIView?
    private let tabletopSynopsisCard = UIView()
    private let tabletopSynopsisTitleLabel = UILabel()
    private let tabletopSynopsisBodyLabel = UILabel()
    private let tabletopMatchedFileLabel = UILabel()

    // Collapsible Status & Netdisk Notice Banners
    private var statusBannerWrapper: UIView?
    private let statusBannerCard = UIView()
    private let statusSpinner = UIActivityIndicatorView(style: .medium)
    private let statusLabel = UILabel()
    private let statusActionStack = UIStackView()
    private let statusImportSubButton = UIButton(type: .system)

    private var noticeBannerWrapper: UIView?
    private let noticeBannerSlot = UIView()
    private var noticeSlotPinConstraints: [NSLayoutConstraint] = []
    private let noticeBannerCard = UIView()
    private let noticeLabel = UILabel()
    private let noticeActionButton = UIButton(type: .system)

    // Section 1: Cast & Crew (演职员)
    private let castSectionView = CastAvatarSectionView()

    // Section 2: Unified 52pt Route Control Card (一体化路由收纳栏)
    private let routeControlCard = PlaybackRouteControlCardView()
    private let routeCardSlot = UIView()
    private var routeSlotPinConstraints: [NSLayoutConstraint] = []
    private var routeCardWrapper: UIView?

    // Section 2.5: Original Untrimmed Source Resource Title Bar (片源名称 / 原始资源信息条)
    private let sourceResourceTitleBar = SourceResourceTitleBarView()
    private let sourceResourceTitleSlot = UIView()
    private var sourceTitleSlotPinConstraints: [NSLayoutConstraint] = []
    private var sourceResourceTitleBarWrapper: UIView?

    // iPadOS Compact 2-Column Control Deck (Left: Route Control Card | Right: Source Title + Notice Banner)
    private var padControlDeckWrapper: UIView?
    private let padControlDeckRow = UIStackView()
    private let padControlDeckRightStack = UIStackView()
    private var padRouteWidthRatioConstraint: NSLayoutConstraint?

    // Section 3: Episodes Section (选集)
    private let episodesSection = UIView()
    private let seasonSection = UIView()
    private let seasonScroll = UIScrollView()
    private let seasonStack = UIStackView()
    private let episodesHeaderLabel = UILabel()
    private let episodesCountLabel = UILabel()
    private let sortOrderButton = DetailCapsulePillButton()
    private let scrapeTriggerButton = DetailCapsulePillButton()
    private let paginationScroll = UIScrollView()
    private let paginationStack = UIStackView()
    private let expandingEpisodesPlaceholderCard = UIView()
    private let expandingEpisodesSpinner = UIActivityIndicatorView(style: .medium)
    private let expandingEpisodesLabel = UILabel()
    private var expandingPlaceholderWrapper: UIView?
    private var pillsFlowLayout: UICollectionViewFlowLayout!
    private var stillsFlowLayout: UICollectionViewFlowLayout!
    private var stillsHeightConstraint: NSLayoutConstraint?
    private var pillsCollectionView: UICollectionView!
    private var stillsCollectionView: UICollectionView!

    // MARK: - Backward-Compatible Public Init

    public init(
        store: AppStateStore = .shared,
        site: CmsSite,
        video: CmsVideo,
        initialSources: [WorkSourceRef] = [],
        autoResumeHistory: WatchHistoryItem? = nil,
        onActorSearch: ((String) -> Void)? = nil,
        existingSharedSession: MarcoSharedPlaybackSession? = nil
    ) {
        self.store = store
        self.activeSite = site
        self.video = video
        self.autoResumeHistory = autoResumeHistory
        self.onActorSearch = onActorSearch
        self.pendingLegacySharedSession = existingSharedSession

        let currentIdentity = WorkAggregationService.extractIdentity(from: video)
        let currentRef = WorkSourceRef(site: site, video: video, identity: currentIdentity)
        var mergedSources = initialSources.filter { !Self.isGuidePlaceholderSite($0.site) }
        if !Self.isCuratedOrDoubanPlaceholder(site, video: video) {
            if !mergedSources.contains(where: { $0.id == currentRef.id }) {
                mergedSources.insert(currentRef, at: 0)
            }
        } else {
            mergedSources.removeAll { $0.id == currentRef.id }
        }
        self.aggregatedSources = mergedSources
        self.activeSourceId = currentRef.id
        if !video.lines.isEmpty {
            self.sourceDetailCache[currentRef.id] = video
        }
        if let existing = existingSharedSession, video.lines.indices.contains(existing.currentLineIndex) {
            self.selectedLineIndex = existing.currentLineIndex
        }
        let initialDepotId = store.activeDepotOption(for: site)?.id
            ?? store.allSelectableDepotOptions().first(where: { $0.isActive })?.id
            ?? store.allSelectableDepotOptions().first?.id
            ?? ""
        self.selectedDepotOptionId = initialDepotId
        if !initialDepotId.isEmpty {
            let matchingInitial = mergedSources.filter { ref in
                guard let opt = store.allSelectableDepotOptions().first(where: { $0.id == initialDepotId }) else {
                    return true
                }
                let depotSites = store.sitesInDepotOption(opt)
                if !depotSites.isEmpty {
                    let keys = Set(depotSites.map(\.key))
                    let rawKeys = Set(depotSites.map(\.rawKey))
                    return keys.contains(ref.site.key) || (ref.site.subscriptionId == opt.subscriptionId && rawKeys.contains(ref.site.rawKey))
                }
                return ref.site.subscriptionId == opt.subscriptionId
            }
            if !matchingInitial.isEmpty {
                self.depotSourcePools[initialDepotId] = matchingInitial
            }
        }

        super.init(nibName: nil, bundle: nil)
        if #available(iOS 18.0, *) {
            preferredTransition = nil
        }
    }

    public convenience init(
        video: CmsVideo,
        site: CmsSite,
        autoResumeHistory: WatchHistoryItem? = nil
    ) {
        self.init(
            store: .shared,
            site: site,
            video: video,
            initialSources: [],
            autoResumeHistory: autoResumeHistory,
            onActorSearch: nil,
            existingSharedSession: nil
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        detailTask?.cancel()
        firstPaintWatchdogTask?.cancel()
        aggregationTask?.cancel()
        metadataScrapeTask?.cancel()
        depotSwitchTask?.cancel()
        depotSearchTask?.cancel()
        widescreenCompositeTask?.cancel()
        networkRecoveryDebounceTask?.cancel()
        posterToken?.cancel()
        if let token = textlessKeyArtToken {
            PosterImageLoader.shared.cancelTextlessKeyArtLoad(token)
            textlessKeyArtToken = nil
        }
        textlessKeyArtGeneration &+= 1
        heroCompositeGeneration &+= 1
        if isRegisteredWithTiltDriver {
            let driverId = tiltDriverId
            Task { @MainActor in
                DeviceTiltParallaxDriver.shared.unregister(id: driverId)
            }
        }
        if let observer = stateObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = postureObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = networkObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let orphaned = pendingLegacySharedSession, !hasHandedOffLegacySession {
            Task { @MainActor in
                orphaned.teardown()
            }
        }
    }

    // MARK: - Testing Accessors (Stage 1)

    public var heroUsesAlphaMaskForTesting: Bool {
        heroPosterImageView.layer.mask is CAGradientLayer
    }

    public var isDetailNavigationBarHiddenForTesting: Bool {
        navigationController?.isNavigationBarHidden ?? true
    }

    public var floatingBackButtonForTesting: UIView {
        floatingBackGlass
    }

    public var synopsisLabelForTesting: UILabel {
        synopsisLabel
    }

    public func injectSynopsisForTesting(_ text: String, expanded: Bool = false) {
        loadViewIfNeeded()
        video.description = text
        if var ov = activeSeriesOverride {
            ov.synopsis = text
            activeSeriesOverride = ov
        }
        isSynopsisExpanded = expanded
        renderHeroContent()
        view.setNeedsLayout()
        view.layoutIfNeeded()
    }

    public var synopsisToPrimaryActionGapForTesting: CGFloat {
        view.layoutIfNeeded()
        guard synopsisLabel.superview != nil, primaryPlayButton.superview != nil else { return 0 }
        let synRect = synopsisLabel.convert(synopsisLabel.bounds, to: view)
        let playRect = primaryPlayButton.convert(primaryPlayButton.bounds, to: view)
        return playRect.minY - synRect.maxY
    }

    public var loadedEpisodeStillCountForTesting: Int {
        var uniqueUrls = Set<String>()
        for meta in episodeMetaByNumber.values {
            let trimmed = meta.stillUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { uniqueUrls.insert(trimmed) }
        }
        for raw in fallbackStillUrls {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { uniqueUrls.insert(trimmed) }
        }
        let renderedVisibleCells = stillsCollectionView?.visibleCells
            .compactMap { $0 as? EpisodeStillCardCell }
            .filter { $0.hasVisibleStillImage }
            .count ?? 0
        return max(uniqueUrls.count, renderedVisibleCells)
    }

    public var primaryPlayButtonTitleForTesting: String {
        currentPrimaryPlayButtonTitle
    }

    public var matchedFileNameTextForTesting: String {
        matchedFileNameLabel.text ?? ""
    }

    public var headerDownloadButtonForTesting: UIView {
        floatingDownloadGlass
    }

    public var headerFavoriteButtonForTesting: UIView {
        floatingFavoriteGlass
    }

    public var heroHeightRatioForTesting: CGFloat {
        view.layoutIfNeeded()
        let viewportH = max(view.bounds.height, 1.0)
        let heroH = heroArtworkContainer.bounds.height > 1.0
            ? heroArtworkContainer.bounds.height
            : currentHeroStageHeight
        return heroH / viewportH
    }

    public var routeControlCardForTesting: PlaybackRouteControlCardView {
        routeControlCard
    }

    public var sourceResourceTitleBarForTesting: SourceResourceTitleBarView {
        sourceResourceTitleBar
    }

    public var selectedDepotOptionIdForTesting: String {
        selectedDepotOptionId
    }

    public var activeSourceIdForTesting: String {
        activeSourceId
    }

    public var isLoadingSelectedSourceLinesForTesting: Bool {
        isLoadingSelectedSourceLines
    }

    public var selectedLineIndexForTesting: Int {
        selectedLineIndex
    }

    public var selectedLineNameForTesting: String {
        currentActiveLine?.name ?? ""
    }

    public var orderedLineNamesForTesting: [String] {
        video.lines.map(\.name)
    }

    public var sourcesForCurrentDepotForTesting: [WorkSourceRef] {
        sourcesBelongingToSelectedDepot()
    }

    public func selectDepotOptionForTesting(at index: Int) {
        loadViewIfNeeded()
        let options = store.allSelectableDepotOptions()
        guard options.indices.contains(index) else { return }
        routeControlCard.selectDepotOptionForTesting(at: index)
    }

    public func selectDepotOptionForTesting(_ option: AppStateStore.SelectableDepotOption) {
        loadViewIfNeeded()
        selectDepotOption(option)
    }

    public func injectSourcesForTesting(_ sources: [WorkSourceRef], depotOptionId: String? = nil) {
        loadViewIfNeeded()
        for ref in sources where !aggregatedSources.contains(where: { $0.id == ref.id }) {
            aggregatedSources.append(ref)
        }
        if let depotId = depotOptionId, !depotId.isEmpty {
            var pool = depotSourcePools[depotId] ?? []
            for ref in sources where !pool.contains(where: { $0.id == ref.id }) {
                pool.append(ref)
            }
            depotSourcePools[depotId] = pool
        }
        refreshRouteControlCard()
    }

    public var orderedSectionMinYsForTesting: [(id: String, minY: CGFloat)] {
        view.layoutIfNeeded()
        scrollView.layoutIfNeeded()
        let routeView: UIView = isPadControlDeckActive
            ? (padControlDeckWrapper ?? routeControlCard)
            : (routeCardWrapper ?? routeControlCard)
        let orderedPairs: [(String, UIView)] = [
            ("cast", castSectionView),
            ("route", routeView),
            ("episodes", episodesSection),
        ]
        return orderedPairs.map { id, sectionView in
            let rect = sectionView.convert(sectionView.bounds, to: scrollView)
            return (id: id, minY: rect.minY)
        }
    }

    public func simulateDetailHeroScrollParallaxForTesting(
        verticalOffset: CGFloat
    ) -> (plane0Transform: CATransform3D, plane2Transform: CATransform3D, shadowRadius: CGFloat) {
        view.layoutIfNeeded()
        currentDetailScrollY = verticalOffset
        applyDetailThreePlaneParallax(
            verticalScrollOffset: verticalOffset,
            tilt: currentTiltOffset
        )
        return (
            plane0Transform: heroPosterImageView.layer.transform,
            plane2Transform: depthTitleView.currentPlane2TransformForTesting,
            shadowRadius: depthTitleView.currentShadowRadiusForTesting
        )
    }

    public var statusBannerCardForTesting: UIView {
        statusBannerCard
    }

    public var statusLabelForTesting: UILabel {
        statusLabel
    }

    public var statusImportSubButtonForTesting: UIButton {
        statusImportSubButton
    }

    public var noticeBannerCardForTesting: UIView {
        noticeBannerCard
    }

    public var noticeLabelForTesting: UILabel {
        noticeLabel
    }

    public var noticeActionButtonForTesting: UIButton {
        noticeActionButton
    }

    public var statusBannerOverrideStyleForTesting: UIUserInterfaceStyle {
        statusBannerCard.overrideUserInterfaceStyle
    }

    public var noticeBannerOverrideStyleForTesting: UIUserInterfaceStyle {
        noticeBannerCard.overrideUserInterfaceStyle
    }

    public func updateAtmosphereInkForTesting(_ fadeProgress: CGFloat) {
        loadViewIfNeeded()
        updateAtmosphereInkForFadeProgress(fadeProgress, forceUpdate: true)
    }

    public func showStatusBannerForTesting(_ message: String, showActions: Bool = true) {
        loadViewIfNeeded()
        statusLabel.text = message
        statusActionStack.isHidden = !showActions
        statusBannerCard.isHidden = false
        statusBannerWrapper?.isHidden = false
        applyBannerAtmosphereStyle(overCinemaBackdrop: isHeroOverCinemaBackdrop)
    }

    public func showNoticeBannerForTesting(_ message: String, showAction: Bool = true) {
        loadViewIfNeeded()
        noticeLabel.text = message
        noticeActionButton.isHidden = !showAction
        noticeBannerCard.isHidden = false
        if isPadControlDeckActive {
            noticeBannerWrapper?.isHidden = true
            padControlDeckRightStack.isHidden = false
        } else {
            noticeBannerWrapper?.isHidden = false
        }
        applyBannerAtmosphereStyle(overCinemaBackdrop: isHeroOverCinemaBackdrop)
    }

    public var aggregatedSourcesForTesting: [WorkSourceRef] {
        aggregatedSources
    }

    public func removeGuidePlaceholderSourcesForTesting() {
        removeGuidePlaceholderSources()
        if isViewLoaded {
            refreshRouteControlCard()
        }
    }

    public var pillsCollectionViewForTesting: UICollectionView {
        pillsCollectionView
    }

    public var stillsCollectionViewForTesting: UICollectionView {
        stillsCollectionView
    }

    public var focusedVisibleIndexForTesting: Int {
        focusedVisibleIndex
    }

    public var currentHorizontalMarginForTesting: CGFloat {
        currentHorizontalMargin
    }

    public var isDuoBookDualPaneActiveForTesting: Bool {
        isDuoDualPaneActive
    }

    public var isPadControlDeckActiveForTesting: Bool {
        isPadControlDeckActive
    }

    public var isDuoTabletopActiveForTesting: Bool {
        isDuoTabletopActive
    }

    public var heroContentStackFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return heroContentStack.convert(heroContentStack.bounds, to: view)
    }

    public var floatingBackFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return floatingBackGlass.convert(floatingBackGlass.bounds, to: view)
    }

    public var topRightGlassFrameForTesting: CGRect {
        view.layoutIfNeeded()
        guard !topRightGlassContainer.isHidden else { return .zero }
        return topRightGlassContainer.convert(topRightGlassContainer.bounds, to: view)
    }

    public var detailVerticalActionRailForTesting: UIView {
        detailVerticalActionRail
    }

    public var duoTrailingScrollFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return duoTrailingScrollView.frame
    }

    public var duoTabletopTopHostFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return duoTabletopTopHostView.frame
    }

    public var scrollViewFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return scrollView.frame
    }

    public var routeControlCardFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return routeControlCard.convert(routeControlCard.bounds, to: view)
    }

    // MARK: - Stage 1 -> Stage 2 Navigation Trigger

    /// Pushes Stage 2 (`SplitMiniPlayerViewController`) onto `navigationController` using the
    /// Dynamic Island split-screen transition (`DynamicIslandSplitDetailTransitionAnimator`).
    public func enterStage2MiniPlayer(
        episodeIndex: Int? = nil,
        startPositionMs: Int64? = nil,
        animated: Bool = true
    ) {
        MarcoHaptics.medium()

        let handoffSession: MarcoSharedPlaybackSession?
        if let legacy = pendingLegacySharedSession, !hasHandedOffLegacySession {
            hasHandedOffLegacySession = true
            pendingLegacySharedSession = nil
            handoffSession = legacy
        } else {
            handoffSession = nil
        }

        if handoffSession == nil && (currentActiveLine == nil || currentActiveLine?.episodes.isEmpty == true) {
            if isResolvingCurated || isExpandingPlaceholder {
                showAlert(title: "正在展开片源", message: "正在获取可播放剧集，请稍候片刻或在路由栏切换「片源」。")
            } else {
                showAlert(title: "暂无可播放线路", message: "当前片源暂未返回有效剧集，可在路由栏切换「片源」或「仓库」。")
            }
            return
        }

        let targetEpIdx = episodeIndex ?? targetPlaybackEpisodeIndex()
        let hist = matchingWatchHistory()
        let resumeMs: Int64
        if let explicitPos = startPositionMs {
            resumeMs = max(0, explicitPos)
        } else if let hist = hist, hist.index == targetEpIdx {
            resumeMs = Int64(max(0, hist.resumePosition))
        } else {
            resumeMs = 0
        }

        let posterToHandoff: UIImage? = (hasLoadedRealPosterImage || store.isSimulatorDemoMode)
            ? (currentPosterImage ?? heroPosterImageView.image)
            : nil

        let stage2VC = SplitMiniPlayerViewController(
            store: store,
            site: activeSite,
            video: effectiveVideoForDisplay,
            aggregatedSources: aggregatedSources,
            selectedLineIndex: selectedLineIndex,
            selectedEpisodeIndex: targetEpIdx,
            startPositionMs: resumeMs,
            episodeMetadataMap: episodeMetaByNumber,
            existingSharedSession: handoffSession,
            fallbackStillUrls: fallbackStillUrls,
            initialPosterImage: posterToHandoff,
            initialDepotOptionId: selectedDepotOptionId,
            userExplicitlySelectedLine: hasUserExplicitlySelectedLine,
            onActorSearch: onActorSearch
        )

        if let nav = navigationController {
            nav.pushViewController(stage2VC, animated: animated)
        } else {
            MarcoModalPresenter.present(
                stage2VC,
                from: self,
                options: MarcoModalOptions(detents: [.large], wrapInNavigationController: true),
                animated: animated
            )
        }
    }

    // MARK: - Lifecycle

    public override func willMove(toParent parent: UIViewController?) {
        super.willMove(toParent: parent)
        if #available(iOS 18.0, *) {
            preferredTransition = nil
        }
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .dark
        if #available(iOS 18.0, *) {
            preferredTransition = nil
        }
        view.backgroundColor = MarcoColors.canvasBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.title = ""
        navigationItem.backButtonTitle = "返回"
        navigationItem.backButtonDisplayMode = .minimal
        isDescending = store.storage.preferences().episodesDescending

        setupBackdropAndScrollHierarchy()
        setupFullBleedHeroSection()
        setupTabletopSynopsisCard()
        setupStatusBanner()
        setupNoticeBanner()
        setupCastSection()
        setupRouteControlCardSection()
        setupEpisodesSection()
        setupFloatingTopGlassControls()

        updateScrollInsetsForCurrentTraits()
        updateAtmosphereInkForFadeProgress(0.0, forceUpdate: true)

        stateObserver = NotificationCenter.default.addObserver(
            forName: .marcoStateDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshRouteControlCard()
                self?.renderHeroContent()
                self?.renderFloatingActions()
                self?.updateNoticeBanner()
            }
        }

        postureObserver = NotificationCenter.default.addObserver(
            forName: .marcoDevicePostureDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded, self.view.window != nil else { return }
                self.syncHeroHeightForCurrentBounds()
                self.updateScrollInsetsForCurrentTraits()
                self.renderHeroContent()
                self.refreshHeroDepthTitleIfNeeded(force: true)
                self.reapplyHeroWidescreenCompositeIfNeeded()
                self.refreshHeroArtworkForAspectBucketChangeIfNeeded()
                self.view.setNeedsLayout()
                self.view.layoutIfNeeded()
                self.updateHeroArtworkGeometry()
            }
        }

        networkObserver = NotificationCenter.default.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleNetworkEnvironmentRecovery()
            }
        }

        loadScrapeOverrides()
        if !video.lines.isEmpty {
            applyLineSortingAndScrape()
        }
        renderAllSections()
        startHydrationPipeline()
    }

    private func scheduleNetworkEnvironmentRecovery() {
        networkRecoveryDebounceTask?.cancel()
        networkRecoveryDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled, let self = self, self.isViewLoaded, self.view.window != nil else {
                return
            }
            StylizedTitleLogoService.shared.clearMissCache(for: self.video, override: self.activeSeriesOverride)
            let needsDetailRecovery = self.video.lines.isEmpty
                || self.orderedEpisodeIndices.isEmpty
                || self.curatedResolutionFailed
                || !self.statusBannerCard.isHidden
            if needsDetailRecovery {
                self.startHydrationPipeline()
            } else if !self.isLiveRoomDetail && self.episodeMetaByNumber.isEmpty {
                self.triggerAsyncEpisodeMetadataEnrichment()
            }
            if !self.hasAppliedTextlessKeyArt {
                self.renderHeroPosterArtwork()
            }
            self.refreshHeroDepthTitleIfNeeded(force: true)
        }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: animated)
        if let stack = navigationController?.viewControllers, stack.count >= 2 {
            let previousVC = stack[stack.count - 2]
            if previousVC.navigationItem.backButtonTitle == nil {
                previousVC.navigationItem.backButtonTitle = "返回"
            }
            previousVC.navigationItem.backButtonDisplayMode = .minimal
        }
        // Sync watch history ("继续播放") and favorite state when popping back from Stage 2.
        renderHeroContent()
        renderFloatingActions()
        refreshRouteControlCard()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if let nav = navigationController {
            if nav.topViewController === self && !nav.isNavigationBarHidden {
                nav.setNavigationBarHidden(true, animated: false)
            }
            if MarcoInteractivePopCoordinator.hasInstalledDelegate(on: nav) {
                MarcoInteractivePopCoordinator.ensureActive(on: nav)
            } else if let popGesture = nav.interactivePopGestureRecognizer {
                if popGesture.delegate !== self {
                    previousPopGestureDelegate = popGesture.delegate
                    popGesture.delegate = self
                }
                popGesture.isEnabled = nav.viewControllers.count > 1
            }
        }

        // Seamless legacy handoff if initialized directly with a live shared playback session.
        if pendingLegacySharedSession != nil && !hasHandedOffLegacySession {
            enterStage2MiniPlayer(animated: false)
        }

        let driverId = tiltDriverId
        isRegisteredWithTiltDriver = true
        DeviceTiltParallaxDriver.shared.register(id: driverId) { @MainActor [weak self] tilt in
            guard let self = self else { return }
            self.currentTiltOffset = tilt
            guard !self.isRotationTransitionInFlight else { return }
            self.applyDetailThreePlaneParallax(
                verticalScrollOffset: self.currentDetailScrollY,
                tilt: tilt
            )
        }
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isRegisteredWithTiltDriver {
            isRegisteredWithTiltDriver = false
            DeviceTiltParallaxDriver.shared.unregister(id: tiltDriverId)
        }
        currentTiltOffset = .zero
        if let popGesture = navigationController?.interactivePopGestureRecognizer,
           popGesture.delegate === self
        {
            popGesture.delegate = previousPopGestureDelegate
        }
    }

    public override func viewWillTransition(
        to size: CGSize,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.viewWillTransition(to: size, with: coordinator)
        guard isViewLoaded else { return }
        isRotationTransitionInFlight = true
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.syncHeroHeightForCurrentBounds(targetSize: size)
            self.updateScrollInsetsForCurrentTraits(targetSize: size)
            self.refreshHeroDepthTitleIfNeeded(targetSize: size, force: true)
            self.view.layoutIfNeeded()
            self.resetThreePlaneParallaxForRotation(targetSize: size)
        }) { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.isRotationTransitionInFlight = false
            let finalSize: CGSize = (size.width > 1.0 && size.height > 1.0)
                ? size
                : self.view.bounds.size
            self.syncHeroHeightForCurrentBounds(targetSize: finalSize)
            self.updateScrollInsetsForCurrentTraits(targetSize: finalSize)
            self.refreshHeroDepthTitleIfNeeded(targetSize: finalSize, force: true)
            self.view.layoutIfNeeded()
            self.updateHeroArtworkGeometry()
            self.reapplyHeroWidescreenCompositeIfNeeded()
            self.refreshHeroArtworkForAspectBucketChangeIfNeeded(targetSize: finalSize)
        }
    }

    public override func updateViewConstraints() {
        MarcoFormFactorPostureCoordinator.shared.touchReservedRegionsForUIKitTracking(on: view)
        super.updateViewConstraints()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if isRotationTransitionInFlight {
            return
        }
        syncHeroHeightForCurrentBounds()
        updateScrollInsetsForCurrentTraits()
        let snapshot = currentPostureSnapshot()
        let heroAvailW = effectiveHeroSafeContentWidth()
        let maxLabelW: CGFloat = (usesLeftAlignedHeroEditorial(for: snapshot) && !snapshot.isPad)
            ? max(120, min(560, heroAvailW))
            : max(120, min(560, heroAvailW - 40))
        if abs(synopsisLabel.preferredMaxLayoutWidth - maxLabelW) > 0.5 {
            synopsisLabel.preferredMaxLayoutWidth = maxLabelW
        }
        if abs(heroMetaLabel.preferredMaxLayoutWidth - maxLabelW) > 0.5 {
            heroMetaLabel.preferredMaxLayoutWidth = maxLabelW
        }
        if abs(matchedFileNameLabel.preferredMaxLayoutWidth - maxLabelW) > 0.5 {
            matchedFileNameLabel.preferredMaxLayoutWidth = maxLabelW
        }
        refreshHeroDepthTitleIfNeeded()
        updateHeroArtworkGeometry()
        reapplyHeroWidescreenCompositeIfNeeded()
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        guard isViewLoaded else { return }
        updateScrollInsetsForCurrentTraits()
        refreshHeroDepthTitleIfNeeded()
        view.setNeedsLayout()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
            || previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle
            || traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection)
        {
            syncHeroHeightForCurrentBounds()
            updateScrollInsetsForCurrentTraits()
            refreshHeroDepthTitleIfNeeded(force: true)
            updateAtmosphereInkForFadeProgress(ambientGlowView.currentBackdropFadeProgress, forceUpdate: true)
            view.setNeedsLayout()
        }
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === navigationController?.interactivePopGestureRecognizer {
            return (navigationController?.viewControllers.count ?? 0) > 1
                && navigationController?.transitionCoordinator == nil
        }
        return true
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard let nav = navigationController,
              gestureRecognizer === nav.interactivePopGestureRecognizer,
              nav.viewControllers.count > 1
        else { return false }
        let edgeX: CGFloat? = {
            if gestureRecognizer.numberOfTouches > 0 {
                return gestureRecognizer.location(in: nav.view).x
            }
            if otherGestureRecognizer.numberOfTouches > 0 {
                return otherGestureRecognizer.location(in: nav.view).x
            }
            return nil
        }()
        if let x = edgeX {
            return x <= 44.0
        }
        return otherGestureRecognizer is UIPanGestureRecognizer
    }

    public func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        guard interaction.view === floatingBackGlass else { return nil }
        return UIPointerStyle(effect: .lift(UITargetedPreview(view: floatingBackGlass)))
    }

    // MARK: - Form-Factor Posture & Full-Bleed Hero Geometry

    private func currentPostureSnapshot(targetSize: CGSize? = nil) -> MarcoPostureSnapshot {
        MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: targetSize)
    }

    private func resolvedHorizontalMargin(for snapshot: MarcoPostureSnapshot) -> CGFloat {
        switch snapshot.posture {
        case .compactPhone, .duoOuterCompact, .duoOuterLandscape:
            return 16.0
        case .duoInnerLandscape:
            return CGFloat(DuoPostureLayoutMath.duoDetailSymmetricalContentMargin)
        case .duoInnerPortrait, .duoPartiallyFolded:
            return 20.0
        case .padPortrait:
            return 28.0
        case .padLandscape:
            return 36.0
        }
    }

    private func effectiveHeroContainerWidth(targetSize: CGSize? = nil) -> CGFloat {
        let snapshot = currentPostureSnapshot(targetSize: targetSize)
        if snapshot.isDuoBook && snapshot.leadingPaneRect.width > 1 {
            return snapshot.leadingPaneRect.width
        }
        if let target = targetSize, target.width > 1 {
            return target.width
        }
        if heroContainer.bounds.width > 1 {
            return heroContainer.bounds.width
        }
        return view.bounds.width > 1 ? view.bounds.width : UIScreen.main.bounds.width
    }

    /// Visible safe width for hero typography and ClearLogo.
    /// V24/V25: `.duoOuterCompact` and `.duoOuterLandscape` use left-aligned editorial insets (`leading = 20pt`,
    /// clearing the vertical action rail + `12pt` buffer); unfolded `.duoInnerLandscape` uses physical full width
    /// with `24pt` margins and left-aligned Hero typography.
    private func effectiveHeroSafeContentWidth(targetSize: CGSize? = nil) -> CGFloat {
        let snapshot = currentPostureSnapshot(targetSize: targetSize)
        if snapshot.isDuoBook && snapshot.leadingPaneRect.width > 1 {
            return snapshot.leadingPaneRect.width
        }
        if snapshot.isDuoOuter {
            let insets = DuoPostureLayoutMath.duoOuterCompactEditorialHorizontalInsets(
                for: snapshot.metrics,
                safeAreaLeft: Double(view.safeAreaInsets.left),
                safeAreaRight: Double(view.safeAreaInsets.right)
            )
            let totalW = effectiveHeroContainerWidth(targetSize: targetSize)
            return max(160.0, totalW - CGFloat(insets.leading) - CGFloat(insets.trailing))
        }
        if snapshot.isAnyDuoPosture {
            let totalW = effectiveHeroContainerWidth(targetSize: targetSize)
            let margin = resolvedHorizontalMargin(for: snapshot)
            return max(1.0, totalW - margin * 2.0)
        }
        if let target = targetSize, target.width > 1 {
            return max(1.0, target.width - view.safeAreaInsets.left - view.safeAreaInsets.right)
        }
        let heroSafeW = heroContainer.safeAreaLayoutGuide.layoutFrame.width
        if heroSafeW > 1 {
            return heroSafeW
        }
        let viewSafeW = view.safeAreaLayoutGuide.layoutFrame.width
        if viewSafeW > 1 {
            return viewSafeW
        }
        return effectiveHeroContainerWidth(targetSize: targetSize)
    }

    private func resolvedHeroHeight(for size: CGSize) -> CGFloat {
        let viewportH = size.height > 1 ? size.height : UIScreen.main.bounds.height
        let viewportW = size.width > 1 ? size.width : UIScreen.main.bounds.width
        let snapshot = currentPostureSnapshot(targetSize: size)
        if snapshot.isDuoTabletop && snapshot.topCinemaPaneRect.height > 1 {
            return snapshot.topCinemaPaneRect.height
        }
        if snapshot.isDuoBook {
            return min(max(round(viewportH * 0.62), 380.0), 560.0)
        }
        if snapshot.isDuoOuterLandscape {
            return min(max(round(viewportH * 0.72), 300.0), 420.0)
        }
        if snapshot.posture == .duoOuterCompact {
            return round(viewportH * 0.89)
        }
        if snapshot.isDuoInnerLandscape {
            return round(viewportH * 0.87)
        }
        if snapshot.isPad || UIDevice.current.userInterfaceIdiom == .pad {
            return CGFloat(DuoPostureLayoutMath.padDetailHeroHeight(
                containerWidth: Double(viewportW),
                containerHeight: Double(viewportH),
                isLandscape: viewportW > viewportH
            ))
        }
        let isLandscapePhone = traitCollection.verticalSizeClass == .compact || viewportW > viewportH
        if isLandscapePhone {
            return min(round(viewportH * 0.76), 680.0)
        }
        return round(viewportH * 0.77)
    }

    private func syncHeroHeightForCurrentBounds(targetSize: CGSize? = nil) {
        let size = targetSize ?? view.bounds.size
        let targetH = resolvedHeroHeight(for: size)
        currentHeroStageHeight = targetH
        if let constraint = heroStageHeightConstraint, abs(constraint.constant - targetH) > 0.5 {
            constraint.constant = targetH
        }
    }

    private func configureBottomSmoothstepAlphaMask() {
        // Bottom 34% smoothstep Alpha mask: 9 smoothstep stops from alpha 1.0 at 0.66 down to alpha 0.0 at 1.0.
        heroArtworkAlphaMaskLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        heroArtworkAlphaMaskLayer.endPoint = CGPoint(x: 0.5, y: 1.0)

        var locations: [NSNumber] = [0.0]
        var colors: [CGColor] = [UIColor.white.cgColor]

        let startLoc: CGFloat = 0.66
        let span: CGFloat = 0.34
        let steps = 8 // 9 stops inclusive (i = 0...8)
        for i in 0...steps {
            let t = CGFloat(i) / CGFloat(steps)
            let loc = startLoc + span * t
            let smooth = t * t * (3.0 - 2.0 * t)
            let alpha = max(0.0, min(1.0, 1.0 - smooth))
            locations.append(NSNumber(value: Double(loc)))
            colors.append(UIColor.white.withAlphaComponent(alpha).cgColor)
        }

        heroArtworkAlphaMaskLayer.locations = locations
        heroArtworkAlphaMaskLayer.colors = colors
        heroPosterImageView.layer.mask = heroArtworkAlphaMaskLayer
    }

    /// Computes the true rendered Detail Hero artwork stage aspect spec (`stageW / stageH`) and aspect bucket
    /// (`P` / `S` / `L`) across Book Detail (`~1.08–1.10`), Tabletop (`~1.49`), Duo portrait (`~0.82–1.02`),
    /// straight iPhone (`~0.60`), and widescreen landscapes (`~1.68+`).
    private func currentHeroArtworkAspectSpec(targetSize: CGSize? = nil) -> HeroArtworkAspectSpec {
        let effectiveViewport: CGSize = {
            if let s = targetSize, s.width > 1.0, s.height > 1.0 {
                return s
            }
            if isViewLoaded, view.bounds.width > 1.0, view.bounds.height > 1.0 {
                return view.bounds.size
            }
            return UIScreen.main.bounds.size
        }()
        let stageW = max(1.0, effectiveHeroContainerWidth(targetSize: effectiveViewport))
        let stageH = max(1.0, resolvedHeroHeight(for: effectiveViewport))
        return HeroArtworkAspectSpec(stageWidth: Double(stageW), stageHeight: Double(stageH))
    }

    /// Unified portrait/landscape preference derived from the real rendered Detail Hero stage aspect spec.
    private var isPortraitHeroLayout: Bool {
        currentHeroArtworkAspectSpec().bucket != .landscape
    }

    private func heroStageSizeForComposition() -> CGSize {
        if heroArtworkContainer.bounds.width > 1 && heroArtworkContainer.bounds.height > 1 {
            return heroArtworkContainer.bounds.size
        }
        return CGSize(
            width: max(1.0, effectiveHeroContainerWidth()),
            height: max(1.0, currentHeroStageHeight)
        )
    }

    /// Zeroes all 3-Plane CATransform3D transforms and synchronizes Hero artwork frame, mask, and `contentsRect`
    /// under `CATransaction.setDisableActions(true)` during rotation to eliminate stretch/squash artifacts.
    private func resetThreePlaneParallaxForRotation(targetSize: CGSize?) {
        let width = effectiveHeroContainerWidth(targetSize: targetSize)
        let baseHeight = max(targetSize.map { resolvedHeroHeight(for: $0) } ?? currentHeroStageHeight, 1.0)
        guard width > 1 else { return }

        let stageSize = CGSize(width: width, height: baseHeight)
        let snapshot = currentPostureSnapshot(targetSize: targetSize)
        let stageBucket = HeroArtworkAspectBucket.classify(
            aspectRatio: Double(max(stageSize.width, 1.0) / max(stageSize.height, 1.0))
        )
        let usesUpperThirdCrop = snapshot.posture == .padLandscape
            || snapshot.isDuoInnerLandscape
            || snapshot.isDuoOuterLandscape
            || snapshot.isDuoTabletop
            || stageBucket == .landscape

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        heroPosterImageView.layer.transform = CATransform3DIdentity
        mediaBadgeRow.layer.transform = CATransform3DIdentity
        heroMetaLabel.layer.transform = CATransform3DIdentity
        synopsisLabel.layer.transform = CATransform3DIdentity
        synopsisToggleHintLabel.layer.transform = CATransform3DIdentity
        depthTitleView.applyPlane2Motion(
            horizontalRelativeOffset: 0,
            containerWidth: width,
            verticalScrollOffset: 0,
            tiltOffset: .zero,
            tiltShadowOffset: .zero
        )

        heroArtworkContainer.frame = CGRect(x: 0, y: 0, width: width, height: baseHeight)
        heroPosterImageView.bounds = CGRect(x: 0, y: 0, width: width, height: baseHeight)
        heroPosterImageView.center = CGPoint(x: width * 0.5, y: baseHeight * 0.5)
        heroArtworkAlphaMaskLayer.frame = heroPosterImageView.bounds
        heroTopVignetteLayer.frame = CGRect(x: 0, y: 0, width: width, height: min(124.0, baseHeight * 0.24))
        heroReadabilityScrimLayer.frame = CGRect(x: 0, y: baseHeight * 0.34, width: width, height: baseHeight * 0.62)
        heroPosterImageView.contentMode = .scaleAspectFill
        if usesUpperThirdCrop, let raw = currentRawHeroImage {
            PosterImageLoader.applyUpperThirdCinematicCrop(to: heroPosterImageView, image: raw, stageSize: stageSize)
        } else {
            let unitRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
            if heroPosterImageView.layer.contentsRect != unitRect {
                heroPosterImageView.layer.contentsRect = unitRect
            }
        }
    }

    private func updateHeroArtworkGeometry() {
        let width = heroContainer.bounds.width > 1 ? heroContainer.bounds.width : effectiveHeroContainerWidth()
        let baseHeight = max(currentHeroStageHeight, 1.0)
        guard width > 1 else { return }

        let offsetY: CGFloat = isDuoTabletopActive ? 0.0 : scrollView.contentOffset.y
        currentDetailScrollY = offsetY

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        heroArtworkContainer.frame = CGRect(x: 0, y: 0, width: width, height: baseHeight)
        heroPosterImageView.bounds = CGRect(x: 0, y: 0, width: width, height: baseHeight)
        heroPosterImageView.center = CGPoint(x: width * 0.5, y: baseHeight * 0.5)

        heroArtworkAlphaMaskLayer.frame = heroPosterImageView.bounds
        heroTopVignetteLayer.frame = CGRect(
            x: 0,
            y: min(0, offsetY),
            width: width,
            height: min(124.0, baseHeight * 0.24)
        )
        heroReadabilityScrimLayer.frame = CGRect(
            x: 0,
            y: baseHeight * 0.34,
            width: width,
            height: baseHeight * 0.62
        )

        CATransaction.commit()
        applyDetailThreePlaneParallax(verticalScrollOffset: offsetY, tilt: currentTiltOffset)
    }

    /// Pure-GPU 120Hz 3-plane CATransform3D vertical parallax + gyro tilt (ZERO Auto Layout mutation).
    private func applyDetailThreePlaneParallax(
        verticalScrollOffset offsetY: CGFloat,
        tilt: DeviceTiltParallaxDriver.TiltOffset
    ) {
        let containerWidth = max(1.0, effectiveHeroContainerWidth())
        let baseHeight = max(currentHeroStageHeight, 1.0)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let artworkWidth = heroContainer.bounds.width > 1 ? heroContainer.bounds.width : containerWidth
        heroTopVignetteLayer.frame = CGRect(
            x: 0,
            y: min(0, offsetY),
            width: artworkWidth,
            height: min(124.0, baseHeight * 0.24)
        )

        if UIAccessibility.isReduceMotionEnabled || isRotationTransitionInFlight {
            heroPosterImageView.layer.transform = CATransform3DIdentity
            mediaBadgeRow.layer.transform = CATransform3DIdentity
            heroMetaLabel.layer.transform = CATransform3DIdentity
            synopsisLabel.layer.transform = CATransform3DIdentity
            synopsisToggleHintLabel.layer.transform = CATransform3DIdentity
            depthTitleView.applyPlane2Motion(
                horizontalRelativeOffset: 0,
                containerWidth: containerWidth,
                verticalScrollOffset: 0,
                tiltOffset: .zero,
                tiltShadowOffset: .zero
            )
            return
        }

        // Plane 0 (heroPosterImageView.layer, z = 0): top-anchored pull elastic zoom (1.0 -> 1.32) or 0.34x slow sink
        let scale: CGFloat
        let ty: CGFloat
        if offsetY < 0 {
            let pull = min(abs(offsetY) / 220.0, 1.0)
            scale = 1.0 + pull * 0.32
            ty = offsetY * 0.5
        } else {
            scale = 1.0
            ty = offsetY * 0.34
        }
        let scaleTransform = CATransform3DMakeScale(scale, scale, 1.0)
        let translateTransform = CATransform3DMakeTranslation(0, ty, 0)
        heroPosterImageView.layer.transform = CATransform3DConcat(scaleTransform, translateTransform)

        // Plane 1 (midground metadata: mediaBadgeRow, heroMetaLabel, synopsisLabel, synopsisToggleHintLabel, z = +18)
        let midTy: CGFloat = offsetY < 0 ? (-offsetY * 0.06) : (-offsetY * 0.14)
        let midTransform = CATransform3DMakeTranslation(0, midTy, 0)
        mediaBadgeRow.layer.transform = midTransform
        heroMetaLabel.layer.transform = midTransform
        synopsisLabel.layer.transform = midTransform
        synopsisToggleHintLabel.layer.transform = midTransform

        // Plane 2 (depthTitleView / CinemaDepthTitleView, z = +40)
        depthTitleView.applyPlane2Motion(
            horizontalRelativeOffset: 0,
            containerWidth: containerWidth,
            verticalScrollOffset: offsetY,
            tiltOffset: tilt.titleOffset,
            tiltShadowOffset: tilt.shadowOffset
        )
    }

    private func duoBookEpisodeCardSize(paneWidth: CGFloat, margin: CGFloat) -> CGSize {
        let safePaneW = max(240.0, paneWidth)
        let cardW = max(120.0, floor((safePaneW - margin * 2.0 - 10.0) / 2.0))
        let stillH = max(86.0, min(144.0, round(cardW * 9.0 / 16.0)))
        return CGSize(width: cardW, height: stillH + 84.0)
    }

    private func padEpisodeCardSize(containerWidth: CGFloat, margin: CGFloat, columns: Int) -> CGSize {
        let cols = max(2, columns)
        let spacing: CGFloat = 14.0
        let safeW = max(320.0, containerWidth)
        let cardW = max(160.0, floor((safeW - margin * 2.0 - spacing * CGFloat(cols - 1)) / CGFloat(cols)))
        let stillH = max(100.0, min(196.0, round(cardW * 9.0 / 16.0)))
        return CGSize(width: cardW, height: stillH + 86.0)
    }

    private func updateStillsCollectionLayout(
        for snapshot: MarcoPostureSnapshot,
        margin: CGFloat,
        leadingMargin: CGFloat? = nil
    ) {
        guard let stillsFlow = stillsFlowLayout, let stillsCV = stillsCollectionView else { return }
        let effectiveLeadingMargin: CGFloat = {
            if let explicit = leadingMargin { return explicit }
            let spec = DuoPostureLayoutMath.duoDetailOuterLandscapeLayout(for: snapshot.metrics, baseMargin: Double(margin))
            return spec.alignsBackButtonWithLeftRail ? CGFloat(spec.lowerContentLeadingMargin) : margin
        }()
        if snapshot.isDuoBook {
            // V22 Book right pane: Detail hides right vertical dock, so pane spans `detailTrailingPaneRect` (495..927pt).
            let trailingRect = snapshot.detailTrailingPaneRect.width > 1
                ? snapshot.detailTrailingPaneRect
                : snapshot.trailingPaneRect
            let trailingW = trailingRect.width > 1
                ? trailingRect.width
                : max(280.0, view.bounds.width * 0.48)
            let cardSize = duoBookEpisodeCardSize(paneWidth: trailingW, margin: margin)
            let targetInset = UIEdgeInsets(top: 4, left: margin, bottom: 12, right: margin)
            var needsInvalidate = false
            if stillsFlow.scrollDirection != .vertical {
                stillsFlow.scrollDirection = .vertical
                needsInvalidate = true
            }
            if abs(stillsFlow.minimumInteritemSpacing - 10.0) > 0.5 {
                stillsFlow.minimumInteritemSpacing = 10.0
                needsInvalidate = true
            }
            if abs(stillsFlow.minimumLineSpacing - 12.0) > 0.5 {
                stillsFlow.minimumLineSpacing = 12.0
                needsInvalidate = true
            }
            if abs(stillsFlow.itemSize.width - cardSize.width) > 0.5 || abs(stillsFlow.itemSize.height - cardSize.height) > 0.5 {
                stillsFlow.itemSize = cardSize
                needsInvalidate = true
            }
            if stillsFlow.sectionInset != targetInset {
                stillsFlow.sectionInset = targetInset
                needsInvalidate = true
            }
            if stillsCV.isScrollEnabled {
                stillsCV.isScrollEnabled = false
            }
            let itemCount = currentPageEpisodeIndices.count
            let rows = max(1, (itemCount + 1) / 2)
            let targetH: CGFloat = itemCount == 0
                ? 0.0
                : (CGFloat(rows) * cardSize.height + CGFloat(max(0, rows - 1)) * 12.0 + 16.0)
            if let hc = stillsHeightConstraint, abs(hc.constant - targetH) > 0.5 {
                hc.constant = targetH
            }
            if needsInvalidate {
                stillsFlow.invalidateLayout()
            }
        } else if snapshot.isPad {
            // iPadOS tailored episode grid: 4-5 cols Landscape, 3-4 cols Portrait, or sleek horizontal card for single-episode movies
            let containerW = snapshot.bounds.width > 1
                ? snapshot.bounds.width
                : max(view.bounds.width, 744.0)
            let usableW = max(320.0, containerW - margin * 2.0)
            let itemCount = currentPageEpisodeIndices.count
            let isLand = snapshot.posture == .padLandscape || containerW > snapshot.bounds.height
            let metrics = DuoPostureLayoutMath.padDetailEpisodeMetrics(
                usableWidth: Double(usableW),
                isLandscape: isLand,
                episodeCount: itemCount
            )
            let cardSize = CGSize(width: CGFloat(metrics.cardWidth), height: CGFloat(metrics.cardHeight))
            let spacing = CGFloat(metrics.interItemSpacing)
            let targetInset = UIEdgeInsets(top: 4, left: margin, bottom: 12, right: margin)
            var needsInvalidate = false
            if stillsFlow.scrollDirection != .vertical {
                stillsFlow.scrollDirection = .vertical
                needsInvalidate = true
            }
            if abs(stillsFlow.minimumInteritemSpacing - spacing) > 0.5 {
                stillsFlow.minimumInteritemSpacing = spacing
                needsInvalidate = true
            }
            if abs(stillsFlow.minimumLineSpacing - 14.0) > 0.5 {
                stillsFlow.minimumLineSpacing = 14.0
                needsInvalidate = true
            }
            if abs(stillsFlow.itemSize.width - cardSize.width) > 0.5 || abs(stillsFlow.itemSize.height - cardSize.height) > 0.5 {
                stillsFlow.itemSize = cardSize
                needsInvalidate = true
            }
            if stillsFlow.sectionInset != targetInset {
                stillsFlow.sectionInset = targetInset
                needsInvalidate = true
            }
            if stillsCV.isScrollEnabled {
                stillsCV.isScrollEnabled = false
            }
            let cols = max(1, metrics.columns)
            let rows = max(1, (itemCount + cols - 1) / cols)
            let targetH: CGFloat = itemCount == 0
                ? 0.0
                : (CGFloat(rows) * cardSize.height + CGFloat(max(0, rows - 1)) * 14.0 + 16.0)
            if let hc = stillsHeightConstraint, abs(hc.constant - targetH) > 0.5 {
                hc.constant = targetH
            }
            if needsInvalidate {
                stillsFlow.invalidateLayout()
            }
        } else if snapshot.isDuoInnerPortrait || snapshot.isDuoInnerLandscape || snapshot.isDuoTabletop {
            // iPhone Duo Unfolded / Tabletop Stage 1: native multi-column adaptive episode still card grid
            // (2-col Portrait/Tabletop / 3-col Landscape; naturally collapses to 0pt when movie has no episodes)
            let cols = snapshot.isDuoInnerLandscape ? 3 : 2
            let containerW = snapshot.bounds.width > 1
                ? snapshot.bounds.width
                : max(view.bounds.width, 620.0)
            let cardSize = padEpisodeCardSize(containerWidth: containerW, margin: margin, columns: cols)
            let targetInset = UIEdgeInsets(top: 4, left: margin, bottom: 12, right: margin)
            var needsInvalidate = false
            if stillsFlow.scrollDirection != .vertical {
                stillsFlow.scrollDirection = .vertical
                needsInvalidate = true
            }
            if abs(stillsFlow.minimumInteritemSpacing - 14.0) > 0.5 {
                stillsFlow.minimumInteritemSpacing = 14.0
                needsInvalidate = true
            }
            if abs(stillsFlow.minimumLineSpacing - 16.0) > 0.5 {
                stillsFlow.minimumLineSpacing = 16.0
                needsInvalidate = true
            }
            if abs(stillsFlow.itemSize.width - cardSize.width) > 0.5 || abs(stillsFlow.itemSize.height - cardSize.height) > 0.5 {
                stillsFlow.itemSize = cardSize
                needsInvalidate = true
            }
            if stillsFlow.sectionInset != targetInset {
                stillsFlow.sectionInset = targetInset
                needsInvalidate = true
            }
            if stillsCV.isScrollEnabled {
                stillsCV.isScrollEnabled = false
            }
            let itemCount = currentPageEpisodeIndices.count
            let rows = max(1, (itemCount + cols - 1) / cols)
            let targetH: CGFloat = itemCount == 0
                ? 0.0
                : (CGFloat(rows) * cardSize.height + CGFloat(max(0, rows - 1)) * 16.0 + 16.0)
            if let hc = stillsHeightConstraint, abs(hc.constant - targetH) > 0.5 {
                hc.constant = targetH
            }
            if needsInvalidate {
                stillsFlow.invalidateLayout()
            }
        } else {
            let cardSize = CGSize(width: 220.0, height: 212.0)
            let targetH: CGFloat = currentPageEpisodeIndices.isEmpty ? 0.0 : 216.0
            let rightSafeExtra: CGFloat = snapshot.isAnyDuoPosture ? 0.0 : view.safeAreaInsets.right
            let targetInset = UIEdgeInsets(
                top: 0,
                left: effectiveLeadingMargin,
                bottom: 0,
                right: margin + rightSafeExtra
            )
            var needsInvalidate = false
            if stillsFlow.scrollDirection != .horizontal {
                stillsFlow.scrollDirection = .horizontal
                needsInvalidate = true
            }
            if abs(stillsFlow.minimumLineSpacing - 12.0) > 0.5 {
                stillsFlow.minimumLineSpacing = 12.0
                needsInvalidate = true
            }
            if abs(stillsFlow.itemSize.width - cardSize.width) > 0.5 || abs(stillsFlow.itemSize.height - cardSize.height) > 0.5 {
                stillsFlow.itemSize = cardSize
                needsInvalidate = true
            }
            if stillsFlow.sectionInset != targetInset {
                stillsFlow.sectionInset = targetInset
                needsInvalidate = true
            }
            if !stillsCV.isScrollEnabled {
                stillsCV.isScrollEnabled = true
            }
            if let hc = stillsHeightConstraint, abs(hc.constant - targetH) > 0.5 {
                hc.constant = targetH
            }
            if needsInvalidate {
                stillsFlow.invalidateLayout()
            }
        }
    }

    private func applyDuoBookPostureLayoutIfNeeded(for snapshot: MarcoPostureSnapshot) {
        let wantDuoBook = snapshot.isDuoBook
        let wantDuoTabletop = snapshot.isDuoTabletop
        let totalW = snapshot.bounds.width > 1 ? snapshot.bounds.width : max(view.bounds.width, 1.0)

        // 1. Update Book (vertical crease 455..495pt) vs Tabletop (horizontal crease 455..495pt) frame constraints.
        if wantDuoBook {
            let leadingRect = snapshot.leadingPaneRect
            let trailingRect = snapshot.detailTrailingPaneRect.width > 1
                ? snapshot.detailTrailingPaneRect
                : snapshot.trailingPaneRect
            let leftTrailingConstant = -max(0.0, totalW - leadingRect.maxX)
            let rightTrailingConstant = -max(0.0, totalW - trailingRect.maxX)

            if let c = scrollViewTopConstraint, abs(c.constant - 0.0) > 0.5 {
                c.constant = 0.0
            }
            if let c = scrollViewLeadingConstraint, abs(c.constant - leadingRect.minX) > 0.5 {
                c.constant = leadingRect.minX
            }
            if let c = scrollViewTrailingConstraint, abs(c.constant - leftTrailingConstant) > 0.5 {
                c.constant = leftTrailingConstant
            }
            if let c = duoTrailingLeadingConstraint, abs(c.constant - trailingRect.minX) > 0.5 {
                c.constant = trailingRect.minX
            }
            if let c = duoTrailingTrailingConstraint, abs(c.constant - rightTrailingConstant) > 0.5 {
                c.constant = rightTrailingConstant
            }
            duoTrailingScrollView.isHidden = false
            duoTabletopTopHostView.isHidden = true
            if let hc = duoTabletopTopHeightConstraint, abs(hc.constant - 0.0) > 0.5 {
                hc.constant = 0.0
            }
        } else if wantDuoTabletop {
            let topPaneH = snapshot.topCinemaPaneRect.height > 1
                ? snapshot.topCinemaPaneRect.height
                : max(220.0, round(view.bounds.height * 0.48))
            let bottomPaneMinY = snapshot.bottomDeckPaneRect.minY > 1
                ? snapshot.bottomDeckPaneRect.minY
                : (topPaneH + CGFloat(DuoPostureLayoutMath.defaultHorizontalCreaseHeight))

            if let hc = duoTabletopTopHeightConstraint, abs(hc.constant - topPaneH) > 0.5 {
                hc.constant = topPaneH
            }
            if let c = scrollViewTopConstraint, abs(c.constant - bottomPaneMinY) > 0.5 {
                c.constant = bottomPaneMinY
            }
            if let c = scrollViewLeadingConstraint, abs(c.constant - 0.0) > 0.5 {
                c.constant = 0.0
            }
            if let c = scrollViewTrailingConstraint, abs(c.constant - 0.0) > 0.5 {
                c.constant = 0.0
            }
            duoTabletopTopHostView.isHidden = false
            duoTrailingScrollView.isHidden = true
        } else {
            if let c = scrollViewTopConstraint, abs(c.constant - 0.0) > 0.5 {
                c.constant = 0.0
            }
            if let c = scrollViewLeadingConstraint, abs(c.constant - 0.0) > 0.5 {
                c.constant = 0.0
            }
            if let c = scrollViewTrailingConstraint, abs(c.constant - 0.0) > 0.5 {
                c.constant = 0.0
            }
            if let hc = duoTabletopTopHeightConstraint, abs(hc.constant - 0.0) > 0.5 {
                hc.constant = 0.0
            }
            duoTabletopTopHostView.isHidden = true
            duoTrailingScrollView.isHidden = true
        }

        // 2. Reparent Route + ResourceTitleBar + Episodes for Book mode.
        if wantDuoBook != isDuoDualPaneActive {
            isDuoDualPaneActive = wantDuoBook
            if wantDuoBook {
                if let routeWrapper = routeCardWrapper {
                    mainStack.removeArrangedSubview(routeWrapper)
                    routeWrapper.removeFromSuperview()
                    duoTrailingStack.addArrangedSubview(routeWrapper)
                }
                if let titleBarWrapper = sourceResourceTitleBarWrapper {
                    mainStack.removeArrangedSubview(titleBarWrapper)
                    titleBarWrapper.removeFromSuperview()
                    duoTrailingStack.addArrangedSubview(titleBarWrapper)
                }
                mainStack.removeArrangedSubview(episodesSection)
                episodesSection.removeFromSuperview()
                duoTrailingStack.addArrangedSubview(episodesSection)
            } else {
                if let routeWrapper = routeCardWrapper {
                    duoTrailingStack.removeArrangedSubview(routeWrapper)
                    routeWrapper.removeFromSuperview()
                    mainStack.addArrangedSubview(routeWrapper)
                }
                if let titleBarWrapper = sourceResourceTitleBarWrapper {
                    duoTrailingStack.removeArrangedSubview(titleBarWrapper)
                    titleBarWrapper.removeFromSuperview()
                    mainStack.addArrangedSubview(titleBarWrapper)
                }
                duoTrailingStack.removeArrangedSubview(episodesSection)
                episodesSection.removeFromSuperview()
                mainStack.addArrangedSubview(episodesSection)
            }
        }

        // 3. Reparent Hero into Upper 455pt Pure Showcase Host for Tabletop mode (455..495pt crease strictly empty).
        if wantDuoTabletop != isDuoTabletopActive {
            isDuoTabletopActive = wantDuoTabletop
            if wantDuoTabletop {
                mainStack.removeArrangedSubview(heroContainer)
                heroContainer.removeFromSuperview()
                heroContainer.clipsToBounds = true
                duoTabletopTopHostView.addSubview(heroContainer)
                NSLayoutConstraint.deactivate(heroTabletopPinConstraints)
                heroTabletopPinConstraints = [
                    heroContainer.topAnchor.constraint(equalTo: duoTabletopTopHostView.topAnchor),
                    heroContainer.leadingAnchor.constraint(equalTo: duoTabletopTopHostView.leadingAnchor),
                    heroContainer.trailingAnchor.constraint(equalTo: duoTabletopTopHostView.trailingAnchor),
                    heroContainer.bottomAnchor.constraint(equalTo: duoTabletopTopHostView.bottomAnchor),
                ]
                NSLayoutConstraint.activate(heroTabletopPinConstraints)
                tabletopSynopsisWrapper?.isHidden = false
                scrollView.clipsToBounds = true
            } else {
                NSLayoutConstraint.deactivate(heroTabletopPinConstraints)
                heroTabletopPinConstraints = []
                heroContainer.removeFromSuperview()
                heroContainer.clipsToBounds = false
                mainStack.insertArrangedSubview(heroContainer, at: 0)
                tabletopSynopsisWrapper?.isHidden = true
            }
            renderHeroContent()
        } else {
            tabletopSynopsisWrapper?.isHidden = !wantDuoTabletop
        }

        // 4. iPadOS Compact 2-Column Control Deck (Left: Route Control Card | Right: Source Title + Notice Banner)
        syncPadControlDeckLayout(for: snapshot)
    }

    private func pinChild(_ child: UIView, inside slot: UIView, storingIn constraints: inout [NSLayoutConstraint]) {
        NSLayoutConstraint.deactivate(constraints)
        constraints.removeAll()
        if child.superview !== slot {
            child.removeFromSuperview()
            child.translatesAutoresizingMaskIntoConstraints = false
            slot.addSubview(child)
        }
        let next = [
            child.topAnchor.constraint(equalTo: slot.topAnchor),
            child.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            child.trailingAnchor.constraint(equalTo: slot.trailingAnchor),
            child.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
        ]
        NSLayoutConstraint.activate(next)
        constraints = next
    }

    private func syncPadControlDeckLayout(for snapshot: MarcoPostureSnapshot) {
        let containerW = snapshot.bounds.width > 1 ? snapshot.bounds.width : view.bounds.width
        let wantPadDeck = !snapshot.isDuoBook
            && !snapshot.isAnyDuoPosture
            && DuoPostureLayoutMath.padDetailUsesHorizontalControlDeck(
                containerWidth: Double(containerW),
                isPad: snapshot.isPad
            )

        if wantPadDeck != isPadControlDeckActive {
            isPadControlDeckActive = wantPadDeck
            if wantPadDeck {
                NSLayoutConstraint.deactivate(routeSlotPinConstraints)
                routeSlotPinConstraints.removeAll()
                NSLayoutConstraint.deactivate(sourceTitleSlotPinConstraints)
                sourceTitleSlotPinConstraints.removeAll()
                NSLayoutConstraint.deactivate(noticeSlotPinConstraints)
                noticeSlotPinConstraints.removeAll()

                routeControlCard.removeFromSuperview()
                sourceResourceTitleBar.removeFromSuperview()
                noticeBannerCard.removeFromSuperview()

                padControlDeckRightStack.addArrangedSubview(sourceResourceTitleBar)
                padControlDeckRightStack.addArrangedSubview(noticeBannerCard)
                padControlDeckRow.addArrangedSubview(routeControlCard)
                padControlDeckRow.addArrangedSubview(padControlDeckRightStack)

                padRouteWidthRatioConstraint?.isActive = false
                let ratioC = routeControlCard.widthAnchor.constraint(
                    equalTo: padControlDeckRow.widthAnchor,
                    multiplier: 0.56
                )
                ratioC.priority = UILayoutPriority(750)
                ratioC.isActive = true
                padRouteWidthRatioConstraint = ratioC

                routeCardWrapper?.isHidden = true
                sourceResourceTitleBarWrapper?.isHidden = true
                noticeBannerWrapper?.isHidden = true
                padControlDeckWrapper?.isHidden = false
            } else {
                padRouteWidthRatioConstraint?.isActive = false
                padRouteWidthRatioConstraint = nil

                padControlDeckRow.removeArrangedSubview(routeControlCard)
                padControlDeckRow.removeArrangedSubview(padControlDeckRightStack)
                padControlDeckRightStack.removeArrangedSubview(sourceResourceTitleBar)
                padControlDeckRightStack.removeArrangedSubview(noticeBannerCard)

                pinChild(routeControlCard, inside: routeCardSlot, storingIn: &routeSlotPinConstraints)
                pinChild(sourceResourceTitleBar, inside: sourceResourceTitleSlot, storingIn: &sourceTitleSlotPinConstraints)
                pinChild(noticeBannerCard, inside: noticeBannerSlot, storingIn: &noticeSlotPinConstraints)

                padControlDeckWrapper?.isHidden = true
                routeCardWrapper?.isHidden = false
                sourceResourceTitleBarWrapper?.isHidden = sourceResourceTitleBar.isHidden
                noticeBannerWrapper?.isHidden = noticeBannerCard.isHidden
            }
        }

        if isPadControlDeckActive {
            padControlDeckRightStack.isHidden = sourceResourceTitleBar.isHidden && noticeBannerCard.isHidden
        }
    }

    private func updateHeroAlignmentForCurrentPosture(snapshot: MarcoPostureSnapshot) {
        let useLeftAlignedPadHero = snapshot.isPad
        let useLeftAlignedDuoHero = (
            snapshot.posture == .duoOuterCompact
                || snapshot.posture == .duoInnerLandscape
                || snapshot.posture == .duoOuterLandscape
        ) && !useLeftAlignedPadHero
        let usePhysicalSymmetricHero = snapshot.isAnyDuoPosture && !useLeftAlignedPadHero && !useLeftAlignedDuoHero
        let margin = resolvedHorizontalMargin(for: snapshot)

        let targetTopMin: CGFloat
        if snapshot.isDuoTabletop {
            targetTopMin = 66.0
        } else if snapshot.isDuoInnerLandscape {
            targetTopMin = CGFloat(DuoPostureLayoutMath.duoDetailBodyMinY)
        } else {
            targetTopMin = 120.0
        }
        if let topMin = heroContentTopMinConstraint, abs(topMin.constant - targetTopMin) > 0.5 {
            topMin.constant = targetTopMin
        }
        let targetHeroBottom: CGFloat = (snapshot.posture == .duoOuterCompact || snapshot.isDuoInnerLandscape)
            ? -6.0
            : -14.0
        if let botC = heroContentBottomConstraint, abs(botC.constant - targetHeroBottom) > 0.5 {
            botC.constant = targetHeroBottom
        }

        if useLeftAlignedPadHero {
            heroContentPhysicalCenterXConstraint?.isActive = false
            heroContentPhysicalLeadingFixedConstraint?.isActive = false
            heroContentPhysicalLeadingConstraint?.isActive = false
            heroContentPhysicalTrailingConstraint?.isActive = false
            heroContentPhysicalMaxWidthConstraint?.isActive = false
            heroContentPhysicalFillWidthConstraint?.isActive = false
            NSLayoutConstraint.activate(heroContentSafeWidthConstraints)
            heroContentCenterXConstraint?.isActive = false
            if let lead = heroContentLeadingPadConstraint, abs(lead.constant - margin) > 0.5 {
                lead.constant = margin
            }
            heroContentLeadingPadConstraint?.isActive = true
            heroContentStack.alignment = .leading
            mediaBadgeRow.alignment = .left
            heroMetaLabel.textAlignment = .left
            synopsisLabel.textAlignment = .left
            synopsisToggleHintLabel.textAlignment = .left
            matchedFileNameLabel.textAlignment = .left
        } else if useLeftAlignedDuoHero {
            // V24/V25 folded outer (`.duoOuterCompact`, `.duoOuterLandscape`) & unfolded inner landscape
            // (`.duoInnerLandscape`) left-aligned editorial typography:
            // - Outer cover clears the vertical action rail (`duoOuterCompactEditorialHorizontalInsets`, `leading = 20pt` / mirrored).
            // - Inner landscape hides the vertical dock on Detail and aligns left to `duoDetailSymmetricalContentMargin = 24pt`.
            let leadingMargin: CGFloat
            let trailingMargin: CGFloat
            if snapshot.isDuoOuter {
                let insets = DuoPostureLayoutMath.duoOuterCompactEditorialHorizontalInsets(
                    for: snapshot.metrics,
                    safeAreaLeft: Double(view.safeAreaInsets.left),
                    safeAreaRight: Double(view.safeAreaInsets.right)
                )
                leadingMargin = CGFloat(insets.leading)
                trailingMargin = CGFloat(insets.trailing)
            } else {
                let spec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
                    for: snapshot.metrics,
                    containerWidth: Double(snapshot.bounds.width),
                    safeAreaLeft: Double(view.safeAreaInsets.left),
                    safeAreaRight: Double(view.safeAreaInsets.right),
                    clearsVerticalRail: false
                )
                leadingMargin = CGFloat(spec.leadingMargin)
                trailingMargin = CGFloat(spec.trailingMargin)
            }
            let widthDelta = -(leadingMargin + trailingMargin)

            heroContentLeadingPadConstraint?.isActive = false
            heroContentCenterXConstraint?.isActive = false
            heroContentPhysicalCenterXConstraint?.isActive = false
            NSLayoutConstraint.deactivate(heroContentSafeWidthConstraints)
            if let fixedLead = heroContentPhysicalLeadingFixedConstraint, abs(fixedLead.constant - leadingMargin) > 0.5 {
                fixedLead.constant = leadingMargin
            }
            if let lead = heroContentPhysicalLeadingConstraint, abs(lead.constant - leadingMargin) > 0.5 {
                lead.constant = leadingMargin
            }
            if let trail = heroContentPhysicalTrailingConstraint, abs(trail.constant - (-trailingMargin)) > 0.5 {
                trail.constant = -trailingMargin
            }
            if let maxW = heroContentPhysicalMaxWidthConstraint, abs(maxW.constant - widthDelta) > 0.5 {
                maxW.constant = widthDelta
            }
            if let fillW = heroContentPhysicalFillWidthConstraint, abs(fillW.constant - widthDelta) > 0.5 {
                fillW.constant = widthDelta
            }
            heroContentPhysicalLeadingFixedConstraint?.isActive = true
            heroContentPhysicalLeadingConstraint?.isActive = true
            heroContentPhysicalTrailingConstraint?.isActive = true
            heroContentPhysicalMaxWidthConstraint?.isActive = true
            heroContentPhysicalFillWidthConstraint?.isActive = true
            heroContentStack.alignment = .leading
            mediaBadgeRow.alignment = .left
            heroMetaLabel.textAlignment = .left
            synopsisLabel.textAlignment = .left
            synopsisToggleHintLabel.textAlignment = .left
            matchedFileNameLabel.textAlignment = .left
        } else if usePhysicalSymmetricHero {
            // V22/V25: Keep `.duoInnerPortrait`, `.duoTabletop`, and `.duoBook` centered symmetrically in physical pane.
            heroContentLeadingPadConstraint?.isActive = false
            heroContentCenterXConstraint?.isActive = false
            heroContentPhysicalLeadingFixedConstraint?.isActive = false
            NSLayoutConstraint.deactivate(heroContentSafeWidthConstraints)
            if let lead = heroContentPhysicalLeadingConstraint, abs(lead.constant - margin) > 0.5 {
                lead.constant = margin
            }
            if let trail = heroContentPhysicalTrailingConstraint, abs(trail.constant - (-margin)) > 0.5 {
                trail.constant = -margin
            }
            if let maxW = heroContentPhysicalMaxWidthConstraint, abs(maxW.constant - (-margin * 2.0)) > 0.5 {
                maxW.constant = -margin * 2.0
            }
            if let fillW = heroContentPhysicalFillWidthConstraint, abs(fillW.constant - (-margin * 2.0)) > 0.5 {
                fillW.constant = -margin * 2.0
            }
            heroContentPhysicalLeadingConstraint?.isActive = true
            heroContentPhysicalTrailingConstraint?.isActive = true
            heroContentPhysicalMaxWidthConstraint?.isActive = true
            heroContentPhysicalFillWidthConstraint?.isActive = true
            heroContentPhysicalCenterXConstraint?.isActive = true
            heroContentStack.alignment = .center
            mediaBadgeRow.alignment = .center
            heroMetaLabel.textAlignment = .center
            synopsisLabel.textAlignment = .center
            synopsisToggleHintLabel.textAlignment = .center
            matchedFileNameLabel.textAlignment = .center
        } else {
            heroContentPhysicalCenterXConstraint?.isActive = false
            heroContentPhysicalLeadingFixedConstraint?.isActive = false
            heroContentPhysicalLeadingConstraint?.isActive = false
            heroContentPhysicalTrailingConstraint?.isActive = false
            heroContentPhysicalMaxWidthConstraint?.isActive = false
            heroContentPhysicalFillWidthConstraint?.isActive = false
            NSLayoutConstraint.activate(heroContentSafeWidthConstraints)
            heroContentLeadingPadConstraint?.isActive = false
            heroContentCenterXConstraint?.isActive = true
            heroContentStack.alignment = .center
            mediaBadgeRow.alignment = .center
            heroMetaLabel.textAlignment = .center
            synopsisLabel.textAlignment = .center
            synopsisToggleHintLabel.textAlignment = .center
            matchedFileNameLabel.textAlignment = .center
        }
    }

    private func updateScrollInsetsForCurrentTraits(targetSize: CGSize? = nil) {
        let snapshot = currentPostureSnapshot(targetSize: targetSize)
        let margin = resolvedHorizontalMargin(for: snapshot)
        currentHorizontalMargin = margin

        applyDuoBookPostureLayoutIfNeeded(for: snapshot)
        updateHeroAlignmentForCurrentPosture(snapshot: snapshot)

        // V23/V24: On folded outer cover (`isDuoOuter`), hide horizontal `[下载][收藏]` and route them into the
        // lightweight `detailVerticalActionRail` locked to the `48pt` camera axis (56/52pt wide, lower-biased).
        // On inner landscape/portrait & hover postures, keep horizontal `[下载][收藏]` visible and aligned at `48.0pt`
        // clearing `topRowTrailingAvoidance = 116pt`.
        let useOuterVerticalActionRail = snapshot.isDuoOuter
        topRightGlassContainer.isHidden = useOuterVerticalActionRail
        topRightGlassContainer.isUserInteractionEnabled = !useOuterVerticalActionRail
        detailVerticalActionRail.isHidden = !useOuterVerticalActionRail

        // Requirement #6: Folded outer landscape with leading (left) vertical rail aligns `<` Back coaxially above the
        // 3-button left rail and shifts lower content rightward (`lowerLeadingMargin`) so buttons never cover content.
        let outerLandDetailSpec = DuoPostureLayoutMath.duoDetailOuterLandscapeLayout(
            for: snapshot.metrics,
            baseMargin: Double(margin)
        )
        let lowerLeadingMargin: CGFloat = outerLandDetailSpec.alignsBackButtonWithLeftRail
            ? CGFloat(outerLandDetailSpec.lowerContentLeadingMargin)
            : margin
        let lowerTrailingMargin: CGFloat = outerLandDetailSpec.alignsBackButtonWithLeftRail
            ? CGFloat(outerLandDetailSpec.lowerContentTrailingMargin)
            : margin

        // V22/V23: On all Duo postures (vertical dock hidden on pushed Detail), use physical symmetric `margin`
        // (24pt on expanded landscape, 20pt on portrait/Book/Tabletop, 16pt on outer — or 88pt leading clearance when
        // outer landscape hosts the 3-button rail on the left edge) so asymmetric `safeRight=84` NEVER produces a black bar.
        let usePhysicalWrapperMargins = snapshot.isAnyDuoPosture
        if usePhysicalWrapperMargins {
            NSLayoutConstraint.deactivate(wrapperSafeLeadingConstraints)
            NSLayoutConstraint.deactivate(wrapperSafeTrailingConstraints)
            for leading in marginPhysicalLeadingConstraints {
                if abs(leading.constant - lowerLeadingMargin) > 0.5 { leading.constant = lowerLeadingMargin }
                leading.isActive = true
            }
            for trailing in marginPhysicalTrailingConstraints {
                if abs(trailing.constant - (-lowerTrailingMargin)) > 0.5 { trailing.constant = -lowerTrailingMargin }
                trailing.isActive = true
            }
        } else {
            NSLayoutConstraint.deactivate(marginPhysicalLeadingConstraints)
            NSLayoutConstraint.deactivate(marginPhysicalTrailingConstraints)
            for leading in wrapperSafeLeadingConstraints {
                if abs(leading.constant - margin) > 0.5 { leading.constant = margin }
                leading.isActive = true
            }
            for trailing in wrapperSafeTrailingConstraints {
                if abs(trailing.constant - (-margin)) > 0.5 { trailing.constant = -margin }
                trailing.isActive = true
            }
        }

        for leading in marginLeadingConstraints where abs(leading.constant - lowerLeadingMargin) > 0.5 {
            leading.constant = lowerLeadingMargin
        }
        for trailing in marginTrailingConstraints where abs(trailing.constant - (-lowerTrailingMargin)) > 0.5 {
            trailing.constant = -lowerTrailingMargin
        }
        if let backLeading = floatingBackLeadingConstraint, abs(backLeading.constant - margin) > 0.5 {
            backLeading.constant = margin
        }

        if snapshot.isAnyDuoPosture {
            // V24/V26.1 calibrated 6-posture Row-1 alignment (`48.0pt` Wi-Fi/clock axis, `40.0pt` outer landscape,
            // or coaxial left-rail stacking beneath top-left camera on folded outer landscape).
            let header = snapshot.statusHeaderGeometry
            floatingBackTopConstraint?.isActive = false
            floatingBackMinTopConstraint?.isActive = false
            floatingBackLeadingConstraint?.isActive = false
            topRightGlassTrailingConstraint?.isActive = false

            let row1CenterY: CGFloat
            let backSize: CGFloat
            let leadingAvoid: CGFloat
            let trailingAvoid: CGFloat
            if outerLandDetailSpec.alignsBackButtonWithLeftRail {
                row1CenterY = CGFloat(outerLandDetailSpec.backButtonCenterY)
                backSize = CGFloat(outerLandDetailSpec.backButtonSize)
                leadingAvoid = CGFloat(outerLandDetailSpec.backButtonLeading)
                trailingAvoid = max(20.0, CGFloat(header.topRowTrailingAvoidance))
            } else {
                row1CenterY = CGFloat(header.rowCenterY > 0.0 ? header.rowCenterY : Double(snapshot.topRowCenterY > 0 ? snapshot.topRowCenterY : 48.0))
                backSize = CGFloat(header.leadingBackButtonSize)
                if snapshot.isDuoOuterLandscape {
                    leadingAvoid = max(20.0, CGFloat(header.topRowLeadingAvoidance))
                    trailingAvoid = max(20.0, CGFloat(header.topRowTrailingAvoidance))
                } else if snapshot.isDuoBook {
                    let leftMin = snapshot.verticalBarEdge == .leading
                        ? max(20.0, CGFloat(header.topRowLeadingAvoidance))
                        : max(20.0, snapshot.leadingPaneRect.minX + 20.0)
                    leadingAvoid = leftMin
                    trailingAvoid = max(20.0, CGFloat(header.topRowTrailingAvoidance))
                } else {
                    leadingAvoid = max(20.0, CGFloat(header.topRowLeadingAvoidance))
                    trailingAvoid = max(20.0, CGFloat(header.topRowTrailingAvoidance))
                }
            }

            if let bw = floatingBackWidthConstraint, abs(bw.constant - backSize) > 0.5 { bw.constant = backSize }
            if let bh = floatingBackHeightConstraint, abs(bh.constant - backSize) > 0.5 { bh.constant = backSize }

            if let cy = floatingBackDuoCenterYConstraint {
                if abs(cy.constant - row1CenterY) > 0.5 { cy.constant = row1CenterY }
                cy.isActive = true
            }
            if let lead = floatingBackDuoLeadingConstraint {
                if abs(lead.constant - leadingAvoid) > 0.5 { lead.constant = leadingAvoid }
                lead.isActive = true
            }
            if let trail = topRightGlassDuoTrailingConstraint {
                if abs(trail.constant - (-trailingAvoid)) > 0.5 { trail.constant = -trailingAvoid }
                trail.isActive = true
            }

            if useOuterVerticalActionRail {
                let railW = CGFloat(header.verticalRailWidth)
                let edgeOffset = CGFloat(header.verticalRailEdgeOffset)
                let isCompactRail = header.isCompactRailDensity
                let btnSize: CGFloat = isCompactRail ? 36.0 : 40.0
                for c in detailVerticalRailButtonSizeConstraints where abs(c.constant - btnSize) > 0.1 {
                    c.constant = btnSize
                }
                detailVerticalActionStack.spacing = isCompactRail ? 3.0 : 4.0
                detailVerticalActionRail.cornerRadius = railW * 0.5
                if let rw = detailVerticalRailWidthConstraint, abs(rw.constant - railW) > 0.5 {
                    rw.constant = railW
                }

                if snapshot.verticalBarEdge == .leading {
                    detailVerticalRailTrailingConstraint?.isActive = false
                    if let rl = detailVerticalRailLeadingConstraint {
                        if abs(rl.constant - edgeOffset) > 0.5 { rl.constant = edgeOffset }
                        rl.isActive = true
                    }
                } else {
                    detailVerticalRailLeadingConstraint?.isActive = false
                    if let rt = detailVerticalRailTrailingConstraint {
                        if abs(rt.constant - (-edgeOffset)) > 0.5 { rt.constant = -edgeOffset }
                        rt.isActive = true
                    }
                }

                let effectiveH = targetSize?.height ?? (view.bounds.height > 1 ? view.bounds.height : snapshot.bounds.height)
                let estimatedRailH = 12.0 + btnSize * 3.0 + detailVerticalActionStack.spacing * 2.0
                let baseBottomMargin: CGFloat = isCompactRail
                    ? (max(view.safeAreaInsets.bottom, 12.0) + 8.0)
                    : (max(view.safeAreaInsets.bottom, 16.0) + 12.0)
                let bottomMargin = max(baseBottomMargin, CGFloat(header.verticalRailBottomClearance))
                let maxRailTopY = max(8.0, effectiveH - bottomMargin - estimatedRailH)
                let railTopY: CGFloat
                if outerLandDetailSpec.alignsBackButtonWithLeftRail {
                    railTopY = min(CGFloat(outerLandDetailSpec.verticalRailTopY), maxRailTopY)
                } else {
                    let topClearance = CGFloat(header.verticalRailTopClearance)
                    let availableBandH = max(0.0, effectiveH - topClearance - bottomMargin)
                    let rawRailTopY = topClearance + max(0.0, (availableBandH - estimatedRailH) * CGFloat(header.verticalRailLowerBias))
                    railTopY = min(rawRailTopY, maxRailTopY)
                }
                if let rTop = detailVerticalRailTopConstraint, abs(rTop.constant - railTopY) > 0.5 {
                    rTop.constant = railTopY
                }
                detailVerticalMoreButton.menu = UIMenu(title: "影片操作", children: verticalDockOverflowMenuActions())
            }
        } else {
            floatingBackDuoCenterYConstraint?.isActive = false
            floatingBackDuoLeadingConstraint?.isActive = false
            topRightGlassDuoTrailingConstraint?.isActive = false
            if let bw = floatingBackWidthConstraint, abs(bw.constant - 40.0) > 0.5 { bw.constant = 40.0 }
            if let bh = floatingBackHeightConstraint, abs(bh.constant - 40.0) > 0.5 { bh.constant = 40.0 }

            if let minC = floatingBackMinTopConstraint {
                if abs(minC.constant - 8.0) > 0.5 { minC.constant = 8.0 }
                minC.isActive = true
            }
            if let topC = floatingBackTopConstraint {
                if abs(topC.constant - 8.0) > 0.5 { topC.constant = 8.0 }
                topC.isActive = true
            }
            floatingBackLeadingConstraint?.isActive = true
            if let rightTrailing = topRightGlassTrailingConstraint {
                if abs(rightTrailing.constant - (-margin)) > 0.5 { rightTrailing.constant = -margin }
                rightTrailing.isActive = true
            }
        }

        let horizontalScrollRightSafeInset: CGFloat = snapshot.isAnyDuoPosture
            ? 0.0
            : view.safeAreaInsets.right
        if let pillsFlow = pillsFlowLayout {
            let targetPillInset = UIEdgeInsets(
                top: 0,
                left: lowerLeadingMargin,
                bottom: 0,
                right: lowerTrailingMargin + horizontalScrollRightSafeInset
            )
            if pillsFlow.sectionInset != targetPillInset {
                pillsFlow.sectionInset = targetPillInset
                pillsFlow.invalidateLayout()
            }
        }
        let seasonLeftExtra: CGFloat = outerLandDetailSpec.alignsBackButtonWithLeftRail ? (lowerLeadingMargin - margin) : 0.0
        if abs(seasonScroll.contentInset.left - seasonLeftExtra) > 0.5
            || abs(seasonScroll.contentInset.right - horizontalScrollRightSafeInset) > 0.5
        {
            seasonScroll.contentInset.left = seasonLeftExtra
            seasonScroll.contentInset.right = horizontalScrollRightSafeInset
        }
        if abs(paginationScroll.contentInset.left - seasonLeftExtra) > 0.5
            || abs(paginationScroll.contentInset.right - horizontalScrollRightSafeInset) > 0.5
        {
            paginationScroll.contentInset.left = seasonLeftExtra
            paginationScroll.contentInset.right = horizontalScrollRightSafeInset
        }
        updateStillsCollectionLayout(for: snapshot, margin: lowerTrailingMargin, leadingMargin: lowerLeadingMargin)

        let isCompactVertical = traitCollection.verticalSizeClass == .compact
        let bottomPad: CGFloat = view.safeAreaInsets.bottom + (snapshot.isPad ? 44.0 : (isCompactVertical ? 24.0 : 34.0))
        let topScrollInset: CGFloat = snapshot.isDuoTabletop ? 14.0 : 0.0
        if abs(scrollView.contentInset.top - topScrollInset) > 0.5
            || abs(scrollView.contentInset.bottom - bottomPad) > 0.5
        {
            scrollView.contentInset = UIEdgeInsets(top: topScrollInset, left: 0, bottom: bottomPad, right: 0)
            scrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: topScrollInset, left: 0, bottom: bottomPad, right: 0)
        }

        // In Book mode, clear Row-1 `[下载][收藏]` pills (centerY=43pt, contentBelowStatusMinY=74pt -> >= 78pt top inset).
        let trailingTopPad: CGFloat = snapshot.isDuoBook
            ? max(CGFloat(snapshot.statusHeaderGeometry.contentBelowStatusMinY) + 4.0, 78.0)
            : (view.safeAreaInsets.top + (snapshot.usesTopGlassCapsuleNav ? 56.0 : 16.0))
        if abs(duoTrailingScrollView.contentInset.top - trailingTopPad) > 0.5
            || abs(duoTrailingScrollView.contentInset.bottom - bottomPad) > 0.5
        {
            duoTrailingScrollView.contentInset = UIEdgeInsets(top: trailingTopPad, left: 0, bottom: bottomPad, right: 0)
            duoTrailingScrollView.verticalScrollIndicatorInsets = UIEdgeInsets(top: trailingTopPad, left: 0, bottom: bottomPad, right: 0)
        }

        let castInset: CGFloat
        if snapshot.isAnyDuoPosture {
            castInset = margin
        } else {
            castInset = margin + max(view.safeAreaInsets.left, view.safeAreaInsets.right)
        }
        castSectionView.updateHorizontalInset(castInset)
    }

    private func updateAtmosphereInkForFadeProgress(_ fadeProgress: CGFloat, forceUpdate: Bool = false) {
        let t = min(max(fadeProgress, 0.0), 1.0)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let primaryInk = MarcoColors.primaryText.resolvedColor(with: darkTraits)
        let secondaryInk = MarcoColors.secondaryText.resolvedColor(with: darkTraits)
        let tertiaryInk = MarcoColors.tertiaryText.resolvedColor(with: darkTraits)

        floatingBackIconView.tintColor = .white

        heroMetaLabel.textColor = AmbientGlowView.interpolateColor(
            from: UIColor.white.withAlphaComponent(0.86),
            to: secondaryInk,
            progress: t
        )
        synopsisLabel.textColor = AmbientGlowView.interpolateColor(
            from: UIColor.white.withAlphaComponent(0.88),
            to: secondaryInk,
            progress: t
        )
        synopsisToggleHintLabel.textColor = AmbientGlowView.interpolateColor(
            from: UIColor.white.withAlphaComponent(0.76),
            to: MarcoColors.accentTint.resolvedColor(with: darkTraits),
            progress: t
        )
        matchedFileNameLabel.textColor = AmbientGlowView.interpolateColor(
            from: UIColor.white.withAlphaComponent(0.72),
            to: secondaryInk,
            progress: t
        )
        episodesHeaderLabel.textColor = AmbientGlowView.interpolateColor(
            from: .white,
            to: primaryInk,
            progress: t
        )
        episodesCountLabel.textColor = AmbientGlowView.interpolateColor(
            from: UIColor.white.withAlphaComponent(0.68),
            to: tertiaryInk,
            progress: t
        )

        // V21: VideoDetailViewController stays permanently fixed dark cinema polarity (ZERO white-bottom split on scroll).
        let overCinemaBackdrop = true
        if forceUpdate || !isHeroOverCinemaBackdrop {
            isHeroOverCinemaBackdrop = overCinemaBackdrop
            floatingBackGlass.overrideUserInterfaceStyle = .dark
            floatingDownloadGlass.setOverDarkBackdrop(true)
            floatingFavoriteGlass.setOverDarkBackdrop(true)
            mediaBadgeRow.onDarkBackdrop = true
            primaryPlayButton.setAppearance(.heroWhite)
            castSectionView.overrideUserInterfaceStyle = .dark
            routeControlCard.setOverDarkBackdrop(true)
            sourceResourceTitleBar.applyOverCinemaBackdrop(true)
            episodesSection.overrideUserInterfaceStyle = .dark
            statusBannerCard.overrideUserInterfaceStyle = .dark
            noticeBannerCard.overrideUserInterfaceStyle = .dark
            applyBannerAtmosphereStyle(overCinemaBackdrop: true)
        }
    }

    private func applyBannerAtmosphereStyle(overCinemaBackdrop: Bool) {
        if overCinemaBackdrop {
            let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
            let darkGold = MarcoColors.ratingGold.resolvedColor(with: darkTraits)
            let darkAccent = MarcoColors.accentTint.resolvedColor(with: darkTraits)

            statusBannerCard.backgroundColor = UIColor(white: 0.10, alpha: 0.68)
            statusBannerCard.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.22))
            statusLabel.textColor = UIColor.white.withAlphaComponent(0.94)
            statusSpinner.color = UIColor.white.withAlphaComponent(0.90)
            statusImportSubButton.backgroundColor = UIColor.white.withAlphaComponent(0.16)
            statusImportSubButton.setTitleColor(UIColor.white.withAlphaComponent(0.95), for: .normal)

            noticeBannerCard.backgroundColor = UIColor(red: 0.24, green: 0.17, blue: 0.05, alpha: 0.78)
            noticeBannerCard.applyHairlineBorder(color: darkGold.withAlphaComponent(0.50))
            noticeLabel.textColor = UIColor.white.withAlphaComponent(0.95)
            noticeActionButton.setTitleColor(darkAccent, for: .normal)
        } else {
            let isDarkSurface = traitCollection.userInterfaceStyle == .dark
            let resolvedHairline = MarcoColors.hairlineBorder.resolvedColor(with: traitCollection)
            let resolvedGold = MarcoColors.ratingGold.resolvedColor(with: traitCollection)
            let resolvedPrimary = MarcoColors.primaryText.resolvedColor(with: traitCollection)
            let resolvedAccent = MarcoColors.accentTint.resolvedColor(with: traitCollection)

            statusBannerCard.backgroundColor = MarcoColors.cardSurface
            statusBannerCard.applyHairlineBorder(color: resolvedHairline)
            statusLabel.textColor = resolvedPrimary
            statusSpinner.color = nil
            statusImportSubButton.backgroundColor = MarcoColors.subtleFill
            statusImportSubButton.setTitleColor(resolvedPrimary, for: .normal)

            noticeBannerCard.backgroundColor = isDarkSurface
                ? resolvedGold.withAlphaComponent(0.18)
                : UIColor(red: 0.96, green: 0.89, blue: 0.74, alpha: 0.55)
            noticeBannerCard.applyHairlineBorder(color: resolvedGold.withAlphaComponent(0.45))
            noticeLabel.textColor = resolvedPrimary
            noticeActionButton.setTitleColor(resolvedAccent, for: .normal)
        }
    }

    // MARK: - Hierarchy Construction

    private func setupBackdropAndScrollHierarchy() {
        ambientGlowView.translatesAutoresizingMaskIntoConstraints = false
        let fadeSpan: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 340.0 : 280.0
        ambientGlowView.configureFullScreenCinemaBackdrop(fadeSpan: fadeSpan, animated: false)
        view.addSubview(ambientGlowView)

        duoTabletopTopHostView.translatesAutoresizingMaskIntoConstraints = false
        duoTabletopTopHostView.backgroundColor = .clear
        duoTabletopTopHostView.clipsToBounds = true
        duoTabletopTopHostView.isHidden = true
        duoTabletopTopHostView.accessibilityIdentifier = "marco.detail.duo.tabletop_top_showcase"
        view.addSubview(duoTabletopTopHostView)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.showsVerticalScrollIndicator = true
        scrollView.backgroundColor = .clear
        scrollView.delegate = self
        view.addSubview(scrollView)

        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.axis = .vertical
        mainStack.spacing = 16
        mainStack.alignment = .fill
        scrollView.addSubview(mainStack)

        duoTrailingScrollView.translatesAutoresizingMaskIntoConstraints = false
        duoTrailingScrollView.contentInsetAdjustmentBehavior = .never
        duoTrailingScrollView.alwaysBounceVertical = true
        duoTrailingScrollView.showsVerticalScrollIndicator = true
        duoTrailingScrollView.backgroundColor = .clear
        duoTrailingScrollView.isHidden = true
        view.addSubview(duoTrailingScrollView)

        duoTrailingStack.translatesAutoresizingMaskIntoConstraints = false
        duoTrailingStack.axis = .vertical
        duoTrailingStack.spacing = 14
        duoTrailingStack.alignment = .fill
        duoTrailingScrollView.addSubview(duoTrailingStack)

        let tabletopTopH = duoTabletopTopHostView.heightAnchor.constraint(equalToConstant: 0)
        duoTabletopTopHeightConstraint = tabletopTopH

        let leftTop = scrollView.topAnchor.constraint(equalTo: view.topAnchor)
        let leftLeading = scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let leftTrailing = scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        scrollViewTopConstraint = leftTop
        scrollViewLeadingConstraint = leftLeading
        scrollViewTrailingConstraint = leftTrailing

        let rightLeading = duoTrailingScrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let rightTrailing = duoTrailingScrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        duoTrailingLeadingConstraint = rightLeading
        duoTrailingTrailingConstraint = rightTrailing

        NSLayoutConstraint.activate([
            ambientGlowView.topAnchor.constraint(equalTo: view.topAnchor),
            ambientGlowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ambientGlowView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ambientGlowView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            duoTabletopTopHostView.topAnchor.constraint(equalTo: view.topAnchor),
            duoTabletopTopHostView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            duoTabletopTopHostView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabletopTopH,

            leftTop,
            leftLeading,
            leftTrailing,
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            mainStack.topAnchor.constraint(equalTo: scrollView.topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            mainStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -24),
            mainStack.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            duoTrailingScrollView.topAnchor.constraint(equalTo: view.topAnchor),
            rightLeading,
            rightTrailing,
            duoTrailingScrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            duoTrailingStack.topAnchor.constraint(equalTo: duoTrailingScrollView.contentLayoutGuide.topAnchor),
            duoTrailingStack.leadingAnchor.constraint(equalTo: duoTrailingScrollView.contentLayoutGuide.leadingAnchor),
            duoTrailingStack.trailingAnchor.constraint(equalTo: duoTrailingScrollView.contentLayoutGuide.trailingAnchor),
            duoTrailingStack.bottomAnchor.constraint(equalTo: duoTrailingScrollView.contentLayoutGuide.bottomAnchor, constant: -24),
            duoTrailingStack.widthAnchor.constraint(equalTo: duoTrailingScrollView.frameLayoutGuide.widthAnchor),
        ])
    }

    private func setupFullBleedHeroSection() {
        heroContainer.translatesAutoresizingMaskIntoConstraints = false
        heroContainer.backgroundColor = .clear
        heroContainer.clipsToBounds = false
        heroContainer.accessibilityIdentifier = "marco.detail.stage1.hero"
        mainStack.addArrangedSubview(heroContainer)

        let initialHeroH = resolvedHeroHeight(for: view.bounds.size)
        currentHeroStageHeight = initialHeroH

        // Spacer guide locking heroContainer minimum height to 76%-78% viewport height
        let heroStageGuide = UIView()
        heroStageGuide.translatesAutoresizingMaskIntoConstraints = false
        heroStageGuide.isUserInteractionEnabled = false
        heroStageGuide.backgroundColor = .clear
        heroContainer.addSubview(heroStageGuide)

        let heightConstraint = heroStageGuide.heightAnchor.constraint(equalToConstant: initialHeroH)
        heightConstraint.priority = .required
        heroStageHeightConstraint = heightConstraint

        // Full-bleed poster artwork container (frame driven in updateHeroArtworkGeometry for smooth overscroll + parallax)
        heroArtworkContainer.backgroundColor = .clear
        heroArtworkContainer.clipsToBounds = false
        heroArtworkContainer.isUserInteractionEnabled = false
        heroContainer.addSubview(heroArtworkContainer)

        heroPosterImageView.contentMode = .scaleAspectFill
        heroPosterImageView.clipsToBounds = true
        heroPosterImageView.backgroundColor = .clear
        heroArtworkContainer.addSubview(heroPosterImageView)

        configureBottomSmoothstepAlphaMask()

        // Subtle top-edge vignette gradient ONLY (zero top blur bar, zero hairline)
        heroTopVignetteLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        heroTopVignetteLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        heroTopVignetteLayer.colors = [
            UIColor.black.withAlphaComponent(0.36).cgColor,
            UIColor.black.withAlphaComponent(0.16).cgColor,
            UIColor.clear.cgColor,
        ]
        heroTopVignetteLayer.locations = [0.0, 0.48, 1.0]
        heroArtworkContainer.layer.addSublayer(heroTopVignetteLayer)

        // Subtle soft readability lift behind lower-middle hero copy fading cleanly to .clear before bottom edge
        heroReadabilityScrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        heroReadabilityScrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        heroReadabilityScrimLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.22).cgColor,
            UIColor.black.withAlphaComponent(0.42).cgColor,
            UIColor.black.withAlphaComponent(0.16).cgColor,
            UIColor.clear.cgColor,
        ]
        heroReadabilityScrimLayer.locations = [0.0, 0.30, 0.58, 0.82, 1.0]
        heroArtworkContainer.layer.addSublayer(heroReadabilityScrimLayer)

        // Strictly horizontally centered lower-middle Hero Content Stack
        heroContentStack.translatesAutoresizingMaskIntoConstraints = false
        heroContentStack.axis = .vertical
        heroContentStack.alignment = .center
        heroContentStack.spacing = 8
        heroContentStack.clipsToBounds = false
        heroContentStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        heroContainer.addSubview(heroContentStack)

        // 1. Single-plane depth title / studio clearlogo (strictly centered)
        depthTitleView.translatesAutoresizingMaskIntoConstraints = false

        // 2. Audio/video spec & rating badges (strictly centered, dark backdrop styling)
        mediaBadgeRow.translatesAutoresizingMaskIntoConstraints = false
        mediaBadgeRow.onDarkBackdrop = true
        mediaBadgeRow.alignment = .center

        // 3. Metadata line (`年代 · 国家/地区 · 类型`, centered)
        heroMetaLabel.translatesAutoresizingMaskIntoConstraints = false
        heroMetaLabel.font = MarcoTypography.cardSubtitle
        heroMetaLabel.textColor = UIColor.white.withAlphaComponent(0.86)
        heroMetaLabel.textAlignment = .center
        heroMetaLabel.numberOfLines = 1
        heroMetaLabel.lineBreakMode = .byTruncatingTail
        heroMetaLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        // 4. Centered 2-line synopsis (tap directly to toggle expand/collapse, tight spacing)
        synopsisLabel.translatesAutoresizingMaskIntoConstraints = false
        synopsisLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        synopsisLabel.textColor = UIColor.white.withAlphaComponent(0.88)
        synopsisLabel.textAlignment = .center
        synopsisLabel.numberOfLines = 2
        synopsisLabel.lineBreakMode = .byTruncatingTail
        synopsisLabel.isUserInteractionEnabled = true
        synopsisLabel.accessibilityIdentifier = "marco.detail.stage1.synopsis"
        synopsisLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let synopsisTap = UITapGestureRecognizer(target: self, action: #selector(toggleSynopsisExpansion))
        synopsisLabel.addGestureRecognizer(synopsisTap)

        synopsisToggleHintLabel.translatesAutoresizingMaskIntoConstraints = false
        synopsisToggleHintLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        synopsisToggleHintLabel.textColor = UIColor.white.withAlphaComponent(0.76)
        synopsisToggleHintLabel.textAlignment = .center
        synopsisToggleHintLabel.text = "展开 ▾"
        synopsisToggleHintLabel.isUserInteractionEnabled = true
        synopsisToggleHintLabel.isHidden = true
        let hintTap = UITapGestureRecognizer(target: self, action: #selector(toggleSynopsisExpansion))
        synopsisToggleHintLabel.addGestureRecognizer(hintTap)

        // 5. Centered compact primary CTA button (height 44pt, compact pill width, ONLY "播放" or "继续播放")
        primaryPlayButton.accessibilityIdentifier = "marco.detail.stage1.play_button"
        primaryPlayButton.addTarget(self, action: #selector(handlePlayPrimary), for: .touchUpInside)

        // 6. Centered 12pt matched filename directly beneath button
        matchedFileNameLabel.translatesAutoresizingMaskIntoConstraints = false
        matchedFileNameLabel.accessibilityIdentifier = "marco.detail.matched_filename_label"
        matchedFileNameLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .regular)
        matchedFileNameLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        matchedFileNameLabel.textAlignment = .center
        matchedFileNameLabel.numberOfLines = 2
        matchedFileNameLabel.lineBreakMode = .byTruncatingMiddle
        matchedFileNameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        heroContentStack.addArrangedSubview(depthTitleView)
        heroContentStack.addArrangedSubview(mediaBadgeRow)
        heroContentStack.addArrangedSubview(heroMetaLabel)
        heroContentStack.addArrangedSubview(synopsisLabel)
        heroContentStack.addArrangedSubview(synopsisToggleHintLabel)
        heroContentStack.addArrangedSubview(primaryPlayButton)
        heroContentStack.addArrangedSubview(matchedFileNameLabel)

        heroContentStack.setCustomSpacing(10, after: depthTitleView)
        heroContentStack.setCustomSpacing(7, after: mediaBadgeRow)
        heroContentStack.setCustomSpacing(8, after: heroMetaLabel)
        heroContentStack.setCustomSpacing(3, after: synopsisLabel)
        heroContentStack.setCustomSpacing(10, after: synopsisToggleHintLabel)
        heroContentStack.setCustomSpacing(7, after: primaryPlayButton)

        let maxContentWidth = heroContentStack.widthAnchor.constraint(lessThanOrEqualToConstant: 560)
        maxContentWidth.priority = .required
        let maxSafeWidth = heroContentStack.widthAnchor.constraint(
            lessThanOrEqualTo: heroContainer.safeAreaLayoutGuide.widthAnchor,
            constant: -40
        )
        maxSafeWidth.priority = .required
        let minSafeLeading = heroContentStack.leadingAnchor.constraint(
            greaterThanOrEqualTo: heroContainer.safeAreaLayoutGuide.leadingAnchor,
            constant: 20
        )
        minSafeLeading.priority = .required
        let maxSafeTrailing = heroContentStack.trailingAnchor.constraint(
            lessThanOrEqualTo: heroContainer.safeAreaLayoutGuide.trailingAnchor,
            constant: -20
        )
        maxSafeTrailing.priority = .required
        let fillContentWidth = heroContentStack.widthAnchor.constraint(
            equalTo: heroContainer.safeAreaLayoutGuide.widthAnchor,
            constant: -40
        )
        fillContentWidth.priority = .defaultHigh
        heroContentSafeWidthConstraints = [maxSafeWidth, minSafeLeading, maxSafeTrailing, fillContentWidth]

        // V22/V24 physical constraints (symmetric on unfolded Duo; left-aligned at leading=20pt on .duoOuterCompact).
        let physCenterX = heroContentStack.centerXAnchor.constraint(equalTo: heroContainer.centerXAnchor)
        let physLeadingFixed = heroContentStack.leadingAnchor.constraint(
            equalTo: heroContainer.leadingAnchor,
            constant: CGFloat(DuoPostureLayoutMath.duoOuterCompactEditorialLeadingMargin)
        )
        physLeadingFixed.priority = .required
        let physLeading = heroContentStack.leadingAnchor.constraint(
            greaterThanOrEqualTo: heroContainer.leadingAnchor,
            constant: 24
        )
        physLeading.priority = .required
        let physTrailing = heroContentStack.trailingAnchor.constraint(
            lessThanOrEqualTo: heroContainer.trailingAnchor,
            constant: -24
        )
        physTrailing.priority = .required
        let physMaxWidth = heroContentStack.widthAnchor.constraint(
            lessThanOrEqualTo: heroContainer.widthAnchor,
            constant: -48
        )
        physMaxWidth.priority = .required
        let physFillWidth = heroContentStack.widthAnchor.constraint(
            equalTo: heroContainer.widthAnchor,
            constant: -48
        )
        physFillWidth.priority = .defaultHigh
        heroContentPhysicalCenterXConstraint = physCenterX
        heroContentPhysicalLeadingFixedConstraint = physLeadingFixed
        heroContentPhysicalLeadingConstraint = physLeading
        heroContentPhysicalTrailingConstraint = physTrailing
        heroContentPhysicalMaxWidthConstraint = physMaxWidth
        heroContentPhysicalFillWidthConstraint = physFillWidth

        let centerX = heroContentStack.centerXAnchor.constraint(equalTo: heroContainer.safeAreaLayoutGuide.centerXAnchor)
        let padLeading = heroContentStack.leadingAnchor.constraint(
            equalTo: heroContainer.safeAreaLayoutGuide.leadingAnchor,
            constant: currentHorizontalMargin
        )
        padLeading.priority = .required
        heroContentCenterXConstraint = centerX
        heroContentLeadingPadConstraint = padLeading

        let heroTopMin = heroContentStack.topAnchor.constraint(greaterThanOrEqualTo: heroContainer.topAnchor, constant: 120)
        heroContentTopMinConstraint = heroTopMin
        let heroBottom = heroContentStack.bottomAnchor.constraint(equalTo: heroContainer.bottomAnchor, constant: -14)
        heroContentBottomConstraint = heroBottom

        NSLayoutConstraint.activate([
            heroStageGuide.topAnchor.constraint(equalTo: heroContainer.topAnchor),
            heroStageGuide.leadingAnchor.constraint(equalTo: heroContainer.leadingAnchor),
            heroStageGuide.trailingAnchor.constraint(equalTo: heroContainer.trailingAnchor),
            heightConstraint,
            heroContainer.bottomAnchor.constraint(greaterThanOrEqualTo: heroStageGuide.bottomAnchor),

            centerX,
            maxContentWidth,
            maxSafeWidth,
            minSafeLeading,
            maxSafeTrailing,
            fillContentWidth,
            heroTopMin,
            heroBottom,

            depthTitleView.widthAnchor.constraint(equalTo: heroContentStack.widthAnchor),
            mediaBadgeRow.widthAnchor.constraint(equalTo: heroContentStack.widthAnchor),
            heroMetaLabel.widthAnchor.constraint(equalTo: heroContentStack.widthAnchor),
            synopsisLabel.widthAnchor.constraint(equalTo: heroContentStack.widthAnchor),
            synopsisToggleHintLabel.heightAnchor.constraint(equalToConstant: 15),

            primaryPlayButton.heightAnchor.constraint(equalToConstant: 44),
            primaryPlayButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 148),
            primaryPlayButton.widthAnchor.constraint(lessThanOrEqualToConstant: 210),

            matchedFileNameLabel.widthAnchor.constraint(equalTo: heroContentStack.widthAnchor),
        ])
    }

    private func setupTabletopSynopsisCard() {
        tabletopSynopsisCard.backgroundColor = UIColor(white: 0.11, alpha: 0.72)
        tabletopSynopsisCard.applyContinuousCorners(MarcoRadii.card)
        tabletopSynopsisCard.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.14))

        tabletopSynopsisTitleLabel.font = UIFont.systemFont(ofSize: 13.0, weight: .semibold)
        tabletopSynopsisTitleLabel.textColor = UIColor.white.withAlphaComponent(0.92)
        tabletopSynopsisTitleLabel.text = "剧情简介"

        tabletopSynopsisBodyLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .regular)
        tabletopSynopsisBodyLabel.textColor = UIColor.white.withAlphaComponent(0.84)
        tabletopSynopsisBodyLabel.numberOfLines = 4
        tabletopSynopsisBodyLabel.lineBreakMode = .byTruncatingTail

        tabletopMatchedFileLabel.font = UIFont.systemFont(ofSize: 12.0, weight: .regular)
        tabletopMatchedFileLabel.textColor = UIColor.white.withAlphaComponent(0.64)
        tabletopMatchedFileLabel.numberOfLines = 1
        tabletopMatchedFileLabel.lineBreakMode = .byTruncatingMiddle

        let stack = UIStackView(arrangedSubviews: [
            tabletopSynopsisTitleLabel,
            tabletopSynopsisBodyLabel,
            tabletopMatchedFileLabel,
        ])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 6
        tabletopSynopsisCard.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: tabletopSynopsisCard.topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: tabletopSynopsisCard.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: tabletopSynopsisCard.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: tabletopSynopsisCard.bottomAnchor, constant: -12),
        ])

        let wrapper = wrapWithMargins(tabletopSynopsisCard)
        wrapper.isHidden = true
        tabletopSynopsisWrapper = wrapper
        mainStack.addArrangedSubview(wrapper)
    }

    private func setupFloatingTopGlassControls() {
        // Top-left: 40x40 floating glass back circle
        floatingBackGlass.translatesAutoresizingMaskIntoConstraints = false
        floatingBackGlass.overrideUserInterfaceStyle = .dark
        floatingBackGlass.isAccessibilityElement = true
        floatingBackGlass.accessibilityTraits = .button
        floatingBackGlass.accessibilityIdentifier = "marco.detail.back_button"
        floatingBackGlass.accessibilityLabel = "返回"
        let backTap = UITapGestureRecognizer(target: self, action: #selector(handleFloatingBackTapped))
        floatingBackGlass.addGestureRecognizer(backTap)
        floatingBackGlass.addInteraction(UIPointerInteraction(delegate: self))
        view.addSubview(floatingBackGlass)

        floatingBackIconView.translatesAutoresizingMaskIntoConstraints = false
        floatingBackIconView.image = MarcoSymbols.image("chevron.backward", pointSize: 16, weight: .semibold)?
            .withRenderingMode(.alwaysTemplate)
        floatingBackIconView.contentMode = .scaleAspectFit
        floatingBackIconView.isUserInteractionEnabled = false
        floatingBackIconView.tintColor = .white
        floatingBackGlass.contentView.addSubview(floatingBackIconView)

        // Top-right: floating glass capsules for Download & Favorite
        topRightGlassContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(topRightGlassContainer)

        floatingDownloadGlass.accessibilityIdentifier = "marco.detail.download_button"
        floatingFavoriteGlass.accessibilityIdentifier = "marco.detail.favorite_button"

        let rightStack = UIStackView(arrangedSubviews: [floatingDownloadGlass, floatingFavoriteGlass])
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.axis = .horizontal
        rightStack.alignment = .center
        rightStack.spacing = 8
        topRightGlassContainer.contentView.addSubview(rightStack)

        let backTop = floatingBackGlass.topAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.topAnchor,
            constant: 8
        )
        backTop.priority = .defaultHigh
        let backMinTop = floatingBackGlass.topAnchor.constraint(
            greaterThanOrEqualTo: view.topAnchor,
            constant: 8
        )
        backMinTop.priority = .required
        floatingBackTopConstraint = backTop
        floatingBackMinTopConstraint = backMinTop

        let backLeading = floatingBackGlass.leadingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.leadingAnchor,
            constant: currentHorizontalMargin
        )
        floatingBackLeadingConstraint = backLeading
        let rightTrailing = topRightGlassContainer.trailingAnchor.constraint(
            equalTo: view.safeAreaLayoutGuide.trailingAnchor,
            constant: -currentHorizontalMargin
        )
        topRightGlassTrailingConstraint = rightTrailing

        // V24 Duo physical Row-1 constraints (calibrated 48.0pt Wi-Fi/clock axis & physical edge avoidance)
        let duoCenterY = floatingBackGlass.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        duoCenterY.priority = .required
        let duoLeading = floatingBackGlass.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        duoLeading.priority = .required
        let duoTrailing = topRightGlassContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -156.0)
        duoTrailing.priority = .required
        floatingBackDuoCenterYConstraint = duoCenterY
        floatingBackDuoLeadingConstraint = duoLeading
        topRightGlassDuoTrailingConstraint = duoTrailing

        let backWidth = floatingBackGlass.widthAnchor.constraint(equalToConstant: 40)
        let backHeight = floatingBackGlass.heightAnchor.constraint(equalToConstant: 40)
        floatingBackWidthConstraint = backWidth
        floatingBackHeightConstraint = backHeight

        // V23 Folded Outer Screen lightweight vertical action rail (`56/52pt`, locked to `48pt` camera axis, lower-biased)
        detailVerticalActionRail.translatesAutoresizingMaskIntoConstraints = false
        detailVerticalActionRail.overrideUserInterfaceStyle = .dark
        detailVerticalActionRail.isHidden = true
        detailVerticalActionRail.accessibilityIdentifier = "marco.detail.vertical_action_rail"
        view.addSubview(detailVerticalActionRail)

        detailVerticalActionStack.translatesAutoresizingMaskIntoConstraints = false
        detailVerticalActionStack.axis = .vertical
        detailVerticalActionStack.alignment = .center
        detailVerticalActionStack.distribution = .equalSpacing
        detailVerticalActionStack.spacing = 4
        detailVerticalActionRail.contentView.addSubview(detailVerticalActionStack)

        configureDetailVerticalRailButton(
            detailVerticalDownloadButton,
            symbolName: "arrow.down.circle",
            accessibilityLabel: "缓存下载",
            accessibilityIdentifier: "marco.detail.vertical_rail.download",
            action: #selector(handleDetailVerticalDownloadTapped),
            isMenuPrimaryAction: false
        )
        configureDetailVerticalRailButton(
            detailVerticalFavoriteButton,
            symbolName: "heart",
            accessibilityLabel: "收藏",
            accessibilityIdentifier: "marco.detail.vertical_rail.favorite",
            action: #selector(handleDetailVerticalFavoriteTapped),
            isMenuPrimaryAction: false
        )
        configureDetailVerticalRailButton(
            detailVerticalMoreButton,
            symbolName: "ellipsis",
            accessibilityLabel: "更多影片操作",
            accessibilityIdentifier: "marco.detail.vertical_rail.more",
            action: nil,
            isMenuPrimaryAction: true
        )
        for btn in [detailVerticalDownloadButton, detailVerticalFavoriteButton, detailVerticalMoreButton] {
            detailVerticalActionStack.addArrangedSubview(btn)
        }

        let railTop = detailVerticalActionRail.topAnchor.constraint(equalTo: view.topAnchor, constant: 182.0)
        let railLeading = detailVerticalActionRail.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        let railTrailing = detailVerticalActionRail.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20.0)
        let railWidth = detailVerticalActionRail.widthAnchor.constraint(equalToConstant: 56.0)
        detailVerticalRailTopConstraint = railTop
        detailVerticalRailLeadingConstraint = railLeading
        detailVerticalRailTrailingConstraint = railTrailing
        detailVerticalRailWidthConstraint = railWidth

        NSLayoutConstraint.activate([
            backTop,
            backMinTop,
            backLeading,
            backWidth,
            backHeight,

            floatingBackIconView.centerXAnchor.constraint(equalTo: floatingBackGlass.contentView.centerXAnchor, constant: -1),
            floatingBackIconView.centerYAnchor.constraint(equalTo: floatingBackGlass.contentView.centerYAnchor),
            floatingBackIconView.widthAnchor.constraint(equalToConstant: 18),
            floatingBackIconView.heightAnchor.constraint(equalToConstant: 18),

            topRightGlassContainer.centerYAnchor.constraint(equalTo: floatingBackGlass.centerYAnchor),
            rightTrailing,

            rightStack.topAnchor.constraint(equalTo: topRightGlassContainer.contentView.topAnchor),
            rightStack.bottomAnchor.constraint(equalTo: topRightGlassContainer.contentView.bottomAnchor),
            rightStack.leadingAnchor.constraint(equalTo: topRightGlassContainer.contentView.leadingAnchor),
            rightStack.trailingAnchor.constraint(equalTo: topRightGlassContainer.contentView.trailingAnchor),

            railTop,
            railTrailing,
            railWidth,
            detailVerticalActionStack.topAnchor.constraint(equalTo: detailVerticalActionRail.contentView.topAnchor, constant: 6),
            detailVerticalActionStack.bottomAnchor.constraint(equalTo: detailVerticalActionRail.contentView.bottomAnchor, constant: -6),
            detailVerticalActionStack.leadingAnchor.constraint(equalTo: detailVerticalActionRail.contentView.leadingAnchor, constant: 6),
            detailVerticalActionStack.trailingAnchor.constraint(equalTo: detailVerticalActionRail.contentView.trailingAnchor, constant: -6),
        ])
    }

    private func configureDetailVerticalRailButton(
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
        let symbol = MarcoSymbols.image(symbolName, pointSize: 16.5, weight: .semibold)?.withRenderingMode(.alwaysTemplate)
        button.setImage(symbol, for: .normal)
        if let action {
            button.addTarget(self, action: action, for: .touchUpInside)
        }
        let w = button.widthAnchor.constraint(equalToConstant: 40)
        let h = button.heightAnchor.constraint(equalToConstant: 40)
        detailVerticalRailButtonSizeConstraints.append(contentsOf: [w, h])
        NSLayoutConstraint.activate([w, h])
    }

    @objc private func handleDetailVerticalDownloadTapped() {
        MarcoHaptics.selection()
        handleOpenDownloadPicker()
    }

    @objc private func handleDetailVerticalFavoriteTapped() {
        MarcoHaptics.selection()
        handleToggleFavorite()
    }

    private func setupStatusBanner() {
        statusBannerCard.backgroundColor = MarcoColors.cardSurface
        statusBannerCard.applyContinuousCorners(MarcoRadii.card)
        statusBannerCard.applyHairlineBorder()

        let wrapper = wrapWithMargins(statusBannerCard)
        wrapper.isHidden = true
        statusBannerWrapper = wrapper
        mainStack.addArrangedSubview(wrapper)

        let vStack = UIStackView()
        vStack.translatesAutoresizingMaskIntoConstraints = false
        vStack.axis = .vertical
        vStack.spacing = 10

        let topRow = UIStackView(arrangedSubviews: [statusSpinner, statusLabel])
        topRow.axis = .horizontal
        topRow.spacing = 8
        topRow.alignment = .center

        statusSpinner.hidesWhenStopped = true
        statusLabel.font = MarcoTypography.cardSubtitle
        statusLabel.textColor = MarcoColors.primaryText
        statusLabel.numberOfLines = 0

        statusActionStack.axis = .horizontal
        statusActionStack.spacing = 10
        statusActionStack.alignment = .center
        statusActionStack.isHidden = true

        let searchBtn = UIButton(type: .system)
        searchBtn.setTitle("去搜索页查找", for: .normal)
        searchBtn.titleLabel?.font = MarcoTypography.caption
        searchBtn.backgroundColor = MarcoColors.accentTint
        searchBtn.setTitleColor(.white, for: .normal)
        searchBtn.applyContinuousCorners(10)
        searchBtn.contentEdgeInsets = UIEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
        searchBtn.addTarget(self, action: #selector(handleJumpToSearchForTitle), for: .touchUpInside)

        statusImportSubButton.setTitle("导入订阅", for: .normal)
        statusImportSubButton.titleLabel?.font = MarcoTypography.caption
        statusImportSubButton.backgroundColor = MarcoColors.subtleFill
        statusImportSubButton.setTitleColor(MarcoColors.primaryText, for: .normal)
        statusImportSubButton.applyContinuousCorners(10)
        statusImportSubButton.contentEdgeInsets = UIEdgeInsets(top: 7, left: 12, bottom: 7, right: 12)
        statusImportSubButton.addTarget(self, action: #selector(handleOpenSubscriptionImport), for: .touchUpInside)

        let statusSpacer = UIView()
        statusSpacer.translatesAutoresizingMaskIntoConstraints = false
        statusSpacer.heightAnchor.constraint(equalToConstant: 1).isActive = true
        statusActionStack.addArrangedSubview(searchBtn)
        statusActionStack.addArrangedSubview(statusImportSubButton)
        statusActionStack.addArrangedSubview(statusSpacer)

        vStack.addArrangedSubview(topRow)
        vStack.addArrangedSubview(statusActionStack)
        statusBannerCard.addSubview(vStack)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: statusBannerCard.topAnchor, constant: 12),
            vStack.leadingAnchor.constraint(equalTo: statusBannerCard.leadingAnchor, constant: 14),
            vStack.trailingAnchor.constraint(equalTo: statusBannerCard.trailingAnchor, constant: -14),
            vStack.bottomAnchor.constraint(equalTo: statusBannerCard.bottomAnchor, constant: -12),
        ])
    }

    private func setupNoticeBanner() {
        noticeBannerCard.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.14)
        noticeBannerCard.applyContinuousCorners(14)
        noticeBannerCard.applyHairlineBorder(color: MarcoColors.ratingGold.withAlphaComponent(0.38))

        let row = UIStackView(arrangedSubviews: [noticeLabel, noticeActionButton])
        row.translatesAutoresizingMaskIntoConstraints = false
        row.axis = .horizontal
        row.spacing = 10
        row.alignment = .center

        noticeLabel.font = MarcoTypography.caption
        noticeLabel.textColor = MarcoColors.primaryText
        noticeLabel.numberOfLines = 0

        noticeActionButton.setTitle("管理网盘", for: .normal)
        noticeActionButton.titleLabel?.font = MarcoTypography.caption
        noticeActionButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        noticeActionButton.setContentHuggingPriority(.required, for: .horizontal)
        noticeActionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        noticeActionButton.addTarget(self, action: #selector(handleOpenConfigCenter), for: .touchUpInside)

        noticeBannerCard.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: noticeBannerCard.topAnchor, constant: 10),
            row.leadingAnchor.constraint(equalTo: noticeBannerCard.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: noticeBannerCard.trailingAnchor, constant: -12),
            row.bottomAnchor.constraint(equalTo: noticeBannerCard.bottomAnchor, constant: -10),
        ])
        noticeBannerSlot.backgroundColor = .clear
        pinChild(noticeBannerCard, inside: noticeBannerSlot, storingIn: &noticeSlotPinConstraints)
        let wrapper = wrapWithMargins(noticeBannerSlot)
        wrapper.isHidden = true
        noticeBannerWrapper = wrapper
        mainStack.addArrangedSubview(wrapper)
    }

    private func setupCastSection() {
        castSectionView.translatesAutoresizingMaskIntoConstraints = false
        castSectionView.accessibilityIdentifier = "marco.detail.section.cast"
        mainStack.addArrangedSubview(castSectionView)
    }

    private func setupRouteControlCardSection() {
        routeControlCard.onSelectDepotOption = { [weak self] option in
            self?.selectDepotOption(option)
        }
        routeControlCard.onSelectDepot = { [weak self] depot, sub in
            self?.switchQuickDepot(depot, in: sub)
        }
        routeControlCard.onSelectSource = { [weak self] ref in
            self?.switchToSource(ref)
        }
        routeControlCard.onSelectLine = { [weak self] idx in
            self?.selectLine(at: idx)
        }
        routeControlCard.onOpenMultiDepotManager = { [weak self] in
            self?.handleOpenMultiDepotManager()
        }
        routeControlCard.onOpenDrivePriority = { [weak self] in
            self?.handleOpenDrivePrioritySheet()
        }
        routeControlCard.onExpansionChanged = { [weak self] _ in
            self?.view.setNeedsLayout()
        }

        routeCardSlot.backgroundColor = .clear
        pinChild(routeControlCard, inside: routeCardSlot, storingIn: &routeSlotPinConstraints)
        let wrapper = wrapWithMargins(routeCardSlot)
        wrapper.accessibilityIdentifier = "marco.detail.section.route"
        routeCardWrapper = wrapper
        mainStack.addArrangedSubview(wrapper)
        mainStack.setCustomSpacing(10, after: wrapper)

        sourceResourceTitleBar.accessibilityIdentifier = "marco.detail.source_resource_title_bar"
        sourceResourceTitleSlot.backgroundColor = .clear
        pinChild(sourceResourceTitleBar, inside: sourceResourceTitleSlot, storingIn: &sourceTitleSlotPinConstraints)
        let titleBarWrapper = wrapWithMargins(sourceResourceTitleSlot)
        sourceResourceTitleBarWrapper = titleBarWrapper
        mainStack.addArrangedSubview(titleBarWrapper)

        padControlDeckRow.translatesAutoresizingMaskIntoConstraints = false
        padControlDeckRow.axis = .horizontal
        padControlDeckRow.alignment = .top
        padControlDeckRow.distribution = .fill
        padControlDeckRow.spacing = 14

        padControlDeckRightStack.translatesAutoresizingMaskIntoConstraints = false
        padControlDeckRightStack.axis = .vertical
        padControlDeckRightStack.alignment = .fill
        padControlDeckRightStack.spacing = 10

        let deckWrapper = wrapWithMargins(padControlDeckRow)
        deckWrapper.accessibilityIdentifier = "marco.detail.section.pad_control_deck"
        deckWrapper.isHidden = true
        padControlDeckWrapper = deckWrapper
        mainStack.addArrangedSubview(deckWrapper)
        mainStack.setCustomSpacing(12, after: deckWrapper)
    }

    private func setupEpisodesSection() {
        episodesSection.translatesAutoresizingMaskIntoConstraints = false
        episodesSection.accessibilityIdentifier = "marco.detail.section.episodes"
        mainStack.addArrangedSubview(episodesSection)

        episodesHeaderLabel.font = MarcoTypography.sectionHeader
        episodesHeaderLabel.textColor = MarcoColors.primaryText
        episodesHeaderLabel.text = "选集"

        episodesCountLabel.font = MarcoTypography.caption
        episodesCountLabel.textColor = MarcoColors.tertiaryText

        sortOrderButton.titleLabel?.font = MarcoTypography.caption
        sortOrderButton.setTitleColor(MarcoColors.primaryText, for: .normal)
        sortOrderButton.backgroundColor = MarcoColors.subtleFill
        sortOrderButton.clipsToBounds = true
        sortOrderButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 11, bottom: 5, right: 11)
        sortOrderButton.addTarget(self, action: #selector(handleToggleEpisodeSort), for: .touchUpInside)

        scrapeTriggerButton.setTitle("手动刮削", for: .normal)
        scrapeTriggerButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        scrapeTriggerButton.setImage(
            MarcoSymbols.image("sparkles", pointSize: 11, weight: .semibold)?.withRenderingMode(.alwaysTemplate),
            for: .normal
        )
        scrapeTriggerButton.titleLabel?.font = MarcoTypography.caption
        scrapeTriggerButton.tintColor = MarcoColors.accentTint
        scrapeTriggerButton.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.12)
        scrapeTriggerButton.clipsToBounds = true
        scrapeTriggerButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        scrapeTriggerButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
        scrapeTriggerButton.titleEdgeInsets = UIEdgeInsets(top: 0, left: 2, bottom: 0, right: -2)
        scrapeTriggerButton.addTarget(self, action: #selector(handleOpenScrapeSheet), for: .touchUpInside)

        let titleGroup = UIStackView(arrangedSubviews: [episodesHeaderLabel, episodesCountLabel])
        titleGroup.axis = .horizontal
        titleGroup.spacing = 6
        titleGroup.alignment = .firstBaseline

        let controlsSpacer = UIView()
        controlsSpacer.translatesAutoresizingMaskIntoConstraints = false
        controlsSpacer.heightAnchor.constraint(equalToConstant: 1).isActive = true

        let controlsRow = UIStackView(arrangedSubviews: [titleGroup, controlsSpacer, scrapeTriggerButton, sortOrderButton])
        controlsRow.axis = .horizontal
        controlsRow.spacing = 8
        controlsRow.alignment = .center

        // Multi-season pills row
        seasonSection.translatesAutoresizingMaskIntoConstraints = false
        seasonSection.isHidden = true

        seasonScroll.translatesAutoresizingMaskIntoConstraints = false
        seasonScroll.showsHorizontalScrollIndicator = false
        seasonSection.addSubview(seasonScroll)

        seasonStack.translatesAutoresizingMaskIntoConstraints = false
        seasonStack.axis = .horizontal
        seasonStack.spacing = 8
        seasonStack.alignment = .center
        seasonScroll.addSubview(seasonStack)

        let seasonLeading = seasonStack.leadingAnchor.constraint(equalTo: seasonScroll.leadingAnchor, constant: currentHorizontalMargin)
        let seasonTrailing = seasonStack.trailingAnchor.constraint(equalTo: seasonScroll.trailingAnchor, constant: -currentHorizontalMargin)
        marginLeadingConstraints.append(seasonLeading)
        marginTrailingConstraints.append(seasonTrailing)

        NSLayoutConstraint.activate([
            seasonScroll.topAnchor.constraint(equalTo: seasonSection.topAnchor),
            seasonScroll.leadingAnchor.constraint(equalTo: seasonSection.leadingAnchor),
            seasonScroll.trailingAnchor.constraint(equalTo: seasonSection.trailingAnchor),
            seasonScroll.heightAnchor.constraint(equalToConstant: 34),
            seasonScroll.bottomAnchor.constraint(equalTo: seasonSection.bottomAnchor),

            seasonStack.topAnchor.constraint(equalTo: seasonScroll.topAnchor),
            seasonStack.bottomAnchor.constraint(equalTo: seasonScroll.bottomAnchor),
            seasonLeading,
            seasonTrailing,
            seasonStack.heightAnchor.constraint(equalTo: seasonScroll.heightAnchor),
        ])

        // Fast first-paint placeholder card shown during < 2.0s stream expansion
        expandingEpisodesPlaceholderCard.backgroundColor = MarcoColors.cardSurface
        expandingEpisodesPlaceholderCard.applyContinuousCorners(14)
        expandingEpisodesPlaceholderCard.applyHairlineBorder()

        expandingEpisodesSpinner.hidesWhenStopped = true
        expandingEpisodesLabel.font = MarcoTypography.cardSubtitle
        expandingEpisodesLabel.textColor = MarcoColors.secondaryText
        expandingEpisodesLabel.text = "正在展开剧集…"

        let placeholderRow = UIStackView(arrangedSubviews: [expandingEpisodesSpinner, expandingEpisodesLabel])
        placeholderRow.translatesAutoresizingMaskIntoConstraints = false
        placeholderRow.axis = .horizontal
        placeholderRow.alignment = .center
        placeholderRow.spacing = 8
        expandingEpisodesPlaceholderCard.addSubview(placeholderRow)
        NSLayoutConstraint.activate([
            placeholderRow.topAnchor.constraint(equalTo: expandingEpisodesPlaceholderCard.topAnchor, constant: 12),
            placeholderRow.bottomAnchor.constraint(equalTo: expandingEpisodesPlaceholderCard.bottomAnchor, constant: -12),
            placeholderRow.leadingAnchor.constraint(equalTo: expandingEpisodesPlaceholderCard.leadingAnchor, constant: 14),
            placeholderRow.trailingAnchor.constraint(equalTo: expandingEpisodesPlaceholderCard.trailingAnchor, constant: -14),
        ])
        let phWrapper = wrapWithMargins(expandingEpisodesPlaceholderCard)
        phWrapper.isHidden = true
        expandingPlaceholderWrapper = phWrapper

        // Pagination strip
        paginationScroll.translatesAutoresizingMaskIntoConstraints = false
        paginationScroll.showsHorizontalScrollIndicator = false
        paginationScroll.isHidden = true

        paginationStack.translatesAutoresizingMaskIntoConstraints = false
        paginationStack.axis = .horizontal
        paginationStack.spacing = 8
        paginationStack.alignment = .center
        paginationScroll.addSubview(paginationStack)

        // Row 1: Compact Horizontal Episode Index Pills
        let pillsFlow = UICollectionViewFlowLayout()
        pillsFlow.scrollDirection = .horizontal
        pillsFlow.minimumInteritemSpacing = 8
        pillsFlow.minimumLineSpacing = 8
        pillsFlow.sectionInset = UIEdgeInsets(top: 0, left: currentHorizontalMargin, bottom: 0, right: currentHorizontalMargin)
        pillsFlowLayout = pillsFlow

        pillsCollectionView = UICollectionView(frame: .zero, collectionViewLayout: pillsFlow)
        pillsCollectionView.translatesAutoresizingMaskIntoConstraints = false
        pillsCollectionView.backgroundColor = .clear
        pillsCollectionView.contentInsetAdjustmentBehavior = .never
        pillsCollectionView.showsHorizontalScrollIndicator = false
        pillsCollectionView.dataSource = self
        pillsCollectionView.delegate = self
        pillsCollectionView.register(EpisodeIndexPillCell.self, forCellWithReuseIdentifier: EpisodeIndexPillCell.reuseIdentifier)

        // Row 2: Rich 16:9 Horizontal Episode Still Cards (or 2-Column Grid in Duo Book)
        let stillsFlow = UICollectionViewFlowLayout()
        stillsFlow.scrollDirection = .horizontal
        stillsFlow.itemSize = CGSize(width: 220, height: 212)
        stillsFlow.minimumLineSpacing = 12
        stillsFlow.sectionInset = UIEdgeInsets(top: 0, left: currentHorizontalMargin, bottom: 0, right: currentHorizontalMargin)
        stillsFlowLayout = stillsFlow

        stillsCollectionView = UICollectionView(frame: .zero, collectionViewLayout: stillsFlow)
        stillsCollectionView.translatesAutoresizingMaskIntoConstraints = false
        stillsCollectionView.backgroundColor = .clear
        stillsCollectionView.contentInsetAdjustmentBehavior = .never
        stillsCollectionView.showsHorizontalScrollIndicator = false
        stillsCollectionView.dataSource = self
        stillsCollectionView.delegate = self
        stillsCollectionView.register(EpisodeStillCardCell.self, forCellWithReuseIdentifier: EpisodeStillCardCell.reuseIdentifier)

        let stack = UIStackView(arrangedSubviews: [
            wrapWithMargins(controlsRow),
            seasonSection,
            phWrapper,
            paginationScroll,
            pillsCollectionView,
            stillsCollectionView,
        ])
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 10
        episodesSection.addSubview(stack)

        let paginationLeading = paginationStack.leadingAnchor.constraint(equalTo: paginationScroll.leadingAnchor, constant: currentHorizontalMargin)
        let paginationTrailing = paginationStack.trailingAnchor.constraint(equalTo: paginationScroll.trailingAnchor, constant: -currentHorizontalMargin)
        marginLeadingConstraints.append(paginationLeading)
        marginTrailingConstraints.append(paginationTrailing)

        let stillsH = stillsCollectionView.heightAnchor.constraint(equalToConstant: 216)
        stillsHeightConstraint = stillsH

        NSLayoutConstraint.activate([
            paginationScroll.heightAnchor.constraint(equalToConstant: 30),
            paginationStack.topAnchor.constraint(equalTo: paginationScroll.topAnchor),
            paginationStack.bottomAnchor.constraint(equalTo: paginationScroll.bottomAnchor),
            paginationLeading,
            paginationTrailing,
            paginationStack.heightAnchor.constraint(equalTo: paginationScroll.heightAnchor),

            pillsCollectionView.heightAnchor.constraint(equalToConstant: 38),
            stillsH,

            stack.topAnchor.constraint(equalTo: episodesSection.topAnchor),
            stack.leadingAnchor.constraint(equalTo: episodesSection.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: episodesSection.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: episodesSection.bottomAnchor),
        ])
    }

    private func wrapWithMargins(_ child: UIView) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear
        child.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child)
        let safeLeading = child.leadingAnchor.constraint(
            equalTo: container.safeAreaLayoutGuide.leadingAnchor,
            constant: currentHorizontalMargin
        )
        let safeTrailing = child.trailingAnchor.constraint(
            equalTo: container.safeAreaLayoutGuide.trailingAnchor,
            constant: -currentHorizontalMargin
        )
        let physLeading = child.leadingAnchor.constraint(
            equalTo: container.leadingAnchor,
            constant: currentHorizontalMargin
        )
        let physTrailing = child.trailingAnchor.constraint(
            equalTo: container.trailingAnchor,
            constant: -currentHorizontalMargin
        )
        wrapperSafeLeadingConstraints.append(safeLeading)
        wrapperSafeTrailingConstraints.append(safeTrailing)
        marginPhysicalLeadingConstraints.append(physLeading)
        marginPhysicalTrailingConstraints.append(physTrailing)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: container.topAnchor),
            child.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            safeLeading,
            safeTrailing,
        ])
        return container
    }

    // MARK: - < 2.0s Fast First-Paint Hydration Pipeline (Stage 1 — Zero Video Playback Overhead)

    private var isLiveRoomDetail: Bool {
        if activeSite.isLiveRoomSource { return true }
        let displayVideo = effectiveVideoForDisplay
        if displayVideo.remarks.contains("直播") { return true }
        let lines = video.lines
        guard !lines.isEmpty else { return false }
        if lines.allSatisfy({ $0.name.contains("直播") }) { return true }
        return lines.allSatisfy { line in
            line.episodes.count <= 4 && (
                line.name.contains("直播")
                    || (!line.episodes.isEmpty && line.episodes.allSatisfy { ep in
                        let lowerUrl = ep.url.lowercased()
                        return ep.name.contains("直播")
                            || lowerUrl.contains(".flv")
                            || lowerUrl.hasPrefix("rtmp://")
                    })
            )
        }
    }

    private static func isGuidePlaceholderSite(_ site: CmsSite) -> Bool {
        site.isGuideOrDirectorySite
            || CuratedDiscoveryService.isCuratedSite(site)
            || site.key == "curated"
    }

    private static func isCuratedOrDoubanPlaceholder(_ site: CmsSite, video: CmsVideo) -> Bool {
        CuratedDiscoveryService.isCuratedSite(site)
            || site.key == "curated"
            || CspBridge.isGuideOrDirectorySite(site)
            || site.isDoubanSearchUtilitySite
            || CspBridge.isDoubanSite(site)
            || (video.lines.isEmpty && CmsClient.isGenericPlaceholderVodId(video.id))
    }

    private func isCuratedOrDoubanPlaceholder(_ site: CmsSite, video: CmsVideo) -> Bool {
        Self.isCuratedOrDoubanPlaceholder(site, video: video)
    }

    private func removeGuidePlaceholderSources() {
        aggregatedSources.removeAll { Self.isGuidePlaceholderSite($0.site) }
        for key in Array(depotSourcePools.keys) {
            guard var pool = depotSourcePools[key] else { continue }
            pool.removeAll { Self.isGuidePlaceholderSite($0.site) }
            if pool.isEmpty {
                depotSourcePools.removeValue(forKey: key)
            } else {
                depotSourcePools[key] = pool
            }
        }
    }

    private func startFirstPaintWatchdog() {
        firstPaintWatchdogTask?.cancel()
        firstPaintWatchdogTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self, !self.hasReceivedFirstPlayableDetail, self.video.lines.isEmpty else { return }
                self.isExpandingPlaceholder = true
                self.refreshRouteControlCard()
                self.renderEpisodesSection()
            }
        }
    }

    private func startHydrationPipeline() {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            if let rich = SimulatorDemoFixtures.videos.first(where: { $0.id == video.id }) {
                video = rich
            }
            if aggregatedSources.count <= 1 {
                let id = WorkAggregationService.extractIdentity(from: video)
                aggregatedSources = [
                    WorkSourceRef(site: SimulatorDemoFixtures.demoSite, video: video, identity: id, qualityScore: 95),
                    WorkSourceRef(site: SimulatorDemoFixtures.demoSiteAlt, video: video, identity: id, qualityScore: 88),
                ]
                activeSourceId = aggregatedSources[0].id
            }
            hasReceivedFirstPlayableDetail = true
            isExpandingPlaceholder = false
            applyLineSortingAndScrape()
            populateDemoEpisodeMetadata()
            renderAllSections()
            return
        }
        #endif

        if isCuratedOrDoubanPlaceholder(activeSite, video: video) {
            resolveCuratedOrDoubanAcrossSites()
            return
        }

        fetchDetailForCurrentSite()
        if aggregatedSources.count <= 1 && !isLiveRoomDetail {
            discoverAdditionalCrossSiteSourcesInBackground()
        }
    }

    private func resolveCuratedOrDoubanAcrossSites() {
        isResolvingCurated = true
        curatedResolutionFailed = false
        hasReceivedFirstPlayableDetail = false
        isExpandingPlaceholder = true
        updateStatusBanner()
        refreshRouteControlCard()
        renderEpisodesSection()
        startFirstPaintWatchdog()

        let targetVideo = video
        let sitesPool = store.visibleAvailableSites().filter {
            $0.isEffectivelyPrivate == store.isPrivacySpaceUnlocked
        }
        let cmsClient = store.cmsClient
        let storage = store.storage

        detailTask?.cancel()
        detailTask = Task { [weak self] in
            let winner = await cmsClient.streamPlayableDetailAcrossSites(
                video: targetVideo,
                sites: sitesPool,
                storage: storage,
                onFirstMatchedCard: { [weak self] matchedSite, matchedCard in
                    Task { @MainActor [weak self] in
                        guard let self = self, !self.hasReceivedFirstPlayableDetail else { return }
                        self.handleFirstMatchedCard(site: matchedSite, card: matchedCard)
                    }
                },
                onFirstPlayable: { [weak self] hitSite, hitDetail in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        self.firstPaintWatchdogTask?.cancel()
                        self.hasReceivedFirstPlayableDetail = true
                        self.isResolvingCurated = false
                        self.curatedResolutionFailed = false
                        self.isExpandingPlaceholder = false
                        self.isLoadingSelectedSourceLines = false
                        self.activeSite = hitSite
                        self.video = hitDetail
                        let identity = WorkAggregationService.extractIdentity(from: hitDetail)
                        let ref = WorkSourceRef(site: hitSite, video: hitDetail, identity: identity, qualityScore: 92)
                        self.activeSourceId = ref.id
                        self.sourceDetailCache[ref.id] = hitDetail
                        if let resolvedOpt = self.store.activeDepotOption(for: hitSite) {
                            self.selectedDepotOptionId = resolvedOpt.id
                        }
                        self.removeGuidePlaceholderSources()
                        self.recordSourceIntoDepotPools(ref, insertAtFront: true)
                        self.loadScrapeOverrides()
                        self.applyLineSortingAndScrape()
                        self.renderAllSections()
                        self.prewarmFocusedEpisode()
                        if !self.isLiveRoomDetail {
                            self.triggerAsyncEpisodeMetadataEnrichment()
                        }
                    }
                },
                onAdditionalSource: { [weak self] extraRef in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        guard !Self.isGuidePlaceholderSite(extraRef.site),
                              extraRef.site.isEffectivelyPrivate == self.store.isPrivacySpaceUnlocked
                        else { return }
                        if self.recordSourceIntoDepotPools(extraRef, insertAtFront: false) {
                            self.refreshRouteControlCard()
                        }
                    }
                }
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.firstPaintWatchdogTask?.cancel()
                self.isResolvingCurated = false
                if winner == nil && self.video.lines.isEmpty {
                    self.isExpandingPlaceholder = false
                    self.isLoadingSelectedSourceLines = false
                    self.curatedResolutionFailed = true
                    self.updateStatusBanner()
                    self.refreshRouteControlCard()
                    self.renderEpisodesSection()
                }
            }
        }
    }

    private func handleFirstMatchedCard(site matchedSite: CmsSite, card matchedCard: CmsVideo) {
        let identity = WorkAggregationService.extractIdentity(from: matchedCard)
        let ref = WorkSourceRef(site: matchedSite, video: matchedCard, identity: identity, qualityScore: 90)
        if isCuratedOrDoubanPlaceholder(activeSite, video: video) {
            activeSite = matchedSite
            activeSourceId = ref.id
            if let resolvedOpt = store.activeDepotOption(for: matchedSite) {
                selectedDepotOptionId = resolvedOpt.id
            }
        }
        removeGuidePlaceholderSources()
        _ = recordSourceIntoDepotPools(ref, insertAtFront: true)

        // Hydrate any richer metadata from matchedCard without discarding curated poster/synopsis
        var updatedPoster = false
        if video.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.poster.isEmpty {
            video.poster = matchedCard.poster
            updatedPoster = true
        }
        if video.backdropUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.backdropUrl.isEmpty {
            video.backdropUrl = matchedCard.backdropUrl
            updatedPoster = true
        }
        if video.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.title.isEmpty {
            video.title = matchedCard.title
        }
        if video.remarks.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.remarks.isEmpty {
            video.remarks = matchedCard.remarks
        }
        if video.year.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.year.isEmpty {
            video.year = matchedCard.year
        }
        if video.area.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.area.isEmpty {
            video.area = matchedCard.area
        }
        if video.tag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.tag.isEmpty {
            video.tag = matchedCard.tag
        }
        if video.actor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.actor.isEmpty {
            video.actor = matchedCard.actor
        }
        if video.director.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.director.isEmpty {
            video.director = matchedCard.director
        }
        if video.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !matchedCard.description.isEmpty {
            video.description = matchedCard.description
        }

        isExpandingPlaceholder = video.lines.isEmpty
        if updatedPoster {
            renderHeroPosterArtwork()
        }
        renderHeroContent()
        renderCastSection()
        refreshRouteControlCard()
        renderEpisodesSection()
    }

    private func fetchDetailForCurrentSite() {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode && !video.lines.isEmpty {
            firstPaintWatchdogTask?.cancel()
            hasReceivedFirstPlayableDetail = true
            isExpandingPlaceholder = false
            isLoadingSelectedSourceLines = false
            loadingSourceName = nil
            sourceDetailCache[activeSourceId] = video
            applyLineSortingAndScrape()
            renderAllSections()
            return
        }
        #endif
        if let cached = sourceDetailCache[activeSourceId], !cached.lines.isEmpty {
            firstPaintWatchdogTask?.cancel()
            hasReceivedFirstPlayableDetail = true
            isExpandingPlaceholder = false
            isLoadingSelectedSourceLines = false
            loadingSourceName = nil
            video = cached
            applyLineSortingAndScrape()
            renderAllSections()
            prewarmFocusedEpisode()
            if isLiveRoomDetail {
                aggregationTask?.cancel()
                isDiscoveringSources = false
                refreshRouteControlCard()
            } else {
                triggerAsyncEpisodeMetadataEnrichment()
            }
            return
        }

        hasReceivedFirstPlayableDetail = !video.lines.isEmpty
        if video.lines.isEmpty {
            startFirstPaintWatchdog()
        }

        let targetSite = activeSite
        let targetVideo = video
        let targetSourceId = activeSourceId
        let cmsClient = store.cmsClient
        let storage = store.storage

        detailFetchGeneration += 1
        let fetchGen = detailFetchGeneration

        detailTask?.cancel()
        detailTask = Task { [weak self] in
            var stage1Video: CmsVideo?
            do {
                stage1Video = try await cmsClient.fetchDetailFastTwoStage(
                    site: targetSite,
                    video: targetVideo,
                    storage: storage,
                    primaryLimit: 1,
                    stage1TimeoutSeconds: 1.1,
                    onRemainingExpanded: { [weak self] mergedStage2 in
                        Task { @MainActor [weak self] in
                            guard let self = self,
                                  self.activeSourceId == targetSourceId,
                                  self.detailFetchGeneration == fetchGen
                            else { return }
                            self.applyStage2MergedDetail(mergedStage2, forSourceId: targetSourceId)
                        }
                    }
                )
            } catch {
                stage1Video = nil
            }

            if stage1Video == nil || stage1Video?.lines.isEmpty == true {
                if let recovered = try? await cmsClient.fetchDetailWithSameSiteRecovery(
                    site: targetSite,
                    video: targetVideo,
                    storage: storage
                ) {
                    stage1Video = recovered
                }
            }

            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self,
                      self.activeSourceId == targetSourceId,
                      self.detailFetchGeneration == fetchGen
                else { return }
                self.firstPaintWatchdogTask?.cancel()
                self.isLoadingSelectedSourceLines = false
                self.loadingSourceName = nil
                guard let hydrated = stage1Video else {
                    self.isExpandingPlaceholder = false
                    self.refreshRouteControlCard()
                    self.renderEpisodesSection()
                    self.trySilentFallbackToNextCandidateSourceIfNeeded()
                    return
                }
                let hasPlayableEpisodes = hydrated.lines.contains(where: { !$0.episodes.isEmpty })
                self.hasReceivedFirstPlayableDetail = hasPlayableEpisodes
                self.isExpandingPlaceholder = false
                self.video = hydrated
                self.sourceDetailCache[targetSourceId] = hydrated
                if !self.hasUserExplicitlySelectedLine {
                    self.selectedLineIndex = 0
                }
                self.applyLineSortingAndScrape()
                self.renderAllSections()
                if !hasPlayableEpisodes {
                    self.trySilentFallbackToNextCandidateSourceIfNeeded()
                    return
                }
                self.prewarmFocusedEpisode()
                if self.isLiveRoomDetail {
                    self.aggregationTask?.cancel()
                    self.isDiscoveringSources = false
                    self.refreshRouteControlCard()
                } else {
                    self.triggerAsyncEpisodeMetadataEnrichment()
                }
            }
        }
    }

    private func applyStage2MergedDetail(_ merged: CmsVideo, forSourceId sourceId: String) {
        let prevSnap = userSelectedLineSnapshot
            ?? SelectedLineSnapshot.capture(from: video.lines, index: selectedLineIndex)
        video = merged
        sourceDetailCache[sourceId] = merged
        let hasPlayableEpisodes = merged.lines.contains(where: { !$0.episodes.isEmpty })
        hasReceivedFirstPlayableDetail = hasPlayableEpisodes
        isExpandingPlaceholder = false
        isLoadingSelectedSourceLines = false
        loadingSourceName = nil

        let prefs = store.storage.preferences()
        let loggedIn = Set(store.storage.loggedInNetdiskDrives().map { $0.lowercased() })
        video.lines = CmsClient.sortLinesByNetdiskPreference(
            video.lines,
            driveOrder: prefs.netdiskDriveOrder,
            loggedInDrives: loggedIn,
            prioritizeLoggedIn: prefs.prioritizeLoggedInDrives,
            preferredQuality: prefs.netdiskQuality
        )

        let hist = matchingWatchHistory()
        selectedLineIndex = PlaybackLineSelectionResolver.resolveLineIndex(
            in: video.lines,
            currentIndex: selectedLineIndex,
            userExplicitlySelected: hasUserExplicitlySelectedLine,
            explicitSnapshot: userSelectedLineSnapshot ?? prevSnap,
            preferredInitialSnapshot: prevSnap,
            historyLineId: hist?.lineId,
            historyLineName: hist?.line,
            preferredLineKeyword: prefs.preferredLine,
            loggedInDrives: loggedIn
        )
        if hasUserExplicitlySelectedLine {
            userSelectedLineSnapshot = SelectedLineSnapshot.capture(from: video.lines, index: selectedLineIndex)
        }

        rebuildEpisodeOrderingForCurrentLine()
        refreshRouteControlCard()
        updateNoticeBanner()
        rebuildMultiSeasonBar()
        renderEpisodesSection()
        renderHeroContent()
        if !hasPlayableEpisodes {
            trySilentFallbackToNextCandidateSourceIfNeeded()
        } else {
            prewarmFocusedEpisode()
        }
    }

    private func discoverAdditionalCrossSiteSourcesInBackground() {
        guard !isLiveRoomDetail else {
            aggregationTask?.cancel()
            isDiscoveringSources = false
            refreshRouteControlCard()
            return
        }
        let query = CspBridge.searchTitleForVideo(video)
        guard !query.isEmpty else { return }
        let targetIdentity = WorkAggregationService.extractIdentity(from: video)
        let baseVideo = video
        let currentSiteKey = activeSite.key
        let existingKeys = Set(aggregatedSources.map(\.siteIdentityKey))

        let scopedPool: [CmsSite]
        let activeOption = resolvedSelectedDepotOption()
        if let opt = activeOption {
            let depotSites = store.sitesInDepotOption(opt)
            scopedPool = depotSites.isEmpty ? store.visibleAvailableSites() : depotSites
        } else {
            scopedPool = store.visibleAvailableSites()
        }

        let candidateSites = scopedPool.filter { site in
            site.supported
                && site.searchable
                && !site.isBannerNoticeSite
                && !site.isPickerHiddenUtilitySite
                && !site.isDoubanSearchUtilitySite
                && !CspBridge.isGuideOrDirectorySite(site)
                && !CuratedDiscoveryService.isCuratedSite(site)
                && site.isEffectivelyPrivate == store.isPrivacySpaceUnlocked
                && site.key != currentSiteKey
                && !existingKeys.contains("\(site.subscriptionId):\(site.key)")
        }
        guard !candidateSites.isEmpty else { return }

        isDiscoveringSources = true
        refreshRouteControlCard()

        let cappedSites = Array(candidateSites.prefix(12))
        let targetDepotId = activeOption?.id
        let cmsClient = store.cmsClient
        let storage = store.storage

        aggregationTask?.cancel()
        aggregationTask = Task { [weak self] in
            await withTaskGroup(of: (sameWork: [WorkSourceRef], seasons: [DetailSiblingSeasonItem]).self) { group in
                var nextIdx = 0
                let maxConcurrent = 6

                func enqueue() {
                    guard nextIdx < cappedSites.count else { return }
                    let site = cappedSites[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        guard let hits = await Self.searchSiteWithTimeout(
                            site: site,
                            keyword: query,
                            timeoutSeconds: 4.0,
                            cmsClient: cmsClient,
                            storage: storage
                        ) else {
                            return ([], [])
                        }
                        var refs: [WorkSourceRef] = []
                        var seasons: [DetailSiblingSeasonItem] = []
                        for hit in hits {
                            let candId = WorkAggregationService.extractIdentity(from: hit)
                            if WorkAggregationService.isSameWorkIdentity(targetIdentity, candId) {
                                refs.append(WorkSourceRef(site: site, video: hit, identity: candId))
                            } else if let seasonMatch = WorkAggregationService.isSameFranchiseSeasonCandidate(base: baseVideo, candidate: hit),
                                      let sNum = seasonMatch.seasonNumber
                            {
                                seasons.append(DetailSiblingSeasonItem(seasonNumber: sNum, label: seasonMatch.label, site: site, video: hit))
                            }
                        }
                        return (refs, seasons)
                    }
                }

                for _ in 0..<min(maxConcurrent, cappedSites.count) { enqueue() }

                for await batch in group {
                    if Task.isCancelled { break }
                    if !batch.sameWork.isEmpty || !batch.seasons.isEmpty {
                        await MainActor.run { [weak self] in
                            guard let self = self else { return }
                            var changedSources = false
                            let wasGuideSite = Self.isGuidePlaceholderSite(self.activeSite)
                            var firstPlayableRef: WorkSourceRef?
                            for ref in batch.sameWork {
                                guard !Self.isGuidePlaceholderSite(ref.site),
                                      ref.site.isEffectivelyPrivate == self.store.isPrivacySpaceUnlocked
                                else { continue }
                                if firstPlayableRef == nil {
                                    firstPlayableRef = ref
                                }
                                if self.recordSourceIntoDepotPools(ref, preferredDepotOptionId: targetDepotId, insertAtFront: false) {
                                    changedSources = true
                                }
                            }
                            if let firstPlayable = firstPlayableRef {
                                if wasGuideSite {
                                    self.removeGuidePlaceholderSources()
                                    self.activeSite = firstPlayable.site
                                    self.activeSourceId = firstPlayable.id
                                    changedSources = true
                                } else if self.aggregatedSources.contains(where: { Self.isGuidePlaceholderSite($0.site) }) {
                                    self.removeGuidePlaceholderSources()
                                    changedSources = true
                                }
                            }
                            var changedSeasons = false
                            for s in batch.seasons where !self.siblingSeasons.contains(where: { $0.seasonNumber == s.seasonNumber }) {
                                self.siblingSeasons.append(s)
                                changedSeasons = true
                            }
                            if changedSources {
                                self.refreshRouteControlCard()
                                self.trySilentFallbackToNextCandidateSourceIfNeeded()
                            }
                            if changedSeasons {
                                self.siblingSeasons.sort { $0.seasonNumber < $1.seasonNumber }
                                self.rebuildMultiSeasonBar()
                            }
                        }
                    }
                    enqueue()
                }
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if let targetDepotId = targetDepotId, !targetDepotId.isEmpty {
                    self.searchedDepotOptionIds.insert(targetDepotId)
                }
                self.isDiscoveringSources = false
                self.refreshRouteControlCard()
                self.trySilentFallbackToNextCandidateSourceIfNeeded()
            }
        }
    }

    private func triggerAsyncEpisodeMetadataEnrichment() {
        guard !isLiveRoomDetail else {
            metadataScrapeTask?.cancel()
            return
        }
        let isPriv = activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        guard !isPriv else { return }
        guard let line = currentActiveLine, !line.episodes.isEmpty else { return }

        let displayVideo = effectiveVideoForDisplay
        let lookupTitle = effectiveDisplayTitle
        let lookupYear = activeSeriesOverride?.matchedYear.isEmpty == false ? activeSeriesOverride!.matchedYear : displayVideo.year
        let lookupArea = displayVideo.area
        let lookupTag = displayVideo.tag
        let wantMotionComic = SeriesScraperService.isMotionComic(
            video: displayVideo,
            override: activeSeriesOverride
        )
        let seasonNum = selectedInLineSeasonNumber ?? 1
        let epCount = min(line.episodes.count, 30)
        let tmdbApiKey = store.storage.tmdbApiKey()

        metadataScrapeTask?.cancel()
        metadataScrapeTask = Task { [weak self] in
            async let metaTask = EpisodeScraperService.fetchEpisodeMetadata(
                title: lookupTitle,
                season: seasonNum,
                year: lookupYear,
                tmdbApiKey: tmdbApiKey,
                area: lookupArea,
                tag: lookupTag,
                wantMotionComic: wantMotionComic
            )
            async let stillsTask = EpisodeScraperService.fetchEpisodeStills(
                title: lookupTitle,
                count: epCount,
                year: lookupYear,
                tmdbApiKey: tmdbApiKey,
                season: seasonNum,
                area: lookupArea,
                tag: lookupTag,
                wantMotionComic: wantMotionComic
            )
            let (richList, stills) = await (metaTask, stillsTask)
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                var map = self.episodeMetaByNumber
                for item in richList {
                    if let existing = map[item.episodeNumber] {
                        map[item.episodeNumber] = EpisodeRichMetadata(
                            seasonNumber: item.seasonNumber,
                            episodeNumber: item.episodeNumber,
                            title: item.title.isEmpty ? existing.title : item.title,
                            overview: item.overview.isEmpty ? existing.overview : item.overview,
                            stillUrl: item.stillUrl.isEmpty ? existing.stillUrl : item.stillUrl,
                            airDate: item.airDate.isEmpty ? existing.airDate : item.airDate,
                            runtimeMinutes: item.runtimeMinutes ?? existing.runtimeMinutes,
                            voteAverage: item.voteAverage ?? existing.voteAverage
                        )
                    } else {
                        map[item.episodeNumber] = item
                    }
                }
                self.episodeMetaByNumber = map
                if !stills.isEmpty {
                    self.fallbackStillUrls = stills
                }
                self.stillsCollectionView.reloadData()
            }
        }
    }

    private func prewarmFocusedEpisode() {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode { return }
        #endif
        guard !isLiveRoomDetail,
              let line = currentActiveLine,
              let ep = focusedEpisode(),
              !ep.name.contains("正在展开"),
              !ep.url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return }
        if PlaybackStreamPrewarmer.isNetdiskTransferStream(url: ep.url, lineName: line.name) {
            return
        }

        PlaybackStreamPrewarmer.shared.prewarm(
            site: activeSite,
            line: line,
            episode: ep,
            cmsClient: store.cmsClient,
            parses: store.config.parses,
            storage: store.storage,
            headerProxy: store.headerProxy,
            rangeProxy: store.rangeProxy
        )
    }

    #if DEBUG || targetEnvironment(simulator)
    private func populateDemoEpisodeMetadata() {
        guard let line = currentActiveLine else { return }
        let list = SimulatorDemoFixtures.episodeMetadata(for: video, count: line.episodes.count)
        var map: [Int: EpisodeRichMetadata] = [:]
        for item in list { map[item.episodeNumber] = item }
        episodeMetaByNumber = map
    }
    #endif

    // MARK: - Line Sorting, Overrides & Episode Ordering

    private func loadScrapeOverrides() {
        activeSeriesOverride = SeriesScrapeSheetViewController.loadSeriesOverride(
            storage: store.storage,
            site: activeSite,
            video: video
        )
        activeEpisodeOverride = SeriesScrapeSheetViewController.loadEpisodeOverride(
            storage: store.storage,
            site: activeSite,
            video: video
        )
    }

    private func applyLineSortingAndScrape() {
        let prefs = store.storage.preferences()
        let loggedIn = Set(store.storage.loggedInNetdiskDrives().map { $0.lowercased() })
        video.lines = CmsClient.sortLinesByNetdiskPreference(
            video.lines,
            driveOrder: prefs.netdiskDriveOrder,
            loggedInDrives: loggedIn,
            prioritizeLoggedIn: prefs.prioritizeLoggedInDrives,
            preferredQuality: prefs.netdiskQuality
        )
        selectPreferredLineIndex()
        rebuildEpisodeOrderingForCurrentLine()
    }

    private func bestPlayableLineIndex(in lines: [CmsLine], loggedInDrives: Set<String>) -> Int {
        guard !lines.isEmpty else { return 0 }
        let nonEmptyIndices = lines.indices.filter { !lines[$0].episodes.isEmpty }
        let candidates = nonEmptyIndices.isEmpty ? Array(lines.indices) : nonEmptyIndices
        var bestIndex = candidates[0]
        var bestTier = CmsClient.netdiskLinePlayabilityTier(lines[bestIndex], loggedInDrives: loggedInDrives)
        for idx in candidates.dropFirst() {
            let tier = CmsClient.netdiskLinePlayabilityTier(lines[idx], loggedInDrives: loggedInDrives)
            if tier < bestTier {
                bestTier = tier
                bestIndex = idx
                if bestTier == 0 { break }
            }
        }
        return bestIndex
    }

    private func selectPreferredLineIndex() {
        guard !video.lines.isEmpty else {
            selectedLineIndex = 0
            return
        }
        let loggedIn = Set(store.storage.loggedInNetdiskDrives().map { $0.lowercased() })
        let hist = matchingWatchHistory()
        let prefLine = store.storage.preferences().preferredLine
        selectedLineIndex = PlaybackLineSelectionResolver.resolveLineIndex(
            in: video.lines,
            currentIndex: selectedLineIndex,
            userExplicitlySelected: hasUserExplicitlySelectedLine,
            explicitSnapshot: userSelectedLineSnapshot,
            preferredInitialSnapshot: nil,
            historyLineId: hist?.lineId,
            historyLineName: hist?.line,
            preferredLineKeyword: prefLine,
            loggedInDrives: loggedIn
        )
        if hasUserExplicitlySelectedLine {
            userSelectedLineSnapshot = SelectedLineSnapshot.capture(from: video.lines, index: selectedLineIndex)
        }
    }

    private func rebuildEpisodeOrderingForCurrentLine() {
        guard let line = currentActiveLine else {
            inLineSeasons = []
            selectedInLineSeasonNumber = nil
            orderedEpisodeIndices = []
            scrapedLineResult = LineEpisodeScrapeResult()
            return
        }

        inLineSeasons = WorkAggregationService.extractInLineSeasons(from: line.episodes)
        if inLineSeasons.count >= 2 {
            if selectedInLineSeasonNumber == nil || !inLineSeasons.contains(where: { $0.seasonNumber == selectedInLineSeasonNumber }) {
                selectedInLineSeasonNumber = inLineSeasons.first?.seasonNumber
            }
        } else {
            selectedInLineSeasonNumber = nil
        }

        scrapedLineResult = SeriesScraperService.scrapeLineEpisodes(
            episodes: line.episodes,
            seriesTitle: effectiveDisplayTitle,
            override: activeEpisodeOverride,
            seriesOverride: activeSeriesOverride
        )

        let sortByScraped = activeSeriesOverride?.sortByScrapedEpisode ?? activeEpisodeOverride?.sortByEpisodeNumber ?? false
        let hideSpecials = (activeSeriesOverride?.hideSpecials ?? false) || (activeEpisodeOverride?.hideSpecials ?? false)
        var baseIndices = scrapedLineResult.orderedIndices(sortByScraped: sortByScraped, hideSpecials: hideSpecials)

        if let activeSeasonNum = selectedInLineSeasonNumber,
           let bucket = inLineSeasons.first(where: { $0.seasonNumber == activeSeasonNum })
        {
            let allowed = Set(bucket.episodeIndices)
            baseIndices = baseIndices.filter { allowed.contains($0) }
        }
        if isDescending {
            baseIndices.reverse()
        }
        orderedEpisodeIndices = baseIndices

        let pageSize = effectivePageSize
        let totalPages = max(1, (orderedEpisodeIndices.count + pageSize - 1) / pageSize)
        selectedPage = min(max(0, selectedPage), totalPages - 1)
        focusedVisibleIndex = min(max(0, focusedVisibleIndex), max(0, currentPageEpisodeIndices.count - 1))

        if episodeMetaByNumber.isEmpty {
            let localMeta = EpisodeScraperService.buildLineMetadata(for: line)
            for item in localMeta where episodeMetaByNumber[item.episodeNumber] == nil {
                episodeMetaByNumber[item.episodeNumber] = item
            }
        }
    }

    private var currentActiveLine: CmsLine? {
        guard selectedLineIndex >= 0 && selectedLineIndex < video.lines.count else { return nil }
        return video.lines[selectedLineIndex]
    }

    private var effectiveDisplayTitle: String {
        if let matched = activeSeriesOverride?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines),
           !matched.isEmpty
        {
            return matched
        }
        let cleaned = CanonicalTitleCleaner.clean(video.title)
        return cleaned.isEmpty ? video.title : cleaned
    }

    private var effectiveVideoForDisplay: CmsVideo {
        var v = video
        if let ov = activeSeriesOverride {
            if !ov.matchedTitle.isEmpty { v.title = ov.matchedTitle }
            if !ov.matchedYear.isEmpty { v.year = ov.matchedYear }
            if !ov.posterUrl.isEmpty { v.poster = ov.posterUrl }
            if !ov.backdropUrl.isEmpty { v.backdropUrl = ov.backdropUrl }
            if !ov.logoUrl.isEmpty { v.logoUrl = ov.logoUrl }
            if !ov.synopsis.isEmpty { v.description = ov.synopsis }
            if let ds = ov.doubanScore, ds > 0 { v.doubanScore = ds }
        }
        return v
    }

    private var resolvedSeriesBackdropFallbackUrl: String {
        let displayVideo = effectiveVideoForDisplay
        let candidates: [String?] = [
            displayVideo.backdropUrl,
            activeSeriesOverride?.backdropUrl,
            CuratedDiscoveryService.backdropFor(displayVideo),
            displayVideo.poster,
        ]
        for raw in candidates {
            if let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
        }
        return ""
    }

    private var effectivePageSize: Int {
        orderedEpisodeIndices.count > 50 ? 50 : 30
    }

    private var currentPageEpisodeIndices: [Int] {
        guard !orderedEpisodeIndices.isEmpty else { return [] }
        if orderedEpisodeIndices.count <= 30 {
            return orderedEpisodeIndices
        }
        let pageSize = effectivePageSize
        let start = selectedPage * pageSize
        guard start < orderedEpisodeIndices.count else { return [] }
        let end = min(start + pageSize, orderedEpisodeIndices.count)
        return Array(orderedEpisodeIndices[start..<end])
    }

    private func matchingWatchHistory() -> WatchHistoryItem? {
        if let explicit = autoResumeHistory { return explicit }
        return store.storage.watchHistory().first {
            store.storage.matchesSiteKey($0.site, site: activeSite) && $0.id == video.id
        }
    }

    private func targetPlaybackEpisodeIndex() -> Int {
        guard let line = currentActiveLine, !line.episodes.isEmpty else { return 0 }
        let pageIndices = currentPageEpisodeIndices
        if focusedVisibleIndex >= 0 && focusedVisibleIndex < pageIndices.count {
            let candidate = pageIndices[focusedVisibleIndex]
            if line.episodes.indices.contains(candidate) {
                return candidate
            }
        }
        if let hist = matchingWatchHistory(), line.episodes.indices.contains(hist.index) {
            return hist.index
        }
        return min(max(0, orderedEpisodeIndices.first ?? 0), line.episodes.count - 1)
    }

    private func focusedEpisode() -> CmsEpisode? {
        guard let line = currentActiveLine, !line.episodes.isEmpty else { return nil }
        let idx = targetPlaybackEpisodeIndex()
        guard line.episodes.indices.contains(idx) else { return line.episodes.first }
        return line.episodes[idx]
    }

    private func resolvedMatchedFileName() -> String {
        if let ep = focusedEpisode() {
            let orig = ep.originalFileName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !orig.isEmpty {
                return orig
            }
            let epName = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let lineName = currentActiveLine?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !lineName.isEmpty && !epName.isEmpty {
                return "\(lineName) · \(epName)"
            }
            if !epName.isEmpty {
                return epName
            }
        }
        let remarks = effectiveVideoForDisplay.remarks.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remarks.isEmpty {
            return "\(activeSite.name) · \(remarks)"
        }
        return "\(activeSite.name) · \(effectiveDisplayTitle)"
    }

    // MARK: - Section Rendering

    private func renderAllSections() {
        renderHeroPosterArtwork()
        renderHeroContent()
        renderFloatingActions()
        updateStatusBanner()
        updateNoticeBanner()
        renderCastSection()
        refreshRouteControlCard()
        rebuildMultiSeasonBar()
        renderEpisodesSection()
    }

    private func refreshHeroArtworkForAspectBucketChangeIfNeeded(targetSize: CGSize? = nil) {
        let nextBucket = currentHeroArtworkAspectSpec(targetSize: targetSize).bucket
        guard let previousBucket = lastLoadedHeroAspectBucket, previousBucket != nextBucket else {
            return
        }
        renderHeroPosterArtwork(preserveExistingOnScreen: true, targetSize: targetSize)
    }

    private func renderHeroPosterArtwork(
        preserveExistingOnScreen: Bool = false,
        targetSize: CGSize? = nil
    ) {
        let displayVideo = effectiveVideoForDisplay
        let isPrivate = activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        let siteHeaders = activeSite.headers
        let snapshot = currentPostureSnapshot(targetSize: targetSize)
        let isPad = snapshot.isPad || UIDevice.current.userInterfaceIdiom == .pad
        let heroMaxPixelDimension: CGFloat = isPad ? 2800 : 2600

        posterToken?.cancel()
        posterToken = nil
        widescreenCompositeTask?.cancel()
        widescreenCompositeTask = nil
        if let token = textlessKeyArtToken {
            PosterImageLoader.shared.cancelTextlessKeyArtLoad(token)
            textlessKeyArtToken = nil
        }
        artworkLoadGeneration &+= 1
        textlessKeyArtGeneration &+= 1
        heroCompositeGeneration &+= 1
        let expectedGen = artworkLoadGeneration
        let expectedTextlessGen = textlessKeyArtGeneration
        hasAppliedTextlessKeyArt = false

        let posterUrl = displayVideo.poster.trimmingCharacters(in: .whitespacesAndNewlines)
        let backdropUrl = resolvedSeriesBackdropFallbackUrl
        let aspectSpec = currentHeroArtworkAspectSpec(targetSize: targetSize)
        lastLoadedHeroAspectBucket = aspectSpec.bucket
        let preferPortrait = aspectSpec.preferPortrait
        let targetAspectRatio = aspectSpec.targetAspectRatio
        let fallbackPreferPortrait = (aspectSpec.bucket != .landscape)
        let isLandscapeOrPad = !fallbackPreferPortrait
        let primaryUrl: String = isLandscapeOrPad
            ? (!backdropUrl.isEmpty ? backdropUrl : posterUrl)
            : (!posterUrl.isEmpty ? posterUrl : backdropUrl)

        let rawMatchedTitle = activeSeriesOverride?.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let lookupTitle: String = {
            if !rawMatchedTitle.isEmpty {
                return rawMatchedTitle
            }
            let cleaned = CanonicalTitleCleaner.clean(displayVideo.title)
            return cleaned.isEmpty
                ? displayVideo.title.trimmingCharacters(in: .whitespacesAndNewlines)
                : cleaned
        }()
        let lookupYear: String? = CanonicalTitleCleaner.extractYear(
            from: displayVideo.title,
            fallbackYear: displayVideo.year
        )
        let tmdbApiKey = store.storage.tmdbApiKey()
        let animeDecision = AnimeContextResolver.resolve(
            video: displayVideo,
            override: activeSeriesOverride
        )
        let wantMotionComic = animeDecision.isMotionComic
        let isAnime = animeDecision.isAnime

        let keepExistingVisible = preserveExistingOnScreen && hasLoadedRealPosterImage && heroPosterImageView.image != nil

        // 1. 0ms Shared Clean Textless Key-Art cache fast-path (bucketed by P/S/L; ZERO flicker, ZERO second request)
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
            applyHeroPosterImage(
                cachedTextless,
                urlString: primaryUrl,
                headers: siteHeaders,
                isPrivate: isPrivate,
                animated: keepExistingVisible,
                forceDirectColorExtraction: true
            )
            return
        }

        // 2. Immediate cached/placeholder initial artwork so first frame is never blank
        let placeholder = PosterImageLoader.makeStudioPlaceholder(
            title: lookupTitle.isEmpty ? displayVideo.title : lookupTitle,
            subtitle: displayVideo.remarks,
            seed: displayVideo.id,
            aspectRatio: aspectSpec.bucket == .landscape ? (16.0 / 9.0) : (2.0 / 3.0),
            includeText: false
        )

        var hasHeroUhdCached = false
        if !keepExistingVisible {
            if let cachedUhd = PosterImageLoader.shared.cachedImage(
                urlString: primaryUrl,
                headers: siteHeaders,
                isPrivate: isPrivate,
                title: lookupTitle,
                year: lookupYear ?? "",
                preferHighRes: true,
                maxPixelDimension: heroMaxPixelDimension,
                preferPortrait: fallbackPreferPortrait,
                wantMotionComic: wantMotionComic,
                isAnime: isAnime
            ) {
                hasHeroUhdCached = true
                applyHeroPosterImage(cachedUhd, urlString: primaryUrl, headers: siteHeaders, isPrivate: isPrivate, animated: false)
            } else if let cachedPreview = PosterImageLoader.shared.cachedImage(
                urlString: primaryUrl,
                headers: siteHeaders,
                isPrivate: isPrivate,
                title: lookupTitle,
                year: lookupYear ?? "",
                preferHighRes: false,
                maxPixelDimension: 1280,
                preferPortrait: fallbackPreferPortrait,
                wantMotionComic: wantMotionComic,
                isAnime: isAnime
            ) {
                applyHeroPosterImage(cachedPreview, urlString: primaryUrl, headers: siteHeaders, isPrivate: isPrivate, animated: false)
            } else {
                currentRawHeroImage = nil
                heroPosterImageView.image = placeholder
                if currentPosterImage == nil {
                    currentPosterImage = placeholder
                }
                if let cachedBackdropColor = PosterImageLoader.shared.cachedCinemaBackdropColor(
                    for: primaryUrl,
                    headers: siteHeaders,
                    isPrivate: isPrivate
                ) {
                    ambientGlowView.setDominantColor(cachedBackdropColor, animated: false)
                } else {
                    ambientGlowView.updateFromImage(placeholder, animated: false)
                }
            }
        }

        // 3. Async clean textless key-art resolution with 0.20s cross-dissolve swap
        if !isPrivate && !lookupTitle.isEmpty {
            let explicitBackdropCandidates = [
                activeSeriesOverride?.backdropUrl ?? "",
                displayVideo.backdropUrl,
            ]
            let genuineBackdropUrl: String? = explicitBackdropCandidates
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty && $0 != posterUrl }

            let hasOriginalPoster = !video.poster.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !posterUrl.isEmpty
            let token = PosterImageLoader.shared.loadTextlessKeyArt(
                title: lookupTitle,
                year: lookupYear,
                preferPortrait: preferPortrait,
                tmdbApiKey: tmdbApiKey,
                maxPixelDimension: heroMaxPixelDimension,
                videoId: displayVideo.id,
                videoBackdropUrl: genuineBackdropUrl,
                hasOriginalPoster: hasOriginalPoster,
                wantMotionComic: wantMotionComic,
                isAnime: isAnime,
                targetAspectRatio: targetAspectRatio
            ) { @MainActor [weak self] cleanImage in
                guard let self = self,
                      self.textlessKeyArtGeneration == expectedTextlessGen,
                      let cleanImage = cleanImage
                else { return }
                self.textlessKeyArtToken = nil
                self.hasAppliedTextlessKeyArt = true
                self.applyHeroPosterImage(
                    cleanImage,
                    urlString: primaryUrl,
                    headers: siteHeaders,
                    isPrivate: isPrivate,
                    animated: true,
                    transitionDuration: 0.20,
                    forceDirectColorExtraction: true
                )
            }
            if textlessKeyArtGeneration == expectedTextlessGen {
                textlessKeyArtToken = token
            }
        }

        // 4. Fallback regular poster fetch — strictly guarded so it NEVER overwrites clean textless key-art
        guard !primaryUrl.isEmpty, !hasAppliedTextlessKeyArt, !hasHeroUhdCached, !keepExistingVisible else { return }
        posterToken = PosterImageLoader.shared.loadImage(
            urlString: primaryUrl,
            headers: siteHeaders,
            isPrivate: isPrivate,
            title: lookupTitle,
            year: lookupYear ?? "",
            preferHighRes: true,
            maxPixelDimension: heroMaxPixelDimension,
            priority: .heroImmediate,
            preferPortrait: fallbackPreferPortrait,
            wantMotionComic: wantMotionComic,
            isAnime: isAnime,
            onHighResUpgrade: { [weak self] upgraded in
                guard let self = self,
                      self.artworkLoadGeneration == expectedGen,
                      !self.hasAppliedTextlessKeyArt
                else { return }
                self.applyHeroPosterImage(
                    upgraded,
                    urlString: primaryUrl,
                    headers: siteHeaders,
                    isPrivate: isPrivate,
                    animated: true,
                    transitionDuration: 0.20
                )
            }
        ) { [weak self] img in
            guard let self = self,
                  self.artworkLoadGeneration == expectedGen,
                  !self.hasAppliedTextlessKeyArt,
                  let img = img
            else { return }
            self.applyHeroPosterImage(
                img,
                urlString: primaryUrl,
                headers: siteHeaders,
                isPrivate: isPrivate,
                animated: true,
                transitionDuration: 0.20
            )
        }
    }

    private func setHeroPosterDisplayImage(_ image: UIImage, animated: Bool, duration: TimeInterval = 0.20) {
        guard image !== heroPosterImageView.image else { return }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(
                with: heroPosterImageView,
                duration: duration,
                options: [.transitionCrossDissolve, .allowUserInteraction]
            ) {
                self.heroPosterImageView.image = image
            }
        } else {
            heroPosterImageView.image = image
        }
    }

    private func setHeroPosterUnitContentsRectIfNeeded() {
        let unitRect = CGRect(x: 0.0, y: 0.0, width: 1.0, height: 1.0)
        heroPosterImageView.contentMode = .scaleAspectFill
        if heroPosterImageView.layer.contentsRect != unitRect {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            heroPosterImageView.layer.contentsRect = unitRect
            CATransaction.commit()
        }
    }

    private func reapplyHeroWidescreenCompositeIfNeeded() {
        guard let rawImage = currentRawHeroImage else { return }
        let stageSize = heroStageSizeForComposition()
        guard stageSize.width >= 32, stageSize.height >= 32 else { return }
        let snapshot = currentPostureSnapshot()
        let stageBucket = HeroArtworkAspectBucket.classify(
            aspectRatio: Double(max(stageSize.width, 1.0) / max(stageSize.height, 1.0))
        )
        let usesUpperThirdCrop = snapshot.posture == .padLandscape
            || snapshot.isDuoInnerLandscape
            || snapshot.isDuoOuterLandscape
            || snapshot.isDuoTabletop
            || stageBucket == .landscape
        let disableWidescreenCollage = usesUpperThirdCrop || snapshot.isAnyDuoPosture
        if abs(lastHeroCompositeStageSize.width - stageSize.width) < 12.0
            && abs(lastHeroCompositeStageSize.height - stageSize.height) < 12.0
        {
            if usesUpperThirdCrop {
                PosterImageLoader.applyUpperThirdCinematicCrop(to: heroPosterImageView, image: rawImage, stageSize: stageSize)
            } else {
                setHeroPosterUnitContentsRectIfNeeded()
            }
            return
        }
        lastHeroCompositeStageSize = stageSize
        if usesUpperThirdCrop {
            // Strictly never draw a vertical poster box or 3-panel side strips on iPad Landscape or Duo wide stages:
            // full-bleed upper-third cinematic crop fills seamlessly until landscape key art arrives.
            widescreenCompositeTask?.cancel()
            widescreenCompositeTask = nil
            heroCompositeGeneration &+= 1
            setHeroPosterDisplayImage(rawImage, animated: false)
            PosterImageLoader.applyUpperThirdCinematicCrop(to: heroPosterImageView, image: rawImage, stageSize: stageSize)
            return
        }
        setHeroPosterUnitContentsRectIfNeeded()
        if !disableWidescreenCollage
            && PosterImageLoader.shouldUseWidescreenCinemaComposite(imageSize: rawImage.size, stageSize: stageSize)
        {
            widescreenCompositeTask?.cancel()
            heroCompositeGeneration &+= 1
            let expectedCompGen = heroCompositeGeneration
            widescreenCompositeTask = Task { [weak self] in
                let composed = await PosterImageLoader.composeWidescreenCinemaImageAsync(
                    portraitImage: rawImage,
                    targetSize: stageSize
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self, self.heroCompositeGeneration == expectedCompGen else { return }
                    self.setHeroPosterDisplayImage(composed, animated: true, duration: 0.20)
                }
            }
        } else {
            widescreenCompositeTask?.cancel()
            widescreenCompositeTask = nil
            heroCompositeGeneration &+= 1
            setHeroPosterDisplayImage(rawImage, animated: false)
        }
    }

    private func applyHeroPosterImage(
        _ image: UIImage,
        urlString: String,
        headers: [String: String],
        isPrivate: Bool,
        animated: Bool,
        transitionDuration: TimeInterval = 0.20,
        forceDirectColorExtraction: Bool = false
    ) {
        currentRawHeroImage = image
        currentPosterImage = image
        hasLoadedRealPosterImage = true

        let stageSize = heroStageSizeForComposition()
        lastHeroCompositeStageSize = stageSize

        let snapshot = currentPostureSnapshot()
        let stageBucket = HeroArtworkAspectBucket.classify(
            aspectRatio: Double(max(stageSize.width, 1.0) / max(stageSize.height, 1.0))
        )
        let usesUpperThirdCrop = snapshot.posture == .padLandscape
            || snapshot.isDuoInnerLandscape
            || snapshot.isDuoOuterLandscape
            || snapshot.isDuoTabletop
            || stageBucket == .landscape
        let disableWidescreenCollage = usesUpperThirdCrop || snapshot.isAnyDuoPosture

        if usesUpperThirdCrop {
            widescreenCompositeTask?.cancel()
            widescreenCompositeTask = nil
            heroCompositeGeneration &+= 1
            setHeroPosterDisplayImage(image, animated: animated, duration: transitionDuration)
            PosterImageLoader.applyUpperThirdCinematicCrop(to: heroPosterImageView, image: image, stageSize: stageSize)
        } else if !disableWidescreenCollage
            && PosterImageLoader.shouldUseWidescreenCinemaComposite(imageSize: image.size, stageSize: stageSize)
        {
            setHeroPosterUnitContentsRectIfNeeded()
            widescreenCompositeTask?.cancel()
            heroCompositeGeneration &+= 1
            let expectedCompGen = heroCompositeGeneration
            if heroPosterImageView.image == nil {
                heroPosterImageView.image = image
            }
            widescreenCompositeTask = Task { [weak self] in
                let composed = await PosterImageLoader.composeWidescreenCinemaImageAsync(
                    portraitImage: image,
                    targetSize: stageSize
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self, self.heroCompositeGeneration == expectedCompGen else { return }
                    self.setHeroPosterDisplayImage(composed, animated: true, duration: 0.20)
                }
            }
        } else {
            setHeroPosterUnitContentsRectIfNeeded()
            widescreenCompositeTask?.cancel()
            widescreenCompositeTask = nil
            heroCompositeGeneration &+= 1
            setHeroPosterDisplayImage(image, animated: animated, duration: transitionDuration)
        }

        if forceDirectColorExtraction {
            ambientGlowView.updateFromImage(image, animated: animated)
            return
        }

        PosterImageLoader.shared.dominantColor(
            for: image,
            urlString: urlString,
            headers: headers,
            isPrivate: isPrivate
        ) { [weak self] color in
            guard let self = self else { return }
            if let color = color {
                self.ambientGlowView.setDominantColor(color, animated: animated)
            } else {
                self.ambientGlowView.updateFromImage(image, animated: animated)
            }
        }
    }

    private func usesLeftAlignedHeroEditorial(for snapshot: MarcoPostureSnapshot) -> Bool {
        snapshot.isPad
            || snapshot.posture == .duoOuterCompact
            || snapshot.posture == .duoInnerLandscape
            || snapshot.posture == .duoOuterLandscape
    }

    private func refreshHeroDepthTitleIfNeeded(targetSize: CGSize? = nil, force: Bool = false) {
        let snapshot = currentPostureSnapshot(targetSize: targetSize)
        let isPadTitle = snapshot.isPad
        let isLeftAligned = usesLeftAlignedHeroEditorial(for: snapshot)
        let availableW = effectiveHeroSafeContentWidth(targetSize: targetSize)
        guard availableW > 1 else { return }
        if !force
            && abs(lastHeroTitleLayoutWidth - availableW) <= 4.0
            && lastHeroTitleIsPad == isPadTitle
            && lastHeroTitleLeftAligned == isLeftAligned
            && lastHeroTitlePosture == snapshot.posture
        {
            return
        }
        lastHeroTitleLayoutWidth = availableW
        lastHeroTitleIsPad = isPadTitle
        lastHeroTitleLeftAligned = isLeftAligned
        lastHeroTitlePosture = snapshot.posture
        configureHeroDepthTitle(
            availableWidth: availableW,
            isPad: isPadTitle,
            leftAligned: isLeftAligned,
            snapshot: snapshot,
            targetSize: targetSize
        )
    }

    private func configureHeroDepthTitle(
        availableWidth: CGFloat,
        isPad: Bool,
        leftAligned: Bool,
        snapshot: MarcoPostureSnapshot,
        targetSize: CGSize? = nil
    ) {
        let displayVideo = effectiveVideoForDisplay
        let isPriv = activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        let containerW = Double(effectiveHeroContainerWidth(targetSize: targetSize))
        let maxW: CGFloat
        let maxH: CGFloat
        let fallbackFont: CGFloat
        if isPad {
            maxW = min(max(availableWidth - currentHorizontalMargin * 2.0, 240.0), 560.0)
            maxH = 100.0
            fallbackFont = 36.0
        } else if snapshot.posture == .duoOuterCompact {
            let spec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
                for: snapshot.metrics,
                containerWidth: containerW,
                safeAreaLeft: Double(view.safeAreaInsets.left),
                safeAreaRight: Double(view.safeAreaInsets.right),
                clearsVerticalRail: true
            )
            maxW = min(max(availableWidth, 160.0), min(CGFloat(spec.maxTitleWidth), 356.0))
            maxH = 96.0
            fallbackFont = 38.0
        } else if snapshot.posture == .duoInnerLandscape {
            let spec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
                for: snapshot.metrics,
                containerWidth: containerW,
                safeAreaLeft: Double(view.safeAreaInsets.left),
                safeAreaRight: Double(view.safeAreaInsets.right),
                clearsVerticalRail: false
            )
            maxW = min(max(availableWidth, 240.0), min(CGFloat(spec.maxTitleWidth), 560.0))
            maxH = 104.0
            fallbackFont = 42.0
        } else if snapshot.posture == .duoOuterLandscape {
            let spec = DuoPostureLayoutMath.heroEditorialLayoutSpec(
                for: snapshot.metrics,
                containerWidth: containerW,
                safeAreaLeft: Double(view.safeAreaInsets.left),
                safeAreaRight: Double(view.safeAreaInsets.right),
                clearsVerticalRail: true
            )
            maxW = min(max(availableWidth, 200.0), min(CGFloat(spec.maxTitleWidth), 440.0))
            maxH = 104.0
            fallbackFont = 42.0
        } else {
            maxW = min(max(availableWidth - 44.0, 220.0), 360.0)
            maxH = 74.0
            fallbackFont = 32.0
        }
        depthTitleView.preferredFallbackMaxFontSize = fallbackFont

        depthTitleView.configure(
            video: displayVideo,
            override: activeSeriesOverride,
            headers: activeSite.headers,
            tmdbApiKey: store.storage.tmdbApiKey(),
            isPrivate: isPriv,
            maxWidth: maxW,
            maxHeight: maxH,
            alignment: leftAligned ? .left : .center,
            ignoreMissCache: true
        )
    }

    private func renderHeroContent() {
        let displayVideo = effectiveVideoForDisplay
        let snapshot = currentPostureSnapshot()
        let isLeftAligned = usesLeftAlignedHeroEditorial(for: snapshot)
        let availableW = effectiveHeroSafeContentWidth()
        lastHeroTitleLayoutWidth = availableW
        lastHeroTitleIsPad = snapshot.isPad
        lastHeroTitleLeftAligned = isLeftAligned
        lastHeroTitlePosture = snapshot.posture
        updateHeroAlignmentForCurrentPosture(snapshot: snapshot)
        configureHeroDepthTitle(
            availableWidth: availableW,
            isPad: snapshot.isPad,
            leftAligned: isLeftAligned,
            snapshot: snapshot
        )

        mediaBadgeRow.alignment = isLeftAligned ? .left : .center
        mediaBadgeRow.onDarkBackdrop = isHeroOverCinemaBackdrop
        mediaBadgeRow.configure(
            video: displayVideo,
            line: currentActiveLine,
            maxBadges: 6,
            compact: true
        )

        var metaParts: [String] = []
        if !displayVideo.year.isEmpty { metaParts.append(displayVideo.year) }
        if !displayVideo.area.isEmpty { metaParts.append(displayVideo.area) }
        if !displayVideo.tag.isEmpty { metaParts.append(displayVideo.tag) }
        heroMetaLabel.text = metaParts.joined(separator: " · ")
        heroMetaLabel.isHidden = metaParts.isEmpty

        let rawSynopsis = displayVideo.description.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedSynopsis = rawSynopsis.isEmpty ? "暂无剧情简介" : rawSynopsis
        synopsisLabel.text = resolvedSynopsis
        synopsisLabel.numberOfLines = isSynopsisExpanded ? 0 : 2
        let canToggleSynopsis = rawSynopsis.count > 36
        synopsisToggleHintLabel.text = isSynopsisExpanded ? "收起 ▴" : "展开 ▾"
        synopsisLabel.accessibilityHint = canToggleSynopsis
            ? (isSynopsisExpanded ? "轻点收起剧情简介" : "轻点展开完整剧情简介")
            : nil
        heroContentStack.setCustomSpacing(canToggleSynopsis ? 3 : 14, after: synopsisLabel)

        // STRICT COPY RULE: ONLY "继续播放" when watch history exists, else ONLY "播放"!
        let nextTitle = matchingWatchHistory() != nil ? "继续播放" : "播放"
        currentPrimaryPlayButtonTitle = nextTitle
        primaryPlayButton.setContent(title: nextTitle, symbolName: "play.fill")
        let matchedFile = resolvedMatchedFileName()
        matchedFileNameLabel.text = matchedFile

        // V22 Tabletop: upper 455pt pane displays pure Poster + Art Title + Badges + Play CTA (zero crease overflow),
        // while synopsis + matched filename live in the independently scrollable lower pane (y >= 495pt).
        let isTabletop = isDuoTabletopActive || snapshot.isDuoTabletop
        synopsisLabel.isHidden = isTabletop
        synopsisToggleHintLabel.isHidden = isTabletop || !canToggleSynopsis
        matchedFileNameLabel.isHidden = isTabletop
        tabletopSynopsisBodyLabel.text = resolvedSynopsis
        tabletopMatchedFileLabel.text = matchedFile
        tabletopMatchedFileLabel.isHidden = matchedFile.isEmpty
    }

    private func renderFloatingActions() {
        let isPrivateContext = activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        let isFav = store.storage.isFavorite(
            site: activeSite.key,
            id: video.id,
            isPrivateSpace: isPrivateContext
        )
        floatingFavoriteGlass.setContent(
            title: isFav ? "已收藏" : "收藏",
            symbolName: isFav ? "heart.fill" : "heart",
            active: isFav
        )
        let favSymbol = MarcoSymbols.image(
            isFav ? "heart.fill" : "heart",
            pointSize: 16.5,
            weight: .semibold
        )?.withRenderingMode(.alwaysTemplate)
        detailVerticalFavoriteButton.setImage(favSymbol, for: .normal)
        detailVerticalFavoriteButton.tintColor = isFav
            ? UIColor(red: 1.0, green: 0.30, blue: 0.42, alpha: 1.0)
            : .white
        detailVerticalFavoriteButton.accessibilityLabel = isFav ? "取消收藏" : "收藏"
        detailVerticalMoreButton.menu = UIMenu(title: "影片操作", children: verticalDockOverflowMenuActions())
    }

    private func updateStatusBanner() {
        if isResolvingCurated && !isExpandingPlaceholder {
            statusBannerWrapper?.isHidden = false
            statusBannerCard.isHidden = false
            statusSpinner.startAnimating()
            statusLabel.text = "正在跨站检索《\(video.title)》的可播放片源…"
            statusActionStack.isHidden = true
            applyBannerAtmosphereStyle(overCinemaBackdrop: isHeroOverCinemaBackdrop)
        } else if curatedResolutionFailed {
            statusBannerWrapper?.isHidden = false
            statusBannerCard.isHidden = false
            statusSpinner.stopAnimating()
            statusLabel.text = "当前已启用片源中暂未直接匹配到《\(video.title)》，可前往搜索页手动检索或检查订阅源。"
            statusActionStack.isHidden = false
            applyBannerAtmosphereStyle(overCinemaBackdrop: isHeroOverCinemaBackdrop)
        } else {
            statusSpinner.stopAnimating()
            statusBannerCard.isHidden = true
            statusBannerWrapper?.isHidden = true
        }
    }

    private static func isDeadShareLinkWarning(_ message: String) -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let keywords = ["失效", "提取码", "分享已", "过期", "不存在", "已取消", "已被删除", "无法访问", "链接无效"]
        return keywords.contains { trimmed.contains($0) }
    }

    private func updateNoticeBanner() {
        let hasPlayableEpisodes = !video.lines.isEmpty && video.lines.contains(where: { !$0.episodes.isEmpty })
        var messages = video.sourceWarnings.filter { warning in
            let trimmed = warning.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            // Pillar 2: When any playable episodes exist, silently suppress dead/expired share link warnings!
            if hasPlayableEpisodes && Self.isDeadShareLinkWarning(trimmed) {
                return false
            }
            return true
        }
        var needsNetdiskAction = false

        if let line = currentActiveLine,
           let dk = line.netdiskDriveKey,
           !store.storage.isNetdiskLoggedIn(dk)
        {
            let name = NetdiskProvider.fromKey(dk)?.displayName ?? "网盘"
            messages.append("当前线路来自\(name)，登录网盘账号可解锁 4K 原画直出播放。")
            needsNetdiskAction = true
        }

        if messages.isEmpty {
            noticeBannerCard.isHidden = true
            noticeBannerWrapper?.isHidden = true
        } else {
            noticeLabel.text = messages.joined(separator: "\n")
            noticeActionButton.isHidden = !needsNetdiskAction
            noticeBannerCard.isHidden = false
            noticeBannerWrapper?.isHidden = isPadControlDeckActive
            applyBannerAtmosphereStyle(overCinemaBackdrop: isHeroOverCinemaBackdrop)
        }
        if isPadControlDeckActive {
            padControlDeckRightStack.isHidden = sourceResourceTitleBar.isHidden && noticeBannerCard.isHidden
        }
    }

    private func renderCastSection() {
        let displayVideo = effectiveVideoForDisplay
        castSectionView.isSitePrivate = activeSite.isEffectivelyPrivate
        castSectionView.configure(
            video: displayVideo,
            isPrivacySpaceUnlocked: store.isPrivacySpaceUnlocked || activeSite.isEffectivelyPrivate
        ) { [weak self] actorName in
            self?.handleActorSelected(actorName)
        }
    }

    private func refreshSourceResourceTitleBar() {
        // Strictly preserve the original UNTRIMMED raw resource title from the selected source/video (NEVER strip via CanonicalTitleCleaner).
        let activeRef = aggregatedSources.first(where: { $0.id == activeSourceId })
        let refTitle = activeRef?.video.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let detailTitle = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTitle = detailTitle.count >= refTitle.count
            ? (detailTitle.isEmpty ? refTitle : detailTitle)
            : refTitle
        guard !rawTitle.isEmpty else {
            sourceResourceTitleBar.isHidden = true
            sourceResourceTitleBarWrapper?.isHidden = true
            if isPadControlDeckActive {
                padControlDeckRightStack.isHidden = noticeBannerCard.isHidden
            }
            return
        }
        let rawRemarks = video.remarks.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackRemarks = activeRef?.video.remarks.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let specNote = rawRemarks.isEmpty ? (fallbackRemarks.isEmpty ? nil : fallbackRemarks) : rawRemarks
        sourceResourceTitleBar.isHidden = false
        sourceResourceTitleBarWrapper?.isHidden = isPadControlDeckActive
        if isPadControlDeckActive {
            padControlDeckRightStack.isHidden = false
        }
        sourceResourceTitleBar.configure(
            rawTitle: rawTitle,
            lineName: currentActiveLine?.name,
            sourceName: activeSite.name,
            specNote: specNote
        )
        sourceResourceTitleBar.applyOverCinemaBackdrop(isHeroOverCinemaBackdrop)
    }

    private func trySilentFallbackToNextCandidateSourceIfNeeded() {
        guard !store.isSimulatorDemoMode,
              !isLiveRoomDetail,
              !isLoadingSelectedSourceLines,
              !isSwitchingDepot
        else { return }
        let hasPlayable = !video.lines.isEmpty && video.lines.contains(where: { !$0.episodes.isEmpty })
        guard !hasPlayable else { return }

        autoFallbackAttemptedSourceIds.insert(activeSourceId)
        let scopedCandidates = sourcesBelongingToSelectedDepot()
        let pool = scopedCandidates.isEmpty ? aggregatedSources : scopedCandidates
        let eligible = pool.filter { ref in
            ref.id != activeSourceId
                && !autoFallbackAttemptedSourceIds.contains(ref.id)
                && !Self.isGuidePlaceholderSite(ref.site)
                && !Self.isCuratedOrDoubanPlaceholder(ref.site, video: ref.video)
        }
        guard !eligible.isEmpty else { return }

        let nextCandidate = eligible.first(where: { ref in
            sourceDetailCache[ref.id]?.lines.contains(where: { !$0.episodes.isEmpty }) == true
        }) ?? eligible.first

        guard let candidate = nextCandidate else { return }
        autoFallbackAttemptedSourceIds.insert(candidate.id)
        switchToSource(candidate, silent: true)
    }

    private func refreshRouteControlCard() {
        let activeSub = store.activeMultiDepotSubscription()
        let activeSubPrivate = activeSub?.isEffectivelyPrivate ?? false
        let visibleDepots = activeSub?.depots.filter {
            ($0.isPrivate || activeSubPrivate) == store.isPrivacySpaceUnlocked
        } ?? []
        let depotOptions = store.allSelectableDepotOptions()
        let selectedOption = resolvedSelectedDepotOption()
        let sourcesToRender = sourcesBelongingToSelectedDepot()

        var lineCounts: [String: Int] = [:]
        for (sourceId, cached) in sourceDetailCache where !cached.lines.isEmpty {
            lineCounts[sourceId] = cached.lines.count
        }
        let loggedInDrives = Set(store.storage.loggedInNetdiskDrives().map { $0.lowercased() })

        routeControlCard.configure(
            activeDepotSubscription: activeSub,
            visibleDepots: visibleDepots,
            activeSiteName: activeSite.name,
            isSwitchingDepot: isSwitchingDepot,
            sources: sourcesToRender,
            activeSourceId: activeSourceId,
            sourceLineCounts: lineCounts,
            isDiscoveringSources: isDiscoveringSources || isResolvingCurated,
            lines: video.lines,
            selectedLineIndex: selectedLineIndex,
            isResolvingLines: isResolvingCurated || isExpandingPlaceholder,
            placeholderLineTitle: (isExpandingPlaceholder && video.lines.isEmpty) ? "正在展开剧集…" : nil,
            loggedInDrives: loggedInDrives,
            depotOptions: depotOptions,
            selectedDepotOptionId: selectedOption?.id ?? selectedDepotOptionId,
            loadingSourceName: loadingSourceName ?? activeSite.name,
            isLoadingSelectedSourceLines: isLoadingSelectedSourceLines
        )
        refreshSourceResourceTitleBar()
    }

    private func rebuildMultiSeasonBar() {
        for sub in seasonStack.arrangedSubviews {
            seasonStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }

        if inLineSeasons.count >= 2 {
            seasonSection.isHidden = false
            for season in inLineSeasons {
                let isSelected = season.seasonNumber == selectedInLineSeasonNumber
                let btn = makeSeasonChip(title: "\(season.label)（\(season.episodeIndices.count)）", isSelected: isSelected) { [weak self] in
                    guard let self = self else { return }
                    MarcoHaptics.selection()
                    self.selectedInLineSeasonNumber = season.seasonNumber
                    self.selectedPage = 0
                    self.focusedVisibleIndex = 0
                    self.rebuildEpisodeOrderingForCurrentLine()
                    self.rebuildMultiSeasonBar()
                    self.renderEpisodesSection()
                    self.renderHeroContent()
                    self.prewarmFocusedEpisode()
                    self.triggerAsyncEpisodeMetadataEnrichment()
                }
                seasonStack.addArrangedSubview(btn)
            }
            return
        }

        if siblingSeasons.count >= 1 {
            var allSeasons = siblingSeasons
            let curIdentity = WorkAggregationService.extractIdentity(from: video)
            let curSeasonNum = curIdentity.effectiveSeason
            if !allSeasons.contains(where: { $0.seasonNumber == curSeasonNum }) {
                allSeasons.append(
                    DetailSiblingSeasonItem(
                        seasonNumber: curSeasonNum,
                        label: "第 \(curSeasonNum) 季",
                        site: activeSite,
                        video: video
                    )
                )
            }
            allSeasons.sort { $0.seasonNumber < $1.seasonNumber }

            if allSeasons.count >= 2 {
                seasonSection.isHidden = false
                for item in allSeasons {
                    let isSelected = item.video.id == video.id && item.site.key == activeSite.key
                    let btn = makeSeasonChip(title: item.label, isSelected: isSelected) { [weak self] in
                        self?.switchToSiblingSeason(item)
                    }
                    seasonStack.addArrangedSubview(btn)
                }
                return
            }
        }

        seasonSection.isHidden = true
    }

    private func makeSeasonChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> UIButton {
        let btn = DetailCapsulePillButton()
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: isSelected ? .bold : .medium)
        btn.setTitleColor(isSelected ? .white : MarcoColors.primaryText, for: .normal)
        btn.backgroundColor = isSelected ? MarcoColors.accentTint : MarcoColors.cardSurface
        btn.clipsToBounds = true
        if !isSelected { btn.applyHairlineBorder() }
        btn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    private func renderEpisodesSection() {
        let totalCount = orderedEpisodeIndices.count
        let showPlaceholder = (totalCount == 0 && isExpandingPlaceholder)
        episodesSection.isHidden = (totalCount == 0 && !showPlaceholder)

        expandingPlaceholderWrapper?.isHidden = !showPlaceholder
        if showPlaceholder {
            expandingEpisodesSpinner.startAnimating()
            expandingEpisodesLabel.text = "正在展开剧集…"
        } else {
            expandingEpisodesSpinner.stopAnimating()
        }

        let currentSnapshot = currentPostureSnapshot()
        pillsCollectionView.isHidden = (totalCount == 0) || (currentSnapshot.isPad && totalCount == 1)
        stillsCollectionView.isHidden = (totalCount == 0)
        episodesCountLabel.text = totalCount > 0 ? "共 \(totalCount) 集" : (showPlaceholder ? "展开中…" : "")
        sortOrderButton.setTitle(isDescending ? "倒序 ↓" : "正序 ↑", for: .normal)

        for sub in paginationStack.arrangedSubviews {
            paginationStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        if totalCount > 30 {
            paginationScroll.isHidden = false
            let pageSize = effectivePageSize
            let pageCount = (totalCount + pageSize - 1) / pageSize
            for p in 0..<pageCount {
                let startNum = p * pageSize + 1
                let endNum = min((p + 1) * pageSize, totalCount)
                let isSelected = p == selectedPage
                let chip = DetailCapsulePillButton()
                chip.setTitle("\(startNum)·\(endNum)", for: .normal)
                chip.titleLabel?.font = MarcoTypography.monospacedDigits(size: 12, weight: isSelected ? .bold : .medium)
                chip.setTitleColor(isSelected ? .white : MarcoColors.secondaryText, for: .normal)
                chip.backgroundColor = isSelected ? MarcoColors.accentTint : MarcoColors.subtleFill
                chip.clipsToBounds = true
                chip.contentEdgeInsets = UIEdgeInsets(top: 4, left: 11, bottom: 4, right: 11)
                chip.addAction(UIAction { [weak self] _ in
                    guard let self = self else { return }
                    MarcoHaptics.selection()
                    self.selectedPage = p
                    self.focusedVisibleIndex = 0
                    self.renderEpisodesSection()
                    self.renderHeroContent()
                    self.prewarmFocusedEpisode()
                }, for: .touchUpInside)
                paginationStack.addArrangedSubview(chip)
            }
        } else {
            paginationScroll.isHidden = true
        }

        pillsCollectionView.reloadData()
        stillsCollectionView.reloadData()
        updateStillsCollectionLayout(for: currentPostureSnapshot(), margin: currentHorizontalMargin)
    }

    // MARK: - User Actions & Switching

    @objc private func handleFloatingBackTapped() {
        MarcoHaptics.light()
        if let nav = navigationController, nav.viewControllers.count > 1 {
            nav.popViewController(animated: true)
        } else {
            dismiss(animated: true)
        }
    }

    @objc private func handlePlayPrimary() {
        enterStage2MiniPlayer(episodeIndex: nil, startPositionMs: nil, animated: true)
    }

    @objc private func toggleSynopsisExpansion() {
        MarcoHaptics.light()
        isSynopsisExpanded.toggle()
        synopsisLabel.numberOfLines = isSynopsisExpanded ? 0 : 2
        synopsisToggleHintLabel.text = isSynopsisExpanded ? "收起 ▴" : "展开 ▾"
        synopsisLabel.accessibilityHint = isSynopsisExpanded ? "轻点收起剧情简介" : "轻点展开完整剧情简介"
        if UIAccessibility.isReduceMotionEnabled {
            view.layoutIfNeeded()
        } else {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                self.view.layoutIfNeeded()
            }
        }
    }

    private func handleOpenMultiDepotManager() {
        MarcoHaptics.selection()
        MultiDepotPickerViewController.presentManagementSheet(from: self, store: store) { [weak self] in
            self?.handleMultiDepotUpdated()
        }
    }

    // MARK: - Strict Depot -> Source -> Line Cascading State Machine

    private func resolvedSelectedDepotOption() -> AppStateStore.SelectableDepotOption? {
        let options = store.allSelectableDepotOptions()
        guard !options.isEmpty else { return nil }
        if !selectedDepotOptionId.isEmpty,
           let matched = options.first(where: { $0.id == selectedDepotOptionId })
        {
            return matched
        }
        if let activeOpt = store.activeDepotOption(for: activeSite) {
            selectedDepotOptionId = activeOpt.id
            return activeOpt
        }
        let fallback = options.first(where: { $0.isActive }) ?? options.first
        if let id = fallback?.id {
            selectedDepotOptionId = id
        }
        return fallback
    }

    private func sourcesBelongingToSelectedDepot() -> [WorkSourceRef] {
        guard let option = resolvedSelectedDepotOption() else {
            if aggregatedSources.isEmpty {
                if isCuratedOrDoubanPlaceholder(activeSite, video: video)
                    || activeSite.isEffectivelyPrivate != store.isPrivacySpaceUnlocked
                {
                    return []
                }
                let identity = WorkAggregationService.extractIdentity(from: video)
                return [WorkSourceRef(site: activeSite, video: video, identity: identity)]
            }
            return aggregatedSources.filter {
                $0.site.isEffectivelyPrivate == store.isPrivacySpaceUnlocked
            }
        }

        let depotSites = store.sitesInDepotOption(option)
        let depotSiteKeys = Set(depotSites.map(\.key))
        let depotRawKeys = Set(depotSites.map(\.rawKey))

        var combined: [WorkSourceRef] = []
        var seenIds = Set<String>()
        if let pooled = depotSourcePools[option.id] {
            for ref in pooled where seenIds.insert(ref.id).inserted {
                combined.append(ref)
            }
        }
        for ref in aggregatedSources where seenIds.insert(ref.id).inserted {
            combined.append(ref)
        }

        return combined.filter { ref in
            guard ref.site.isEffectivelyPrivate == store.isPrivacySpaceUnlocked else { return false }
            if !depotSiteKeys.isEmpty {
                if depotSiteKeys.contains(ref.site.key) { return true }
                if ref.site.subscriptionId == option.subscriptionId && depotRawKeys.contains(ref.site.rawKey) {
                    return true
                }
                return false
            }
            if option.depot != nil && !option.isActive {
                return depotSourcePools[option.id]?.contains(where: { $0.id == ref.id }) ?? false
            }
            return ref.site.subscriptionId == option.subscriptionId
        }
    }

    @discardableResult
    private func recordSourceIntoDepotPools(
        _ ref: WorkSourceRef,
        preferredDepotOptionId: String? = nil,
        insertAtFront: Bool
    ) -> Bool {
        var changed = false
        if !aggregatedSources.contains(where: { $0.id == ref.id }) {
            if insertAtFront {
                aggregatedSources.insert(ref, at: 0)
            } else {
                aggregatedSources.append(ref)
            }
            changed = true
        }
        let targetDepotId: String? = {
            if let preferred = preferredDepotOptionId, !preferred.isEmpty {
                return preferred
            }
            if let matchedOpt = store.activeDepotOption(for: ref.site) {
                return matchedOpt.id
            }
            if !selectedDepotOptionId.isEmpty {
                return selectedDepotOptionId
            }
            return nil
        }()
        if let depotId = targetDepotId, !depotId.isEmpty {
            var pool = depotSourcePools[depotId] ?? []
            if !pool.contains(where: { $0.id == ref.id }) {
                if insertAtFront {
                    pool.insert(ref, at: 0)
                } else {
                    pool.append(ref)
                }
                depotSourcePools[depotId] = pool
                changed = true
            }
        }
        return changed
    }

    private func selectDepotOption(_ option: AppStateStore.SelectableDepotOption) {
        MarcoHaptics.selection()
        selectedDepotOptionId = option.id
        depotSwitchTask?.cancel()
        depotSearchTask?.cancel()
        aggregationTask?.cancel()

        let cachedSites = store.sitesInDepotOption(option)
        let existingSources = sourcesBelongingToSelectedDepot()
        isSwitchingDepot = cachedSites.isEmpty && !option.isActive
        if existingSources.isEmpty && !store.isSimulatorDemoMode {
            isDiscoveringSources = true
        }
        refreshRouteControlCard()

        let storeRef = store
        depotSwitchTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let depotSites = try await marcoWithHardTimeout(
                    seconds: 6.5,
                    timeoutError: MarcoError.networkFailure("切换仓库超时（6.5s），请稍后重试或检查网络。")
                ) {
                    try await storeRef.activateDepotOption(option)
                }
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self, self.selectedDepotOptionId == option.id else { return }
                    self.isSwitchingDepot = false
                    let currentInDepot = self.sourcesBelongingToSelectedDepot()
                    if !currentInDepot.isEmpty {
                        self.depotSourcePools[option.id] = currentInDepot
                    }
                    self.refreshRouteControlCard()

                    if self.store.isSimulatorDemoMode {
                        self.isDiscoveringSources = false
                        if let firstHit = currentInDepot.first,
                           !currentInDepot.contains(where: { $0.id == self.activeSourceId })
                        {
                            self.switchToSource(firstHit)
                        } else {
                            self.refreshRouteControlCard()
                        }
                        return
                    }

                    if currentInDepot.isEmpty || !self.searchedDepotOptionIds.contains(option.id) {
                        self.searchSourcesInDepot(option: option, depotSites: depotSites)
                    } else {
                        self.isDiscoveringSources = false
                        if let best = currentInDepot.first,
                           !currentInDepot.contains(where: { $0.id == self.activeSourceId })
                        {
                            self.switchToSource(best)
                        } else {
                            self.refreshRouteControlCard()
                        }
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isSwitchingDepot = false
                    self.isDiscoveringSources = false
                    self.refreshRouteControlCard()
                    self.showAlert(title: "切换仓库失败", message: error.localizedDescription)
                }
            }
        }
    }

    private func searchSourcesInDepot(
        option: AppStateStore.SelectableDepotOption,
        depotSites: [CmsSite]
    ) {
        let query = CspBridge.searchTitleForVideo(effectiveVideoForDisplay)
        guard !query.isEmpty else {
            isDiscoveringSources = false
            refreshRouteControlCard()
            return
        }

        let targetIdentity = WorkAggregationService.extractIdentity(from: effectiveVideoForDisplay)
        let baseVideo = effectiveVideoForDisplay
        let existingKeysInDepot = Set((depotSourcePools[option.id] ?? []).map(\.siteIdentityKey))

        let searchableSites = depotSites.filter { site in
            site.supported
                && site.searchable
                && !site.isBannerNoticeSite
                && !site.isPickerHiddenUtilitySite
                && !site.isDoubanSearchUtilitySite
                && !CspBridge.isGuideOrDirectorySite(site)
                && !CuratedDiscoveryService.isCuratedSite(site)
                && site.isEffectivelyPrivate == store.isPrivacySpaceUnlocked
                && !existingKeysInDepot.contains("\(site.subscriptionId):\(site.key)")
        }

        guard !searchableSites.isEmpty else {
            searchedDepotOptionIds.insert(option.id)
            isDiscoveringSources = false
            refreshRouteControlCard()
            return
        }

        isDiscoveringSources = true
        refreshRouteControlCard()

        let cappedSites = Array(searchableSites.prefix(18))
        let cmsClient = store.cmsClient
        let storage = store.storage
        let targetDepotId = option.id

        depotSearchTask?.cancel()
        depotSearchTask = Task { [weak self] in
            var hasAutoSelectedInDepot = false
            await withTaskGroup(of: (sameWork: [WorkSourceRef], seasons: [DetailSiblingSeasonItem]).self) { group in
                var nextIdx = 0
                let maxConcurrent = 6

                func enqueue() {
                    guard nextIdx < cappedSites.count else { return }
                    let site = cappedSites[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        guard let hits = await Self.searchSiteWithTimeout(
                            site: site,
                            keyword: query,
                            timeoutSeconds: 3.5,
                            cmsClient: cmsClient,
                            storage: storage
                        ) else {
                            return ([], [])
                        }
                        var refs: [WorkSourceRef] = []
                        var seasons: [DetailSiblingSeasonItem] = []
                        for hit in hits {
                            let candId = WorkAggregationService.extractIdentity(from: hit)
                            if WorkAggregationService.isSameWorkIdentity(targetIdentity, candId) {
                                refs.append(WorkSourceRef(site: site, video: hit, identity: candId))
                            } else if let seasonMatch = WorkAggregationService.isSameFranchiseSeasonCandidate(base: baseVideo, candidate: hit),
                                      let sNum = seasonMatch.seasonNumber
                            {
                                seasons.append(DetailSiblingSeasonItem(seasonNumber: sNum, label: seasonMatch.label, site: site, video: hit))
                            }
                        }
                        return (refs, seasons)
                    }
                }

                for _ in 0..<min(maxConcurrent, cappedSites.count) { enqueue() }

                for await batch in group {
                    if Task.isCancelled { break }
                    if !batch.sameWork.isEmpty || !batch.seasons.isEmpty {
                        let shouldAutoSelect = !hasAutoSelectedInDepot
                        let didAutoSelect: Bool = await MainActor.run { [weak self] in
                            guard let self = self, self.selectedDepotOptionId == targetDepotId else { return false }
                            var firstNewHit: WorkSourceRef?
                            for ref in batch.sameWork {
                                guard !Self.isGuidePlaceholderSite(ref.site),
                                      ref.site.isEffectivelyPrivate == self.store.isPrivacySpaceUnlocked
                                else { continue }
                                if self.recordSourceIntoDepotPools(ref, preferredDepotOptionId: targetDepotId, insertAtFront: false),
                                   firstNewHit == nil
                                {
                                    firstNewHit = ref
                                }
                            }
                            if firstNewHit != nil {
                                self.removeGuidePlaceholderSources()
                            }
                            var changedSeasons = false
                            for s in batch.seasons where !self.siblingSeasons.contains(where: { $0.seasonNumber == s.seasonNumber }) {
                                self.siblingSeasons.append(s)
                                changedSeasons = true
                            }
                            if changedSeasons {
                                self.siblingSeasons.sort { $0.seasonNumber < $1.seasonNumber }
                                self.rebuildMultiSeasonBar()
                            }

                            let currentDepotSources = self.sourcesBelongingToSelectedDepot()
                            let activeBelongsToDepot = currentDepotSources.contains(where: { $0.id == self.activeSourceId })
                            if shouldAutoSelect, !activeBelongsToDepot, let bestHit = firstNewHit ?? currentDepotSources.first {
                                self.switchToSource(bestHit)
                                return true
                            } else {
                                self.refreshRouteControlCard()
                                return false
                            }
                        }
                        if didAutoSelect {
                            hasAutoSelectedInDepot = true
                        }
                    }
                    enqueue()
                }
            }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                if !Task.isCancelled {
                    self.searchedDepotOptionIds.insert(targetDepotId)
                }
                if self.selectedDepotOptionId == targetDepotId {
                    self.isDiscoveringSources = false
                    self.refreshRouteControlCard()
                }
            }
        }
    }

    private nonisolated static func searchSiteWithTimeout(
        site: CmsSite,
        keyword: String,
        timeoutSeconds: Double,
        cmsClient: CmsClient,
        storage: IOSStorageManager
    ) async -> [CmsVideo]? {
        try? await marcoWithHardTimeout(
            seconds: max(0.5, timeoutSeconds),
            timeoutError: URLError(.timedOut)
        ) {
            try await cmsClient.search(site: site, keyword: keyword, page: 1, storage: storage)
        }
    }

    private func switchQuickDepot(_ depot: CmsDepot, in subscription: SubscriptionEntry) {
        if let matched = store.allSelectableDepotOptions().first(where: {
            $0.subscriptionId == subscription.id
                && ($0.depot?.url == depot.url || $0.depot?.name == depot.name)
        }) {
            selectDepotOption(matched)
            return
        }
        guard !isSwitchingDepot else { return }
        MarcoHaptics.selection()
        isSwitchingDepot = true
        refreshRouteControlCard()

        let storeRef = store
        depotSwitchTask?.cancel()
        depotSwitchTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                _ = try await marcoWithHardTimeout(
                    seconds: 6.5,
                    timeoutError: MarcoError.networkFailure("切换仓库超时（6.5s），请稍后重试或检查网络。")
                ) {
                    try await storeRef.switchDepot(depot, for: subscription)
                }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isSwitchingDepot = false
                    self.handleMultiDepotUpdated()
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isSwitchingDepot = false
                    self.refreshRouteControlCard()
                    self.showAlert(title: "切换仓库失败", message: error.localizedDescription)
                }
            }
        }
    }

    private func handleMultiDepotUpdated() {
        if let opt = store.activeDepotOption(for: activeSite) ?? store.allSelectableDepotOptions().first(where: { $0.isActive }) {
            selectedDepotOptionId = opt.id
        }
        refreshRouteControlCard()
        if !isLiveRoomDetail && !store.isSimulatorDemoMode {
            discoverAdditionalCrossSiteSourcesInBackground()
        }
    }

    private func switchToSource(_ ref: WorkSourceRef, silent: Bool = false) {
        if !silent {
            MarcoHaptics.selection()
        }
        let cachedDetail = sourceDetailCache[ref.id]
        let nextVideo = cachedDetail ?? ref.video
        let hasReadyLines = !nextVideo.lines.isEmpty

        if ref.id == activeSourceId {
            if !hasReadyLines {
                isLoadingSelectedSourceLines = true
                loadingSourceName = ref.sourceLabel
                refreshRouteControlCard()
                fetchDetailForCurrentSite()
            } else {
                isLoadingSelectedSourceLines = false
                loadingSourceName = nil
                refreshRouteControlCard()
            }
            return
        }

        if nextVideo.poster != video.poster {
            hasLoadedRealPosterImage = false
            currentPosterImage = nil
        }
        activeSourceId = ref.id
        activeSite = ref.site
        video = nextVideo
        isLoadingSelectedSourceLines = !hasReadyLines
        loadingSourceName = hasReadyLines ? nil : ref.sourceLabel
        selectedLineIndex = 0
        hasUserExplicitlySelectedLine = false
        userSelectedLineSnapshot = nil
        detailFetchGeneration += 1
        selectedPage = 0
        focusedVisibleIndex = 0
        loadScrapeOverrides()
        applyLineSortingAndScrape()
        renderAllSections()
        fetchDetailForCurrentSite()
    }

    private func switchToSiblingSeason(_ item: DetailSiblingSeasonItem) {
        guard !(item.video.id == video.id && item.site.key == activeSite.key) else { return }
        MarcoHaptics.selection()
        if item.video.poster != video.poster {
            hasLoadedRealPosterImage = false
            currentPosterImage = nil
        }
        activeSite = item.site
        video = item.video
        let ref = WorkSourceRef(site: item.site, video: item.video, identity: WorkAggregationService.extractIdentity(from: item.video))
        activeSourceId = ref.id
        _ = recordSourceIntoDepotPools(ref, insertAtFront: true)
        isLoadingSelectedSourceLines = item.video.lines.isEmpty
        loadingSourceName = item.video.lines.isEmpty ? ref.sourceLabel : nil
        selectedLineIndex = 0
        hasUserExplicitlySelectedLine = false
        userSelectedLineSnapshot = nil
        detailFetchGeneration += 1
        selectedPage = 0
        focusedVisibleIndex = 0
        episodeMetaByNumber.removeAll()
        loadScrapeOverrides()
        applyLineSortingAndScrape()
        renderAllSections()
        fetchDetailForCurrentSite()
    }

    private func selectLine(at index: Int) {
        guard index >= 0 && index < video.lines.count else { return }
        MarcoHaptics.selection()
        hasUserExplicitlySelectedLine = true
        selectedLineIndex = index
        userSelectedLineSnapshot = SelectedLineSnapshot.capture(from: video.lines, index: index)
        selectedPage = 0
        focusedVisibleIndex = 0
        rebuildEpisodeOrderingForCurrentLine()
        refreshRouteControlCard()
        updateNoticeBanner()
        rebuildMultiSeasonBar()
        renderEpisodesSection()
        renderHeroContent()
        prewarmFocusedEpisode()
    }

    @objc private func handleToggleEpisodeSort() {
        MarcoHaptics.selection()
        isDescending.toggle()
        store.storage.updatePreferences { $0.episodesDescending = isDescending }
        selectedPage = 0
        focusedVisibleIndex = 0
        rebuildEpisodeOrderingForCurrentLine()
        renderEpisodesSection()
        renderHeroContent()
    }

    private func handleToggleFavorite() {
        MarcoHaptics.light()
        MarcoSymbols.bounce(floatingFavoriteGlass.iconView)
        let isPrivateContext = activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        let nowFav = store.storage.toggleFavorite(
            site: activeSite.key,
            video: effectiveVideoForDisplay,
            isPrivateSpace: isPrivateContext
        )
        if isPrivateContext {
            NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        } else {
            store.notifyMutatedPublicData()
        }
        renderFloatingActions()

        if let window = view.window {
            FavoritePostcardFlightOverlay.play(
                in: window,
                video: effectiveVideoForDisplay,
                posterImage: currentPosterImage ?? heroPosterImageView.image,
                isFavorite: nowFav
            )
        }
    }

    private func handleOpenDrivePrioritySheet() {
        MarcoHaptics.selection()
        IOSDrivePrioritySheetViewController.presentSheet(from: self, store: store) { [weak self] in
            guard let self = self else { return }
            self.applyLineSortingAndScrape()
            self.renderAllSections()
        }
    }

    @objc private func handleOpenScrapeSheet() {
        MarcoHaptics.selection()
        let activeLine = currentActiveLine
        SeriesScrapeSheetViewController.presentSheet(
            from: self,
            store: store,
            site: activeSite,
            video: video,
            lineName: activeLine?.name ?? "",
            episodes: activeLine?.episodes ?? []
        ) { [weak self] in
            guard let self = self else { return }
            self.loadScrapeOverrides()
            self.episodeMetaByNumber.removeAll()
            self.rebuildEpisodeOrderingForCurrentLine()
            self.renderAllSections()
            self.triggerAsyncEpisodeMetadataEnrichment()
        }
    }

    private func handleOpenDownloadPicker() {
        MarcoHaptics.selection()
        if activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked {
            showAlert(title: "隐私保护", message: DownloadManager.privacyBlockedMessage)
            return
        }
        guard let line = currentActiveLine, !line.episodes.isEmpty else {
            showAlert(title: "暂无可离线剧集", message: "当前片源暂未返回可供离线缓存的分集线路。")
            return
        }
        let picker = EpisodeDownloadPickerViewController(
            videoTitle: effectiveDisplayTitle,
            lineName: line.name,
            episodes: line.episodes
        ) { [weak self] indices in
            self?.enqueueDownloadEpisodes(indices: indices, in: line)
        }
        let options = MarcoModalOptions(
            detents: [.medium, .large],
            preferredFormSheetSize: CGSize(width: 480, height: 580),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(picker, from: self, options: options)
    }

    private func enqueueDownloadEpisodes(indices: [Int], in line: CmsLine) {
        let validIndices = indices.filter { $0 >= 0 && $0 < line.episodes.count }
        guard !validIndices.isEmpty else { return }

        let targetVideo = effectiveVideoForDisplay
        let targetSite = activeSite
        let isPrivateTask = targetSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        let tasks: [DownloadTask] = validIndices.map { epIdx in
            let ep = line.episodes[epIdx]
            return DownloadTask(
                id: "\(targetSite.key)_\(targetVideo.id)_\(line.id)_\(epIdx)",
                siteKey: targetSite.key,
                siteName: targetSite.name,
                siteApi: targetSite.api,
                siteType: targetSite.type,
                videoId: targetVideo.id,
                title: targetVideo.title,
                poster: targetVideo.poster,
                lineName: line.name,
                episodeName: ep.name,
                episodeIndex: epIdx,
                sourceUrl: ep.url,
                headers: ep.headers,
                sourceSite: targetSite,
                isPrivate: isPrivateTask,
                subscriptionId: targetSite.subscriptionId
            )
        }

        let downloadManager = store.downloadManager
        Task { [weak self] in
            var queuedCount = 0
            for task in tasks {
                let res = await downloadManager.enqueue(task)
                if res.status != .failed { queuedCount += 1 }
            }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                let msg = queuedCount == 1
                    ? "《\(targetVideo.title)》\(line.episodes[validIndices[0]].name) 已加入片库离线下载队列。"
                    : "《\(targetVideo.title)》共 \(queuedCount) 集已加入片库离线下载队列。"
                self.showAlert(title: "已加入离线缓存", message: msg)
            }
        }
    }

    @objc private func handleJumpToSearchForTitle() {
        MarcoHaptics.selection()
        handleActorSelected(effectiveDisplayTitle)
    }

    @objc private func handleOpenConfigCenter() {
        MarcoHaptics.selection()
        ConfigCenterViewController.presentSheet(from: self, store: store)
    }

    @objc private func handleOpenSubscriptionImport() {
        MarcoHaptics.selection()
        AddResourceLibraryViewController.presentSubscriptionImportSheet(from: self, store: store) { [weak self] in
            guard let self = self else { return }
            if self.curatedResolutionFailed {
                self.resolveCuratedOrDoubanAcrossSites()
            } else {
                self.discoverAdditionalCrossSiteSourcesInBackground()
            }
        }
    }

    private func handleActorSelected(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if let custom = onActorSearch {
            custom(trimmed)
        } else if let coordinator = marcoRootCoordinator {
            coordinator.openSearch(withQuery: trimmed)
        } else {
            let searchVC = SearchViewController(store: store, initialQuery: trimmed)
            navigationController?.pushViewController(searchVC, animated: true)
        }
    }

    private func showAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        present(alert, animated: true)
    }

    // MARK: - Scroll Driven Cinema Backdrop Fade & Parallax

    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollView === self.scrollView else { return }
        let offsetY = scrollView.contentOffset.y
        currentDetailScrollY = offsetY
        let fadeProgress = ambientGlowView.updateCinemaBackdropScrollOffset(offsetY)
        updateAtmosphereInkForFadeProgress(fadeProgress)
        applyDetailThreePlaneParallax(
            verticalScrollOffset: isDuoTabletopActive ? 0.0 : offsetY,
            tilt: currentTiltOffset
        )
    }

    // MARK: - Dual-Row Linked Episodes UICollectionViewDataSource & Delegate

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        currentPageEpisodeIndices.count
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let pageIndices = currentPageEpisodeIndices
        guard let line = currentActiveLine, indexPath.item < pageIndices.count else {
            return UICollectionViewCell()
        }
        let origIdx = pageIndices[indexPath.item]
        let ep = line.episodes[origIdx]
        let scraped = scrapedLineResult.infoForOriginalIndex(origIdx)
        let hist = matchingWatchHistory()
        let isWatched = hist?.index == origIdx
        let isFocused = indexPath.item == focusedVisibleIndex

        if collectionView === pillsCollectionView {
            let cell = collectionView.dequeueReusableCell(
                withReuseIdentifier: EpisodeIndexPillCell.reuseIdentifier,
                for: indexPath
            ) as! EpisodeIndexPillCell
            let pillTitle: String
            if let num = scraped?.resolvedEpisodeNumber, num > 0 {
                pillTitle = "\(num)"
            } else {
                pillTitle = ep.name.count <= 6 ? ep.name : "\(origIdx + 1)"
            }
            cell.configure(text: pillTitle, isFocused: isFocused, isWatched: isWatched)
            return cell
        }

        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: EpisodeStillCardCell.reuseIdentifier,
            for: indexPath
        ) as! EpisodeStillCardCell
        let epNum = scraped?.resolvedEpisodeNumber ?? (origIdx + 1)
        let meta = episodeMetaByNumber[epNum]
        let fallbackStill: String? = (!fallbackStillUrls.isEmpty)
            ? fallbackStillUrls[(max(0, epNum - 1)) % fallbackStillUrls.count]
            : nil
        let progress: Double? = (hist?.index == origIdx) ? hist?.progressFraction : nil
        let isPadSingleHorizontal = currentPostureSnapshot().isPad && currentPageEpisodeIndices.count == 1
        cell.configure(
            episode: ep,
            lineName: line.name,
            meta: meta,
            fallbackStillUrl: fallbackStill,
            seriesTitle: effectiveDisplayTitle,
            seriesBackdropFallbackUrl: resolvedSeriesBackdropFallbackUrl,
            headers: activeSite.headers,
            isFocused: isFocused,
            watchProgress: progress,
            isPrivate: activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked,
            isHorizontalSingleCard: isPadSingleHorizontal
        )
        return cell
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        if collectionView === stillsCollectionView {
            let snapshot = currentPostureSnapshot()
            if snapshot.isDuoBook {
                let trailingRect = snapshot.detailTrailingPaneRect.width > 1
                    ? snapshot.detailTrailingPaneRect
                    : snapshot.trailingPaneRect
                let trailingW = trailingRect.width > 1
                    ? trailingRect.width
                    : max(280.0, view.bounds.width * 0.48)
                return duoBookEpisodeCardSize(paneWidth: trailingW, margin: currentHorizontalMargin)
            }
            if snapshot.isPad {
                let containerW = snapshot.bounds.width > 1
                    ? snapshot.bounds.width
                    : max(view.bounds.width, 744.0)
                let usableW = max(320.0, containerW - currentHorizontalMargin * 2.0)
                let isLand = snapshot.posture == .padLandscape || containerW > snapshot.bounds.height
                let metrics = DuoPostureLayoutMath.padDetailEpisodeMetrics(
                    usableWidth: Double(usableW),
                    isLandscape: isLand,
                    episodeCount: currentPageEpisodeIndices.count
                )
                return CGSize(width: CGFloat(metrics.cardWidth), height: CGFloat(metrics.cardHeight))
            }
            if snapshot.isDuoInnerPortrait || snapshot.isDuoInnerLandscape || snapshot.isDuoTabletop {
                let cols = snapshot.isDuoInnerLandscape ? 3 : 2
                let containerW = snapshot.bounds.width > 1
                    ? snapshot.bounds.width
                    : max(view.bounds.width, 620.0)
                return padEpisodeCardSize(containerWidth: containerW, margin: currentHorizontalMargin, columns: cols)
            }
            return CGSize(width: 220, height: 212)
        }
        let pageIndices = currentPageEpisodeIndices
        guard let line = currentActiveLine, indexPath.item < pageIndices.count else {
            return CGSize(width: 54, height: 34)
        }
        let origIdx = pageIndices[indexPath.item]
        let scraped = scrapedLineResult.infoForOriginalIndex(origIdx)
        let text: String
        if let num = scraped?.resolvedEpisodeNumber, num > 0 {
            text = "\(num)"
        } else {
            let name = line.episodes[origIdx].name
            text = name.count <= 6 ? name : "\(origIdx + 1)"
        }
        let measured = (text as NSString).size(withAttributes: [
            .font: EpisodeIndexPillCell.titleFont,
        ]).width
        return CGSize(width: max(54, ceil(measured) + 28), height: 34)
    }

    /// Separated Stage 1 interaction:
    /// - Tapping an episode number pill focuses/scrolls/prewarms ONLY (NEVER enters Stage 2).
    /// - Tapping an episode still card enters Stage 2 (`SplitMiniPlayerViewController`) for that episode.
    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let pageIndices = currentPageEpisodeIndices
        guard indexPath.item < pageIndices.count else { return }
        let origIdx = pageIndices[indexPath.item]

        if collectionView === pillsCollectionView {
            MarcoHaptics.selection()
            focusedVisibleIndex = indexPath.item
            pillsCollectionView.reloadData()
            stillsCollectionView.reloadData()
            pillsCollectionView.layoutIfNeeded()
            stillsCollectionView.layoutIfNeeded()
            if indexPath.item < pillsCollectionView.numberOfItems(inSection: 0) {
                pillsCollectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
            }
            if indexPath.item < stillsCollectionView.numberOfItems(inSection: 0) {
                if stillsCollectionView.isScrollEnabled && !isDuoDualPaneActive {
                    stillsCollectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
                } else if let attrs = stillsCollectionView.layoutAttributesForItem(at: indexPath) {
                    let targetScroll: UIScrollView = isDuoDualPaneActive ? duoTrailingScrollView : scrollView
                    let targetRect = stillsCollectionView.convert(attrs.frame, to: targetScroll)
                    targetScroll.scrollRectToVisible(targetRect.insetBy(dx: 0, dy: -24), animated: true)
                }
            }
            renderHeroContent()
            prewarmFocusedEpisode()
            return
        }

        focusedVisibleIndex = indexPath.item
        pillsCollectionView.reloadData()
        stillsCollectionView.reloadData()
        renderHeroContent()
        let hist = matchingWatchHistory()
        let resumeMs: Int64 = (hist?.index == origIdx) ? Int64(max(0, hist?.resumePosition ?? 0)) : 0
        enterStage2MiniPlayer(episodeIndex: origIdx, startPositionMs: resumeMs, animated: true)
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        syncPillFocusFromStillsScroll(scrollView)
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            syncPillFocusFromStillsScroll(scrollView)
        }
    }

    private func syncPillFocusFromStillsScroll(_ targetScroll: UIScrollView) {
        guard targetScroll === stillsCollectionView,
              stillsCollectionView.isScrollEnabled,
              !isDuoDualPaneActive
        else { return }
        let centerPoint = CGPoint(
            x: stillsCollectionView.contentOffset.x + stillsCollectionView.bounds.width * 0.35,
            y: stillsCollectionView.bounds.midY
        )
        guard let indexPath = stillsCollectionView.indexPathForItem(at: centerPoint),
              indexPath.item != focusedVisibleIndex,
              indexPath.item < currentPageEpisodeIndices.count
        else { return }
        focusedVisibleIndex = indexPath.item
        pillsCollectionView.reloadData()
        if indexPath.item < pillsCollectionView.numberOfItems(inSection: 0) {
            pillsCollectionView.scrollToItem(at: indexPath, at: .centeredHorizontally, animated: true)
        }
        renderHeroContent()
        prewarmFocusedEpisode()
    }

    // MARK: - MarcoVerticalDockContextActionHandler

    public var verticalDockSupportsFavorite: Bool {
        true
    }

    public var verticalDockIsFavorited: Bool {
        let isPrivateContext = activeSite.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        return store.storage.isFavorite(
            site: activeSite.key,
            id: video.id,
            isPrivateSpace: isPrivateContext
        )
    }

    public var verticalDockSupportsDownload: Bool {
        true
    }

    public func verticalDockDidTapFavorite() {
        handleToggleFavorite()
    }

    public func verticalDockDidTapDownload() {
        handleOpenDownloadPicker()
    }

    public func verticalDockOverflowMenuActions() -> [UIAction] {
        let routeAction = UIAction(
            title: "切换片源/线路",
            image: MarcoSymbols.image("slider.horizontal.3", pointSize: 15, weight: .medium)
        ) { [weak self] _ in
            self?.handleVerticalDockFocusRouteSelector()
        }
        let scrapeAction = UIAction(
            title: "刮削匹配",
            image: MarcoSymbols.image("sparkles", pointSize: 15, weight: .medium)
        ) { [weak self] _ in
            self?.handleOpenScrapeSheet()
        }
        let refreshAction = UIAction(
            title: "刷新详情",
            image: MarcoSymbols.image("arrow.clockwise", pointSize: 15, weight: .medium)
        ) { [weak self] _ in
            self?.handleVerticalDockRefreshDetail()
        }
        return [routeAction, scrapeAction, refreshAction]
    }

    private func handleVerticalDockFocusRouteSelector() {
        MarcoHaptics.selection()
        let targetSegment: PlaybackRouteControlCardView.Segment = video.lines.isEmpty ? .source : .line
        if routeControlCard.activeExpandedSegmentForTesting != targetSegment {
            routeControlCard.toggleSegmentForTesting(targetSegment)
        }
        if let routeWrapper = routeCardWrapper {
            let targetScroll: UIScrollView = isDuoDualPaneActive ? duoTrailingScrollView : scrollView
            targetScroll.layoutIfNeeded()
            let rect = routeWrapper.convert(routeWrapper.bounds, to: targetScroll)
            targetScroll.scrollRectToVisible(rect.insetBy(dx: 0, dy: -24), animated: true)
        }
    }

    private func handleVerticalDockRefreshDetail() {
        MarcoHaptics.selection()
        sourceDetailCache.removeValue(forKey: activeSourceId)
        isLoadingSelectedSourceLines = true
        loadingSourceName = activeSite.name
        refreshRouteControlCard()
        fetchDetailForCurrentSite()
    }
}
