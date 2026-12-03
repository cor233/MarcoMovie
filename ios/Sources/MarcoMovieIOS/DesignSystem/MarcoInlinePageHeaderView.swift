// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Compact Single-Row Inline Page Header with Liquid Glass Action Capsules

import UIKit

// MARK: - Liquid Glass Inline Header Action Button

/// Compact 36pt tall translucent capsule/circle action control built on `MarcoGlassSurfaceView`
/// supporting direct tap actions, spinner loading state, and native iOS 14+ `UIMenu` popovers.
private final class MarcoInlineHeaderActionButton: UIView, UIPointerInteractionDelegate {
    private let glassSurface = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let contentStack = UIStackView()
    private let iconImageView = UIImageView()
    private let spinnerView = UIActivityIndicatorView(style: .medium)
    private let titleLabel = UILabel()
    private let hitButton = UIButton(type: .system)

    private let symbolName: String?
    private let titleText: String?
    private let showsSpinner: Bool
    private let customTintColor: UIColor?
    private let tapHandler: (() -> Void)?

    init(
        symbol: String?,
        title: String?,
        showsSpinner: Bool,
        accessibilityLabel: String,
        tintColor: UIColor?,
        menu: UIMenu?,
        action: (() -> Void)?
    ) {
        self.symbolName = symbol
        let trimmedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.titleText = (trimmedTitle?.isEmpty == false) ? trimmedTitle : nil
        self.showsSpinner = showsSpinner
        self.customTintColor = tintColor
        self.tapHandler = action
        super.init(frame: .zero)
        setup(accessibilityLabel: accessibilityLabel, menu: menu)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var isIconOnly: Bool {
        titleText == nil
    }

    private func setup(accessibilityLabel: String, menu: UIMenu?) {
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        setContentHuggingPriority(.required, for: .horizontal)
        setContentCompressionResistancePriority(.required, for: .horizontal)
        addInteraction(UIPointerInteraction(delegate: self))

        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .horizontal
        contentStack.spacing = 5
        contentStack.alignment = .center
        contentStack.isUserInteractionEnabled = false
        glassSurface.contentView.addSubview(contentStack)

        if showsSpinner {
            spinnerView.translatesAutoresizingMaskIntoConstraints = false
            spinnerView.hidesWhenStopped = false
            spinnerView.transform = CGAffineTransform(scaleX: 0.82, y: 0.82)
            spinnerView.startAnimating()
            contentStack.addArrangedSubview(spinnerView)
        } else if symbolName != nil {
            iconImageView.translatesAutoresizingMaskIntoConstraints = false
            iconImageView.contentMode = .scaleAspectFit
            iconImageView.setContentHuggingPriority(.required, for: .horizontal)
            iconImageView.setContentCompressionResistancePriority(.required, for: .horizontal)
            contentStack.addArrangedSubview(iconImageView)
        }

        if let text = titleText {
            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            titleLabel.text = text
            titleLabel.font = UIFontMetrics(forTextStyle: .footnote).scaledFont(
                for: UIFont.systemFont(ofSize: 13, weight: .semibold),
                maximumPointSize: 16
            )
            titleLabel.adjustsFontForContentSizeCategory = true
            titleLabel.numberOfLines = 1
            titleLabel.lineBreakMode = .byClipping
            titleLabel.setContentHuggingPriority(.required, for: .horizontal)
            titleLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
            contentStack.addArrangedSubview(titleLabel)
        }

        hitButton.translatesAutoresizingMaskIntoConstraints = false
        hitButton.backgroundColor = .clear
        hitButton.accessibilityLabel = accessibilityLabel
        hitButton.accessibilityTraits = .button
        hitButton.isExclusiveTouch = true

        if let menu = menu {
            hitButton.menu = menu
            hitButton.showsMenuAsPrimaryAction = true
            if #available(iOS 16.0, *) {
                hitButton.preferredMenuElementOrder = .fixed
            }
        } else if tapHandler != nil {
            hitButton.addTarget(self, action: #selector(handleTouchUpInside), for: .touchUpInside)
        }
        hitButton.addTarget(self, action: #selector(handlePressDown), for: [.touchDown, .touchDragEnter])
        hitButton.addTarget(self, action: #selector(handlePressUp), for: [.touchUpInside, .touchUpOutside, .touchCancel, .touchDragExit])
        glassSurface.contentView.addSubview(hitButton)

        let horizontalPad: CGFloat = isIconOnly ? 0 : 12
        var constraints: [NSLayoutConstraint] = [
            heightAnchor.constraint(equalToConstant: 36),
            widthAnchor.constraint(greaterThanOrEqualToConstant: 36),

            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor),

            contentStack.centerYAnchor.constraint(equalTo: glassSurface.contentView.centerYAnchor),
            contentStack.centerXAnchor.constraint(equalTo: glassSurface.contentView.centerXAnchor),

            hitButton.topAnchor.constraint(equalTo: glassSurface.contentView.topAnchor),
            hitButton.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor),
            hitButton.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor),
            hitButton.bottomAnchor.constraint(equalTo: glassSurface.contentView.bottomAnchor),
        ]

        if isIconOnly {
            constraints.append(widthAnchor.constraint(equalToConstant: 36))
        } else {
            constraints.append(contentsOf: [
                contentStack.leadingAnchor.constraint(equalTo: glassSurface.contentView.leadingAnchor, constant: horizontalPad),
                contentStack.trailingAnchor.constraint(equalTo: glassSurface.contentView.trailingAnchor, constant: -horizontalPad),
            ])
        }

        NSLayoutConstraint.activate(constraints)
        refreshColors()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshColors()
        }
    }

    private func refreshColors() {
        let resolvedTint = customTintColor ?? MarcoColors.primaryText
        if showsSpinner {
            spinnerView.color = resolvedTint
        } else if let symbol = symbolName {
            let ptSize: CGFloat = isIconOnly ? 16 : 13.5
            iconImageView.image = MarcoSymbols.image(
                symbol,
                pointSize: ptSize,
                weight: .semibold,
                hierarchicalColor: resolvedTint
            )
            iconImageView.tintColor = resolvedTint
        }
        titleLabel.textColor = resolvedTint
    }

    @objc private func handlePressDown() {
        guard !UIAccessibility.isReduceMotionEnabled else {
            alpha = 0.78
            return
        }
        UIView.animate(
            withDuration: 0.12,
            delay: 0,
            usingSpringWithDamping: 0.80,
            initialSpringVelocity: 0.3,
            options: [.allowUserInteraction, .beginFromCurrentState],
            animations: {
                self.transform = CGAffineTransform(scaleX: 0.94, y: 0.94)
                self.alpha = 0.86
            }
        )
    }

    @objc private func handlePressUp() {
        guard !UIAccessibility.isReduceMotionEnabled else {
            alpha = 1.0
            return
        }
        UIView.animate(
            withDuration: 0.24,
            delay: 0,
            usingSpringWithDamping: 0.76,
            initialSpringVelocity: 0.3,
            options: [.allowUserInteraction, .beginFromCurrentState],
            animations: {
                self.transform = .identity
                self.alpha = 1.0
            }
        )
    }

    @objc private func handleTouchUpInside() {
        tapHandler?()
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: self)))
    }
}

// MARK: - Compact Single-Row Inline Page Header

/// Compact single-row inline page title header replacing tall `prefersLargeTitles` navigation bars
/// on iPhone root tabs (`Live`, `Library`, `Settings`), pairing a crisp 28pt bold title with
/// trailing `MarcoGlassContainerView` Liquid Glass action capsules.
public final class MarcoInlinePageHeaderView: UIView {
    private let titleLabel = UILabel()
    private let trailingContainer = MarcoGlassContainerView(spacing: 8)
    private let trailingStack = UIStackView()

    private var titleTrailingToContainerConstraint: NSLayoutConstraint?
    private var titleTrailingToSelfConstraint: NSLayoutConstraint?

    public var titleLabelForTesting: UILabel { titleLabel }

    public init(title: String) {
        super.init(frame: .zero)
        setup(title: title)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup(title: String) {
        translatesAutoresizingMaskIntoConstraints = false
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = title
        titleLabel.font = UIFontMetrics(forTextStyle: .title1).scaledFont(
            for: .systemFont(ofSize: 28, weight: .bold),
            maximumPointSize: 33
        )
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.accessibilityTraits = .header
        titleLabel.accessibilityIdentifier = "marco.inline_header.title"
        titleLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(titleLabel)

        trailingContainer.translatesAutoresizingMaskIntoConstraints = false
        trailingContainer.isHidden = true
        trailingContainer.setContentHuggingPriority(.required, for: .horizontal)
        trailingContainer.setContentCompressionResistancePriority(.required, for: .horizontal)
        addSubview(trailingContainer)

        trailingStack.translatesAutoresizingMaskIntoConstraints = false
        trailingStack.axis = .horizontal
        trailingStack.spacing = 8
        trailingStack.alignment = .center
        trailingStack.distribution = .fill
        trailingStack.setContentHuggingPriority(.required, for: .horizontal)
        trailingStack.setContentCompressionResistancePriority(.required, for: .horizontal)
        trailingContainer.contentView.addSubview(trailingStack)

        let preferredHeight = heightAnchor.constraint(equalToConstant: 44)
        preferredHeight.priority = .defaultHigh

        let trailingToContainer = titleLabel.trailingAnchor.constraint(
            lessThanOrEqualTo: trailingContainer.leadingAnchor,
            constant: -12
        )
        let trailingToSelf = titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
        titleTrailingToContainerConstraint = trailingToContainer
        titleTrailingToSelfConstraint = trailingToSelf

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            preferredHeight,

            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
            titleLabel.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            titleLabel.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            trailingToSelf,

            trailingContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingContainer.centerYAnchor.constraint(equalTo: centerYAnchor),
            trailingContainer.topAnchor.constraint(greaterThanOrEqualTo: topAnchor),
            trailingContainer.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),

            trailingStack.topAnchor.constraint(equalTo: trailingContainer.contentView.topAnchor),
            trailingStack.leadingAnchor.constraint(equalTo: trailingContainer.contentView.leadingAnchor),
            trailingStack.trailingAnchor.constraint(equalTo: trailingContainer.contentView.trailingAnchor),
            trailingStack.bottomAnchor.constraint(equalTo: trailingContainer.contentView.bottomAnchor),
        ])
    }

    public func setTitle(_ title: String) {
        titleLabel.text = title
    }

    public func setTrailingViews(_ views: [UIView]) {
        for existing in trailingStack.arrangedSubviews {
            trailingStack.removeArrangedSubview(existing)
            existing.removeFromSuperview()
        }
        for view in views {
            trailingStack.addArrangedSubview(view)
        }
        let hasViews = !views.isEmpty
        trailingContainer.isHidden = !hasViews
        titleTrailingToContainerConstraint?.isActive = hasViews
        titleTrailingToSelfConstraint?.isActive = !hasViews
    }

    /// Builds a 36pt tall Liquid Glass capsule (when `title` is provided) or circle (icon-only)
    /// header button supporting direct tap handlers and native iOS 14+ `UIMenu` popovers.
    public static func makeGlassActionButton(
        symbol: String,
        title: String? = nil,
        accessibilityLabel: String,
        tintColor: UIColor? = nil,
        menu: UIMenu? = nil,
        action: (() -> Void)? = nil
    ) -> UIView {
        MarcoInlineHeaderActionButton(
            symbol: symbol,
            title: title,
            showsSpinner: false,
            accessibilityLabel: accessibilityLabel,
            tintColor: tintColor,
            menu: menu,
            action: action
        )
    }

    /// Builds a 36pt tall circular Liquid Glass activity-indicator button for active in-flight tasks.
    public static func makeGlassSpinnerButton(
        accessibilityLabel: String,
        tintColor: UIColor? = nil,
        action: (() -> Void)? = nil
    ) -> UIView {
        MarcoInlineHeaderActionButton(
            symbol: nil,
            title: nil,
            showsSpinner: true,
            accessibilityLabel: accessibilityLabel,
            tintColor: tintColor,
            menu: nil,
            action: action
        )
    }
}
