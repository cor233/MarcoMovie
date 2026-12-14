// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Native Multi-Dimension Catalog Filter Sheet (1:1 Port of ios_filter_sheet.dart)

import MarcoIOSCore
import UIKit

// MARK: - Option Chip Cell

private final class CatalogFilterOptionCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "CatalogFilterOptionCell"

    private let pillView = UIView()
    private let titleLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .clear

        pillView.translatesAutoresizingMaskIntoConstraints = false
        pillView.applyContinuousCorners(12)
        contentView.addSubview(pillView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textAlignment = .center
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        pillView.addSubview(titleLabel)

        NSLayoutConstraint.activate([
            pillView.topAnchor.constraint(equalTo: contentView.topAnchor),
            pillView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pillView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pillView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            titleLabel.centerYAnchor.constraint(equalTo: pillView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: pillView.leadingAnchor, constant: 10),
            titleLabel.trailingAnchor.constraint(equalTo: pillView.trailingAnchor, constant: -10),
        ])

        addInteraction(UIPointerInteraction(delegate: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, selected: Bool) {
        titleLabel.text = title
        if selected {
            pillView.backgroundColor = MarcoColors.accentTint
            titleLabel.textColor = .white
            pillView.layer.borderWidth = 0
            accessibilityTraits = [.button, .selected]
        } else {
            pillView.backgroundColor = MarcoColors.subtleFill
            titleLabel.textColor = MarcoColors.primaryText
            pillView.applyHairlineBorder()
            accessibilityTraits = .button
        }
        isAccessibilityElement = true
        accessibilityLabel = title
    }

    override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.14) {
                self.pillView.alpha = self.isHighlighted ? 0.78 : 1.0
                self.pillView.transform = self.isHighlighted
                    ? CGAffineTransform(scaleX: 0.96, y: 0.96)
                    : .identity
            }
        }
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .highlight(UITargetedPreview(view: pillView)))
    }
}

// MARK: - Dimension Segment Tab View

private final class FilterDimensionTabButton: UIControl {
    private let bgView = UIView()
    private let rowStack = UIStackView()
    private let label = UILabel()
    private let dotView = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        bgView.translatesAutoresizingMaskIntoConstraints = false
        bgView.isUserInteractionEnabled = false
        bgView.applyContinuousCorners(9.5)
        addSubview(bgView)

        rowStack.translatesAutoresizingMaskIntoConstraints = false
        rowStack.axis = .horizontal
        rowStack.spacing = 4
        rowStack.alignment = .center
        rowStack.isUserInteractionEnabled = false
        bgView.addSubview(rowStack)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
        label.numberOfLines = 1
        label.lineBreakMode = .byTruncatingTail
        label.textAlignment = .center

        dotView.translatesAutoresizingMaskIntoConstraints = false
        dotView.backgroundColor = MarcoColors.accentTint
        dotView.layer.cornerRadius = 3
        dotView.clipsToBounds = true
        dotView.isHidden = true

        rowStack.addArrangedSubview(label)
        rowStack.addArrangedSubview(dotView)

        NSLayoutConstraint.activate([
            bgView.topAnchor.constraint(equalTo: topAnchor),
            bgView.leadingAnchor.constraint(equalTo: leadingAnchor),
            bgView.trailingAnchor.constraint(equalTo: trailingAnchor),
            bgView.bottomAnchor.constraint(equalTo: bottomAnchor),
            bgView.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),

            rowStack.centerXAnchor.constraint(equalTo: bgView.centerXAnchor),
            rowStack.centerYAnchor.constraint(equalTo: bgView.centerYAnchor),
            rowStack.leadingAnchor.constraint(greaterThanOrEqualTo: bgView.leadingAnchor, constant: 10),
            rowStack.trailingAnchor.constraint(lessThanOrEqualTo: bgView.trailingAnchor, constant: -10),

            dotView.widthAnchor.constraint(equalToConstant: 6),
            dotView.heightAnchor.constraint(equalToConstant: 6),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var lastShadowBounds: CGRect = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        updateShadowPathIfNeeded()
    }

    private func updateShadowPathIfNeeded() {
        guard bgView.layer.shadowOpacity > 0 else {
            if bgView.layer.shadowPath != nil {
                bgView.layer.shadowPath = nil
                lastShadowBounds = .zero
            }
            return
        }
        guard bgView.bounds.width > 0 && bgView.bounds.height > 0 && bgView.bounds != lastShadowBounds else {
            return
        }
        lastShadowBounds = bgView.bounds
        bgView.layer.shadowPath = UIBezierPath(roundedRect: bgView.bounds, cornerRadius: 9.5).cgPath
    }

    func configure(title: String, isActive: Bool, hasSelection: Bool) {
        label.text = title
        dotView.isHidden = !hasSelection
        let isDark = traitCollection.userInterfaceStyle == .dark
        if isActive {
            bgView.backgroundColor = isDark
                ? UIColor(red: 0.173, green: 0.173, blue: 0.196, alpha: 1.0)
                : .white
            bgView.layer.shadowColor = UIColor.black.cgColor
            bgView.layer.shadowOpacity = isDark ? 0.28 : 0.08
            bgView.layer.shadowOffset = CGSize(width: 0, height: 1.5)
            bgView.layer.shadowRadius = 6
            label.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
            label.textColor = MarcoColors.primaryText
        } else {
            bgView.backgroundColor = .clear
            bgView.layer.shadowOpacity = 0
            label.font = UIFont.systemFont(ofSize: 13.5, weight: .medium)
            label.textColor = MarcoColors.secondaryText
        }
        updateShadowPathIfNeeded()
        isAccessibilityElement = true
        accessibilityTraits = isActive ? [.button, .selected] : .button
        accessibilityLabel = hasSelection ? "\(title)，已筛选" : title
    }
}

// MARK: - Catalog Filter Sheet View Controller

/// Native multi-dimension catalog filter sheet porting `flutter/lib/ui/ios_filter_sheet.dart`:
/// - Category dimension (`类别`) + dynamic per-category `CmsFilterGroup` dimensions (`类型`/`地区`/`年份`/`字母`/`排序` etc.)
/// - Blue indicator dot on every dimension with an active selection
/// - Always-visible active filter summary banner
/// - Responsive 2–4 column equal-width option chip grid
/// - Bottom fixed `重置` & `应用筛选` bar
public final class CatalogFilterSheetViewController: UIViewController, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout {
    private enum FilterDimensionKind {
        case primaryCategory
        case secondaryCategory
        case dynamicFilter
    }

    private struct FilterDimension {
        let key: String
        let title: String
        let kind: FilterDimensionKind
        let options: [CmsFilterOption]
    }

    private static let categoryDimensionKey = "__marco_category__"
    private static let secondaryCategoryDimensionKey = "__marco_secondary_category__"

    private let sanitizedCategories: [CmsCategory]
    private let filtersByCategory: [String: [CmsFilterGroup]]
    private let onApply: (_ categoryId: String, _ filters: [String: String]) -> Void

    private var draftCategoryId: String
    private var draftFilters: [String: String]
    private var dimensions: [FilterDimension] = []
    private var activeDimensionIndex: Int = 0

    // Header
    private let headerView = UIView()
    private let titleLabel = UILabel()
    private let closeButton = UIButton(type: .system)

    // Dimension tabs
    private let dimensionTrackView = UIView()
    private let dimensionScrollView = UIScrollView()
    private let dimensionStack = UIStackView()
    private var dimensionButtons: [FilterDimensionTabButton] = []
    private var dimensionStackWidthConstraint: NSLayoutConstraint?

    // Active summary banner
    private let summaryContainer = UIView()
    private let summaryPrefixLabel = UILabel()
    private let summaryValueLabel = UILabel()
    private let topDivider = UIView()

    // Option grid
    private var collectionView: UICollectionView!

    // Bottom bar
    private let bottomDivider = UIView()
    private let bottomBar = UIView()
    private let resetButton = UIButton(type: .system)
    private let applyButton = UIButton(type: .system)

    public init(
        categories: [CmsCategory],
        selectedCategoryId: String,
        filtersByCategory: [String: [CmsFilterGroup]],
        selectedFilters: [String: String],
        onApply: @escaping (_ categoryId: String, _ filters: [String: String]) -> Void
    ) {
        self.sanitizedCategories = Self.sanitizeCategories(categories)
        self.filtersByCategory = filtersByCategory
        self.draftCategoryId = selectedCategoryId == "all" ? "" : selectedCategoryId
        self.draftFilters = selectedFilters.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        self.onApply = onApply
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Presents the catalog filter sheet adaptively on iPhone (detent sheet) and iPad (formSheet).
    public static func presentSheet(
        from presenter: UIViewController,
        categories: [CmsCategory],
        selectedCategoryId: String,
        filtersByCategory: [String: [CmsFilterGroup]],
        selectedFilters: [String: String],
        onApply: @escaping (_ categoryId: String, _ filters: [String: String]) -> Void
    ) {
        let vc = CatalogFilterSheetViewController(
            categories: categories,
            selectedCategoryId: selectedCategoryId,
            filtersByCategory: filtersByCategory,
            selectedFilters: selectedFilters,
            onApply: onApply
        )
        MarcoModalPresenter.present(
            vc,
            from: presenter,
            options: MarcoModalOptions(
                detents: [.fraction(0.78), .large],
                preferredFormSheetSize: CGSize(width: 560, height: 600),
                prefersGrabberVisible: true,
                preferredCornerRadius: MarcoRadii.sheet,
                wrapInNavigationController: false
            )
        )
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = MarcoColors.dynamic(
            light: UIColor(red: 0.965, green: 0.965, blue: 0.980, alpha: 1.0),
            dark: UIColor(red: 0.086, green: 0.086, blue: 0.102, alpha: 1.0)
        )
        setupHierarchy()
        rebuildDimensions(resetActiveIndexIfNeeded: true)
        refreshAllVisuals()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        collectionView.collectionViewLayout.invalidateLayout()
        updateDimensionLayoutWidth()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle
            || previousTraitCollection?.preferredContentSizeCategory != traitCollection.preferredContentSizeCategory
        {
            refreshAllVisuals()
            collectionView?.reloadData()
        }
    }

    // MARK: - Hierarchy

    private func setupHierarchy() {
        // Header: title + close × button
        headerView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(headerView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "片库筛选"
        titleLabel.font = UIFont.systemFont(ofSize: 18, weight: .bold)
        titleLabel.textColor = MarcoColors.primaryText
        headerView.addSubview(titleLabel)

        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.setImage(MarcoSymbols.image("xmark", pointSize: 13.5, weight: .bold), for: .normal)
        closeButton.tintColor = MarcoColors.secondaryText
        closeButton.backgroundColor = MarcoColors.subtleFill
        closeButton.applyContinuousCorners(16)
        closeButton.accessibilityLabel = "关闭"
        closeButton.addTarget(self, action: #selector(handleClose), for: .touchUpInside)
        headerView.addSubview(closeButton)

        // Dimension switcher track
        dimensionTrackView.translatesAutoresizingMaskIntoConstraints = false
        dimensionTrackView.backgroundColor = MarcoColors.subtleFill
        dimensionTrackView.applyContinuousCorners(12)
        view.addSubview(dimensionTrackView)

        dimensionScrollView.translatesAutoresizingMaskIntoConstraints = false
        dimensionScrollView.showsHorizontalScrollIndicator = false
        dimensionScrollView.alwaysBounceHorizontal = false
        dimensionTrackView.addSubview(dimensionScrollView)

        dimensionStack.translatesAutoresizingMaskIntoConstraints = false
        dimensionStack.axis = .horizontal
        dimensionStack.spacing = 4
        dimensionStack.distribution = .fillEqually
        dimensionScrollView.addSubview(dimensionStack)

        // Summary banner
        summaryContainer.translatesAutoresizingMaskIntoConstraints = false
        summaryContainer.applyContinuousCorners(10)
        view.addSubview(summaryContainer)

        summaryPrefixLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryPrefixLabel.text = "已选："
        summaryPrefixLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        summaryPrefixLabel.textColor = MarcoColors.secondaryText
        summaryPrefixLabel.setContentHuggingPriority(.required, for: .horizontal)
        summaryPrefixLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        summaryContainer.addSubview(summaryPrefixLabel)

        summaryValueLabel.translatesAutoresizingMaskIntoConstraints = false
        summaryValueLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        summaryValueLabel.numberOfLines = 2
        summaryValueLabel.lineBreakMode = .byTruncatingTail
        summaryContainer.addSubview(summaryValueLabel)

        topDivider.translatesAutoresizingMaskIntoConstraints = false
        topDivider.backgroundColor = MarcoColors.separator
        view.addSubview(topDivider)

        // Option grid collection view
        let flow = UICollectionViewFlowLayout()
        flow.minimumInteritemSpacing = 10
        flow.minimumLineSpacing = 10
        flow.sectionInset = UIEdgeInsets(top: 14, left: 16, bottom: 16, right: 16)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.alwaysBounceVertical = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(CatalogFilterOptionCell.self, forCellWithReuseIdentifier: CatalogFilterOptionCell.reuseIdentifier)
        view.addSubview(collectionView)

        // Bottom bar: 重置 (flex 4) + 应用筛选 (flex 6)
        bottomDivider.translatesAutoresizingMaskIntoConstraints = false
        bottomDivider.backgroundColor = MarcoColors.separator
        view.addSubview(bottomDivider)

        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.backgroundColor = .clear
        view.addSubview(bottomBar)

        resetButton.translatesAutoresizingMaskIntoConstraints = false
        resetButton.setTitle("重置", for: .normal)
        resetButton.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .semibold)
        resetButton.applyContinuousCorners(14)
        resetButton.addTarget(self, action: #selector(handleReset), for: .touchUpInside)
        bottomBar.addSubview(resetButton)

        applyButton.translatesAutoresizingMaskIntoConstraints = false
        applyButton.setTitle("应用筛选", for: .normal)
        applyButton.titleLabel?.font = UIFont.systemFont(ofSize: 15, weight: .bold)
        applyButton.backgroundColor = MarcoColors.accentTint
        applyButton.setTitleColor(.white, for: .normal)
        applyButton.applyContinuousCorners(14)
        applyButton.addTarget(self, action: #selector(handleApply), for: .touchUpInside)
        bottomBar.addSubview(applyButton)

        let stackWidth = dimensionStack.widthAnchor.constraint(greaterThanOrEqualTo: dimensionScrollView.frameLayoutGuide.widthAnchor)
        dimensionStackWidthConstraint = stackWidth

        NSLayoutConstraint.activate([
            headerView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            headerView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 18),
            headerView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            headerView.heightAnchor.constraint(equalToConstant: 44),

            titleLabel.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            titleLabel.leadingAnchor.constraint(equalTo: headerView.leadingAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -12),

            closeButton.centerYAnchor.constraint(equalTo: headerView.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: headerView.trailingAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 32),
            closeButton.heightAnchor.constraint(equalToConstant: 32),

            dimensionTrackView.topAnchor.constraint(equalTo: headerView.bottomAnchor, constant: 6),
            dimensionTrackView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            dimensionTrackView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            dimensionTrackView.heightAnchor.constraint(equalToConstant: 46),

            dimensionScrollView.topAnchor.constraint(equalTo: dimensionTrackView.topAnchor, constant: 3),
            dimensionScrollView.leadingAnchor.constraint(equalTo: dimensionTrackView.leadingAnchor, constant: 3),
            dimensionScrollView.trailingAnchor.constraint(equalTo: dimensionTrackView.trailingAnchor, constant: -3),
            dimensionScrollView.bottomAnchor.constraint(equalTo: dimensionTrackView.bottomAnchor, constant: -3),

            dimensionStack.topAnchor.constraint(equalTo: dimensionScrollView.contentLayoutGuide.topAnchor),
            dimensionStack.leadingAnchor.constraint(equalTo: dimensionScrollView.contentLayoutGuide.leadingAnchor),
            dimensionStack.trailingAnchor.constraint(equalTo: dimensionScrollView.contentLayoutGuide.trailingAnchor),
            dimensionStack.bottomAnchor.constraint(equalTo: dimensionScrollView.contentLayoutGuide.bottomAnchor),
            dimensionStack.heightAnchor.constraint(equalTo: dimensionScrollView.frameLayoutGuide.heightAnchor),
            stackWidth,

            summaryContainer.topAnchor.constraint(equalTo: dimensionTrackView.bottomAnchor, constant: 10),
            summaryContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            summaryContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),

            summaryPrefixLabel.topAnchor.constraint(equalTo: summaryContainer.topAnchor, constant: 8),
            summaryPrefixLabel.leadingAnchor.constraint(equalTo: summaryContainer.leadingAnchor, constant: 12),

            summaryValueLabel.topAnchor.constraint(equalTo: summaryContainer.topAnchor, constant: 8),
            summaryValueLabel.bottomAnchor.constraint(equalTo: summaryContainer.bottomAnchor, constant: -8),
            summaryValueLabel.leadingAnchor.constraint(equalTo: summaryPrefixLabel.trailingAnchor, constant: 2),
            summaryValueLabel.trailingAnchor.constraint(equalTo: summaryContainer.trailingAnchor, constant: -12),

            topDivider.topAnchor.constraint(equalTo: summaryContainer.bottomAnchor, constant: 10),
            topDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 0.5),

            collectionView.topAnchor.constraint(equalTo: topDivider.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor),

            bottomDivider.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomDivider.heightAnchor.constraint(equalToConstant: 0.5),
            bottomDivider.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),

            bottomBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            bottomBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            bottomBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -12),
            bottomBar.heightAnchor.constraint(equalToConstant: 58),

            resetButton.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            resetButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            resetButton.heightAnchor.constraint(equalToConstant: 46),
            resetButton.widthAnchor.constraint(equalTo: bottomBar.widthAnchor, multiplier: 0.36),

            applyButton.leadingAnchor.constraint(equalTo: resetButton.trailingAnchor, constant: 12),
            applyButton.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            applyButton.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
            applyButton.heightAnchor.constraint(equalToConstant: 46),
        ])
    }

    // MARK: - Dimensions & Data

    private var activeDraftTopLevelCategoryId: String {
        CatalogCategoryHierarchy.activeTopLevelCategoryId(for: draftCategoryId, in: sanitizedCategories)
    }

    private func rebuildDimensions(resetActiveIndexIfNeeded: Bool) {
        let previousActiveKey: String? = (activeDimensionIndex >= 0 && activeDimensionIndex < dimensions.count)
            ? dimensions[activeDimensionIndex].key
            : nil
        var next: [FilterDimension] = []

        // 1. Primary top-level category dimension ("类别")
        let topLevelCats = CatalogCategoryHierarchy.topLevelCategories(from: sanitizedCategories)
        var catOptions: [CmsFilterOption] = [CmsFilterOption(name: "全部", value: "")]
        for cat in topLevelCats where cat.id != "all" {
            catOptions.append(CmsFilterOption(name: cat.name, value: cat.id))
        }
        next.append(FilterDimension(
            key: Self.categoryDimensionKey,
            title: "类别",
            kind: .primaryCategory,
            options: catOptions
        ))

        // 1.5. Secondary category dimension ("二级分类") when the chosen top-level category has children
        let activeTopId = activeDraftTopLevelCategoryId
        if !activeTopId.isEmpty {
            let childCats = CatalogCategoryHierarchy.childCategories(of: activeTopId, in: sanitizedCategories)
            if !childCats.isEmpty {
                var subOptions: [CmsFilterOption] = [CmsFilterOption(name: "全部", value: activeTopId)]
                for child in childCats where child.id != "all" {
                    subOptions.append(CmsFilterOption(name: child.name, value: child.id))
                }
                next.append(FilterDimension(
                    key: Self.secondaryCategoryDimensionKey,
                    title: "二级分类",
                    kind: .secondaryCategory,
                    options: subOptions
                ))
            }
        }

        // 2. Dynamic site filter groups for selected category (ID, name, parent inheritance, or global fallback)
        let dynamicGroups = CatalogCategoryHierarchy.resolveFilterGroups(
            forCategoryId: draftCategoryId,
            categories: sanitizedCategories,
            filtersByCategory: filtersByCategory,
            allowFirstCategoryFallback: draftCategoryId.isEmpty
        )

        var validFilterKeys = Set<String>()
        for group in dynamicGroups {
            let cleanName = Self.cleanLabel(group.name)
            guard !group.key.isEmpty, !cleanName.isEmpty else { continue }
            var opts: [CmsFilterOption] = []
            var seenVals = Set<String>()
            var hasAllOption = false
            for rawOpt in group.options {
                let optName = Self.cleanLabel(rawOpt.name)
                let optVal = rawOpt.value.trimmingCharacters(in: .whitespacesAndNewlines)
                if optName.isEmpty { continue }
                if optVal.isEmpty || optName == "全部" {
                    if !hasAllOption {
                        hasAllOption = true
                        opts.insert(CmsFilterOption(name: "全部", value: ""), at: 0)
                    }
                    continue
                }
                if seenVals.insert(optVal).inserted {
                    opts.append(CmsFilterOption(name: optName, value: optVal))
                }
            }
            if !hasAllOption {
                opts.insert(CmsFilterOption(name: "全部", value: ""), at: 0)
            }
            guard opts.count > 1 else { continue }
            validFilterKeys.insert(group.key)
            next.append(FilterDimension(
                key: group.key,
                title: cleanName,
                kind: .dynamicFilter,
                options: opts
            ))
        }

        // Prune draft filter keys that no longer apply to the selected category
        draftFilters = draftFilters.filter { validFilterKeys.contains($0.key) && !$0.value.isEmpty }
        dimensions = next

        if resetActiveIndexIfNeeded {
            activeDimensionIndex = 0
        } else if let prevKey = previousActiveKey,
                  let matchedIndex = next.firstIndex(where: { $0.key == prevKey })
        {
            activeDimensionIndex = matchedIndex
        } else if activeDimensionIndex >= dimensions.count {
            activeDimensionIndex = 0
        }

        rebuildDimensionTabButtons()
        updateDimensionLayoutWidth()
    }

    private func rebuildDimensionTabButtons() {
        for btn in dimensionButtons {
            dimensionStack.removeArrangedSubview(btn)
            btn.removeFromSuperview()
        }
        dimensionButtons.removeAll()

        dimensionStack.distribution = dimensions.count <= 4 ? .fillEqually : .fillProportionally

        for (index, dim) in dimensions.enumerated() {
            let btn = FilterDimensionTabButton()
            btn.tag = index
            btn.addTarget(self, action: #selector(handleDimensionTabTapped(_:)), for: .touchUpInside)
            dimensionStack.addArrangedSubview(btn)
            dimensionButtons.append(btn)
        }
    }

    private func updateDimensionLayoutWidth() {
        if dimensions.count <= 4 {
            dimensionStackWidthConstraint?.isActive = true
        } else {
            dimensionStackWidthConstraint?.isActive = false
        }
    }

    private var hasDraftSelection: Bool {
        !draftCategoryId.isEmpty || !draftFilters.isEmpty
    }

    private func isDimensionSelected(_ dim: FilterDimension) -> Bool {
        switch dim.kind {
        case .primaryCategory:
            return !activeDraftTopLevelCategoryId.isEmpty
        case .secondaryCategory:
            let topId = activeDraftTopLevelCategoryId
            return !draftCategoryId.isEmpty && !topId.isEmpty && draftCategoryId != topId
        case .dynamicFilter:
            return !(draftFilters[dim.key] ?? "").isEmpty
        }
    }

    private func formattedSummaryText() -> String {
        var parts: [String] = []
        let topId = activeDraftTopLevelCategoryId
        if !topId.isEmpty {
            let topName = sanitizedCategories.first(where: { $0.id == topId })?.name ?? topId
            parts.append(topName)
            if !draftCategoryId.isEmpty && draftCategoryId != topId {
                let childName = sanitizedCategories.first(where: { $0.id == draftCategoryId })?.name ?? draftCategoryId
                parts.append(childName)
            }
        }
        for dim in dimensions where dim.kind == .dynamicFilter {
            if let val = draftFilters[dim.key], !val.isEmpty {
                let label = dim.options.first(where: { $0.value == val })?.name ?? val
                parts.append(label)
            }
        }
        return parts.isEmpty ? "全部" : parts.joined(separator: " · ")
    }

    private func refreshAllVisuals() {
        for (idx, dim) in dimensions.enumerated() where idx < dimensionButtons.count {
            dimensionButtons[idx].configure(
                title: dim.title,
                isActive: idx == activeDimensionIndex,
                hasSelection: isDimensionSelected(dim)
            )
        }

        let isDark = traitCollection.userInterfaceStyle == .dark
        let hasSel = hasDraftSelection
        summaryValueLabel.text = formattedSummaryText()
        summaryValueLabel.textColor = hasSel ? MarcoColors.accentTint : MarcoColors.secondaryText
        summaryContainer.backgroundColor = hasSel
            ? MarcoColors.accentTint.withAlphaComponent(isDark ? 0.18 : 0.10)
            : MarcoColors.subtleFill

        resetButton.isEnabled = hasSel
        resetButton.backgroundColor = isDark
            ? UIColor.white.withAlphaComponent(hasSel ? 0.12 : 0.05)
            : UIColor.black.withAlphaComponent(hasSel ? 0.07 : 0.03)
        resetButton.setTitleColor(hasSel ? MarcoColors.primaryText : MarcoColors.tertiaryText, for: .normal)
    }

    // MARK: - Actions

    @objc private func handleDimensionTabTapped(_ sender: FilterDimensionTabButton) {
        guard sender.tag != activeDimensionIndex, sender.tag < dimensions.count else { return }
        MarcoHaptics.selection()
        activeDimensionIndex = sender.tag
        refreshAllVisuals()
        collectionView.reloadData()
        collectionView.setContentOffset(.zero, animated: false)
    }

    @objc private func handleReset() {
        guard hasDraftSelection else { return }
        MarcoHaptics.light()
        draftCategoryId = ""
        draftFilters.removeAll()
        rebuildDimensions(resetActiveIndexIfNeeded: true)
        refreshAllVisuals()
        collectionView.reloadData()
    }

    @objc private func handleApply() {
        MarcoHaptics.medium()
        let finalCat = draftCategoryId
        let finalFilters = draftFilters
        dismiss(animated: true) { [onApply] in
            onApply(finalCat, finalFilters)
        }
    }

    @objc private func handleClose() {
        MarcoHaptics.light()
        dismiss(animated: true)
    }

    // MARK: - UICollectionViewDataSource & FlowLayout

    private var activeDimension: FilterDimension? {
        guard activeDimensionIndex >= 0 && activeDimensionIndex < dimensions.count else { return nil }
        return dimensions[activeDimensionIndex]
    }

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        activeDimension?.options.count ?? 0
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CatalogFilterOptionCell.reuseIdentifier,
            for: indexPath
        ) as! CatalogFilterOptionCell
        guard let dim = activeDimension, indexPath.item < dim.options.count else { return cell }
        let option = dim.options[indexPath.item]
        let isSelected: Bool
        switch dim.kind {
        case .primaryCategory:
            isSelected = (activeDraftTopLevelCategoryId == option.value)
        case .secondaryCategory:
            isSelected = (draftCategoryId == option.value)
        case .dynamicFilter:
            isSelected = ((draftFilters[dim.key] ?? "") == option.value)
        }
        cell.configure(title: option.name, selected: isSelected)
        return cell
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let dim = activeDimension, indexPath.item < dim.options.count else { return }
        let option = dim.options[indexPath.item]
        MarcoHaptics.selection()
        switch dim.kind {
        case .primaryCategory:
            if activeDraftTopLevelCategoryId != option.value {
                draftCategoryId = option.value
                rebuildDimensions(resetActiveIndexIfNeeded: false)
            } else if draftCategoryId != option.value {
                draftCategoryId = option.value
                rebuildDimensions(resetActiveIndexIfNeeded: false)
            }
        case .secondaryCategory:
            draftCategoryId = option.value
            rebuildDimensions(resetActiveIndexIfNeeded: false)
        case .dynamicFilter:
            if option.value.isEmpty {
                draftFilters.removeValue(forKey: dim.key)
            } else {
                draftFilters[dim.key] = option.value
            }
        }
        refreshAllVisuals()
        collectionView.reloadData()
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        layout collectionViewLayout: UICollectionViewLayout,
        sizeForItemAt indexPath: IndexPath
    ) -> CGSize {
        let insetX: CGFloat = 32
        let spacing: CGFloat = 10
        let availableWidth = max(collectionView.bounds.width - insetX, 200)
        let scaledBody = UIFontMetrics(forTextStyle: .body).scaledValue(for: 14.0)
        let textScale = max(1.0, scaledBody / 14.0)
        let cols = Self.computeColumnCount(availableWidth: availableWidth, textScale: textScale)
        let width = floor((availableWidth - spacing * CGFloat(cols - 1)) / CGFloat(cols))
        let height = max(42, ceil(42 * min(textScale, 1.35)))
        return CGSize(width: max(width, 64), height: height)
    }

    // MARK: - Sanitization & Responsive Grid Helpers (1:1 with ios_filter_sheet.dart)

    private static let invisibleCharsRegex = try! NSRegularExpression(
        pattern: #"[\u0000-\u001F\u007F\u00AD\u200B-\u200F\u202A-\u202E\u2060\uFEFF]"#
    )
    private static let whitespaceCollapseRegex = try! NSRegularExpression(pattern: #"\s+"#)
    private static let meaningfulCharRegex = try! NSRegularExpression(
        pattern: #"[A-Za-z0-9\u4E00-\u9FFF\u3400-\u4DBF\u3040-\u30FF\uAC00-\uD7AF]"#
    )
    private static let bareOrdinalRegex = try! NSRegularExpression(
        pattern: #"^[\s()（）\[\]【】·\-_/]*([①-⑳⑴-⒇⒈-⒛❶-❿➀-➉➊-➓⓫-⓴])[\s()（）\[\]【】·\-_/]*$"#
    )
    private static let bracketedIndexRegex = try! NSRegularExpression(
        pattern: #"^[(（\[【]\s*([1-9]|1[0-9]|20)\s*[)）\]】]$"#
    )
    private static let trailingOrdinalRegex = try! NSRegularExpression(
        pattern: #"[\s·\-_/]*[①-⑳⑴-⒇⒈-⒛❶-❿➀-➉➊-➓⓫-⓴]+$"#
    )

    public static func cleanLabel(_ raw: String) -> String {
        let range = NSRange(raw.startIndex..., in: raw)
        var s = invisibleCharsRegex.stringByReplacingMatches(in: raw, range: range, withTemplate: "")
        s = s.replacingOccurrences(of: "\u{3000}", with: " ")
        let wsRange = NSRange(s.startIndex..., in: s)
        s = whitespaceCollapseRegex.stringByReplacingMatches(in: s, range: wsRange, withTemplate: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func sanitizeCategories(_ rawCategories: [CmsCategory]) -> [CmsCategory] {
        var out: [CmsCategory] = []
        var seenIds = Set<String>()
        var currentBase = ""

        for c in rawCategories {
            let id = c.id.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleaned = cleanLabel(c.name)
            if id.isEmpty || cleaned.isEmpty {
                currentBase = ""
                continue
            }
            let nsCleaned = cleaned as NSString
            let fullRange = NSRange(location: 0, length: nsCleaned.length)

            if let match = bareOrdinalRegex.firstMatch(in: cleaned, range: fullRange) {
                guard !currentBase.isEmpty else { continue }
                let suffix = nsCleaned.substring(with: match.range(at: 1))
                if seenIds.insert(id).inserted {
                    out.append(CmsCategory(id: id, name: "\(currentBase)\(suffix)", parentId: c.parentId))
                }
                continue
            }

            if let match = bracketedIndexRegex.firstMatch(in: cleaned, range: fullRange) {
                guard !currentBase.isEmpty else { continue }
                let num = nsCleaned.substring(with: match.range(at: 1))
                if seenIds.insert(id).inserted {
                    out.append(CmsCategory(id: id, name: "\(currentBase)(\(num))", parentId: c.parentId))
                }
                continue
            }

            guard meaningfulCharRegex.firstMatch(in: cleaned, range: fullRange) != nil else {
                currentBase = ""
                continue
            }

            let base = trailingOrdinalRegex.stringByReplacingMatches(in: cleaned, range: fullRange, withTemplate: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let baseRange = NSRange(location: 0, length: (base as NSString).length)
            currentBase = meaningfulCharRegex.firstMatch(in: base, range: baseRange) != nil ? base : cleaned

            if seenIds.insert(id).inserted {
                out.append(CmsCategory(id: id, name: cleaned, parentId: c.parentId))
            }
        }
        return out
    }

    public static func computeColumnCount(availableWidth: CGFloat, textScale: CGFloat) -> Int {
        let safeScale = max(1.0, textScale)
        let effectiveWidth = availableWidth / safeScale
        if availableWidth < 250 || effectiveWidth < 205 { return 1 }
        if availableWidth < 340 || effectiveWidth < 275 { return 2 }
        if effectiveWidth < 460 { return 3 }
        return 4
    }
}
