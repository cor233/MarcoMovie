// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Non-Button Brand Header with Silent 5-Tap Privacy Gesture & Unlocked Exit Pill

import MarcoIOSCore
import UIKit

private final class ExpandedTapLogoContainerView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let minDimension: CGFloat = 44.0
        let dx = max(0.0, (minDimension - bounds.width) * 0.5)
        let dy = max(0.0, (minDimension - bounds.height) * 0.5)
        return bounds.insetBy(dx: -dx, dy: -dy).contains(point)
    }
}

/// Renders the official horizontal `BrandHorizontalDark` / `BrandHorizontalLight` brand lockup
/// (with `BrandLogoMark` icon-only fallback) strictly without any button chrome, backdrop, border,
/// pointer lift, or press-highlight feedback.
///
/// Taps 1..4 on the logo produce zero visual or haptic feedback; the 5th tap within 1.8s triggers
/// `AppStateStore.shared.recordLogoTap(from:)` to unlock/lock Privacy Space via PIN / Biometrics.
/// When Privacy Space is unlocked, an adjacent violet gradient pill (`隐私 · 退出`) appears to the right.
public final class MarcoBrandHeaderView: UIView {
    public var forceLightInk: Bool = false {
        didSet {
            if oldValue != forceLightInk {
                applyInkAppearance()
            }
        }
    }

    public var compact: Bool = false {
        didSet {
            if oldValue != compact {
                applySizeMetrics()
                refreshState()
            }
        }
    }

    /// Optional override to hide the horizontal wordmark lockup and show icon-only `BrandLogoMark`.
    public var showsWordmark: Bool = true {
        didSet {
            if oldValue != showsWordmark {
                refreshState()
            }
        }
    }

    public weak var presenter: UIViewController?
    public var onExitPrivacyTapped: (() -> Void)?

    // MARK: - Testing Hooks

    public var usesOfficialBrandLockupForTesting: Bool {
        !brandLockupImageView.isHidden && brandLockupImageView.image != nil
    }

    public var activeBrandAssetNameForTesting: String {
        activeBrandAssetName
    }

    public var brandLockupImageSizeForTesting: CGSize {
        if !brandLockupImageView.isHidden, let image = brandLockupImageView.image {
            return image.size
        }
        return logoImageView.image?.size ?? .zero
    }

    public var renderedLockupHeightForTesting: CGFloat {
        if !brandLockupImageView.isHidden {
            return max(brandLockupImageView.bounds.height, brandLockupHeightConstraint.constant)
        }
        return max(logoImageView.bounds.height, logoHeightConstraint.constant)
    }

    private let rootStack = UIStackView()
    private let logoContainer = ExpandedTapLogoContainerView()
    private let logoStack = UIStackView()
    private let brandLockupImageView = UIImageView()
    private let logoImageView = UIImageView()

    private let privacyPillView = UIView()
    private let privacyGradientLayer = CAGradientLayer()
    private let privacyStack = UIStackView()
    private let privacyIconView = UIImageView()
    private let privacyLabel = UILabel()

    private var brandLockupWidthConstraint: NSLayoutConstraint!
    private var brandLockupHeightConstraint: NSLayoutConstraint!
    private var logoWidthConstraint: NSLayoutConstraint!
    private var logoHeightConstraint: NSLayoutConstraint!
    private var activeBrandAssetName: String = "BrandLogoMark"

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
        observeNotifications()
        applySizeMetrics()
        refreshState()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        if super.point(inside: point, with: event) {
            return true
        }
        guard !logoContainer.isHidden, logoContainer.alpha > 0.01 else { return false }
        let pointInLogo = convert(point, to: logoContainer)
        return logoContainer.point(inside: pointInLogo, with: event)
    }

    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let hit = super.hitTest(point, with: event) {
            return hit
        }
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01,
              !logoContainer.isHidden, logoContainer.alpha > 0.01
        else {
            return nil
        }
        let pointInLogo = convert(point, to: logoContainer)
        if logoContainer.point(inside: pointInLogo, with: event) {
            return logoContainer
        }
        return nil
    }

    private func setupHierarchy() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        accessibilityIdentifier = "marco.brand.header"

        rootStack.translatesAutoresizingMaskIntoConstraints = false
        rootStack.axis = .horizontal
        rootStack.spacing = 8
        rootStack.alignment = .center
        rootStack.clipsToBounds = false
        addSubview(rootStack)

        // Static non-button logo container: strictly NO backdrop, NO border, NO UIButton, NO pointer lift.
        logoContainer.translatesAutoresizingMaskIntoConstraints = false
        logoContainer.backgroundColor = .clear
        logoContainer.isOpaque = false
        logoContainer.clipsToBounds = false
        logoContainer.layer.borderWidth = 0
        logoContainer.isUserInteractionEnabled = true
        logoContainer.isAccessibilityElement = true
        logoContainer.accessibilityTraits = [.header, .staticText]
        logoContainer.accessibilityLabel = "Marco Movie"
        logoContainer.accessibilityIdentifier = "marco.brand.logo"

        let silentTap = UITapGestureRecognizer(target: self, action: #selector(handleSilentLogoTap))
        silentTap.cancelsTouchesInView = false
        logoContainer.addGestureRecognizer(silentTap)

        logoStack.translatesAutoresizingMaskIntoConstraints = false
        logoStack.axis = .horizontal
        logoStack.spacing = 0
        logoStack.alignment = .center
        logoStack.clipsToBounds = false
        logoStack.isUserInteractionEnabled = false
        logoContainer.addSubview(logoStack)

        brandLockupImageView.translatesAutoresizingMaskIntoConstraints = false
        brandLockupImageView.contentMode = .scaleAspectFit
        brandLockupImageView.clipsToBounds = false
        brandLockupImageView.isUserInteractionEnabled = false
        brandLockupWidthConstraint = brandLockupImageView.widthAnchor.constraint(equalToConstant: 193)
        brandLockupWidthConstraint.priority = .defaultHigh
        brandLockupHeightConstraint = brandLockupImageView.heightAnchor.constraint(equalToConstant: 42)
        brandLockupHeightConstraint.priority = .defaultHigh

        logoImageView.translatesAutoresizingMaskIntoConstraints = false
        logoImageView.image = UIImage(named: "BrandLogoMark")?.withRenderingMode(.alwaysOriginal)
            ?? MarcoSymbols.image("film.fill", pointSize: 28, weight: .semibold, hierarchicalColor: MarcoColors.accentTint)
        logoImageView.contentMode = .scaleAspectFit
        logoImageView.clipsToBounds = false
        logoImageView.isUserInteractionEnabled = false
        logoImageView.isHidden = true
        logoWidthConstraint = logoImageView.widthAnchor.constraint(equalToConstant: 44)
        logoHeightConstraint = logoImageView.heightAnchor.constraint(equalToConstant: 44)

        logoStack.addArrangedSubview(brandLockupImageView)
        logoStack.addArrangedSubview(logoImageView)

        // Privacy Space unlocked exit pill (#7C3AED -> #4F46E5) — hidden unless unlocked.
        privacyPillView.translatesAutoresizingMaskIntoConstraints = false
        privacyPillView.isHidden = true
        privacyPillView.clipsToBounds = true
        privacyPillView.layer.cornerCurve = .continuous
        privacyPillView.layer.borderColor = UIColor(red: 0.769, green: 0.710, blue: 0.992, alpha: 0.53).cgColor
        privacyPillView.layer.borderWidth = 0.6
        privacyPillView.isUserInteractionEnabled = true
        privacyPillView.isAccessibilityElement = true
        privacyPillView.accessibilityTraits = .button
        privacyPillView.accessibilityLabel = "退出隐私空间"
        privacyPillView.accessibilityIdentifier = "marco.brand.exit_privacy"

        privacyGradientLayer.colors = [
            UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 1.0).cgColor, // #7C3AED
            UIColor(red: 0.310, green: 0.275, blue: 0.898, alpha: 1.0).cgColor, // #4F46E5
        ]
        privacyGradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        privacyGradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        privacyPillView.layer.insertSublayer(privacyGradientLayer, at: 0)

        let exitTap = UITapGestureRecognizer(target: self, action: #selector(handleExitPrivacyTap))
        privacyPillView.addGestureRecognizer(exitTap)

        privacyStack.translatesAutoresizingMaskIntoConstraints = false
        privacyStack.axis = .horizontal
        privacyStack.spacing = 4
        privacyStack.alignment = .center
        privacyStack.isUserInteractionEnabled = false
        privacyPillView.addSubview(privacyStack)

        privacyIconView.translatesAutoresizingMaskIntoConstraints = false
        privacyIconView.image = MarcoSymbols.image(
            "eye.slash.fill",
            pointSize: 11.5,
            weight: .semibold,
            hierarchicalColor: .white
        )
        privacyIconView.contentMode = .scaleAspectFit
        privacyIconView.tintColor = .white

        privacyLabel.translatesAutoresizingMaskIntoConstraints = false
        privacyLabel.text = "隐私 · 退出"
        privacyLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .bold)
        privacyLabel.textColor = .white
        privacyLabel.numberOfLines = 1

        privacyStack.addArrangedSubview(privacyIconView)
        privacyStack.addArrangedSubview(privacyLabel)

        rootStack.addArrangedSubview(logoContainer)
        rootStack.addArrangedSubview(privacyPillView)

        let aspectLock = brandLockupImageView.widthAnchor.constraint(
            equalTo: brandLockupImageView.heightAnchor,
            multiplier: 4.6
        )
        aspectLock.priority = .required

        NSLayoutConstraint.activate([
            rootStack.topAnchor.constraint(equalTo: topAnchor),
            rootStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            rootStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            rootStack.bottomAnchor.constraint(equalTo: bottomAnchor),

            logoStack.topAnchor.constraint(equalTo: logoContainer.topAnchor),
            logoStack.bottomAnchor.constraint(equalTo: logoContainer.bottomAnchor),
            logoStack.leadingAnchor.constraint(equalTo: logoContainer.leadingAnchor),
            logoStack.trailingAnchor.constraint(equalTo: logoContainer.trailingAnchor),

            aspectLock,
            brandLockupImageView.heightAnchor.constraint(greaterThanOrEqualToConstant: 30),
            brandLockupWidthConstraint,
            brandLockupHeightConstraint,
            logoWidthConstraint,
            logoHeightConstraint,

            privacyIconView.widthAnchor.constraint(equalToConstant: 12),
            privacyIconView.heightAnchor.constraint(equalToConstant: 12),

            privacyStack.topAnchor.constraint(equalTo: privacyPillView.topAnchor, constant: 5),
            privacyStack.bottomAnchor.constraint(equalTo: privacyPillView.bottomAnchor, constant: -5),
            privacyStack.leadingAnchor.constraint(equalTo: privacyPillView.leadingAnchor, constant: 9),
            privacyStack.trailingAnchor.constraint(equalTo: privacyPillView.trailingAnchor, constant: -9),
        ])
    }

    private func observeNotifications() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handlePrivacyChanged), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleThemeChanged), name: .marcoThemeDidChange, object: nil)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        privacyGradientLayer.frame = privacyPillView.bounds
        privacyPillView.layer.cornerRadius = privacyPillView.bounds.height * 0.5
        CATransaction.commit()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            applyInkAppearance()
        }
    }

    public func refreshState() {
        let unlocked = AppStateStore.shared.isPrivacySpaceUnlocked
        let targetPrivacyHidden = !unlocked
        var layoutChanged = false
        if privacyPillView.isHidden != targetPrivacyHidden {
            privacyPillView.isHidden = targetPrivacyHidden
            layoutChanged = true
        }
        let prevAsset = activeBrandAssetName
        let prevLockupHidden = brandLockupImageView.isHidden
        let prevLogoHidden = logoImageView.isHidden
        applyInkAppearance()
        if prevAsset != activeBrandAssetName
            || prevLockupHidden != brandLockupImageView.isHidden
            || prevLogoHidden != logoImageView.isHidden
        {
            layoutChanged = true
        }
        if layoutChanged {
            invalidateIntrinsicContentSize()
        }
    }

    private func applySizeMetrics() {
        let lockupHeight: CGFloat = compact ? 36 : 42
        let lockupWidth: CGFloat = round(lockupHeight * 4.6)
        if abs(brandLockupHeightConstraint.constant - lockupHeight) > 0.1 {
            brandLockupHeightConstraint.constant = lockupHeight
        }
        if abs(brandLockupWidthConstraint.constant - lockupWidth) > 0.1 {
            brandLockupWidthConstraint.constant = lockupWidth
        }

        let iconDimension: CGFloat = compact ? 38 : 44
        if abs(logoWidthConstraint.constant - iconDimension) > 0.1 {
            logoWidthConstraint.constant = iconDimension
        }
        if abs(logoHeightConstraint.constant - iconDimension) > 0.1 {
            logoHeightConstraint.constant = iconDimension
        }
        applyInkAppearance()
    }

    private func applyInkAppearance() {
        let unlocked = AppStateStore.shared.isPrivacySpaceUnlocked
        let wantsHorizontalLockup = showsWordmark && !(compact && unlocked)
        let useLight = forceLightInk || traitCollection.userInterfaceStyle == .dark
        let assetName = useLight ? "BrandHorizontalDark" : "BrandHorizontalLight"

        if wantsHorizontalLockup, let lockupImage = UIImage(named: assetName)?.withRenderingMode(.alwaysOriginal) {
            if activeBrandAssetName != assetName || brandLockupImageView.image == nil {
                brandLockupImageView.image = lockupImage
            }
            if brandLockupImageView.isHidden {
                brandLockupImageView.isHidden = false
            }
            if !logoImageView.isHidden {
                logoImageView.isHidden = true
            }
            activeBrandAssetName = assetName
        } else {
            if !brandLockupImageView.isHidden {
                brandLockupImageView.isHidden = true
            }
            if logoImageView.isHidden {
                logoImageView.isHidden = false
            }
            activeBrandAssetName = "BrandLogoMark"
        }

        if forceLightInk {
            if brandLockupImageView.layer.shadowOpacity < 0.50 {
                brandLockupImageView.layer.shadowColor = UIColor.black.cgColor
                brandLockupImageView.layer.shadowOpacity = 0.52
                brandLockupImageView.layer.shadowRadius = 7
                brandLockupImageView.layer.shadowOffset = CGSize(width: 0, height: 1)
            }
        } else {
            if brandLockupImageView.layer.shadowOpacity > 0.001 {
                brandLockupImageView.layer.shadowColor = nil
                brandLockupImageView.layer.shadowOpacity = 0
                brandLockupImageView.layer.shadowRadius = 0
                brandLockupImageView.layer.shadowOffset = .zero
            }
        }
    }

    @objc private func handleSilentLogoTap() {
        // Strictly silent on taps 1..4: zero visual press feedback, zero highlight, zero premature haptic.
        guard let host = presenter ?? resolveOwningViewController() else { return }
        AppStateStore.shared.recordLogoTap(from: host)
    }

    @objc private func handleExitPrivacyTap() {
        MarcoHaptics.light()
        AppStateStore.shared.lockPrivacySpace()
        refreshState()
        onExitPrivacyTapped?()
    }

    @objc private func handlePrivacyChanged() {
        refreshState()
    }

    @objc private func handleThemeChanged() {
        applyInkAppearance()
    }

    private func resolveOwningViewController() -> UIViewController? {
        var responder: UIResponder? = next
        while let current = responder {
            if let vc = current as? UIViewController {
                return vc
            }
            responder = current.next
        }
        return nil
    }
}
