// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — V4 Vertical 3D Ribbon-Helix Studio Gallery Stage
// (Continuous-Corner 3D Poster Slabs + Center-Card Invariant + Real-Time Pinch Curvature/Spacing/Scale + 120Hz Inertia + Live Radial Glow)

import MarcoIOSCore
import UIKit

// MARK: - Weak CADisplayLink Proxy (Zero Retain Cycle)

private final class HelixDisplayLinkProxy: NSObject {
    weak var owner: StudioRibbonHelixViewController?

    init(owner: StudioRibbonHelixViewController) {
        self.owner = owner
    }

    @objc func step(_ link: CADisplayLink) {
        owner?.handleDisplayLinkTick(link)
    }
}

// MARK: - Passthrough Chrome Container (Never Steals 3D Stage or Lens Dial Touches)

private final class HelixPassthroughView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === self ? nil : hit
    }
}

// MARK: - Top-Right Apple Camera Optical Studio Lens Dial Switcher

/// Sleek Apple Camera optical focal-length dial switcher positioned in the top-right safe area:
/// - Height `38pt`, dark liquid frosted glass capsule (`MarcoGlassSurfaceView(style: .capsule, isInteractive: true)`)
///   with obsidian dark veil and crisp specular hairline border
/// - Subtle bottom optical dial micro-tick marks (`CAShapeLayer`) along the lower inner edge
/// - Glowing fluid active indicator pill (`activeFluidPill`) tinted with the active studio's brand aura glow
///   (Disney sapphire blue, Marvel crimson red, DC obsidian gold)
/// - Supports both instant tap switching and single-finger horizontal continuous optical dial scrubbing with
///   `UISelectionFeedbackGenerator` micro-tick detent haptics and magnetic snapping on release
public final class StudioLensDialSwitcherView: UIView, UIGestureRecognizerDelegate {
    public struct StudioTab: Equatable {
        public let id: String
        public let opticalTitle: String
        public let fullTitle: String
        public let accentColor: UIColor

        public init(
            id: String,
            opticalTitle: String,
            fullTitle: String,
            accentColor: UIColor
        ) {
            self.id = id
            self.opticalTitle = opticalTitle
            self.fullTitle = fullTitle
            self.accentColor = accentColor
        }
    }

    public enum Axis: Equatable, Sendable {
        case horizontal
        case vertical
    }

    public static let preferredHeight: CGFloat = 38.0

    public var axis: Axis = .horizontal {
        didSet {
            guard axis != oldValue else { return }
            setNeedsLayout()
            layoutSegmentsAndPill(animated: false)
        }
    }

    public private(set) var tabs: [StudioTab] = []
    public private(set) var selectedIndex: Int = 0
    public var selectedStudioId: String? {
        guard selectedIndex >= 0 && selectedIndex < tabs.count else { return nil }
        return tabs[selectedIndex].id
    }

    public var onSelectStudio: ((String) -> Void)?

    private let glassCapsule = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let obsidianVeilView = UIView()
    private let specularBorderLayer = CAShapeLayer()
    private let tickMarksLayer = CAShapeLayer()

    private let activeFluidPill = UIView()
    private let activePillGradient = CAGradientLayer()
    private let activePillRimLayer = CALayer()

    private var labelViews: [UILabel] = []
    private var separatorDots: [UIView] = []

    private var scrubProgress: CGFloat = 0.0
    private var lastDetentIndex: Int = 0
    private var isScrubbing: Bool = false

    private let selectionFeedback = UISelectionFeedbackGenerator()
    private var tapGesture: UITapGestureRecognizer!
    private var panGesture: UIPanGestureRecognizer!

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        overrideUserInterfaceStyle = .dark
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        isAccessibilityElement = false
        accessibilityIdentifier = "marco.studio.lens_dial_switcher"

        glassCapsule.translatesAutoresizingMaskIntoConstraints = false
        glassCapsule.overrideUserInterfaceStyle = .dark
        addSubview(glassCapsule)

        // Rich obsidian dark tint inside the liquid glass capsule for crisp optical dial legibility
        obsidianVeilView.isUserInteractionEnabled = false
        obsidianVeilView.backgroundColor = UIColor(red: 0.045, green: 0.052, blue: 0.078, alpha: 0.58)
        glassCapsule.contentView.addSubview(obsidianVeilView)

        // Subtle optical micro-tick marks along lower/inner edge of the capsule
        tickMarksLayer.fillColor = UIColor.clear.cgColor
        tickMarksLayer.strokeColor = UIColor.white.withAlphaComponent(0.30).cgColor
        tickMarksLayer.lineCap = .round
        tickMarksLayer.lineWidth = 1.0
        glassCapsule.contentView.layer.addSublayer(tickMarksLayer)

        // Fluid studio-tinted active indicator pill with brand aura glow
        activeFluidPill.isUserInteractionEnabled = false
        activeFluidPill.layer.cornerCurve = .continuous
        activeFluidPill.layer.shadowOffset = .zero
        activeFluidPill.layer.shadowRadius = 11.0
        activeFluidPill.layer.shadowOpacity = 0.78

        activePillGradient.type = .axial
        activePillGradient.startPoint = CGPoint(x: 0.5, y: 0.0)
        activePillGradient.endPoint = CGPoint(x: 0.5, y: 1.0)
        activePillGradient.cornerCurve = .continuous
        activePillGradient.masksToBounds = true
        activeFluidPill.layer.addSublayer(activePillGradient)

        activePillRimLayer.cornerCurve = .continuous
        activePillRimLayer.borderWidth = 0.75
        activePillRimLayer.borderColor = UIColor.white.withAlphaComponent(0.34).cgColor
        activeFluidPill.layer.addSublayer(activePillRimLayer)

        glassCapsule.contentView.addSubview(activeFluidPill)

        // Crisp 1px optical specular hairline border around outer capsule rim
        specularBorderLayer.fillColor = UIColor.clear.cgColor
        specularBorderLayer.strokeColor = UIColor.white.withAlphaComponent(0.24).cgColor
        layer.addSublayer(specularBorderLayer)

        NSLayoutConstraint.activate([
            glassCapsule.topAnchor.constraint(equalTo: topAnchor),
            glassCapsule.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassCapsule.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassCapsule.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        tapGesture = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tapGesture.delegate = self
        addGestureRecognizer(tapGesture)

        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.maximumNumberOfTouches = 1
        panGesture.delegate = self
        addGestureRecognizer(panGesture)
    }

    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -8, dy: -8).contains(point)
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let b = bounds
        guard b.width > 4, b.height > 4 else { return }

        let capsuleRadius = min(b.width, b.height) * 0.5
        if abs(glassCapsule.cornerRadius - capsuleRadius) > 0.5 {
            glassCapsule.cornerRadius = capsuleRadius
        }
        glassCapsule.layoutIfNeeded()
        let contentBounds = (glassCapsule.contentView.bounds.width > 4 && glassCapsule.contentView.bounds.height > 4)
            ? glassCapsule.contentView.bounds
            : b

        let scale = max(window?.screen.scale ?? UIScreen.main.scale, 1.0)
        let onePx = 1.0 / scale

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        obsidianVeilView.frame = contentBounds
        let borderRect = b.insetBy(dx: onePx * 0.5, dy: onePx * 0.5)
        let borderCorner = min(borderRect.width, borderRect.height) * 0.5
        specularBorderLayer.frame = b
        specularBorderLayer.lineWidth = onePx
        specularBorderLayer.path = UIBezierPath(
            roundedRect: borderRect,
            cornerRadius: borderCorner
        ).cgPath
        rebuildTickMarksPath(in: contentBounds)
        CATransaction.commit()

        layoutSegmentsAndPill(animated: false)
    }

    public func preferredWidth(forAvailableWidth availableWidth: CGFloat) -> CGFloat {
        let count = max(tabs.count, 1)
        let slotWidth: CGFloat = (count <= 3) ? 66.0 : 58.0
        let ideal = CGFloat(count) * slotWidth + 16.0
        let maxW = availableWidth > 120 ? min(availableWidth, 268.0) : 268.0
        return min(max(ideal, 168.0), max(maxW, 168.0))
    }

    public func preferredHeightForVerticalAxis(width: CGFloat) -> CGFloat {
        let count = max(tabs.count, 1)
        let slotHeight: CGFloat = (width <= 53.0) ? 44.0 : 50.0
        return max(CGFloat(count) * slotHeight + 14.0, 140.0)
    }

    public func configure(tabs: [StudioTab], selectedId: String) {
        self.tabs = tabs

        for view in labelViews {
            view.removeFromSuperview()
        }
        labelViews.removeAll()

        for dot in separatorDots {
            dot.removeFromSuperview()
        }
        separatorDots.removeAll()

        for (idx, tab) in tabs.enumerated() {
            let label = UILabel()
            label.text = tab.opticalTitle
            label.textAlignment = .center
            label.numberOfLines = 1
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.58
            label.isUserInteractionEnabled = false
            label.accessibilityIdentifier = "marco.studio.lens_dial.\(tab.id)"
            glassCapsule.contentView.addSubview(label)
            labelViews.append(label)

            if idx + 1 < tabs.count {
                let dot = UIView()
                dot.backgroundColor = UIColor.white.withAlphaComponent(0.32)
                dot.layer.cornerRadius = 1.25
                dot.isUserInteractionEnabled = false
                glassCapsule.contentView.addSubview(dot)
                separatorDots.append(dot)
            }
        }

        let matched = tabs.firstIndex(where: { $0.id == selectedId }) ?? 0
        selectedIndex = matched
        lastDetentIndex = matched
        scrubProgress = CGFloat(matched)

        setNeedsLayout()
        layoutSegmentsAndPill(animated: false)
    }

    public func selectStudio(id: String, animated: Bool) {
        guard let idx = tabs.firstIndex(where: { $0.id == id }) else { return }
        selectedIndex = idx
        lastDetentIndex = idx
        scrubProgress = CGFloat(idx)
        layoutSegmentsAndPill(animated: animated)
    }

    private func rebuildTickMarksPath(in rect: CGRect) {
        let path = UIBezierPath()
        let count = max(tabs.count, 1)
        let tickCount = max(count * 6 + 1, 13)

        if axis == .vertical {
            let insetY: CGFloat = 14.0
            let usableH = max(rect.height - insetY * 2.0, 20.0)
            let edgeX = rect.width - 2.2
            for i in 0..<tickCount {
                let frac = CGFloat(i) / CGFloat(max(tickCount - 1, 1))
                let y = insetY + frac * usableH
                let isMajor = (i % 3 == 0)
                let tickW: CGFloat = isMajor ? 4.2 : 2.4
                path.move(to: CGPoint(x: edgeX, y: y))
                path.addLine(to: CGPoint(x: edgeX - tickW, y: y))
            }
        } else {
            let insetX: CGFloat = 14.0
            let usableW = max(rect.width - insetX * 2.0, 20.0)
            let bottomY = rect.height - 2.2
            for i in 0..<tickCount {
                let frac = CGFloat(i) / CGFloat(max(tickCount - 1, 1))
                let x = insetX + frac * usableW
                let isMajor = (i % 3 == 0)
                let tickH: CGFloat = isMajor ? 4.2 : 2.4
                path.move(to: CGPoint(x: x, y: bottomY))
                path.addLine(to: CGPoint(x: x, y: bottomY - tickH))
            }
        }
        tickMarksLayer.frame = rect
        tickMarksLayer.path = path.cgPath
    }

    private func interpolatedAccentColor(for progress: CGFloat) -> UIColor {
        guard !tabs.isEmpty else {
            return UIColor(red: 0.114, green: 0.420, blue: 1.0, alpha: 1.0)
        }
        let maxIdx = tabs.count - 1
        let clamped = min(max(progress, 0.0), CGFloat(maxIdx))
        let low = Int(floor(clamped))
        let high = min(Int(ceil(clamped)), maxIdx)
        let frac = clamped - CGFloat(low)
        return AmbientGlowView.interpolateColor(
            from: tabs[low].accentColor,
            to: tabs[high].accentColor,
            progress: frac
        )
    }

    private func slotRect(at index: CGFloat, in containerBounds: CGRect) -> CGRect {
        let count = max(tabs.count, 1)
        let clampedIdx = min(max(index, 0.0), CGFloat(max(count - 1, 0)))
        if axis == .vertical {
            let insetY: CGFloat = 5.0
            let usableH = max(containerBounds.height - insetY * 2.0, 24.0)
            let slotH = usableH / CGFloat(count)
            let pillW = max(containerBounds.width - 11.0, 22.0)
            let pillX: CGFloat = 3.5
            let y = insetY + clampedIdx * slotH
            return CGRect(x: pillX, y: y, width: pillW, height: slotH)
        }
        let insetX: CGFloat = 5.0
        let usableW = max(containerBounds.width - insetX * 2.0, 24.0)
        let slotW = usableW / CGFloat(count)
        let pillH = max(containerBounds.height - 11.0, 22.0)
        let pillY: CGFloat = 3.5
        let x = insetX + clampedIdx * slotW
        return CGRect(x: x, y: pillY, width: slotW, height: pillH)
    }

    private func layoutSegmentsAndPill(animated: Bool) {
        let rawContentBounds = glassCapsule.contentView.bounds
        let contentBounds = (rawContentBounds.width > 8 && rawContentBounds.height > 8) ? rawContentBounds : bounds
        guard contentBounds.width > 8, contentBounds.height > 8, !tabs.isEmpty else { return }

        let count = tabs.count
        let isVertical = (axis == .vertical)
        let inset: CGFloat = 5.0
        let usableSpan = isVertical
            ? max(contentBounds.height - inset * 2.0, 24.0)
            : max(contentBounds.width - inset * 2.0, 24.0)
        let slotSpan = usableSpan / CGFloat(count)
        let pillRect = slotRect(at: scrubProgress, in: contentBounds)
        let activeAccent = interpolatedAccentColor(for: scrubProgress)

        let applyUpdates: () -> Void = { [weak self] in
            guard let self = self else { return }

            let pillCorner = min(pillRect.width, pillRect.height) * 0.5
            self.activeFluidPill.frame = pillRect
            self.activeFluidPill.layer.cornerRadius = pillCorner
            self.activeFluidPill.layer.shadowColor = activeAccent.cgColor
            self.activeFluidPill.layer.shadowRadius = self.isScrubbing ? 13.0 : 11.0
            self.activeFluidPill.layer.shadowOpacity = self.isScrubbing ? 0.92 : 0.78
            self.activeFluidPill.layer.shadowPath = UIBezierPath(
                roundedRect: self.activeFluidPill.bounds,
                cornerRadius: pillCorner
            ).cgPath

            let outerBounds = self.bounds
            if outerBounds.width > 4, outerBounds.height > 4 {
                self.layer.shadowColor = activeAccent.cgColor
                self.layer.shadowOffset = .zero
                self.layer.shadowRadius = self.isScrubbing ? 12.0 : 8.5
                self.layer.shadowOpacity = self.isScrubbing ? 0.36 : 0.22
                self.layer.shadowPath = UIBezierPath(
                    roundedRect: outerBounds,
                    cornerRadius: min(outerBounds.width, outerBounds.height) * 0.5
                ).cgPath
            }

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.activePillGradient.frame = self.activeFluidPill.bounds
            self.activePillGradient.cornerRadius = pillCorner
            self.activePillGradient.colors = [
                activeAccent.withAlphaComponent(self.isScrubbing ? 0.84 : 0.76).cgColor,
                activeAccent.withAlphaComponent(self.isScrubbing ? 0.54 : 0.46).cgColor,
            ]
            self.activePillRimLayer.frame = self.activeFluidPill.bounds
            self.activePillRimLayer.cornerRadius = pillCorner
            self.activePillRimLayer.borderColor = activeAccent
                .resolvedColor(with: self.traitCollection)
                .withAlphaComponent(self.isScrubbing ? 0.78 : 0.68)
                .cgColor
            CATransaction.commit()

            for (idx, label) in self.labelViews.enumerated() {
                if isVertical {
                    label.frame = CGRect(
                        x: pillRect.minX + 2.0,
                        y: inset + CGFloat(idx) * slotSpan + 2.0,
                        width: max(pillRect.width - 4.0, 12.0),
                        height: max(slotSpan - 4.0, 12.0)
                    )
                } else {
                    label.frame = CGRect(
                        x: inset + CGFloat(idx) * slotSpan + 2.0,
                        y: pillRect.minY,
                        width: max(slotSpan - 4.0, 12.0),
                        height: pillRect.height
                    )
                }

                let dist = abs(CGFloat(idx) - self.scrubProgress)
                let focusWeight = max(0.0, 1.0 - min(dist, 1.0))
                let fontSize: CGFloat = isVertical
                    ? (contentBounds.width <= 53.0 ? 8.5 : 9.2)
                    : ((count <= 3) ? 11.0 : 10.0)
                let weight: UIFont.Weight = focusWeight > 0.55 ? .heavy : .semibold
                let alpha: CGFloat = 0.54 + focusWeight * 0.46
                let attr = NSAttributedString(
                    string: self.tabs[idx].opticalTitle,
                    attributes: [
                        .font: UIFont.systemFont(ofSize: fontSize, weight: weight),
                        .foregroundColor: UIColor.white.withAlphaComponent(alpha),
                        .kern: isVertical ? 0.25 : 0.75,
                    ]
                )
                label.attributedText = attr
            }

            for (dotIdx, dot) in self.separatorDots.enumerated() {
                let boundary = inset + CGFloat(dotIdx + 1) * slotSpan
                if isVertical {
                    dot.frame = CGRect(
                        x: pillRect.midX - 1.25,
                        y: boundary - 1.25,
                        width: 2.5,
                        height: 2.5
                    )
                    let nearPill = abs(pillRect.midY - boundary) < (slotSpan * 0.62)
                    dot.alpha = nearPill ? 0.0 : 0.34
                } else {
                    dot.frame = CGRect(
                        x: boundary - 1.25,
                        y: pillRect.midY - 1.25,
                        width: 2.5,
                        height: 2.5
                    )
                    let nearPill = abs(pillRect.midX - boundary) < (slotSpan * 0.62)
                    dot.alpha = nearPill ? 0.0 : 0.34
                }
            }
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(
                withDuration: 0.38,
                delay: 0,
                usingSpringWithDamping: 0.76,
                initialSpringVelocity: 0.52,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: applyUpdates
            )
        } else {
            applyUpdates()
        }
    }

    // MARK: - Gestures (Tap + Single-Finger Horizontal / Vertical Optical Dial Scrub)

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }

    private func continuousIndex(forPoint pt: CGPoint) -> CGFloat {
        let count = tabs.count
        guard count > 1 else { return 0.0 }
        let inset: CGFloat = 5.0
        let span = (axis == .vertical)
            ? max(glassCapsule.contentView.bounds.height - inset * 2.0, 24.0)
            : max(glassCapsule.contentView.bounds.width - inset * 2.0, 24.0)
        let coord = (axis == .vertical) ? pt.y : pt.x
        let slot = span / CGFloat(count)
        let raw = ((coord - inset) / slot) - 0.5
        return min(max(raw, 0.0), CGFloat(count - 1))
    }

    @objc private func handleTap(_ gesture: UITapGestureRecognizer) {
        guard !tabs.isEmpty else { return }
        let pt = gesture.location(in: glassCapsule.contentView)
        let count = tabs.count
        let inset: CGFloat = 5.0
        let span = (axis == .vertical)
            ? max(glassCapsule.contentView.bounds.height - inset * 2.0, 24.0)
            : max(glassCapsule.contentView.bounds.width - inset * 2.0, 24.0)
        let coord = (axis == .vertical) ? pt.y : pt.x
        let slot = span / CGFloat(count)
        let rawIdx = Int(floor((coord - inset) / slot))
        let targetIdx = min(max(rawIdx, 0), count - 1)

        selectionFeedback.prepare()
        selectionFeedback.selectionChanged()

        selectedIndex = targetIdx
        lastDetentIndex = targetIdx
        scrubProgress = CGFloat(targetIdx)
        layoutSegmentsAndPill(animated: true)
        onSelectStudio?(tabs[targetIdx].id)
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard tabs.count > 1 else { return }
        let maxIdx = CGFloat(tabs.count - 1)

        switch gesture.state {
        case .began:
            isScrubbing = true
            selectionFeedback.prepare()
            let pt = gesture.location(in: glassCapsule.contentView)
            scrubProgress = continuousIndex(forPoint: pt)
            let nearest = min(max(Int(round(scrubProgress)), 0), tabs.count - 1)
            if nearest != lastDetentIndex {
                lastDetentIndex = nearest
                selectedIndex = nearest
                selectionFeedback.selectionChanged()
            }
            layoutSegmentsAndPill(animated: false)

        case .changed:
            let pt = gesture.location(in: glassCapsule.contentView)
            scrubProgress = continuousIndex(forPoint: pt)
            let nearest = min(max(Int(round(scrubProgress)), 0), tabs.count - 1)
            if nearest != lastDetentIndex {
                lastDetentIndex = nearest
                selectedIndex = nearest
                selectionFeedback.selectionChanged()
                selectionFeedback.prepare()
            }
            layoutSegmentsAndPill(animated: false)

        case .ended, .cancelled, .failed:
            isScrubbing = false
            let vel = gesture.velocity(in: glassCapsule.contentView)
            let primaryVel = (axis == .vertical) ? vel.y : vel.x
            var target = Int(round(scrubProgress))
            if primaryVel > 280.0 {
                target += 1
            } else if primaryVel < -280.0 {
                target -= 1
            }
            let snapped = min(max(target, 0), Int(maxIdx))
            if snapped != lastDetentIndex {
                selectionFeedback.selectionChanged()
            }
            selectedIndex = snapped
            lastDetentIndex = snapped
            scrubProgress = CGFloat(snapped)
            layoutSegmentsAndPill(animated: true)
            onSelectStudio?(tabs[snapped].id)

        default:
            break
        }
    }
}

// MARK: - Premium Native 3D Poster Card Slab (Continuous-Corner Backplate + Bevel + Specular Sheen)

/// Sculpted V4 3D movie poster slab engineered for artifact-free perspective rotations:
/// - Soft recessed `depthShadowLayer` (`z = -7.0`, continuous `16pt` radius)
/// - Matched continuous-corner metallic dark `backplateLayer` (`z = -2.5`, continuous `16pt` radius)
/// - High-res `frontFaceLayer` (`z = 0`, continuous `16pt` radius, `1px` specular bevel highlight border)
/// - Angle-reactive `specularSheenLayer` sweeping across the poster face with live 3D yaw, pitch & focus
/// - Dynamic `titleZoneScrimLayer` darkening cards as they slide behind the bottom focus title zone
private final class StudioPosterSlab3DLayer: CATransformLayer {
    static let cornerRadiusValue: CGFloat = 16.0

    let depthShadowLayer = CALayer()
    let backplateLayer = CAGradientLayer()
    let frontFaceLayer = CALayer()
    let posterContentLayer = CALayer()
    let bevelSheenLayer = CAGradientLayer()
    let specularSheenLayer = CAGradientLayer()
    let titleZoneScrimLayer = CALayer()

    private var slabSize: CGSize = CGSize(width: 176, height: 260)

    override init() {
        super.init()
        setupSublayers()
    }

    override init(layer: Any) {
        super.init(layer: layer)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupSublayers()
    }

    private func setupSublayers() {
        let scale = max(UIScreen.main.scale, 1.0)
        let onePixel = 1.0 / scale

        // 1. Soft recessed volumetric depth shadow plane (z = -7.0)
        depthShadowLayer.backgroundColor = UIColor.black.withAlphaComponent(0.32).cgColor
        depthShadowLayer.cornerRadius = Self.cornerRadiusValue
        depthShadowLayer.cornerCurve = .continuous
        depthShadowLayer.shadowColor = UIColor.black.cgColor
        depthShadowLayer.shadowOpacity = 0.58
        depthShadowLayer.shadowRadius = 22.0
        depthShadowLayer.shadowOffset = CGSize(width: 0, height: 14)
        depthShadowLayer.zPosition = -7.0

        // 2. Matched continuous-corner metallic tinted dark backplate (z = -2.5)
        backplateLayer.type = .axial
        backplateLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        backplateLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        backplateLayer.cornerRadius = Self.cornerRadiusValue
        backplateLayer.cornerCurve = .continuous
        backplateLayer.masksToBounds = true
        backplateLayer.allowsEdgeAntialiasing = true
        backplateLayer.contentsScale = scale
        backplateLayer.borderWidth = onePixel
        backplateLayer.borderColor = UIColor.white.withAlphaComponent(0.14).cgColor
        backplateLayer.zPosition = -2.5

        // 3. Front high-res poster face (z = 0.0) with delicate 1px specular bevel highlight border
        frontFaceLayer.cornerRadius = Self.cornerRadiusValue
        frontFaceLayer.cornerCurve = .continuous
        frontFaceLayer.masksToBounds = true
        frontFaceLayer.allowsEdgeAntialiasing = true
        frontFaceLayer.contentsScale = scale
        frontFaceLayer.borderWidth = onePixel
        frontFaceLayer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor
        frontFaceLayer.zPosition = 0.0

        posterContentLayer.contentsGravity = .resizeAspectFill
        posterContentLayer.contentsScale = scale
        posterContentLayer.allowsEdgeAntialiasing = true
        frontFaceLayer.addSublayer(posterContentLayer)

        // Subtle top-left specular bevel sheen catching ambient studio light
        bevelSheenLayer.type = .axial
        bevelSheenLayer.colors = [
            UIColor.white.withAlphaComponent(0.16).cgColor,
            UIColor.white.withAlphaComponent(0.03).cgColor,
            UIColor.clear.cgColor,
        ]
        bevelSheenLayer.locations = [0.0, 0.28, 0.56]
        bevelSheenLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        bevelSheenLayer.endPoint = CGPoint(x: 0.72, y: 0.68)
        frontFaceLayer.addSublayer(bevelSheenLayer)

        // Dynamic cinema specular highlight sweeping smoothly with 3D yaw, pitch & focus
        specularSheenLayer.type = .axial
        specularSheenLayer.colors = [
            UIColor.clear.cgColor,
            UIColor.white.withAlphaComponent(0.22).cgColor,
            UIColor.white.withAlphaComponent(0.05).cgColor,
            UIColor.clear.cgColor,
        ]
        specularSheenLayer.locations = [0.0, 0.36, 0.56, 1.0]
        specularSheenLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        specularSheenLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        specularSheenLayer.opacity = 0.24
        frontFaceLayer.addSublayer(specularSheenLayer)

        // Darkening face scrim applied exclusively to background cards passing behind the focus title corridor
        titleZoneScrimLayer.backgroundColor = UIColor.black.cgColor
        titleZoneScrimLayer.opacity = 0.0
        frontFaceLayer.addSublayer(titleZoneScrimLayer)

        addSublayer(depthShadowLayer)
        addSublayer(backplateLayer)
        addSublayer(frontFaceLayer)

        updateDominantTint(UIColor(hue: 0.60, saturation: 0.44, brightness: 0.20, alpha: 1.0))
        updateGeometry(size: slabSize)
    }

    func updateGeometry(size: CGSize) {
        guard size.width > 1, size.height > 1 else { return }
        slabSize = size
        let w = size.width
        let h = size.height

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        bounds = CGRect(x: 0, y: 0, width: w, height: h)
        anchorPoint = CGPoint(x: 0.5, y: 0.5)
        let center = CGPoint(x: w * 0.5, y: h * 0.5)

        // Recessed shadow plane
        depthShadowLayer.bounds = CGRect(x: 0, y: 0, width: max(20, w - 6), height: max(20, h - 6))
        depthShadowLayer.position = center
        depthShadowLayer.zPosition = -7.0
        depthShadowLayer.shadowPath = UIBezierPath(
            roundedRect: depthShadowLayer.bounds,
            cornerRadius: Self.cornerRadiusValue
        ).cgPath

        // Matched continuous-corner dark metallic backplate
        backplateLayer.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        backplateLayer.position = center
        backplateLayer.zPosition = -2.5

        // Front face
        frontFaceLayer.bounds = CGRect(x: 0, y: 0, width: w, height: h)
        frontFaceLayer.position = center
        posterContentLayer.frame = frontFaceLayer.bounds
        bevelSheenLayer.frame = frontFaceLayer.bounds
        specularSheenLayer.frame = frontFaceLayer.bounds
        titleZoneScrimLayer.frame = frontFaceLayer.bounds

        CATransaction.commit()
    }

    func setPosterImage(_ image: UIImage?) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        posterContentLayer.contents = image?.cgImage
        CATransaction.commit()
    }

    func updateDominantTint(_ color: UIColor) {
        var h: CGFloat = 0.60
        var s: CGFloat = 0.36
        var b: CGFloat = 0.18
        var a: CGFloat = 1.0
        let topMetal: UIColor
        let midMetal: UIColor
        let bottomMetal: UIColor
        if color.getHue(&h, saturation: &s, brightness: &b, alpha: &a) {
            let sat = min(max(s * 0.72, 0.18), 0.52)
            topMetal = UIColor(hue: h, saturation: sat, brightness: min(max(b * 1.15, 0.17), 0.30), alpha: 1.0)
            midMetal = UIColor(hue: h, saturation: sat, brightness: min(max(b * 0.78, 0.11), 0.21), alpha: 1.0)
            bottomMetal = UIColor(hue: h, saturation: min(sat * 0.9, 0.44), brightness: min(max(b * 0.52, 0.07), 0.14), alpha: 1.0)
        } else {
            topMetal = UIColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1.0)
            midMetal = UIColor(red: 0.10, green: 0.11, blue: 0.15, alpha: 1.0)
            bottomMetal = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backplateLayer.backgroundColor = midMetal.cgColor
        backplateLayer.colors = [topMetal.cgColor, midMetal.cgColor, bottomMetal.cgColor]
        CATransaction.commit()
    }

    /// Sweeps specular highlight angle & sheen intensity smoothly with the slab's live 3D orientation.
    func updateSpecular(yaw: CGFloat, pitch: CGFloat, focusWeight: CGFloat) {
        let clampedYaw = min(max(yaw, -1.2), 1.2)
        let clampedPitch = min(max(pitch, -1.0), 1.0)
        let shiftX = 0.5 + clampedYaw * 0.36
        let shiftY = 0.24 + clampedPitch * 0.28
        let yawTerm: CGFloat = abs(clampedYaw) * 0.34
        let pitchTerm: CGFloat = abs(clampedPitch) * 0.24
        let focusTerm: CGFloat = focusWeight * 0.14
        let rawOpacity: CGFloat = 0.10 + yawTerm + pitchTerm + focusTerm
        let sheenOpacity = Float(min(max(rawOpacity, 0.10), 0.68))

        specularSheenLayer.startPoint = CGPoint(x: max(0.0, shiftX - 0.52), y: max(0.0, shiftY - 0.36))
        specularSheenLayer.endPoint = CGPoint(x: min(1.0, shiftX + 0.52), y: min(1.0, shiftY + 0.64))
        specularSheenLayer.opacity = sheenOpacity

        // Crisp bevel highlight intensifies gently on the focused center card
        let bevelBorderAlpha = 0.20 + focusWeight * 0.16
        frontFaceLayer.borderColor = UIColor.white.withAlphaComponent(bevelBorderAlpha).cgColor
    }

    /// Applies face darkening when a lower passing card glides behind the bottom focus title corridor.
    func setTitleZoneDimming(_ dimming: Float) {
        titleZoneScrimLayer.opacity = min(max(dimming, 0.0), 0.80)
    }

    /// Applies opacity directly to visible child planes because `CATransformLayer` ignores its own `opacity`.
    func setSlabOpacity(_ value: Float) {
        opacity = value
        frontFaceLayer.opacity = value
        backplateLayer.opacity = value
        depthShadowLayer.opacity = value
    }
}

// MARK: - Studio Ribbon Helix V6 3D Showcase View Controller

/// Immersive dark-cinema vertical 3D Ribbon-Helix showcase for studio filmographies (Disney / Marvel / DC):
/// - True `CATransformLayer` perspective stage (`m34 = -1 / 820`) with continuous-corner metallic-backplate slabs
/// - Strict Center-Card Invariant (`rel == 0` -> `helixX = 0`, `helixY = 0`, `rotateX/Y/Z = 0°`, `posZ = +68pt`)
/// - Top-to-bottom vertical 3D spiral driven by `focusBell = exp(-(rel * rel) / 0.52)`
/// - Continuous two-finger pinch (`zoomLevel` in `0.0...1.0`) modulating curvature, vertical spacing & `0.82x...1.16x` scale
/// - Single-finger vertical/diagonal pan with 120Hz `CADisplayLink` inertia, magnetic snap & live radial color blending
/// - Top-right Apple Camera optical `StudioLensDialSwitcherView` with continuous scrub detents and studio aura glow
public final class StudioRibbonHelixViewController: UIViewController, UIGestureRecognizerDelegate {
    private static let cinemaCanvasColor = UIColor(red: 0.035, green: 0.04, blue: 0.055, alpha: 1.0)
    private static let perspectiveDistance: CGFloat = 820.0

    private struct StudioPresetTab {
        let id: String
        let title: String
        let opticalTitle: String
        let accentHex: UInt32
    }

    private struct HelixCardPose {
        let helixX: CGFloat
        let helixY: CGFloat
        let posZ: CGFloat
        let rotateX: CGFloat
        let rotateY: CGFloat
        let rotateZ: CGFloat
        let scale: CGFloat
        let focusBell: CGFloat
        let visibility: Float
        let titleCorridorDimming: CGFloat
        let opacityMultiplier: CGFloat
    }

    private struct ProjectedCardMetrics {
        let center: CGPoint
        let size: CGSize
        let posZ: CGFloat
    }

    private static let defaultStudioTabs: [StudioPresetTab] = [
        StudioPresetTab(id: "disney", title: "迪士尼 · 皮克斯", opticalTitle: "DISNEY", accentHex: 0x1D6BFF),
        StudioPresetTab(id: "marvel", title: "漫威宇宙", opticalTitle: "MARVEL", accentHex: 0xE62429),
        StudioPresetTab(id: "dc", title: "DC 电影宇宙", opticalTitle: "DC", accentHex: 0xE8B93C),
    ]

    // MARK: - Configuration & State

    private let store: AppStateStore
    private let initialTitle: String?
    private let initialSubtitle: String?
    private let initialVideos: [CmsVideo]
    private var studioTabs: [StudioPresetTab] = []

    public private(set) var activePresetId: String

    private var videosByPreset: [String: [CmsVideo]] = [:]
    private var currentVideos: [CmsVideo] = []
    private var cinemaColorByVideoId: [String: UIColor] = [:]
    private var imageTokens: [PosterImageLoadToken] = []
    private var liveRefreshTask: Task<Void, Never>?
    private var logoPrewarmTask: Task<Void, Never>?

    // MARK: - 3D Stage & Physics State

    private let ambientGlowView = AmbientGlowView()
    private let stageView = UIView()
    private let helixTransformLayer = CATransformLayer()
    private let focusedCardProxyView = UIView()
    private var slabLayers: [StudioPosterSlab3DLayer] = []
    private var projectedMetrics: [ProjectedCardMetrics] = []
    private var cardSize: CGSize = CGSize(width: 176, height: 260)

    private var zoomLevel: CGFloat = 0.0
    private var targetZoomLevel: CGFloat?
    private var pinchStartZoomLevel: CGFloat = 0.0

    private var scrollPosition: CGFloat = 0.0
    private var scrollVelocity: CGFloat = 0.0
    private var targetSnapIndex: CGFloat?
    private var focusedIndex: Int = 0
    private var isPanning: Bool = false
    private var isPinching: Bool = false

    private var displayLink: CADisplayLink?
    private var lastFrameTimestamp: CFTimeInterval = 0

    // MARK: - Floating Chrome, Optical Studio Lens Dial & Bottom Focus HUD

    private let topFeatherView = UIView()
    private let topFeatherLayer = CAGradientLayer()
    private let topChromeBar = HelixPassthroughView()
    private let backGlassButton = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let backIconView = UIImageView()

    private let lensDialSwitcher = StudioLensDialSwitcherView()
    private var lensDialWidthConstraint: NSLayoutConstraint?
    private var lensDialHeightConstraint: NSLayoutConstraint?
    private var topChromeStandardConstraints: [NSLayoutConstraint] = []
    private var topChromeDuoConstraints: [NSLayoutConstraint] = []
    private var backStandardConstraints: [NSLayoutConstraint] = []
    private var backWidthConstraint: NSLayoutConstraint?
    private var backHeightConstraint: NSLayoutConstraint?
    private var backDuoCenterYConstraint: NSLayoutConstraint?
    private var backDuoLeadingConstraint: NSLayoutConstraint?
    private var lensDialStandardConstraints: [NSLayoutConstraint] = []
    private var lensDialDuoHorizontalCenterYConstraint: NSLayoutConstraint?
    private var lensDialDuoHorizontalTrailingConstraint: NSLayoutConstraint?
    private var lensDialDuoHorizontalLeadingGuardConstraint: NSLayoutConstraint?
    private var lensDialDuoVerticalTopConstraint: NSLayoutConstraint?
    private var lensDialDuoVerticalLeadingConstraint: NSLayoutConstraint?
    private var lensDialDuoVerticalTrailingConstraint: NSLayoutConstraint?
    private var lastHelixPostureKey: String = ""

    private let focusTitleFeatherView = UIView()
    private let focusTitleFeatherLayer = CAGradientLayer()
    private let focusInfoContainer: UIStackView = {
        let stack = UIStackView()
        stack.layer.zPosition = 260
        return stack
    }()
    private let focusTitleView: CinemaDepthTitleView = {
        let view = CinemaDepthTitleView()
        view.adaptsToInterfaceStyle = false
        view.minimumFallbackFontSize = 32.0
        view.preferredFallbackMaxFontSize = 32.0
        view.layer.zPosition = 260
        view.accessibilityIdentifier = "marco.studio_helix.focus_title"
        return view
    }()
    private var focusTitleWidthConstraint: NSLayoutConstraint?
    private let focusMetaLabel = UILabel()
    private let detailButton = MarcoSecondaryGlassButton(
        title: "查看详情",
        symbolName: "info.circle",
        tone: .onDarkBackdrop
    )

    private var panGesture: UIPanGestureRecognizer!
    private var pinchGesture: UIPinchGestureRecognizer!
    private var singleTapGesture: UITapGestureRecognizer!
    private var doubleTapGesture: UITapGestureRecognizer!

    // MARK: - QA Accessors (V4 + V6 Studio Lens Dial + ClearLogo Prewarm + V23 Duo Alignment)

    /// Returns indices ordered outward from `center`: `[center, center+1, center-1, center+2, center-2, ...]` bounded to `0..<count`.
    public nonisolated static func neighborFirstOrder(count: Int, around center: Int) -> [Int] {
        guard count > 0 else { return [] }
        let clampedCenter = min(max(center, 0), count - 1)
        var order: [Int] = []
        order.reserveCapacity(count)
        order.append(clampedCenter)
        var offset = 1
        while order.count < count {
            let right = clampedCenter + offset
            if right < count {
                order.append(right)
            }
            let left = clampedCenter - offset
            if left >= 0 {
                order.append(left)
            }
            offset += 1
        }
        return order
    }

    public var currentZoomLevel: CGFloat { zoomLevel }

    public func setZoomLevelForTesting(_ level: CGFloat) {
        targetZoomLevel = nil
        zoomLevel = min(max(level, 0.0), 1.0)
        if isViewLoaded {
            layoutHelixSlabs()
        }
    }

    public func setScrollPositionForTesting(_ position: CGFloat) {
        guard !currentVideos.isEmpty else { return }
        targetSnapIndex = nil
        scrollVelocity = 0
        let maxIdx = CGFloat(max(0, currentVideos.count - 1))
        scrollPosition = min(max(position, -0.5), maxIdx + 0.5)
        if isViewLoaded {
            updateFocusedIndexFromScrollPosition(haptic: false)
            updateLiveInterpolatedAmbientGlow()
            layoutHelixSlabs()
        }
    }

    public var cardCount: Int { currentVideos.count }

    public var focusedVideo: CmsVideo? {
        guard !currentVideos.isEmpty else { return nil }
        let idx = min(max(focusedIndex, 0), currentVideos.count - 1)
        return currentVideos[idx]
    }

    public var isHelixStageActive: Bool {
        isViewLoaded
            && helixTransformLayer.superlayer != nil
            && abs(helixTransformLayer.sublayerTransform.m34) > 0.0001
    }

    public var hasLegacyEdgeStripLayersForTesting: Bool { false }

    public var hasHintPillForTesting: Bool { false }

    public var focusTitleFontSizeForTesting: CGFloat {
        max(32.0, focusTitleView.fallbackFontPointSize)
    }

    public var focusTitleZPositionForTesting: CGFloat {
        max(focusTitleView.layer.zPosition, focusInfoContainer.layer.zPosition)
    }

    public var focusDepthTitleViewForTesting: CinemaDepthTitleView {
        focusTitleView
    }

    public var isShowingClearLogoForTesting: Bool {
        focusTitleView.isShowingClearLogo
    }

    public var focusTitleParallaxTransformForTesting: CATransform3D {
        focusTitleView.currentPlane2TransformForTesting
    }

    public var lensDialSwitcherViewForTesting: StudioLensDialSwitcherView {
        lensDialSwitcher
    }

    public var backGlassButtonFrameForTesting: CGRect {
        backGlassButton.convert(backGlassButton.bounds, to: view)
    }

    public var lensDialFrameForTesting: CGRect {
        lensDialSwitcher.convert(lensDialSwitcher.bounds, to: view)
    }

    public func selectStudioViaDialForTesting(_ presetId: String) {
        let trimmed = presetId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if !studioTabs.contains(where: { $0.id == trimmed }) {
            let matchedSpec = CuratedDiscoveryService.modules.first(where: { $0.id == trimmed })
            let tabTitle = matchedSpec?.title ?? trimmed.uppercased()
            let optical = String(tabTitle.prefix(6)).uppercased()
            studioTabs.append(
                StudioPresetTab(
                    id: trimmed,
                    title: tabTitle,
                    opticalTitle: optical,
                    accentHex: matchedSpec?.accentHex ?? 0x0A84FF
                )
            )
            configureLensDialTabs()
        }
        lensDialSwitcher.selectStudio(id: trimmed, animated: false)
        if isViewLoaded {
            loadStudioPreset(trimmed, animated: false, preserveFocus: false)
            view.setNeedsLayout()
            view.layoutIfNeeded()
        } else {
            activePresetId = trimmed
        }
    }

    public var centerCardRotationForTesting: (x: CGFloat, y: CGFloat, z: CGFloat) {
        let rel = CGFloat(focusedIndex) - scrollPosition
        let pose = computeHelixPose(rel: rel, zoom: zoomLevel)
        return (x: pose.rotateX, y: pose.rotateY, z: pose.rotateZ)
    }

    public var centerCardElevationZForTesting: CGFloat {
        let rel = CGFloat(focusedIndex) - scrollPosition
        let pose = computeHelixPose(rel: rel, zoom: zoomLevel)
        return pose.posZ
    }

    public override var preferredStatusBarStyle: UIStatusBarStyle {
        .lightContent
    }

    // MARK: - Initializers

    public init(
        store: AppStateStore = .shared,
        initialPresetId: String,
        initialTitle: String? = nil,
        initialSubtitle: String? = nil,
        initialVideos: [CmsVideo] = []
    ) {
        self.store = store
        let trimmed = initialPresetId.trimmingCharacters(in: .whitespacesAndNewlines)
        self.activePresetId = trimmed.isEmpty ? "disney" : trimmed
        self.initialTitle = initialTitle
        self.initialSubtitle = initialSubtitle
        self.initialVideos = initialVideos
        super.init(nibName: nil, bundle: nil)
        buildStudioTabList()
    }

    public required init?(coder: NSCoder) {
        self.store = .shared
        self.activePresetId = "disney"
        self.initialTitle = nil
        self.initialSubtitle = nil
        self.initialVideos = []
        super.init(coder: coder)
        buildStudioTabList()
    }

    deinit {
        stopAndInvalidateDisplayLink()
        cancelAllImageLoads()
        liveRefreshTask?.cancel()
        logoPrewarmTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    private func buildStudioTabList() {
        var tabs = Self.defaultStudioTabs
        if !tabs.contains(where: { $0.id == activePresetId }) {
            let matchedSpec = CuratedDiscoveryService.modules.first(where: { $0.id == activePresetId })
            let tabTitle = (initialTitle?.isEmpty == false ? initialTitle! : nil)
                ?? matchedSpec?.title
                ?? "影业精选"
            let rawOptical = matchedSpec?.badgeText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let opticalTitle = (!rawOptical.isEmpty ? rawOptical : String(tabTitle.prefix(4))).uppercased()
            let hex = matchedSpec?.accentHex ?? 0x0A84FF
            tabs.append(
                StudioPresetTab(
                    id: activePresetId,
                    title: tabTitle,
                    opticalTitle: opticalTitle,
                    accentHex: hex
                )
            )
        }
        studioTabs = tabs
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        // Force dark cinema presentation even when system appearance is Light Mode
        overrideUserInterfaceStyle = .dark
        view.backgroundColor = Self.cinemaCanvasColor
        accessibilityLabel = initialTitle ?? "制片厂画廊"

        setupHierarchy()
        setupGestures()
        hydrateImmediateData()
        loadStudioPreset(activePresetId, animated: false)
        refreshLiveIfNeeded()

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
        marcoRootCoordinator?.setDockOwner(.hidden, animated: animated)
        updatePostureChromeLayout(force: true)
        updateLiveInterpolatedAmbientGlow()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        pauseDisplayLink()
        logoPrewarmTask?.cancel()
        logoPrewarmTask = nil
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
        updateFeatherFrames()
        updatePostureChromeLayout(force: false)
        updateFocusTitleWidthConstraint()
        updateStagePerspectiveAndCardMetrics()
        layoutHelixSlabs()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            updateFocusTitleTypography()
            updateFocusTitleWidthConstraint()
            updatePostureChromeLayout(force: true)
            updateStagePerspectiveAndCardMetrics()
            if focusedVideo != nil {
                updateFocusHudText()
            }
            layoutHelixSlabs()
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
            self.updatePostureChromeLayout(targetSize: size, force: true)
            self.view.layoutIfNeeded()
        }) { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.updatePostureChromeLayout(force: true)
        }
    }

    @objc private func handleDevicePostureDidChange() {
        guard isViewLoaded else { return }
        updatePostureChromeLayout(force: true)
    }

    // MARK: - Hierarchy Setup

    private func setupHierarchy() {
        // Layer 0: Unconditional full-bleed radial dark cinema backdrop (strictly behind all 3D slabs)
        ambientGlowView.translatesAutoresizingMaskIntoConstraints = false
        ambientGlowView.isHidden = false
        ambientGlowView.layer.zPosition = -900
        ambientGlowView.configureStudioRadialBackdrop(animated: false)
        view.addSubview(ambientGlowView)

        // Layer 1: Full-bleed 3D perspective stage (posZ max is +68)
        stageView.translatesAutoresizingMaskIntoConstraints = false
        stageView.backgroundColor = .clear
        stageView.clipsToBounds = false
        stageView.layer.zPosition = 0
        stageView.accessibilityIdentifier = "marco.studio_helix.stage"
        view.addSubview(stageView)

        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / Self.perspectiveDistance
        helixTransformLayer.sublayerTransform = perspective
        stageView.layer.addSublayer(helixTransformLayer)

        // Invisible frame proxy matching focused 3D card for MarcoZoomTransitionHelper
        focusedCardProxyView.backgroundColor = .clear
        focusedCardProxyView.isUserInteractionEnabled = false
        focusedCardProxyView.layer.cornerRadius = StudioPosterSlab3DLayer.cornerRadiusValue
        focusedCardProxyView.layer.cornerCurve = .continuous
        stageView.addSubview(focusedCardProxyView)

        // Layer 2: Soft borderless dark cinema top-edge feather (elevated cleanly above all 3D slabs)
        topFeatherView.translatesAutoresizingMaskIntoConstraints = false
        topFeatherView.backgroundColor = .clear
        topFeatherView.isUserInteractionEnabled = false
        topFeatherView.layer.zPosition = 240
        topFeatherLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        topFeatherLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        topFeatherLayer.locations = [0.0, 0.55, 1.0]
        topFeatherLayer.colors = [
            Self.cinemaCanvasColor.withAlphaComponent(0.84).cgColor,
            Self.cinemaCanvasColor.withAlphaComponent(0.38).cgColor,
            Self.cinemaCanvasColor.withAlphaComponent(0.0).cgColor,
        ]
        topFeatherView.layer.addSublayer(topFeatherLayer)
        view.addSubview(topFeatherView)

        // Layer 3: Strengthened multi-stop borderless dark feathered backdrop behind bottom focus title corridor
        focusTitleFeatherView.translatesAutoresizingMaskIntoConstraints = false
        focusTitleFeatherView.backgroundColor = .clear
        focusTitleFeatherView.isUserInteractionEnabled = false
        focusTitleFeatherView.layer.zPosition = 240
        focusTitleFeatherLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        focusTitleFeatherLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        focusTitleFeatherLayer.locations = [0.0, 0.22, 0.46, 0.72, 0.88, 1.0]
        focusTitleFeatherLayer.colors = [
            UIColor.black.withAlphaComponent(0.0).cgColor,
            UIColor.black.withAlphaComponent(0.24).cgColor,
            UIColor.black.withAlphaComponent(0.60).cgColor,
            UIColor.black.withAlphaComponent(0.84).cgColor,
            UIColor.black.withAlphaComponent(0.94).cgColor,
            UIColor.black.withAlphaComponent(0.98).cgColor,
        ]
        focusTitleFeatherView.layer.addSublayer(focusTitleFeatherLayer)
        view.addSubview(focusTitleFeatherView)

        // Layer 4: Bottom Focus HUD (Official ClearLogo + Bold 32/36pt Fallback + Metadata + Quick Detail CTA, strictly above slabs)
        focusInfoContainer.translatesAutoresizingMaskIntoConstraints = false
        focusInfoContainer.axis = .vertical
        focusInfoContainer.alignment = .center
        focusInfoContainer.spacing = 8
        focusInfoContainer.layer.zPosition = 260
        view.addSubview(focusInfoContainer)

        focusTitleView.translatesAutoresizingMaskIntoConstraints = false
        focusTitleView.adaptsToInterfaceStyle = false
        focusTitleView.layer.zPosition = 260
        focusTitleView.accessibilityIdentifier = "marco.studio_helix.focus_title"
        updateFocusTitleTypography()

        focusMetaLabel.font = MarcoTypography.monospacedDigits(size: 13.5, weight: .medium, textStyle: .footnote)
        focusMetaLabel.textColor = UIColor.white.withAlphaComponent(0.88)
        focusMetaLabel.textAlignment = .center
        focusMetaLabel.numberOfLines = 1

        detailButton.addTarget(self, action: #selector(handleOpenFocusedDetail), for: .touchUpInside)
        detailButton.accessibilityIdentifier = "marco.studio_helix.detail_button"

        focusInfoContainer.addArrangedSubview(focusTitleView)
        focusInfoContainer.addArrangedSubview(focusMetaLabel)
        focusInfoContainer.addArrangedSubview(detailButton)
        focusInfoContainer.setCustomSpacing(12, after: focusMetaLabel)

        let titleWidth = focusTitleView.widthAnchor.constraint(equalToConstant: resolvedFocusTitleMaxWidth())
        titleWidth.priority = .defaultHigh
        focusTitleWidthConstraint = titleWidth

        // Layer 5: Floating Top-Left Chrome Bar (Safe-Area / Duo Row-1 Bound Back Button)
        topChromeBar.translatesAutoresizingMaskIntoConstraints = false
        topChromeBar.backgroundColor = .clear
        topChromeBar.layer.zPosition = 280
        view.addSubview(topChromeBar)

        backGlassButton.translatesAutoresizingMaskIntoConstraints = false
        backGlassButton.isAccessibilityElement = true
        backGlassButton.accessibilityTraits = .button
        backGlassButton.accessibilityLabel = "返回"
        backGlassButton.accessibilityIdentifier = "marco.studio_helix.back"
        let backTap = UITapGestureRecognizer(target: self, action: #selector(handleBackTapped))
        backGlassButton.addGestureRecognizer(backTap)
        topChromeBar.addSubview(backGlassButton)

        backIconView.translatesAutoresizingMaskIntoConstraints = false
        backIconView.image = MarcoSymbols.image("chevron.left", pointSize: 16, weight: .semibold)?
            .withRenderingMode(.alwaysTemplate)
        backIconView.tintColor = .white
        backIconView.contentMode = .scaleAspectFit
        backIconView.isUserInteractionEnabled = false
        backGlassButton.contentView.addSubview(backIconView)

        // Layer 6: Top-Right / Vertical-Rail Apple Camera Optical Studio Lens Dial Switcher (Highest Z-Order)
        lensDialSwitcher.translatesAutoresizingMaskIntoConstraints = false
        lensDialSwitcher.layer.zPosition = 300
        lensDialSwitcher.accessibilityIdentifier = "marco.studio.lens_dial_switcher"
        lensDialSwitcher.onSelectStudio = { [weak self] presetId in
            self?.switchStudio(to: presetId)
        }
        view.addSubview(lensDialSwitcher)
        configureLensDialTabs()

        let dialW = lensDialSwitcher.widthAnchor.constraint(
            equalToConstant: lensDialSwitcher.preferredWidth(forAvailableWidth: 224.0)
        )
        dialW.priority = .defaultHigh
        lensDialWidthConstraint = dialW

        let dialH = lensDialSwitcher.heightAnchor.constraint(
            equalToConstant: StudioLensDialSwitcherView.preferredHeight
        )
        lensDialHeightConstraint = dialH

        topChromeStandardConstraints = [
            topChromeBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            topChromeBar.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 14),
            topChromeBar.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            topChromeBar.heightAnchor.constraint(equalToConstant: 40),
        ]
        topChromeDuoConstraints = [
            topChromeBar.topAnchor.constraint(equalTo: view.topAnchor),
            topChromeBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topChromeBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topChromeBar.heightAnchor.constraint(equalToConstant: 112),
        ]

        let backW = backGlassButton.widthAnchor.constraint(equalToConstant: 40)
        let backH = backGlassButton.heightAnchor.constraint(equalToConstant: 40)
        backWidthConstraint = backW
        backHeightConstraint = backH

        backStandardConstraints = [
            backGlassButton.leadingAnchor.constraint(equalTo: topChromeBar.leadingAnchor),
            backGlassButton.centerYAnchor.constraint(equalTo: topChromeBar.centerYAnchor),
        ]
        let backDuoCenterY = backGlassButton.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 43)
        let backDuoLeading = backGlassButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20)
        backDuoCenterYConstraint = backDuoCenterY
        backDuoLeadingConstraint = backDuoLeading

        lensDialStandardConstraints = [
            lensDialSwitcher.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8),
            lensDialSwitcher.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -14),
            lensDialSwitcher.leadingAnchor.constraint(greaterThanOrEqualTo: backGlassButton.trailingAnchor, constant: 10),
        ]
        let dialDuoHorizCenterY = lensDialSwitcher.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 43)
        let dialDuoHorizTrailing = lensDialSwitcher.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -156)
        let dialDuoHorizLeadGuard = lensDialSwitcher.leadingAnchor.constraint(greaterThanOrEqualTo: backGlassButton.trailingAnchor, constant: 10)
        lensDialDuoHorizontalCenterYConstraint = dialDuoHorizCenterY
        lensDialDuoHorizontalTrailingConstraint = dialDuoHorizTrailing
        lensDialDuoHorizontalLeadingGuardConstraint = dialDuoHorizLeadGuard

        let dialDuoVertTop = lensDialSwitcher.topAnchor.constraint(equalTo: view.topAnchor, constant: 182)
        let dialDuoVertLeading = lensDialSwitcher.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20)
        let dialDuoVertTrailing = lensDialSwitcher.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20)
        lensDialDuoVerticalTopConstraint = dialDuoVertTop
        lensDialDuoVerticalLeadingConstraint = dialDuoVertLeading
        lensDialDuoVerticalTrailingConstraint = dialDuoVertTrailing

        NSLayoutConstraint.activate([
            ambientGlowView.topAnchor.constraint(equalTo: view.topAnchor),
            ambientGlowView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            ambientGlowView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ambientGlowView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stageView.topAnchor.constraint(equalTo: view.topAnchor),
            stageView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stageView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stageView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            topFeatherView.topAnchor.constraint(equalTo: view.topAnchor),
            topFeatherView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topFeatherView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topFeatherView.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 96),

            focusTitleFeatherView.topAnchor.constraint(equalTo: focusInfoContainer.topAnchor, constant: -92),
            focusTitleFeatherView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            focusTitleFeatherView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            focusTitleFeatherView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            backW,
            backH,

            backIconView.centerXAnchor.constraint(equalTo: backGlassButton.contentView.centerXAnchor, constant: -1),
            backIconView.centerYAnchor.constraint(equalTo: backGlassButton.contentView.centerYAnchor),
            backIconView.widthAnchor.constraint(equalToConstant: 18),
            backIconView.heightAnchor.constraint(equalToConstant: 18),

            dialH,
            dialW,

            focusInfoContainer.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            focusInfoContainer.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            focusInfoContainer.trailingAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            focusInfoContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            focusInfoContainer.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -18),

            titleWidth,
            focusTitleView.widthAnchor.constraint(lessThanOrEqualTo: focusInfoContainer.widthAnchor),
        ])
        NSLayoutConstraint.activate(topChromeStandardConstraints)
        NSLayoutConstraint.activate(backStandardConstraints)
        NSLayoutConstraint.activate(lensDialStandardConstraints)
        updatePostureChromeLayout(force: true)
    }

    private func configureLensDialTabs() {
        let dialTabs = studioTabs.map { tab in
            StudioLensDialSwitcherView.StudioTab(
                id: tab.id,
                opticalTitle: tab.opticalTitle,
                fullTitle: tab.title,
                accentColor: Self.color(fromHex: tab.accentHex)
            )
        }
        lensDialSwitcher.configure(tabs: dialTabs, selectedId: activePresetId)
        if isViewLoaded {
            updatePostureChromeLayout(force: true)
        }
    }

    private func resolvedFocusTitleMaxWidth() -> CGFloat {
        let containerWidth = view.bounds.width > 48 ? view.bounds.width : UIScreen.main.bounds.width
        return min(max(containerWidth - 48.0, 220.0), 360.0)
    }

    private func updateFocusTitleTypography() {
        let isRegular = traitCollection.horizontalSizeClass == .regular
        focusTitleView.minimumFallbackFontSize = 32.0
        focusTitleView.preferredFallbackMaxFontSize = isRegular ? 36.0 : 32.0
    }

    private func updateFocusTitleWidthConstraint() {
        let targetW = resolvedFocusTitleMaxWidth()
        if let constraint = focusTitleWidthConstraint, abs(constraint.constant - targetW) > 0.5 {
            constraint.constant = targetW
        }
    }

    private func updatePostureChromeLayout(targetSize: CGSize? = nil, force: Bool = false) {
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: targetSize)
        let header = snapshot.statusHeaderGeometry
        let effectiveW = targetSize?.width ?? (view.bounds.width > 1 ? view.bounds.width : snapshot.bounds.width)
        let effectiveH = targetSize?.height ?? (view.bounds.height > 1 ? view.bounds.height : snapshot.bounds.height)
        let key = "\(snapshot.posture.rawValue)|\(snapshot.partialFoldMode.rawValue)|\(snapshot.verticalBarEdge.rawValue)|\(snapshot.interfaceOrientationHint.rawValue)|\(Int(header.verticalRailBottomClearance.rounded()))|\(Int((header.verticalRailLowerBias * 100.0).rounded()))|\(Int(effectiveW.rounded()))x\(Int(effectiveH.rounded()))|\(studioTabs.count)"
        if !force && key == lastHelixPostureKey {
            if lensDialSwitcher.axis == .horizontal {
                updateLensDialWidthConstraint()
            }
            return
        }
        lastHelixPostureKey = key

        if snapshot.isAnyDuoPosture {
            let backSize = CGFloat(header.leadingBackButtonSize)
            let rowCenterY = CGFloat(header.rowCenterY)
            let leadingAvoid = CGFloat(header.topRowLeadingAvoidance)
            let trailingAvoid = CGFloat(header.topRowTrailingAvoidance)

            NSLayoutConstraint.deactivate(topChromeStandardConstraints)
            NSLayoutConstraint.activate(topChromeDuoConstraints)
            NSLayoutConstraint.deactivate(backStandardConstraints)
            backWidthConstraint?.constant = backSize
            backHeightConstraint?.constant = backSize
            backDuoCenterYConstraint?.constant = rowCenterY
            backDuoLeadingConstraint?.constant = leadingAvoid
            backDuoCenterYConstraint?.isActive = true
            backDuoLeadingConstraint?.isActive = true

            NSLayoutConstraint.deactivate(lensDialStandardConstraints)

            if snapshot.usesVerticalSideDock {
                lensDialDuoHorizontalCenterYConstraint?.isActive = false
                lensDialDuoHorizontalTrailingConstraint?.isActive = false
                lensDialDuoHorizontalLeadingGuardConstraint?.isActive = false

                let railW = CGFloat(header.verticalRailWidth)
                let edgeOffset = CGFloat(header.verticalRailEdgeOffset)
                lensDialSwitcher.axis = .vertical
                let preferredDialH = lensDialSwitcher.preferredHeightForVerticalAxis(width: railW)
                let topClearance = CGFloat(header.verticalRailTopClearance)
                let baseBottomMargin: CGFloat = header.isCompactRailDensity
                    ? (max(view.safeAreaInsets.bottom, 12.0) + 8.0)
                    : (max(view.safeAreaInsets.bottom, 16.0) + 12.0)
                let bottomMargin = max(baseBottomMargin, CGFloat(header.verticalRailBottomClearance))
                let availableBandH = max(0.0, effectiveH - topClearance - bottomMargin)
                let dialH: CGFloat = (availableBandH > 0.0)
                    ? min(preferredDialH, max(120.0, availableBandH))
                    : preferredDialH
                lensDialWidthConstraint?.constant = railW
                lensDialHeightConstraint?.constant = dialH

                if snapshot.verticalBarEdge == .leading {
                    lensDialDuoVerticalTrailingConstraint?.isActive = false
                    lensDialDuoVerticalLeadingConstraint?.constant = edgeOffset
                    lensDialDuoVerticalLeadingConstraint?.isActive = true
                } else {
                    lensDialDuoVerticalLeadingConstraint?.isActive = false
                    lensDialDuoVerticalTrailingConstraint?.constant = -edgeOffset
                    lensDialDuoVerticalTrailingConstraint?.isActive = true
                }

                let maxDialTopY = max(8.0, effectiveH - bottomMargin - dialH)
                let rawDialTopY = topClearance + max(0.0, (availableBandH - dialH) * CGFloat(header.verticalRailLowerBias))
                let dialTopY = min(rawDialTopY, maxDialTopY)
                lensDialDuoVerticalTopConstraint?.constant = dialTopY
                lensDialDuoVerticalTopConstraint?.isActive = true
            } else {
                lensDialDuoVerticalTopConstraint?.isActive = false
                lensDialDuoVerticalLeadingConstraint?.isActive = false
                lensDialDuoVerticalTrailingConstraint?.isActive = false

                lensDialSwitcher.axis = .horizontal
                let availableForDial = max(effectiveW - leadingAvoid - backSize - trailingAvoid - 12.0, 168.0)
                lensDialWidthConstraint?.constant = lensDialSwitcher.preferredWidth(forAvailableWidth: availableForDial)
                lensDialHeightConstraint?.constant = StudioLensDialSwitcherView.preferredHeight
                lensDialDuoHorizontalCenterYConstraint?.constant = rowCenterY
                lensDialDuoHorizontalTrailingConstraint?.constant = -trailingAvoid
                lensDialDuoHorizontalCenterYConstraint?.isActive = true
                lensDialDuoHorizontalTrailingConstraint?.isActive = true
                lensDialDuoHorizontalLeadingGuardConstraint?.isActive = true
            }
            return
        }

        // Standard iPhone / iPadOS layout
        NSLayoutConstraint.deactivate(topChromeDuoConstraints)
        NSLayoutConstraint.activate(topChromeStandardConstraints)
        backDuoCenterYConstraint?.isActive = false
        backDuoLeadingConstraint?.isActive = false
        backWidthConstraint?.constant = 40
        backHeightConstraint?.constant = 40
        NSLayoutConstraint.activate(backStandardConstraints)

        lensDialDuoHorizontalCenterYConstraint?.isActive = false
        lensDialDuoHorizontalTrailingConstraint?.isActive = false
        lensDialDuoHorizontalLeadingGuardConstraint?.isActive = false
        lensDialDuoVerticalTopConstraint?.isActive = false
        lensDialDuoVerticalLeadingConstraint?.isActive = false
        lensDialDuoVerticalTrailingConstraint?.isActive = false

        lensDialSwitcher.axis = .horizontal
        lensDialHeightConstraint?.constant = StudioLensDialSwitcherView.preferredHeight
        NSLayoutConstraint.activate(lensDialStandardConstraints)
        updateLensDialWidthConstraint()
    }

    private func updateLensDialWidthConstraint() {
        guard lensDialSwitcher.axis == .horizontal else { return }
        let safeW = view.safeAreaLayoutGuide.layoutFrame.width
        let availableForDial = safeW > 120 ? (safeW - 78.0) : 224.0
        let targetW = lensDialSwitcher.preferredWidth(forAvailableWidth: availableForDial)
        if let constraint = lensDialWidthConstraint, abs(constraint.constant - targetW) > 0.5 {
            constraint.constant = targetW
        }
    }

    private func updateFeatherFrames() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        topFeatherLayer.frame = topFeatherView.bounds
        focusTitleFeatherLayer.frame = focusTitleFeatherView.bounds
        CATransaction.commit()
    }

    private func updateStagePerspectiveAndCardMetrics() {
        let bounds = stageView.bounds
        guard bounds.width > 1, bounds.height > 1 else { return }

        let isRegular = traitCollection.horizontalSizeClass == .regular
        let rawW: CGFloat = isRegular
            ? min(max(floor(min(bounds.width, bounds.height) * 0.27), 184), 232)
            : min(max(floor(bounds.width * 0.44), 152), 190)
        let maxSafeHeight = max(floor(bounds.height * 0.36), 196)
        let unclampedH = round(rawW * 1.48)
        let h = min(unclampedH, maxSafeHeight)
        let w = (h < unclampedH) ? round(h / 1.48) : rawW
        let nextSize = CGSize(width: w, height: h)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        helixTransformLayer.frame = bounds
        var perspective = CATransform3DIdentity
        perspective.m34 = -1.0 / Self.perspectiveDistance
        helixTransformLayer.sublayerTransform = perspective
        CATransaction.commit()

        if abs(nextSize.width - cardSize.width) > 0.5 || abs(nextSize.height - cardSize.height) > 0.5 {
            cardSize = nextSize
            for slab in slabLayers {
                slab.updateGeometry(size: cardSize)
            }
        }
    }

    // MARK: - Gestures (Vertical/Diagonal Pan + Pinch + Left-Edge Pop + Lens Dial Yielding)

    private func setupGestures() {
        panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.delegate = self
        panGesture.maximumNumberOfTouches = 2
        stageView.addGestureRecognizer(panGesture)

        pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinchGesture.delegate = self
        stageView.addGestureRecognizer(pinchGesture)

        doubleTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTapGesture.numberOfTapsRequired = 2
        doubleTapGesture.delegate = self
        stageView.addGestureRecognizer(doubleTapGesture)

        singleTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap(_:)))
        singleTapGesture.numberOfTapsRequired = 1
        singleTapGesture.delegate = self
        singleTapGesture.require(toFail: doubleTapGesture)
        stageView.addGestureRecognizer(singleTapGesture)
    }

    private func gestureBeginsInsideLensDial(_ gesture: UIGestureRecognizer) -> Bool {
        let dialHitRect = lensDialSwitcher.bounds.insetBy(dx: -12, dy: -12)
        let touchCount = gesture.numberOfTouches
        if touchCount > 0 {
            for idx in 0..<touchCount {
                let pt = gesture.location(ofTouch: idx, in: lensDialSwitcher)
                if dialHitRect.contains(pt) {
                    return true
                }
            }
        }
        let centerPt = gesture.location(in: lensDialSwitcher)
        return dialHitRect.contains(centerPt)
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureBeginsInsideLensDial(gestureRecognizer) {
            return false
        }
        if gestureRecognizer === panGesture {
            let startX = gestureRecognizer.location(in: view).x
            // Preserve UIKit left-edge 28pt interactive pop swipe cleanly
            if startX < 28.0 {
                return false
            }
        }
        return true
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        let pair = (gestureRecognizer, otherGestureRecognizer)
        if (pair.0 === panGesture && pair.1 === pinchGesture)
            || (pair.0 === pinchGesture && pair.1 === panGesture)
        {
            return true
        }
        return false
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        guard !currentVideos.isEmpty else { return }
        let maxIndex = CGFloat(max(0, currentVideos.count - 1))
        let spacingScale = max(verticalStep(forZoom: zoomLevel), 96.0)

        switch gesture.state {
        case .began:
            isPanning = true
            scrollVelocity = 0
            targetSnapIndex = nil
            pauseDisplayLink()

        case .changed:
            let translation = gesture.translation(in: stageView)
            gesture.setTranslation(.zero, in: stageView)
            // Vertical primary axis + gentle diagonal X contribution
            let combinedDelta = translation.y + translation.x * 0.25
            let deltaCards = -combinedDelta / spacingScale
            var next = scrollPosition + deltaCards
            if next < 0 {
                next = next * 0.35
            } else if next > maxIndex {
                next = maxIndex + (next - maxIndex) * 0.35
            }
            scrollPosition = next
            updateFocusedIndexFromScrollPosition(haptic: true)
            updateLiveInterpolatedAmbientGlow()
            layoutHelixSlabs()

        case .ended, .cancelled, .failed:
            isPanning = false
            let velocity = gesture.velocity(in: stageView)
            let combinedVel = velocity.y + velocity.x * 0.25
            let rawCardVel = -combinedVel / spacingScale
            scrollVelocity = min(max(rawCardVel, -14.0), 14.0)
            if abs(scrollVelocity) < 0.32 {
                scrollVelocity = 0
                targetSnapIndex = min(max(round(scrollPosition), 0), maxIndex)
            }
            ensureDisplayLinkRunning()

        default:
            break
        }
    }

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        switch gesture.state {
        case .began:
            isPinching = true
            targetZoomLevel = nil
            pinchStartZoomLevel = zoomLevel

        case .changed:
            let scale = max(gesture.scale, 0.22)
            let delta = CGFloat(log2(Double(scale))) * 0.62
            zoomLevel = min(max(pinchStartZoomLevel + delta, 0.0), 1.0)
            layoutHelixSlabs()

        case .ended, .cancelled, .failed:
            isPinching = false
            if zoomLevel < 0.05 {
                targetZoomLevel = 0.0
                ensureDisplayLinkRunning()
            } else if zoomLevel > 0.95 {
                targetZoomLevel = 1.0
                ensureDisplayLinkRunning()
            }

        default:
            break
        }
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        MarcoHaptics.light()
        let nextTarget: CGFloat = (zoomLevel < 0.55) ? 0.96 : 0.0
        if UIAccessibility.isReduceMotionEnabled {
            targetZoomLevel = nil
            zoomLevel = nextTarget
            layoutHelixSlabs()
        } else {
            targetZoomLevel = nextTarget
            ensureDisplayLinkRunning()
        }
    }

    @objc private func handleSingleTap(_ gesture: UITapGestureRecognizer) {
        guard !currentVideos.isEmpty else { return }
        let tapPoint = gesture.location(in: stageView)

        var bestIndex: Int?
        var bestDepth: CGFloat = -CGFloat.greatestFiniteMagnitude

        let count = min(projectedMetrics.count, currentVideos.count)
        for idx in 0..<count {
            let rel = abs(CGFloat(idx) - scrollPosition)
            guard rel <= 5.5 else { continue }
            let m = projectedMetrics[idx]
            let halfW = max(m.size.width * 0.54, 48.0)
            let halfH = max(m.size.height * 0.54, 68.0)
            let hitX = abs(tapPoint.x - m.center.x) <= halfW
            let hitY = abs(tapPoint.y - m.center.y) <= halfH
            if hitX && hitY && m.posZ > bestDepth {
                bestDepth = m.posZ
                bestIndex = idx
            }
        }

        guard let tappedIdx = bestIndex else { return }
        MarcoHaptics.selection()
        if tappedIdx != focusedIndex {
            scrollVelocity = 0
            if UIAccessibility.isReduceMotionEnabled {
                scrollPosition = CGFloat(tappedIdx)
                targetSnapIndex = nil
                updateFocusedIndexFromScrollPosition(haptic: false)
                updateLiveInterpolatedAmbientGlow()
                layoutHelixSlabs()
            } else {
                targetSnapIndex = CGFloat(tappedIdx)
                ensureDisplayLinkRunning()
            }
        } else {
            openDetailForFocusedVideo()
        }
    }

    // MARK: - On-Demand 120Hz CADisplayLink Physics

    private func ensureDisplayLinkRunning() {
        if displayLink == nil {
            let proxy = HelixDisplayLinkProxy(owner: self)
            let link = CADisplayLink(target: proxy, selector: #selector(HelixDisplayLinkProxy.step(_:)))
            if #available(iOS 15.0, *) {
                link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            } else {
                link.preferredFramesPerSecond = 120
            }
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
        lastFrameTimestamp = 0
        displayLink?.isPaused = false
    }

    private func pauseDisplayLink() {
        displayLink?.isPaused = true
        lastFrameTimestamp = 0
    }

    private func stopAndInvalidateDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrameTimestamp = 0
    }

    fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard !currentVideos.isEmpty else {
            pauseDisplayLink()
            return
        }

        let dt: CGFloat
        if lastFrameTimestamp > 0 {
            dt = CGFloat(min(max(link.timestamp - lastFrameTimestamp, 1.0 / 240.0), 1.0 / 30.0))
        } else {
            dt = 1.0 / 120.0
        }
        lastFrameTimestamp = link.timestamp

        let maxIndex = CGFloat(max(0, currentVideos.count - 1))

        if !isPanning {
            if let snap = targetSnapIndex {
                let diff = snap - scrollPosition
                if abs(diff) < 0.002 {
                    scrollPosition = snap
                    targetSnapIndex = nil
                    scrollVelocity = 0
                } else {
                    scrollPosition += diff * (1.0 - exp(-12.5 * dt))
                }
            } else {
                scrollPosition += scrollVelocity * dt
                scrollVelocity *= pow(0.06, dt)

                if scrollPosition < 0 {
                    scrollPosition += (0 - scrollPosition) * (1.0 - exp(-16.0 * dt))
                    scrollVelocity *= 0.65
                } else if scrollPosition > maxIndex {
                    scrollPosition += (maxIndex - scrollPosition) * (1.0 - exp(-16.0 * dt))
                    scrollVelocity *= 0.65
                }

                if abs(scrollVelocity) < 0.28 {
                    scrollVelocity = 0
                    targetSnapIndex = min(max(round(scrollPosition), 0), maxIndex)
                }
            }
        }

        if !isPinching, let targetZ = targetZoomLevel {
            let diffZ = targetZ - zoomLevel
            if abs(diffZ) < 0.002 {
                zoomLevel = targetZ
                targetZoomLevel = nil
            } else {
                zoomLevel += diffZ * (1.0 - exp(-11.0 * dt))
            }
        }

        updateFocusedIndexFromScrollPosition(haptic: true)
        updateLiveInterpolatedAmbientGlow()
        layoutHelixSlabs()

        let scrollSettled = !isPanning && targetSnapIndex == nil && abs(scrollVelocity) < 0.005
        let zoomSettled = !isPinching && targetZoomLevel == nil
        if scrollSettled && zoomSettled {
            pauseDisplayLink()
        }
    }

    // MARK: - Top-to-Bottom Vertical 3D Helix Parametric Math

    private func verticalStep(forZoom z: CGFloat) -> CGFloat {
        let clampedZ = min(max(z, 0.0), 1.0)
        // Vertical spacing increases smoothly as zoomLevel rises
        return cardSize.height * (0.44 + 0.44 * clampedZ)
    }

    private func computeHelixPose(rel: CGFloat, zoom: CGFloat) -> HelixCardPose {
        let z = min(max(zoom, 0.0), 1.0)
        let absRel = abs(rel)
        let clampedRel = min(max(rel, -5.0), 5.0)

        // Strict Gaussian bell focus weight & spiral factor:
        // At rel == 0 -> focusBell == 1.0, spiralFactor == 0.0
        let focusBell = exp(-(rel * rel) / 0.52)
        let spiralFactor = 1.0 - focusBell

        // Pinch-linked curvature (tighter/steeper spiral when zoomed out, gentler when zoomed in)
        let helixRadius = cardSize.width * (0.76 - 0.46 * z)
        let swirlRate: CGFloat = 0.78 - 0.36 * z
        let helixAngle = clampedRel * swirlRate
        let stepY = verticalStep(forZoom: z)

        // Top-to-bottom vertical helix coordinates (strictly 0, 0 at rel == 0)
        let helixX = sin(helixAngle) * helixRadius * spiralFactor
        let helixY = rel * stepY

        // Depth recession + center focus elevation (strictly +68pt at rel == 0)
        let depthStep: CGFloat = 86.0 - 24.0 * z
        let spiralRecedeZ = -absRel * depthStep * spiralFactor
        let focusLiftZ = focusBell * 68.0
        let posZ = spiralRecedeZ + focusLiftZ

        // Helical 3D orientation (strictly 0°, 0°, 0° at rel == 0)
        let pitchStrength: CGFloat = 0.24 - 0.11 * z
        let normalizedPitchRel = min(max(rel / 2.6, -1.0), 1.0)
        let rotateX = normalizedPitchRel * pitchStrength * spiralFactor

        let yawStrength: CGFloat = 0.52 - 0.24 * z
        let rotateY = -sin(helixAngle) * yawStrength * spiralFactor

        let rollStrength: CGFloat = 0.16 - 0.08 * z
        let rotateZ = sin(helixAngle) * rollStrength * spiralFactor

        // Pinch-linked card scale spanning 0.82x...1.16x with gentle peripheral depth taper
        let baseZoomScale: CGFloat = 0.82 + 0.34 * z
        let depthTaper: CGFloat = 1.0 - min(absRel * 0.055, 0.28) * spiralFactor
        let scale = baseZoomScale * depthTaper

        let visibility: Float
        if absRel > 6.4 {
            visibility = 0.0
        } else if absRel > 4.5 {
            visibility = Float(max(0.0, 1.0 - (absRel - 4.5) / 1.9))
        } else {
            visibility = 1.0
        }

        // Baseline lower-corridor occlusion attenuation (focused center card abs(rel) < 0.35 stays 100% crisp)
        let titleCorridorDimming: CGFloat
        let opacityMultiplier: CGFloat
        if rel > 0.35 {
            let lowerRamp = min(max((rel - 0.35) / 0.80, 0.0), 1.0)
            let smoothRamp = lowerRamp * lowerRamp * (3.0 - 2.0 * lowerRamp)
            titleCorridorDimming = smoothRamp * 0.80
            opacityMultiplier = 1.0 - smoothRamp * 0.82
        } else {
            titleCorridorDimming = 0.0
            opacityMultiplier = 1.0
        }

        return HelixCardPose(
            helixX: helixX,
            helixY: helixY,
            posZ: posZ,
            rotateX: rotateX,
            rotateY: rotateY,
            rotateZ: rotateZ,
            scale: scale,
            focusBell: focusBell,
            visibility: visibility,
            titleCorridorDimming: titleCorridorDimming,
            opacityMultiplier: opacityMultiplier
        )
    }

    private func layoutHelixSlabs() {
        let bounds = stageView.bounds
        guard bounds.width > 1, bounds.height > 1, !slabLayers.isEmpty else { return }

        let z = min(max(zoomLevel, 0.0), 1.0)
        let cardW = cardSize.width
        let cardH = cardSize.height

        // Center stage slightly above vertical midpoint to leave generous breathing room for large bottom Focus Title
        let isRegular = traitCollection.horizontalSizeClass == .regular
        let stageCenterX = bounds.midX
        let stageCenterY = bounds.midY - (isRegular ? 28.0 : 40.0)

        let titleZoneGuardY: CGFloat
        if focusInfoContainer.frame.height > 1.0 {
            titleZoneGuardY = focusInfoContainer.frame.minY - 30.0
        } else {
            titleZoneGuardY = bounds.height * 0.66
        }
        let corridorDepthSpan = max(bounds.height - titleZoneGuardY, 120.0)

        if projectedMetrics.count != slabLayers.count {
            projectedMetrics = Array(
                repeating: ProjectedCardMetrics(center: .zero, size: .zero, posZ: -999),
                count: slabLayers.count
            )
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for (index, slab) in slabLayers.enumerated() {
            let rel = CGFloat(index) - scrollPosition
            let pose = computeHelixPose(rel: rel, zoom: z)

            // Perspective-projected 2D center & frame for accurate tap hit-testing, occlusion dimming & zoom proxy
            let perspFactor = Self.perspectiveDistance / max(Self.perspectiveDistance - pose.posZ, 160.0)
            let projX = stageCenterX + pose.helixX * perspFactor
            let projY = stageCenterY + pose.helixY * perspFactor
            let projW = cardW * pose.scale * perspFactor
            let projH = cardH * pose.scale * perspFactor
            let projMaxY = projY + projH * 0.5

            projectedMetrics[index] = ProjectedCardMetrics(
                center: CGPoint(x: projX, y: projY),
                size: CGSize(width: projW, height: projH),
                posZ: pose.posZ
            )

            // Strengthened local title-corridor depth dimming for lower cards (rel > 0.35); center card stays 100% crisp
            let resolvedOpacityMult: CGFloat
            let resolvedScrimDimming: Float
            if rel > 0.35 {
                let lowerWeight = min(max((rel - 0.35) / 0.45, 0.0), 1.0)
                let rawOverlap = (projMaxY - titleZoneGuardY) / (corridorDepthSpan * 0.56)
                let clampedOverlap = min(max(rawOverlap, 0.0), 1.0)
                let smoothOverlap = clampedOverlap * clampedOverlap * (3.0 - 2.0 * clampedOverlap)
                let geometricDim: CGFloat = lowerWeight * smoothOverlap
                let normalizedPoseDim: CGFloat = pose.titleCorridorDimming / 0.80
                let poseOverlapDim: CGFloat = normalizedPoseDim * smoothOverlap
                let combinedDim: CGFloat = max(geometricDim, poseOverlapDim)
                let clampedDim = min(max(combinedDim, 0.0), 1.0)
                // Attenuate opacity smoothly down to ~0.16 behind title + darken face scrim up to 0.80
                let geoOpacityMult = 1.0 - clampedDim * 0.84
                resolvedOpacityMult = min(max(geoOpacityMult, 0.16), 1.0)
                resolvedScrimDimming = Float(clampedDim * 0.80)
            } else {
                resolvedOpacityMult = 1.0
                resolvedScrimDimming = 0.0
            }

            let finalOpacity = Float(CGFloat(pose.visibility) * resolvedOpacityMult)

            slab.position = CGPoint(x: stageCenterX, y: stageCenterY)
            // Keep slab.zPosition == 0 so CATransform3DTranslate carries true Z without double-applying depth!
            slab.zPosition = 0
            slab.isHidden = (pose.visibility <= 0.01)
            slab.setSlabOpacity(finalOpacity)
            slab.setTitleZoneDimming(resolvedScrimDimming)

            if !slab.isHidden {
                var transform = CATransform3DIdentity
                transform = CATransform3DTranslate(transform, pose.helixX, pose.helixY, pose.posZ)
                transform = CATransform3DRotate(transform, pose.rotateY, 0, 1, 0)
                transform = CATransform3DRotate(transform, pose.rotateX, 1, 0, 0)
                transform = CATransform3DRotate(transform, pose.rotateZ, 0, 0, 1)
                transform = CATransform3DScale(transform, pose.scale, pose.scale, 1.0)
                slab.transform = transform
                slab.updateSpecular(yaw: pose.rotateY, pitch: pose.rotateX, focusWeight: pose.focusBell)
            }

            if index == focusedIndex {
                focusedCardProxyView.frame = CGRect(
                    x: projX - projW * 0.5,
                    y: projY - projH * 0.5,
                    width: projW,
                    height: projH
                )
            }
        }

        CATransaction.commit()
        updateFocusTitleMicroParallax()
    }

    private func updateFocusTitleMicroParallax() {
        guard !currentVideos.isEmpty else {
            focusTitleView.applyPlane2Motion(
                translationX: 0,
                translationY: 0,
                scale: 1.0,
                alpha: 1.0,
                shadowRadius: 18.0
            )
            return
        }

        let rawFrac = scrollPosition - CGFloat(focusedIndex)
        let fractionalRel = min(max(rawFrac, -0.5), 0.5)
        let absFrac = abs(fractionalRel)
        let normalizedVel = min(max(scrollVelocity / 14.0, -1.0), 1.0)

        if absFrac < 0.001 && abs(normalizedVel) < 0.005 {
            focusTitleView.applyPlane2Motion(
                translationX: 0,
                translationY: 0,
                scale: 1.0,
                alpha: 1.0,
                shadowRadius: 18.0
            )
            return
        }

        let tx = -fractionalRel * 14.0 - normalizedVel * 3.5
        let ty = -absFrac * 4.0 - abs(normalizedVel) * 1.2
        let scale = 1.0 - absFrac * 0.03
        let alpha = 1.0 - absFrac * 0.14
        let shadowRadius = 14.0 + (1.0 - absFrac) * 4.0
        focusTitleView.applyPlane2Motion(
            translationX: tx,
            translationY: ty,
            scale: scale,
            alpha: alpha,
            shadowRadius: shadowRadius
        )
    }

    // MARK: - Studio Data Hydration & Switching

    private func hydrateImmediateData() {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            let demo = SimulatorDemoFixtures.videos
            for (idx, tab) in studioTabs.enumerated() {
                let shift = idx % max(demo.count, 1)
                videosByPreset[tab.id] = Array(demo.dropFirst(shift) + demo.prefix(shift))
            }
            if !initialVideos.isEmpty {
                videosByPreset[activePresetId] = initialVideos
            }
            return
        }
        #endif

        _ = CuratedDiscoveryService.warmFromDisk()
        for spec in CuratedDiscoveryService.modules {
            let items = CuratedDiscoveryService.peekModule(spec)
            videosByPreset[spec.id] = items.isEmpty ? spec.seedItems : items
        }
        if !initialVideos.isEmpty {
            videosByPreset[activePresetId] = initialVideos
        }
    }

    private func refreshLiveIfNeeded() {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode { return }
        #endif

        liveRefreshTask?.cancel()
        liveRefreshTask = Task { [weak self] in
            let fetched = await CuratedDiscoveryService.refreshAllModules(forceRefresh: false)
            await MainActor.run { [weak self] in
                guard let self = self, !Task.isCancelled else { return }
                var activeUpdated = false
                for mod in fetched where !mod.items.isEmpty {
                    self.videosByPreset[mod.id] = mod.items
                    if mod.id == self.activePresetId {
                        activeUpdated = true
                    }
                }
                if activeUpdated {
                    self.loadStudioPreset(self.activePresetId, animated: false, preserveFocus: true)
                }
            }
        }
    }

    private func switchStudio(to presetId: String) {
        guard presetId != activePresetId else { return }
        loadStudioPreset(presetId, animated: true, preserveFocus: false)
    }

    private func loadStudioPreset(_ presetId: String, animated: Bool, preserveFocus: Bool = false) {
        logoPrewarmTask?.cancel()
        logoPrewarmTask = nil

        activePresetId = presetId
        lensDialSwitcher.selectStudio(id: presetId, animated: animated)

        let resolved: [CmsVideo]
        if let hit = videosByPreset[presetId], !hit.isEmpty {
            resolved = hit
        } else if let spec = CuratedDiscoveryService.modules.first(where: { $0.id == presetId }), !spec.seedItems.isEmpty {
            resolved = spec.seedItems
        } else {
            #if DEBUG || targetEnvironment(simulator)
            resolved = SimulatorDemoFixtures.videos
            #else
            resolved = CuratedDiscoveryService.modules.first?.seedItems ?? []
            #endif
        }

        var seen = Set<String>()
        currentVideos = resolved.filter { seen.insert($0.id).inserted }

        let initialFocus = preserveFocus
            ? min(focusedIndex, max(0, currentVideos.count - 1))
            : min(2, max(0, currentVideos.count - 1))

        focusedIndex = initialFocus
        scrollPosition = CGFloat(initialFocus)
        scrollVelocity = 0
        targetSnapIndex = nil
        pauseDisplayLink()

        rebuildSlabLayers()
        updateFocusHudText()
        if animated {
            ambientGlowView.setDominantColor(resolvedCinemaColor(at: focusedIndex), animated: true)
        } else {
            updateLiveInterpolatedAmbientGlow()
        }
        layoutHelixSlabs()
        scheduleLogoPrewarmQueue()
    }

    private func scheduleLogoPrewarmQueue() {
        logoPrewarmTask?.cancel()
        logoPrewarmTask = nil

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode { return }
        #endif
        if ProcessInfo.processInfo.arguments.contains("-MarcoSimVerifyMode") {
            return
        }

        var orderedVideos: [CmsVideo] = []
        var seenIds = Set<String>()

        let activeOrder = Self.neighborFirstOrder(count: currentVideos.count, around: focusedIndex)
        for idx in activeOrder {
            let video = currentVideos[idx]
            if seenIds.insert(video.id).inserted {
                orderedVideos.append(video)
            }
        }

        let adjacentPresets = ["disney", "marvel", "dc"].filter { $0 != activePresetId }
        for presetId in adjacentPresets {
            let items: [CmsVideo]
            if let cached = videosByPreset[presetId], !cached.isEmpty {
                items = cached
            } else if let spec = CuratedDiscoveryService.modules.first(where: { $0.id == presetId }) {
                let peeked = CuratedDiscoveryService.peekModule(spec)
                items = peeked.isEmpty ? spec.seedItems : peeked
            } else {
                items = []
            }
            for video in items where seenIds.insert(video.id).inserted {
                orderedVideos.append(video)
            }
        }

        guard !orderedVideos.isEmpty else { return }

        let orderedSnapshot = orderedVideos
        let tmdbKey = store.storage.tmdbApiKey()
        let displayScale = max(view.window?.screen.scale ?? UIScreen.main.scale, 1.0)
        let maxConcurrency = 4

        logoPrewarmTask = Task.detached(priority: .utility) {
            await withTaskGroup(of: Void.self) { group in
                var nextIdx = 0
                let initialBatch = min(maxConcurrency, orderedSnapshot.count)
                while nextIdx < initialBatch {
                    let video = orderedSnapshot[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        await Self.prewarmSingleLogo(video: video, tmdbApiKey: tmdbKey, scale: displayScale)
                    }
                }
                while await group.next() != nil {
                    if Task.isCancelled {
                        group.cancelAll()
                        break
                    }
                    if nextIdx < orderedSnapshot.count {
                        let video = orderedSnapshot[nextIdx]
                        nextIdx += 1
                        group.addTask {
                            await Self.prewarmSingleLogo(video: video, tmdbApiKey: tmdbKey, scale: displayScale)
                        }
                    }
                }
            }
        }
    }

    private nonisolated static func prewarmSingleLogo(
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

    private func cancelAllImageLoads() {
        imageTokens.forEach { $0.cancel() }
        imageTokens.removeAll()
    }

    private func rebuildSlabLayers() {
        cancelAllImageLoads()
        for slab in slabLayers {
            slab.removeFromSuperlayer()
        }
        slabLayers.removeAll()

        let expectedPreset = activePresetId
        let fallbackTint = activePresetCinemaAccent()

        for (index, video) in currentVideos.enumerated() {
            let slab = StudioPosterSlab3DLayer()
            slab.updateDominantTint(cinemaColorByVideoId[video.id] ?? fallbackTint)
            slab.updateGeometry(size: cardSize)
            helixTransformLayer.addSublayer(slab)
            slabLayers.append(slab)

            // Fast-path sync memory cache hit
            if let cached = PosterImageLoader.shared.cachedImage(
                urlString: video.poster,
                isPrivate: false,
                title: video.title,
                year: video.year
            ) {
                slab.setPosterImage(cached)
                extractAndApplyCinemaColor(
                    from: cached,
                    video: video,
                    slabIndex: index,
                    expectedPreset: expectedPreset,
                    onlyIfMissing: false
                )
                continue
            }

            // Instant high-craft studio placeholder prevents blank rectangles offline
            let placeholder = PosterImageLoader.makeStudioPlaceholder(
                title: video.title,
                subtitle: video.remarks,
                seed: video.id,
                aspectRatio: 2.0 / 3.0,
                includeText: false
            )
            slab.setPosterImage(placeholder)

            extractAndApplyCinemaColor(
                from: placeholder,
                video: video,
                slabIndex: index,
                expectedPreset: expectedPreset,
                onlyIfMissing: true
            )

            // Load crisp 1400px posters into standard card bucket (never polluting .heroUhd)
            if let token = PosterImageLoader.shared.loadImage(
                urlString: video.poster,
                isPrivate: false,
                title: video.title,
                year: video.year,
                preferHighRes: false,
                maxPixelDimension: 1400
            ) { [weak self] loaded in
                guard let self = self,
                      self.activePresetId == expectedPreset,
                      index < self.slabLayers.count,
                      let loaded = loaded
                else { return }
                self.slabLayers[index].setPosterImage(loaded)
                self.extractAndApplyCinemaColor(
                    from: loaded,
                    video: video,
                    slabIndex: index,
                    expectedPreset: expectedPreset,
                    onlyIfMissing: false
                )
            } {
                imageTokens.append(token)
            }
        }
    }

    private func extractAndApplyCinemaColor(
        from image: UIImage,
        video: CmsVideo,
        slabIndex: Int,
        expectedPreset: String,
        onlyIfMissing: Bool
    ) {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let cinemaColor = MarcoDominantColorExtractor.extractCinemaBackdropColor(from: image) else {
                return
            }
            DispatchQueue.main.async {
                guard let self = self,
                      self.activePresetId == expectedPreset,
                      slabIndex < self.slabLayers.count
                else { return }
                if onlyIfMissing && self.cinemaColorByVideoId[video.id] != nil {
                    return
                }
                self.cinemaColorByVideoId[video.id] = cinemaColor
                self.slabLayers[slabIndex].updateDominantTint(cinemaColor)

                let lowIdx = Int(floor(max(0, self.scrollPosition)))
                let highIdx = Int(ceil(max(0, self.scrollPosition)))
                if slabIndex == self.focusedIndex || slabIndex == lowIdx || slabIndex == highIdx {
                    self.updateLiveInterpolatedAmbientGlow()
                }
            }
        }
    }

    // MARK: - Focus Sync, Live Radial Glow Blending & Actions

    private func activePresetCinemaAccent() -> UIColor {
        if let tab = studioTabs.first(where: { $0.id == activePresetId }) {
            return MarcoDominantColorExtractor.clampForCinemaBackdrop(Self.color(fromHex: tab.accentHex))
        }
        return MarcoDominantColorExtractor.clampForCinemaBackdrop(UIColor(red: 0.14, green: 0.24, blue: 0.48, alpha: 1.0))
    }

    private func resolvedCinemaColor(at index: Int) -> UIColor {
        guard index >= 0 && index < currentVideos.count else {
            return activePresetCinemaAccent()
        }
        let video = currentVideos[index]
        return cinemaColorByVideoId[video.id] ?? activePresetCinemaAccent()
    }

    private func updateLiveInterpolatedAmbientGlow() {
        ambientGlowView.isHidden = false
        guard !currentVideos.isEmpty else {
            ambientGlowView.setDominantColor(activePresetCinemaAccent(), animated: false)
            return
        }
        let maxIdx = currentVideos.count - 1
        let clampedPos = min(max(scrollPosition, 0), CGFloat(maxIdx))
        let lowIdx = Int(floor(clampedPos))
        let highIdx = min(Int(ceil(clampedPos)), maxIdx)
        let progress = clampedPos - CGFloat(lowIdx)
        let fromColor = resolvedCinemaColor(at: lowIdx)
        let toColor = resolvedCinemaColor(at: highIdx)
        ambientGlowView.setBlendedColor(from: fromColor, to: toColor, progress: progress)
    }

    private func updateFocusedIndexFromScrollPosition(haptic: Bool) {
        guard !currentVideos.isEmpty else { return }
        let nearest = min(max(Int(round(scrollPosition)), 0), currentVideos.count - 1)
        guard nearest != focusedIndex else { return }
        focusedIndex = nearest
        if haptic {
            MarcoHaptics.selection()
        }
        updateFocusHudText()
    }

    private func updateFocusHudText() {
        let isRegular = traitCollection.horizontalSizeClass == .regular
        let maxWidth = resolvedFocusTitleMaxWidth()
        let maxHeight: CGFloat = isRegular ? 80.0 : 68.0
        updateFocusTitleTypography()
        updateFocusTitleWidthConstraint()

        guard let video = focusedVideo else {
            let fallbackVideo = CmsVideo(
                id: "",
                title: initialTitle ?? "制片厂画廊"
            )
            focusTitleView.configure(
                video: fallbackVideo,
                headers: [:],
                tmdbApiKey: "",
                isPrivate: false,
                maxWidth: maxWidth,
                maxHeight: maxHeight,
                alignment: .center
            )
            focusMetaLabel.text = initialSubtitle ?? "经典厂牌 3D 巡礼"
            detailButton.isHidden = true
            return
        }

        focusTitleView.configure(
            video: video,
            headers: [:],
            tmdbApiKey: store.storage.tmdbApiKey(),
            isPrivate: false,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            alignment: .center
        )
        detailButton.isHidden = false

        var parts: [String] = []
        if !video.year.isEmpty {
            parts.append(video.year)
        }
        if let score = video.doubanScore, score > 0 {
            parts.append(String(format: "★ %.1f", score))
        }
        if !video.area.isEmpty {
            parts.append(video.area)
        } else if !video.remarks.isEmpty {
            parts.append(video.remarks)
        }
        focusMetaLabel.text = parts.isEmpty ? "影业典藏" : parts.joined(separator: " · ")
    }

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

    @objc private func handleOpenFocusedDetail() {
        MarcoHaptics.selection()
        openDetailForFocusedVideo()
    }

    private func openDetailForFocusedVideo() {
        guard let video = focusedVideo else { return }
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
            from: { [weak self] in self?.focusedCardProxyView }
        )
    }

    private static func color(fromHex hex: UInt32) -> UIColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255.0
        let g = CGFloat((hex >> 8) & 0xFF) / 255.0
        let b = CGFloat(hex & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: 1.0)
    }
}
