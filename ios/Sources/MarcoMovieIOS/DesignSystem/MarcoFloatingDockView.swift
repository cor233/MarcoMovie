// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Authentic Apple Native Liquid Glass Dock
// Direct 3-Sibling UIGlassContainerEffect Layout, Refractive Lens, Non-Lifting Anchored Menus & 3-Section Logo Popover

import MarcoIOSCore
import UIKit

// MARK: - Dock Long-Press Menu Actions

public enum MarcoDockMenuAction: String, Sendable {
    // Home
    case refreshHome
    case switchSource
    case switchDepot
    case scrollToTop
    // Live
    case importLive
    case manageLive
    case refreshLive
    case toggleHideUnreachable
    // Library
    case libraryFavorites
    case libraryHistory
    case libraryDownloads
    case libraryPersonal
    case libraryAdd
    // Settings
    case openConfigCenter
    case settingsSources
    case settingsNetdisk
    case settingsCloudSync
    case settingsAiLab
    // Search
    case searchAggregate
    case searchSwitchSource
    case searchClearHistory
}

// MARK: - Ephemeral Non-Lifting Menu Anchor Button (iOS 17.4+)

/// Invisible 2pt anchor button placed strictly above the pressed Dock tab so UIKit presents
/// the native `UIMenu` cleanly upward without lifting or detaching the Dock glass surface.
private final class MarcoEphemeralMenuAnchorButton: UIButton {
    var onMenuEnded: (() -> Void)?

    override func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        super.contextMenuInteraction(interaction, willEndFor: configuration, animator: animator)
        if let animator = animator {
            animator.addCompletion { [weak self] in
                self?.onMenuEnded?()
            }
        } else {
            onMenuEnded?()
        }
    }
}

// MARK: - Native Material Circle Backdrop (iOS 14–25 Fallback Only)

private final class MarcoCircleMaterialBackdropView: UIView {
    private let blurView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))

    override init(frame: CGRect) {
        super.init(frame: frame)
        overrideUserInterfaceStyle = .dark
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false
        blurView.overrideUserInterfaceStyle = .dark
        blurView.isUserInteractionEnabled = false
        blurView.backgroundColor = MarcoGlassSurfaceView.fallbackSmokedFillColor
        blurView.layer.cornerCurve = .continuous
        blurView.clipsToBounds = true
        addSubview(blurView)
        updateBorder()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        blurView.frame = bounds
        blurView.layer.cornerRadius = min(bounds.width, bounds.height) * 0.5
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateBorder()
        }
    }

    private func updateBorder() {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        blurView.backgroundColor = MarcoGlassSurfaceView.fallbackSmokedFillColor
        blurView.layer.borderWidth = 1.0 / max(scale, 1.0)
        blurView.layer.borderColor = MarcoGlassSurfaceView.fallbackHairlineBorderColor.cgColor
    }
}

// MARK: - Rex Sculpted Solid + Inter-Layer Shadow 3D Tab Icons

/// CoreGraphics-rendered multi-layer solid geometric tab icon with real inter-layer cast shadows
/// (`CGContext.setShadow`) cached per `(kind, isSelected, isDark, scale)` for zero-allocation 120Hz scrubbing.
private final class MarcoRexSculptedTabIconView: UIView {
    enum TabKind: Hashable {
        case home
        case live
        case library
        case settings

        init(section: AppSection) {
            switch section {
            case .home, .discover, .search: self = .home
            case .live: self = .live
            case .library: self = .library
            case .settings: self = .settings
            }
        }
    }

    private struct CacheKey: Hashable {
        let kind: TabKind
        let isSelected: Bool
        let isDark: Bool
        let scaleTenths: Int
    }

    private static var renderCache: [CacheKey: UIImage] = [:]
    private static let canvasSize = CGSize(width: 26, height: 24)

    let kind: TabKind
    private let imageView = UIImageView()
    private var isSelectedState: Bool = false

    init(kind: TabKind) {
        self.kind = kind
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        isOpaque = false

        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.contentMode = .scaleAspectFit
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: topAnchor),
            imageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        refreshRenderedIcon()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: CGSize {
        Self.canvasSize
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshRenderedIcon()
        }
    }

    func setSelected(_ selected: Bool) {
        isSelectedState = selected
        refreshRenderedIcon()
    }

    func refreshRenderedIcon() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        let scale = max(window?.screen.scale ?? UIScreen.main.scale, 2.0)
        imageView.image = Self.cachedIconImage(
            kind: kind,
            isSelected: isSelectedState,
            isDark: isDark,
            scale: scale
        )
    }

    private static func cachedIconImage(
        kind: TabKind,
        isSelected: Bool,
        isDark: Bool,
        scale: CGFloat
    ) -> UIImage {
        let key = CacheKey(
            kind: kind,
            isSelected: isSelected,
            isDark: isDark,
            scaleTenths: Int((scale * 10.0).rounded())
        )
        if let hit = renderCache[key] {
            return hit
        }
        let image = renderIconImage(kind: kind, isSelected: isSelected, isDark: isDark, scale: scale)
        renderCache[key] = image
        return image
    }

    private static func blended(_ color: UIColor, toward other: UIColor, fraction: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        color.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = max(0, min(1, fraction))
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
    }

    private static func roundedPlayTrianglePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
        let p0 = CGPoint(x: rect.minX, y: rect.minY)
        let p1 = CGPoint(x: rect.maxX, y: rect.midY)
        let p2 = CGPoint(x: rect.minX, y: rect.maxY)
        let path = CGMutablePath()
        let start = CGPoint(x: (p2.x + p0.x) * 0.5, y: (p2.y + p0.y) * 0.5)
        path.move(to: start)
        path.addArc(tangent1End: p0, tangent2End: p1, radius: cornerRadius)
        path.addArc(tangent1End: p1, tangent2End: p2, radius: cornerRadius)
        path.addArc(tangent1End: p2, tangent2End: p0, radius: cornerRadius)
        path.closeSubpath()
        return path
    }

    private static func drawSculptedLayer(
        path: CGPath,
        in ctx: CGContext,
        fillColor: UIColor,
        specularTop: UIColor? = nil,
        specularBottom: UIColor? = nil,
        shadowOffset: CGSize? = nil,
        shadowBlur: CGFloat = 0,
        shadowColor: UIColor? = nil
    ) {
        ctx.saveGState()
        if let offset = shadowOffset, let sColor = shadowColor {
            ctx.setShadow(offset: offset, blur: shadowBlur, color: sColor.cgColor)
        }
        ctx.setFillColor(fillColor.cgColor)
        ctx.addPath(path)
        ctx.fillPath()
        ctx.restoreGState()

        if let top = specularTop, let bottom = specularBottom {
            let bbox = path.boundingBoxOfPath
            if bbox.width > 0.5, bbox.height > 0.5,
               let grad = CGGradient(
                   colorsSpace: CGColorSpaceCreateDeviceRGB(),
                   colors: [top.cgColor, bottom.cgColor] as CFArray,
                   locations: [0.0, 1.0]
               )
            {
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                ctx.drawLinearGradient(
                    grad,
                    start: CGPoint(x: bbox.midX, y: bbox.minY),
                    end: CGPoint(x: bbox.midX, y: bbox.maxY),
                    options: []
                )
                ctx.restoreGState()
            }
        }
    }

    private static func renderIconImage(
        kind: TabKind,
        isSelected: Bool,
        isDark: Bool,
        scale: CGFloat
    ) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false

        let traits = UITraitCollection(userInterfaceStyle: isDark ? .dark : .light)
        let accent = MarcoColors.accentTint.resolvedColor(with: traits)
        let ink = MarcoColors.primaryText.resolvedColor(with: traits)

        let backFill: UIColor
        let midFill: UIColor
        let frontFill: UIColor
        let specularTop: UIColor
        let specularBottom: UIColor
        let shadowColor: UIColor

        if isSelected {
            backFill = accent.withAlphaComponent(isDark ? 0.55 : 0.44)
            midFill = accent.withAlphaComponent(isDark ? 0.74 : 0.66)
            frontFill = accent
            specularTop = blended(accent, toward: .white, fraction: isDark ? 0.30 : 0.24)
            specularBottom = blended(accent, toward: .black, fraction: isDark ? 0.06 : 0.10)
            shadowColor = UIColor.black.withAlphaComponent(isDark ? 0.48 : 0.28)
        } else {
            backFill = ink.withAlphaComponent(isDark ? 0.26 : 0.22)
            midFill = ink.withAlphaComponent(isDark ? 0.42 : 0.36)
            frontFill = ink.withAlphaComponent(isDark ? 0.58 : 0.56)
            specularTop = ink.withAlphaComponent(isDark ? 0.68 : 0.62)
            specularBottom = ink.withAlphaComponent(isDark ? 0.50 : 0.48)
            shadowColor = UIColor.black.withAlphaComponent(isDark ? 0.40 : 0.20)
        }

        let renderer = UIGraphicsImageRenderer(size: canvasSize, format: format)
        let rendered = renderer.image { rendererCtx in
            let ctx = rendererCtx.cgContext
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)

            // Selected radial ambient halo glow
            if isSelected,
               let halo = CGGradient(
                   colorsSpace: CGColorSpaceCreateDeviceRGB(),
                   colors: [
                       accent.withAlphaComponent(isDark ? 0.28 : 0.16).cgColor,
                       accent.withAlphaComponent(0.0).cgColor,
                   ] as CFArray,
                   locations: [0.0, 1.0]
               )
            {
                let center = CGPoint(x: canvasSize.width * 0.5, y: canvasSize.height * 0.5)
                ctx.drawRadialGradient(
                    halo,
                    startCenter: center,
                    startRadius: 1.0,
                    endCenter: center,
                    endRadius: 12.0,
                    options: []
                )
            }

            switch kind {
            case .home:
                // Layer 1: Semi-translucent solid rounded house/cinema body slab
                let housePath = CGMutablePath()
                housePath.move(to: CGPoint(x: 13.0, y: 2.0))
                housePath.addArc(
                    tangent1End: CGPoint(x: 23.8, y: 10.2),
                    tangent2End: CGPoint(x: 22.0, y: 21.8),
                    radius: 2.8
                )
                housePath.addArc(
                    tangent1End: CGPoint(x: 22.0, y: 21.8),
                    tangent2End: CGPoint(x: 4.0, y: 21.8),
                    radius: 3.4
                )
                housePath.addArc(
                    tangent1End: CGPoint(x: 4.0, y: 21.8),
                    tangent2End: CGPoint(x: 2.2, y: 10.2),
                    radius: 3.4
                )
                housePath.addArc(
                    tangent1End: CGPoint(x: 2.2, y: 10.2),
                    tangent2End: CGPoint(x: 13.0, y: 2.0),
                    radius: 2.8
                )
                housePath.addArc(
                    tangent1End: CGPoint(x: 13.0, y: 2.0),
                    tangent2End: CGPoint(x: 23.8, y: 10.2),
                    radius: 2.4
                )
                housePath.closeSubpath()

                drawSculptedLayer(
                    path: housePath,
                    in: ctx,
                    fillColor: backFill
                )

                // Layer 2: Foreground pure solid rounded-arch play core casting real shadow onto house slab
                let playCore = roundedPlayTrianglePath(
                    in: CGRect(x: 10.1, y: 10.2, width: 7.4, height: 8.2),
                    cornerRadius: 1.7
                )
                drawSculptedLayer(
                    path: playCore,
                    in: ctx,
                    fillColor: frontFill,
                    specularTop: specularTop,
                    specularBottom: specularBottom,
                    shadowOffset: CGSize(width: 0, height: 2.0),
                    shadowBlur: 3.5,
                    shadowColor: shadowColor
                )

            case .live:
                // Layer 1: Sculpted solid pedestal base + neck
                let pedestal = UIBezierPath(
                    roundedRect: CGRect(x: 8.4, y: 19.6, width: 9.2, height: 2.6),
                    cornerRadius: 1.3
                ).cgPath
                drawSculptedLayer(path: pedestal, in: ctx, fillColor: backFill)

                let neck = UIBezierPath(
                    roundedRect: CGRect(x: 11.4, y: 17.2, width: 3.2, height: 3.0),
                    cornerRadius: 1.0
                ).cgPath
                drawSculptedLayer(path: neck, in: ctx, fillColor: backFill)

                // Layer 2: Pure solid rounded widescreen monitor body casting shadow onto pedestal
                let monitor = UIBezierPath(
                    roundedRect: CGRect(x: 2.2, y: 2.8, width: 21.6, height: 15.2),
                    cornerRadius: 4.4
                ).cgPath
                drawSculptedLayer(
                    path: monitor,
                    in: ctx,
                    fillColor: backFill,
                    shadowOffset: CGSize(width: 0, height: 1.5),
                    shadowBlur: 2.5,
                    shadowColor: shadowColor.withAlphaComponent(isDark ? 0.32 : 0.16)
                )

                // Layer 3: Foreground solid play triangle + curved broadcast signal arc casting inter-layer shadow
                let screenPlay = roundedPlayTrianglePath(
                    in: CGRect(x: 7.8, y: 7.0, width: 6.6, height: 7.0),
                    cornerRadius: 1.5
                )
                drawSculptedLayer(
                    path: screenPlay,
                    in: ctx,
                    fillColor: frontFill,
                    specularTop: specularTop,
                    specularBottom: specularBottom,
                    shadowOffset: CGSize(width: 0, height: 2.0),
                    shadowBlur: 3.5,
                    shadowColor: shadowColor
                )

                let arcCenter = CGPoint(x: 15.2, y: 10.5)
                let waveArc = CGMutablePath()
                waveArc.addArc(
                    center: arcCenter,
                    radius: 3.4,
                    startAngle: -.pi * 0.34,
                    endAngle: .pi * 0.34,
                    clockwise: false
                )
                let thickWave = waveArc.copy(
                    strokingWithWidth: 2.1,
                    lineCap: .round,
                    lineJoin: .round,
                    miterLimit: 2.0
                )
                drawSculptedLayer(
                    path: thickWave,
                    in: ctx,
                    fillColor: frontFill,
                    specularTop: specularTop,
                    specularBottom: specularBottom,
                    shadowOffset: CGSize(width: 0, height: 1.8),
                    shadowBlur: 3.0,
                    shadowColor: shadowColor
                )

            case .library:
                // Rex sculpted portrait silhouette ("我的") on 26×24 canvas:
                // Layer 1: Soft ambient outer silhouette pedestal depth behind shoulders
                let bustPath = CGMutablePath()
                bustPath.move(to: CGPoint(x: 3.6, y: 19.2))
                bustPath.addCurve(
                    to: CGPoint(x: 13.0, y: 13.0),
                    control1: CGPoint(x: 3.6, y: 15.0),
                    control2: CGPoint(x: 7.6, y: 13.0)
                )
                bustPath.addCurve(
                    to: CGPoint(x: 22.4, y: 19.2),
                    control1: CGPoint(x: 18.4, y: 13.0),
                    control2: CGPoint(x: 22.4, y: 15.0)
                )
                bustPath.addCurve(
                    to: CGPoint(x: 19.4, y: 22.0),
                    control1: CGPoint(x: 22.4, y: 20.9),
                    control2: CGPoint(x: 21.1, y: 22.0)
                )
                bustPath.addLine(to: CGPoint(x: 6.6, y: 22.0))
                bustPath.addCurve(
                    to: CGPoint(x: 3.6, y: 19.2),
                    control1: CGPoint(x: 4.9, y: 22.0),
                    control2: CGPoint(x: 3.6, y: 20.9)
                )
                bustPath.closeSubpath()

                let bustSpecularTop = isSelected
                    ? blended(midFill, toward: .white, fraction: isDark ? 0.24 : 0.20)
                    : ink.withAlphaComponent(isDark ? 0.52 : 0.46)
                let bustSpecularBottom = isSelected
                    ? blended(midFill, toward: .black, fraction: isDark ? 0.08 : 0.12)
                    : ink.withAlphaComponent(isDark ? 0.34 : 0.30)

                // Draw shoulder bust with ambient soft rim shadow + top-left directional specular gradient
                drawSculptedLayer(
                    path: bustPath,
                    in: ctx,
                    fillColor: midFill,
                    shadowOffset: CGSize(width: 0.4, height: 1.6),
                    shadowBlur: 3.0,
                    shadowColor: shadowColor.withAlphaComponent(isDark ? 0.36 : 0.20)
                )
                if let bustGrad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [bustSpecularTop.cgColor, bustSpecularBottom.cgColor] as CFArray,
                    locations: [0.0, 1.0]
                ) {
                    ctx.saveGState()
                    ctx.addPath(bustPath)
                    ctx.clip()
                    ctx.drawLinearGradient(
                        bustGrad,
                        start: CGPoint(x: 5.5, y: 13.0),
                        end: CGPoint(x: 20.5, y: 22.0),
                        options: []
                    )
                    ctx.restoreGState()
                }

                // Layer 2: Crisp sculpted circular head casting real 3D inter-layer shadow onto shoulder crest
                let headRect = CGRect(x: 8.3, y: 2.3, width: 9.4, height: 9.4)
                let headPath = UIBezierPath(ovalIn: headRect).cgPath
                drawSculptedLayer(
                    path: headPath,
                    in: ctx,
                    fillColor: frontFill,
                    shadowOffset: CGSize(width: 0.4, height: 2.0),
                    shadowBlur: 3.4,
                    shadowColor: shadowColor
                )
                if let headGrad = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [specularTop.cgColor, specularBottom.cgColor] as CFArray,
                    locations: [0.0, 1.0]
                ) {
                    ctx.saveGState()
                    ctx.addPath(headPath)
                    ctx.clip()
                    ctx.drawLinearGradient(
                        headGrad,
                        start: CGPoint(x: headRect.minX + 1.4, y: headRect.minY + 0.8),
                        end: CGPoint(x: headRect.maxX - 1.0, y: headRect.maxY - 0.8),
                        options: []
                    )
                    // Subtle top-left directional specular rim highlight on crown
                    if let crownSheen = CGGradient(
                        colorsSpace: CGColorSpaceCreateDeviceRGB(),
                        colors: [
                            UIColor.white.withAlphaComponent(isSelected ? 0.34 : (isDark ? 0.22 : 0.26)).cgColor,
                            UIColor.white.withAlphaComponent(0.0).cgColor,
                        ] as CFArray,
                        locations: [0.0, 1.0]
                    ) {
                        let sheenCenter = CGPoint(x: headRect.minX + 3.0, y: headRect.minY + 2.6)
                        ctx.drawRadialGradient(
                            crownSheen,
                            startCenter: sheenCenter,
                            startRadius: 0.2,
                            endCenter: sheenCenter,
                            endRadius: 5.2,
                            options: []
                        )
                    }
                    ctx.restoreGState()
                }

                // Subtle top-left specular rim sheen clipped to shoulder contour
                if let rimSheen = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [
                        UIColor.white.withAlphaComponent(isSelected ? 0.24 : (isDark ? 0.14 : 0.18)).cgColor,
                        UIColor.white.withAlphaComponent(0.0).cgColor,
                    ] as CFArray,
                    locations: [0.0, 1.0]
                ) {
                    ctx.saveGState()
                    ctx.addPath(bustPath)
                    ctx.clip()
                    ctx.drawRadialGradient(
                        rimSheen,
                        startCenter: CGPoint(x: 8.4, y: 13.8),
                        startRadius: 0.5,
                        endCenter: CGPoint(x: 9.6, y: 15.2),
                        endRadius: 7.5,
                        options: []
                    )
                    ctx.restoreGState()
                }

            case .settings:
                // Layer 1: Pure solid rounded squircle control base plate
                let plate = UIBezierPath(
                    roundedRect: CGRect(x: 2.6, y: 2.6, width: 20.8, height: 18.8),
                    cornerRadius: 5.8
                ).cgPath
                drawSculptedLayer(path: plate, in: ctx, fillColor: backFill)

                // Layer 2: Twin precision recessed slider tracks
                let trackColor = isSelected
                    ? blended(accent, toward: .black, fraction: isDark ? 0.35 : 0.25).withAlphaComponent(0.34)
                    : UIColor.black.withAlphaComponent(isDark ? 0.26 : 0.14)
                let trackTop = UIBezierPath(
                    roundedRect: CGRect(x: 5.8, y: 7.4, width: 14.4, height: 2.8),
                    cornerRadius: 1.4
                ).cgPath
                let trackBottom = UIBezierPath(
                    roundedRect: CGRect(x: 5.8, y: 13.8, width: 14.4, height: 2.8),
                    cornerRadius: 1.4
                ).cgPath
                drawSculptedLayer(path: trackTop, in: ctx, fillColor: trackColor)
                drawSculptedLayer(path: trackBottom, in: ctx, fillColor: trackColor)

                // Layer 3: Two pure-solid circular slider knobs casting real 3D inter-layer shadows
                let knobTop = UIBezierPath(
                    ovalIn: CGRect(x: 13.3, y: 5.9, width: 5.8, height: 5.8)
                ).cgPath
                let knobBottom = UIBezierPath(
                    ovalIn: CGRect(x: 6.9, y: 12.3, width: 5.8, height: 5.8)
                ).cgPath
                drawSculptedLayer(
                    path: knobTop,
                    in: ctx,
                    fillColor: frontFill,
                    specularTop: specularTop,
                    specularBottom: specularBottom,
                    shadowOffset: CGSize(width: 0, height: 1.8),
                    shadowBlur: 3.2,
                    shadowColor: shadowColor
                )
                drawSculptedLayer(
                    path: knobBottom,
                    in: ctx,
                    fillColor: frontFill,
                    specularTop: specularTop,
                    specularBottom: specularBottom,
                    shadowOffset: CGSize(width: 0, height: 1.8),
                    shadowBlur: 3.2,
                    shadowColor: shadowColor
                )
            }
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }
}

// MARK: - Native Liquid Glass 4-Tab Capsule

private final class MarcoLiquidTabCapsuleView: UIView, UIContextMenuInteractionDelegate {
    private final class SlotView: UIView {
        let section: AppSection
        let rexIconView: MarcoRexSculptedTabIconView
        let titleLabel = UILabel()
        private let stack = UIStackView()
        private var iconWidthConstraint: NSLayoutConstraint?
        private var iconHeightConstraint: NSLayoutConstraint?

        init(section: AppSection, identifier: String) {
            self.section = section
            self.rexIconView = MarcoRexSculptedTabIconView(kind: MarcoRexSculptedTabIconView.TabKind(section: section))
            super.init(frame: .zero)
            accessibilityIdentifier = identifier
            isAccessibilityElement = true
            accessibilityTraits = .button
            accessibilityLabel = section.title
            isUserInteractionEnabled = false
            backgroundColor = .clear
            isOpaque = false

            stack.translatesAutoresizingMaskIntoConstraints = false
            stack.axis = .vertical
            stack.spacing = 2
            stack.alignment = .center
            stack.isUserInteractionEnabled = false
            addSubview(stack)

            rexIconView.translatesAutoresizingMaskIntoConstraints = false

            titleLabel.translatesAutoresizingMaskIntoConstraints = false
            titleLabel.text = section.title
            titleLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
            titleLabel.textAlignment = .center
            titleLabel.numberOfLines = 1
            titleLabel.lineBreakMode = .byTruncatingTail
            titleLabel.isUserInteractionEnabled = false

            stack.addArrangedSubview(rexIconView)
            stack.addArrangedSubview(titleLabel)

            let iconW = rexIconView.widthAnchor.constraint(equalToConstant: 26)
            let iconH = rexIconView.heightAnchor.constraint(equalToConstant: 24)
            iconWidthConstraint = iconW
            iconHeightConstraint = iconH

            NSLayoutConstraint.activate([
                stack.centerXAnchor.constraint(equalTo: centerXAnchor),
                stack.centerYAnchor.constraint(equalTo: centerYAnchor),
                stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 2),
                stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -2),
                iconW,
                iconH,
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        func setCompactLandscape(_ compact: Bool) {
            stack.spacing = compact ? 1.5 : 2.0
            titleLabel.font = UIFont.systemFont(ofSize: compact ? 9.5 : 10.5, weight: .semibold)
            iconWidthConstraint?.constant = compact ? 22 : 26
            iconHeightConstraint?.constant = compact ? 20 : 24
        }

        func updateSelected(_ selected: Bool, activeTint: UIColor, inactiveTint: UIColor) {
            rexIconView.setSelected(selected)
            titleLabel.textColor = selected ? activeTint : inactiveTint
            accessibilityTraits = selected ? [.button, .selected] : .button
        }

        func refreshTheme() {
            rexIconView.refreshRenderedIcon()
        }

        func playSelectMotion() {
            guard !UIAccessibility.isReduceMotionEnabled else { return }
            rexIconView.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
            titleLabel.transform = CGAffineTransform(translationX: 0, y: 1.4).scaledBy(x: 0.94, y: 0.94)
            UIView.animate(
                withDuration: 0.32,
                delay: 0,
                usingSpringWithDamping: 0.64,
                initialSpringVelocity: 0.7,
                options: [.beginFromCurrentState, .allowUserInteraction],
                animations: {
                    self.rexIconView.transform = .identity
                    self.titleLabel.transform = .identity
                }
            )
        }
    }

    private static var usesNativeGlass26: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return !UIAccessibility.isReduceTransparencyEnabled
        }
        #endif
        return false
    }

    private let effectView: UIVisualEffectView
    private let restingSelectionPill = UIView()
    private let slotsStack = UIStackView()
    private var slotsStackTopConstraint: NSLayoutConstraint?
    private var slotsStackBottomConstraint: NSLayoutConstraint?
    private var slotViews: [SlotView] = []

    var isCompactLandscape: Bool = false {
        didSet {
            guard isCompactLandscape != oldValue else { return }
            let pad: CGFloat = isCompactLandscape ? 3 : 4
            slotsStackTopConstraint?.constant = pad
            slotsStackBottomConstraint?.constant = -pad
            for slot in slotViews {
                slot.setCompactLandscape(isCompactLandscape)
            }
            setNeedsLayout()
        }
    }

    /// Top-Z protruding Liquid Glass scrubbing loupe mounted directly on `self` (unclipped by `effectView`).
    private static let restingLoupeAlpha: CGFloat = 0.002
    let scrubbingLoupeShadowView = UIView()
    private let scrubbingLoupeGlassView: UIVisualEffectView
    private let scrubbingLoupeSpecularLayer = CAGradientLayer()
    private var lastLoupeBounds: CGRect = .zero
    private var cachedLoupeShadowPath: CGPath?

    private(set) var selectedIndex: Int = 0
    private var highlightedIndex: Int = 0
    private var isScrubbing: Bool = false
    private var scrubCancelledByExit: Bool = false
    private var scrubContinuousSlot: CGFloat?
    private var touchDownPoint: CGPoint?
    private var hasDraggedHorizontally: Bool = false
    private var lastScrubX: CGFloat?
    private var lastScrubTimestamp: TimeInterval = 0
    private var scrubVelocityX: CGFloat = 0
    private var scrollCollapseProgress: CGFloat = 0

    // Non-lifting long-press menu anchor (iOS 17.4+ ephemeral anchor button; iOS 14-17.3 invisible 2pt dot)
    private var tabMenuLongPress: UILongPressGestureRecognizer?
    private weak var tabMenuAnchorButton: MarcoEphemeralMenuAnchorButton?
    private let legacyMenuAnchorDotView = UIView()
    private var legacyContextMenuInteraction: UIContextMenuInteraction?
    private var contextMenuActive: Bool = false

    private let selectionFeedback = UISelectionFeedbackGenerator()

    var onSelectSection: ((AppSection) -> Void)?
    var menuProvider: ((AppSection) -> UIMenu?)?
    var onScrubbingStateChanged: ((Bool) -> Void)?

    var hasRexSculptedIcons: Bool {
        !slotViews.isEmpty && slotViews.allSatisfy { $0.rexIconView.superview != nil }
    }

    override init(frame: CGRect) {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
            let capsuleGlass = UIGlassEffect(style: .clear)
            capsuleGlass.tintColor = MarcoGlassSurfaceView.smokedTintColor
            capsuleGlass.isInteractive = true
            self.effectView = UIVisualEffectView(effect: capsuleGlass)

            let loupeGlass = UIGlassEffect(style: .clear)
            loupeGlass.tintColor = MarcoGlassSurfaceView.smokedTintColor
            loupeGlass.isInteractive = true
            self.scrubbingLoupeGlassView = UIVisualEffectView(effect: loupeGlass)
        } else {
            self.effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            self.scrubbingLoupeGlassView = UIVisualEffectView(effect: nil)
        }
        #else
        self.effectView = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        self.scrubbingLoupeGlassView = UIVisualEffectView(effect: nil)
        #endif

        super.init(frame: frame)
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupHierarchy() {
        overrideUserInterfaceStyle = .dark
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        layer.shadowOpacity = 0
        isMultipleTouchEnabled = false
        isExclusiveTouch = true

        effectView.overrideUserInterfaceStyle = .dark
        effectView.translatesAutoresizingMaskIntoConstraints = false
        effectView.backgroundColor = Self.usesNativeGlass26 ? .clear : MarcoGlassSurfaceView.fallbackSmokedFillColor
        effectView.isUserInteractionEnabled = false
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
            effectView.cornerConfiguration = .capsule()
        } else {
            effectView.layer.cornerCurve = .continuous
            effectView.clipsToBounds = true
        }
        #else
        effectView.layer.cornerCurve = .continuous
        effectView.clipsToBounds = true
        #endif
        addSubview(effectView)

        // Lightweight resting selection backdrop inside capsule (below slotsStack)
        restingSelectionPill.isUserInteractionEnabled = false
        restingSelectionPill.layer.cornerCurve = .continuous
        restingSelectionPill.clipsToBounds = true
        effectView.contentView.addSubview(restingSelectionPill)

        slotsStack.translatesAutoresizingMaskIntoConstraints = false
        slotsStack.axis = .horizontal
        slotsStack.alignment = .fill
        slotsStack.distribution = .fillEqually
        slotsStack.spacing = 0
        slotsStack.isUserInteractionEnabled = false
        effectView.contentView.addSubview(slotsStack)

        let specs: [(AppSection, String)] = [
            (.home, "marco.dock.tab.home"),
            (.live, "marco.dock.tab.live"),
            (.library, "marco.dock.tab.library"),
            (.settings, "marco.dock.tab.settings"),
        ]
        for (section, identifier) in specs {
            let slot = SlotView(section: section, identifier: identifier)
            slotViews.append(slot)
            slotsStack.addArrangedSubview(slot)
        }

        // Top-Z protruding Liquid Glass scrubbing loupe (above BOTH effectView & slotsStack, unclipped!)
        // Kept unhidden at resting alpha 0.002 so CoreAnimation prewarms the glass surface before first touch.
        scrubbingLoupeShadowView.backgroundColor = .clear
        scrubbingLoupeShadowView.isOpaque = false
        scrubbingLoupeShadowView.clipsToBounds = false
        scrubbingLoupeShadowView.isUserInteractionEnabled = false
        scrubbingLoupeShadowView.isHidden = false
        scrubbingLoupeShadowView.alpha = Self.restingLoupeAlpha
        scrubbingLoupeShadowView.layer.shadowRadius = 16
        scrubbingLoupeShadowView.layer.shadowOffset = CGSize(width: 0, height: 6)
        scrubbingLoupeShadowView.layer.shadowColor = UIColor.black.cgColor
        addSubview(scrubbingLoupeShadowView)

        scrubbingLoupeGlassView.overrideUserInterfaceStyle = .dark
        scrubbingLoupeGlassView.backgroundColor = .clear
        scrubbingLoupeGlassView.isUserInteractionEnabled = false
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
            scrubbingLoupeGlassView.cornerConfiguration = .capsule()
        } else {
            scrubbingLoupeGlassView.layer.cornerCurve = .continuous
            scrubbingLoupeGlassView.clipsToBounds = true
        }
        #else
        scrubbingLoupeGlassView.layer.cornerCurve = .continuous
        scrubbingLoupeGlassView.clipsToBounds = true
        #endif
        scrubbingLoupeShadowView.addSubview(scrubbingLoupeGlassView)

        scrubbingLoupeSpecularLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        scrubbingLoupeSpecularLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        scrubbingLoupeGlassView.contentView.layer.addSublayer(scrubbingLoupeSpecularLayer)

        let stackTop = slotsStack.topAnchor.constraint(equalTo: effectView.contentView.topAnchor, constant: 4)
        let stackBottom = slotsStack.bottomAnchor.constraint(equalTo: effectView.contentView.bottomAnchor, constant: -4)
        slotsStackTopConstraint = stackTop
        slotsStackBottomConstraint = stackBottom

        NSLayoutConstraint.activate([
            effectView.topAnchor.constraint(equalTo: topAnchor),
            effectView.leadingAnchor.constraint(equalTo: leadingAnchor),
            effectView.trailingAnchor.constraint(equalTo: trailingAnchor),
            effectView.bottomAnchor.constraint(equalTo: bottomAnchor),

            stackTop,
            stackBottom,
            slotsStack.leadingAnchor.constraint(equalTo: effectView.contentView.leadingAnchor, constant: 5),
            slotsStack.trailingAnchor.constraint(equalTo: effectView.contentView.trailingAnchor, constant: -5),
        ])

        if #available(iOS 17.4, *) {
            let longPress = UILongPressGestureRecognizer(
                target: self,
                action: #selector(handleTabMenuLongPress(_:))
            )
            longPress.minimumPressDuration = 0.4
            longPress.allowableMovement = 8.0
            longPress.cancelsTouchesInView = false
            longPress.delaysTouchesBegan = false
            longPress.delaysTouchesEnded = false
            addGestureRecognizer(longPress)
            tabMenuLongPress = longPress
        } else {
            legacyMenuAnchorDotView.backgroundColor = .clear
            legacyMenuAnchorDotView.isOpaque = false
            legacyMenuAnchorDotView.isUserInteractionEnabled = false
            legacyMenuAnchorDotView.isAccessibilityElement = false
            legacyMenuAnchorDotView.frame = CGRect(x: 0, y: 0, width: 2, height: 2)
            addSubview(legacyMenuAnchorDotView)
            let interaction = UIContextMenuInteraction(delegate: self)
            addInteraction(interaction)
            legacyContextMenuInteraction = interaction
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleReduceTransparencyChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )

        refreshAppearance()
    }

    @objc private func handleReduceTransparencyChanged() {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
            let capsuleGlass = UIGlassEffect(style: .clear)
            capsuleGlass.tintColor = MarcoGlassSurfaceView.smokedTintColor
            capsuleGlass.isInteractive = true
            effectView.effect = capsuleGlass
            effectView.cornerConfiguration = .capsule()

            let loupeGlass = UIGlassEffect(style: .clear)
            loupeGlass.tintColor = MarcoGlassSurfaceView.smokedTintColor
            loupeGlass.isInteractive = true
            scrubbingLoupeGlassView.effect = loupeGlass
            scrubbingLoupeGlassView.cornerConfiguration = .capsule()
        } else {
            effectView.effect = UIBlurEffect(style: .systemUltraThinMaterialDark)
            effectView.layer.cornerCurve = .continuous
            effectView.clipsToBounds = true

            scrubbingLoupeGlassView.effect = nil
            scrubbingLoupeGlassView.layer.cornerCurve = .continuous
            scrubbingLoupeGlassView.clipsToBounds = true
        }
        #endif
        lastLoupeBounds = .zero
        cachedLoupeShadowPath = nil
        refreshAppearance()
        setNeedsLayout()
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            dismissActiveTabMenu()
        }
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if let hit = hit, hit is MarcoEphemeralMenuAnchorButton {
            return self
        }
        return hit
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !Self.usesNativeGlass26 {
            effectView.layer.cornerRadius = bounds.height * 0.5
        }
        let targetSlot = scrubContinuousSlot ?? CGFloat(selectedIndex)
        positionRestingPill(slotPosition: CGFloat(selectedIndex), animated: false)
        positionScrubbingLoupe(slotPosition: targetSlot, animated: false, visible: isScrubbing && !scrubCancelledByExit)
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            refreshAppearance()
        }
    }

    func refreshAppearance() {
        let scale = window?.screen.scale ?? UIScreen.main.scale
        let pixel = 1.0 / max(scale, 1.0)

        restingSelectionPill.backgroundColor = UIColor.white.withAlphaComponent(0.11)
        scrubbingLoupeShadowView.layer.shadowOpacity = 0.24

        if Self.usesNativeGlass26 {
            effectView.backgroundColor = .clear
            effectView.layer.borderWidth = 0
            effectView.layer.borderColor = nil
            scrubbingLoupeGlassView.layer.borderWidth = 0
            scrubbingLoupeGlassView.layer.borderColor = nil
            scrubbingLoupeGlassView.contentView.backgroundColor = .clear
            scrubbingLoupeSpecularLayer.isHidden = true
        } else {
            effectView.backgroundColor = MarcoGlassSurfaceView.fallbackSmokedFillColor
            effectView.layer.borderWidth = pixel
            effectView.layer.borderColor = MarcoGlassSurfaceView.fallbackHairlineBorderColor.cgColor

            scrubbingLoupeGlassView.layer.borderWidth = 1.25
            scrubbingLoupeGlassView.layer.borderColor = UIColor.white
                .withAlphaComponent(0.56)
                .cgColor
            scrubbingLoupeGlassView.contentView.backgroundColor = UIColor.white.withAlphaComponent(0.045)
            scrubbingLoupeSpecularLayer.isHidden = false
            scrubbingLoupeSpecularLayer.colors = [
                UIColor.white.withAlphaComponent(0.36).cgColor,
                UIColor.white.withAlphaComponent(0.06).cgColor,
                UIColor.clear.cgColor,
                UIColor.white.withAlphaComponent(0.18).cgColor,
            ]
            scrubbingLoupeSpecularLayer.locations = [0.0, 0.24, 0.56, 1.0]
        }

        for slot in slotViews {
            slot.refreshTheme()
        }
        applySlotAppearances(activeIndex: isScrubbing ? highlightedIndex : selectedIndex)
    }

    func setSelectedSection(_ section: AppSection, animated: Bool) {
        guard let idx = slotViews.firstIndex(where: { $0.section == section }) else { return }
        selectedIndex = idx
        highlightedIndex = idx
        if !isScrubbing {
            applySlotAppearances(activeIndex: idx)
            positionRestingPill(slotPosition: CGFloat(idx), animated: animated)
        }
    }

    func setScrollCollapseProgress(_ rawProgress: CGFloat) {
        let p = max(0.0, min(rawProgress, 1.0))
        scrollCollapseProgress = p
        let count = slotViews.count
        guard count > 0 else { return }
        let spanW = max(bounds.width, 1.0)
        for (idx, slot) in slotViews.enumerated() {
            let frac = count > 1 ? CGFloat(idx) / CGFloat(count - 1) : 0.0
            let slotP = max(0.0, min(1.0, (p - frac * 0.18) / 0.82))
            let pullX = (1.0 - frac * 0.45) * spanW * 0.22 * slotP
            let scale = max(0.32, 1.0 - 0.62 * slotP)
            slot.alpha = max(0.0, 1.0 - slotP * 1.15)
            slot.transform = slotP <= 0.001
                ? .identity
                : CGAffineTransform(translationX: pullX, y: 0.0).scaledBy(x: scale, y: scale)
        }
        restingSelectionPill.alpha = isScrubbing ? 0.0 : max(0.0, 1.0 - p * 1.35)
        if p > 0.01 && isScrubbing {
            resetScrubbingState(animated: false)
        }
    }

    func setScrubbingPreviewForTesting(active: Bool, slotIndex: Int) {
        guard !slotViews.isEmpty else { return }
        let clampedIdx = max(0, min(slotIndex, slotViews.count - 1))
        layoutIfNeeded()
        if active {
            isScrubbing = true
            scrubCancelledByExit = false
            contextMenuActive = false
            highlightedIndex = clampedIdx
            scrubContinuousSlot = CGFloat(clampedIdx)
            scrubVelocityX = 0
            onScrubbingStateChanged?(true)
            applySlotAppearances(activeIndex: clampedIdx)
            applySlotMagnification(continuousIndex: CGFloat(clampedIdx), animated: false)
            positionRestingPill(slotPosition: CGFloat(clampedIdx), animated: false)
            positionScrubbingLoupe(slotPosition: CGFloat(clampedIdx), animated: false, visible: true)
        } else {
            resetScrubbingState(animated: false)
        }
    }

    private func applySlotAppearances(activeIndex: Int) {
        let activeTint = MarcoColors.accentTint
        let inactiveTint = MarcoColors.secondaryText
        for (idx, slot) in slotViews.enumerated() {
            slot.updateSelected(idx == activeIndex, activeTint: activeTint, inactiveTint: inactiveTint)
        }
    }

    private func applySlotMagnification(continuousIndex: CGFloat?, animated: Bool) {
        guard scrollCollapseProgress <= 0.001 else { return }
        let apply = {
            for (idx, slot) in self.slotViews.enumerated() {
                if let c = continuousIndex {
                    let dist = abs(CGFloat(idx) - c)
                    let proximity = max(0.0, 1.0 - dist)
                    let eased = proximity * proximity * (3.0 - 2.0 * proximity)
                    let scale = 1.0 + 0.15 * eased
                    slot.transform = CGAffineTransform(scaleX: scale, y: scale)
                } else {
                    slot.transform = .identity
                }
            }
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.24,
                delay: 0,
                usingSpringWithDamping: 0.76,
                initialSpringVelocity: 0.3,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: apply
            )
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply()
            CATransaction.commit()
        }
    }

    private func slotMetrics(for slotPosition: CGFloat) -> (center: CGPoint, slotWidth: CGFloat, pillBounds: CGRect)? {
        guard !slotViews.isEmpty, slotsStack.bounds.width > 1.0 else { return nil }
        let stackFrame = slotsStack.frame
        let slotW = stackFrame.width / CGFloat(slotViews.count)
        let clamped = max(0.0, min(slotPosition, CGFloat(slotViews.count - 1)))
        let insetX: CGFloat = 2.0
        let width = max(slotW - insetX * 2.0, 36.0)
        let minPillH: CGFloat = isCompactLandscape ? 38.0 : 44.0
        let height = max(stackFrame.height, minPillH)
        let centerX = stackFrame.minX + (clamped + 0.5) * slotW
        let centerY = stackFrame.midY
        return (CGPoint(x: centerX, y: centerY), slotW, CGRect(x: 0, y: 0, width: width, height: height))
    }

    private func positionRestingPill(slotPosition: CGFloat, animated: Bool) {
        guard let metrics = slotMetrics(for: slotPosition) else { return }
        let pillAlpha: CGFloat = (isScrubbing && !scrubCancelledByExit)
            ? 0.0
            : max(0.0, 1.0 - scrollCollapseProgress * 1.35)

        let apply = {
            self.restingSelectionPill.bounds = metrics.pillBounds
            self.restingSelectionPill.center = metrics.center
            self.restingSelectionPill.layer.cornerRadius = metrics.pillBounds.height * 0.5
            self.restingSelectionPill.alpha = pillAlpha
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.32,
                delay: 0,
                usingSpringWithDamping: 0.80,
                initialSpringVelocity: 0.35,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: apply
            )
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            apply()
            CATransaction.commit()
        }
    }

    private func positionScrubbingLoupe(slotPosition: CGFloat, animated: Bool, visible: Bool) {
        guard let metrics = slotMetrics(for: slotPosition) else { return }
        let loupeW = metrics.slotWidth + 28.0
        let baseH = isCompactLandscape
            ? MarcoFloatingDockView.compactLandscapeHeight
            : MarcoFloatingDockView.expandedHeight
        let loupeH = max(bounds.height, baseH) + (isCompactLandscape ? 14.0 : 20.0)
        let targetBounds = CGRect(x: 0, y: 0, width: loupeW, height: loupeH)
        let targetCenter = CGPoint(x: metrics.center.x, y: bounds.midY)
        let targetAlpha: CGFloat = visible ? 1.0 : Self.restingLoupeAlpha

        let targetTransform: CGAffineTransform
        if visible {
            let speedNorm = min(abs(scrubVelocityX) / 1400.0, 1.0)
            let stretchX: CGFloat = 1.0 + speedNorm * 0.12
            let stretchY: CGFloat = 1.0 - speedNorm * 0.05
            targetTransform = CGAffineTransform(scaleX: stretchX, y: stretchY)
        } else {
            targetTransform = CGAffineTransform(scaleX: 0.88, y: 0.88)
        }

        // Only recompute bounds, cornerRadius, UIBezierPath shadowPath, and child frames when size changes.
        if targetBounds.size != lastLoupeBounds.size {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            lastLoupeBounds = targetBounds
            let shadowPath = UIBezierPath(
                roundedRect: targetBounds,
                cornerRadius: targetBounds.height * 0.5
            ).cgPath
            cachedLoupeShadowPath = shadowPath
            scrubbingLoupeShadowView.bounds = targetBounds
            scrubbingLoupeShadowView.layer.shadowPath = shadowPath
            scrubbingLoupeGlassView.frame = targetBounds
            if !Self.usesNativeGlass26 {
                scrubbingLoupeGlassView.layer.cornerRadius = targetBounds.height * 0.5
            }
            scrubbingLoupeSpecularLayer.frame = targetBounds
            CATransaction.commit()
        }

        if visible && scrubbingLoupeShadowView.alpha < 0.02 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            scrubbingLoupeShadowView.center = targetCenter
            scrubbingLoupeShadowView.transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
            CATransaction.commit()
        }

        let applyMotion = {
            self.scrubbingLoupeShadowView.center = targetCenter
            self.scrubbingLoupeShadowView.transform = targetTransform
            if abs(self.scrubbingLoupeShadowView.alpha - targetAlpha) > 0.0005 {
                self.scrubbingLoupeShadowView.alpha = targetAlpha
            }
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: visible ? 0.22 : 0.26,
                delay: 0,
                usingSpringWithDamping: visible ? 0.74 : 0.82,
                initialSpringVelocity: 0.35,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: applyMotion
            )
        } else {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyMotion()
            CATransaction.commit()
        }
    }

    private func indexForX(_ x: CGFloat) -> (index: Int, continuous: CGFloat) {
        guard !slotViews.isEmpty, slotsStack.bounds.width > 1.0 else { return (0, 0) }
        let localX = x - slotsStack.frame.minX
        let slotW = slotsStack.frame.width / CGFloat(slotViews.count)
        let raw = (localX / slotW) - 0.5
        let clamped = max(0.0, min(raw, CGFloat(slotViews.count - 1)))
        let nearest = max(0, min(Int(round(clamped)), slotViews.count - 1))
        return (nearest, clamped)
    }

    // MARK: - Direct Touch & Oversized Protruding Liquid Glass Scrubbing

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        dismissActiveTabMenu()
        guard let touch = touches.first, !slotViews.isEmpty else { return }
        let pt = touch.location(in: self)
        let (idx, continuous) = indexForX(pt.x)
        touchDownPoint = pt
        hasDraggedHorizontally = false
        isScrubbing = true
        scrubCancelledByExit = false
        scrubContinuousSlot = continuous
        lastScrubX = pt.x
        lastScrubTimestamp = touch.timestamp
        scrubVelocityX = 0
        highlightedIndex = idx
        selectionFeedback.prepare()
        onScrubbingStateChanged?(true)
        applySlotAppearances(activeIndex: idx)
        applySlotMagnification(continuousIndex: continuous, animated: true)
        positionRestingPill(slotPosition: CGFloat(idx), animated: false)
        positionScrubbingLoupe(slotPosition: continuous, animated: true, visible: true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, !slotViews.isEmpty else { return }
        let pt = touch.location(in: self)

        if let start = touchDownPoint, abs(pt.x - start.x) > 8.0 {
            hasDraggedHorizontally = true
            if contextMenuActive || tabMenuAnchorButton != nil {
                dismissActiveTabMenu()
            }
            if let longPress = tabMenuLongPress, longPress.state == .began || longPress.state == .changed {
                longPress.isEnabled = false
                longPress.isEnabled = true
            }
            if !isScrubbing {
                isScrubbing = true
                onScrubbingStateChanged?(true)
            }
        }

        guard isScrubbing, !contextMenuActive else { return }

        let commitZone = bounds.insetBy(dx: -24.0, dy: -32.0)
        if !commitZone.contains(pt) {
            if !scrubCancelledByExit {
                scrubCancelledByExit = true
                applySlotAppearances(activeIndex: selectedIndex)
                applySlotMagnification(continuousIndex: nil, animated: true)
                positionRestingPill(slotPosition: CGFloat(selectedIndex), animated: true)
                positionScrubbingLoupe(slotPosition: CGFloat(selectedIndex), animated: true, visible: false)
            }
            return
        }
        let wasCancelledByExit = scrubCancelledByExit
        scrubCancelledByExit = false

        let dt = max(0.004, touch.timestamp - lastScrubTimestamp)
        if let prevX = lastScrubX {
            let instantV = (pt.x - prevX) / CGFloat(dt)
            scrubVelocityX = scrubVelocityX * 0.6 + instantV * 0.4
        }
        lastScrubX = pt.x
        lastScrubTimestamp = touch.timestamp

        let (idx, continuous) = indexForX(pt.x)
        scrubContinuousSlot = continuous
        let indexChanged = (idx != highlightedIndex)
        if indexChanged || wasCancelledByExit {
            highlightedIndex = idx
            if indexChanged {
                selectionFeedback.selectionChanged()
            }
            applySlotAppearances(activeIndex: idx)
        }
        applySlotMagnification(continuousIndex: continuous, animated: wasCancelledByExit)
        if wasCancelledByExit || (indexChanged && restingSelectionPill.alpha > 0.01) {
            positionRestingPill(slotPosition: CGFloat(idx), animated: false)
        }
        positionScrubbingLoupe(slotPosition: continuous, animated: wasCancelledByExit, visible: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchDownPoint = nil
        hasDraggedHorizontally = false
        guard isScrubbing else { return }
        let shouldCommit = !scrubCancelledByExit && !contextMenuActive
        let chosenIndex = highlightedIndex
        if shouldCommit, chosenIndex >= 0, chosenIndex < slotViews.count {
            let didChange = (chosenIndex != selectedIndex)
            selectedIndex = chosenIndex
            highlightedIndex = chosenIndex
            resetScrubbingState(animated: true)
            let chosenSlot = slotViews[chosenIndex]
            chosenSlot.playSelectMotion()
            if didChange {
                selectionFeedback.selectionChanged()
            }
            onSelectSection?(chosenSlot.section)
        } else {
            resetScrubbingState(animated: true)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchDownPoint = nil
        hasDraggedHorizontally = false
        resetScrubbingState(animated: true)
    }

    private func resetScrubbingState(animated: Bool) {
        let wasScrubbing = isScrubbing
        isScrubbing = false
        scrubCancelledByExit = false
        scrubContinuousSlot = nil
        lastScrubX = nil
        scrubVelocityX = 0
        highlightedIndex = selectedIndex
        applySlotAppearances(activeIndex: selectedIndex)
        applySlotMagnification(continuousIndex: nil, animated: animated)
        positionRestingPill(slotPosition: CGFloat(selectedIndex), animated: animated)
        positionScrubbingLoupe(slotPosition: CGFloat(selectedIndex), animated: animated, visible: false)
        if wasScrubbing {
            onScrubbingStateChanged?(false)
        }
    }

    // MARK: - Non-Lifting Long-Press Menu (MarcoEphemeralMenuAnchorButton)

    private func dismissActiveTabMenu() {
        tabMenuAnchorButton?.contextMenuInteraction?.dismissMenu()
        legacyContextMenuInteraction?.dismissMenu()
        tearDownTabMenuAnchor()
    }

    private func tearDownTabMenuAnchor() {
        tabMenuAnchorButton?.removeFromSuperview()
        tabMenuAnchorButton = nil
        contextMenuActive = false
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let longPress = tabMenuLongPress, gestureRecognizer === longPress else {
            return super.gestureRecognizerShouldBegin(gestureRecognizer)
        }
        guard !hasDraggedHorizontally, !slotViews.isEmpty, !isHidden, alpha > 0.5, window != nil else {
            return false
        }
        let loc = longPress.location(in: self)
        if let start = touchDownPoint, abs(loc.x - start.x) > 8.0 {
            return false
        }
        let (idx, _) = indexForX(loc.x)
        guard idx >= 0, idx < slotViews.count else { return false }
        return menuProvider?(slotViews[idx].section) != nil
    }

    @objc private func handleTabMenuLongPress(_ gesture: UILongPressGestureRecognizer) {
        guard gesture.state == .began, !hasDraggedHorizontally else { return }
        let loc = gesture.location(in: self)
        if let start = touchDownPoint, abs(loc.x - start.x) > 8.0 {
            return
        }
        let (idx, _) = indexForX(loc.x)
        if #available(iOS 17.4, *) {
            presentTabMenuAnchored(at: idx)
        }
    }

    @available(iOS 17.4, *)
    private func presentTabMenuAnchored(at idx: Int) {
        guard idx >= 0, idx < slotViews.count, window != nil else { return }
        let section = slotViews[idx].section
        guard let menu = menuProvider?(section),
              let metrics = slotMetrics(for: CGFloat(idx))
        else { return }

        tearDownTabMenuAnchor()
        resetScrubbingState(animated: true)

        let anchorBtn = MarcoEphemeralMenuAnchorButton(type: .system)
        let anchorW = min(max(metrics.pillBounds.width * 0.36, 16.0), 28.0)
        // Strictly above top rim of the bottom Dock so UIMenu pops upward without covering or lifting the Dock.
        anchorBtn.frame = CGRect(
            x: metrics.center.x - anchorW * 0.5,
            y: -10.0,
            width: anchorW,
            height: 2.0
        )
        anchorBtn.backgroundColor = .clear
        anchorBtn.tintColor = .clear
        anchorBtn.alpha = 0.02
        anchorBtn.isAccessibilityElement = false
        anchorBtn.preferredMenuElementOrder = .fixed
        anchorBtn.menu = menu
        anchorBtn.showsMenuAsPrimaryAction = true
        anchorBtn.onMenuEnded = { [weak self, weak anchorBtn] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak anchorBtn] in
                guard let self = self else {
                    anchorBtn?.removeFromSuperview()
                    return
                }
                if let btn = anchorBtn, self.tabMenuAnchorButton === btn {
                    self.tearDownTabMenuAnchor()
                } else {
                    anchorBtn?.removeFromSuperview()
                }
            }
        }
        addSubview(anchorBtn)
        tabMenuAnchorButton = anchorBtn
        contextMenuActive = true
        MarcoHaptics.medium()
        anchorBtn.performPrimaryAction()
    }

    // iOS 14–17.3 fallback: invisible 2pt preview anchor so nothing lifts
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configurationForMenuAtLocation location: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard !hasDraggedHorizontally, !slotViews.isEmpty, !isHidden, alpha > 0.5 else { return nil }
        let (idx, _) = indexForX(location.x)
        guard idx >= 0, idx < slotViews.count else { return nil }
        let section = slotViews[idx].section
        guard let menu = menuProvider?(section) else { return nil }
        contextMenuActive = true
        resetScrubbingState(animated: true)
        return UIContextMenuConfiguration(identifier: NSNumber(value: idx), previewProvider: nil) { _ in
            menu
        }
    }

    private func invisiblePreview(for configuration: UIContextMenuConfiguration) -> UITargetedPreview? {
        guard let num = configuration.identifier as? NSNumber,
              window != nil,
              let metrics = slotMetrics(for: CGFloat(num.intValue))
        else { return nil }
        if legacyMenuAnchorDotView.superview !== self {
            addSubview(legacyMenuAnchorDotView)
        }
        legacyMenuAnchorDotView.frame = CGRect(x: metrics.center.x - 1.0, y: -10.0, width: 2.0, height: 2.0)
        let params = UIPreviewParameters()
        params.backgroundColor = .clear
        params.visiblePath = UIBezierPath(rect: legacyMenuAnchorDotView.bounds)
        params.shadowPath = UIBezierPath()
        return UITargetedPreview(view: legacyMenuAnchorDotView, parameters: params)
    }

    @available(iOS 16.0, *)
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configuration: UIContextMenuConfiguration,
        highlightPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        invisiblePreview(for: configuration)
    }

    @available(iOS 16.0, *)
    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        configuration: UIContextMenuConfiguration,
        dismissalPreviewForItemWithIdentifier identifier: any NSCopying
    ) -> UITargetedPreview? {
        invisiblePreview(for: configuration)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForHighlightingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        invisiblePreview(for: configuration)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        previewForDismissingMenuWithConfiguration configuration: UIContextMenuConfiguration
    ) -> UITargetedPreview? {
        invisiblePreview(for: configuration)
    }

    func contextMenuInteraction(
        _ interaction: UIContextMenuInteraction,
        willEndFor configuration: UIContextMenuConfiguration,
        animator: UIContextMenuInteractionAnimating?
    ) {
        contextMenuActive = false
    }
}

// MARK: - Authentic Native Liquid Glass Floating Dock

/// Pure native Apple Liquid Glass Dock:
/// - **Zero intermediate `UIView` wrapper**: places the 3 sibling controls (`tabCapsule`, `searchButton`,
///   `logoButton`) directly inside `MarcoGlassContainerView` (`UIGlassContainerEffect(spacing: 10.0)`)
///   so iOS 26 renders genuine hardware optical glass merging as `spacing` animates `10pt -> 0pt`.
/// - **Zero dark drop shadows & zero flat gray `selectionLensView`**.
/// - **Collapsed Logo Popover Menu**: `logoButton.showsMenuAsPrimaryAction = true` presents a native
///   3-section inline `UIMenu` (`搜索影片` / 4 primary tabs with active checkmark / `回到顶部`).
/// - **120Hz ProMotion Zero-Allocation Scroll Morph**: `updateScrollCollapseProgress(_:)` mutates pure
///   GPU `transform` + `alpha` with `CATransaction.setDisableActions(true)`; `settleCollapseProgress(_:animated:)`
///   runs a single `UIViewPropertyAnimator(duration: 0.26, dampingRatio: 0.88)` only when scrolling settles.
public final class MarcoFloatingDockView: UIView {
    public static let expandedHeight: CGFloat = 62
    public static let compactLandscapeHeight: CGFloat = 48
    public static let collapsedDiameter: CGFloat = 62
    public static let pillSpacing: CGFloat = 10

    public var onSelectTab: ((AppSection) -> Void)?
    public var onSelectSearch: (() -> Void)?
    public var onScrollToTop: (() -> Void)?
    public var onMenuAction: ((MarcoDockMenuAction) -> Void)?

    public private(set) var selectedTab: AppSection = .home
    public var isSearchSelected: Bool = false

    /// Compact height mode (`48pt` vs portrait `62pt`) for iPhone horizontal orientation.
    public var isCompactLandscape: Bool = false {
        didSet {
            guard isCompactLandscape != oldValue else { return }
            applyCompactLandscapeMetrics()
        }
    }

    /// Current effective floating dock height (`48pt` in compact landscape, `62pt` otherwise).
    public var currentDockHeight: CGFloat {
        isCompactLandscape ? Self.compactLandscapeHeight : Self.expandedHeight
    }

    /// Scroll-shrink morph progress (`0.0` = expanded 4-tab capsule + search circle, `1.0` = collapsed brand logo button).
    public private(set) var collapseProgress: CGFloat = 0

    private let glassContainer = MarcoGlassContainerView(spacing: MarcoFloatingDockView.pillSpacing)
    private let tabCapsule = MarcoLiquidTabCapsuleView(frame: .zero)
    private let searchButton = UIButton(type: .system)
    private let logoButton = UIButton(type: .system)

    private var glassContainerHeightConstraint: NSLayoutConstraint?
    private var searchMaterialBackdrop: MarcoCircleMaterialBackdropView?
    private var logoMaterialBackdrop: MarcoCircleMaterialBackdropView?
    private var settleAnimator: UIViewPropertyAnimator?
    private var hasAppliedInitialMorph = false
    private var isTabCapsuleScrubbing = false
    private var lastLogoMenuSelectedTab: AppSection?
    private var lastLogoMenuInterfaceStyle: UIUserInterfaceStyle?

    /// Direct children inside the `UIGlassContainerEffect` contentView (exposed for structural QA assertions).
    public var dockGlassContentSubviews: [UIView] {
        glassContainer.contentView.subviews
    }

    /// Collapsed brand logo button (exposed for menu QA assertions).
    public var collapsedLogoButton: UIButton {
        logoButton
    }

    /// Detached circular Search glass button.
    public var searchActionButton: UIButton {
        searchButton
    }

    /// Oversized protruding Liquid Glass scrubbing loupe view (exposed for Simulator QA assertions).
    public var scrubbingLoupeViewForTesting: UIView {
        tabCapsule.scrubbingLoupeShadowView
    }

    /// Confirms all 4 Dock tab slots mount sculpted Rex 3D solid+shadow icons (exposed for Simulator QA assertions).
    public var hasRexSculptedTabIconsForTesting: Bool {
        tabCapsule.hasRexSculptedIcons
    }

    /// Deterministic Simulator QA hook to activate/deactivate the oversized protruding Liquid Glass loupe.
    public func setScrubbingPreviewForTesting(active: Bool, slotIndex: Int = 0) {
        layoutIfNeeded()
        tabCapsule.setScrubbingPreviewForTesting(active: active, slotIndex: slotIndex)
    }

    private static var usesNativeGlass26: Bool {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            return !UIAccessibility.isReduceTransparencyEnabled
        }
        #endif
        return false
    }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        settleAnimator?.stopAnimation(true)
        NotificationCenter.default.removeObserver(self)
    }

    public override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: currentDockHeight)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil && traitCollection.verticalSizeClass == .compact {
            isCompactLandscape = true
        }
    }

    private func applyCompactLandscapeMetrics() {
        glassContainerHeightConstraint?.constant = currentDockHeight
        tabCapsule.isCompactLandscape = isCompactLandscape
        configureGlassCircleButtons()
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func setupHierarchy() {
        overrideUserInterfaceStyle = .dark
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        accessibilityIdentifier = "marco.dock.container"

        glassContainer.translatesAutoresizingMaskIntoConstraints = false
        glassContainer.clipsToBounds = false
        glassContainer.subviews.forEach { $0.clipsToBounds = false }
        glassContainer.contentView.clipsToBounds = false
        addSubview(glassContainer)
        let heightConstraint = glassContainer.heightAnchor.constraint(equalToConstant: currentDockHeight)
        glassContainerHeightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            glassContainer.topAnchor.constraint(equalTo: topAnchor),
            glassContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            heightConstraint,
        ])

        // Mount strictly 3 direct sibling controls inside UIGlassContainerEffect.contentView
        // (ZERO intermediate UIView wrapper so iOS 26 optical glass merging remains intact).
        let contentParent = glassContainer.contentView

        tabCapsule.clipsToBounds = false
        tabCapsule.layer.shadowOpacity = 0
        tabCapsule.onSelectSection = { [weak self] section in
            guard let self = self else { return }
            self.selectedTab = section
            self.isSearchSelected = false
            self.rebuildLogoMenu()
            self.onSelectTab?(section)
        }
        tabCapsule.menuProvider = { [weak self] section in
            self?.makeMenu(for: section)
        }
        tabCapsule.onScrubbingStateChanged = { [weak self] active in
            guard let self = self else { return }
            self.isTabCapsuleScrubbing = active
            let host = self.glassContainer.contentView
            if active && self.collapseProgress < 0.05 {
                host.bringSubviewToFront(self.tabCapsule)
            } else {
                host.bringSubviewToFront(self.searchButton)
                host.bringSubviewToFront(self.logoButton)
            }
        }
        contentParent.addSubview(tabCapsule)

        searchButton.accessibilityIdentifier = "marco.dock.search"
        searchButton.accessibilityLabel = "搜索"
        searchButton.isExclusiveTouch = true
        searchButton.layer.shadowOpacity = 0
        searchButton.addTarget(self, action: #selector(handleSearchTapped), for: .touchUpInside)
        contentParent.addSubview(searchButton)

        logoButton.accessibilityIdentifier = "marco.dock.collapsed_logo"
        logoButton.accessibilityLabel = "快捷导航"
        logoButton.isExclusiveTouch = true
        logoButton.layer.shadowOpacity = 0
        logoButton.showsMenuAsPrimaryAction = true
        if #available(iOS 16.0, *) {
            logoButton.preferredMenuElementOrder = .fixed
        }
        contentParent.addSubview(logoButton)

        configureGlassCircleButtons()
        rebuildLogoMenu()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleReduceTransparencyChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )
    }

    @objc private func handleReduceTransparencyChanged() {
        configureGlassCircleButtons()
        setNeedsLayout()
    }

    private static func scaledBrandLogoImage(sideLength: CGFloat = 30) -> UIImage? {
        let base = UIImage(named: "BrandLogoMark")
            ?? MarcoSymbols.image("film.fill", pointSize: sideLength * 0.73, weight: .semibold, hierarchicalColor: MarcoColors.accentTint)
        guard let source = base else { return nil }
        let target = CGSize(width: sideLength, height: sideLength)
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(UIScreen.main.scale, 2.0)
        format.opaque = false
        let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            let scale = min(target.width / max(source.size.width, 1), target.height / max(source.size.height, 1))
            let drawSize = CGSize(width: source.size.width * scale, height: source.size.height * scale)
            let rect = CGRect(
                x: (target.width - drawSize.width) * 0.5,
                y: (target.height - drawSize.height) * 0.5,
                width: drawSize.width,
                height: drawSize.height
            )
            source.draw(in: rect)
        }
        return rendered.withRenderingMode(.alwaysOriginal)
    }

    private func configureGlassCircleButtons() {
        let fg: UIColor = .white
        let searchPointSize: CGFloat = isCompactLandscape ? 17 : 20
        let logoSide: CGFloat = isCompactLandscape ? 24 : 30
        let searchImg = MarcoSymbols.image("magnifyingglass", pointSize: searchPointSize, weight: .semibold, hierarchicalColor: fg)
        let logoImg = Self.scaledBrandLogoImage(sideLength: logoSide)

        configureCircleButton(searchButton, image: searchImg, fg: fg, backdrop: &searchMaterialBackdrop)
        configureCircleButton(logoButton, image: logoImg, fg: fg, backdrop: &logoMaterialBackdrop)
        logoButton.showsMenuAsPrimaryAction = true
    }

    private func configureCircleButton(
        _ button: UIButton,
        image: UIImage?,
        fg: UIColor,
        backdrop: inout MarcoCircleMaterialBackdropView?
    ) {
        button.overrideUserInterfaceStyle = .dark
        if #available(iOS 17.0, *) {
            button.isSymbolAnimationEnabled = true
        }
        #if compiler(>=6.2)
        if #available(iOS 26.0, *), !UIAccessibility.isReduceTransparencyEnabled {
            backdrop?.removeFromSuperview()
            backdrop = nil
            var cfg = UIButton.Configuration.glass()
            cfg.image = image
            cfg.baseBackgroundColor = MarcoGlassSurfaceView.smokedTintColor
            cfg.baseForegroundColor = fg
            cfg.cornerStyle = .capsule
            cfg.contentInsets = .zero
            button.configuration = cfg
            button.cornerConfiguration = .capsule()
            return
        }
        #endif

        if backdrop == nil {
            let mat = MarcoCircleMaterialBackdropView()
            mat.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            mat.frame = button.bounds
            button.insertSubview(mat, at: 0)
            backdrop = mat
        }
        if #available(iOS 15.0, *) {
            var cfg = UIButton.Configuration.plain()
            cfg.image = image
            cfg.baseForegroundColor = fg
            cfg.contentInsets = .zero
            button.configuration = cfg
        } else {
            button.setImage(image, for: .normal)
            button.tintColor = fg
            button.backgroundColor = .clear
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let cw = bounds.width
        let ch = bounds.height
        guard cw > 1.0, ch > 1.0 else { return }

        let circleSize = min(currentDockHeight, ch)
        let gap = Self.pillSpacing
        let centerY = ch * 0.5
        let rightCenterX = cw - circleSize * 0.5

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let tabW = max(cw - circleSize - gap, 132.0)
        tabCapsule.bounds = CGRect(x: 0, y: 0, width: tabW, height: circleSize)
        tabCapsule.center = CGPoint(x: tabW * 0.5, y: centerY)

        searchButton.bounds = CGRect(x: 0, y: 0, width: circleSize, height: circleSize)
        searchButton.center = CGPoint(x: rightCenterX, y: centerY)
        searchMaterialBackdrop?.frame = searchButton.bounds

        logoButton.bounds = CGRect(x: 0, y: 0, width: circleSize, height: circleSize)
        logoButton.center = CGPoint(x: rightCenterX, y: centerY)
        logoMaterialBackdrop?.frame = logoButton.bounds

        let contentParent = glassContainer.contentView
        if isTabCapsuleScrubbing && collapseProgress < 0.05 {
            contentParent.bringSubviewToFront(tabCapsule)
        } else {
            contentParent.bringSubviewToFront(searchButton)
            contentParent.bringSubviewToFront(logoButton)
        }

        applyScrollMorph(progress: collapseProgress)
        CATransaction.commit()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            configureGlassCircleButtons()
            tabCapsule.refreshAppearance()
            rebuildLogoMenu()
        }
        if previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass,
           traitCollection.verticalSizeClass != .unspecified
        {
            isCompactLandscape = (traitCollection.verticalSizeClass == .compact)
        }
    }

    /// Pass touches in transparent gaps cleanly through to content underneath.
    public override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled else { return nil }
        if collapseProgress >= 0.5 {
            let local = convert(point, to: logoButton)
            if !logoButton.isHidden, logoButton.isUserInteractionEnabled, logoButton.bounds.contains(local) {
                return logoButton.hitTest(local, with: event)
            }
            return nil
        }
        let tabPt = convert(point, to: tabCapsule)
        if !tabCapsule.isHidden, tabCapsule.isUserInteractionEnabled, tabCapsule.bounds.contains(tabPt) {
            return tabCapsule.hitTest(tabPt, with: event)
        }
        let searchPt = convert(point, to: searchButton)
        if !searchButton.isHidden, searchButton.isUserInteractionEnabled, searchButton.bounds.contains(searchPt) {
            return searchButton.hitTest(searchPt, with: event)
        }
        return nil
    }

    // MARK: - Public Controls

    public func setSelectedTab(_ section: AppSection, animated: Bool = true) {
        let resolved: AppSection = AppSection.compactTabs.contains(section) ? section : .home
        let nextSearchSelected = (section == .search)
        if selectedTab == resolved && isSearchSelected == nextSearchSelected {
            return
        }
        selectedTab = resolved
        isSearchSelected = nextSearchSelected
        tabCapsule.setSelectedSection(resolved, animated: animated)
        rebuildLogoMenu()
    }

    /// 120Hz zero-allocation scroll update called continuously inside `scrollViewDidScroll`
    /// (both during active drag and momentum deceleration). Never spawns spring animations.
    public func updateScrollCollapseProgress(_ rawProgress: CGFloat) {
        let p = max(0.0, min(rawProgress, 1.0))
        if hasAppliedInitialMorph && abs(p - collapseProgress) < 0.002 {
            return
        }
        if let anim = settleAnimator {
            anim.stopAnimation(true)
            settleAnimator = nil
        }
        collapseProgress = p
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        applyScrollMorph(progress: p)
        CATransaction.commit()
    }

    /// Single smooth settle animation invoked ONLY when scrolling/decelerating ends or on explicit state snap.
    public func settleCollapseProgress(_ rawTarget: CGFloat, animated: Bool) {
        let target = max(0.0, min(rawTarget, 1.0))
        if let anim = settleAnimator {
            anim.stopAnimation(true)
            settleAnimator = nil
        }
        if !animated || UIAccessibility.isReduceMotionEnabled || abs(target - collapseProgress) < 0.004 || window == nil {
            collapseProgress = target
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyScrollMorph(progress: target)
            CATransaction.commit()
            return
        }
        collapseProgress = target
        // Ensure target controls are unhidden before animator interpolates alpha/transform.
        if target < 0.5 {
            tabCapsule.isHidden = false
            searchButton.isHidden = false
        } else {
            logoButton.isHidden = false
        }
        let animator = UIViewPropertyAnimator(duration: 0.26, dampingRatio: 0.88) { [weak self] in
            guard let self = self else { return }
            self.applyScrollMorph(progress: target, allowHiding: false)
        }
        animator.isUserInteractionEnabled = true
        animator.addCompletion { [weak self] position in
            guard let self = self, position == .end else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.applyScrollMorph(progress: self.collapseProgress, allowHiding: true)
            CATransaction.commit()
            self.settleAnimator = nil
        }
        settleAnimator = animator
        animator.startAnimation()
    }

    /// Backwards-compatible wrapper forwarding to `settleCollapseProgress` or `updateScrollCollapseProgress`.
    public func setCollapseProgress(_ progress: CGFloat, animated: Bool) {
        if animated {
            settleCollapseProgress(progress, animated: true)
        } else {
            updateScrollCollapseProgress(progress)
        }
    }

    // MARK: - Optical Morph Geometry

    private func applyScrollMorph(progress rawProgress: CGFloat, allowHiding: Bool = true) {
        let p = max(0.0, min(rawProgress, 1.0))
        guard bounds.width > 1.0, logoButton.bounds.width > 1.0 else {
            hasAppliedInitialMorph = false
            return
        }

        let settledCollapsed = p >= 0.995
        let settledExpanded = p <= 0.005
        let dx = logoButton.center.x - tabCapsule.center.x
        let tabTx = dx * p
        let tabScaleX = max(0.08, 1.0 - 0.90 * p)
        let tabScaleY = max(0.28, 1.0 - 0.62 * p)
        let spinScale: CGFloat = (settledCollapsed || settledExpanded) ? 1.0 : (1.0 - 0.08 * sin(p * .pi))
        let searchAngle: CGFloat = settledExpanded ? 0.0 : p * .pi
        let logoAngle: CGFloat = settledCollapsed ? 0.0 : (p - 1.0) * .pi
        let searchAlpha: CGFloat = settledCollapsed ? 0.0 : max(0.0, min(1.0, (0.62 - p) / 0.28))
        let logoAlpha: CGFloat = settledCollapsed ? 1.0 : max(0.0, min(1.0, (p - 0.34) / 0.28))

        // Animate UIGlassContainerEffect.spacing 10pt -> 0pt for genuine iOS 26 optical liquid merge.
        glassContainer.spacing = max(0.0, Self.pillSpacing * (1.0 - p))

        tabCapsule.setScrollCollapseProgress(p)
        if allowHiding {
            tabCapsule.isHidden = settledCollapsed
        }
        tabCapsule.alpha = settledCollapsed ? 0.0 : max(0.0, 1.0 - p * 1.15)
        tabCapsule.transform = settledExpanded
            ? .identity
            : CGAffineTransform(translationX: tabTx, y: 0.0).scaledBy(x: tabScaleX, y: tabScaleY)

        if allowHiding {
            searchButton.isHidden = settledCollapsed
        }
        searchButton.alpha = searchAlpha
        searchButton.transform = settledExpanded
            ? .identity
            : CGAffineTransform(rotationAngle: searchAngle).scaledBy(x: spinScale, y: spinScale)

        if allowHiding {
            logoButton.isHidden = settledExpanded
        }
        logoButton.alpha = logoAlpha
        logoButton.transform = settledCollapsed
            ? .identity
            : CGAffineTransform(rotationAngle: logoAngle).scaledBy(x: spinScale, y: spinScale)

        tabCapsule.isUserInteractionEnabled = !settledCollapsed && p < 0.35
        searchButton.isUserInteractionEnabled = !settledCollapsed && p < 0.5
        logoButton.isUserInteractionEnabled = settledCollapsed || p >= 0.5
        hasAppliedInitialMorph = true
    }

    // MARK: - Collapsed Logo 3-Section Inline UIMenu (Aligned with MarcoLiquidGlass.swift:5216-5260)

    public func rebuildLogoMenu() {
        let style = traitCollection.userInterfaceStyle
        if logoButton.menu != nil,
           lastLogoMenuSelectedTab == selectedTab,
           lastLogoMenuInterfaceStyle == style
        {
            return
        }
        lastLogoMenuSelectedTab = selectedTab
        lastLogoMenuInterfaceStyle = style

        // Section 1 (.displayInline): Search
        let searchAction = UIAction(
            title: "搜索影片",
            image: MarcoSymbols.image("magnifyingglass", pointSize: 15, weight: .medium)
        ) { [weak self] _ in
            MarcoHaptics.selection()
            self?.onSelectSearch?()
        }
        let searchGroup = UIMenu(title: "", options: .displayInline, children: [searchAction])

        // Section 2 (.displayInline): 4 Primary Tabs with active checkmark state
        let navActions: [UIAction] = AppSection.compactTabs.map { section in
            let isSelected = (section == selectedTab)
            let symbol = isSelected ? section.selectedSymbolName : section.symbolName
            return UIAction(
                title: section.title,
                image: MarcoSymbols.image(symbol, pointSize: 15, weight: .medium),
                state: isSelected ? .on : .off
            ) { [weak self] _ in
                guard let self = self else { return }
                MarcoHaptics.selection()
                self.setSelectedTab(section, animated: true)
                self.settleCollapseProgress(0.0, animated: true)
                self.onSelectTab?(section)
            }
        }
        let navGroup = UIMenu(title: "", options: .displayInline, children: navActions)

        // Section 3 (.displayInline): Scroll to Top
        let topAction = UIAction(
            title: "回到顶部",
            image: MarcoSymbols.image("arrow.up.to.line", pointSize: 15, weight: .medium)
        ) { [weak self] _ in
            guard let self = self else { return }
            MarcoHaptics.light()
            self.settleCollapseProgress(0.0, animated: true)
            self.onScrollToTop?()
        }
        let topGroup = UIMenu(title: "", options: .displayInline, children: [topAction])

        logoButton.menu = UIMenu(title: "", children: [searchGroup, navGroup, topGroup])
        logoButton.showsMenuAsPrimaryAction = true
    }

    // MARK: - Actions

    @objc private func handleSearchTapped() {
        if #available(iOS 17.0, *) {
            searchButton.imageView?.addSymbolEffect(.bounce, options: .nonRepeating, animated: true)
        }
        MarcoHaptics.light()
        isSearchSelected = true
        onSelectSearch?()
    }

    // MARK: - Per-Tab Long-Press Shortcut Menus

    private func makeMenu(for section: AppSection) -> UIMenu? {
        let store = AppStateStore.shared
        switch section {
        case .home:
            let refresh = UIAction(
                title: "刷新首页",
                image: MarcoSymbols.image("arrow.clockwise", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.refreshHome) }
            let switchSource = UIAction(
                title: "切换片源",
                image: MarcoSymbols.image("arrow.triangle.2.circlepath", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.switchSource) }
            let switchDepot = UIAction(
                title: "切换子仓库",
                image: MarcoSymbols.image("folder.badge.gear", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.switchDepot) }
            let top = UIAction(
                title: "回到顶部",
                image: MarcoSymbols.image("arrow.up.to.line", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.scrollToTop) }
            return UIMenu(title: "主页", children: [refresh, switchSource, switchDepot, top])

        case .live:
            let hideUnreachable = store.storage.preferences().liveHideUnreachable
            let importLive = UIAction(
                title: "导入直播源",
                image: MarcoSymbols.image("plus.circle", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.importLive) }
            let manageLive = UIAction(
                title: "管理直播源",
                image: MarcoSymbols.image("antenna.radiowaves.left.and.right", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.manageLive) }
            let refreshLive = UIAction(
                title: "刷新频道",
                image: MarcoSymbols.image("arrow.clockwise", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.refreshLive) }
            let toggleUnreachable = UIAction(
                title: hideUnreachable ? "显示失效频道" : "隐藏失效频道",
                image: MarcoSymbols.image(hideUnreachable ? "eye.fill" : "eye.slash", pointSize: 15),
                state: hideUnreachable ? .on : .off
            ) { [weak self] _ in self?.onMenuAction?(.toggleHideUnreachable) }
            return UIMenu(title: "电视直播", children: [importLive, manageLive, refreshLive, toggleUnreachable])

        case .library:
            let fav = UIAction(
                title: "我的收藏",
                image: MarcoSymbols.image("heart.fill", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.libraryFavorites) }
            let hist = UIAction(
                title: "观影记录",
                image: MarcoSymbols.image("clock.fill", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.libraryHistory) }
            let dl = UIAction(
                title: "离线下载管理",
                image: MarcoSymbols.image("arrow.down.circle.fill", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.libraryDownloads) }
            let personal = UIAction(
                title: "个人媒体库",
                image: MarcoSymbols.image("server.rack", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.libraryPersonal) }
            let addLib = UIAction(
                title: "+ 添加个人资源库",
                image: MarcoSymbols.image("plus.circle.fill", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.libraryAdd) }
            let primaryGroup = UIMenu(title: "", options: .displayInline, children: [fav, hist, dl, personal])
            return UIMenu(title: "我的", children: [primaryGroup, addLib])

        case .settings:
            let configCenter = UIAction(
                title: "网盘配置中心",
                image: MarcoSymbols.image("cloud.fill", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.openConfigCenter) }
            let sources = UIAction(
                title: "片源与订阅管理",
                image: MarcoSymbols.image("globe", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.settingsSources) }
            let netdisk = UIAction(
                title: "网盘账号",
                image: MarcoSymbols.image("externaldrive.fill.badge.icloud", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.settingsNetdisk) }
            let cloudSync = UIAction(
                title: "云同步与快传",
                image: MarcoSymbols.image("icloud.and.arrow.up", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.settingsCloudSync) }
            let aiLab = UIAction(
                title: "AI 观影实验室",
                image: MarcoSymbols.image("sparkles", pointSize: 15)
            ) { [weak self] _ in self?.onMenuAction?(.settingsAiLab) }
            return UIMenu(title: "设置", children: [configCenter, sources, netdisk, cloudSync, aiLab])

        case .search, .discover:
            return nil
        }
    }
}
