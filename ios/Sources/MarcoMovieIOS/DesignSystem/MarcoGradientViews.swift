// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Self-Contained Gradient Squircle, Card & Scrim Views (Zero 0x0 Layer Bug)

import UIKit

// MARK: - Self-Contained Gradient Squircle Icon View

/// Self-sizing squircle container whose internal `CAGradientLayer` and top sheen synchronize inside
/// its OWN `layoutSubviews()` pass (eliminating the `0x0` bounds bug when cells read subview bounds
/// before Auto Layout finishes). Always sets a solid `backgroundColor = colorStart` fallback so
/// white glyphs never disappear on Light Mode canvases.
public final class MarcoGradientSquircleView: UIView {
    private let gradientLayer = CAGradientLayer()
    private let glossLayer = CAGradientLayer()
    public let iconImageView = UIImageView()

    private var iconWidthConstraint: NSLayoutConstraint!
    private var iconHeightConstraint: NSLayoutConstraint!
    private var currentCornerRadius: CGFloat
    private var lastShadowBounds: CGRect = .zero

    public var showsSubtleShadow: Bool = false {
        didSet {
            updateShadowAppearance()
        }
    }

    public init(
        colorStart: UIColor = MarcoColors.accentTint,
        colorEnd: UIColor = MarcoColors.accentTint,
        cornerRadius: CGFloat = 16,
        iconSize: CGFloat = 34
    ) {
        self.currentCornerRadius = cornerRadius
        super.init(frame: .zero)
        setup(colorStart: colorStart, colorEnd: colorEnd, cornerRadius: cornerRadius, iconSize: iconSize)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup(colorStart: UIColor, colorEnd: UIColor, cornerRadius: CGFloat, iconSize: CGFloat) {
        backgroundColor = colorStart
        applyContinuousCorners(cornerRadius, clipsToBounds: true)
        layer.borderWidth = 0.6

        gradientLayer.colors = [colorStart.cgColor, colorEnd.cgColor]
        gradientLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer.addSublayer(gradientLayer)

        glossLayer.colors = [
            UIColor(white: 1.0, alpha: 0.22).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
        ]
        glossLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        glossLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer.addSublayer(glossLayer)

        iconImageView.translatesAutoresizingMaskIntoConstraints = false
        iconImageView.contentMode = .scaleAspectFit
        iconImageView.isUserInteractionEnabled = false
        addSubview(iconImageView)

        iconWidthConstraint = iconImageView.widthAnchor.constraint(equalToConstant: iconSize)
        iconHeightConstraint = iconImageView.heightAnchor.constraint(equalToConstant: iconSize)

        NSLayoutConstraint.activate([
            iconImageView.centerXAnchor.constraint(equalTo: centerXAnchor),
            iconImageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            iconWidthConstraint,
            iconHeightConstraint,
        ])

        updateBorderForCurrentAppearance()
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        glossLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height * 0.45)
        if showsSubtleShadow && bounds != lastShadowBounds && bounds.width > 0 && bounds.height > 0 {
            lastShadowBounds = bounds
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: currentCornerRadius).cgPath
        }
        CATransaction.commit()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateBorderForCurrentAppearance()
            updateShadowAppearance()
        }
    }

    private func updateBorderForCurrentAppearance() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        layer.borderColor = isDark
            ? UIColor(white: 1.0, alpha: 0.16).cgColor
            : UIColor(white: 1.0, alpha: 0.24).cgColor
    }

    private func updateShadowAppearance() {
        if showsSubtleShadow {
            let isDark = traitCollection.userInterfaceStyle == .dark
            clipsToBounds = false
            layer.shadowColor = UIColor.black.cgColor
            layer.shadowOffset = CGSize(width: 0, height: 3)
            layer.shadowRadius = 6
            layer.shadowOpacity = isDark ? 0.28 : 0.14
            if bounds.width > 0 && bounds.height > 0 {
                layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: currentCornerRadius).cgPath
            }
        } else {
            clipsToBounds = true
            layer.shadowOpacity = 0
            layer.shadowPath = nil
        }
    }

    /// Updates gradient colors, fallback fill, icon image, and optional icon/corner sizing.
    public func configure(
        colorStart: UIColor,
        colorEnd: UIColor,
        image: UIImage?,
        iconSize: CGFloat? = nil,
        cornerRadius: CGFloat? = nil
    ) {
        backgroundColor = colorStart
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = [colorStart.cgColor, colorEnd.cgColor]
        if let radius = cornerRadius, abs(radius - currentCornerRadius) > 0.1 {
            currentCornerRadius = radius
            layer.cornerRadius = radius
            layer.cornerCurve = .continuous
            gradientLayer.cornerRadius = radius
            gradientLayer.cornerCurve = .continuous
        }
        CATransaction.commit()

        iconImageView.image = image
        if let size = iconSize {
            iconWidthConstraint.constant = size
            iconHeightConstraint.constant = size
        }
        setNeedsLayout()
    }

    /// Convenience configuring both gradient and crisp CoreGraphics vector glyph for a brand icon.
    public func configure(
        brand: MarcoResourceBrandIcon,
        iconSize: CGFloat = 38,
        cornerRadius: CGFloat = 16
    ) {
        let renderDim = max(iconSize, 28)
        let img = MarcoResourceBrandIcons.glyphImage(
            for: brand,
            size: CGSize(width: renderDim, height: renderDim)
        )
        configure(
            colorStart: brand.colorStart,
            colorEnd: brand.colorEnd,
            image: img,
            iconSize: iconSize,
            cornerRadius: cornerRadius
        )
    }

    /// Exposed for layout verification tests to confirm the gradient layer matches non-zero bounds.
    public var gradientLayerFrame: CGRect {
        gradientLayer.frame
    }
}

// MARK: - Self-Contained Gradient Card View

/// Self-contained gradient card container synchronizing its `CAGradientLayer` and subtle top gloss
/// inside its OWN `layoutSubviews()` pass, with solid `backgroundColor` fallback for instant legibility.
public final class MarcoGradientCardView: UIView {
    private let gradientLayer = CAGradientLayer()
    private let glossLayer = CAGradientLayer()

    public var showsGloss: Bool = true {
        didSet {
            glossLayer.isHidden = !showsGloss
        }
    }

    public init(cornerRadius: CGFloat = MarcoRadii.card) {
        super.init(frame: .zero)
        setup(cornerRadius: cornerRadius)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup(cornerRadius: CGFloat) {
        applyContinuousCorners(cornerRadius, clipsToBounds: true)
        gradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        gradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        layer.insertSublayer(gradientLayer, at: 0)

        glossLayer.colors = [
            UIColor(white: 1.0, alpha: 0.16).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
        ]
        glossLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        glossLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        layer.insertSublayer(glossLayer, at: 1)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        glossLayer.frame = CGRect(x: 0, y: 0, width: bounds.width, height: bounds.height * 0.42)
        CATransaction.commit()
    }

    public func configure(
        colors: [UIColor],
        startPoint: CGPoint = CGPoint(x: 0.0, y: 0.0),
        endPoint: CGPoint = CGPoint(x: 1.0, y: 1.0),
        fallbackColor: UIColor? = nil
    ) {
        backgroundColor = fallbackColor ?? colors.first ?? MarcoColors.cardSurface
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = colors.map(\.cgColor)
        gradientLayer.startPoint = startPoint
        gradientLayer.endPoint = endPoint
        CATransaction.commit()
        setNeedsLayout()
    }

    /// Convenience for editorial/studio showcase cards using a deep rich two-stop gradient from a base tint.
    public func configure(tint: UIColor) {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        let endColor: UIColor
        if tint.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            endColor = UIColor(
                hue: (h + 0.04).truncatingRemainder(dividingBy: 1.0),
                saturation: min(s * 1.08, 1.0),
                brightness: max(b * 0.58, 0.16),
                alpha: 1.0
            )
        } else {
            endColor = tint.withAlphaComponent(0.75)
        }
        configure(
            colors: [tint, endColor],
            startPoint: CGPoint(x: 0.0, y: 0.0),
            endPoint: CGPoint(x: 1.0, y: 1.0),
            fallbackColor: tint
        )
    }

    /// Exposed for layout verification tests to confirm the gradient layer matches non-zero bounds.
    public var gradientLayerFrame: CGRect {
        gradientLayer.frame
    }
}

// MARK: - Self-Contained Vertical Scrim Overlay View

/// Zero-overhead `CAGradientLayer`-backed scrim view whose layer automatically matches its own bounds.
public final class MarcoScrimOverlayView: UIView {
    public override class var layerClass: AnyClass {
        CAGradientLayer.self
    }

    private var scrimLayer: CAGradientLayer {
        layer as! CAGradientLayer
    }

    public init(colors: [UIColor], locations: [NSNumber]? = nil) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        scrimLayer.colors = colors.map(\.cgColor)
        scrimLayer.locations = locations
        scrimLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrimLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func update(colors: [UIColor], locations: [NSNumber]? = nil) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        scrimLayer.colors = colors.map(\.cgColor)
        if let locations = locations {
            scrimLayer.locations = locations
        }
        CATransaction.commit()
    }
}
