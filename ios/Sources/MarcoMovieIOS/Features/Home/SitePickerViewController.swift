// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Searchable Grouped Site Picker with Star-Pinning & 9 Capability Badges

import MarcoIOSCore
import UIKit

// MARK: - Capability Badge Descriptor

private struct SiteCapabilityBadge {
    let title: String
    let color: UIColor

    /// Resolves one of the 9 canonical runtime capability badges (`原生`, `网盘`, `JS`, `Python`, `规则`, `CatPaw`, `网关`, `媒体库`, `受限`).
    static func resolve(for site: CmsSite) -> SiteCapabilityBadge {
        if !site.supported {
            return SiteCapabilityBadge(
                title: "受限",
                color: MarcoColors.destructive
            )
        }
        if site.isExternalMediaLibrary {
            return SiteCapabilityBadge(
                title: "媒体库",
                color: UIColor(red: 0.369, green: 0.361, blue: 0.902, alpha: 1.0)
            )
        }
        if site.isCatPaw {
            return SiteCapabilityBadge(
                title: "CatPaw",
                color: UIColor(red: 0.196, green: 0.678, blue: 0.902, alpha: 1.0)
            )
        }
        if site.isPythonSource {
            return SiteCapabilityBadge(
                title: "Python",
                color: UIColor(red: 0.000, green: 0.620, blue: 0.569, alpha: 1.0)
            )
        }
        if site.isCspRuleEngine {
            return SiteCapabilityBadge(
                title: "规则",
                color: UIColor(red: 0.686, green: 0.322, blue: 0.871, alpha: 1.0)
            )
        }
        if site.isWoggNetdiskSource || site.isNetdiskSite {
            return SiteCapabilityBadge(
                title: "网盘",
                color: UIColor(red: 0.188, green: 0.820, blue: 0.345, alpha: 1.0)
            )
        }
        if site.hasQuickJsAdapter {
            return SiteCapabilityBadge(
                title: "JS",
                color: UIColor(red: 1.000, green: 0.624, blue: 0.039, alpha: 1.0)
            )
        }
        if SpiderPluginRegistry.shared.canGatewayHandle(site) {
            return SiteCapabilityBadge(
                title: "网关",
                color: UIColor(red: 0.353, green: 0.784, blue: 0.980, alpha: 1.0)
            )
        }
        return SiteCapabilityBadge(
            title: "原生",
            color: MarcoColors.accentTint
        )
    }
}

// MARK: - Site Picker Row Cell (Enabled Sites)

private final class SitePickerRowCell: UITableViewCell {
    static let reuseIdentifier = "SitePickerRowCell"

    private let leadingSelectButton = UIButton(type: .system)
    private let textStack = UIStackView()
    private let nameRow = UIStackView()
    private let nameLabel = UILabel()
    private let privateLockView = UIImageView()
    private let activeTagContainer = UIView()
    private let activeTagLabel = UILabel()
    private let badgeContainer = UIView()
    private let badgeLabel = UILabel()
    private let healthBadgeContainer = UIView()
    private let healthBadgeLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let pinButton = UIButton(type: .system)
    private let enableSwitch = UISwitch()

    private var textTrailingNormalConstraint: NSLayoutConstraint!
    private var textTrailingMultiSelectConstraint: NSLayoutConstraint!

    var onTapLeadingSelect: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onToggleEnabled: ((Bool) -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onTapLeadingSelect = nil
        onTogglePin = nil
        onToggleEnabled = nil
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        selectionStyle = .default

        leadingSelectButton.translatesAutoresizingMaskIntoConstraints = false
        leadingSelectButton.contentHorizontalAlignment = .center
        leadingSelectButton.contentVerticalAlignment = .center
        leadingSelectButton.imageView?.contentMode = .scaleAspectFit
        leadingSelectButton.accessibilityIdentifier = "marco.sitepicker.row_leading_select_button"
        leadingSelectButton.accessibilityLabel = "选择此片源"
        leadingSelectButton.addTarget(self, action: #selector(handleLeadingSelectTapped), for: .touchUpInside)
        contentView.addSubview(leadingSelectButton)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.alignment = .leading
        contentView.addSubview(textStack)

        nameRow.axis = .horizontal
        nameRow.spacing = 6
        nameRow.alignment = .center

        nameLabel.font = MarcoTypography.cardTitle
        nameLabel.textColor = MarcoColors.primaryText
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        privateLockView.image = MarcoSymbols.image("lock.fill", pointSize: 11, weight: .semibold, hierarchicalColor: MarcoColors.ratingGold)
        privateLockView.contentMode = .scaleAspectFit
        privateLockView.isHidden = true

        activeTagContainer.translatesAutoresizingMaskIntoConstraints = false
        activeTagContainer.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.18)
        activeTagContainer.applyContinuousCorners(6)
        activeTagContainer.setContentHuggingPriority(.required, for: .horizontal)
        activeTagContainer.setContentCompressionResistancePriority(.required, for: .horizontal)
        activeTagContainer.isHidden = true
        activeTagContainer.accessibilityIdentifier = "marco.sitepicker.active_tag"

        activeTagLabel.translatesAutoresizingMaskIntoConstraints = false
        activeTagLabel.text = "当前"
        activeTagLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        activeTagLabel.textColor = MarcoColors.accentTint
        activeTagLabel.numberOfLines = 1
        activeTagContainer.addSubview(activeTagLabel)

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.applyContinuousCorners(6)
        badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        badgeLabel.numberOfLines = 1
        badgeContainer.addSubview(badgeLabel)

        healthBadgeContainer.translatesAutoresizingMaskIntoConstraints = false
        healthBadgeContainer.applyContinuousCorners(6)
        healthBadgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        healthBadgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)
        healthBadgeContainer.isHidden = true
        healthBadgeContainer.accessibilityIdentifier = "marco.sitepicker.health_badge"

        healthBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        healthBadgeLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .bold)
        healthBadgeLabel.numberOfLines = 1
        healthBadgeContainer.addSubview(healthBadgeLabel)

        nameRow.addArrangedSubview(nameLabel)
        nameRow.addArrangedSubview(privateLockView)
        nameRow.addArrangedSubview(activeTagContainer)
        nameRow.addArrangedSubview(badgeContainer)
        nameRow.addArrangedSubview(healthBadgeContainer)

        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(nameRow)
        textStack.addArrangedSubview(subtitleLabel)

        pinButton.translatesAutoresizingMaskIntoConstraints = false
        pinButton.addTarget(self, action: #selector(handlePinTapped), for: .touchUpInside)
        pinButton.accessibilityLabel = "置顶"
        pinButton.accessibilityIdentifier = "marco.sitepicker.pin_button"
        contentView.addSubview(pinButton)

        enableSwitch.translatesAutoresizingMaskIntoConstraints = false
        enableSwitch.onTintColor = MarcoColors.accentTint
        enableSwitch.transform = CGAffineTransform(scaleX: 0.76, y: 0.76)
        enableSwitch.accessibilityLabel = "启停片源"
        enableSwitch.accessibilityIdentifier = "marco.sitepicker.enable_switch"
        enableSwitch.addTarget(self, action: #selector(handleSwitchChanged), for: .valueChanged)
        contentView.addSubview(enableSwitch)

        textTrailingNormalConstraint = textStack.trailingAnchor.constraint(lessThanOrEqualTo: pinButton.leadingAnchor, constant: -6)
        textTrailingMultiSelectConstraint = textStack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -14)

        let minRowHeight = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        minRowHeight.priority = .defaultHigh

        NSLayoutConstraint.activate([
            minRowHeight,

            leadingSelectButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            leadingSelectButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            leadingSelectButton.widthAnchor.constraint(equalToConstant: 44),
            leadingSelectButton.heightAnchor.constraint(equalToConstant: 44),

            textStack.leadingAnchor.constraint(equalTo: leadingSelectButton.trailingAnchor, constant: 2),
            textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            textTrailingNormalConstraint,

            activeTagLabel.topAnchor.constraint(equalTo: activeTagContainer.topAnchor, constant: 2.5),
            activeTagLabel.bottomAnchor.constraint(equalTo: activeTagContainer.bottomAnchor, constant: -2.5),
            activeTagLabel.leadingAnchor.constraint(equalTo: activeTagContainer.leadingAnchor, constant: 6),
            activeTagLabel.trailingAnchor.constraint(equalTo: activeTagContainer.trailingAnchor, constant: -6),

            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2.5),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2.5),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -6),

            healthBadgeLabel.topAnchor.constraint(equalTo: healthBadgeContainer.topAnchor, constant: 2.5),
            healthBadgeLabel.bottomAnchor.constraint(equalTo: healthBadgeContainer.bottomAnchor, constant: -2.5),
            healthBadgeLabel.leadingAnchor.constraint(equalTo: healthBadgeContainer.leadingAnchor, constant: 6),
            healthBadgeLabel.trailingAnchor.constraint(equalTo: healthBadgeContainer.trailingAnchor, constant: -6),

            pinButton.trailingAnchor.constraint(equalTo: enableSwitch.leadingAnchor, constant: -2),
            pinButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            pinButton.widthAnchor.constraint(equalToConstant: 34),
            pinButton.heightAnchor.constraint(equalToConstant: 36),

            enableSwitch.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            enableSwitch.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
        ])
    }

    func configure(
        site: CmsSite,
        isSelected: Bool,
        isPinned: Bool,
        isMultiSelectMode: Bool,
        isBatchSelected: Bool,
        healthResult: SiteHealthProbeResult? = nil
    ) {
        let badge = SiteCapabilityBadge.resolve(for: site)
        nameLabel.text = site.name
        nameLabel.textColor = site.supported ? MarcoColors.primaryText : MarcoColors.secondaryText
        privateLockView.isHidden = !site.isEffectivelyPrivate
        activeTagContainer.isHidden = !isSelected

        badgeLabel.text = badge.title
        badgeLabel.textColor = badge.color
        badgeContainer.backgroundColor = badge.color.withAlphaComponent(0.15)

        if let health = healthResult {
            let badgeColor: UIColor
            switch health.status {
            case .healthy:
                badgeColor = MarcoColors.success
            case .slow, .empty:
                badgeColor = MarcoColors.ratingGold
            case .parseFailed, .unreachable:
                badgeColor = MarcoColors.destructive
            case .unsupported:
                badgeColor = MarcoColors.secondaryText
            }
            healthBadgeLabel.text = health.status.shortBadgeText
            healthBadgeLabel.textColor = badgeColor
            healthBadgeContainer.backgroundColor = badgeColor.withAlphaComponent(0.15)
            healthBadgeContainer.isHidden = false
        } else {
            healthBadgeLabel.text = nil
            healthBadgeContainer.isHidden = true
        }

        if !site.supported {
            subtitleLabel.text = site.unsupportedReason
            subtitleLabel.textColor = MarcoColors.destructive.withAlphaComponent(0.85)
        } else {
            var parts: [String] = []
            let trimmedGroup = site.group.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedGroup.isEmpty {
                parts.append(trimmedGroup)
            }
            if let health = healthResult {
                switch health.status {
                case .healthy(_, let count), .slow(_, let count):
                    if count > 0 {
                        parts.append("\(count) 条影片")
                    } else if site.searchable {
                        parts.append("可聚合搜索")
                    }
                    subtitleLabel.text = parts.isEmpty ? "正常可用" : parts.joined(separator: " · ")
                    subtitleLabel.textColor = MarcoColors.secondaryText
                case .empty:
                    parts.append("首页/搜索无内容")
                    subtitleLabel.text = parts.joined(separator: " · ")
                    subtitleLabel.textColor = MarcoColors.ratingGold
                case .parseFailed(let reason), .unreachable(let reason):
                    let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                    parts.append(trimmedReason.isEmpty ? health.status.shortBadgeText : trimmedReason)
                    subtitleLabel.text = parts.joined(separator: " · ")
                    subtitleLabel.textColor = MarcoColors.destructive.withAlphaComponent(0.85)
                case .unsupported(let reason):
                    let trimmedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                    subtitleLabel.text = trimmedReason.isEmpty ? "当前端暂不支持" : trimmedReason
                    subtitleLabel.textColor = MarcoColors.secondaryText
                }
            } else {
                if site.searchable {
                    parts.append("可聚合搜索")
                }
                subtitleLabel.text = parts.isEmpty ? "正常可用" : parts.joined(separator: " · ")
                subtitleLabel.textColor = MarcoColors.secondaryText
            }
        }

        textTrailingNormalConstraint.isActive = !isMultiSelectMode
        textTrailingMultiSelectConstraint.isActive = isMultiSelectMode
        pinButton.isHidden = isMultiSelectMode
        enableSwitch.isHidden = isMultiSelectMode

        if isMultiSelectMode {
            selectionStyle = .none
            if isBatchSelected {
                let checkedImg = MarcoSymbols.image("checkmark.circle.fill", pointSize: 20, weight: .semibold, hierarchicalColor: MarcoColors.accentTint)
                leadingSelectButton.setImage(checkedImg, for: .normal)
                leadingSelectButton.tintColor = MarcoColors.accentTint
                leadingSelectButton.accessibilityLabel = "取消选择 \(site.name)"
                backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.10)
            } else {
                let uncheckedImg = MarcoSymbols.image("circle", pointSize: 20, weight: .regular, hierarchicalColor: MarcoColors.tertiaryText)
                leadingSelectButton.setImage(uncheckedImg, for: .normal)
                leadingSelectButton.tintColor = MarcoColors.tertiaryText
                leadingSelectButton.accessibilityLabel = "选择 \(site.name)"
                backgroundColor = MarcoColors.cardSurface
            }
        } else {
            selectionStyle = .default
            backgroundColor = MarcoColors.cardSurface
            let circleImg = MarcoSymbols.image("circle", pointSize: 19, weight: .regular, hierarchicalColor: MarcoColors.tertiaryText)
            leadingSelectButton.setImage(circleImg, for: .normal)
            leadingSelectButton.tintColor = MarcoColors.tertiaryText
            leadingSelectButton.accessibilityLabel = "勾选 \(site.name) 进入多选"

            let pinImg = MarcoSymbols.image(
                isPinned ? "pin.fill" : "pin",
                pointSize: 15,
                weight: .medium,
                hierarchicalColor: isPinned ? MarcoColors.ratingGold : MarcoColors.tertiaryText
            )
            pinButton.setImage(pinImg, for: .normal)
            pinButton.tintColor = isPinned ? MarcoColors.ratingGold : MarcoColors.tertiaryText
            pinButton.accessibilityLabel = isPinned ? "取消置顶" : "置顶"
            enableSwitch.setOn(true, animated: false)
        }
    }

    @objc private func handleLeadingSelectTapped() {
        MarcoHaptics.selection()
        onTapLeadingSelect?()
    }

    @objc private func handlePinTapped() {
        MarcoHaptics.selection()
        onTogglePin?()
    }

    @objc private func handleSwitchChanged() {
        MarcoHaptics.selection()
        onToggleEnabled?(enableSwitch.isOn)
    }
}

// MARK: - Disabled Site Row Cell

private final class DisabledSiteRowCell: UITableViewCell {
    static let reuseIdentifier = "DisabledSiteRowCell"

    private let leadingSelectButton = UIButton(type: .system)
    private let textStack = UIStackView()
    private let nameRow = UIStackView()
    private let nameLabel = UILabel()
    private let badgeContainer = UIView()
    private let badgeLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let reenableButton = UIButton(type: .system)
    private var textTrailingNormalConstraint: NSLayoutConstraint!
    private var textTrailingMultiSelectConstraint: NSLayoutConstraint!

    var onTapLeadingSelect: (() -> Void)?
    var onReenableTapped: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        onTapLeadingSelect = nil
        onReenableTapped = nil
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        selectionStyle = .default

        leadingSelectButton.translatesAutoresizingMaskIntoConstraints = false
        leadingSelectButton.contentHorizontalAlignment = .center
        leadingSelectButton.contentVerticalAlignment = .center
        leadingSelectButton.imageView?.contentMode = .scaleAspectFit
        leadingSelectButton.accessibilityIdentifier = "marco.sitepicker.row_leading_select_button"
        leadingSelectButton.accessibilityLabel = "选择此停用片源"
        leadingSelectButton.addTarget(self, action: #selector(handleLeadingSelectTapped), for: .touchUpInside)
        contentView.addSubview(leadingSelectButton)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 3
        textStack.alignment = .leading
        contentView.addSubview(textStack)

        nameRow.axis = .horizontal
        nameRow.spacing = 6
        nameRow.alignment = .center

        nameLabel.font = MarcoTypography.cardTitle
        nameLabel.textColor = MarcoColors.secondaryText
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        badgeContainer.translatesAutoresizingMaskIntoConstraints = false
        badgeContainer.backgroundColor = MarcoColors.subtleFill
        badgeContainer.applyContinuousCorners(6)
        badgeContainer.setContentHuggingPriority(.required, for: .horizontal)
        badgeContainer.setContentCompressionResistancePriority(.required, for: .horizontal)

        badgeLabel.translatesAutoresizingMaskIntoConstraints = false
        badgeLabel.text = "已停用"
        badgeLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .bold)
        badgeLabel.textColor = MarcoColors.secondaryText
        badgeLabel.numberOfLines = 1
        badgeContainer.addSubview(badgeLabel)

        nameRow.addArrangedSubview(nameLabel)
        nameRow.addArrangedSubview(badgeContainer)

        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.tertiaryText
        subtitleLabel.numberOfLines = 1
        subtitleLabel.lineBreakMode = .byTruncatingTail

        textStack.addArrangedSubview(nameRow)
        textStack.addArrangedSubview(subtitleLabel)

        reenableButton.translatesAutoresizingMaskIntoConstraints = false
        reenableButton.setTitle("重新启用", for: .normal)
        reenableButton.setTitleColor(.white, for: .normal)
        reenableButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        reenableButton.backgroundColor = MarcoColors.accentTint
        reenableButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        reenableButton.applyContinuousCorners(13)
        reenableButton.setContentHuggingPriority(.required, for: .horizontal)
        reenableButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        reenableButton.accessibilityIdentifier = "marco.sitepicker.reenable_button"
        reenableButton.addTarget(self, action: #selector(handleReenableTapped), for: .touchUpInside)
        contentView.addSubview(reenableButton)

        textTrailingNormalConstraint = textStack.trailingAnchor.constraint(lessThanOrEqualTo: reenableButton.leadingAnchor, constant: -10)
        textTrailingMultiSelectConstraint = textStack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -14)

        let minRowHeight = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        minRowHeight.priority = .defaultHigh

        NSLayoutConstraint.activate([
            minRowHeight,

            leadingSelectButton.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 2),
            leadingSelectButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            leadingSelectButton.widthAnchor.constraint(equalToConstant: 44),
            leadingSelectButton.heightAnchor.constraint(equalToConstant: 44),

            textStack.leadingAnchor.constraint(equalTo: leadingSelectButton.trailingAnchor, constant: 2),
            textStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            textStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
            textTrailingNormalConstraint,

            badgeLabel.topAnchor.constraint(equalTo: badgeContainer.topAnchor, constant: 2.5),
            badgeLabel.bottomAnchor.constraint(equalTo: badgeContainer.bottomAnchor, constant: -2.5),
            badgeLabel.leadingAnchor.constraint(equalTo: badgeContainer.leadingAnchor, constant: 6),
            badgeLabel.trailingAnchor.constraint(equalTo: badgeContainer.trailingAnchor, constant: -6),

            reenableButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),
            reenableButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            reenableButton.heightAnchor.constraint(equalToConstant: 28),
        ])
    }

    func configure(
        name: String,
        subtitle: String,
        isMultiSelectMode: Bool,
        isBatchSelected: Bool
    ) {
        nameLabel.text = name
        subtitleLabel.text = subtitle
        textTrailingNormalConstraint.isActive = !isMultiSelectMode
        textTrailingMultiSelectConstraint.isActive = isMultiSelectMode
        reenableButton.isHidden = isMultiSelectMode

        if isMultiSelectMode {
            selectionStyle = .none
            if isBatchSelected {
                let checkedImg = MarcoSymbols.image("checkmark.circle.fill", pointSize: 20, weight: .semibold, hierarchicalColor: MarcoColors.accentTint)
                leadingSelectButton.setImage(checkedImg, for: .normal)
                leadingSelectButton.tintColor = MarcoColors.accentTint
                leadingSelectButton.accessibilityLabel = "取消选择 \(name)"
                backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.10)
            } else {
                let uncheckedImg = MarcoSymbols.image("circle", pointSize: 20, weight: .regular, hierarchicalColor: MarcoColors.tertiaryText)
                leadingSelectButton.setImage(uncheckedImg, for: .normal)
                leadingSelectButton.tintColor = MarcoColors.tertiaryText
                leadingSelectButton.accessibilityLabel = "选择 \(name)"
                backgroundColor = MarcoColors.cardSurface
            }
        } else {
            selectionStyle = .default
            backgroundColor = MarcoColors.cardSurface
            let circleImg = MarcoSymbols.image("circle", pointSize: 19, weight: .regular, hierarchicalColor: MarcoColors.tertiaryText)
            leadingSelectButton.setImage(circleImg, for: .normal)
            leadingSelectButton.tintColor = MarcoColors.tertiaryText
            leadingSelectButton.accessibilityLabel = "勾选 \(name) 进入多选"
        }
    }

    @objc private func handleLeadingSelectTapped() {
        MarcoHaptics.selection()
        onTapLeadingSelect?()
    }

    @objc private func handleReenableTapped() {
        MarcoHaptics.selection()
        onReenableTapped?()
    }
}

// MARK: - Section Header with Per-Group Batch Select Toggle

private final class SitePickerSectionHeaderView: UITableViewHeaderFooterView {
    static let reuseIdentifier = "SitePickerSectionHeaderView"

    private let titleLabel = UILabel()
    private let groupSelectButton = UIButton(type: .system)

    var onToggleGroupSelection: (() -> Void)?

    override init(reuseIdentifier: String?) {
        super.init(reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        titleLabel.textColor = MarcoColors.secondaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        contentView.addSubview(titleLabel)

        groupSelectButton.translatesAutoresizingMaskIntoConstraints = false
        groupSelectButton.titleLabel?.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        groupSelectButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        groupSelectButton.setContentHuggingPriority(.required, for: .horizontal)
        groupSelectButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        groupSelectButton.accessibilityIdentifier = "marco.sitepicker.section_select_all_button"
        groupSelectButton.addTarget(self, action: #selector(handleGroupToggleTapped), for: .touchUpInside)
        contentView.addSubview(groupSelectButton)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 8),
            titleLabel.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -6),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: groupSelectButton.leadingAnchor, constant: -10),

            groupSelectButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            groupSelectButton.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
        ])
    }

    func configure(title: String, showBatchToggle: Bool, allSelectedInGroup: Bool) {
        titleLabel.text = title
        groupSelectButton.isHidden = !showBatchToggle
        groupSelectButton.setTitle(allSelectedInGroup ? "取消本组" : "全选本组", for: .normal)
    }

    @objc private func handleGroupToggleTapped() {
        MarcoHaptics.selection()
        onToggleGroupSelection?()
    }
}

// MARK: - Group Pill Cell

private final class SiteGroupChipCell: UICollectionViewCell {
    static let reuseIdentifier = "SiteGroupChipCell"

    private let pill = UIView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        pill.translatesAutoresizingMaskIntoConstraints = false
        pill.applyContinuousCorners(15)
        contentView.addSubview(pill)

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        label.textAlignment = .center
        pill.addSubview(label)

        NSLayoutConstraint.activate([
            pill.topAnchor.constraint(equalTo: contentView.topAnchor),
            pill.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            pill.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            pill.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            label.topAnchor.constraint(equalTo: pill.topAnchor, constant: 6),
            label.bottomAnchor.constraint(equalTo: pill.bottomAnchor, constant: -6),
            label.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(title: String, selected: Bool) {
        label.text = title
        if selected {
            pill.backgroundColor = MarcoColors.accentTint
            label.textColor = .white
            pill.layer.borderWidth = 0
        } else {
            pill.backgroundColor = MarcoColors.subtleFill
            label.textColor = MarcoColors.primaryText
            pill.applyHairlineBorder()
        }
    }
}

// MARK: - Site Picker View Controller (源管理)

/// Searchable grouped source management modal (`源管理`) supporting instant search,
/// pin-to-top (`storage.pickerSiteOrder()`), inline enable/disable (`siteOverrides.hidden`),
/// `"仅看可用"` toggle, and 9 runtime capability badges (`原生`, `网盘`, `JS`, `Python`, `规则`, `CatPaw`, `网关`, `媒体库`, `受限`).
public final class SitePickerViewController: UIViewController,
    UISearchBarDelegate,
    UITableViewDataSource,
    UITableViewDelegate,
    UICollectionViewDataSource,
    UICollectionViewDelegate
{
    private enum StatusFilter: Int {
        case all = 0
        case enabled = 1
        case disabled = 2
    }

    private struct DisabledSiteEntry {
        let key: String
        let overrideKeys: [String]
        let name: String
        let group: String
        let supported: Bool
        let unsupportedReason: String
        let isPrivate: Bool
    }

    private enum SiteRowItem {
        case enabled(CmsSite)
        case disabled(DisabledSiteEntry)

        var batchRowIdentifier: String {
            switch self {
            case .enabled(let site):
                return "en|\(site.key)"
            case .disabled(let entry):
                return "dis|\(entry.key)"
            }
        }
    }

    private struct SiteSection {
        let title: String
        let items: [SiteRowItem]
    }

    private let store: AppStateStore
    private let onSelected: ((CmsSite) -> Void)?
    private let probeService: SourceHealthProbeService

    private var searchQuery: String = ""
    private var statusFilter: StatusFilter = .all
    private var selectedGroup: String = "全部"
    private var onlyAvailable: Bool = false
    private var onlyAbnormalFilter: Bool = false
    private var showHiddenUtilitySites: Bool = false
    private var hasNoSourcesInCurrentSpace: Bool = false

    private var isMultiSelectMode: Bool = false
    private var selectedRowIdentifiers = Set<String>()
    private var currentRemovedCount: Int = 0

    private var healthResultsBySiteKey: [String: SiteHealthProbeResult] = [:]
    private var hasInjectedHealthResultsForTesting: Bool = false
    private var probeTask: Task<Void, Never>?
    private var singleProbeTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var probeRunID: UInt64 = 0
    private var isProbing: Bool = false
    private var probeProgress: SiteHealthProbeProgress?

    private var groupTitles: [(name: String, count: Int)] = []
    private var sections: [SiteSection] = []
    private var pinnedKeySet = Set<String>()

    private let searchBar = UISearchBar()
    private let statusSegmentedControl = UISegmentedControl(items: ["全部", "已启用", "已停用"])

    private let healthActionBar = UIView()
    private let healthActionScrollView = UIScrollView()
    private let healthActionStack = UIStackView()
    private let verifyAllButton = UIButton(type: .system)
    private let abnormalFilterButton = UIButton(type: .system)
    private let oneClickCleanButton = UIButton(type: .system)
    private let healthSummaryLabel = UILabel()
    private var healthActionBarTopConstraint: NSLayoutConstraint!
    private var healthActionBarHeightConstraint: NSLayoutConstraint!

    private let probeBanner = MarcoGlassSurfaceView(style: .ultraThin, cornerRadius: 12, isInteractive: true)
    private let probeStatusLabel = UILabel()
    private let probeStopButton = UIButton(type: .system)
    private let probeProgressView = UIProgressView(progressViewStyle: .default)
    private var probeBannerTopConstraint: NSLayoutConstraint!
    private var probeBannerHeightConstraint: NSLayoutConstraint!

    private let controlBar = UIView()
    private let onlyAvailableLabel = UILabel()
    private let onlyAvailableSwitch = UISwitch()
    private let controlTrailingStack = UIStackView()
    private let restoreRemovedButton = UIButton(type: .system)
    private let utilityToggleButton = UIButton(type: .system)
    private var controlBarTopConstraint: NSLayoutConstraint!
    private var controlBarHeightConstraint: NSLayoutConstraint!

    private let quickSelectBar = UIScrollView()
    private let quickSelectStack = UIStackView()
    private let quickSelectDeadButton = UIButton(type: .system)
    private let quickSelectEmptyButton = UIButton(type: .system)
    private let quickSelectRestrictedButton = UIButton(type: .system)
    private let quickSelectSlowButton = UIButton(type: .system)
    private let quickSelectInvertButton = UIButton(type: .system)
    private var quickSelectBarTopConstraint: NSLayoutConstraint!
    private var quickSelectBarHeightConstraint: NSLayoutConstraint!

    private var groupCollectionView: UICollectionView!
    private var groupCollectionTopConstraint: NSLayoutConstraint!
    private var groupCollectionHeightConstraint: NSLayoutConstraint!
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)

    private let batchActionBar = MarcoGlassSurfaceView(style: .chrome, cornerRadius: 20, isInteractive: true)
    private let batchCountLabel = UILabel()
    private let batchEnableButton = UIButton(type: .system)
    private let batchDisableButton = UIButton(type: .system)
    private let batchDeleteButton = UIButton(type: .system)

    // MARK: - Testing Hooks

    public var isMultiSelectModeForTesting: Bool { isMultiSelectMode }
    public var isBatchBarVisibleForTesting: Bool { !batchActionBar.isHidden && batchActionBar.alpha > 0.5 }
    public var selectedBatchCountForTesting: Int { selectedRowIdentifiers.count }
    public var currentHealthResultsForTesting: [String: SiteHealthProbeResult] { healthResultsBySiteKey }
    public var isOnlyAbnormalFilterActiveForTesting: Bool { onlyAbnormalFilter }
    public var visibleEnabledSiteKeysForTesting: [String] {
        sections.flatMap { section in
            section.items.compactMap { item in
                if case .enabled(let site) = item { return site.key }
                return nil
            }
        }
    }
    public var abnormalCountForTesting: Int {
        abnormalSitesCount()
    }

    public func setMultiSelectModeForTesting(_ enabled: Bool) {
        loadViewIfNeeded()
        setMultiSelectMode(enabled, animated: false)
    }

    public func tapLeadingSelectButtonForTesting(section: Int, row: Int) {
        loadViewIfNeeded()
        guard section >= 0, section < sections.count,
              row >= 0, row < sections[section].items.count
        else { return }
        handleLeadingCircleTapped(for: sections[section].items[row], animated: false)
    }

    @discardableResult
    public func toggleAbnormalFilterForTesting() -> Bool {
        loadViewIfNeeded()
        return toggleAbnormalFilter(animated: false)
    }

    public func setOnlyAvailableForTesting(_ enabled: Bool) {
        loadViewIfNeeded()
        onlyAvailableSwitch.setOn(enabled, animated: false)
        onlyAvailable = enabled
        if enabled && onlyAbnormalFilter {
            onlyAbnormalFilter = false
        }
        rebuildData()
    }

    public func toggleSelectAllForTesting() {
        loadViewIfNeeded()
        handleToggleSelectAll()
    }

    public func toggleRowSelectionForTesting(section: Int, row: Int) {
        loadViewIfNeeded()
        guard section >= 0, section < sections.count,
              row >= 0, row < sections[section].items.count
        else { return }
        let rowId = sections[section].items[row].batchRowIdentifier
        if selectedRowIdentifiers.contains(rowId) {
            selectedRowIdentifiers.remove(rowId)
        } else {
            selectedRowIdentifiers.insert(rowId)
        }
        tableView.reloadData()
        updateBatchBarState()
        updateNavigationBarItems()
    }

    public func performBatchEnableForTesting() {
        loadViewIfNeeded()
        performBatchEnable()
    }

    public func performBatchDisableForTesting() {
        loadViewIfNeeded()
        performBatchDisable()
    }

    public func performBatchDeleteWithoutAlertForTesting() {
        loadViewIfNeeded()
        let selectedItems = resolveSelectedRowItems()
        guard !selectedItems.isEmpty else { return }
        performDelete(items: selectedItems)
    }

    public func restoreRemovedSitesForTesting() {
        loadViewIfNeeded()
        restoreRemovedSites()
    }

    public func injectHealthResultsForTesting(_ results: [String: SiteHealthProbeResult]) {
        loadViewIfNeeded()
        hasInjectedHealthResultsForTesting = true
        healthResultsBySiteKey = results
        rebuildData()
    }

    public func startProbeForTesting(handler: SourceHealthProbeService.SiteProbeHandler?) async {
        loadViewIfNeeded()
        await runProbeAndWait(handler: handler)
    }

    public func applyQuickSelectForTesting(_ kind: String) {
        loadViewIfNeeded()
        if !isMultiSelectMode {
            setMultiSelectMode(true, animated: false)
        }
        applyQuickSelect(kind)
    }

    public func performOneClickCleanDeleteForTesting() -> Int {
        loadViewIfNeeded()
        return performOneClickCleanDelete()
    }

    public func performOneClickCleanDisableForTesting() -> Int {
        loadViewIfNeeded()
        return performOneClickCleanDisable()
    }

    public func enterSelectiveCleanModeForTesting() -> Int {
        loadViewIfNeeded()
        return enterSelectiveCleanMode(animated: false)
    }

    public init(store: AppStateStore = .shared, onSelected: ((CmsSite) -> Void)? = nil) {
        self.store = store
        self.onSelected = onSelected
        self.probeService = SourceHealthProbeService(
            cmsClient: store.cmsClient,
            storage: store.storage,
            latencyTracker: store.cmsClient.latencyTracker
        )
        self.healthResultsBySiteKey = store.storage.siteHealthResults()
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public static func presentSheet(
        from presenter: UIViewController,
        store: AppStateStore = .shared,
        onSelected: ((CmsSite) -> Void)? = nil
    ) {
        let picker = SitePickerViewController(store: store, onSelected: onSelected)
        MarcoModalPresenter.present(
            picker,
            from: presenter,
            options: MarcoModalOptions(
                detents: [.medium, .large],
                preferredFormSheetSize: CGSize(width: 580, height: 660),
                prefersGrabberVisible: true,
                preferredCornerRadius: MarcoRadii.sheet,
                wrapInNavigationController: true
            )
        )
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = MarcoColors.canvasBackground
        setupNavigationBar()
        setupHierarchy()
        rebuildData()

        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleStateChanged),
            name: .marcoStateDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handlePrivacyChanged),
            name: .marcoPrivacyDidChange,
            object: nil
        )
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !isProbing && !hasInjectedHealthResultsForTesting {
            healthResultsBySiteKey = store.storage.siteHealthResults()
            updateHealthActionBarState()
            updateQuickSelectBarState()
        }
        updateNavigationBarItems()
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isProbing || probeTask != nil {
            cancelActiveProbe(updateUI: true)
        }
        singleProbeTask?.cancel()
        singleProbeTask = nil
    }

    deinit {
        probeTask?.cancel()
        singleProbeTask?.cancel()
        toastDismissTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    private var isPresentedModallyAsRoot: Bool {
        guard let nav = navigationController else {
            return presentingViewController != nil
        }
        return nav.viewControllers.first === self
    }

    private func setupNavigationBar() {
        navigationItem.title = "源管理"
        navigationItem.largeTitleDisplayMode = .never
        updateNavigationBarItems()
    }

    private func updateNavigationBarItems() {
        navigationItem.title = "源管理"
        if isMultiSelectMode {
            navigationItem.hidesBackButton = true
            let allVisibleIds = allVisibleRowIdentifiers()
            let allSelected = !allVisibleIds.isEmpty && allVisibleIds.isSubset(of: selectedRowIdentifiers)
            let selectAllItem = UIBarButtonItem(
                title: allSelected ? "取消全选" : "全选",
                style: .plain,
                target: self,
                action: #selector(handleToggleSelectAll)
            )
            selectAllItem.accessibilityIdentifier = "marco.sitepicker.select_all_button"
            selectAllItem.isEnabled = !allVisibleIds.isEmpty
            navigationItem.leftBarButtonItem = selectAllItem

            let doneItem = UIBarButtonItem(
                title: "完成",
                style: .done,
                target: self,
                action: #selector(handleToggleMultiSelect)
            )
            doneItem.accessibilityIdentifier = "marco.sitepicker.multiselect_button"
            navigationItem.rightBarButtonItems = [doneItem]
        } else {
            navigationItem.hidesBackButton = false
            if isPresentedModallyAsRoot {
                navigationItem.leftBarButtonItem = UIBarButtonItem(
                    title: "关闭",
                    style: .plain,
                    target: self,
                    action: #selector(handleClose)
                )
            } else {
                navigationItem.leftBarButtonItem = nil
            }

            let addMenu = UIMenu(title: "添加片源或资源库", children: [
                UIAction(
                    title: "导入片源订阅",
                    image: MarcoSymbols.image("doc.badge.plus", pointSize: 15, weight: .medium)
                ) { [weak self] _ in
                    self?.handleOpenSubscriptionImport()
                },
                UIAction(
                    title: "连接 Emby / NAS / 网盘 / 本地影视",
                    image: MarcoSymbols.image("externaldrive.connected.to.line.below", pointSize: 15, weight: .medium)
                ) { [weak self] _ in
                    guard let self = self else { return }
                    AddResourceLibraryViewController.presentSheet(from: self, store: self.store) { [weak self] in
                        self?.rebuildData()
                    }
                },
            ])
            let importButton = UIBarButtonItem(
                title: "+ 添加",
                menu: addMenu
            )
            importButton.accessibilityIdentifier = "marco.sitepicker.import_button"

            let multiSelectButton = UIBarButtonItem(
                title: "多选",
                style: .plain,
                target: self,
                action: #selector(handleToggleMultiSelect)
            )
            multiSelectButton.accessibilityIdentifier = "marco.sitepicker.multiselect_button"

            navigationItem.rightBarButtonItems = [multiSelectButton, importButton]
        }
    }

    private func setupHierarchy() {
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = "搜索片源名称、分组或引擎"
        searchBar.delegate = self
        view.addSubview(searchBar)

        statusSegmentedControl.translatesAutoresizingMaskIntoConstraints = false
        statusSegmentedControl.selectedSegmentIndex = StatusFilter.all.rawValue
        statusSegmentedControl.accessibilityIdentifier = "marco.sitepicker.status_segment"
        statusSegmentedControl.addTarget(self, action: #selector(handleStatusFilterChanged), for: .valueChanged)
        view.addSubview(statusSegmentedControl)

        setupHealthActionBar()
        setupProbeBanner()

        controlBar.translatesAutoresizingMaskIntoConstraints = false
        controlBar.clipsToBounds = true
        view.addSubview(controlBar)

        onlyAvailableLabel.translatesAutoresizingMaskIntoConstraints = false
        onlyAvailableLabel.text = "仅看可用"
        onlyAvailableLabel.font = MarcoTypography.cardTitle
        onlyAvailableLabel.textColor = MarcoColors.primaryText
        onlyAvailableLabel.setContentHuggingPriority(.required, for: .horizontal)
        onlyAvailableLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        controlBar.addSubview(onlyAvailableLabel)

        onlyAvailableSwitch.translatesAutoresizingMaskIntoConstraints = false
        onlyAvailableSwitch.onTintColor = MarcoColors.accentTint
        onlyAvailableSwitch.transform = CGAffineTransform(scaleX: 0.84, y: 0.84)
        onlyAvailableSwitch.setContentHuggingPriority(.required, for: .horizontal)
        onlyAvailableSwitch.setContentCompressionResistancePriority(.required, for: .horizontal)
        onlyAvailableSwitch.addTarget(self, action: #selector(handleOnlyAvailableChanged), for: .valueChanged)
        controlBar.addSubview(onlyAvailableSwitch)

        controlTrailingStack.translatesAutoresizingMaskIntoConstraints = false
        controlTrailingStack.axis = .horizontal
        controlTrailingStack.spacing = 8
        controlTrailingStack.alignment = .center
        controlBar.addSubview(controlTrailingStack)

        restoreRemovedButton.translatesAutoresizingMaskIntoConstraints = false
        restoreRemovedButton.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        restoreRemovedButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        restoreRemovedButton.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.12)
        restoreRemovedButton.contentEdgeInsets = UIEdgeInsets(top: 4, left: 8, bottom: 4, right: 8)
        restoreRemovedButton.applyContinuousCorners(11)
        restoreRemovedButton.setContentHuggingPriority(.required, for: .horizontal)
        restoreRemovedButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        restoreRemovedButton.accessibilityIdentifier = "marco.sitepicker.restore_removed_button"
        restoreRemovedButton.addTarget(self, action: #selector(handleRestoreRemovedSites), for: .touchUpInside)
        restoreRemovedButton.isHidden = true

        utilityToggleButton.translatesAutoresizingMaskIntoConstraints = false
        utilityToggleButton.titleLabel?.font = MarcoTypography.caption
        utilityToggleButton.titleLabel?.lineBreakMode = .byTruncatingTail
        utilityToggleButton.titleLabel?.adjustsFontSizeToFitWidth = true
        utilityToggleButton.titleLabel?.minimumScaleFactor = 0.85
        utilityToggleButton.contentHorizontalAlignment = .trailing
        utilityToggleButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        utilityToggleButton.setTitleColor(MarcoColors.secondaryText, for: .normal)
        utilityToggleButton.addTarget(self, action: #selector(handleToggleUtilitySites), for: .touchUpInside)

        controlTrailingStack.addArrangedSubview(restoreRemovedButton)
        controlTrailingStack.addArrangedSubview(utilityToggleButton)

        setupQuickSelectBar()

        let groupFlow = UICollectionViewFlowLayout()
        groupFlow.scrollDirection = .horizontal
        groupFlow.estimatedItemSize = UICollectionViewFlowLayout.automaticSize
        groupFlow.minimumInteritemSpacing = 8
        groupFlow.sectionInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)

        groupCollectionView = UICollectionView(frame: .zero, collectionViewLayout: groupFlow)
        groupCollectionView.translatesAutoresizingMaskIntoConstraints = false
        groupCollectionView.backgroundColor = .clear
        groupCollectionView.showsHorizontalScrollIndicator = false
        groupCollectionView.dataSource = self
        groupCollectionView.delegate = self
        groupCollectionView.register(SiteGroupChipCell.self, forCellWithReuseIdentifier: SiteGroupChipCell.reuseIdentifier)
        view.addSubview(groupCollectionView)

        tableView.translatesAutoresizingMaskIntoConstraints = false
        tableView.backgroundColor = .clear
        tableView.dataSource = self
        tableView.delegate = self
        tableView.keyboardDismissMode = .onDrag
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 58
        tableView.sectionHeaderHeight = UITableView.automaticDimension
        tableView.estimatedSectionHeaderHeight = 32
        tableView.contentInset.bottom = 12
        tableView.verticalScrollIndicatorInsets.bottom = 12
        if #available(iOS 15.0, *) {
            tableView.sectionHeaderTopPadding = 8
        }
        tableView.register(SitePickerRowCell.self, forCellReuseIdentifier: SitePickerRowCell.reuseIdentifier)
        tableView.register(DisabledSiteRowCell.self, forCellReuseIdentifier: DisabledSiteRowCell.reuseIdentifier)
        tableView.register(
            SitePickerSectionHeaderView.self,
            forHeaderFooterViewReuseIdentifier: SitePickerSectionHeaderView.reuseIdentifier
        )
        view.addSubview(tableView)

        setupBatchActionBar()

        healthActionBarTopConstraint = healthActionBar.topAnchor.constraint(equalTo: statusSegmentedControl.bottomAnchor, constant: 6)
        healthActionBarHeightConstraint = healthActionBar.heightAnchor.constraint(equalToConstant: 36)

        probeBannerTopConstraint = probeBanner.topAnchor.constraint(equalTo: healthActionBar.bottomAnchor, constant: 0)
        probeBannerHeightConstraint = probeBanner.heightAnchor.constraint(equalToConstant: 0)

        controlBarTopConstraint = controlBar.topAnchor.constraint(equalTo: probeBanner.bottomAnchor, constant: 6)
        controlBarHeightConstraint = controlBar.heightAnchor.constraint(equalToConstant: 34)

        quickSelectBarTopConstraint = quickSelectBar.topAnchor.constraint(equalTo: controlBar.bottomAnchor, constant: 0)
        quickSelectBarHeightConstraint = quickSelectBar.heightAnchor.constraint(equalToConstant: 0)

        groupCollectionTopConstraint = groupCollectionView.topAnchor.constraint(equalTo: quickSelectBar.bottomAnchor, constant: 4)
        groupCollectionHeightConstraint = groupCollectionView.heightAnchor.constraint(equalToConstant: 34)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            searchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),

            statusSegmentedControl.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 4),
            statusSegmentedControl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            statusSegmentedControl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            statusSegmentedControl.heightAnchor.constraint(equalToConstant: 30),

            healthActionBarTopConstraint,
            healthActionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            healthActionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            healthActionBarHeightConstraint,

            probeBannerTopConstraint,
            probeBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            probeBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            probeBannerHeightConstraint,

            controlBarTopConstraint,
            controlBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            controlBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            controlBarHeightConstraint,

            onlyAvailableLabel.leadingAnchor.constraint(equalTo: controlBar.leadingAnchor),
            onlyAvailableLabel.centerYAnchor.constraint(equalTo: controlBar.centerYAnchor),

            onlyAvailableSwitch.leadingAnchor.constraint(equalTo: onlyAvailableLabel.trailingAnchor, constant: 8),
            onlyAvailableSwitch.centerYAnchor.constraint(equalTo: controlBar.centerYAnchor),

            controlTrailingStack.leadingAnchor.constraint(greaterThanOrEqualTo: onlyAvailableSwitch.trailingAnchor, constant: 8),
            controlTrailingStack.trailingAnchor.constraint(equalTo: controlBar.trailingAnchor),
            controlTrailingStack.centerYAnchor.constraint(equalTo: controlBar.centerYAnchor),

            quickSelectBarTopConstraint,
            quickSelectBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            quickSelectBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            quickSelectBarHeightConstraint,

            groupCollectionTopConstraint,
            groupCollectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            groupCollectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            groupCollectionHeightConstraint,

            tableView.topAnchor.constraint(equalTo: groupCollectionView.bottomAnchor, constant: 6),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            batchActionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 14),
            batchActionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -14),
            batchActionBar.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -10),
            batchActionBar.heightAnchor.constraint(equalToConstant: 58),
        ])
    }

    private func setupHealthActionBar() {
        healthActionBar.translatesAutoresizingMaskIntoConstraints = false
        healthActionBar.clipsToBounds = true
        view.addSubview(healthActionBar)

        healthActionScrollView.translatesAutoresizingMaskIntoConstraints = false
        healthActionScrollView.showsHorizontalScrollIndicator = false
        healthActionScrollView.alwaysBounceHorizontal = true
        healthActionBar.addSubview(healthActionScrollView)

        healthActionStack.translatesAutoresizingMaskIntoConstraints = false
        healthActionStack.axis = .horizontal
        healthActionStack.spacing = 8
        healthActionStack.alignment = .center
        healthActionScrollView.addSubview(healthActionStack)

        verifyAllButton.translatesAutoresizingMaskIntoConstraints = false
        verifyAllButton.setTitle("一键核验", for: .normal)
        verifyAllButton.setImage(
            MarcoSymbols.image("checkmark.shield", pointSize: 12.5, weight: .semibold, hierarchicalColor: MarcoColors.accentTint),
            for: .normal
        )
        verifyAllButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        verifyAllButton.tintColor = MarcoColors.accentTint
        verifyAllButton.setTitleColor(MarcoColors.accentTint, for: .normal)
        verifyAllButton.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.14)
        verifyAllButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        verifyAllButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        verifyAllButton.applyContinuousCorners(11)
        verifyAllButton.setContentHuggingPriority(.required, for: .horizontal)
        verifyAllButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        verifyAllButton.accessibilityIdentifier = "marco.sitepicker.verify_all_button"
        verifyAllButton.addTarget(self, action: #selector(handleVerifyAllTapped), for: .touchUpInside)

        abnormalFilterButton.translatesAutoresizingMaskIntoConstraints = false
        abnormalFilterButton.setTitle("仅看异常", for: .normal)
        abnormalFilterButton.setImage(
            MarcoSymbols.image("exclamationmark.triangle.fill", pointSize: 12, weight: .semibold, hierarchicalColor: UIColor.systemOrange),
            for: .normal
        )
        abnormalFilterButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        abnormalFilterButton.tintColor = UIColor.systemOrange
        abnormalFilterButton.setTitleColor(UIColor.systemOrange, for: .normal)
        abnormalFilterButton.backgroundColor = UIColor.systemOrange.withAlphaComponent(0.14)
        abnormalFilterButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        abnormalFilterButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        abnormalFilterButton.applyContinuousCorners(11)
        abnormalFilterButton.setContentHuggingPriority(.required, for: .horizontal)
        abnormalFilterButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        abnormalFilterButton.accessibilityIdentifier = "marco.sitepicker.filter_abnormal_button"
        abnormalFilterButton.addTarget(self, action: #selector(handleToggleAbnormalFilter), for: .touchUpInside)

        oneClickCleanButton.translatesAutoresizingMaskIntoConstraints = false
        oneClickCleanButton.setTitle("一键清理", for: .normal)
        oneClickCleanButton.setImage(
            MarcoSymbols.image("trash", pointSize: 12, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
            for: .normal
        )
        oneClickCleanButton.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        oneClickCleanButton.tintColor = MarcoColors.destructive
        oneClickCleanButton.setTitleColor(MarcoColors.destructive, for: .normal)
        oneClickCleanButton.backgroundColor = MarcoColors.destructive.withAlphaComponent(0.12)
        oneClickCleanButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -3, bottom: 0, right: 3)
        oneClickCleanButton.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        oneClickCleanButton.applyContinuousCorners(11)
        oneClickCleanButton.setContentHuggingPriority(.required, for: .horizontal)
        oneClickCleanButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        oneClickCleanButton.accessibilityIdentifier = "marco.sitepicker.one_click_clean_button"
        oneClickCleanButton.addTarget(self, action: #selector(handleOneClickCleanTapped), for: .touchUpInside)

        healthSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        healthSummaryLabel.font = MarcoTypography.monospacedDigits(size: 11.5, weight: .medium, textStyle: .caption1)
        healthSummaryLabel.textColor = MarcoColors.secondaryText
        healthSummaryLabel.textAlignment = .left
        healthSummaryLabel.numberOfLines = 1
        healthSummaryLabel.setContentHuggingPriority(.required, for: .horizontal)
        healthSummaryLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        healthSummaryLabel.isHidden = true

        healthActionStack.addArrangedSubview(verifyAllButton)
        healthActionStack.addArrangedSubview(abnormalFilterButton)
        healthActionStack.addArrangedSubview(oneClickCleanButton)
        healthActionStack.addArrangedSubview(healthSummaryLabel)

        NSLayoutConstraint.activate([
            healthActionScrollView.topAnchor.constraint(equalTo: healthActionBar.topAnchor),
            healthActionScrollView.leadingAnchor.constraint(equalTo: healthActionBar.leadingAnchor),
            healthActionScrollView.trailingAnchor.constraint(equalTo: healthActionBar.trailingAnchor),
            healthActionScrollView.bottomAnchor.constraint(equalTo: healthActionBar.bottomAnchor),

            healthActionScrollView.contentLayoutGuide.topAnchor.constraint(equalTo: healthActionScrollView.frameLayoutGuide.topAnchor),
            healthActionScrollView.contentLayoutGuide.heightAnchor.constraint(equalTo: healthActionScrollView.frameLayoutGuide.heightAnchor),
            healthActionStack.leadingAnchor.constraint(equalTo: healthActionScrollView.contentLayoutGuide.leadingAnchor, constant: 16),
            healthActionStack.trailingAnchor.constraint(equalTo: healthActionScrollView.contentLayoutGuide.trailingAnchor, constant: -16),
            healthActionStack.centerYAnchor.constraint(equalTo: healthActionScrollView.frameLayoutGuide.centerYAnchor),
        ])
    }

    private func setupProbeBanner() {
        probeBanner.translatesAutoresizingMaskIntoConstraints = false
        probeBanner.accessibilityIdentifier = "marco.sitepicker.probe_banner"
        probeBanner.clipsToBounds = true
        probeBanner.isHidden = true
        view.addSubview(probeBanner)

        probeStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        probeStatusLabel.font = MarcoTypography.monospacedDigits(size: 12, weight: .semibold, textStyle: .caption1)
        probeStatusLabel.textColor = MarcoColors.primaryText
        probeStatusLabel.numberOfLines = 1
        probeStatusLabel.lineBreakMode = .byTruncatingTail
        probeStatusLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        probeStopButton.translatesAutoresizingMaskIntoConstraints = false
        probeStopButton.setTitle("停止", for: .normal)
        probeStopButton.setImage(
            MarcoSymbols.image("stop.circle", pointSize: 12.5, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
            for: .normal
        )
        probeStopButton.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        probeStopButton.tintColor = MarcoColors.destructive
        probeStopButton.setTitleColor(MarcoColors.destructive, for: .normal)
        probeStopButton.backgroundColor = MarcoColors.destructive.withAlphaComponent(0.14)
        probeStopButton.imageEdgeInsets = UIEdgeInsets(top: 0, left: -2, bottom: 0, right: 2)
        probeStopButton.contentEdgeInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
        probeStopButton.applyContinuousCorners(10)
        probeStopButton.setContentHuggingPriority(.required, for: .horizontal)
        probeStopButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        probeStopButton.accessibilityIdentifier = "marco.sitepicker.probe_stop_button"
        probeStopButton.addTarget(self, action: #selector(handleStopProbeTapped), for: .touchUpInside)

        probeProgressView.translatesAutoresizingMaskIntoConstraints = false
        probeProgressView.progressTintColor = MarcoColors.accentTint
        probeProgressView.trackTintColor = MarcoColors.subtleFill
        probeProgressView.progress = 0

        let content = probeBanner.contentView
        content.addSubview(probeStatusLabel)
        content.addSubview(probeStopButton)
        content.addSubview(probeProgressView)

        NSLayoutConstraint.activate([
            probeStatusLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),
            probeStatusLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            probeStatusLabel.trailingAnchor.constraint(lessThanOrEqualTo: probeStopButton.leadingAnchor, constant: -8),

            probeStopButton.centerYAnchor.constraint(equalTo: probeStatusLabel.centerYAnchor),
            probeStopButton.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -10),

            probeProgressView.topAnchor.constraint(equalTo: probeStatusLabel.bottomAnchor, constant: 8),
            probeProgressView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            probeProgressView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
        ])
    }

    private func setupQuickSelectBar() {
        quickSelectBar.translatesAutoresizingMaskIntoConstraints = false
        quickSelectBar.showsHorizontalScrollIndicator = false
        quickSelectBar.alwaysBounceHorizontal = true
        quickSelectBar.clipsToBounds = true
        quickSelectBar.isHidden = true
        quickSelectBar.accessibilityIdentifier = "marco.sitepicker.quick_select_bar"
        view.addSubview(quickSelectBar)

        quickSelectStack.translatesAutoresizingMaskIntoConstraints = false
        quickSelectStack.axis = .horizontal
        quickSelectStack.spacing = 8
        quickSelectStack.alignment = .center
        quickSelectBar.addSubview(quickSelectStack)

        configureQuickSelectPill(
            quickSelectDeadButton,
            title: "选失效",
            tintColor: MarcoColors.destructive,
            accessibilityId: "marco.sitepicker.quick_select.dead",
            action: #selector(handleQuickSelectDead)
        )
        configureQuickSelectPill(
            quickSelectEmptyButton,
            title: "选空源",
            tintColor: MarcoColors.ratingGold,
            accessibilityId: "marco.sitepicker.quick_select.empty",
            action: #selector(handleQuickSelectEmpty)
        )
        configureQuickSelectPill(
            quickSelectRestrictedButton,
            title: "选受限",
            tintColor: MarcoColors.secondaryText,
            accessibilityId: "marco.sitepicker.quick_select.restricted",
            action: #selector(handleQuickSelectRestricted)
        )
        configureQuickSelectPill(
            quickSelectSlowButton,
            title: "选慢源",
            tintColor: MarcoColors.ratingGold,
            accessibilityId: "marco.sitepicker.quick_select.slow",
            action: #selector(handleQuickSelectSlow)
        )
        configureQuickSelectPill(
            quickSelectInvertButton,
            title: "反选",
            tintColor: MarcoColors.accentTint,
            accessibilityId: "marco.sitepicker.quick_select.invert",
            action: #selector(handleQuickSelectInvert)
        )

        for btn in [
            quickSelectDeadButton,
            quickSelectEmptyButton,
            quickSelectRestrictedButton,
            quickSelectSlowButton,
            quickSelectInvertButton,
        ] {
            quickSelectStack.addArrangedSubview(btn)
        }

        NSLayoutConstraint.activate([
            quickSelectBar.contentLayoutGuide.topAnchor.constraint(equalTo: quickSelectBar.frameLayoutGuide.topAnchor),
            quickSelectBar.contentLayoutGuide.heightAnchor.constraint(equalTo: quickSelectBar.frameLayoutGuide.heightAnchor),
            quickSelectStack.leadingAnchor.constraint(equalTo: quickSelectBar.contentLayoutGuide.leadingAnchor, constant: 16),
            quickSelectStack.trailingAnchor.constraint(equalTo: quickSelectBar.contentLayoutGuide.trailingAnchor, constant: -16),
            quickSelectStack.centerYAnchor.constraint(equalTo: quickSelectBar.frameLayoutGuide.centerYAnchor),
            quickSelectStack.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    private func configureQuickSelectPill(
        _ button: UIButton,
        title: String,
        tintColor: UIColor,
        accessibilityId: String,
        action: Selector
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setTitle(title, for: .normal)
        button.setTitleColor(tintColor, for: .normal)
        button.titleLabel?.font = UIFont.systemFont(ofSize: 11.5, weight: .semibold)
        button.backgroundColor = MarcoColors.subtleFill
        button.contentEdgeInsets = UIEdgeInsets(top: 4, left: 10, bottom: 4, right: 10)
        button.applyContinuousCorners(12)
        button.applyHairlineBorder()
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.accessibilityIdentifier = accessibilityId
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func setupBatchActionBar() {
        batchActionBar.translatesAutoresizingMaskIntoConstraints = false
        batchActionBar.accessibilityIdentifier = "marco.sitepicker.batch_bar"
        batchActionBar.layer.shadowColor = UIColor.black.cgColor
        batchActionBar.layer.shadowOpacity = 0.22
        batchActionBar.layer.shadowRadius = 14
        batchActionBar.layer.shadowOffset = CGSize(width: 0, height: 6)
        batchActionBar.isHidden = true
        batchActionBar.alpha = 0
        batchActionBar.transform = CGAffineTransform(translationX: 0, y: 92)
        view.addSubview(batchActionBar)

        batchCountLabel.translatesAutoresizingMaskIntoConstraints = false
        batchCountLabel.text = "已选 0 项"
        batchCountLabel.font = MarcoTypography.monospacedDigits(size: 13.5, weight: .semibold, textStyle: .footnote)
        batchCountLabel.textColor = MarcoColors.primaryText
        batchCountLabel.accessibilityIdentifier = "marco.sitepicker.batch_count_label"
        batchCountLabel.setContentCompressionResistancePriority(.required, for: .horizontal)

        configureBatchButton(
            batchEnableButton,
            title: "开启",
            titleColor: MarcoColors.accentTint,
            fillColor: MarcoColors.accentTint.withAlphaComponent(0.14),
            accessibilityId: "marco.sitepicker.batch_enable",
            action: #selector(handleBatchEnableTapped)
        )
        configureBatchButton(
            batchDisableButton,
            title: "关闭",
            titleColor: MarcoColors.primaryText,
            fillColor: MarcoColors.subtleFill,
            accessibilityId: "marco.sitepicker.batch_disable",
            action: #selector(handleBatchDisableTapped)
        )
        configureBatchButton(
            batchDeleteButton,
            title: "删除",
            titleColor: MarcoColors.destructive,
            fillColor: MarcoColors.destructive.withAlphaComponent(0.14),
            accessibilityId: "marco.sitepicker.batch_delete",
            action: #selector(handleBatchDeleteTapped)
        )

        let actionsStack = UIStackView(arrangedSubviews: [batchEnableButton, batchDisableButton, batchDeleteButton])
        actionsStack.translatesAutoresizingMaskIntoConstraints = false
        actionsStack.axis = .horizontal
        actionsStack.spacing = 8
        actionsStack.alignment = .center

        let content = batchActionBar.contentView
        content.addSubview(batchCountLabel)
        content.addSubview(actionsStack)

        NSLayoutConstraint.activate([
            batchCountLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            batchCountLabel.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            batchCountLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionsStack.leadingAnchor, constant: -10),

            actionsStack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            actionsStack.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        ])
    }

    private func configureBatchButton(
        _ button: UIButton,
        title: String,
        titleColor: UIColor,
        fillColor: UIColor,
        accessibilityId: String,
        action: Selector
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setTitle(title, for: .normal)
        button.setTitleColor(titleColor, for: .normal)
        button.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        button.backgroundColor = fillColor
        button.contentEdgeInsets = UIEdgeInsets(top: 7, left: 13, bottom: 7, right: 13)
        button.applyContinuousCorners(12)
        button.accessibilityIdentifier = accessibilityId
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        button.addTarget(self, action: action, for: .touchUpInside)
    }

    private func setMultiSelectMode(_ enabled: Bool, animated: Bool) {
        guard isMultiSelectMode != enabled else {
            updateBatchBarState()
            updateQuickSelectBarState()
            updateNavigationBarItems()
            return
        }
        isMultiSelectMode = enabled
        if !enabled {
            selectedRowIdentifiers.removeAll()
        }
        quickSelectBar.isHidden = !enabled
        quickSelectBarTopConstraint.constant = enabled ? 4 : 0
        quickSelectBarHeightConstraint.constant = enabled ? 32 : 0
        updateQuickSelectBarState()
        updateNavigationBarItems()
        updateBatchBarState()
        tableView.reloadData()

        let bottomInset: CGFloat = enabled ? 86 : 12
        tableView.contentInset.bottom = bottomInset
        tableView.verticalScrollIndicatorInsets.bottom = bottomInset

        let shouldAnimate = animated && !UIAccessibility.isReduceMotionEnabled
        if shouldAnimate {
            UIView.animate(withDuration: 0.24) {
                self.view.layoutIfNeeded()
            }
        } else {
            view.layoutIfNeeded()
        }
        if enabled {
            batchActionBar.isHidden = false
            if shouldAnimate {
                batchActionBar.alpha = 0
                batchActionBar.transform = CGAffineTransform(translationX: 0, y: 92)
                UIView.animate(
                    withDuration: 0.34,
                    delay: 0,
                    usingSpringWithDamping: 0.82,
                    initialSpringVelocity: 0.35,
                    options: [.beginFromCurrentState, .allowUserInteraction],
                    animations: {
                        self.batchActionBar.alpha = 1
                        self.batchActionBar.transform = .identity
                    }
                )
            } else {
                batchActionBar.alpha = 1
                batchActionBar.transform = .identity
            }
        } else {
            if shouldAnimate {
                UIView.animate(
                    withDuration: 0.22,
                    delay: 0,
                    options: [.beginFromCurrentState, .curveEaseIn],
                    animations: {
                        self.batchActionBar.alpha = 0
                        self.batchActionBar.transform = CGAffineTransform(translationX: 0, y: 92)
                    },
                    completion: { _ in
                        if !self.isMultiSelectMode {
                            self.batchActionBar.isHidden = true
                        }
                    }
                )
            } else {
                batchActionBar.alpha = 0
                batchActionBar.transform = CGAffineTransform(translationX: 0, y: 92)
                batchActionBar.isHidden = true
            }
        }
    }

    private func updateBatchBarState() {
        let count = selectedRowIdentifiers.count
        batchCountLabel.text = "已选 \(count) 项"
        let hasSelection = count > 0
        for button in [batchEnableButton, batchDisableButton, batchDeleteButton] {
            button.isEnabled = hasSelection
            button.alpha = hasSelection ? 1.0 : 0.42
        }
    }

    private func allVisibleRowIdentifiers() -> Set<String> {
        var ids = Set<String>()
        for section in sections {
            for item in section.items {
                ids.insert(item.batchRowIdentifier)
            }
        }
        return ids
    }

    private func resolveSelectedRowItems() -> [SiteRowItem] {
        var items: [SiteRowItem] = []
        for section in sections {
            for item in section.items where selectedRowIdentifiers.contains(item.batchRowIdentifier) {
                items.append(item)
            }
        }
        return items
    }

    private func enterMultiSelectWithInitialRow(_ rowIdentifier: String, animated: Bool = true) {
        selectedRowIdentifiers = [rowIdentifier]
        setMultiSelectMode(true, animated: animated)
    }

    private func handleLeadingCircleTapped(for item: SiteRowItem, animated: Bool = true) {
        let rowId = item.batchRowIdentifier
        if !isMultiSelectMode {
            enterMultiSelectWithInitialRow(rowId, animated: animated)
            return
        }
        if selectedRowIdentifiers.contains(rowId) {
            selectedRowIdentifiers.remove(rowId)
        } else {
            selectedRowIdentifiers.insert(rowId)
        }
        updateBatchBarState()
        updateNavigationBarItems()
        if let secIdx = sections.firstIndex(where: { section in
            section.items.contains { $0.batchRowIdentifier == rowId }
        }) {
            UIView.performWithoutAnimation {
                tableView.reloadSections(IndexSet(integer: secIdx), with: .none)
            }
        } else {
            tableView.reloadData()
        }
    }

    // MARK: - Removed Identity Matching

    private func normalizedRemovedSet() -> Set<String> {
        Set(
            store.storage.pickerRemovedSites()
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
        )
    }

    private func isSiteRemoved(_ site: CmsSite, in removedSet: Set<String>) -> Bool {
        guard !removedSet.isEmpty else { return false }
        let identities = IOSStorageManager.sitePickerIdentities(for: site)
        for id in identities where removedSet.contains(id) {
            return true
        }
        return false
    }

    private func isOwnerRemoved(_ owner: SiteOwnershipRecord, in removedSet: Set<String>) -> Bool {
        guard !removedSet.isEmpty else { return false }
        if removedSet.contains(owner.canonicalKey) || removedSet.contains(owner.rawKey) {
            return true
        }
        let scoped = owner.subscriptionId.isEmpty
            ? ""
            : CmsSite.canonicalScopedKey(rawKey: owner.rawKey, subscriptionId: owner.subscriptionId)
        let suffixed = owner.subscriptionId.isEmpty ? "" : "\(owner.rawKey)_\(owner.subscriptionId)"
        if !scoped.isEmpty && (removedSet.contains(scoped) || removedSet.contains(suffixed)) {
            return true
        }
        for key in removedSet where key.hasPrefix("[") {
            guard let data = key.data(using: .utf8),
                  let arr = (try? JSONSerialization.jsonObject(with: data)) as? [String],
                  arr.count == 3
            else { continue }
            let subId = arr[0]
            let siteKey = arr[1]
            let subOk = subId.isEmpty || subId == owner.subscriptionId
            let keyOk = siteKey == owner.canonicalKey
                || siteKey == owner.rawKey
                || (!suffixed.isEmpty && siteKey == suffixed)
            if subOk && keyOk {
                return true
            }
        }
        return false
    }

    private func computeRemovedSitesCount(inPrivacy: Bool, removedSet: Set<String>) -> Int {
        guard !removedSet.isEmpty else { return 0 }
        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            let demoMatched = SimulatorDemoFixtures.sites
                .filter { $0.isEffectivelyPrivate == inPrivacy && isSiteRemoved($0, in: removedSet) }
                .count
            return inPrivacy ? demoMatched : max(demoMatched, 1)
        }
        #endif
        var distinctRemovedOwners = Set<String>()
        for owner in store.config.siteOwners {
            guard owner.isEnabled, owner.isPrivate == inPrivacy else { continue }
            if isOwnerRemoved(owner, in: removedSet) {
                distinctRemovedOwners.insert(owner.canonicalKey)
            }
        }
        if !distinctRemovedOwners.isEmpty {
            return distinctRemovedOwners.count
        }
        let hasSpaceMatchingKey = removedSet.contains { store.config.isPrivateSiteKey($0) == inPrivacy }
        return hasSpaceMatchingKey ? 1 : 0
    }

    // MARK: - Data Computation

    private func resolveEnabledAndDisabledPools(
        inPrivacy: Bool,
        defaultGroupName: String
    ) -> (enabled: [CmsSite], disabled: [DisabledSiteEntry], removedCount: Int) {
        let overrides = store.storage.siteOverrides()
        let hiddenOverrides = overrides.filter { $0.value.hidden == true }
        let removedSet = normalizedRemovedSet()
        let removedCount = computeRemovedSitesCount(inPrivacy: inPrivacy, removedSet: removedSet)

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            let demoSites = SimulatorDemoFixtures.sites.filter { $0.isEffectivelyPrivate == inPrivacy }
            var enabledDemo: [CmsSite] = []
            var disabledDemo: [DisabledSiteEntry] = []
            for site in demoSites {
                if isSiteRemoved(site, in: removedSet) {
                    continue
                }
                if hiddenOverrides[site.key]?.hidden == true {
                    let grp = site.group.trimmingCharacters(in: .whitespacesAndNewlines)
                    disabledDemo.append(
                        DisabledSiteEntry(
                            key: site.key,
                            overrideKeys: [site.key],
                            name: site.name,
                            group: grp.isEmpty ? defaultGroupName : grp,
                            supported: site.supported,
                            unsupportedReason: site.unsupportedReason,
                            isPrivate: site.isEffectivelyPrivate
                        )
                    )
                } else {
                    enabledDemo.append(site)
                }
            }
            return (enabledDemo, disabledDemo, removedCount)
        }
        #endif

        let enabledSites = store.config.sites.filter { site in
            (site.isEffectivelyPrivate == inPrivacy) && !isSiteRemoved(site, in: removedSet)
        }

        guard !hiddenOverrides.isEmpty else {
            return (enabledSites, [], removedCount)
        }

        let enabledKeys = Set(store.config.sites.map(\.key))
        var disabledList: [DisabledSiteEntry] = []
        var seenDisabledKeys = Set<String>()
        var matchedOverrideKeys = Set<String>()

        for owner in store.config.siteOwners {
            guard owner.isEnabled,
                  owner.isPrivate == inPrivacy,
                  !enabledKeys.contains(owner.canonicalKey),
                  !isOwnerRemoved(owner, in: removedSet)
            else { continue }

            let matchingKeys = matchingHiddenKeys(for: owner, in: hiddenOverrides)
            guard !matchingKeys.isEmpty, seenDisabledKeys.insert(owner.canonicalKey).inserted else { continue }
            matchedOverrideKeys.formUnion(matchingKeys)

            let displayName = owner.siteName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? owner.rawKey
                : owner.siteName
            let displayGroup = owner.subscriptionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? defaultGroupName
                : owner.subscriptionName
            disabledList.append(
                DisabledSiteEntry(
                    key: owner.canonicalKey,
                    overrideKeys: matchingKeys,
                    name: displayName,
                    group: displayGroup,
                    supported: owner.isSupported,
                    unsupportedReason: owner.unsupportedReason,
                    isPrivate: owner.isPrivate
                )
            )
        }

        for (rawKey, ov) in hiddenOverrides where !matchedOverrideKeys.contains(rawKey) {
            let cleanKey = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !removedSet.contains(cleanKey) else { continue }
            let isPriv = (ov.isPrivate == true) || store.config.isPrivateSiteKey(rawKey)
            guard isPriv == inPrivacy else { continue }
            guard seenDisabledKeys.insert(rawKey).inserted else { continue }
            let name = (ov.name?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? ov.name!
                : rawKey
            let grp = (ov.group?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? ov.group!
                : defaultGroupName
            disabledList.append(
                DisabledSiteEntry(
                    key: rawKey,
                    overrideKeys: [rawKey],
                    name: name,
                    group: grp,
                    supported: true,
                    unsupportedReason: "",
                    isPrivate: isPriv
                )
            )
        }

        return (enabledSites, disabledList, removedCount)
    }

    private func matchingHiddenKeys(
        for owner: SiteOwnershipRecord,
        in hiddenOverrides: [String: SiteOverride]
    ) -> [String] {
        var matches: [String] = []
        let scoped = owner.subscriptionId.isEmpty
            ? ""
            : CmsSite.canonicalScopedKey(rawKey: owner.rawKey, subscriptionId: owner.subscriptionId)
        let suffixed = owner.subscriptionId.isEmpty ? "" : "\(owner.rawKey)_\(owner.subscriptionId)"

        for key in hiddenOverrides.keys {
            let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
            if clean == owner.canonicalKey || clean == owner.rawKey {
                matches.append(key)
                continue
            }
            if !scoped.isEmpty && (clean == scoped || clean == suffixed) {
                matches.append(key)
                continue
            }
            if clean.hasPrefix("["),
               let data = clean.data(using: .utf8),
               let arr = (try? JSONSerialization.jsonObject(with: data)) as? [String],
               arr.count == 3
            {
                let subId = arr[0]
                let siteKey = arr[1]
                let subOk = subId.isEmpty || subId == owner.subscriptionId
                let keyOk = siteKey == owner.canonicalKey
                    || siteKey == owner.rawKey
                    || (!suffixed.isEmpty && siteKey == suffixed)
                if subOk && keyOk {
                    matches.append(key)
                }
            }
        }
        return matches
    }

    private func rebuildData() {
        let inPrivacy = store.isPrivacySpaceUnlocked
        let defaultGroupName = inPrivacy ? "隐私分组" : "默认分组"
        let activeKey = store.activeSite?.key ?? ""
        let pools = resolveEnabledAndDisabledPools(inPrivacy: inPrivacy, defaultGroupName: defaultGroupName)
        let rawPool = pools.enabled
        let allDisabled = pools.disabled
        currentRemovedCount = pools.removedCount
        hasNoSourcesInCurrentSpace = rawPool.isEmpty && allDisabled.isEmpty

        let hasRegularSites = rawPool.contains { !$0.isPickerHiddenUtilitySite && !$0.isBannerNoticeSite }
        let hiddenUtilityCount = rawPool.filter { $0.isPickerHiddenUtilitySite || $0.isBannerNoticeSite }.count

        let visiblePool: [CmsSite]
        if showHiddenUtilitySites || !hasRegularSites {
            visiblePool = rawPool
        } else {
            visiblePool = rawPool.filter { site in
                site.key == activeKey || (!site.isPickerHiddenUtilitySite && !site.isBannerNoticeSite)
            }
        }

        let disabledTitle = allDisabled.isEmpty ? "已停用" : "已停用 (\(allDisabled.count))"
        statusSegmentedControl.setTitle("全部", forSegmentAt: StatusFilter.all.rawValue)
        statusSegmentedControl.setTitle("已启用", forSegmentAt: StatusFilter.enabled.rawValue)
        statusSegmentedControl.setTitle(disabledTitle, forSegmentAt: StatusFilter.disabled.rawValue)

        let hideEnabledControls = (statusFilter == .disabled)
        let hasRemovedToRestore = currentRemovedCount > 0
        onlyAvailableLabel.isHidden = hideEnabledControls
        onlyAvailableSwitch.isHidden = hideEnabledControls
        restoreRemovedButton.isHidden = !hasRemovedToRestore
        if hasRemovedToRestore {
            restoreRemovedButton.setTitle("恢复已删 (\(currentRemovedCount))", for: .normal)
        }
        utilityToggleButton.isHidden = hideEnabledControls || (hiddenUtilityCount == 0)
        utilityToggleButton.setTitle(
            showHiddenUtilitySites ? "隐藏公告/工具源 (\(hiddenUtilityCount))" : "显示公告/工具源 (\(hiddenUtilityCount))",
            for: .normal
        )

        let hideHealthActionBar = hideEnabledControls && !isProbing
        healthActionBar.isHidden = hideHealthActionBar
        healthActionBarTopConstraint.constant = hideHealthActionBar ? 0 : 6
        healthActionBarHeightConstraint.constant = hideHealthActionBar ? 0 : 36

        let hideControlBar = hideEnabledControls && !hasRemovedToRestore
        controlBar.isHidden = hideControlBar
        controlBarTopConstraint.constant = hideControlBar ? 0 : 6
        controlBarHeightConstraint.constant = hideControlBar ? 0 : 34

        groupCollectionView.isHidden = hideEnabledControls
        groupCollectionTopConstraint.constant = hideEnabledControls ? 0 : 4
        groupCollectionHeightConstraint.constant = hideEnabledControls ? 0 : 34

        // Compute groups
        var countsByGroup: [String: Int] = ["全部": visiblePool.count]
        var orderedGroups: [String] = ["全部"]
        for site in visiblePool {
            let grp = site.group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? defaultGroupName
                : site.group.trimmingCharacters(in: .whitespacesAndNewlines)
            if countsByGroup[grp] == nil {
                orderedGroups.append(grp)
            }
            countsByGroup[grp, default: 0] += 1
        }
        if !orderedGroups.contains(selectedGroup) {
            selectedGroup = "全部"
        }
        groupTitles = orderedGroups.map { ($0, countsByGroup[$0] ?? 0) }

        // Pinned keys from storage.pickerSiteOrder()
        let storedOrder = store.storage.pickerSiteOrder()
        pinnedKeySet = Set(storedOrder)

        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        var nextSections: [SiteSection] = []

        if statusFilter != .disabled {
            let filtered = visiblePool.filter { site in
                if onlyAbnormalFilter && !isSiteAbnormal(site) { return false }
                if onlyAvailable && isSiteAbnormal(site) { return false }
                let grp = site.group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? defaultGroupName
                    : site.group.trimmingCharacters(in: .whitespacesAndNewlines)
                if selectedGroup != "全部" && grp != selectedGroup { return false }
                guard !query.isEmpty else { return true }
                let badgeTitle = SiteCapabilityBadge.resolve(for: site).title.lowercased()
                return site.name.lowercased().contains(query)
                    || grp.lowercased().contains(query)
                    || site.api.lowercased().contains(query)
                    || badgeTitle.contains(query)
            }

            var pinnedSites: [CmsSite] = []
            var availableByGroup: [String: [CmsSite]] = [:]
            var availableGroupOrder: [String] = []
            var restrictedSites: [CmsSite] = []

            for site in filtered {
                if pinnedKeySet.contains(site.key) {
                    pinnedSites.append(site)
                    continue
                }
                if !site.supported {
                    restrictedSites.append(site)
                    continue
                }
                let grp = site.group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? defaultGroupName
                    : site.group.trimmingCharacters(in: .whitespacesAndNewlines)
                if availableByGroup[grp] == nil {
                    availableGroupOrder.append(grp)
                }
                availableByGroup[grp, default: []].append(site)
            }

            let orderIndex = Dictionary(uniqueKeysWithValues: storedOrder.enumerated().map { ($1, $0) })
            pinnedSites.sort { (orderIndex[$0.key] ?? Int.max) < (orderIndex[$1.key] ?? Int.max) }

            if !pinnedSites.isEmpty {
                nextSections.append(
                    SiteSection(
                        title: "已置顶 (\(pinnedSites.count))",
                        items: pinnedSites.map { .enabled($0) }
                    )
                )
            }
            for grp in availableGroupOrder {
                if let list = availableByGroup[grp], !list.isEmpty {
                    nextSections.append(
                        SiteSection(
                            title: "\(grp) (\(list.count))",
                            items: list.map { .enabled($0) }
                        )
                    )
                }
            }
            if !restrictedSites.isEmpty {
                nextSections.append(
                    SiteSection(
                        title: "受限 / 待适配 (\(restrictedSites.count))",
                        items: restrictedSites.map { .enabled($0) }
                    )
                )
            }
        }

        if statusFilter != .enabled && !onlyAbnormalFilter {
            let filteredDisabled = allDisabled.filter { entry in
                guard !query.isEmpty else { return true }
                return entry.name.lowercased().contains(query)
                    || entry.group.lowercased().contains(query)
                    || entry.key.lowercased().contains(query)
            }
            if !filteredDisabled.isEmpty {
                nextSections.append(
                    SiteSection(
                        title: "已停用站点 (\(filteredDisabled.count))",
                        items: filteredDisabled.map { .disabled($0) }
                    )
                )
            }
        }

        sections = nextSections

        if isMultiSelectMode {
            let validIds = allVisibleRowIdentifiers()
            selectedRowIdentifiers.formIntersection(validIds)
            updateBatchBarState()
        }
        updateHealthActionBarState()
        updateQuickSelectBarState()
        updateNavigationBarItems()

        groupCollectionView.reloadData()
        tableView.reloadData()
        updateEmptyState()
    }

    private func updateEmptyState() {
        guard sections.isEmpty else {
            tableView.backgroundView = nil
            return
        }

        let inPrivacy = store.isPrivacySpaceUnlocked
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        if inPrivacy
            && hasNoSourcesInCurrentSpace
            && trimmedQuery.isEmpty
            && !onlyAbnormalFilter
            && !onlyAvailable
            && statusFilter != .disabled
            && currentRemovedCount == 0
        {
            tableView.backgroundView = makePrivacyEmptyGuidanceView()
            return
        }

        let container = UIView()
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        if !trimmedQuery.isEmpty {
            label.text = "未找到匹配「\(searchQuery)」的片源"
        } else if onlyAbnormalFilter {
            label.text = "当前暂无异常或受限片源，全部已启用片源状态正常"
        } else if onlyAvailable {
            label.text = "当前筛选条件下暂无可用片源，可关闭「仅看可用」查看全部"
        } else if statusFilter == .disabled {
            label.text = "暂无已停用的片源站点"
        } else if currentRemovedCount > 0 {
            label.text = "当前片源已隐藏或删除，点击上方「恢复已删」可立即恢复"
        } else {
            label.text = "暂无可切换片源，请先导入订阅配置"
        }
        label.font = MarcoTypography.body
        label.textColor = MarcoColors.secondaryText
        label.textAlignment = .center
        label.numberOfLines = 0
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -24),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 28),
            label.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -28),
        ])
        tableView.backgroundView = container
    }

    private func makePrivacyEmptyGuidanceView() -> UIView {
        let container = UIView()

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .vertical
        stack.spacing = 14
        stack.alignment = .center
        container.addSubview(stack)

        let badgeBg = UIView()
        badgeBg.translatesAutoresizingMaskIntoConstraints = false
        badgeBg.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.16)
        badgeBg.applyContinuousCorners(24)

        let lockIcon = UIImageView(
            image: MarcoSymbols.image("lock.fill", pointSize: 22, weight: .semibold, hierarchicalColor: MarcoColors.ratingGold)
        )
        lockIcon.translatesAutoresizingMaskIntoConstraints = false
        lockIcon.contentMode = .scaleAspectFit
        badgeBg.addSubview(lockIcon)

        let descLabel = UILabel()
        descLabel.translatesAutoresizingMaskIntoConstraints = false
        descLabel.text = "隐私空间暂无专属片源\n可单独添加仅存于隐私空间的片源，或一键读取外部空间设置"
        descLabel.font = MarcoTypography.body
        descLabel.textColor = MarcoColors.secondaryText
        descLabel.textAlignment = .center
        descLabel.numberOfLines = 0

        let addPrivateButton = MarcoPrimaryButton(title: "+ 添加隐私专属片源")
        addPrivateButton.accessibilityIdentifier = "marco.privacy.add_private_source_button"
        addPrivateButton.addTarget(self, action: #selector(handlePrivacyAddPrivateSource), for: .touchUpInside)

        let importOuterButton = MarcoSecondaryGlassButton(
            title: "一键读取外部空间设置",
            symbolName: "square.and.arrow.down"
        )
        importOuterButton.accessibilityIdentifier = "marco.privacy.import_outer_settings_button"
        importOuterButton.addTarget(self, action: #selector(handleImportOuterSettingsTapped(_:)), for: .touchUpInside)

        let buttonStack = UIStackView(arrangedSubviews: [addPrivateButton, importOuterButton])
        buttonStack.translatesAutoresizingMaskIntoConstraints = false
        buttonStack.axis = .vertical
        buttonStack.spacing = 10
        buttonStack.alignment = .center

        stack.addArrangedSubview(badgeBg)
        stack.addArrangedSubview(descLabel)
        stack.addArrangedSubview(buttonStack)

        NSLayoutConstraint.activate([
            badgeBg.widthAnchor.constraint(equalToConstant: 48),
            badgeBg.heightAnchor.constraint(equalToConstant: 48),
            lockIcon.centerXAnchor.constraint(equalTo: badgeBg.centerXAnchor),
            lockIcon.centerYAnchor.constraint(equalTo: badgeBg.centerYAnchor),
            lockIcon.widthAnchor.constraint(equalToConstant: 24),
            lockIcon.heightAnchor.constraint(equalToConstant: 24),

            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor, constant: -16),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -24),
        ])

        return container
    }

    // MARK: - Pinning, Enable/Disable & Batch Mutations

    private func togglePin(for site: CmsSite) {
        var order = store.storage.pickerSiteOrder()
        if let idx = order.firstIndex(of: site.key) {
            order.remove(at: idx)
        } else {
            order.insert(site.key, at: 0)
        }
        store.storage.savePickerSiteOrder(order)
        store.reloadConfig()
        rebuildData()
    }

    private func setPreferredSite(_ site: CmsSite) {
        store.storage.updatePreferences { prefs in
            prefs.preferredSiteKey = site.key
        }
        MarcoHaptics.success()
    }

    private func applyDisabledOverride(for site: CmsSite, into overrides: inout [String: SiteOverride]) {
        var ov = overrides[site.key] ?? SiteOverride()
        ov.hidden = true
        if (ov.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            ov.name = site.name
        }
        if (ov.group ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmedGroup = site.group.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedGroup.isEmpty {
                ov.group = trimmedGroup
            }
        }
        if ov.isPrivate == nil {
            ov.isPrivate = site.isEffectivelyPrivate
        }
        overrides[site.key] = ov
    }

    private func disableSite(_ site: CmsSite) {
        let prevActiveKey = store.activeSite?.key
        var overrides = store.storage.siteOverrides()
        applyDisabledOverride(for: site, into: &overrides)
        store.storage.saveSiteOverrides(overrides)
        store.reloadConfig()
        if prevActiveKey != store.activeSite?.key {
            NotificationCenter.default.post(name: .marcoSiteDidChange, object: store)
        }
        rebuildData()
    }

    private func clearHiddenOverride(keys: Set<String>, in overrides: inout [String: SiteOverride]) {
        for key in keys {
            if var ov = overrides[key] {
                ov.hidden = nil
                if ov.isEmpty {
                    overrides.removeValue(forKey: key)
                } else {
                    overrides[key] = ov
                }
            }
        }
    }

    private func enableDisabledSite(_ entry: DisabledSiteEntry) {
        var overrides = store.storage.siteOverrides()
        var keysToClear = Set(entry.overrideKeys)
        keysToClear.insert(entry.key)
        clearHiddenOverride(keys: keysToClear, in: &overrides)
        store.storage.saveSiteOverrides(overrides)
        store.reloadConfig()
        rebuildData()
        MarcoHaptics.success()
    }

    private func performBatchEnable() {
        let selectedItems = resolveSelectedRowItems()
        guard !selectedItems.isEmpty else { return }
        var overrides = store.storage.siteOverrides()
        var keysToClear = Set<String>()
        for item in selectedItems {
            switch item {
            case .disabled(let entry):
                keysToClear.insert(entry.key)
                keysToClear.formUnion(entry.overrideKeys)
            case .enabled(let site):
                keysToClear.formUnion(IOSStorageManager.sitePickerIdentities(for: site))
            }
        }
        clearHiddenOverride(keys: keysToClear, in: &overrides)
        store.storage.saveSiteOverrides(overrides)
        selectedRowIdentifiers.removeAll()
        store.reloadConfig()
        rebuildData()
        MarcoHaptics.success()
    }

    private func performBatchDisable() {
        let selectedItems = resolveSelectedRowItems()
        guard !selectedItems.isEmpty else { return }
        let prevActiveKey = store.activeSite?.key
        var overrides = store.storage.siteOverrides()
        for item in selectedItems {
            if case .enabled(let site) = item {
                applyDisabledOverride(for: site, into: &overrides)
            }
        }
        store.storage.saveSiteOverrides(overrides)
        selectedRowIdentifiers.removeAll()
        store.reloadConfig()
        if prevActiveKey != store.activeSite?.key {
            NotificationCenter.default.post(name: .marcoSiteDidChange, object: store)
        }
        rebuildData()
        MarcoHaptics.success()
    }

    private func identityKeysToRemove(for item: SiteRowItem) -> [String] {
        var keys: [String] = []
        var seen = Set<String>()
        func add(_ value: String) {
            let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !clean.isEmpty, seen.insert(clean).inserted {
                keys.append(clean)
            }
        }

        switch item {
        case .enabled(let site):
            for id in IOSStorageManager.sitePickerIdentities(for: site) {
                add(id)
            }
        case .disabled(let entry):
            add(entry.key)
            for ovKey in entry.overrideKeys {
                add(ovKey)
            }
            for owner in store.config.siteOwners {
                let matchesOwner = owner.canonicalKey == entry.key
                    || owner.rawKey == entry.key
                    || entry.overrideKeys.contains(owner.canonicalKey)
                    || entry.overrideKeys.contains(owner.rawKey)
                guard matchesOwner else { continue }
                add(owner.canonicalKey)
                add(owner.rawKey)
                if !owner.subscriptionId.isEmpty {
                    add("\(owner.rawKey)_\(owner.subscriptionId)")
                    add(CmsSite.canonicalScopedKey(rawKey: owner.rawKey, subscriptionId: owner.subscriptionId))
                }
            }
            #if DEBUG || targetEnvironment(simulator)
            if store.isSimulatorDemoMode,
               let demoSite = SimulatorDemoFixtures.sites.first(where: { $0.key == entry.key })
            {
                for id in IOSStorageManager.sitePickerIdentities(for: demoSite) {
                    add(id)
                }
            }
            #endif
        }
        return keys
    }

    private func performDelete(items: [SiteRowItem]) {
        guard !items.isEmpty else { return }
        let prevActiveKey = store.activeSite?.key

        var removed = store.storage.pickerRemovedSites()
        var removedSet = Set(removed)
        var overrides = store.storage.siteOverrides()
        var order = store.storage.pickerSiteOrder()
        var purgedKeys = Set<String>()

        for item in items {
            let keys = identityKeysToRemove(for: item)
            for key in keys {
                purgedKeys.insert(key)
                if removedSet.insert(key).inserted {
                    removed.append(key)
                }
            }
        }

        for key in purgedKeys {
            overrides.removeValue(forKey: key)
        }
        order.removeAll { purgedKeys.contains($0.trimmingCharacters(in: .whitespacesAndNewlines)) }

        store.storage.savePickerRemovedSites(removed)
        store.storage.saveSiteOverrides(overrides)
        store.storage.savePickerSiteOrder(order)

        selectedRowIdentifiers.removeAll()
        store.reloadConfig()
        if prevActiveKey != store.activeSite?.key {
            NotificationCenter.default.post(name: .marcoSiteDidChange, object: store)
        }
        rebuildData()
        MarcoHaptics.success()
    }

    private func confirmAndPerformBatchDelete() {
        let selectedItems = resolveSelectedRowItems()
        guard !selectedItems.isEmpty else { return }
        let alert = UIAlertController(
            title: "确定删除已选的 \(selectedItems.count) 条片源线路？",
            message: "删除后将隐藏该片源，可随时在顶部点击「恢复已删」全部还原。",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "删除", style: .destructive) { [weak self] _ in
            self?.performDelete(items: selectedItems)
        })
        present(alert, animated: true)
    }

    private func restoreRemovedSites() {
        store.storage.savePickerRemovedSites([])
        store.reloadConfig()
        rebuildData()
        MarcoHaptics.success()
    }

    private func toggleSelection(forSection sectionIndex: Int) {
        guard sectionIndex >= 0, sectionIndex < sections.count else { return }
        let sectionIds = Set(sections[sectionIndex].items.map(\.batchRowIdentifier))
        guard !sectionIds.isEmpty else { return }
        if sectionIds.isSubset(of: selectedRowIdentifiers) {
            selectedRowIdentifiers.subtract(sectionIds)
        } else {
            selectedRowIdentifiers.formUnion(sectionIds)
        }
        updateBatchBarState()
        updateNavigationBarItems()
        tableView.reloadSections(IndexSet(integer: sectionIndex), with: .none)
    }

    // MARK: - Health Probe, Abnormal Filter, One-Click Clean & Quick-Select

    private func currentEnabledSitesForHealthActions() -> [CmsSite] {
        let inPrivacy = store.isPrivacySpaceUnlocked
        let defaultGroupName = inPrivacy ? "隐私分组" : "默认分组"
        let pools = resolveEnabledAndDisabledPools(inPrivacy: inPrivacy, defaultGroupName: defaultGroupName)
        return pools.enabled
    }

    private func currentEnabledProbeTargets() -> [CmsSite] {
        let rawPool = currentEnabledSitesForHealthActions()
        let activeKey = store.activeSite?.key ?? ""
        let hasRegularSites = rawPool.contains { !$0.isPickerHiddenUtilitySite && !$0.isBannerNoticeSite }
        if showHiddenUtilitySites || !hasRegularSites {
            return rawPool
        }
        return rawPool.filter { site in
            site.key == activeKey || (!site.isPickerHiddenUtilitySite && !site.isBannerNoticeSite)
        }
    }

    private func isSiteAbnormal(_ site: CmsSite) -> Bool {
        if let status = healthResultsBySiteKey[site.key]?.status {
            switch status {
            case .unreachable, .parseFailed, .empty, .unsupported:
                return true
            case .healthy, .slow:
                return false
            }
        }
        return !site.supported
    }

    private func abnormalSitesCount() -> Int {
        currentEnabledProbeTargets().filter { isSiteAbnormal($0) }.count
    }

    @discardableResult
    private func toggleAbnormalFilter(animated: Bool = true) -> Bool {
        onlyAbnormalFilter.toggle()
        if onlyAbnormalFilter {
            if onlyAvailable {
                onlyAvailable = false
                onlyAvailableSwitch.setOn(false, animated: animated)
            }
            if statusFilter == .disabled {
                statusFilter = .all
                statusSegmentedControl.selectedSegmentIndex = StatusFilter.all.rawValue
            }
            selectedGroup = "全部"
        }
        rebuildData()
        return onlyAbnormalFilter
    }

    private func cleanableFailureSites() -> [CmsSite] {
        currentEnabledSitesForHealthActions().filter { site in
            healthResultsBySiteKey[site.key]?.status.isCleanableFailure == true
        }
    }

    private func updateHealthActionBarState() {
        let enabledSites = currentEnabledSitesForHealthActions()
        var probedCount = 0
        var healthyCount = 0
        var issueCount = 0
        var cleanableCount = 0

        for site in enabledSites {
            guard let res = healthResultsBySiteKey[site.key] else { continue }
            probedCount += 1
            if res.status.isHealthyOrSlow {
                healthyCount += 1
            } else {
                issueCount += 1
            }
            if res.status.isCleanableFailure {
                cleanableCount += 1
            }
        }

        if isProbing {
            verifyAllButton.setTitle("停止核验", for: .normal)
            verifyAllButton.setImage(
                MarcoSymbols.image("stop.circle", pointSize: 12.5, weight: .semibold, hierarchicalColor: MarcoColors.destructive),
                for: .normal
            )
            verifyAllButton.tintColor = MarcoColors.destructive
            verifyAllButton.setTitleColor(MarcoColors.destructive, for: .normal)
            verifyAllButton.backgroundColor = MarcoColors.destructive.withAlphaComponent(0.14)
            healthSummaryLabel.text = ""
            healthSummaryLabel.isHidden = true
        } else {
            verifyAllButton.setTitle("一键核验", for: .normal)
            verifyAllButton.setImage(
                MarcoSymbols.image("checkmark.shield", pointSize: 12.5, weight: .semibold, hierarchicalColor: MarcoColors.accentTint),
                for: .normal
            )
            verifyAllButton.tintColor = MarcoColors.accentTint
            verifyAllButton.setTitleColor(MarcoColors.accentTint, for: .normal)
            verifyAllButton.backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.14)
            let summary = probedCount > 0 ? "可用 \(healthyCount) · 异常 \(issueCount)" : ""
            healthSummaryLabel.text = summary
            healthSummaryLabel.isHidden = summary.isEmpty
        }

        let abnormalCount = abnormalSitesCount()
        let abnormalTitle = abnormalCount > 0 ? "仅看异常 (\(abnormalCount))" : "仅看异常"
        abnormalFilterButton.setTitle(abnormalTitle, for: .normal)
        if onlyAbnormalFilter {
            abnormalFilterButton.setImage(
                MarcoSymbols.image("exclamationmark.triangle.fill", pointSize: 12, weight: .semibold, hierarchicalColor: .white),
                for: .normal
            )
            abnormalFilterButton.tintColor = .white
            abnormalFilterButton.setTitleColor(.white, for: .normal)
            abnormalFilterButton.backgroundColor = MarcoColors.destructive
        } else {
            let tint = abnormalCount > 0 ? UIColor.systemOrange : MarcoColors.secondaryText
            abnormalFilterButton.setImage(
                MarcoSymbols.image("exclamationmark.triangle.fill", pointSize: 12, weight: .semibold, hierarchicalColor: tint),
                for: .normal
            )
            abnormalFilterButton.tintColor = tint
            abnormalFilterButton.setTitleColor(tint, for: .normal)
            abnormalFilterButton.backgroundColor = abnormalCount > 0
                ? UIColor.systemOrange.withAlphaComponent(0.14)
                : MarcoColors.subtleFill
        }

        let cleanTitle = cleanableCount > 0 ? "一键清理 (\(cleanableCount))" : "一键清理"
        oneClickCleanButton.setTitle(cleanTitle, for: .normal)
        oneClickCleanButton.isEnabled = !isProbing
        oneClickCleanButton.alpha = isProbing ? 0.50 : 1.0
    }

    private func updateProbeBannerState(animated: Bool) {
        let shouldShow = isProbing
        probeBanner.isHidden = !shouldShow
        probeBannerTopConstraint.constant = shouldShow ? 6 : 0
        probeBannerHeightConstraint.constant = shouldShow ? 52 : 0

        if let progress = probeProgress {
            probeStatusLabel.text = "正在核验 \(progress.completed)/\(progress.total) · 可用 \(progress.healthyCount) · 异常 \(progress.issueCount)"
            probeProgressView.setProgress(Float(progress.fraction), animated: animated)
        } else {
            probeStatusLabel.text = "正在准备片源核验…"
            probeProgressView.setProgress(0, animated: false)
        }

        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.22) {
                self.view.layoutIfNeeded()
            }
        } else {
            view.layoutIfNeeded()
        }
    }

    private func refreshVisibleRow(forSiteKey siteKey: String) {
        guard let visiblePaths = tableView.indexPathsForVisibleRows, !visiblePaths.isEmpty else { return }
        for ip in visiblePaths {
            guard ip.section < sections.count, ip.row < sections[ip.section].items.count else { continue }
            if case .enabled(let site) = sections[ip.section].items[ip.row], site.key == siteKey {
                UIView.performWithoutAnimation {
                    tableView.reloadRows(at: [ip], with: .none)
                }
                return
            }
        }
    }

    private func cancelActiveProbe(updateUI: Bool) {
        probeRunID &+= 1
        probeTask?.cancel()
        probeTask = nil
        isProbing = false
        probeProgress = nil
        if updateUI && isViewLoaded {
            updateProbeBannerState(animated: false)
            updateHealthActionBarState()
            updateQuickSelectBarState()
        }
    }

    private func startHealthProbe(handler: SourceHealthProbeService.SiteProbeHandler? = nil) {
        if isProbing {
            cancelActiveProbe(updateUI: true)
            return
        }
        let targets = currentEnabledProbeTargets()
        guard !targets.isEmpty else { return }

        MarcoHaptics.selection()
        probeTask?.cancel()
        probeTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            await self.runProbeAndWait(handler: handler)
        }
    }

    @MainActor
    private func runProbeAndWait(handler: SourceHealthProbeService.SiteProbeHandler?) async {
        let targets = currentEnabledProbeTargets()
        guard !targets.isEmpty else { return }

        probeRunID &+= 1
        let currentRunID = probeRunID
        isProbing = true
        probeProgress = SiteHealthProbeProgress(
            completed: 0,
            total: targets.count,
            healthyCount: 0,
            issueCount: 0,
            latestResult: nil
        )
        updateHealthActionBarState()
        updateProbeBannerState(animated: viewIfLoaded?.window != nil)

        let results = await probeService.probeSites(
            sites: targets,
            persistResults: true,
            customHandler: handler
        ) { [weak self] progress in
            Task { @MainActor [weak self] in
                guard let self = self, self.probeRunID == currentRunID else { return }
                if let latest = progress.latestResult {
                    self.healthResultsBySiteKey[latest.siteKey] = latest
                    self.refreshVisibleRow(forSiteKey: latest.siteKey)
                }
                if progress.completed >= (self.probeProgress?.completed ?? 0) {
                    self.probeProgress = progress
                    self.probeStatusLabel.text = "正在核验 \(progress.completed)/\(progress.total) · 可用 \(progress.healthyCount) · 异常 \(progress.issueCount)"
                    self.probeProgressView.setProgress(Float(progress.fraction), animated: true)
                }
                self.updateHealthActionBarState()
                self.updateQuickSelectBarState()
            }
        }

        guard probeRunID == currentRunID else { return }
        for (key, value) in results {
            healthResultsBySiteKey[key] = value
        }
        isProbing = false
        probeTask = nil
        probeProgress = nil
        updateProbeBannerState(animated: viewIfLoaded?.window != nil)
        rebuildData()
        MarcoHaptics.success()
    }

    private func reprobeSingleSite(_ site: CmsSite) {
        MarcoHaptics.selection()
        singleProbeTask?.cancel()
        let service = probeService
        singleProbeTask = Task { @MainActor [weak self] in
            let results = await service.probeSites(
                sites: [site],
                maxConcurrency: 1,
                persistResults: true
            )
            guard !Task.isCancelled, let self = self else { return }
            for (key, value) in results {
                self.healthResultsBySiteKey[key] = value
            }
            self.singleProbeTask = nil
            self.rebuildData()
            MarcoHaptics.success()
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
                    self?.reprobeSingleSite(site)
                }
            }
        }
    }

    private func statusSummaryText(for site: CmsSite) -> String {
        if !site.supported {
            let reason = site.unsupportedReason.trimmingCharacters(in: .whitespacesAndNewlines)
            return reason.isEmpty ? "当前端暂不支持" : "受限：\(reason)"
        }
        if let health = healthResultsBySiteKey[site.key] {
            switch health.status {
            case .healthy(let ms, let count):
                return "正常（\(max(1, ms))ms，\(count) 条影片）"
            case .slow(let ms, let count):
                return "较慢（\(max(1, ms))ms，\(count) 条影片）"
            case .empty(let ms):
                return "空源（\(max(1, ms))ms，首页/搜索无内容）"
            case .parseFailed(let reason):
                let clean = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? "解析异常" : "解析异常：\(clean)"
            case .unreachable(let reason):
                let clean = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? "失效" : "失效：\(clean)"
            case .unsupported(let reason):
                let clean = reason.trimmingCharacters(in: .whitespacesAndNewlines)
                return clean.isEmpty ? "受限" : "受限：\(clean)"
            }
        }
        return "未核验"
    }

    private func copySiteInfoToPasteboard(_ site: CmsSite) {
        let statusSummary = statusSummaryText(for: site)
        let info = "名称：\(site.name)\nKey：\(site.key)\nAPI：\(site.api)\n状态：\(statusSummary)"
        UIPasteboard.general.string = info
        MarcoHaptics.success()
        showInlineFeedbackToast("已复制「\(site.name)」接口信息")
    }

    private func showInlineFeedbackToast(_ message: String) {
        guard isViewLoaded else { return }
        toastDismissTask?.cancel()
        view.subviews.filter { $0.accessibilityIdentifier == "marco.sitepicker.inline_toast" }.forEach {
            $0.removeFromSuperview()
        }

        let toast = MarcoGlassSurfaceView(style: .capsule, isInteractive: false)
        toast.translatesAutoresizingMaskIntoConstraints = false
        toast.accessibilityIdentifier = "marco.sitepicker.inline_toast"
        toast.isUserInteractionEnabled = false
        toast.alpha = 0

        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.text = message
        lbl.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        lbl.textColor = MarcoColors.primaryText
        lbl.numberOfLines = 1
        toast.contentView.addSubview(lbl)
        view.addSubview(toast)

        NSLayoutConstraint.activate([
            lbl.topAnchor.constraint(equalTo: toast.contentView.topAnchor, constant: 8),
            lbl.bottomAnchor.constraint(equalTo: toast.contentView.bottomAnchor, constant: -8),
            lbl.leadingAnchor.constraint(equalTo: toast.contentView.leadingAnchor, constant: 14),
            lbl.trailingAnchor.constraint(equalTo: toast.contentView.trailingAnchor, constant: -14),

            toast.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            toast.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -18),
            toast.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 20),
            toast.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
        ])

        UIView.animate(withDuration: 0.2) {
            toast.alpha = 1
        }
        toastDismissTask = Task { @MainActor [weak toast] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled, let toast = toast else { return }
            UIView.animate(withDuration: 0.22, animations: {
                toast.alpha = 0
            }, completion: { _ in
                toast.removeFromSuperview()
            })
        }
    }

    private func updateQuickSelectBarState() {
        var deadCount = 0
        var emptyCount = 0
        var restrictedCount = 0
        var slowCount = 0

        for section in sections {
            for item in section.items {
                switch item {
                case .enabled(let site):
                    if !site.supported {
                        restrictedCount += 1
                    }
                    if let status = healthResultsBySiteKey[site.key]?.status {
                        if status.isDeadOrParseFailed { deadCount += 1 }
                        if status.isEmpty { emptyCount += 1 }
                        if status.isSlow { slowCount += 1 }
                    }
                case .disabled(let entry):
                    if !entry.supported {
                        restrictedCount += 1
                    }
                }
            }
        }

        quickSelectDeadButton.setTitle(deadCount > 0 ? "选失效 (\(deadCount))" : "选失效", for: .normal)
        quickSelectEmptyButton.setTitle(emptyCount > 0 ? "选空源 (\(emptyCount))" : "选空源", for: .normal)
        quickSelectRestrictedButton.setTitle(restrictedCount > 0 ? "选受限 (\(restrictedCount))" : "选受限", for: .normal)
        quickSelectSlowButton.setTitle(slowCount > 0 ? "选慢源 (\(slowCount))" : "选慢源", for: .normal)
        quickSelectInvertButton.setTitle("反选", for: .normal)
    }

    private func applyQuickSelect(_ kind: String) {
        let normalized = kind.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if normalized == "invert" {
            let allVisible = allVisibleRowIdentifiers()
            selectedRowIdentifiers = allVisible.subtracting(selectedRowIdentifiers)
        } else {
            var matched = Set<String>()
            for section in sections {
                for item in section.items {
                    switch item {
                    case .enabled(let site):
                        let status = healthResultsBySiteKey[site.key]?.status
                        let isMatch: Bool
                        switch normalized {
                        case "dead":
                            isMatch = (status?.isDeadOrParseFailed == true)
                        case "empty":
                            isMatch = (status?.isEmpty == true)
                        case "restricted":
                            isMatch = !site.supported
                        case "slow":
                            isMatch = (status?.isSlow == true)
                        default:
                            isMatch = false
                        }
                        if isMatch {
                            matched.insert(item.batchRowIdentifier)
                        }
                    case .disabled(let entry):
                        if normalized == "restricted" && !entry.supported {
                            matched.insert(item.batchRowIdentifier)
                        }
                    }
                }
            }
            selectedRowIdentifiers.formUnion(matched)
        }

        updateBatchBarState()
        updateQuickSelectBarState()
        updateNavigationBarItems()
        tableView.reloadData()
    }

    @discardableResult
    private func performOneClickCleanDelete() -> Int {
        let targets = cleanableFailureSites()
        guard !targets.isEmpty else { return 0 }
        performDelete(items: targets.map { .enabled($0) })
        return targets.count
    }

    @discardableResult
    private func performOneClickCleanDisable() -> Int {
        let targets = cleanableFailureSites()
        guard !targets.isEmpty else { return 0 }
        let prevActiveKey = store.activeSite?.key
        var overrides = store.storage.siteOverrides()
        for site in targets {
            applyDisabledOverride(for: site, into: &overrides)
        }
        store.storage.saveSiteOverrides(overrides)
        selectedRowIdentifiers.removeAll()
        store.reloadConfig()
        if prevActiveKey != store.activeSite?.key {
            NotificationCenter.default.post(name: .marcoSiteDidChange, object: store)
        }
        rebuildData()
        MarcoHaptics.success()
        return targets.count
    }

    @discardableResult
    private func enterSelectiveCleanMode(animated: Bool) -> Int {
        if statusFilter == .disabled {
            statusFilter = .all
            statusSegmentedControl.selectedSegmentIndex = StatusFilter.all.rawValue
            rebuildData()
        }
        setMultiSelectMode(true, animated: animated)
        var candidateIds = Set<String>()
        for section in sections {
            for item in section.items {
                switch item {
                case .enabled(let site):
                    let isAbnormal = healthResultsBySiteKey[site.key]?.status.isCleanableFailure == true
                    if isAbnormal || !site.supported {
                        candidateIds.insert(item.batchRowIdentifier)
                    }
                case .disabled(let entry):
                    if !entry.supported {
                        candidateIds.insert(item.batchRowIdentifier)
                    }
                }
            }
        }
        selectedRowIdentifiers = candidateIds
        updateBatchBarState()
        updateQuickSelectBarState()
        updateNavigationBarItems()
        tableView.reloadData()
        return selectedRowIdentifiers.count
    }

    private func presentOneClickCleanSheet() {
        let hasProbedAny = currentEnabledSitesForHealthActions().contains { healthResultsBySiteKey[$0.key] != nil }
        let cleanableTargets = cleanableFailureSites()
        let cleanableCount = cleanableTargets.count

        let sheet: UIAlertController
        if hasProbedAny {
            let message: String = cleanableCount > 0
                ? "已检测到 \(cleanableCount) 条失效、解析异常或空源片源。删除后可随时通过顶部「恢复已删」还原。"
                : "当前已核验片源暂无失效或空源项，您仍可进入选择性清理模式批量管理。"
            sheet = UIAlertController(
                title: "一键清理片源",
                message: message,
                preferredStyle: .actionSheet
            )
            if cleanableCount > 0 {
                sheet.addAction(
                    UIAlertAction(
                        title: "一键删除全部失效 / 解析异常 / 空源（\(cleanableCount) 条）",
                        style: .destructive
                    ) { [weak self] _ in
                        _ = self?.performOneClickCleanDelete()
                    }
                )
                sheet.addAction(
                    UIAlertAction(
                        title: "一键停用全部失效 / 解析异常 / 空源（\(cleanableCount) 条）",
                        style: .default
                    ) { [weak self] _ in
                        _ = self?.performOneClickCleanDisable()
                    }
                )
            }
            sheet.addAction(
                UIAlertAction(title: "进入选择性清理删除", style: .default) { [weak self] _ in
                    _ = self?.enterSelectiveCleanMode(animated: true)
                }
            )
            if cleanableCount == 0 {
                sheet.addAction(
                    UIAlertAction(title: "重新一键核验全部片源", style: .default) { [weak self] _ in
                        self?.startHealthProbe()
                    }
                )
            }
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        } else {
            sheet = UIAlertController(
                title: "一键清理片源",
                message: "尚未对片源进行健康核验，可先一键核验以识别失效、解析异常与空源，或直接进入选择性清理。",
                preferredStyle: .actionSheet
            )
            sheet.addAction(
                UIAlertAction(title: "先一键核验全部片源", style: .default) { [weak self] _ in
                    self?.startHealthProbe()
                }
            )
            sheet.addAction(
                UIAlertAction(title: "进入选择性清理（勾选受限源）", style: .default) { [weak self] _ in
                    _ = self?.enterSelectiveCleanMode(animated: true)
                }
            )
            sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        }

        if let popover = sheet.popoverPresentationController {
            popover.sourceView = oneClickCleanButton
            popover.sourceRect = oneClickCleanButton.bounds
            popover.permittedArrowDirections = [.up, .down]
        }
        present(sheet, animated: true)
    }

    // MARK: - Actions

    @objc private func handleClose() {
        dismiss(animated: true)
    }

    @objc private func handleOpenSubscriptionImport() {
        if isPresentedModallyAsRoot, let host = presentingViewController {
            dismiss(animated: true) { [store] in
                AddResourceLibraryViewController.presentSubscriptionImportSheet(from: host, store: store)
            }
        } else {
            AddResourceLibraryViewController.presentSubscriptionImportSheet(from: self, store: store)
        }
    }

    @objc private func handlePrivacyAddPrivateSource() {
        MarcoHaptics.selection()
        AddResourceLibraryViewController.presentSubscriptionImportSheet(from: self, store: store) { [weak self] in
            self?.rebuildData()
        }
    }

    @objc private func handleImportOuterSettingsTapped(_ sender: UIButton) {
        MarcoHaptics.selection()
        store.presentImportOuterSettingsSheet(from: self, sourceView: sender) { [weak self] _ in
            self?.rebuildData()
        }
    }

    @objc private func handleToggleMultiSelect() {
        MarcoHaptics.selection()
        setMultiSelectMode(!isMultiSelectMode, animated: true)
    }

    @objc private func handleVerifyAllTapped() {
        startHealthProbe()
    }

    @objc private func handleToggleAbnormalFilter() {
        MarcoHaptics.selection()
        _ = toggleAbnormalFilter(animated: true)
    }

    @objc private func handleStopProbeTapped() {
        MarcoHaptics.selection()
        cancelActiveProbe(updateUI: true)
    }

    @objc private func handleOneClickCleanTapped() {
        MarcoHaptics.selection()
        presentOneClickCleanSheet()
    }

    @objc private func handleQuickSelectDead() {
        MarcoHaptics.selection()
        applyQuickSelect("dead")
    }

    @objc private func handleQuickSelectEmpty() {
        MarcoHaptics.selection()
        applyQuickSelect("empty")
    }

    @objc private func handleQuickSelectRestricted() {
        MarcoHaptics.selection()
        applyQuickSelect("restricted")
    }

    @objc private func handleQuickSelectSlow() {
        MarcoHaptics.selection()
        applyQuickSelect("slow")
    }

    @objc private func handleQuickSelectInvert() {
        MarcoHaptics.selection()
        applyQuickSelect("invert")
    }

    @objc private func handleToggleSelectAll() {
        let allVisible = allVisibleRowIdentifiers()
        guard !allVisible.isEmpty else { return }
        MarcoHaptics.selection()
        if allVisible.isSubset(of: selectedRowIdentifiers) {
            selectedRowIdentifiers.subtract(allVisible)
        } else {
            selectedRowIdentifiers.formUnion(allVisible)
        }
        updateBatchBarState()
        updateNavigationBarItems()
        tableView.reloadData()
    }

    @objc private func handleBatchEnableTapped() {
        MarcoHaptics.selection()
        performBatchEnable()
    }

    @objc private func handleBatchDisableTapped() {
        MarcoHaptics.selection()
        performBatchDisable()
    }

    @objc private func handleBatchDeleteTapped() {
        MarcoHaptics.warning()
        confirmAndPerformBatchDelete()
    }

    @objc private func handleRestoreRemovedSites() {
        restoreRemovedSites()
    }

    @objc private func handleStatusFilterChanged() {
        MarcoHaptics.selection()
        statusFilter = StatusFilter(rawValue: statusSegmentedControl.selectedSegmentIndex) ?? .all
        if statusFilter == .disabled && onlyAbnormalFilter {
            onlyAbnormalFilter = false
        }
        rebuildData()
    }

    @objc private func handleOnlyAvailableChanged() {
        MarcoHaptics.selection()
        onlyAvailable = onlyAvailableSwitch.isOn
        if onlyAvailable && onlyAbnormalFilter {
            onlyAbnormalFilter = false
        }
        rebuildData()
    }

    @objc private func handleToggleUtilitySites() {
        MarcoHaptics.selection()
        showHiddenUtilitySites.toggle()
        rebuildData()
    }

    @objc private func handleStateChanged() {
        rebuildData()
    }

    @objc private func handlePrivacyChanged() {
        if isProbing || probeTask != nil {
            cancelActiveProbe(updateUI: false)
        }
        singleProbeTask?.cancel()
        singleProbeTask = nil
        onlyAbnormalFilter = false
        selectedGroup = "全部"
        selectedRowIdentifiers.removeAll()
        if isMultiSelectMode {
            setMultiSelectMode(false, animated: false)
        }
        if !hasInjectedHealthResultsForTesting {
            healthResultsBySiteKey = store.storage.siteHealthResults()
        }
        rebuildData()
    }

    // MARK: - UISearchBarDelegate

    public func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        searchQuery = searchText
        rebuildData()
    }

    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    // MARK: - Group CollectionView

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        groupTitles.count
    }

    public func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: SiteGroupChipCell.reuseIdentifier,
            for: indexPath
        ) as! SiteGroupChipCell
        let entry = groupTitles[indexPath.item]
        cell.configure(title: "\(entry.name) (\(entry.count))", selected: entry.name == selectedGroup)
        return cell
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < groupTitles.count else { return }
        MarcoHaptics.selection()
        selectedGroup = groupTitles[indexPath.item].name
        rebuildData()
    }

    // MARK: - TableView DataSource & Delegate

    public func numberOfSections(in tableView: UITableView) -> Int {
        sections.count
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].items.count
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].title
    }

    public func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard isMultiSelectMode, section < sections.count else { return nil }
        guard let header = tableView.dequeueReusableHeaderFooterView(
            withIdentifier: SitePickerSectionHeaderView.reuseIdentifier
        ) as? SitePickerSectionHeaderView else {
            return nil
        }
        let sec = sections[section]
        let sectionIds = Set(sec.items.map(\.batchRowIdentifier))
        let allSelected = !sectionIds.isEmpty && sectionIds.isSubset(of: selectedRowIdentifiers)
        header.configure(title: sec.title, showBatchToggle: true, allSelectedInGroup: allSelected)
        header.onToggleGroupSelection = { [weak self] in
            self?.toggleSelection(forSection: section)
        }
        return header
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let item = sections[indexPath.section].items[indexPath.row]
        let isBatchSelected = selectedRowIdentifiers.contains(item.batchRowIdentifier)
        switch item {
        case .enabled(let site):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: SitePickerRowCell.reuseIdentifier,
                for: indexPath
            ) as! SitePickerRowCell
            let isSelected = (site.key == store.activeSite?.key)
            let isPinned = pinnedKeySet.contains(site.key)
            cell.configure(
                site: site,
                isSelected: isSelected,
                isPinned: isPinned,
                isMultiSelectMode: isMultiSelectMode,
                isBatchSelected: isBatchSelected,
                healthResult: healthResultsBySiteKey[site.key]
            )
            cell.onTapLeadingSelect = { [weak self] in
                self?.handleLeadingCircleTapped(for: item, animated: true)
            }
            cell.onTogglePin = { [weak self] in
                self?.togglePin(for: site)
            }
            cell.onToggleEnabled = { [weak self] isEnabled in
                guard !isEnabled else { return }
                self?.disableSite(site)
            }
            return cell

        case .disabled(let entry):
            let cell = tableView.dequeueReusableCell(
                withIdentifier: DisabledSiteRowCell.reuseIdentifier,
                for: indexPath
            ) as! DisabledSiteRowCell
            var parts: [String] = []
            if !entry.group.isEmpty { parts.append(entry.group) }
            if !entry.supported && !entry.unsupportedReason.isEmpty {
                parts.append(entry.unsupportedReason)
            } else {
                parts.append(isMultiSelectMode ? "轻点勾选以批量管理" : "点击右侧重新启用")
            }
            cell.configure(
                name: entry.name,
                subtitle: parts.joined(separator: " · "),
                isMultiSelectMode: isMultiSelectMode,
                isBatchSelected: isBatchSelected
            )
            cell.onTapLeadingSelect = { [weak self] in
                self?.handleLeadingCircleTapped(for: item, animated: true)
            }
            cell.onReenableTapped = { [weak self] in
                self?.enableDisabledSite(entry)
            }
            return cell
        }
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let item = sections[indexPath.section].items[indexPath.row]

        if isMultiSelectMode {
            let rowId = item.batchRowIdentifier
            if selectedRowIdentifiers.contains(rowId) {
                selectedRowIdentifiers.remove(rowId)
            } else {
                selectedRowIdentifiers.insert(rowId)
            }
            MarcoHaptics.selection()
            updateBatchBarState()
            updateNavigationBarItems()
            UIView.performWithoutAnimation {
                tableView.reloadSections(IndexSet(integer: indexPath.section), with: .none)
            }
            return
        }

        switch item {
        case .enabled(let site):
            guard site.supported else {
                MarcoHaptics.warning()
                let alert = UIAlertController(
                    title: "\(site.name) 暂不可用",
                    message: site.unsupportedReason,
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "知道了", style: .default))
                present(alert, animated: true)
                return
            }
            MarcoHaptics.selection()
            store.selectSite(site)
            if isPresentedModallyAsRoot, presentingViewController != nil {
                dismiss(animated: true) { [onSelected] in
                    onSelected?(site)
                }
            } else {
                onSelected?(site)
                navigationController?.popViewController(animated: true)
            }

        case .disabled(let entry):
            enableDisabledSite(entry)
        }
    }

    public func tableView(
        _ tableView: UITableView,
        leadingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard !isMultiSelectMode else { return nil }
        let item = sections[indexPath.section].items[indexPath.row]
        guard case .enabled(let site) = item else { return nil }
        let isPinned = pinnedKeySet.contains(site.key)
        let pinAction = UIContextualAction(
            style: .normal,
            title: isPinned ? "取消置顶" : "置顶"
        ) { [weak self] _, _, done in
            self?.togglePin(for: site)
            done(true)
        }
        pinAction.backgroundColor = isPinned ? MarcoColors.secondaryText : MarcoColors.ratingGold
        pinAction.image = UIImage(systemName: isPinned ? "pin.slash" : "pin.fill")
        let cfg = UISwipeActionsConfiguration(actions: [pinAction])
        cfg.performsFirstActionWithFullSwipe = true
        return cfg
    }

    public func tableView(
        _ tableView: UITableView,
        trailingSwipeActionsConfigurationForRowAt indexPath: IndexPath
    ) -> UISwipeActionsConfiguration? {
        guard !isMultiSelectMode else { return nil }
        let item = sections[indexPath.section].items[indexPath.row]
        switch item {
        case .enabled(let site):
            let deleteAction = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
                self?.performDelete(items: [.enabled(site)])
                done(true)
            }
            deleteAction.image = UIImage(systemName: "trash")

            let disableAction = UIContextualAction(style: .normal, title: "停用") { [weak self] _, _, done in
                self?.disableSite(site)
                done(true)
            }
            disableAction.backgroundColor = UIColor.systemOrange
            disableAction.image = UIImage(systemName: "eye.slash")

            let cfg = UISwipeActionsConfiguration(actions: [deleteAction, disableAction])
            cfg.performsFirstActionWithFullSwipe = false
            return cfg

        case .disabled(let entry):
            let deleteAction = UIContextualAction(style: .destructive, title: "删除") { [weak self] _, _, done in
                self?.performDelete(items: [.disabled(entry)])
                done(true)
            }
            deleteAction.image = UIImage(systemName: "trash")

            let enableAction = UIContextualAction(style: .normal, title: "重新启用") { [weak self] _, _, done in
                self?.enableDisabledSite(entry)
                done(true)
            }
            enableAction.backgroundColor = MarcoColors.accentTint
            enableAction.image = UIImage(systemName: "eye")

            let cfg = UISwipeActionsConfiguration(actions: [deleteAction, enableAction])
            cfg.performsFirstActionWithFullSwipe = false
            return cfg
        }
    }

    public func tableView(
        _ tableView: UITableView,
        contextMenuConfigurationForRowAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard !isMultiSelectMode else { return nil }
        let item = sections[indexPath.section].items[indexPath.row]
        switch item {
        case .enabled(let site):
            let isPinned = pinnedKeySet.contains(site.key)
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let reprobeAction = UIAction(
                    title: "重新单源核验",
                    image: UIImage(systemName: "arrow.clockwise")
                ) { _ in
                    self?.reprobeSingleSite(site)
                }
                let verifyWebAction = UIAction(
                    title: "网页过盾验证",
                    image: UIImage(systemName: "shield.lefthalf.fill")
                ) { _ in
                    self?.openSourceVerification(for: site)
                }
                let pinAction = UIAction(
                    title: isPinned ? "取消置顶" : "置顶",
                    image: UIImage(systemName: isPinned ? "pin.slash" : "pin.fill")
                ) { _ in
                    self?.togglePin(for: site)
                }
                let defaultAction = UIAction(
                    title: "设为默认启动片源",
                    image: UIImage(systemName: "checkmark.seal")
                ) { _ in
                    self?.setPreferredSite(site)
                }
                let disableAction = UIAction(
                    title: "停用此片源",
                    image: UIImage(systemName: "eye.slash")
                ) { _ in
                    self?.disableSite(site)
                }
                let copyAction = UIAction(
                    title: "复制接口信息",
                    image: UIImage(systemName: "doc.on.doc")
                ) { _ in
                    self?.copySiteInfoToPasteboard(site)
                }
                let deleteAction = UIAction(
                    title: "删除",
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in
                    self?.performDelete(items: [.enabled(site)])
                }
                let inspectMenu = UIMenu(title: "", options: .displayInline, children: [reprobeAction, verifyWebAction])
                let manageMenu = UIMenu(title: "", options: .displayInline, children: [pinAction, defaultAction, disableAction, copyAction])
                return UIMenu(title: site.name, children: [inspectMenu, manageMenu, deleteAction])
            }

        case .disabled(let entry):
            return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
                let enableAction = UIAction(
                    title: "重新启用",
                    image: UIImage(systemName: "eye")
                ) { _ in
                    self?.enableDisabledSite(entry)
                }
                let deleteAction = UIAction(
                    title: "删除",
                    image: UIImage(systemName: "trash"),
                    attributes: .destructive
                ) { _ in
                    self?.performDelete(items: [.disabled(entry)])
                }
                return UIMenu(title: entry.name, children: [enableAction, deleteAction])
            }
        }
    }
}
