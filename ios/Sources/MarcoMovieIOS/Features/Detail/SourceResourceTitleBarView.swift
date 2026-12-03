// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Liquid Glass Raw Source Resource Title & Specs Info Bar

import UIKit

/// Sleek Liquid Glass info bar displaying the currently selected source & line's original UNTRIMMED
/// raw resource title and technical specs, positioned directly between `PlaybackRouteControlCardView`
/// and the Episodes section on Stage 1 (`VideoDetailViewController`) and Stage 2 (`SplitMiniPlayerViewController`).
///
/// Long-pressing anywhere on the bar copies the full raw resource title to `UIPasteboard.general.string`,
/// fires selection haptics, and briefly flips the leading badge to `"已复制"` for 1.4 seconds.
public final class SourceResourceTitleBarView: UIView, UIPointerInteractionDelegate {
    private static let defaultBadgeTitle = "片源名称"
    private static let copiedBadgeTitle = "已复制"
    private static let copiedFeedbackDuration: TimeInterval = 1.4

    private let glassSurface = MarcoGlassSurfaceView(style: .ultraThin, cornerRadius: 14, isInteractive: true)
    private let contentRow = UIStackView()

    private let badgeContainer = UIView()
    private let badgeRow = UIStackView()
    private let badgeIconView = UIImageView()
    private let badgeLabel = UILabel()

    private let resourceLabel = UILabel()
    private let copyHintIconView = UIImageView()

    private var rawCopyableText: String = ""
    private var isShowingCopiedFeedback = false
    private var isOverCinemaBackdrop = false
    private var copyFeedbackGeneration: UInt64 = 0
    private var copyResetWorkItem: DispatchWorkItem?

    public var displayedResourceTextForTesting: String {
        resourceLabel.text ?? ""
    }

    public var rawCopyableTextForTesting: String {
        rawCopyableText
    }

    public var badgeTextForTesting: String {
        badgeLabel.text ?? ""
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        copyResetWorkItem?.cancel()
    }

    private func setup() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)

        contentRow.translatesAutoresizingMaskIntoConstraints = false
        contentRow.axis = .horizontal
        contentRow.alignment = .center
        contentRow.spacing = 9
        glassSurface.contentView.addSubview(contentRow)

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.layer.cornerCurve = .continuous
        badgeContainer.clipsToBounds = true
        badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeRow.translatesAutoresizingMaskIntoConstraints = false
        badgeRow.axis = .horizontal
        badgeRow.alignment = .center
        badgeRow.spacing = 4
        badgeContainer.addSubview(badgeRow)

        badgeIconView.translatesAutoresizingMaskIntoConstraints = false
        badgeIconView.contentMode = .scaleAspectFit
        badgeIconView.image = MarcoSymbols.image("tag.fill", pointSize: 9.5, weight: .semibold)?
            .withRenderingMode(.alwaysTemplate)
        badgeIconView.setContentHuggingPriority(.required, for: .horizontal)
        badgeIconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = MarcoTypography.badge
        badgeLabel.adjustsFontForContentSizeCategory = true
        badgeLabel.text = Self.defaultBadgeTitle
        badgeLabel.numberOfLines = 1
        badgeLabel.setContentHuggingPriority(.required, for: .horizontal)
        badgeLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeRow.addArrangedSubview(badgeIconView)
        badgeRow.addArrangedSubview(badgeLabel)

        resourceLabel.translatesAutoresizingMaskIntoConstraints = false
        resourceLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
            for: .systemFont(ofSize: 12.5, weight: .medium),
            maximumPointSize: 16.0
        )
        resourceLabel.adjustsFontForContentSizeCategory = true
        resourceLabel.numberOfLines = 2
        resourceLabel.lineBreakMode = .byTruncatingTail
        resourceLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        copyHintIconView.translatesAutoresizingMaskIntoConstraints = false
        copyHintIconView.contentMode = .scaleAspectFit
        copyHintIconView.image = MarcoSymbols.image("doc.on.doc", pointSize: 12.0, weight: .medium)?
            .withRenderingMode(.alwaysTemplate)
        copyHintIconView.setContentHuggingPriority(.required, for: .horizontal)
        copyHintIconView.setContentCompressionResistancePriority(.required, for: .horizontal)

        contentRow.addArrangedSubview(badgeContainer)
        contentRow.addArrangedSubview(resourceLabel)
        contentRow.addArrangedSubview(copyHintIconView)

        NSLayoutConstraint.activate([
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),

            contentRow.topAnchor.constraint(equalTo: glassSurface.contentView.topAnchor, constant: 9),
            contentRow.bottomAnchor.constraint(equalTo: glassSurface.contentView.bottomAnchor, constant: -9),
            contentRow.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor, constant: 11),
            contentRow.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor, constant: -11),

            badgeContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            badgeRow.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 3),
            badgeRow.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -3),
            badgeRow.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 8),
            badgeRow.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -8),

            badgeIconView.widthAnchor.constraint(equalToConstant: 10),
            badgeIconView.heightAnchor.constraint(equalToConstant: 10),

            copyHintIconView.widthAnchor.constraint(equalToConstant: 14),
            copyHintIconView.heightAnchor.constraint(equalToConstant: 14),
        ])

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.42
        addGestureRecognizer(longPress)
        addInteraction(UIPointerInteraction(delegate: self))

        isUserInteractionEnabled = true
        isAccessibilityElement = true
        accessibilityTraits = .staticText
        accessibilityHint = "长按复制完整原始片源名称"

        applyThemeColors()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let capsuleRadius = badgeContainer.bounds.height * 0.5
        if capsuleRadius > 0, abs(badgeContainer.layer.cornerRadius - capsuleRadius) > 0.25 {
            badgeContainer.layer.cornerRadius = capsuleRadius
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            applyThemeColors()
        }
    }

    /// Configures the bar with the original UNTRIMMED raw resource title and optional active line/source/spec details.
    public func configure(
        rawTitle: String,
        lineName: String? = nil,
        sourceName: String? = nil,
        specNote: String? = nil
    ) {
        let trimmedRaw = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedLine = lineName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedSpec = specNote?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedSource = sourceName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        var parts: [String] = []
        var loweredJoined = ""

        func appendIfDistinct(_ candidate: String) {
            guard !candidate.isEmpty else { return }
            let lowerCand = candidate.lowercased()
            if parts.isEmpty {
                parts.append(candidate)
                loweredJoined = lowerCand
                return
            }
            if loweredJoined.contains(lowerCand) {
                return
            }
            parts.append(candidate)
            loweredJoined += " " + lowerCand
        }

        appendIfDistinct(trimmedRaw)
        appendIfDistinct(trimmedLine)
        appendIfDistinct(trimmedSpec)
        appendIfDistinct(trimmedSource)

        let displayText = parts.joined(separator: " · ")
        resourceLabel.text = displayText
        rawCopyableText = trimmedRaw.isEmpty ? displayText : trimmedRaw

        accessibilityLabel = displayText.isEmpty
            ? Self.defaultBadgeTitle
            : "\(Self.defaultBadgeTitle)：\(displayText)"
    }

    /// Adapts surface and typography polarity when floated over a dark Stage 1 cinema backdrop vs native canvas.
    public func applyOverCinemaBackdrop(_ overBackdrop: Bool) {
        guard isOverCinemaBackdrop != overBackdrop else { return }
        isOverCinemaBackdrop = overBackdrop
        glassSurface.overrideUserInterfaceStyle = overBackdrop ? .dark : .unspecified
        applyThemeColors()
    }

    /// Copies the full raw resource title to the system pasteboard and displays the 1.4s `"已复制"` badge state.
    public func triggerCopyRawTitleForTesting() {
        performCopyRawTitle()
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        performCopyRawTitle()
    }

    private func performCopyRawTitle() {
        let copyText = rawCopyableText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !copyText.isEmpty else { return }

        UIPasteboard.general.string = copyText
        MarcoHaptics.selection()

        copyResetWorkItem?.cancel()
        copyFeedbackGeneration &+= 1
        let expectedGen = copyFeedbackGeneration
        isShowingCopiedFeedback = true

        badgeLabel.text = Self.copiedBadgeTitle
        badgeIconView.image = MarcoSymbols.image("checkmark", pointSize: 9.5, weight: .bold)?
            .withRenderingMode(.alwaysTemplate)
        copyHintIconView.image = MarcoSymbols.image("checkmark", pointSize: 12.0, weight: .bold)?
            .withRenderingMode(.alwaysTemplate)
        applyThemeColors()

        let resetItem = DispatchWorkItem { [weak self] in
            guard let self = self, self.copyFeedbackGeneration == expectedGen else { return }
            self.isShowingCopiedFeedback = false
            self.badgeLabel.text = Self.defaultBadgeTitle
            self.badgeIconView.image = MarcoSymbols.image("tag.fill", pointSize: 9.5, weight: .semibold)?
                .withRenderingMode(.alwaysTemplate)
            self.copyHintIconView.image = MarcoSymbols.image("doc.on.doc", pointSize: 12.0, weight: .medium)?
                .withRenderingMode(.alwaysTemplate)
            self.applyThemeColors()
        }
        copyResetWorkItem = resetItem
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.copiedFeedbackDuration, execute: resetItem)
    }

    private func applyThemeColors() {
        let resolvedTraits = isOverCinemaBackdrop
            ? UITraitCollection(userInterfaceStyle: .dark)
            : traitCollection
        let accentColor = MarcoColors.accentTint.resolvedColor(with: resolvedTraits)
        let successColor = MarcoColors.success.resolvedColor(with: resolvedTraits)

        if isShowingCopiedFeedback {
            badgeContainer.backgroundColor = successColor.withAlphaComponent(isOverCinemaBackdrop ? 0.28 : 0.16)
            badgeLabel.textColor = successColor
            badgeIconView.tintColor = successColor
            copyHintIconView.tintColor = successColor
        } else {
            badgeContainer.backgroundColor = isOverCinemaBackdrop
                ? UIColor.white.withAlphaComponent(0.14)
                : accentColor.withAlphaComponent(0.13)
            let badgeInk: UIColor = isOverCinemaBackdrop
                ? UIColor.white.withAlphaComponent(0.92)
                : accentColor
            badgeLabel.textColor = badgeInk
            badgeIconView.tintColor = badgeInk
            copyHintIconView.tintColor = isOverCinemaBackdrop
                ? UIColor.white.withAlphaComponent(0.56)
                : MarcoColors.tertiaryText.resolvedColor(with: resolvedTraits)
        }

        resourceLabel.textColor = isOverCinemaBackdrop
            ? UIColor.white.withAlphaComponent(0.90)
            : MarcoColors.primaryText.resolvedColor(with: resolvedTraits)
    }

    public func pointerInteraction(
        _ interaction: UIPointerInteraction,
        styleFor region: UIPointerRegion
    ) -> UIPointerStyle? {
        UIPointerStyle(effect: .highlight(UITargetedPreview(view: glassSurface)))
    }
}
