// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Locked Media Specification Badge Row (12 Tech Styles + Douban & Rotten Tomatoes)

import MarcoIOSCore
import UIKit

/// Visual palette for a single plain-text media specification badge pill.
private struct MediaBadgePalette {
    let text: UIColor
    let glassFill: UIColor
    let solidFill: UIColor
    let lightFill: UIColor
    let lightText: UIColor
    let border: UIColor
    let symbolName: String?
}

/// Renders `MediaBadge` tokens from `MarcoIOSCore.MediaBadges` using the 12 locked visual styles
/// (DV metallic dark-gold, HDR10+ warm-amber, HDR orange, 4K indigo-blue, 8K violet, IMAX electric-blue,
/// ATMOS teal-cyan, DTS emerald, 60fps/120fps rose-red, 蓝光原盘/REMUX slate-gold, 1080P neutral-glass,
/// 国语/粤语/双语 soft-slate) plus dedicated Douban (`豆瓣 9.1` emerald) and Rotten Tomatoes (`烂番茄 95%` crimson) pills.
///
/// Supports both horizontal scroll and self-sizing wrapping flow layouts across iOS 14–26.
public final class MediaBadgeRowView: UIView {
    public enum LayoutMode: Equatable, Sendable {
        case wrappingFlow
        case horizontalScroll
    }

    public var layoutMode: LayoutMode {
        didSet {
            if oldValue != layoutMode {
                rebuildHierarchyForMode()
                rebuildPills()
            }
        }
    }

    /// Horizontal alignment used in `.wrappingFlow` mode (e.g. `.center` on compact iPhone Hero).
    public var alignment: NSTextAlignment = .left {
        didSet {
            if oldValue != alignment {
                setNeedsLayout()
            }
        }
    }

    /// Set `true` when rendered over dark full-bleed hero artwork so luminous glass tints stay crisp.
    public var onDarkBackdrop: Bool = false {
        didSet {
            if oldValue != onDarkBackdrop {
                rebuildPills()
            }
        }
    }

    private let scrollView = UIScrollView()
    private let horizontalStack = UIStackView()
    private let flowContainer = UIView()

    private var pillViews: [UIView] = []
    private var currentBadges: [MediaBadge] = []
    private var currentCompact: Bool = false
    private var lastFlowWidth: CGFloat = 0
    private var cachedFlowSize: CGSize = .zero

    public init(layoutMode: LayoutMode = .wrappingFlow) {
        self.layoutMode = layoutMode
        super.init(frame: .zero)
        setupBase()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupBase() {
        backgroundColor = .clear
        isOpaque = false
        clipsToBounds = false
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = false
        scrollView.backgroundColor = .clear

        horizontalStack.translatesAutoresizingMaskIntoConstraints = false
        horizontalStack.axis = .horizontal
        horizontalStack.alignment = .center
        horizontalStack.spacing = 6
        scrollView.addSubview(horizontalStack)

        flowContainer.translatesAutoresizingMaskIntoConstraints = false
        flowContainer.backgroundColor = .clear

        rebuildHierarchyForMode()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccessibilityChanged),
            name: UIAccessibility.reduceTransparencyStatusDidChangeNotification,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func handleAccessibilityChanged() {
        rebuildPills()
    }

    private func rebuildHierarchyForMode() {
        scrollView.removeFromSuperview()
        flowContainer.removeFromSuperview()

        switch layoutMode {
        case .horizontalScroll:
            addSubview(scrollView)
            NSLayoutConstraint.activate([
                scrollView.topAnchor.constraint(equalTo: topAnchor),
                scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
                scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
                scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),

                horizontalStack.topAnchor.constraint(equalTo: scrollView.topAnchor),
                horizontalStack.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
                horizontalStack.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
                horizontalStack.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
                horizontalStack.heightAnchor.constraint(equalTo: scrollView.heightAnchor),
            ])
        case .wrappingFlow:
            addSubview(flowContainer)
            NSLayoutConstraint.activate([
                flowContainer.topAnchor.constraint(equalTo: topAnchor),
                flowContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
                flowContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
                flowContainer.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
    }

    // MARK: - Public Configuration

    /// Extracts media spec badges + Douban & Rotten Tomatoes score pills from `video` and optional `line`.
    public func configure(
        video: CmsVideo,
        line: CmsLine? = nil,
        maxBadges: Int = 6,
        compact: Bool = false
    ) {
        let extracted = MediaBadges.videoBadges(for: video, line: line, maxBadges: max(maxBadges, 0))
        let combinedMeta = "\(video.remarks) \(video.description)"
        let douban = video.doubanScore ?? MediaBadges.extractDoubanScore(from: combinedMeta)
        let rt = video.rtScore ?? MediaBadges.extractRtScore(from: combinedMeta)

        var merged = buildScoreBadges(doubanScore: douban, rtScore: rt)
        var seenIds = Set(merged.map(\.id))

        let remainingSlots = maxBadges > 0 ? max(0, maxBadges - merged.count) : Int.max
        for badge in extracted where seenIds.insert(badge.id).inserted {
            if merged.count >= (maxBadges > 0 ? maxBadges : Int.max) { break }
            merged.append(badge)
        }

        // Supplement language badges (`国语` / `粤语` / `双语`) when present in metadata and slots remain.
        if merged.count < (maxBadges > 0 ? maxBadges : Int.max), remainingSlots > 0 {
            let langText = "\(video.title) \(video.remarks) \(line?.name ?? "")"
            for langBadge in Self.extractLanguageBadges(from: langText) {
                if merged.count >= (maxBadges > 0 ? maxBadges : Int.max) { break }
                if seenIds.insert(langBadge.id).inserted {
                    merged.append(langBadge)
                }
            }
        }

        currentBadges = merged
        currentCompact = compact
        rebuildPills()
    }

    /// Configures the row directly with pre-extracted `MediaBadge` tokens and optional rating scores.
    public func configure(
        badges: [MediaBadge],
        doubanScore: Double? = nil,
        rtScore: Int? = nil,
        maxBadges: Int = 6,
        compact: Bool = false
    ) {
        var merged = buildScoreBadges(doubanScore: doubanScore, rtScore: rtScore)
        var seen = Set(merged.map(\.id))
        for b in badges where seen.insert(b.id).inserted {
            if maxBadges > 0 && merged.count >= maxBadges { break }
            merged.append(b)
        }
        currentBadges = merged
        currentCompact = compact
        rebuildPills()
    }

    private func buildScoreBadges(doubanScore: Double?, rtScore: Int?) -> [MediaBadge] {
        var out: [MediaBadge] = []
        if let score = doubanScore, score >= 2.0 && score <= 10.0 {
            out.append(
                MediaBadge(
                    id: "score_douban",
                    group: "score",
                    label: String(format: "豆瓣 %.1f", score),
                    priority: 1,
                    style: .scoreDouban
                )
            )
        }
        if let rt = rtScore, rt >= 1 && rt <= 100 {
            out.append(
                MediaBadge(
                    id: "score_rt",
                    group: "score",
                    label: "烂番茄 \(rt)%",
                    priority: 2,
                    style: .scoreRottenTomatoes
                )
            )
        }
        return out
    }

    private static func extractLanguageBadges(from text: String) -> [MediaBadge] {
        guard !text.isEmpty else { return [] }
        var out: [MediaBadge] = []
        if text.contains("双语") || text.contains("国粤") {
            out.append(MediaBadge(id: "lang_bilingual", group: "language", label: "双语", priority: 610, style: .codecSlate))
        } else if text.contains("粤语") {
            out.append(MediaBadge(id: "lang_cantonese", group: "language", label: "粤语", priority: 615, style: .codecSlate))
        } else if text.contains("国语") {
            out.append(MediaBadge(id: "lang_mandarin", group: "language", label: "国语", priority: 620, style: .codecSlate))
        }
        return out
    }

    // MARK: - Pill Construction & Trait Refresh

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            rebuildPills()
        }
    }

    private func rebuildPills() {
        for sub in horizontalStack.arrangedSubviews {
            horizontalStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        for sub in flowContainer.subviews {
            sub.removeFromSuperview()
        }
        pillViews.removeAll()

        isHidden = currentBadges.isEmpty
        horizontalStack.spacing = currentCompact ? 5 : 6

        for badge in currentBadges {
            let pill = makePillView(for: badge, compact: currentCompact)
            pillViews.append(pill)
            switch layoutMode {
            case .horizontalScroll:
                horizontalStack.addArrangedSubview(pill)
            case .wrappingFlow:
                flowContainer.addSubview(pill)
            }
        }

        lastFlowWidth = 0
        cachedFlowSize = computeFlowLayout(forWidth: bounds.width > 1 ? bounds.width : 320, applyFrames: false)
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    private func makePillView(for badge: MediaBadge, compact: Bool) -> UIView {
        let palette = Self.palette(for: badge)
        let isDarkSurface = onDarkBackdrop || traitCollection.userInterfaceStyle == .dark
        let solidMode = UIAccessibility.isReduceTransparencyEnabled

        let bgColor: UIColor
        let textColor: UIColor
        let borderColor: UIColor
        if isDarkSurface {
            bgColor = solidMode ? palette.solidFill : palette.glassFill
            textColor = palette.text
            borderColor = palette.border
        } else {
            bgColor = palette.lightFill
            textColor = palette.lightText
            borderColor = palette.lightText.withAlphaComponent(0.28)
        }

        let container = UIView()
        container.backgroundColor = bgColor
        container.layer.cornerCurve = .continuous
        container.layer.borderWidth = 0.85
        container.layer.borderColor = borderColor.cgColor
        container.clipsToBounds = true
        container.isAccessibilityElement = true
        container.accessibilityLabel = badge.label

        let hPad: CGFloat = compact ? 6.5 : 8.5
        let vPad: CGFloat = compact ? 2.5 : 3.5
        let fontSize: CGFloat = compact ? 10.5 : 11.5
        let font = UIFont.monospacedDigitSystemFont(
            ofSize: fontSize,
            weight: compact ? .semibold : .bold
        )

        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 3.5
        stack.translatesAutoresizingMaskIntoConstraints = false

        if let symName = palette.symbolName,
           let img = MarcoSymbols.image(symName, pointSize: compact ? 9.0 : 10.0, weight: .bold)
        {
            let iv = UIImageView(image: img.withRenderingMode(.alwaysTemplate))
            iv.tintColor = textColor
            iv.contentMode = .scaleAspectFit
            iv.setContentHuggingPriority(.required, for: .horizontal)
            iv.setContentCompressionResistancePriority(.required, for: .horizontal)
            stack.addArrangedSubview(iv)
        }

        let label = UILabel()
        label.text = badge.label
        label.font = font
        label.textColor = textColor
        label.numberOfLines = 1
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.addArrangedSubview(label)

        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: vPad),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -vPad),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: hPad),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -hPad),
        ])

        let fitted = container.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
        container.layer.cornerRadius = ceil(fitted.height) * 0.5
        return container
    }

    // MARK: - Self-Sizing Layout (Wrapping Flow & Horizontal Scroll)

    public override var intrinsicContentSize: CGSize {
        guard !currentBadges.isEmpty else {
            return CGSize(width: UIView.noIntrinsicMetric, height: 0)
        }
        switch layoutMode {
        case .horizontalScroll:
            let h: CGFloat = currentCompact ? 22 : 26
            return CGSize(width: UIView.noIntrinsicMetric, height: h)
        case .wrappingFlow:
            let width = bounds.width > 1 ? bounds.width : 320
            let size = computeFlowLayout(forWidth: width, applyFrames: false)
            return CGSize(width: UIView.noIntrinsicMetric, height: size.height)
        }
    }

    public override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard !currentBadges.isEmpty else { return .zero }
        switch layoutMode {
        case .horizontalScroll:
            return CGSize(width: size.width, height: currentCompact ? 22 : 26)
        case .wrappingFlow:
            let targetWidth = size.width > 1 ? size.width : 320
            return computeFlowLayout(forWidth: targetWidth, applyFrames: false)
        }
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if layoutMode == .horizontalScroll {
            for pill in pillViews {
                pill.layer.cornerRadius = pill.bounds.height * 0.5
            }
            return
        }
        let w = bounds.width
        guard w > 1 else { return }
        let computed = computeFlowLayout(forWidth: w, applyFrames: true)
        if abs(w - lastFlowWidth) > 0.5 || abs(computed.height - cachedFlowSize.height) > 0.5 {
            lastFlowWidth = w
            cachedFlowSize = computed
            invalidateIntrinsicContentSize()
        }
    }

    @discardableResult
    private func computeFlowLayout(forWidth maxWidth: CGFloat, applyFrames: Bool) -> CGSize {
        guard !pillViews.isEmpty else { return .zero }
        let hSpacing: CGFloat = currentCompact ? 5 : 6
        let vSpacing: CGFloat = currentCompact ? 5 : 6

        struct Row {
            var items: [(view: UIView, size: CGSize)] = []
            var width: CGFloat = 0
            var height: CGFloat = 0
        }

        var rows: [Row] = []
        var currentRow = Row()

        for pill in pillViews {
            let rawSize = pill.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            let itemSize = CGSize(width: min(ceil(rawSize.width), maxWidth), height: ceil(rawSize.height))
            let projectedW = currentRow.items.isEmpty ? itemSize.width : (currentRow.width + hSpacing + itemSize.width)
            if !currentRow.items.isEmpty && projectedW > maxWidth {
                rows.append(currentRow)
                currentRow = Row()
            }
            currentRow.items.append((pill, itemSize))
            currentRow.width = currentRow.items.count == 1 ? itemSize.width : (currentRow.width + hSpacing + itemSize.width)
            currentRow.height = max(currentRow.height, itemSize.height)
        }
        if !currentRow.items.isEmpty {
            rows.append(currentRow)
        }

        var y: CGFloat = 0
        for (rowIdx, row) in rows.enumerated() {
            var x: CGFloat
            switch alignment {
            case .center:
                x = max(0, (maxWidth - row.width) * 0.5)
            case .right:
                x = max(0, maxWidth - row.width)
            default:
                x = 0
            }
            for item in row.items {
                if applyFrames {
                    let yOffset = (row.height - item.size.height) * 0.5
                    item.view.frame = CGRect(x: x, y: y + yOffset, width: item.size.width, height: item.size.height)
                    item.view.layer.cornerRadius = item.size.height * 0.5
                }
                x += item.size.width + hSpacing
            }
            y += row.height
            if rowIdx < rows.count - 1 {
                y += vSpacing
            }
        }
        return CGSize(width: maxWidth, height: y)
    }

    // MARK: - 12 Locked Tech Styles + Douban & Rotten Tomatoes Palettes

    private static func palette(for badge: MediaBadge) -> MediaBadgePalette {
        let id = badge.id.lowercased()
        let label = badge.label

        // Dedicated Score Badges
        if badge.style == .scoreDouban || id == "score_douban" {
            return MediaBadgePalette(
                text: UIColor(red: 0.369, green: 0.918, blue: 0.541, alpha: 1.0),
                glassFill: UIColor(red: 0.055, green: 0.612, blue: 0.275, alpha: 0.26),
                solidFill: UIColor(red: 0.063, green: 0.239, blue: 0.133, alpha: 0.94),
                lightFill: UIColor(red: 0.055, green: 0.612, blue: 0.275, alpha: 0.13),
                lightText: UIColor(red: 0.039, green: 0.451, blue: 0.196, alpha: 1.0),
                border: UIColor(red: 0.251, green: 0.855, blue: 0.459, alpha: 0.55),
                symbolName: "star.fill"
            )
        }
        if badge.style == .scoreRottenTomatoes || id == "score_rt" {
            return MediaBadgePalette(
                text: UIColor(red: 1.000, green: 0.467, blue: 0.431, alpha: 1.0),
                glassFill: UIColor(red: 0.918, green: 0.227, blue: 0.192, alpha: 0.24),
                solidFill: UIColor(red: 0.310, green: 0.094, blue: 0.094, alpha: 0.94),
                lightFill: UIColor(red: 0.878, green: 0.196, blue: 0.165, alpha: 0.12),
                lightText: UIColor(red: 0.749, green: 0.133, blue: 0.106, alpha: 1.0),
                border: UIColor(red: 1.000, green: 0.369, blue: 0.325, alpha: 0.55),
                symbolName: "flame.fill"
            )
        }

        // 1. DV — metallic dark-gold
        if id == "dr_dv" || id.hasPrefix("combo_dv") {
            return MediaBadgePalette(
                text: UIColor(red: 0.992, green: 0.847, blue: 0.478, alpha: 1.0),
                glassFill: UIColor(red: 0.745, green: 0.569, blue: 0.188, alpha: 0.28),
                solidFill: UIColor(red: 0.235, green: 0.180, blue: 0.075, alpha: 0.94),
                lightFill: UIColor(red: 0.745, green: 0.553, blue: 0.145, alpha: 0.15),
                lightText: UIColor(red: 0.565, green: 0.388, blue: 0.039, alpha: 1.0),
                border: UIColor(red: 0.949, green: 0.761, blue: 0.318, alpha: 0.60),
                symbolName: nil
            )
        }
        // 2. HDR10+ — warm-amber
        if id == "dr_hdr10plus" {
            return MediaBadgePalette(
                text: UIColor(red: 1.000, green: 0.765, blue: 0.329, alpha: 1.0),
                glassFill: UIColor(red: 0.961, green: 0.620, blue: 0.043, alpha: 0.25),
                solidFill: UIColor(red: 0.278, green: 0.173, blue: 0.055, alpha: 0.94),
                lightFill: UIColor(red: 0.922, green: 0.565, blue: 0.039, alpha: 0.14),
                lightText: UIColor(red: 0.690, green: 0.384, blue: 0.016, alpha: 1.0),
                border: UIColor(red: 1.000, green: 0.702, blue: 0.192, alpha: 0.56),
                symbolName: nil
            )
        }
        // 3. HDR / HDR10 / HLG — orange
        if id == "dr_hdr10" || id == "dr_hdr" || id == "dr_hlg" {
            return MediaBadgePalette(
                text: UIColor(red: 1.000, green: 0.659, blue: 0.341, alpha: 1.0),
                glassFill: UIColor(red: 1.000, green: 0.478, blue: 0.094, alpha: 0.24),
                solidFill: UIColor(red: 0.294, green: 0.141, blue: 0.063, alpha: 0.94),
                lightFill: UIColor(red: 0.949, green: 0.431, blue: 0.082, alpha: 0.14),
                lightText: UIColor(red: 0.753, green: 0.306, blue: 0.027, alpha: 1.0),
                border: UIColor(red: 1.000, green: 0.565, blue: 0.196, alpha: 0.55),
                symbolName: nil
            )
        }
        // 4. 4K — indigo-blue
        if id == "res_4k" {
            return MediaBadgePalette(
                text: UIColor(red: 0.600, green: 0.737, blue: 1.000, alpha: 1.0),
                glassFill: UIColor(red: 0.259, green: 0.412, blue: 0.961, alpha: 0.26),
                solidFill: UIColor(red: 0.106, green: 0.161, blue: 0.345, alpha: 0.94),
                lightFill: UIColor(red: 0.235, green: 0.388, blue: 0.922, alpha: 0.13),
                lightText: UIColor(red: 0.169, green: 0.306, blue: 0.784, alpha: 1.0),
                border: UIColor(red: 0.427, green: 0.576, blue: 1.000, alpha: 0.56),
                symbolName: nil
            )
        }
        // 5. 8K — violet
        if id == "res_8k" {
            return MediaBadgePalette(
                text: UIColor(red: 0.855, green: 0.686, blue: 1.000, alpha: 1.0),
                glassFill: UIColor(red: 0.600, green: 0.278, blue: 0.961, alpha: 0.28),
                solidFill: UIColor(red: 0.200, green: 0.114, blue: 0.322, alpha: 0.94),
                lightFill: UIColor(red: 0.549, green: 0.247, blue: 0.910, alpha: 0.13),
                lightText: UIColor(red: 0.435, green: 0.165, blue: 0.745, alpha: 1.0),
                border: UIColor(red: 0.749, green: 0.467, blue: 1.000, alpha: 0.58),
                symbolName: nil
            )
        }
        // 6. IMAX — electric-blue
        if id == "ed_imax" {
            return MediaBadgePalette(
                text: UIColor(red: 0.396, green: 0.824, blue: 1.000, alpha: 1.0),
                glassFill: UIColor(red: 0.039, green: 0.518, blue: 1.000, alpha: 0.26),
                solidFill: UIColor(red: 0.071, green: 0.180, blue: 0.325, alpha: 0.94),
                lightFill: UIColor(red: 0.000, green: 0.478, blue: 1.000, alpha: 0.13),
                lightText: UIColor(red: 0.000, green: 0.388, blue: 0.820, alpha: 1.0),
                border: UIColor(red: 0.247, green: 0.722, blue: 1.000, alpha: 0.58),
                symbolName: nil
            )
        }
        // 7. ATMOS — teal-cyan
        if id == "aud_atmos" {
            return MediaBadgePalette(
                text: UIColor(red: 0.439, green: 0.929, blue: 0.949, alpha: 1.0),
                glassFill: UIColor(red: 0.078, green: 0.722, blue: 0.776, alpha: 0.25),
                solidFill: UIColor(red: 0.067, green: 0.220, blue: 0.251, alpha: 0.94),
                lightFill: UIColor(red: 0.055, green: 0.635, blue: 0.690, alpha: 0.13),
                lightText: UIColor(red: 0.035, green: 0.463, blue: 0.514, alpha: 1.0),
                border: UIColor(red: 0.298, green: 0.855, blue: 0.890, alpha: 0.55),
                symbolName: nil
            )
        }
        // 8. DTS / DTS:X / DTS-HD — emerald
        if id.hasPrefix("aud_dts") {
            return MediaBadgePalette(
                text: UIColor(red: 0.412, green: 0.910, blue: 0.588, alpha: 1.0),
                glassFill: UIColor(red: 0.157, green: 0.784, blue: 0.400, alpha: 0.24),
                solidFill: UIColor(red: 0.075, green: 0.224, blue: 0.137, alpha: 0.94),
                lightFill: UIColor(red: 0.118, green: 0.667, blue: 0.333, alpha: 0.13),
                lightText: UIColor(red: 0.086, green: 0.502, blue: 0.247, alpha: 1.0),
                border: UIColor(red: 0.282, green: 0.851, blue: 0.486, alpha: 0.55),
                symbolName: nil
            )
        }
        // 9. 60fps / 120fps — rose-red
        if id == "fps_60" || id == "fps_120" {
            return MediaBadgePalette(
                text: UIColor(red: 1.000, green: 0.533, blue: 0.624, alpha: 1.0),
                glassFill: UIColor(red: 0.957, green: 0.247, blue: 0.369, alpha: 0.24),
                solidFill: UIColor(red: 0.302, green: 0.098, blue: 0.145, alpha: 0.94),
                lightFill: UIColor(red: 0.886, green: 0.192, blue: 0.322, alpha: 0.12),
                lightText: UIColor(red: 0.745, green: 0.118, blue: 0.243, alpha: 1.0),
                border: UIColor(red: 1.000, green: 0.400, blue: 0.514, alpha: 0.55),
                symbolName: nil
            )
        }
        // 10. 蓝光原盘 / REMUX — slate-gold
        if id == "src_remux" || id == "src_bluray" || id == "src_iso" {
            return MediaBadgePalette(
                text: UIColor(red: 0.941, green: 0.831, blue: 0.608, alpha: 1.0),
                glassFill: UIColor(red: 0.525, green: 0.471, blue: 0.353, alpha: 0.28),
                solidFill: UIColor(red: 0.196, green: 0.184, blue: 0.153, alpha: 0.94),
                lightFill: UIColor(red: 0.525, green: 0.439, blue: 0.251, alpha: 0.14),
                lightText: UIColor(red: 0.420, green: 0.333, blue: 0.145, alpha: 1.0),
                border: UIColor(red: 0.867, green: 0.745, blue: 0.486, alpha: 0.54),
                symbolName: nil
            )
        }
        // 11. 1080P — neutral-glass
        if id == "res_1080p" {
            return MediaBadgePalette(
                text: UIColor(red: 0.898, green: 0.914, blue: 0.949, alpha: 1.0),
                glassFill: UIColor(red: 0.529, green: 0.545, blue: 0.600, alpha: 0.24),
                solidFill: UIColor(red: 0.165, green: 0.173, blue: 0.204, alpha: 0.92),
                lightFill: UIColor(red: 0.463, green: 0.478, blue: 0.529, alpha: 0.13),
                lightText: UIColor(red: 0.251, green: 0.267, blue: 0.314, alpha: 1.0),
                border: UIColor(red: 0.820, green: 0.835, blue: 0.878, alpha: 0.36),
                symbolName: nil
            )
        }
        // 12. 国语 / 粤语 / 双语 — soft-slate
        if id.hasPrefix("lang_") || label.contains("国语") || label.contains("粤语") || label.contains("双语") {
            return MediaBadgePalette(
                text: UIColor(red: 0.824, green: 0.855, blue: 0.922, alpha: 1.0),
                glassFill: UIColor(red: 0.392, green: 0.455, blue: 0.545, alpha: 0.26),
                solidFill: UIColor(red: 0.145, green: 0.169, blue: 0.216, alpha: 0.92),
                lightFill: UIColor(red: 0.392, green: 0.455, blue: 0.545, alpha: 0.13),
                lightText: UIColor(red: 0.259, green: 0.314, blue: 0.400, alpha: 1.0),
                border: UIColor(red: 0.659, green: 0.714, blue: 0.812, alpha: 0.42),
                symbolName: nil
            )
        }

        // Fallback to canonical `MediaBadgeStyle` tokens (matching `shared/ui-spec/motion-tokens.json#badgeStyles`)
        switch badge.style {
        case .uhdGold, .editionGold:
            return MediaBadgePalette(
                text: UIColor(red: 1.000, green: 0.702, blue: 0.251, alpha: 1.0),
                glassFill: UIColor(red: 1.000, green: 0.624, blue: 0.039, alpha: 0.18),
                solidFill: UIColor(red: 0.227, green: 0.157, blue: 0.063, alpha: 0.92),
                lightFill: UIColor(red: 0.922, green: 0.565, blue: 0.039, alpha: 0.13),
                lightText: UIColor(red: 0.690, green: 0.396, blue: 0.020, alpha: 1.0),
                border: UIColor(red: 1.000, green: 0.624, blue: 0.039, alpha: 0.45),
                symbolName: nil
            )
        case .hdCyan, .streamTeal:
            return MediaBadgePalette(
                text: UIColor(red: 0.439, green: 0.843, blue: 1.000, alpha: 1.0),
                glassFill: UIColor(red: 0.392, green: 0.824, blue: 1.000, alpha: 0.18),
                solidFill: UIColor(red: 0.078, green: 0.173, blue: 0.220, alpha: 0.92),
                lightFill: UIColor(red: 0.098, green: 0.588, blue: 0.824, alpha: 0.12),
                lightText: UIColor(red: 0.047, green: 0.443, blue: 0.643, alpha: 1.0),
                border: UIColor(red: 0.392, green: 0.824, blue: 1.000, alpha: 0.40),
                symbolName: nil
            )
        case .visionPurple, .premiumCombo:
            return MediaBadgePalette(
                text: UIColor(red: 0.871, green: 0.690, blue: 1.000, alpha: 1.0),
                glassFill: UIColor(red: 0.749, green: 0.353, blue: 0.949, alpha: 0.20),
                solidFill: UIColor(red: 0.176, green: 0.106, blue: 0.220, alpha: 0.92),
                lightFill: UIColor(red: 0.588, green: 0.251, blue: 0.843, alpha: 0.12),
                lightText: UIColor(red: 0.471, green: 0.165, blue: 0.706, alpha: 1.0),
                border: UIColor(red: 0.749, green: 0.353, blue: 0.949, alpha: 0.45),
                symbolName: nil
            )
        case .hdrBlue, .spatialAudio:
            return MediaBadgePalette(
                text: UIColor(red: 0.392, green: 0.824, blue: 1.000, alpha: 1.0),
                glassFill: UIColor(red: 0.039, green: 0.518, blue: 1.000, alpha: 0.20),
                solidFill: UIColor(red: 0.071, green: 0.149, blue: 0.251, alpha: 0.92),
                lightFill: UIColor(red: 0.039, green: 0.486, blue: 0.941, alpha: 0.12),
                lightText: UIColor(red: 0.024, green: 0.380, blue: 0.784, alpha: 1.0),
                border: UIColor(red: 0.039, green: 0.518, blue: 1.000, alpha: 0.44),
                symbolName: nil
            )
        case .discEmerald:
            return MediaBadgePalette(
                text: UIColor(red: 0.388, green: 0.902, blue: 0.510, alpha: 1.0),
                glassFill: UIColor(red: 0.188, green: 0.820, blue: 0.345, alpha: 0.18),
                solidFill: UIColor(red: 0.078, green: 0.180, blue: 0.110, alpha: 0.92),
                lightFill: UIColor(red: 0.141, green: 0.678, blue: 0.294, alpha: 0.12),
                lightText: UIColor(red: 0.094, green: 0.494, blue: 0.212, alpha: 1.0),
                border: UIColor(red: 0.188, green: 0.820, blue: 0.345, alpha: 0.40),
                symbolName: nil
            )
        case .sdNeutral, .standardAudio, .codecSlate, .platformTag, .scoreDouban, .scoreRottenTomatoes:
            return MediaBadgePalette(
                text: UIColor(red: 0.855, green: 0.863, blue: 0.898, alpha: 1.0),
                glassFill: UIColor(red: 0.471, green: 0.471, blue: 0.518, alpha: 0.22),
                solidFill: UIColor(red: 0.145, green: 0.145, blue: 0.169, alpha: 0.92),
                lightFill: UIColor(red: 0.463, green: 0.463, blue: 0.502, alpha: 0.11),
                lightText: UIColor(red: 0.267, green: 0.275, blue: 0.322, alpha: 1.0),
                border: UIColor(red: 0.922, green: 0.922, blue: 0.961, alpha: 0.28),
                symbolName: nil
            )
        }
    }
}
