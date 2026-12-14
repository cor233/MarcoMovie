// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Streaming Incremental Cross-Site Search, Smart Aggregation, All-Posters Grid,
// Per-Site Hit Filter Strip, Manual Source Verification Banner & Zero-State History / Hot Grid

import MarcoIOSCore
import UIKit

// MARK: - Wrapping Flow Container for Chips & Source Pills

private final class WrappingChipFlowView: UIView {
    var horizontalSpacing: CGFloat = 7
    var verticalSpacing: CGFloat = 7
    private var chipViews: [UIView] = []
    private var lastLaidOutWidth: CGFloat = 0
    private var cachedHeight: CGFloat = 0

    func setChips(_ views: [UIView]) {
        for sub in chipViews { sub.removeFromSuperview() }
        chipViews = views
        for v in views {
            v.translatesAutoresizingMaskIntoConstraints = true
            addSubview(v)
        }
        lastLaidOutWidth = 0
        let w = bounds.width > 1 ? bounds.width : 300
        cachedHeight = computeLayout(maxWidth: w, applyFrames: false).height
        invalidateIntrinsicContentSize()
        setNeedsLayout()
    }

    override var intrinsicContentSize: CGSize {
        guard !chipViews.isEmpty else { return CGSize(width: UIView.noIntrinsicMetric, height: 0) }
        let w = bounds.width > 1 ? bounds.width : 300
        let h = computeLayout(maxWidth: w, applyFrames: false).height
        return CGSize(width: UIView.noIntrinsicMetric, height: h)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        guard !chipViews.isEmpty else { return .zero }
        let w = size.width > 1 ? size.width : 300
        return computeLayout(maxWidth: w, applyFrames: false)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        guard w > 1 else { return }
        let computed = computeLayout(maxWidth: w, applyFrames: true)
        if abs(w - lastLaidOutWidth) > 0.5 || abs(computed.height - cachedHeight) > 0.5 {
            lastLaidOutWidth = w
            cachedHeight = computed.height
            invalidateIntrinsicContentSize()
        }
    }

    @discardableResult
    private func computeLayout(maxWidth: CGFloat, applyFrames: Bool) -> CGSize {
        guard !chipViews.isEmpty else { return .zero }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0

        for chip in chipViews {
            let fitted = chip.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize)
            let itemW = min(ceil(fitted.width), maxWidth)
            let itemH = max(26, ceil(fitted.height))
            if x > 0 && x + itemW > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            if applyFrames {
                chip.frame = CGRect(x: x, y: y, width: itemW, height: itemH)
                chip.layer.cornerRadius = itemH * 0.5
            }
            x += itemW + horizontalSpacing
            rowHeight = max(rowHeight, itemH)
        }
        return CGSize(width: maxWidth, height: y + rowHeight)
    }
}

// MARK: - Zero-State Search History Cell

private final class SearchHistoryChipsCell: UICollectionViewCell {
    static let reuseIdentifier = "SearchHistoryChipsCell"

    private let headerRow = UIStackView()
    private let titleLabel = UILabel()
    private let clearButton = UIButton(type: .system)
    private let chipFlow = WrappingChipFlowView()

    var onSelectKeyword: ((String) -> Void)?
    var onDeleteKeyword: ((String) -> Void)?
    var onClearAll: (() -> Void)?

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

        let clockIcon = UIImageView(image: MarcoSymbols.image("clock", pointSize: 13, weight: .semibold, hierarchicalColor: MarcoColors.secondaryText))
        clockIcon.contentMode = .scaleAspectFit

        titleLabel.text = "最近搜索"
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.secondaryText

        clearButton.setTitle("清空历史", for: .normal)
        clearButton.titleLabel?.font = MarcoTypography.caption
        clearButton.setTitleColor(MarcoColors.destructive, for: .normal)
        clearButton.addTarget(self, action: #selector(handleClear), for: .touchUpInside)

        headerRow.translatesAutoresizingMaskIntoConstraints = false
        headerRow.axis = .horizontal
        headerRow.spacing = 6
        headerRow.alignment = .center
        headerRow.addArrangedSubview(clockIcon)
        headerRow.addArrangedSubview(titleLabel)
        headerRow.addArrangedSubview(UIView())
        headerRow.addArrangedSubview(clearButton)
        contentView.addSubview(headerRow)

        chipFlow.translatesAutoresizingMaskIntoConstraints = false
        chipFlow.horizontalSpacing = 8
        chipFlow.verticalSpacing = 8
        contentView.addSubview(chipFlow)

        NSLayoutConstraint.activate([
            headerRow.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
            headerRow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            headerRow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            chipFlow.topAnchor.constraint(equalTo: headerRow.bottomAnchor, constant: 10),
            chipFlow.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            chipFlow.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            chipFlow.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
        ])
    }

    @objc private func handleClear() {
        MarcoHaptics.warning()
        onClearAll?()
    }

    func configure(keywords: [String], canClear: Bool) {
        clearButton.isHidden = !canClear
        let views: [UIView] = keywords.prefix(16).map { kw in
            makeDeletableHistoryChip(keyword: kw, allowDelete: canClear)
        }
        chipFlow.setChips(views)
    }

    private func makeDeletableHistoryChip(keyword: String, allowDelete: Bool) -> UIView {
        let container = UIView()
        container.backgroundColor = MarcoColors.cardSurface
        container.layer.cornerCurve = .continuous
        container.applyHairlineBorder()

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 2
        container.addSubview(stack)

        let textBtn = UIButton(type: .system)
        textBtn.setTitle(keyword, for: .normal)
        textBtn.titleLabel?.font = MarcoTypography.cardSubtitle
        textBtn.setTitleColor(MarcoColors.primaryText, for: .normal)
        textBtn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: allowDelete ? 4 : 11)
        textBtn.addAction(UIAction { [weak self] _ in
            MarcoHaptics.selection()
            self?.onSelectKeyword?(keyword)
        }, for: .touchUpInside)
        stack.addArrangedSubview(textBtn)

        if allowDelete {
            let delBtn = UIButton(type: .system)
            delBtn.setImage(MarcoSymbols.image("xmark", pointSize: 10, weight: .bold), for: .normal)
            delBtn.tintColor = MarcoColors.tertiaryText
            delBtn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 4, bottom: 6, right: 9)
            delBtn.accessibilityLabel = "删除搜索词 \(keyword)"
            delBtn.addAction(UIAction { [weak self] _ in
                MarcoHaptics.light()
                self?.onDeleteKeyword?(keyword)
            }, for: .touchUpInside)
            stack.addArrangedSubview(delBtn)
        }

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        ])
        return container
    }
}

// MARK: - Aggregated Work Card Cell (`智能聚合` Mode)

private final class AggregatedWorkCardCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "AggregatedWorkCardCell"

    private static let initialVisiblePillCount = 6

    private let cardView = UIView()
    private let posterContainer = UIView()
    private let posterImageView = UIImageView()
    private let ratingBadge = UILabel()

    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let actorLabel = UILabel()
    private let badgeRow = MediaBadgeRowView(layoutMode: .wrappingFlow)
    private let summaryRow = UIStackView()
    private let sourceCountBadge = UILabel()
    private let remarksBadge = UILabel()

    private let dividerView = UIView()
    private let sourcePillsFlow = WrappingChipFlowView()

    private var imageToken: PosterImageLoadToken?
    private var currentGroupId: String?
    private var hasLoadedRealArtwork: Bool = false
    private var needsArtworkReload: Bool = false
    private var isLoadingArtwork: Bool = false
    private var lastConfig: (group: AggregatedWorkGroup, expanded: Bool, headers: [String: String], isPrivate: Bool)?

    var onSelectSource: ((WorkSourceRef, UIView?) -> Void)?
    var onToggleExpand: (() -> Void)?

    var zoomSourceView: UIView { posterContainer }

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
        contentView.backgroundColor = .clear

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.backgroundColor = MarcoColors.cardSurface
        cardView.applyContinuousCorners(MarcoRadii.card)
        cardView.applyHairlineBorder()
        contentView.addSubview(cardView)

        posterContainer.translatesAutoresizingMaskIntoConstraints = false
        posterContainer.backgroundColor = MarcoColors.posterPlaceholderBase
        posterContainer.applyContinuousCorners(11)
        posterContainer.clipsToBounds = true
        cardView.addSubview(posterContainer)

        posterImageView.translatesAutoresizingMaskIntoConstraints = false
        posterImageView.contentMode = .scaleAspectFill
        posterImageView.clipsToBounds = true
        posterContainer.addSubview(posterImageView)

        ratingBadge.translatesAutoresizingMaskIntoConstraints = false
        ratingBadge.font = MarcoTypography.monospacedDigits(size: 10, weight: .bold)
        ratingBadge.textColor = MarcoColors.ratingGold
        ratingBadge.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        ratingBadge.applyContinuousCorners(5)
        ratingBadge.isHidden = true
        posterContainer.addSubview(ratingBadge)

        let infoStack = UIStackView()
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.axis = .vertical
        infoStack.spacing = 4.5
        infoStack.alignment = .fill
        cardView.addSubview(infoStack)

        titleLabel.font = UIFont.systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 2
        titleLabel.lineBreakMode = .byTruncatingTail

        metaLabel.font = MarcoTypography.cardSubtitle
        metaLabel.textColor = MarcoColors.secondaryText
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail

        actorLabel.font = MarcoTypography.caption
        actorLabel.textColor = MarcoColors.tertiaryText
        actorLabel.numberOfLines = 1
        actorLabel.lineBreakMode = .byTruncatingTail

        badgeRow.translatesAutoresizingMaskIntoConstraints = false

        sourceCountBadge.font = UIFont.systemFont(ofSize: 11, weight: .bold)
        sourceCountBadge.applyContinuousCorners(9)
        sourceCountBadge.setContentHuggingPriority(.required, for: .horizontal)
        sourceCountBadge.setContentCompressionResistancePriority(.required, for: .horizontal)

        remarksBadge.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        remarksBadge.textColor = MarcoColors.secondaryText
        remarksBadge.backgroundColor = MarcoColors.subtleFill
        remarksBadge.applyContinuousCorners(9)
        remarksBadge.lineBreakMode = .byTruncatingTail

        summaryRow.axis = .horizontal
        summaryRow.spacing = 6
        summaryRow.alignment = .center
        summaryRow.addArrangedSubview(sourceCountBadge)
        summaryRow.addArrangedSubview(remarksBadge)
        summaryRow.addArrangedSubview(UIView())

        infoStack.addArrangedSubview(titleLabel)
        infoStack.addArrangedSubview(metaLabel)
        infoStack.addArrangedSubview(actorLabel)
        infoStack.addArrangedSubview(badgeRow)
        infoStack.addArrangedSubview(summaryRow)

        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.backgroundColor = MarcoColors.separator
        cardView.addSubview(dividerView)

        sourcePillsFlow.translatesAutoresizingMaskIntoConstraints = false
        sourcePillsFlow.horizontalSpacing = 7
        sourcePillsFlow.verticalSpacing = 7
        cardView.addSubview(sourcePillsFlow)

        NSLayoutConstraint.activate([
            cardView.topAnchor.constraint(equalTo: contentView.topAnchor),
            cardView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            cardView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            posterContainer.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            posterContainer.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            posterContainer.widthAnchor.constraint(equalToConstant: 76),
            posterContainer.heightAnchor.constraint(equalToConstant: 112),

            posterImageView.topAnchor.constraint(equalTo: posterContainer.topAnchor),
            posterImageView.leadingAnchor.constraint(equalTo: posterContainer.leadingAnchor),
            posterImageView.trailingAnchor.constraint(equalTo: posterContainer.trailingAnchor),
            posterImageView.bottomAnchor.constraint(equalTo: posterContainer.bottomAnchor),

            ratingBadge.topAnchor.constraint(equalTo: posterContainer.topAnchor, constant: 5),
            ratingBadge.leadingAnchor.constraint(equalTo: posterContainer.leadingAnchor, constant: 5),
            ratingBadge.heightAnchor.constraint(equalToConstant: 17),

            infoStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 12),
            infoStack.leadingAnchor.constraint(equalTo: posterContainer.trailingAnchor, constant: 12),
            infoStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),

            dividerView.topAnchor.constraint(greaterThanOrEqualTo: posterContainer.bottomAnchor, constant: 10),
            dividerView.topAnchor.constraint(greaterThanOrEqualTo: infoStack.bottomAnchor, constant: 10),
            dividerView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            dividerView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            dividerView.heightAnchor.constraint(equalToConstant: 0.6),

            sourcePillsFlow.topAnchor.constraint(equalTo: dividerView.bottomAnchor, constant: 10),
            sourcePillsFlow.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 12),
            sourcePillsFlow.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -12),
            sourcePillsFlow.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -12),
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        currentGroupId = nil
        hasLoadedRealArtwork = false
        needsArtworkReload = false
        isLoadingArtwork = false
        lastConfig = nil
        posterImageView.image = nil
    }

    func configure(group: AggregatedWorkGroup, expanded: Bool, headers: [String: String], isPrivate: Bool) {
        let isSameGroup = (currentGroupId == group.id)
        let preserveExistingArtwork = isSameGroup && hasLoadedRealArtwork && posterImageView.image != nil

        imageToken?.cancel()
        imageToken = nil
        isLoadingArtwork = false
        currentGroupId = group.id
        lastConfig = (group, expanded, headers, isPrivate)
        titleLabel.text = group.displayTitle

        let primaryVideo = group.primarySource.video
        let cleanTag = CmsVideo.sanitizeNonDirectoryLabel(group.tag, isDirectory: primaryVideo.isDirectoryItem)
        let metaParts = [group.year, group.area, cleanTag].filter { !$0.isEmpty }
        metaLabel.text = metaParts.joined(separator: " · ")
        metaLabel.isHidden = metaParts.isEmpty

        actorLabel.text = group.actor
        actorLabel.isHidden = group.actor.isEmpty

        badgeRow.configure(video: primaryVideo, line: primaryVideo.lines.first, maxBadges: 4, compact: true)

        let multi = group.sourceCount > 1
        sourceCountBadge.text = multi ? "  共 \(group.sourceCount) 个片源  " : "  1 个片源  "
        sourceCountBadge.backgroundColor = multi ? MarcoColors.accentTint.withAlphaComponent(0.16) : MarcoColors.subtleFill
        sourceCountBadge.textColor = multi ? MarcoColors.accentTint : MarcoColors.secondaryText

        let cleanRemarks = CmsVideo.sanitizeNonDirectoryLabel(group.remarks, isDirectory: primaryVideo.isDirectoryItem)
        if !cleanRemarks.isEmpty {
            remarksBadge.text = "  \(cleanRemarks)  "
            remarksBadge.isHidden = false
        } else {
            remarksBadge.isHidden = true
        }

        if let score = group.doubanScore, score > 0 {
            ratingBadge.text = String(format: " ★ %.1f ", score)
            ratingBadge.isHidden = false
        } else {
            ratingBadge.isHidden = true
        }

        // Wrapping clickable source pills
        let hasExtra = group.sources.count > Self.initialVisiblePillCount
        let visibleRefs = (expanded || !hasExtra)
            ? group.sources
            : Array(group.sources.prefix(Self.initialVisiblePillCount))
        let hiddenCount = group.sources.count - visibleRefs.count

        var pills: [UIView] = visibleRefs.map { ref in
            makeSourcePillButton(for: ref)
        }
        if hiddenCount > 0 {
            pills.append(makeExpandTogglePill(title: "+\(hiddenCount) 更多"))
        } else if expanded && hasExtra {
            pills.append(makeExpandTogglePill(title: "收起"))
        }
        sourcePillsFlow.setChips(pills)

        let cleanedPosterTitle = CanonicalTitleCleaner.clean(group.displayTitle)
        let effectivePosterTitle = cleanedPosterTitle.isEmpty ? group.displayTitle : cleanedPosterTitle
        let effectivePosterYear = CanonicalTitleCleaner.extractYear(
            from: primaryVideo.title,
            fallbackYear: group.year
        ) ?? group.year

        // Sync memory cache fast-path prevents placeholder flash on scroll
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: group.poster,
            headers: headers,
            isPrivate: isPrivate,
            title: effectivePosterTitle,
            year: effectivePosterYear
        ) {
            posterImageView.image = cached
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            return
        }

        if preserveExistingArtwork {
            needsArtworkReload = false
            return
        }

        hasLoadedRealArtwork = false
        needsArtworkReload = true

        let placeholder = PosterImageLoader.makeStudioPlaceholder(
            title: effectivePosterTitle,
            subtitle: effectivePosterYear,
            seed: group.id,
            aspectRatio: 2.0 / 3.0,
            includeText: false
        )
        posterImageView.image = placeholder

        let expectedId = group.id
        isLoadingArtwork = true
        imageToken = PosterImageLoader.shared.loadImage(
            urlString: group.poster,
            headers: headers,
            isPrivate: isPrivate,
            title: effectivePosterTitle,
            year: effectivePosterYear,
            maxPixelDimension: 480
        ) { [weak self] img in
            guard let self = self, self.currentGroupId == expectedId else { return }
            self.isLoadingArtwork = false
            if let img = img {
                self.hasLoadedRealArtwork = true
                self.needsArtworkReload = false
                self.posterImageView.image = img
            } else if !self.hasLoadedRealArtwork {
                self.needsArtworkReload = true
                self.posterImageView.image = PosterImageLoader.makeStudioPlaceholder(
                    title: effectivePosterTitle,
                    subtitle: effectivePosterYear,
                    seed: group.id,
                    aspectRatio: 2.0 / 3.0,
                    includeText: true
                )
            }
        }
    }

    func reloadArtworkIfNeeded(force: Bool = false) {
        guard needsArtworkReload,
              !hasLoadedRealArtwork,
              let cfg = lastConfig,
              currentGroupId == cfg.group.id
        else {
            return
        }
        let cleanedPosterTitle = CanonicalTitleCleaner.clean(cfg.group.displayTitle)
        let effectivePosterTitle = cleanedPosterTitle.isEmpty ? cfg.group.displayTitle : cleanedPosterTitle
        let effectivePosterYear = CanonicalTitleCleaner.extractYear(
            from: cfg.group.primarySource.video.title,
            fallbackYear: cfg.group.year
        ) ?? cfg.group.year
        if let cached = PosterImageLoader.shared.cachedImage(
            urlString: cfg.group.poster,
            headers: cfg.headers,
            isPrivate: cfg.isPrivate,
            title: effectivePosterTitle,
            year: effectivePosterYear
        ) {
            imageToken?.cancel()
            imageToken = nil
            isLoadingArtwork = false
            hasLoadedRealArtwork = true
            needsArtworkReload = false
            posterImageView.image = cached
            return
        }
        if !force && isLoadingArtwork {
            return
        }
        configure(group: cfg.group, expanded: cfg.expanded, headers: cfg.headers, isPrivate: cfg.isPrivate)
    }

    private func makeSourcePillButton(for ref: WorkSourceRef) -> UIButton {
        let isNetdisk = CspBridge.isNetdiskSite(ref.site)
            || ref.site.name.contains("盘")
            || ref.site.name.contains("夸克")
            || ref.site.name.lowercased().contains("4k")

        let btn = UIButton(type: .system)
        let label = ref.sourceLabel
        btn.setTitle(label, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        btn.titleLabel?.lineBreakMode = .byTruncatingTail
        btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        btn.layer.cornerCurve = .continuous

        if isNetdisk {
            btn.backgroundColor = MarcoColors.success.withAlphaComponent(0.15)
            btn.setTitleColor(MarcoColors.success, for: .normal)
            btn.setImage(MarcoSymbols.image("cloud.fill", pointSize: 10, weight: .semibold), for: .normal)
            btn.tintColor = MarcoColors.success
            btn.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
            btn.applyHairlineBorder(color: MarcoColors.success.withAlphaComponent(0.40))
        } else {
            btn.backgroundColor = MarcoColors.subtleFill
            btn.setTitleColor(MarcoColors.primaryText, for: .normal)
            btn.applyHairlineBorder()
        }

        btn.addAction(UIAction { [weak self] _ in
            MarcoHaptics.selection()
            self?.onSelectSource?(ref, self?.posterContainer)
        }, for: .touchUpInside)
        return btn
    }

    private func makeExpandTogglePill(title: String) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        btn.setTitleColor(MarcoColors.accentTint, for: .normal)
        btn.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.12)
        btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        btn.layer.cornerCurve = .continuous
        btn.addAction(UIAction { [weak self] _ in
            MarcoHaptics.light()
            self?.onToggleExpand?()
        }, for: .touchUpInside)
        return btn
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: cardView)))
    }
}

// MARK: - Searchable Sites Filter Sheet

private final class SearchFilterSheetViewController: UITableViewController {
    private let sites: [CmsSite]
    private var selectedKeys: Set<String>
    private let onApply: (Set<String>) -> Void

    init(sites: [CmsSite], selectedKeys: Set<String>, onApply: @escaping (Set<String>) -> Void) {
        self.sites = sites
        self.selectedKeys = selectedKeys
        self.onApply = onApply
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "搜索片源筛选"
        tableView.backgroundColor = MarcoColors.canvasBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: selectedKeys.count == sites.count ? "全不选" : "全选",
            style: .plain,
            target: self,
            action: #selector(toggleAllSites)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(applyAndClose)
        )
    }

    @objc private func toggleAllSites() {
        if selectedKeys.count == sites.count {
            selectedKeys.removeAll()
        } else {
            selectedKeys = Set(sites.map(\.key))
        }
        navigationItem.leftBarButtonItem?.title = selectedKeys.count == sites.count ? "全不选" : "全选"
        tableView.reloadData()
    }

    @objc private func applyAndClose() {
        let finalKeys = selectedKeys.isEmpty ? Set(sites.map(\.key)) : selectedKeys
        onApply(finalKeys)
        dismiss(animated: true)
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        selectedKeys.isEmpty ? "未勾选任何片源时将自动搜索全部可用片源。" : "已选 \(selectedKeys.count) / \(sites.count) 个片源"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { sites.count }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "site")
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: "site")
        let site = sites[indexPath.row]
        cell.textLabel?.text = site.name
        cell.detailTextLabel?.text = site.group
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.accessoryType = selectedKeys.contains(site.key) ? .checkmark : .none
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let key = sites[indexPath.row].key
        if selectedKeys.contains(key) { selectedKeys.remove(key) } else { selectedKeys.insert(key) }
        navigationItem.leftBarButtonItem?.title = selectedKeys.count == sites.count ? "全不选" : "全选"
        tableView.reloadData()
    }
}

// MARK: - Search View Controller

/// Streaming incremental cross-site search view controller featuring:
/// - `智能聚合` (deduplicated cross-site work cards with wrapping source pills) and `全部海报` (3-col/5-col grid) modes
/// - Trailing `AI 找片` glass pill powered by `store.aiService`
/// - Zero-state search history chips (with individual `×` delete & clear all) + `本源热播` poster grid
/// - True streaming concurrent search updating `WorkAggregationService.aggregateSearchResults(...)` incrementally
/// - Dynamic per-site hit filter strip (`全部 (N)`, `玩偶 (6)`, ...)
/// - Manual per-site verification banner launching `SourceVerificationViewController` without blocking other sites
/// - Clean `24pt` compact bottom inset with live keyboard avoidance (Dock hidden when pushed on iPhone)
public final class SearchViewController: UIViewController,
    UISearchBarDelegate,
    UICollectionViewDelegate,
    UICollectionViewDataSourcePrefetching
{
    private enum DisplayMode: Int {
        case aggregated = 0
        case allPosters = 1
    }

    private enum SearchSection: Int {
        case history
        case hotGrid
        case aggregated
        case allPosters
    }

    private struct PosterHitKey: Hashable {
        let siteKey: String
        let siteName: String
        let headers: [String: String]
        let isPrivate: Bool
        let video: CmsVideo
    }

    private enum SearchItem: Hashable {
        case historyBlock(revision: Int, count: Int)
        case hotVideo(siteKey: String, video: CmsVideo)
        case aggregatedGroup(group: AggregatedWorkGroup, expanded: Bool)
        case posterHit(PosterHitKey)
    }

    private struct VerificationNotice {
        let site: CmsSite
        let message: String
    }

    // MARK: - Dependencies & State

    private let store: AppStateStore
    private let initialQuery: String?

    private var displayMode: DisplayMode = .aggregated
    private var currentQuery: String = ""
    private var hasPerformedSearch = false
    private var isSearching = false
    private var totalSitesToSearch = 0
    private var completedSitesCount = 0
    private var keyboardBottomOverlap: CGFloat = 0

    private var rawHits: [(site: CmsSite, video: CmsVideo)] = []
    private var aggregatedGroups: [AggregatedWorkGroup] = []
    private var expandedGroupIds = Set<String>()
    private var activeSiteFilterKey: String? // nil == "全部"
    private var selectedSiteKeys = Set<String>()
    private var knownSearchableSiteKeys = Set<String>()
    private var pendingVerifications: [String: VerificationNotice] = [:]
    private var aiSuggestions: [AiSearchSuggestion] = []
    private var historyRevision: Int = 0
    private var searchEpoch: UInt64 = 0

    private var searchTask: Task<Void, Never>?
    private var retryTasks: [String: Task<Void, Never>] = [:]
    private var pendingHitFlushWorkItem: DispatchWorkItem?
    private var hasPendingSearchHitRefresh = false
    private var needsStateRefreshWhenVisible = false
    private var lastKnownPrivacyUnlocked = false

    private final class SafeAreaNeutralHostView: UIView {
        var neutralizesSafeAreaInsets: Bool = false {
            didSet {
                guard oldValue != neutralizesSafeAreaInsets else { return }
                setNeedsLayout()
                for sub in subviews {
                    sub.setNeedsLayout()
                }
            }
        }

        override var safeAreaInsets: UIEdgeInsets {
            neutralizesSafeAreaInsets ? .zero : super.safeAreaInsets
        }
    }

    // MARK: - UI Controls

    private let inlineHeaderView = MarcoInlinePageHeaderView(title: "搜索")
    private var duoBackGlassButton: UIView?
    private var duoFilterGlassButton: UIView?
    private let topControlsStack = UIStackView()
    private let searchBarHost = SafeAreaNeutralHostView()
    private let searchBar = UISearchBar()
    private let modeAndAiRow = UIStackView()
    private let modeSegment = UISegmentedControl(items: ["智能聚合", "全部海报"])
    private let aiGlassPill = MarcoGlassSurfaceView(style: .capsule, cornerRadius: 17, isInteractive: true)
    private let aiPillButton = UIButton(type: .system)

    private let aiSuggestionsScroll = UIScrollView()
    private let aiSuggestionsStack = UIStackView()

    private let progressBarView = UIView()
    private let progressSpinner = UIActivityIndicatorView(style: .medium)
    private let progressLabel = UILabel()

    private let siteFilterScroll = UIScrollView()
    private let siteFilterStack = UIStackView()

    private let verificationBanner = UIView()
    private let verificationStack = UIStackView()

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<SearchSection, SearchItem>!
    private let emptyStateView = UIStackView()
    private let emptyTitleLabel = UILabel()
    private let emptySubtitleLabel = UILabel()

    // Adaptive Duo vs standard layout constraints
    private var defaultTopControlsConstraints: [NSLayoutConstraint] = []
    private var defaultCollectionHorizontalConstraints: [NSLayoutConstraint] = []
    private var duoHeaderConstraints: [NSLayoutConstraint] = []
    private var duoBodyConstraints: [NSLayoutConstraint] = []
    private var duoBackCenterYConstraint: NSLayoutConstraint?
    private var duoBackLeadingConstraint: NSLayoutConstraint?
    private var duoHeaderCenterYConstraint: NSLayoutConstraint?
    private var duoHeaderHeightConstraint: NSLayoutConstraint?
    private var duoHeaderLeadingConstraint: NSLayoutConstraint?
    private var duoHeaderTrailingConstraint: NSLayoutConstraint?
    private var duoTopControlsTopConstraint: NSLayoutConstraint?
    private var duoTopControlsLeadingConstraint: NSLayoutConstraint?
    private var duoTopControlsTrailingConstraint: NSLayoutConstraint?
    private var duoCollectionLeadingConstraint: NSLayoutConstraint?
    private var duoCollectionTrailingConstraint: NSLayoutConstraint?
    private var isDuoLayoutActive: Bool?

    private var networkObserver: NSObjectProtocol?
    private var postureObserver: NSObjectProtocol?
    private var artworkResolveObserver: NSObjectProtocol?

    // MARK: - Locked Public API

    public init(store: AppStateStore = .shared, initialQuery: String? = nil) {
        self.store = store
        self.initialQuery = initialQuery
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        pendingHitFlushWorkItem?.cancel()
        searchTask?.cancel()
        for t in retryTasks.values { t.cancel() }
        if let observer = networkObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = postureObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        if let observer = artworkResolveObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
    }

    public func applySearchQuery(_ query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearSearchToZeroState()
            return
        }
        if isViewLoaded {
            searchBar.text = trimmed
            searchBar.setShowsCancelButton(false, animated: true)
            searchBar.resignFirstResponder()
            startStreamingSearch(query: trimmed, preserveAiSuggestions: false)
        } else {
            currentQuery = trimmed
        }
    }

    /// Backward-compatible alias for `RootNavigationCoordinator`.
    public func executeExternalQuery(_ query: String) {
        applySearchQuery(query)
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "搜索"
        view.backgroundColor = MarcoColors.canvasBackground

        syncSearchableSiteSelection(resetAll: true)
        setupNavigationItems()
        setupInlineDuoHeader()
        setupTopControls()
        setupCollectionView()
        setupEmptyStateOverlay()
        configureDataSource()
        applyAdaptiveLayout(for: traitCollection)
        updateBottomInsets()

        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleStateOrPrivacyChanged), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleStateOrPrivacyChanged), name: .marcoStateDidChange, object: nil)
        postureObserver = nc.addObserver(
            forName: .marcoDevicePostureDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded else { return }
                self.applyAdaptiveLayout(for: self.traitCollection)
                self.updateBottomInsets()
                self.collectionView?.collectionViewLayout.invalidateLayout()
            }
        }
        networkObserver = nc.addObserver(
            forName: .marcoNetworkEnvironmentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.reloadVisibleArtworkIfNeeded(force: true)
            }
        }
        artworkResolveObserver = nc.addObserver(
            forName: .marcoPosterArtworkDidResolve,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded, self.view.window != nil else { return }
                self.reloadVisibleArtworkIfNeeded()
            }
        }
        nc.addObserver(self, selector: #selector(handleKeyboardWillChangeFrame(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        nc.addObserver(self, selector: #selector(handleKeyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)

        lastKnownPrivacyUnlocked = store.isPrivacySpaceUnlocked
        needsStateRefreshWhenVisible = false

        let pendingQuery = !currentQuery.isEmpty ? currentQuery : (initialQuery ?? "")
        if !pendingQuery.isEmpty {
            applySearchQuery(pendingQuery)
        } else {
            applySnapshot()
        }
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyAdaptiveLayout(for: traitCollection)
        updateBottomInsets()
        if needsStateRefreshWhenVisible {
            needsStateRefreshWhenVisible = false
            lastKnownPrivacyUnlocked = store.isPrivacySpaceUnlocked
            syncSearchableSiteSelection(resetAll: false)
            historyRevision &+= 1
            if hasPerformedSearch {
                recomputeAggregatedGroups()
                rebuildSiteFilterStrip()
                updateProgressPill()
            }
            applySnapshot()
        }
        reloadVisibleArtworkIfNeeded()
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyAdaptiveLayout(for: traitCollection)
        updateBottomInsets()
    }

    public override func updateViewConstraints() {
        MarcoFormFactorPostureCoordinator.shared.touchReservedRegionsForUIKitTracking(on: view)
        super.updateViewConstraints()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyAdaptiveLayout(for: traitCollection)
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyAdaptiveLayout(for: traitCollection)
        updateBottomInsets()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            applyAdaptiveLayout(for: traitCollection)
            updateBottomInsets()
            collectionView?.collectionViewLayout.invalidateLayout()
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
            self.applyAdaptiveLayout(for: self.traitCollection, targetSize: size)
            self.updateBottomInsets(targetSize: size)
            self.collectionView?.collectionViewLayout.invalidateLayout()
        })
    }

    private func reloadVisibleArtworkIfNeeded(force: Bool = false) {
        guard isViewLoaded, let cv = collectionView else { return }
        for cell in cv.visibleCells {
            if let posterCell = cell as? PosterCardCell {
                posterCell.reloadArtworkIfNeeded()
            } else if let landscapeCell = cell as? LandscapeCardCell {
                landscapeCell.reloadArtworkIfNeeded()
            } else if let workCell = cell as? AggregatedWorkCardCell {
                workCell.reloadArtworkIfNeeded(force: force)
            }
        }
    }

    private func updateBottomInsets(targetSize: CGSize? = nil) {
        guard isViewLoaded, let collectionView = collectionView else { return }
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: targetSize)
        let isRegular = traitCollection.horizontalSizeClass == .regular
        let baseBottom: CGFloat = snapshot.usesBottomFloatingDock ? 96.0 : (isRegular ? 36 : 24)
        let extraSafeBottom: CGFloat = (isDuoLayoutActive == true) ? view.safeAreaInsets.bottom : 0.0
        let bottomInset = max(baseBottom + extraSafeBottom, keyboardBottomOverlap + extraSafeBottom + 12)
        if abs(collectionView.contentInset.bottom - bottomInset) > 0.5 {
            collectionView.contentInset.bottom = bottomInset
            collectionView.verticalScrollIndicatorInsets.bottom = bottomInset
        }
    }

    @objc private func handleKeyboardWillChangeFrame(_ notification: Notification) {
        guard let userInfo = notification.userInfo,
              let endFrameScreen = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
        else { return }
        let endFrame = view.convert(endFrameScreen, from: nil)
        let overlap = max(0, view.bounds.maxY - endFrame.minY - view.safeAreaInsets.bottom)
        keyboardBottomOverlap = overlap
        let duration = (userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval) ?? 0.25
        UIView.animate(withDuration: duration) {
            self.updateBottomInsets()
        }
    }

    @objc private func handleKeyboardWillHide(_ notification: Notification) {
        keyboardBottomOverlap = 0
        let duration = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? TimeInterval) ?? 0.25
        UIView.animate(withDuration: duration) {
            self.updateBottomInsets()
        }
    }

    // MARK: - UI Construction

    private func setupNavigationItems() {
        let filterItem = UIBarButtonItem(
            image: MarcoSymbols.image("line.horizontal.3.decrease.circle", pointSize: 17, weight: .medium),
            style: .plain,
            target: self,
            action: #selector(openFilterSheet(_:))
        )
        filterItem.accessibilityLabel = "筛选参与搜索的片源"
        navigationItem.rightBarButtonItem = filterItem
    }

    private func setupInlineDuoHeader() {
        let backGlassBtn = MarcoInlinePageHeaderView.makeGlassActionButton(
            symbol: "chevron.backward",
            title: nil,
            accessibilityLabel: "返回"
        ) { [weak self] in
            MarcoHaptics.selection()
            self?.navigationController?.popViewController(animated: true)
        }
        backGlassBtn.translatesAutoresizingMaskIntoConstraints = false
        backGlassBtn.isHidden = true
        view.addSubview(backGlassBtn)
        duoBackGlassButton = backGlassBtn

        let filterGlassBtn = MarcoInlinePageHeaderView.makeGlassActionButton(
            symbol: "line.horizontal.3.decrease.circle",
            title: nil,
            accessibilityLabel: "筛选参与搜索的片源"
        ) { [weak self] in
            guard let self = self else { return }
            MarcoHaptics.selection()
            self.presentFilterSheet(barButtonItem: nil, sourceView: self.duoFilterGlassButton)
        }
        duoFilterGlassButton = filterGlassBtn
        inlineHeaderView.setTrailingViews([filterGlassBtn])
        inlineHeaderView.translatesAutoresizingMaskIntoConstraints = false
        inlineHeaderView.isHidden = true
        view.addSubview(inlineHeaderView)

        let backCY = backGlassBtn.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        let backLead = backGlassBtn.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        let duoCY = inlineHeaderView.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        let duoH = inlineHeaderView.heightAnchor.constraint(equalToConstant: 44.0)
        duoH.priority = UILayoutPriority(999)
        let duoLead = inlineHeaderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        let duoTrail = inlineHeaderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -116.0)

        duoBackCenterYConstraint = backCY
        duoBackLeadingConstraint = backLead
        duoHeaderCenterYConstraint = duoCY
        duoHeaderHeightConstraint = duoH
        duoHeaderLeadingConstraint = duoLead
        duoHeaderTrailingConstraint = duoTrail
        duoHeaderConstraints = [backCY, backLead, duoCY, duoH, duoLead, duoTrail]
    }

    private func applyAdaptiveLayout(for traits: UITraitCollection, targetSize: CGSize? = nil) {
        guard isViewLoaded else { return }
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: targetSize)
        let isPadRegularNav = snapshot.usesTopGlassCapsuleNav
            || (!snapshot.isAnyDuoPosture && traits.horizontalSizeClass == .regular)
        let isDuoManaged = snapshot.isAnyDuoPosture && !isPadRegularNav
        let modeChanged = (isDuoLayoutActive != isDuoManaged)
        isDuoLayoutActive = isDuoManaged
        searchBarHost.neutralizesSafeAreaInsets = isDuoManaged
        if let cv = collectionView {
            let desiredInsetBehavior: UIScrollView.ContentInsetAdjustmentBehavior = isDuoManaged ? .never : .automatic
            if cv.contentInsetAdjustmentBehavior != desiredInsetBehavior {
                cv.contentInsetAdjustmentBehavior = desiredInsetBehavior
            }
        }

        if let nav = navigationController, nav.topViewController === self {
            if nav.isNavigationBarHidden != isDuoManaged {
                nav.setNavigationBarHidden(isDuoManaged, animated: false)
            }
        }

        var horizontalChanged = modeChanged

        if isDuoManaged {
            if modeChanged {
                NSLayoutConstraint.deactivate(defaultTopControlsConstraints)
                NSLayoutConstraint.deactivate(defaultCollectionHorizontalConstraints)
                NSLayoutConstraint.activate(duoHeaderConstraints)
                NSLayoutConstraint.activate(duoBodyConstraints)
            }
            inlineHeaderView.isHidden = false

            let header = snapshot.statusHeaderGeometry
            let row1CenterY = CGFloat(header.rowCenterY > 0.0 ? header.rowCenterY : Double(snapshot.topRowCenterY > 0 ? snapshot.topRowCenterY : 48.0))
            let belowStatusMinY = max(CGFloat(header.contentBelowStatusMinY), row1CenterY + 22.0)

            let headerLead = max(20.0, CGFloat(header.topRowLeadingAvoidance))
            let headerTrail = max(20.0, CGFloat(header.topRowTrailingAvoidance))
            let isPushed = (navigationController?.viewControllers.count ?? 0) > 1
            duoBackGlassButton?.isHidden = !isPushed
            let titleLead = isPushed ? (headerLead + 46.0) : headerLead

            // RootNavigationCoordinator unconditionally hides the vertical side dock on SearchViewController
            // (`dockOwner = .hidden`), so search controls, source strip, and result cards span symmetrically
            // with equal 16pt left/right margins across outer landscape, outer portrait, and inner landscape.
            let dockLeftClear: CGFloat = 0.0
            let dockRightClear: CGFloat = 0.0

            if let backCY = duoBackCenterYConstraint, abs(backCY.constant - row1CenterY) > 0.5 {
                backCY.constant = row1CenterY
            }
            if let backLead = duoBackLeadingConstraint, abs(backLead.constant - headerLead) > 0.5 {
                backLead.constant = headerLead
            }
            if let cy = duoHeaderCenterYConstraint, abs(cy.constant - row1CenterY) > 0.5 {
                cy.constant = row1CenterY
            }
            if let h = duoHeaderHeightConstraint, abs(h.constant - 44.0) > 0.5 {
                h.constant = 44.0
            }
            if let lead = duoHeaderLeadingConstraint, abs(lead.constant - titleLead) > 0.5 {
                lead.constant = titleLead
            }
            if let trail = duoHeaderTrailingConstraint, abs(trail.constant - (-headerTrail)) > 0.5 {
                trail.constant = -headerTrail
            }
            if let topC = duoTopControlsTopConstraint, abs(topC.constant - belowStatusMinY) > 0.5 {
                topC.constant = belowStatusMinY
            }
            if let leadC = duoTopControlsLeadingConstraint, abs(leadC.constant - dockLeftClear) > 0.5 {
                leadC.constant = dockLeftClear
                horizontalChanged = true
            }
            if let trailC = duoTopControlsTrailingConstraint, abs(trailC.constant - (-dockRightClear)) > 0.5 {
                trailC.constant = -dockRightClear
                horizontalChanged = true
            }
            if let cvLead = duoCollectionLeadingConstraint, abs(cvLead.constant - dockLeftClear) > 0.5 {
                cvLead.constant = dockLeftClear
                horizontalChanged = true
            }
            if let cvTrail = duoCollectionTrailingConstraint, abs(cvTrail.constant - (-dockRightClear)) > 0.5 {
                cvTrail.constant = -dockRightClear
                horizontalChanged = true
            }
        } else {
            inlineHeaderView.isHidden = true
            duoBackGlassButton?.isHidden = true
            if modeChanged {
                NSLayoutConstraint.deactivate(duoHeaderConstraints)
                NSLayoutConstraint.deactivate(duoBodyConstraints)
                NSLayoutConstraint.activate(defaultTopControlsConstraints)
                NSLayoutConstraint.activate(defaultCollectionHorizontalConstraints)
            }
        }

        if horizontalChanged {
            collectionView?.collectionViewLayout.invalidateLayout()
        }
    }

    private func setupTopControls() {
        topControlsStack.translatesAutoresizingMaskIntoConstraints = false
        topControlsStack.axis = .vertical
        topControlsStack.spacing = 8
        topControlsStack.alignment = .fill
        view.addSubview(topControlsStack)

        // 1. Search bar (leading-aligned at 16pt visual margin and width-bounded <= 480pt on wide screens)
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = "搜索片名、演员、导演..."
        searchBar.delegate = self
        searchBar.returnKeyType = .search
        searchBar.insetsLayoutMarginsFromSafeArea = false
        searchBarHost.translatesAutoresizingMaskIntoConstraints = false
        searchBarHost.backgroundColor = .clear
        searchBarHost.insetsLayoutMarginsFromSafeArea = false
        searchBarHost.addSubview(searchBar)
        let maxSearchWidth = searchBar.widthAnchor.constraint(lessThanOrEqualToConstant: 480)
        let fullSearchWidth = searchBar.trailingAnchor.constraint(equalTo: searchBarHost.trailingAnchor, constant: -8)
        fullSearchWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: searchBarHost.topAnchor),
            searchBar.bottomAnchor.constraint(equalTo: searchBarHost.bottomAnchor),
            searchBar.leadingAnchor.constraint(equalTo: searchBarHost.leadingAnchor, constant: 8),
            searchBar.trailingAnchor.constraint(lessThanOrEqualTo: searchBarHost.trailingAnchor, constant: -8),
            maxSearchWidth,
            fullSearchWidth,
        ])
        topControlsStack.addArrangedSubview(searchBarHost)

        // 2. Mode Segmented Control (`智能聚合 | 全部海报`) + Trailing `AI 找片` Glass Pill
        modeSegment.selectedSegmentIndex = 0
        modeSegment.addTarget(self, action: #selector(handleModeChanged), for: .valueChanged)

        aiGlassPill.translatesAutoresizingMaskIntoConstraints = false
        aiPillButton.translatesAutoresizingMaskIntoConstraints = false
        aiPillButton.setTitle("AI 找片", for: .normal)
        aiPillButton.setImage(MarcoSymbols.image("sparkles", pointSize: 12.5, weight: .semibold), for: .normal)
        aiPillButton.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .bold)
        aiPillButton.tintColor = MarcoColors.accentTint
        aiPillButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        aiPillButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 12)
        aiPillButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
        aiPillButton.setContentHuggingPriority(.required, for: .horizontal)
        aiPillButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        aiPillButton.addTarget(self, action: #selector(handleAiFindTapped), for: .touchUpInside)
        aiGlassPill.contentView.addSubview(aiPillButton)
        NSLayoutConstraint.activate([
            aiPillButton.topAnchor.constraint(equalTo: aiGlassPill.contentView.topAnchor),
            aiPillButton.bottomAnchor.constraint(equalTo: aiGlassPill.contentView.bottomAnchor),
            aiPillButton.leadingAnchor.constraint(equalTo: aiGlassPill.contentView.leadingAnchor),
            aiPillButton.trailingAnchor.constraint(equalTo: aiGlassPill.contentView.trailingAnchor),
            aiGlassPill.heightAnchor.constraint(equalToConstant: 34),
        ])

        modeAndAiRow.axis = .horizontal
        modeAndAiRow.spacing = 10
        modeAndAiRow.alignment = .center
        modeAndAiRow.addArrangedSubview(modeSegment)
        modeAndAiRow.addArrangedSubview(aiGlassPill)
        topControlsStack.addArrangedSubview(wrapHorizontal(modeAndAiRow, inset: 16))

        // 3. AI Suggestions Strip (hidden until AI returns recommendations)
        aiSuggestionsScroll.showsHorizontalScrollIndicator = false
        aiSuggestionsScroll.contentInsetAdjustmentBehavior = .never
        aiSuggestionsScroll.isHidden = true
        aiSuggestionsScroll.heightAnchor.constraint(equalToConstant: 34).isActive = true
        aiSuggestionsStack.translatesAutoresizingMaskIntoConstraints = false
        aiSuggestionsStack.axis = .horizontal
        aiSuggestionsStack.spacing = 8
        aiSuggestionsStack.alignment = .center
        aiSuggestionsScroll.addSubview(aiSuggestionsStack)
        NSLayoutConstraint.activate([
            aiSuggestionsStack.topAnchor.constraint(equalTo: aiSuggestionsScroll.topAnchor),
            aiSuggestionsStack.bottomAnchor.constraint(equalTo: aiSuggestionsScroll.bottomAnchor),
            aiSuggestionsStack.leadingAnchor.constraint(equalTo: aiSuggestionsScroll.leadingAnchor, constant: 16),
            aiSuggestionsStack.trailingAnchor.constraint(equalTo: aiSuggestionsScroll.trailingAnchor, constant: -16),
            aiSuggestionsStack.heightAnchor.constraint(equalTo: aiSuggestionsScroll.heightAnchor),
        ])
        topControlsStack.addArrangedSubview(aiSuggestionsScroll)

        // 4. Streaming Progress Pill
        progressBarView.isHidden = true
        let progressPill = UIView()
        progressPill.translatesAutoresizingMaskIntoConstraints = false
        progressPill.backgroundColor = MarcoColors.subtleFill
        progressPill.applyContinuousCorners(13)
        progressBarView.addSubview(progressPill)

        progressSpinner.translatesAutoresizingMaskIntoConstraints = false
        progressSpinner.hidesWhenStopped = true
        progressSpinner.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)

        progressLabel.translatesAutoresizingMaskIntoConstraints = false
        progressLabel.font = MarcoTypography.caption
        progressLabel.textColor = MarcoColors.secondaryText

        let progRow = UIStackView(arrangedSubviews: [progressSpinner, progressLabel])
        progRow.translatesAutoresizingMaskIntoConstraints = false
        progRow.axis = .horizontal
        progRow.spacing = 6
        progRow.alignment = .center
        progressPill.addSubview(progRow)

        NSLayoutConstraint.activate([
            progressPill.topAnchor.constraint(equalTo: progressBarView.topAnchor),
            progressPill.bottomAnchor.constraint(equalTo: progressBarView.bottomAnchor),
            progressPill.leadingAnchor.constraint(equalTo: progressBarView.leadingAnchor, constant: 16),
            progressPill.trailingAnchor.constraint(lessThanOrEqualTo: progressBarView.trailingAnchor, constant: -16),

            progRow.topAnchor.constraint(equalTo: progressPill.topAnchor, constant: 5),
            progRow.bottomAnchor.constraint(equalTo: progressPill.bottomAnchor, constant: -5),
            progRow.leadingAnchor.constraint(equalTo: progressPill.leadingAnchor, constant: 11),
            progRow.trailingAnchor.constraint(equalTo: progressPill.trailingAnchor, constant: -11),
        ])
        topControlsStack.addArrangedSubview(progressBarView)

        // 5. Dynamic Per-Site Hit Filter Strip (`全部 (N)`, `玩偶 (6)`, ...)
        siteFilterScroll.showsHorizontalScrollIndicator = false
        siteFilterScroll.contentInsetAdjustmentBehavior = .never
        siteFilterScroll.isHidden = true
        siteFilterScroll.heightAnchor.constraint(equalToConstant: 34).isActive = true
        siteFilterStack.translatesAutoresizingMaskIntoConstraints = false
        siteFilterStack.axis = .horizontal
        siteFilterStack.spacing = 8
        siteFilterStack.alignment = .center
        siteFilterScroll.addSubview(siteFilterStack)
        NSLayoutConstraint.activate([
            siteFilterStack.topAnchor.constraint(equalTo: siteFilterScroll.topAnchor),
            siteFilterStack.bottomAnchor.constraint(equalTo: siteFilterScroll.bottomAnchor),
            siteFilterStack.leadingAnchor.constraint(equalTo: siteFilterScroll.leadingAnchor, constant: 16),
            siteFilterStack.trailingAnchor.constraint(equalTo: siteFilterScroll.trailingAnchor, constant: -16),
            siteFilterStack.heightAnchor.constraint(equalTo: siteFilterScroll.heightAnchor),
        ])
        topControlsStack.addArrangedSubview(siteFilterScroll)

        // 6. Per-Site Manual Verification Banner
        verificationBanner.isHidden = true
        let verifyCard = UIView()
        verifyCard.translatesAutoresizingMaskIntoConstraints = false
        verifyCard.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.14)
        verifyCard.applyContinuousCorners(14)
        verifyCard.applyHairlineBorder(color: MarcoColors.ratingGold.withAlphaComponent(0.38))
        verificationBanner.addSubview(verifyCard)

        verificationStack.translatesAutoresizingMaskIntoConstraints = false
        verificationStack.axis = .vertical
        verificationStack.spacing = 8
        verifyCard.addSubview(verificationStack)

        NSLayoutConstraint.activate([
            verifyCard.topAnchor.constraint(equalTo: verificationBanner.topAnchor),
            verifyCard.bottomAnchor.constraint(equalTo: verificationBanner.bottomAnchor),
            verifyCard.leadingAnchor.constraint(equalTo: verificationBanner.leadingAnchor, constant: 16),
            verifyCard.trailingAnchor.constraint(equalTo: verificationBanner.trailingAnchor, constant: -16),

            verificationStack.topAnchor.constraint(equalTo: verifyCard.topAnchor, constant: 10),
            verificationStack.bottomAnchor.constraint(equalTo: verifyCard.bottomAnchor, constant: -10),
            verificationStack.leadingAnchor.constraint(equalTo: verifyCard.leadingAnchor, constant: 12),
            verificationStack.trailingAnchor.constraint(equalTo: verifyCard.trailingAnchor, constant: -12),
        ])
        topControlsStack.addArrangedSubview(verificationBanner)

        let guide = view.safeAreaLayoutGuide
        defaultTopControlsConstraints = [
            topControlsStack.topAnchor.constraint(equalTo: guide.topAnchor, constant: 4),
            topControlsStack.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            topControlsStack.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        ]
        duoTopControlsTopConstraint = topControlsStack.topAnchor.constraint(equalTo: view.topAnchor, constant: 76.0)
        duoTopControlsLeadingConstraint = topControlsStack.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        duoTopControlsTrailingConstraint = topControlsStack.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        NSLayoutConstraint.activate(defaultTopControlsConstraints)
    }

    private func wrapHorizontal(_ child: UIView, inset: CGFloat) -> UIView {
        let wrap = UIView()
        child.translatesAutoresizingMaskIntoConstraints = false
        wrap.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalTo: wrap.topAnchor),
            child.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
            child.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: inset),
            child.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -inset),
        ])
        return wrap
    }

    private func setupCollectionView() {
        let layout = UICollectionViewCompositionalLayout { [weak self] sectionIdx, env in
            guard let self = self,
                  let section = self.dataSource?.snapshot().sectionIdentifiers[safe: sectionIdx]
            else {
                return nil
            }
            let isRegular = env.traitCollection.horizontalSizeClass == .regular
            let isCompactLandscape = env.traitCollection.verticalSizeClass == .compact
            let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self)
            let margin: CGFloat = (self.isDuoLayoutActive == true) ? 16.0 : MarcoSpacing.horizontalMargin(for: env.traitCollection)
            let availW = max(env.container.effectiveContentSize.width - margin * 2, 280)

            switch section {
            case .history:
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(84))
                )
                let group = NSCollectionLayoutGroup.vertical(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(84)),
                    subitems: [item]
                )
                let sec = NSCollectionLayoutSection(group: group)
                sec.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: margin, bottom: 10, trailing: margin)
                return sec

            case .hotGrid, .allPosters:
                let cols = (isRegular || (isCompactLandscape && availW >= 520)) ? 5 : 3
                let spacing: CGFloat = isRegular ? 14 : 10
                let itemW = (availW - spacing * CGFloat(cols - 1)) / CGFloat(cols)
                let itemH = itemW * 1.5 + 68

                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(cols)), heightDimension: .absolute(itemH))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(itemH)),
                    subitem: item,
                    count: cols
                )
                group.interItemSpacing = .fixed(spacing)

                let sec = NSCollectionLayoutSection(group: group)
                sec.interGroupSpacing = 16
                sec.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: margin, bottom: 18, trailing: margin)
                if section == .hotGrid {
                    sec.boundarySupplementaryItems = [
                        NSCollectionLayoutBoundarySupplementaryItem(
                            layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(38)),
                            elementKind: ShelfHeaderReusableView.elementKind,
                            alignment: .top
                        ),
                    ]
                }
                return sec

            case .aggregated:
                let useTwoColumns = (isRegular && availW >= 700)
                    || ((snapshot.isDuoOuterLandscape || isCompactLandscape) && availW >= 520)
                let cols = useTwoColumns ? 2 : 1
                let item = NSCollectionLayoutItem(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(cols)), heightDimension: .estimated(206))
                )
                let group = NSCollectionLayoutGroup.horizontal(
                    layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .estimated(206)),
                    subitem: item,
                    count: cols
                )
                group.interItemSpacing = .fixed(12)

                let sec = NSCollectionLayoutSection(group: group)
                sec.interGroupSpacing = 12
                sec.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: margin, bottom: 18, trailing: margin)
                return sec
            }
        }

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: layout)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.delegate = self
        collectionView.prefetchDataSource = self
        collectionView.keyboardDismissMode = .onDrag
        collectionView.register(SearchHistoryChipsCell.self, forCellWithReuseIdentifier: SearchHistoryChipsCell.reuseIdentifier)
        collectionView.register(PosterCardCell.self, forCellWithReuseIdentifier: PosterCardCell.reuseIdentifier)
        collectionView.register(AggregatedWorkCardCell.self, forCellWithReuseIdentifier: AggregatedWorkCardCell.reuseIdentifier)
        collectionView.register(
            ShelfHeaderReusableView.self,
            forSupplementaryViewOfKind: ShelfHeaderReusableView.elementKind,
            withReuseIdentifier: ShelfHeaderReusableView.reuseIdentifier
        )
        view.addSubview(collectionView)

        let guide = view.safeAreaLayoutGuide
        defaultCollectionHorizontalConstraints = [
            collectionView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
        ]
        let cvDuoLead = collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let cvDuoTrail = collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        duoCollectionLeadingConstraint = cvDuoLead
        duoCollectionTrailingConstraint = cvDuoTrail
        duoBodyConstraints = [
            duoTopControlsTopConstraint,
            duoTopControlsLeadingConstraint,
            duoTopControlsTrailingConstraint,
            cvDuoLead,
            cvDuoTrail,
        ].compactMap { $0 }

        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: topControlsStack.bottomAnchor, constant: 6),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ] + defaultCollectionHorizontalConstraints)
    }

    private func setupEmptyStateOverlay() {
        emptyStateView.translatesAutoresizingMaskIntoConstraints = false
        emptyStateView.axis = .vertical
        emptyStateView.spacing = 8
        emptyStateView.alignment = .center
        emptyStateView.isHidden = true

        let icon = UIImageView(image: MarcoSymbols.image("magnifyingglass.circle.fill", pointSize: 44, weight: .regular, hierarchicalColor: MarcoColors.tertiaryText))
        icon.contentMode = .scaleAspectFit

        emptyTitleLabel.font = MarcoTypography.sectionHeader
        emptyTitleLabel.textColor = MarcoColors.primaryText
        emptyTitleLabel.textAlignment = .center

        emptySubtitleLabel.font = MarcoTypography.cardSubtitle
        emptySubtitleLabel.textColor = MarcoColors.secondaryText
        emptySubtitleLabel.textAlignment = .center
        emptySubtitleLabel.numberOfLines = 3

        emptyStateView.addArrangedSubview(icon)
        emptyStateView.addArrangedSubview(emptyTitleLabel)
        emptyStateView.addArrangedSubview(emptySubtitleLabel)
        view.addSubview(emptyStateView)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            emptyStateView.centerXAnchor.constraint(equalTo: collectionView.centerXAnchor),
            emptyStateView.centerYAnchor.constraint(equalTo: collectionView.centerYAnchor, constant: -40),
            emptyStateView.leadingAnchor.constraint(greaterThanOrEqualTo: guide.leadingAnchor, constant: 32),
            emptyStateView.trailingAnchor.constraint(lessThanOrEqualTo: guide.trailingAnchor, constant: -32),
        ])
    }

    private func configureDataSource() {
        dataSource = UICollectionViewDiffableDataSource<SearchSection, SearchItem>(
            collectionView: collectionView
        ) { [weak self] collectionView, indexPath, item in
            guard let self = self else { return nil }
            switch item {
            case .historyBlock:
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: SearchHistoryChipsCell.reuseIdentifier,
                    for: indexPath
                ) as! SearchHistoryChipsCell
                let isPriv = self.store.isPrivacySpaceUnlocked
                let stored = self.store.storage.searchHistory(isPrivateSpace: isPriv)
                let keywords: [String]
                let canClear: Bool
                #if DEBUG || targetEnvironment(simulator)
                if stored.isEmpty && self.store.isSimulatorDemoMode {
                    keywords = ["星际地平线", "4K HDR", "纪录片", "午夜港湾"]
                    canClear = false
                } else {
                    keywords = stored
                    canClear = !stored.isEmpty
                }
                #else
                keywords = stored
                canClear = !stored.isEmpty
                #endif
                cell.configure(keywords: keywords, canClear: canClear)
                cell.onSelectKeyword = { [weak self] kw in
                    self?.applySearchQuery(kw)
                }
                cell.onDeleteKeyword = { [weak self] kw in
                    guard let self = self else { return }
                    self.store.storage.removeSearchKeyword(kw, isPrivateSpace: self.store.isPrivacySpaceUnlocked)
                    self.historyRevision &+= 1
                    self.applySnapshot()
                }
                cell.onClearAll = { [weak self] in
                    guard let self = self else { return }
                    self.store.storage.clearSearchHistory(isPrivateSpace: self.store.isPrivacySpaceUnlocked)
                    self.historyRevision &+= 1
                    self.applySnapshot()
                }
                return cell

            case .hotVideo(let siteKey, let video):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: PosterCardCell.reuseIdentifier,
                    for: indexPath
                ) as! PosterCardCell
                let rating = video.doubanScore.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
                let resolvedSite = self.store.storage.resolveSite(matching: siteKey, in: self.store.visibleAvailableSites())
                    ?? self.resolvedHotSite()
                let headers = resolvedSite?.headers ?? self.store.headers(forSiteKey: siteKey)
                let isPrivate = resolvedSite?.isEffectivelyPrivate ?? self.store.config.isPrivateSiteKey(siteKey)
                let cleanedTitle = CanonicalTitleCleaner.clean(video.title)
                let displayTitle = cleanedTitle.isEmpty ? video.title : cleanedTitle
                let extractedYear = CanonicalTitleCleaner.extractYear(from: video.title, fallbackYear: video.year) ?? video.year
                let cleanRemarks = video.sanitizedRemarks
                cell.configure(with: PosterCardModel(
                    id: "hot|\(siteKey)|\(video.id)",
                    title: displayTitle,
                    subtitle: cleanRemarks.isEmpty ? extractedYear : cleanRemarks,
                    badge: cleanRemarks.isEmpty ? nil : cleanRemarks,
                    rating: rating,
                    posterURL: video.poster,
                    headers: headers,
                    isPrivate: isPrivate,
                    year: extractedYear
                ))
                return cell

            case .aggregatedGroup(let group, let expanded):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: AggregatedWorkCardCell.reuseIdentifier,
                    for: indexPath
                ) as! AggregatedWorkCardCell
                let primarySite = group.primarySource.site
                cell.configure(
                    group: group,
                    expanded: expanded,
                    headers: primarySite.headers,
                    isPrivate: primarySite.isEffectivelyPrivate
                )
                cell.onSelectSource = { [weak self] ref, sourceView in
                    self?.openDetail(for: group, preferredSource: ref, zoomView: sourceView)
                }
                cell.onToggleExpand = { [weak self] in
                    guard let self = self else { return }
                    if self.expandedGroupIds.contains(group.id) {
                        self.expandedGroupIds.remove(group.id)
                    } else {
                        self.expandedGroupIds.insert(group.id)
                    }
                    self.applySnapshot()
                }
                return cell

            case .posterHit(let hit):
                let cell = collectionView.dequeueReusableCell(
                    withReuseIdentifier: PosterCardCell.reuseIdentifier,
                    for: indexPath
                ) as! PosterCardCell
                let rating = hit.video.doubanScore.flatMap { $0 > 0 ? String(format: "%.1f", $0) : nil }
                let cleanedTitle = CanonicalTitleCleaner.clean(hit.video.title)
                let displayTitle = cleanedTitle.isEmpty ? hit.video.title : cleanedTitle
                let extractedYear = CanonicalTitleCleaner.extractYear(from: hit.video.title, fallbackYear: hit.video.year) ?? hit.video.year
                let cleanRemarks = hit.video.sanitizedRemarks
                cell.configure(with: PosterCardModel(
                    id: "hit|\(hit.siteKey)|\(hit.video.id)",
                    title: displayTitle,
                    subtitle: cleanRemarks.isEmpty ? extractedYear : cleanRemarks,
                    badge: hit.siteName.isEmpty ? (cleanRemarks.isEmpty ? nil : cleanRemarks) : hit.siteName,
                    rating: rating,
                    posterURL: hit.video.poster,
                    headers: hit.headers,
                    isPrivate: hit.isPrivate,
                    year: extractedYear
                ))
                return cell
            }
        }

        dataSource.supplementaryViewProvider = { [weak self] collectionView, kind, indexPath in
            guard kind == ShelfHeaderReusableView.elementKind,
                  let self = self,
                  let header = collectionView.dequeueReusableSupplementaryView(
                      ofKind: kind,
                      withReuseIdentifier: ShelfHeaderReusableView.reuseIdentifier,
                      for: indexPath
                  ) as? ShelfHeaderReusableView
            else { return nil }
            let siteName = self.resolvedHotSite()?.name ?? "当前片源"
            header.configure(title: "本源热播", subtitle: siteName, actionTitle: "", onAction: nil)
            return header
        }
    }

    // MARK: - UICollectionViewDataSourcePrefetching

    public func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            guard let item = dataSource.itemIdentifier(for: indexPath) else { continue }
            switch item {
            case .historyBlock:
                break
            case .hotVideo(let siteKey, let video):
                let site = store.storage.resolveSite(matching: siteKey, in: store.visibleAvailableSites())
                    ?? resolvedHotSite()
                let cleanedTitle = CanonicalTitleCleaner.clean(video.title)
                let lookupTitle = cleanedTitle.isEmpty ? video.title : cleanedTitle
                let lookupYear = CanonicalTitleCleaner.extractYear(from: video.title, fallbackYear: video.year) ?? video.year
                PosterImageLoader.shared.prefetch(
                    urlString: video.poster,
                    headers: site?.headers ?? store.headers(forSiteKey: siteKey),
                    isPrivate: site?.isEffectivelyPrivate ?? store.config.isPrivateSiteKey(siteKey),
                    title: lookupTitle,
                    year: lookupYear,
                    maxPixelDimension: 720
                )
            case .aggregatedGroup(let group, _):
                let primarySite = group.primarySource.site
                let cleanedTitle = CanonicalTitleCleaner.clean(group.displayTitle)
                let lookupTitle = cleanedTitle.isEmpty ? group.displayTitle : cleanedTitle
                let lookupYear = CanonicalTitleCleaner.extractYear(
                    from: group.primarySource.video.title,
                    fallbackYear: group.year
                ) ?? group.year
                PosterImageLoader.shared.prefetch(
                    urlString: group.poster,
                    headers: primarySite.headers,
                    isPrivate: primarySite.isEffectivelyPrivate,
                    title: lookupTitle,
                    year: lookupYear,
                    maxPixelDimension: 480
                )
            case .posterHit(let hit):
                let cleanedTitle = CanonicalTitleCleaner.clean(hit.video.title)
                let lookupTitle = cleanedTitle.isEmpty ? hit.video.title : cleanedTitle
                let lookupYear = CanonicalTitleCleaner.extractYear(from: hit.video.title, fallbackYear: hit.video.year) ?? hit.video.year
                PosterImageLoader.shared.prefetch(
                    urlString: hit.video.poster,
                    headers: hit.headers,
                    isPrivate: hit.isPrivate,
                    title: lookupTitle,
                    year: lookupYear,
                    maxPixelDimension: 720
                )
            }
        }
    }

    public func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
        for indexPath in indexPaths {
            guard let item = dataSource.itemIdentifier(for: indexPath) else { continue }
            switch item {
            case .historyBlock:
                break
            case .hotVideo(let siteKey, let video):
                let site = store.storage.resolveSite(matching: siteKey, in: store.visibleAvailableSites())
                    ?? resolvedHotSite()
                PosterImageLoader.shared.cancelPrefetch(
                    urlString: video.poster,
                    headers: site?.headers ?? store.headers(forSiteKey: siteKey),
                    isPrivate: site?.isEffectivelyPrivate ?? store.config.isPrivateSiteKey(siteKey)
                )
            case .aggregatedGroup(let group, _):
                let primarySite = group.primarySource.site
                PosterImageLoader.shared.cancelPrefetch(
                    urlString: group.poster,
                    headers: primarySite.headers,
                    isPrivate: primarySite.isEffectivelyPrivate
                )
            case .posterHit(let hit):
                PosterImageLoader.shared.cancelPrefetch(
                    urlString: hit.video.poster,
                    headers: hit.headers,
                    isPrivate: hit.isPrivate
                )
            }
        }
    }

    // MARK: - Searchable Sites & Streaming Incremental Execution

    private func eligibleSearchableSites() -> [CmsSite] {
        let filtered = store.visibleAvailableSites().filter { site in
            site.supported
                && site.searchable
                && !site.isBannerNoticeSite
                && !site.isPickerHiddenUtilitySite
                && !CuratedDiscoveryService.isCuratedSite(site)
        }
        let pinnedKeys = Set(store.storage.pickerSiteOrder())
        return SiteLatencyTracker.shared.sortBySpeed(filtered, pinnedKeys: pinnedKeys)
    }

    private func syncSearchableSiteSelection(resetAll: Bool) {
        let latestKeys = Set(eligibleSearchableSites().map(\.key))
        if resetAll || selectedSiteKeys.isEmpty {
            selectedSiteKeys = latestKeys
        } else {
            let newlyAdded = latestKeys.subtracting(knownSearchableSiteKeys)
            selectedSiteKeys = selectedSiteKeys.intersection(latestKeys).union(newlyAdded)
            if selectedSiteKeys.isEmpty {
                selectedSiteKeys = latestKeys
            }
        }
        knownSearchableSiteKeys = latestKeys
    }

    private func cancelPendingSearchRefresh() {
        pendingHitFlushWorkItem?.cancel()
        pendingHitFlushWorkItem = nil
        hasPendingSearchHitRefresh = false
    }

    private func flushPendingSearchRefresh() {
        pendingHitFlushWorkItem?.cancel()
        pendingHitFlushWorkItem = nil
        hasPendingSearchHitRefresh = false
        recomputeAggregatedGroups()
        rebuildSiteFilterStrip()
        updateProgressPill()
        applySnapshot()
    }

    private func scheduleDebouncedSearchRefresh(immediate: Bool) {
        if immediate {
            flushPendingSearchRefresh()
            return
        }
        hasPendingSearchHitRefresh = true
        guard pendingHitFlushWorkItem == nil else { return }
        let expectedEpoch = searchEpoch
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.searchEpoch == expectedEpoch else { return }
            self.pendingHitFlushWorkItem = nil
            guard self.hasPendingSearchHitRefresh else { return }
            self.hasPendingSearchHitRefresh = false
            self.recomputeAggregatedGroups()
            self.rebuildSiteFilterStrip()
            self.updateProgressPill()
            self.applySnapshot()
        }
        pendingHitFlushWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    private enum SiteSearchOutcome: Sendable {
        case success(site: CmsSite, videos: [CmsVideo])
        case verificationRequired(site: CmsSite, message: String)
        case failed(site: CmsSite)
    }

    nonisolated private static func withSiteSearchTimeout<T: Sendable>(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let clamped = max(0.2, seconds)
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask {
                try await operation()
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(clamped * 1_000_000_000))
                throw MarcoError.networkFailure("单源搜索超时")
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else {
                throw MarcoError.networkFailure("单源搜索超时")
            }
            return first
        }
    }

    nonisolated private static func runSiteSearchLane(
        sites: [CmsSite],
        keyword: String,
        maxConcurrency: Int,
        perSiteTimeoutSeconds: TimeInterval,
        cmsClient: CmsClient,
        storage: IOSStorageManager,
        onOutcome: @escaping @Sendable (SiteSearchOutcome) async -> Void
    ) async {
        guard !sites.isEmpty else { return }
        let workerLimit = max(1, min(maxConcurrency, sites.count))
        await withTaskGroup(of: SiteSearchOutcome.self) { group in
            var nextIdx = 0

            func enqueueOne() {
                guard nextIdx < sites.count, !Task.isCancelled else { return }
                let site = sites[nextIdx]
                nextIdx += 1
                group.addTask {
                    let startedAt = Date()
                    do {
                        let found = try await Self.withSiteSearchTimeout(seconds: perSiteTimeoutSeconds) {
                            try await cmsClient.search(site: site, keyword: keyword, page: 1, storage: storage)
                        }
                        return .success(site: site, videos: found)
                    } catch let verifyErr as SourceVerificationError {
                        return .verificationRequired(
                            site: site,
                            message: verifyErr.errorDescription ?? "需要人工验证"
                        )
                    } catch {
                        if !Task.isCancelled,
                           let marcoErr = error as? MarcoError,
                           marcoErr == .networkFailure("单源搜索超时")
                        {
                            let elapsedMs = max(0.0, Date().timeIntervalSince(startedAt) * 1000.0)
                            cmsClient.latencyTracker.record(siteKey: site.key, latencyMs: elapsedMs, succeeded: false)
                        }
                        return .failed(site: site)
                    }
                }
            }

            for _ in 0..<workerLimit {
                enqueueOne()
            }

            for await outcome in group {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                // Refill the worker pool before marshaling UI updates to the main thread.
                enqueueOne()
                await onOutcome(outcome)
            }
        }
    }

    private func clearSearchToZeroState() {
        cancelPendingSearchRefresh()
        searchTask?.cancel()
        for t in retryTasks.values { t.cancel() }
        retryTasks.removeAll()
        currentQuery = ""
        hasPerformedSearch = false
        isSearching = false
        rawHits.removeAll()
        aggregatedGroups.removeAll()
        expandedGroupIds.removeAll()
        activeSiteFilterKey = nil
        pendingVerifications.removeAll()
        progressBarView.isHidden = true
        progressSpinner.stopAnimating()
        siteFilterScroll.isHidden = true
        verificationBanner.isHidden = true
        applySnapshot()
    }

    private func startStreamingSearch(query: String, preserveAiSuggestions: Bool) {
        cancelPendingSearchRefresh()
        searchTask?.cancel()
        for t in retryTasks.values { t.cancel() }
        retryTasks.removeAll()

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            clearSearchToZeroState()
            return
        }

        currentQuery = trimmed
        hasPerformedSearch = true
        activeSiteFilterKey = nil
        expandedGroupIds.removeAll()
        rawHits.removeAll()
        aggregatedGroups.removeAll()
        pendingVerifications.removeAll()
        if !preserveAiSuggestions {
            aiSuggestions.removeAll()
            rebuildAiSuggestionsStrip()
        }

        if !store.isSimulatorDemoMode {
            store.storage.addSearchKeyword(trimmed, isPrivateSpace: store.isPrivacySpaceUnlocked)
            historyRevision &+= 1
        }

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            let lower = trimmed.lowercased()
            let matched = SimulatorDemoFixtures.videos.filter {
                $0.title.lowercased().contains(lower)
                    || $0.tag.lowercased().contains(lower)
                    || $0.remarks.lowercased().contains(lower)
                    || $0.actor.lowercased().contains(lower)
            }
            let pool = matched.isEmpty ? SimulatorDemoFixtures.videos : matched
            var demoHits: [(site: CmsSite, video: CmsVideo)] = []
            for v in pool {
                demoHits.append((SimulatorDemoFixtures.demoSite, v))
                demoHits.append((SimulatorDemoFixtures.demoSiteAlt, v))
            }
            rawHits = demoHits
            totalSitesToSearch = 2
            completedSitesCount = 2
            isSearching = false
            recomputeAggregatedGroups()
            updateProgressPill()
            rebuildSiteFilterStrip()
            rebuildVerificationBanner()
            applySnapshot()
            return
        }
        #endif

        let allEligible = eligibleSearchableSites()
        let activeKeySet = selectedSiteKeys.intersection(Set(allEligible.map(\.key)))
        let targetSites = allEligible.filter { activeKeySet.isEmpty || activeKeySet.contains($0.key) }

        guard !targetSites.isEmpty else {
            isSearching = false
            totalSitesToSearch = 0
            completedSitesCount = 0
            updateProgressPill()
            rebuildSiteFilterStrip()
            rebuildVerificationBanner()
            applySnapshot()
            return
        }

        searchEpoch &+= 1
        let expectedEpoch = searchEpoch
        totalSitesToSearch = targetSites.count
        completedSitesCount = 0
        isSearching = true
        updateProgressPill()
        rebuildSiteFilterStrip()
        rebuildVerificationBanner()
        applySnapshot()

        let cmsClient = store.cmsClient
        let storage = store.storage
        let fastLaneSites = targetSites.filter { CmsClient.isFastLaneSite($0) }
        let deepWaterSites = targetSites.filter { !CmsClient.isFastLaneSite($0) }
        let fastLaneConcurrency = 8
        let fastLaneTimeoutSeconds: TimeInterval = 2.2
        let deepWaterConcurrency = 4
        let deepWaterTimeoutSeconds: TimeInterval = 3.2

        let handleOutcome: @Sendable (SiteSearchOutcome) async -> Void = { [weak self] outcome in
            await MainActor.run { [weak self] in
                guard let self = self, self.searchEpoch == expectedEpoch else { return }
                self.completedSitesCount += 1
                switch outcome {
                case .success(let site, let videos):
                    if site.isEffectivelyPrivate != self.store.isPrivacySpaceUnlocked {
                        break
                    }
                    if !videos.isEmpty {
                        let wasEmpty = self.rawHits.isEmpty
                        for v in videos {
                            self.rawHits.append((site: site, video: v))
                        }
                        self.scheduleDebouncedSearchRefresh(immediate: wasEmpty)
                    }
                case .verificationRequired(let site, let message):
                    if site.isEffectivelyPrivate != self.store.isPrivacySpaceUnlocked {
                        break
                    }
                    self.pendingVerifications[site.key] = VerificationNotice(site: site, message: message)
                    self.rebuildVerificationBanner()
                case .failed:
                    break
                }
                self.updateProgressPill()
            }
        }

        searchTask = Task { [weak self] in
            await withTaskGroup(of: Void.self) { parentGroup in
                if !fastLaneSites.isEmpty {
                    parentGroup.addTask {
                        await Self.runSiteSearchLane(
                            sites: fastLaneSites,
                            keyword: trimmed,
                            maxConcurrency: fastLaneConcurrency,
                            perSiteTimeoutSeconds: fastLaneTimeoutSeconds,
                            cmsClient: cmsClient,
                            storage: storage,
                            onOutcome: handleOutcome
                        )
                    }
                }
                if !deepWaterSites.isEmpty {
                    parentGroup.addTask {
                        await Self.runSiteSearchLane(
                            sites: deepWaterSites,
                            keyword: trimmed,
                            maxConcurrency: deepWaterConcurrency,
                            perSiteTimeoutSeconds: deepWaterTimeoutSeconds,
                            cmsClient: cmsClient,
                            storage: storage,
                            onOutcome: handleOutcome
                        )
                    }
                }
                await parentGroup.waitForAll()
            }

            await MainActor.run { [weak self] in
                guard let self = self, self.searchEpoch == expectedEpoch else { return }
                self.isSearching = false
                let hadPending = self.hasPendingSearchHitRefresh || self.pendingHitFlushWorkItem != nil
                self.cancelPendingSearchRefresh()
                if hadPending {
                    self.recomputeAggregatedGroups()
                    self.rebuildSiteFilterStrip()
                }
                self.updateProgressPill()
                self.applySnapshot()
            }
        }
    }

    private func retrySingleVerifiedSite(_ site: CmsSite) {
        let query = currentQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        pendingVerifications.removeValue(forKey: site.key)
        rebuildVerificationBanner()

        let expectedEpoch = searchEpoch
        let cmsClient = store.cmsClient
        let storage = store.storage

        retryTasks[site.key]?.cancel()
        retryTasks[site.key] = Task { [weak self] in
            do {
                let found = try await cmsClient.search(site: site, keyword: query, page: 1, storage: storage)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self, self.searchEpoch == expectedEpoch else { return }
                    guard site.isEffectivelyPrivate == self.store.isPrivacySpaceUnlocked else { return }
                    self.rawHits.removeAll { $0.site.key == site.key }
                    for v in found {
                        self.rawHits.append((site: site, video: v))
                    }
                    self.recomputeAggregatedGroups()
                    self.rebuildSiteFilterStrip()
                    self.updateProgressPill()
                    self.applySnapshot()
                }
            } catch let verifyErr as SourceVerificationError {
                await MainActor.run { [weak self] in
                    guard let self = self, self.searchEpoch == expectedEpoch else { return }
                    guard site.isEffectivelyPrivate == self.store.isPrivacySpaceUnlocked else { return }
                    self.pendingVerifications[site.key] = VerificationNotice(
                        site: site,
                        message: verifyErr.errorDescription ?? "仍需验证"
                    )
                    self.rebuildVerificationBanner()
                }
            } catch {
                // Keep existing search results intact.
            }
        }
    }

    private func recomputeAggregatedGroups() {
        let filteredHits: [(site: CmsSite, video: CmsVideo)]
        if let filterKey = activeSiteFilterKey {
            filteredHits = rawHits.filter { $0.site.key == filterKey }
        } else {
            filteredHits = rawHits
        }
        let loggedIn = Set(store.storage.loggedInNetdiskDrives().map { $0.lowercased() })
        let driveOrder = store.storage.preferences().netdiskDriveOrder
        aggregatedGroups = WorkAggregationService.aggregateSearchResults(
            filteredHits,
            query: currentQuery,
            loggedInDrives: loggedIn,
            preferredDriveOrder: driveOrder
        )
    }

    // MARK: - Dynamic Bars (Progress, Site Filter Strip, Verification Banner, AI Strip)

    private func updateProgressPill() {
        guard hasPerformedSearch else {
            progressBarView.isHidden = true
            progressSpinner.stopAnimating()
            return
        }
        progressBarView.isHidden = false
        if isSearching {
            progressSpinner.startAnimating()
            progressLabel.text = "已搜索 \(completedSitesCount)/\(totalSitesToSearch) 个片源 · 找到 \(aggregatedGroups.count) 部"
        } else {
            progressSpinner.stopAnimating()
            progressLabel.text = "搜索完成 · 共 \(aggregatedGroups.count) 部作品（\(rawHits.count) 条片源）"
        }
    }

    private func rebuildSiteFilterStrip() {
        for sub in siteFilterStack.arrangedSubviews {
            siteFilterStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        guard hasPerformedSearch, !rawHits.isEmpty else {
            siteFilterScroll.isHidden = true
            return
        }
        siteFilterScroll.isHidden = false

        // Count hits per site keeping first-seen order
        var siteOrder: [String] = []
        var siteNames: [String: String] = [:]
        var siteCounts: [String: Int] = [:]
        for hit in rawHits {
            if siteCounts[hit.site.key] == nil {
                siteOrder.append(hit.site.key)
                siteNames[hit.site.key] = hit.site.name
            }
            siteCounts[hit.site.key, default: 0] += 1
        }

        let allBtn = makeFilterPill(title: "全部 (\(rawHits.count))", isSelected: activeSiteFilterKey == nil) { [weak self] in
            guard let self = self else { return }
            MarcoHaptics.selection()
            self.activeSiteFilterKey = nil
            self.flushPendingSearchRefresh()
        }
        siteFilterStack.addArrangedSubview(allBtn)

        for key in siteOrder {
            let name = siteNames[key] ?? key
            let cnt = siteCounts[key] ?? 0
            let isSelected = activeSiteFilterKey == key
            let chip = makeFilterPill(title: "\(name) (\(cnt))", isSelected: isSelected) { [weak self] in
                guard let self = self else { return }
                MarcoHaptics.selection()
                self.activeSiteFilterKey = (self.activeSiteFilterKey == key) ? nil : key
                self.flushPendingSearchRefresh()
            }
            siteFilterStack.addArrangedSubview(chip)
        }
    }

    private func makeFilterPill(title: String, isSelected: Bool, action: @escaping () -> Void) -> UIButton {
        let btn = UIButton(type: .system)
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: isSelected ? .bold : .medium)
        btn.setTitleColor(isSelected ? .white : MarcoColors.primaryText, for: .normal)
        btn.backgroundColor = isSelected ? MarcoColors.accentTint : MarcoColors.cardSurface
        btn.applyContinuousCorners(14)
        if !isSelected { btn.applyHairlineBorder() }
        btn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 11, bottom: 5, right: 11)
        btn.addAction(UIAction { _ in action() }, for: .touchUpInside)
        return btn
    }

    private func rebuildVerificationBanner() {
        for sub in verificationStack.arrangedSubviews {
            verificationStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        guard !pendingVerifications.isEmpty else {
            verificationBanner.isHidden = true
            return
        }
        verificationBanner.isHidden = false

        let sortedNotices = pendingVerifications.values.sorted { $0.site.name < $1.site.name }
        for notice in sortedNotices {
            let row = UIStackView()
            row.axis = .horizontal
            row.spacing = 8
            row.alignment = .center

            let lbl = UILabel()
            lbl.text = "「\(notice.site.name)」需要完成人工验证后继续检索"
            lbl.font = MarcoTypography.caption
            lbl.textColor = MarcoColors.primaryText
            lbl.numberOfLines = 2

            let verifyBtn = UIButton(type: .system)
            verifyBtn.setTitle("完成验证", for: .normal)
            verifyBtn.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .bold)
            verifyBtn.backgroundColor = MarcoColors.accentTint
            verifyBtn.setTitleColor(.white, for: .normal)
            verifyBtn.applyContinuousCorners(12)
            verifyBtn.contentEdgeInsets = UIEdgeInsets(top: 5, left: 11, bottom: 5, right: 11)
            verifyBtn.setContentHuggingPriority(.required, for: .horizontal)
            verifyBtn.setContentCompressionResistancePriority(.required, for: .horizontal)
            verifyBtn.addAction(UIAction { [weak self] _ in
                self?.openSourceVerification(for: notice.site)
            }, for: .touchUpInside)

            row.addArrangedSubview(lbl)
            row.addArrangedSubview(verifyBtn)
            verificationStack.addArrangedSubview(row)
        }
    }

    private func openSourceVerification(for site: CmsSite) {
        MarcoHaptics.selection()
        let cmsClient = store.cmsClient
        let storage = store.storage

        Task { [weak self] in
            let challenge: SourceVerificationChallenge
            if let fetched = try? await cmsClient.fetchSourceVerificationChallenge(site: site, storage: storage) {
                challenge = fetched
            } else {
                challenge = SourceVerificationChallenge(
                    id: UUID().uuidString,
                    mime: "image/png",
                    imageData: Data(),
                    hint: "请点击刷新加载验证码图片，或选择跳过此源。"
                )
            }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                SourceVerificationViewController.presentSheet(
                    from: self,
                    site: site,
                    challenge: challenge,
                    cmsClient: cmsClient,
                    storage: storage
                ) { [weak self] in
                    self?.retrySingleVerifiedSite(site)
                }
            }
        }
    }

    private func rebuildAiSuggestionsStrip() {
        for sub in aiSuggestionsStack.arrangedSubviews {
            aiSuggestionsStack.removeArrangedSubview(sub)
            sub.removeFromSuperview()
        }
        guard !aiSuggestions.isEmpty else {
            aiSuggestionsScroll.isHidden = true
            return
        }
        aiSuggestionsScroll.isHidden = false
        for sug in aiSuggestions {
            let label = sug.year.isEmpty ? "✦ \(sug.title)" : "✦ \(sug.title) (\(sug.year))"
            let chip = UIButton(type: .system)
            chip.setTitle(label, for: .normal)
            chip.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
            chip.setTitleColor(.white, for: .normal)
            chip.backgroundColor = MarcoColors.accentTint
            chip.applyContinuousCorners(14)
            chip.contentEdgeInsets = UIEdgeInsets(top: 5, left: 11, bottom: 5, right: 11)
            chip.addAction(UIAction { [weak self] _ in
                guard let self = self else { return }
                MarcoHaptics.selection()
                self.searchBar.text = sug.title
                self.startStreamingSearch(query: sug.title, preserveAiSuggestions: true)
            }, for: .touchUpInside)
            aiSuggestionsStack.addArrangedSubview(chip)
        }
    }

    // MARK: - Snapshot Builder

    private func resolvedHotSite() -> CmsSite? {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode { return SimulatorDemoFixtures.demoSite }
        #endif
        return store.activeSite ?? store.visibleAvailableSites().first
    }

    private func resolvedHotVideos() -> [CmsVideo] {
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode { return SimulatorDemoFixtures.videos }
        #endif
        return store.activeSiteHomeVideos
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<SearchSection, SearchItem>()

        if !hasPerformedSearch {
            let isPriv = store.isPrivacySpaceUnlocked
            let storedHistory = store.storage.searchHistory(isPrivateSpace: isPriv)
            let hasDemoHistory: Bool = {
                #if DEBUG || targetEnvironment(simulator)
                return store.isSimulatorDemoMode
                #else
                return false
                #endif
            }()
            if !storedHistory.isEmpty || hasDemoHistory {
                snapshot.appendSections([.history])
                snapshot.appendItems([.historyBlock(revision: historyRevision, count: storedHistory.count)], toSection: .history)
            }

            let hotVideos = resolvedHotVideos()
            if !hotVideos.isEmpty, let hotSite = resolvedHotSite() {
                snapshot.appendSections([.hotGrid])
                var seenIds = Set<String>()
                let items: [SearchItem] = hotVideos.compactMap { v in
                    guard seenIds.insert(v.id).inserted else { return nil }
                    return .hotVideo(siteKey: hotSite.key, video: v)
                }
                snapshot.appendItems(items, toSection: .hotGrid)
            }

            let isZeroEmpty = snapshot.numberOfItems == 0
            emptyStateView.isHidden = !isZeroEmpty
            if isZeroEmpty {
                emptyTitleLabel.text = "全站片源一键直达"
                emptySubtitleLabel.text = "输入片名、演员或导演，实时并发检索并智能聚合多条片源"
            }
            dataSource.apply(snapshot, animatingDifferences: false)
            return
        }

        switch displayMode {
        case .aggregated:
            if !aggregatedGroups.isEmpty {
                snapshot.appendSections([.aggregated])
                snapshot.appendItems(
                    aggregatedGroups.map { .aggregatedGroup(group: $0, expanded: expandedGroupIds.contains($0.id)) },
                    toSection: .aggregated
                )
            }
        case .allPosters:
            let filteredHits: [(site: CmsSite, video: CmsVideo)]
            if let key = activeSiteFilterKey {
                filteredHits = rawHits.filter { $0.site.key == key }
            } else {
                filteredHits = rawHits
            }
            if !filteredHits.isEmpty {
                snapshot.appendSections([.allPosters])
                var seen = Set<String>()
                let items: [SearchItem] = filteredHits.compactMap { hit in
                    let dedupeKey = "\(hit.site.key)|\(hit.video.id)"
                    guard seen.insert(dedupeKey).inserted else { return nil }
                    return .posterHit(PosterHitKey(
                        siteKey: hit.site.key,
                        siteName: hit.site.name,
                        headers: hit.site.headers,
                        isPrivate: hit.site.isEffectivelyPrivate,
                        video: hit.video
                    ))
                }
                snapshot.appendItems(items, toSection: .allPosters)
            }
        }

        let isEmptyResults = snapshot.numberOfItems == 0 && !isSearching
        emptyStateView.isHidden = !isEmptyResults
        if isEmptyResults {
            emptyTitleLabel.text = "未找到「\(currentQuery)」相关结果"
            emptySubtitleLabel.text = "可尝试精简关键词、检查片源筛选，或点右上角「AI 找片」语义推荐"
        }

        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Actions & Delegates

    @objc private func handleModeChanged() {
        MarcoHaptics.selection()
        displayMode = DisplayMode(rawValue: modeSegment.selectedSegmentIndex) ?? .aggregated
        applySnapshot()
    }

    @objc private func handleStateOrPrivacyChanged() {
        let isPrivacyUnlocked = store.isPrivacySpaceUnlocked
        let privacyToggled = (lastKnownPrivacyUnlocked != isPrivacyUnlocked)
        lastKnownPrivacyUnlocked = isPrivacyUnlocked

        let hadCrossSpaceHits = rawHits.contains { $0.site.isEffectivelyPrivate != isPrivacyUnlocked }
        let hadCrossSpacePending = pendingVerifications.values.contains { $0.site.isEffectivelyPrivate != isPrivacyUnlocked }
        if privacyToggled || hadCrossSpaceHits || hadCrossSpacePending {
            syncSearchableSiteSelection(resetAll: privacyToggled)
            historyRevision &+= 1
            for (siteKey, task) in retryTasks {
                let isPrivKey = store.config.isPrivateSiteKey(siteKey)
                if privacyToggled || (isPrivKey != isPrivacyUnlocked) {
                    task.cancel()
                    retryTasks.removeValue(forKey: siteKey)
                }
            }
            if hadCrossSpaceHits {
                rawHits.removeAll { $0.site.isEffectivelyPrivate != isPrivacyUnlocked }
            }
            if hadCrossSpacePending {
                pendingVerifications = pendingVerifications.filter { $0.value.site.isEffectivelyPrivate == isPrivacyUnlocked }
            }
            if privacyToggled && !aiSuggestions.isEmpty {
                aiSuggestions.removeAll()
                rebuildAiSuggestionsStrip()
            }
            if let activeKey = activeSiteFilterKey,
               !rawHits.contains(where: { $0.site.key == activeKey })
            {
                activeSiteFilterKey = nil
            }
            if hadCrossSpaceHits || hadCrossSpacePending {
                recomputeAggregatedGroups()
                updateProgressPill()
                rebuildSiteFilterStrip()
                rebuildVerificationBanner()
                applySnapshot()
            } else if !hasPerformedSearch {
                applySnapshot()
            }
            needsStateRefreshWhenVisible = false
            return
        }

        if viewIfLoaded?.window == nil {
            needsStateRefreshWhenVisible = true
            return
        }

        needsStateRefreshWhenVisible = false
        syncSearchableSiteSelection(resetAll: false)
        historyRevision &+= 1
        if !hasPerformedSearch {
            applySnapshot()
        }
    }

    @objc private func handleAiFindTapped() {
        MarcoHaptics.selection()
        if store.isPrivacySpaceUnlocked {
            showInfoAlert(title: "隐私空间安全熔断", message: "隐私空间已自动禁用外部 AI 网络请求，退出隐私空间后可使用 AI 找片。")
            return
        }
        let aiCfg = store.storage.aiConfig()
        guard store.isAiLabUnlocked else {
            showInfoAlert(title: "AI 观影实验室未解锁", message: "请前往「设置 → AI 观影实验室」输入口令解锁后再使用 AI 语义找片。")
            return
        }
        guard aiCfg.enabled && aiCfg.nlSearchEnabled else {
            showInfoAlert(title: "AI 语义找片未开启", message: "请前往「设置 → AI 观影实验室」开启 AI 观影能力与「AI 自然语言语义找片」开关。")
            return
        }

        let alert = UIAlertController(
            title: "AI 语义找片",
            message: "描述剧情、题材、年代或氛围，AI 将推荐候选片名并自动全站搜索。",
            preferredStyle: .alert
        )
        alert.addTextField { [weak self] tf in
            tf.placeholder = "例如：高分太空硬科幻电影，类似星际穿越"
            tf.text = self?.searchBar.text
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "开始推荐", style: .default) { [weak self] _ in
            guard let self = self,
                  let prompt = alert.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !prompt.isEmpty
            else { return }
            self.runAiSearchRecommendation(prompt: prompt)
        })
        present(alert, animated: true)
    }

    private func runAiSearchRecommendation(prompt: String) {
        progressBarView.isHidden = false
        progressSpinner.startAnimating()
        progressLabel.text = "AI 正在理解您的找片描述…"

        let aiService = store.aiService
        Task { [weak self] in
            do {
                let suggestions = try await aiService.suggestSearchQueries(
                    naturalLanguageQuery: prompt,
                    isPrivateSpace: false
                )
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.progressSpinner.stopAnimating()
                    self.aiSuggestions = suggestions
                    self.rebuildAiSuggestionsStrip()
                    if let first = suggestions.first {
                        self.searchBar.text = first.title
                        self.startStreamingSearch(query: first.title, preserveAiSuggestions: true)
                    } else {
                        self.progressLabel.text = "AI 未能生成候选片名，请尝试更具体的描述"
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.progressSpinner.stopAnimating()
                    self.progressLabel.text = "AI 找片失败：\(error.localizedDescription)"
                }
            }
        }
    }

    @objc private func openFilterSheet(_ sender: UIBarButtonItem) {
        presentFilterSheet(barButtonItem: sender, sourceView: nil)
    }

    private func presentFilterSheet(barButtonItem: UIBarButtonItem?, sourceView: UIView?) {
        syncSearchableSiteSelection(resetAll: false)
        let sites = eligibleSearchableSites()
        let prev = selectedSiteKeys
        let vc = SearchFilterSheetViewController(
            sites: sites,
            selectedKeys: selectedSiteKeys.isEmpty ? Set(sites.map(\.key)) : selectedSiteKeys
        ) { [weak self] next in
            guard let self = self else { return }
            self.selectedSiteKeys = next.isEmpty ? Set(sites.map(\.key)) : next
            if self.selectedSiteKeys != prev && !self.currentQuery.isEmpty {
                self.startStreamingSearch(query: self.currentQuery, preserveAiSuggestions: !self.aiSuggestions.isEmpty)
            }
        }
        let options = MarcoModalOptions(
            detents: [.medium, .large],
            preferredFormSheetSize: CGSize(width: 420, height: 520),
            sourceView: sourceView,
            barButtonItem: barButtonItem,
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: self, options: options)
    }

    private func showInfoAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "好的", style: .default))
        present(alert, animated: true)
    }

    // MARK: - UISearchBarDelegate

    public func searchBarTextDidBeginEditing(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(true, animated: true)
    }

    public func searchBarTextDidEndEditing(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(false, animated: true)
    }

    public func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(false, animated: true)
        searchBar.resignFirstResponder()
    }

    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.setShowsCancelButton(false, animated: true)
        searchBar.resignFirstResponder()
        guard let q = searchBar.text?.trimmingCharacters(in: .whitespacesAndNewlines), !q.isEmpty else {
            clearSearchToZeroState()
            return
        }
        startStreamingSearch(query: q, preserveAiSuggestions: false)
    }

    public func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        if searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && hasPerformedSearch {
            clearSearchToZeroState()
        }
    }

    // MARK: - Navigation to Detail (Zero Re-Search Handoff)

    private func openDetail(for group: AggregatedWorkGroup, preferredSource: WorkSourceRef, zoomView: UIView?) {
        let anchoredSources = group.anchoredToSiteKey(preferredSource.siteIdentityKey)?.sources ?? group.sources
        let detail = VideoDetailViewController(
            store: store,
            site: preferredSource.site,
            video: preferredSource.video,
            initialSources: anchoredSources
        )
        MarcoZoomTransitionHelper.push(
            detail,
            on: navigationController,
            from: { [weak zoomView] in zoomView }
        )
    }

    public func collectionView(_ collectionView: UICollectionView, didHighlightItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        let tmdbKey = store.storage.tmdbApiKey()
        let size = view.bounds.size
        let preferPortrait: Bool
        if size.width > 1 && size.height > 1 {
            preferPortrait = size.width <= size.height
        } else {
            let screen = UIScreen.main.bounds.size
            preferPortrait = screen.width <= screen.height
        }

        switch item {
        case .historyBlock:
            return
        case .hotVideo(let siteKey, let video):
            PosterImageLoader.shared.preheatHighlightCard(
                video: video,
                headers: store.headers(forSiteKey: siteKey),
                tmdbApiKey: tmdbKey,
                isPrivate: store.config.isPrivateSiteKey(siteKey),
                preferPortrait: preferPortrait
            )
        case .aggregatedGroup(let group, _):
            let primary = group.primarySource
            PosterImageLoader.shared.preheatHighlightCard(
                video: primary.video,
                headers: primary.site.headers,
                tmdbApiKey: tmdbKey,
                isPrivate: primary.site.isEffectivelyPrivate,
                preferPortrait: preferPortrait
            )
        case .posterHit(let hit):
            PosterImageLoader.shared.preheatHighlightCard(
                video: hit.video,
                headers: hit.headers,
                tmdbApiKey: tmdbKey,
                isPrivate: hit.isPrivate,
                preferPortrait: preferPortrait
            )
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .historyBlock:
            return

        case .hotVideo(let siteKey, let video):
            MarcoHaptics.selection()
            let site = store.storage.resolveSite(matching: siteKey, in: store.visibleAvailableSites())
                ?? resolvedHotSite()
                ?? AppStateStore.makeSyntheticPlaybackSite(key: siteKey, name: "当前片源")
            let ref = WorkSourceRef(site: site, video: video, identity: WorkAggregationService.extractIdentity(from: video))
            let detail = VideoDetailViewController(
                store: store,
                site: site,
                video: video,
                initialSources: [ref]
            )
            let cell = collectionView.cellForItem(at: indexPath) as? PosterCardCell
            MarcoZoomTransitionHelper.push(detail, on: navigationController, from: { [weak cell] in cell?.zoomSourceView })

        case .aggregatedGroup(let group, _):
            MarcoHaptics.selection()
            let cell = collectionView.cellForItem(at: indexPath) as? AggregatedWorkCardCell
            openDetail(for: group, preferredSource: group.primarySource, zoomView: cell?.zoomSourceView)

        case .posterHit(let hit):
            MarcoHaptics.selection()
            let site = store.storage.resolveSite(matching: hit.siteKey, in: store.visibleAvailableSites())
                ?? AppStateStore.makeSyntheticPlaybackSite(key: hit.siteKey, name: hit.siteName, isPrivate: hit.isPrivate)
            let matchingGroup = aggregatedGroups.first { grp in
                grp.sources.contains { $0.site.key == hit.siteKey && $0.video.id == hit.video.id }
            }
            let sources: [WorkSourceRef]
            if let grp = matchingGroup {
                sources = grp.anchoredToSiteKey("\(site.subscriptionId):\(site.key)")?.sources ?? grp.sources
            } else {
                sources = [WorkSourceRef(site: site, video: hit.video, identity: WorkAggregationService.extractIdentity(from: hit.video))]
            }
            let detail = VideoDetailViewController(
                store: store,
                site: site,
                video: hit.video,
                initialSources: sources
            )
            let cell = collectionView.cellForItem(at: indexPath) as? PosterCardCell
            MarcoZoomTransitionHelper.push(detail, on: navigationController, from: { [weak cell] in cell?.zoomSourceView })
        }
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
