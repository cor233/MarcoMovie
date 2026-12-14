// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Live TV (Dual-Column Channel Picker, Card-Expanding 16:9 Shared-Session Live Mini-Stage,
// 4-Tier Silent Escalation, LiveChannelOrganizer, 5-Tier LiveStreamProber & LiveEpgService 24h Schedule)

import AVKit
import MarcoIOSCore
import UIKit

// MARK: - Thread-Safe Progress Throttle for Background Channel Probing

private final class LiveProbeProgressThrottle: @unchecked Sendable {
    private let lock = NSLock()
    private let minInterval: TimeInterval
    private var lastUpdateTime: CFAbsoluteTime = 0

    init(minInterval: TimeInterval = 0.14) {
        self.minInterval = minInterval
    }

    func shouldEmit(completed: Int, total: Int) -> Bool {
        if completed <= 1 || completed >= total {
            return true
        }
        let now = CFAbsoluteTimeGetCurrent()
        lock.lock()
        defer { lock.unlock() }
        if now - lastUpdateTime >= minInterval {
            lastUpdateTime = now
            return true
        }
        return false
    }
}

// MARK: - Gradient Scrim Helper for Live 16:9 Stage

private final class LiveStageScrimView: UIView {
    private let gradientLayer = CAGradientLayer()

    init(colors: [UIColor], startPoint: CGPoint, endPoint: CGPoint) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        gradientLayer.colors = colors.map(\.cgColor)
        gradientLayer.startPoint = startPoint
        gradientLayer.endPoint = endPoint
        layer.addSublayer(gradientLayer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = bounds
        CATransaction.commit()
    }
}

// MARK: - Left Vertical Group Rail Cell (Compact 86pt iPhone & Regular 184pt iPad)

private final class LiveGroupRailCell: UICollectionViewCell {
    static let reuseIdentifier = "LiveGroupRailCell"

    private let pillBackground = UIView()
    private let accentIndicator = UIView()
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let countLabel = UILabel()

    private var iconWidthConstraint: NSLayoutConstraint?
    private var nameLeadingToIconConstraint: NSLayoutConstraint?
    private var nameLeadingCompactConstraint: NSLayoutConstraint?
    private var nameTrailingToCountConstraint: NSLayoutConstraint?
    private var nameTrailingCompactConstraint: NSLayoutConstraint?

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = .clear
        contentView.backgroundColor = .clear

        pillBackground.translatesAutoresizingMaskIntoConstraints = false
        pillBackground.applyContinuousCorners(10)
        contentView.addSubview(pillBackground)

        accentIndicator.translatesAutoresizingMaskIntoConstraints = false
        accentIndicator.backgroundColor = MarcoColors.accentTint
        accentIndicator.applyContinuousCorners(1.5)
        accentIndicator.isHidden = true
        pillBackground.addSubview(accentIndicator)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        pillBackground.addSubview(iconView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = UIFont.systemFont(ofSize: 12.5, weight: .semibold)
        nameLabel.textColor = MarcoColors.secondaryText
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byTruncatingTail
        pillBackground.addSubview(nameLabel)

        countLabel.translatesAutoresizingMaskIntoConstraints = false
        countLabel.font = MarcoTypography.monospacedDigits(size: 10.5, weight: .medium, textStyle: .caption2)
        countLabel.textColor = MarcoColors.tertiaryText
        countLabel.textAlignment = .right
        countLabel.setContentHuggingPriority(.required, for: .horizontal)
        countLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        pillBackground.addSubview(countLabel)

        let iconW = iconView.widthAnchor.constraint(equalToConstant: 14)
        iconWidthConstraint = iconW
        let leadIcon = nameLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 8)
        let leadCompact = nameLabel.leadingAnchor.constraint(equalTo: accentIndicator.trailingAnchor, constant: 6)
        let trailCount = nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: countLabel.leadingAnchor, constant: -6)
        let trailCompact = nameLabel.trailingAnchor.constraint(equalTo: pillBackground.trailingAnchor, constant: -6)

        nameLeadingToIconConstraint = leadIcon
        nameLeadingCompactConstraint = leadCompact
        nameTrailingToCountConstraint = trailCount
        nameTrailingCompactConstraint = trailCompact

        NSLayoutConstraint.activate([
            pillBackground.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            pillBackground.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
            pillBackground.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 6),
            pillBackground.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),

            accentIndicator.leadingAnchor.constraint(equalTo: pillBackground.leadingAnchor, constant: 3),
            accentIndicator.centerYAnchor.constraint(equalTo: pillBackground.centerYAnchor),
            accentIndicator.widthAnchor.constraint(equalToConstant: 3),
            accentIndicator.heightAnchor.constraint(equalToConstant: 18),

            iconView.leadingAnchor.constraint(equalTo: accentIndicator.trailingAnchor, constant: 6),
            iconView.centerYAnchor.constraint(equalTo: pillBackground.centerYAnchor),
            iconW,
            iconView.heightAnchor.constraint(equalToConstant: 14),

            nameLabel.centerYAnchor.constraint(equalTo: pillBackground.centerYAnchor),
            nameLabel.topAnchor.constraint(greaterThanOrEqualTo: pillBackground.topAnchor, constant: 6),
            nameLabel.bottomAnchor.constraint(lessThanOrEqualTo: pillBackground.bottomAnchor, constant: -6),

            countLabel.trailingAnchor.constraint(equalTo: pillBackground.trailingAnchor, constant: -10),
            countLabel.centerYAnchor.constraint(equalTo: pillBackground.centerYAnchor),
        ])
    }

    func configure(name: String, count: Int, isSelected: Bool, isCompactRail: Bool) {
        let isFailed = (name == LiveChannelOrganizer.failedGroupName)
        let activeTint = isFailed ? MarcoColors.destructive : MarcoColors.accentTint

        iconView.isHidden = isCompactRail
        countLabel.isHidden = isCompactRail
        iconWidthConstraint?.constant = isCompactRail ? 0 : 14

        nameLeadingToIconConstraint?.isActive = !isCompactRail
        nameLeadingCompactConstraint?.isActive = isCompactRail
        nameTrailingToCountConstraint?.isActive = !isCompactRail
        nameTrailingCompactConstraint?.isActive = isCompactRail

        if !isCompactRail {
            iconView.image = MarcoSymbols.image(
                isFailed ? "exclamationmark.triangle" : "tv",
                pointSize: 13,
                weight: .semibold,
                hierarchicalColor: isSelected ? activeTint : MarcoColors.tertiaryText
            )
            countLabel.text = "\(count)"
            countLabel.textColor = isSelected ? activeTint : MarcoColors.tertiaryText
        }

        nameLabel.text = name
        nameLabel.font = isCompactRail
            ? UIFont.systemFont(ofSize: 12.5, weight: isSelected ? .bold : .medium)
            : UIFont.systemFont(ofSize: 13.5, weight: isSelected ? .semibold : .medium)
        nameLabel.textAlignment = isCompactRail ? .center : .left
        nameLabel.textColor = isSelected ? activeTint : MarcoColors.primaryText

        accentIndicator.isHidden = !isSelected
        accentIndicator.backgroundColor = activeTint
        pillBackground.backgroundColor = isSelected
            ? activeTint.withAlphaComponent(0.14)
            : .clear
    }
}

// MARK: - Channel Card Cell (LiveStationBadgeView + Quality + 5-Tier Latency Pill + Live EPG Progress)

private final class LiveChannelCardCell: UICollectionViewCell, UIPointerInteractionDelegate {
    static let reuseIdentifier = "LiveChannelCardCell"

    private let card = UIView()
    private let stationBadge = LiveStationBadgeView(cornerRadius: 11)
    private var badgeWidthConstraint: NSLayoutConstraint?
    private var badgeHeightConstraint: NSLayoutConstraint?
    private let topRowStack = UIStackView()
    private let nameLabel = UILabel()
    private let qualityPill = UILabel()
    private let healthPill = UILabel()
    private let epgLabel = UILabel()
    private let epgProgressTrack = UIView()
    private let epgProgressFill = UIView()
    private var epgProgressWidthConstraint: NSLayoutConstraint?
    private let statusDot = UIView()
    private let metaLabel = UILabel()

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
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.cardSurface
        card.applyContinuousCorners(MarcoRadii.card)
        card.applyHairlineBorder()
        contentView.addSubview(card)

        stationBadge.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stationBadge)

        topRowStack.translatesAutoresizingMaskIntoConstraints = false
        topRowStack.axis = .horizontal
        topRowStack.spacing = 5
        topRowStack.alignment = .center
        card.addSubview(topRowStack)

        nameLabel.font = MarcoTypography.cardTitle
        nameLabel.textColor = MarcoColors.primaryText
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        nameLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        qualityPill.font = UIFont.systemFont(ofSize: 9.5, weight: .bold)
        qualityPill.textColor = MarcoColors.ratingGold
        qualityPill.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.16)
        qualityPill.applyContinuousCorners(5)
        qualityPill.setContentHuggingPriority(.required, for: .horizontal)
        qualityPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        qualityPill.isHidden = true

        let rowSpacer = UIView()
        rowSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        rowSpacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)

        healthPill.font = MarcoTypography.monospacedDigits(size: 10, weight: .semibold, textStyle: .caption2)
        healthPill.textAlignment = .center
        healthPill.applyContinuousCorners(6)
        healthPill.setContentHuggingPriority(.required, for: .horizontal)
        healthPill.setContentCompressionResistancePriority(.required, for: .horizontal)
        healthPill.isHidden = true

        topRowStack.addArrangedSubview(nameLabel)
        topRowStack.addArrangedSubview(qualityPill)
        topRowStack.addArrangedSubview(rowSpacer)
        topRowStack.addArrangedSubview(healthPill)

        epgLabel.translatesAutoresizingMaskIntoConstraints = false
        epgLabel.font = MarcoTypography.caption
        epgLabel.textColor = MarcoColors.secondaryText
        epgLabel.numberOfLines = 1
        epgLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(epgLabel)

        epgProgressTrack.translatesAutoresizingMaskIntoConstraints = false
        epgProgressTrack.backgroundColor = MarcoColors.subtleFill
        epgProgressTrack.applyContinuousCorners(1.5)
        epgProgressTrack.isHidden = true
        card.addSubview(epgProgressTrack)

        epgProgressFill.translatesAutoresizingMaskIntoConstraints = false
        epgProgressFill.backgroundColor = MarcoColors.accentTint
        epgProgressFill.applyContinuousCorners(1.5)
        epgProgressTrack.addSubview(epgProgressFill)

        statusDot.translatesAutoresizingMaskIntoConstraints = false
        statusDot.applyContinuousCorners(3.5)
        card.addSubview(statusDot)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = MarcoTypography.monospacedDigits(size: 10.5, weight: .medium, textStyle: .caption2)
        metaLabel.textColor = MarcoColors.tertiaryText
        metaLabel.numberOfLines = 1
        metaLabel.lineBreakMode = .byTruncatingTail
        card.addSubview(metaLabel)

        let badgeW = stationBadge.widthAnchor.constraint(equalToConstant: 42)
        let badgeH = stationBadge.heightAnchor.constraint(equalToConstant: 42)
        badgeWidthConstraint = badgeW
        badgeHeightConstraint = badgeH

        let epgFillW = epgProgressFill.widthAnchor.constraint(equalTo: epgProgressTrack.widthAnchor, multiplier: 0.05)
        epgProgressWidthConstraint = epgFillW

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            stationBadge.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 10),
            stationBadge.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            badgeW,
            badgeH,

            topRowStack.topAnchor.constraint(equalTo: card.topAnchor, constant: 10),
            topRowStack.leadingAnchor.constraint(equalTo: stationBadge.trailingAnchor, constant: 10),
            topRowStack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -10),
            topRowStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 19),

            qualityPill.heightAnchor.constraint(equalToConstant: 16),
            healthPill.heightAnchor.constraint(equalToConstant: 18),

            epgLabel.topAnchor.constraint(equalTo: topRowStack.bottomAnchor, constant: 3),
            epgLabel.leadingAnchor.constraint(equalTo: topRowStack.leadingAnchor),
            epgLabel.trailingAnchor.constraint(equalTo: topRowStack.trailingAnchor),

            epgProgressTrack.topAnchor.constraint(equalTo: epgLabel.bottomAnchor, constant: 4),
            epgProgressTrack.leadingAnchor.constraint(equalTo: topRowStack.leadingAnchor),
            epgProgressTrack.trailingAnchor.constraint(equalTo: topRowStack.trailingAnchor),
            epgProgressTrack.heightAnchor.constraint(equalToConstant: 3),

            epgProgressFill.topAnchor.constraint(equalTo: epgProgressTrack.topAnchor),
            epgProgressFill.leadingAnchor.constraint(equalTo: epgProgressTrack.leadingAnchor),
            epgProgressFill.bottomAnchor.constraint(equalTo: epgProgressTrack.bottomAnchor),
            epgFillW,

            statusDot.leadingAnchor.constraint(equalTo: topRowStack.leadingAnchor),
            statusDot.centerYAnchor.constraint(equalTo: metaLabel.centerYAnchor),
            statusDot.widthAnchor.constraint(equalToConstant: 7),
            statusDot.heightAnchor.constraint(equalToConstant: 7),

            metaLabel.topAnchor.constraint(greaterThanOrEqualTo: epgProgressTrack.bottomAnchor, constant: 4),
            metaLabel.leadingAnchor.constraint(equalTo: statusDot.trailingAnchor, constant: 5),
            metaLabel.trailingAnchor.constraint(lessThanOrEqualTo: topRowStack.trailingAnchor),
            metaLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -9),
        ])
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        stationBadge.prepareForReuse()
    }

    func configure(channel: LiveChannel, schedule: EpgChannelSchedule?, isSelected: Bool, isCompactColumn: Bool) {
        let badgeSide: CGFloat = isCompactColumn ? 40 : 46
        if badgeWidthConstraint?.constant != badgeSide {
            badgeWidthConstraint?.constant = badgeSide
            badgeHeightConstraint?.constant = badgeSide
        }

        stationBadge.configure(channel: channel)

        nameLabel.text = channel.name
        nameLabel.textColor = isSelected ? MarcoColors.accentTint : MarcoColors.primaryText
        card.backgroundColor = isSelected
            ? MarcoColors.accentTint.withAlphaComponent(0.11)
            : MarcoColors.cardSurface
        card.applyHairlineBorder(
            color: isSelected ? MarcoColors.accentTint.withAlphaComponent(0.45) : MarcoColors.hairlineBorder
        )

        let qBadge = channel.qualityBadge.trimmingCharacters(in: .whitespacesAndNewlines)
        if qBadge.isEmpty {
            qualityPill.isHidden = true
            qualityPill.text = nil
        } else {
            qualityPill.isHidden = false
            qualityPill.text = " \(qBadge) "
        }

        let healthColor = LiveHealthVisual.dotColor(for: channel.health)
        statusDot.backgroundColor = healthColor

        if let badge = LiveHealthVisual.badgeText(for: channel) {
            healthPill.isHidden = false
            healthPill.text = " \(badge) "
            healthPill.textColor = healthColor
            healthPill.backgroundColor = LiveHealthVisual.pillBackgroundColor(for: channel.health)
        } else {
            healthPill.isHidden = true
            healthPill.text = nil
        }

        if let cur = schedule?.currentProgramme() {
            let nextPart: String = {
                if !isCompactColumn, let nxt = schedule?.nextProgramme() {
                    return " · 稍后：\(nxt.title)"
                }
                return ""
            }()
            epgLabel.text = "正在播出：\(cur.title)\(nextPart)"
            epgProgressTrack.isHidden = false
            let frac = max(0.03, min(1.0, cur.progress()))
            epgProgressWidthConstraint?.isActive = false
            let nextC = epgProgressFill.widthAnchor.constraint(equalTo: epgProgressTrack.widthAnchor, multiplier: CGFloat(frac))
            nextC.isActive = true
            epgProgressWidthConstraint = nextC
        } else {
            epgLabel.text = "\(channel.group) · \(max(1, channel.episodes.count)) 条线路"
            epgProgressTrack.isHidden = true
        }

        let healthDesc = LiveHealthVisual.statusDescription(for: channel, isSelected: isSelected)
        let lineSummary = channel.episodes.count > 1 ? " · \(channel.episodes.count) 线" : ""
        metaLabel.text = "\(healthDesc)\(lineSummary)"
    }

    func pointerInteraction(_ interaction: UIPointerInteraction, styleFor region: UIPointerRegion) -> UIPointerStyle? {
        UIPointerStyle(effect: .lift(UITargetedPreview(view: card)))
    }
}

// MARK: - Lightweight DLNA Cast Sheet for Live Mini-Stage

private final class LiveMiniDlnaCastSheetController: UITableViewController {
    private let castService: CastService
    private let streamUrl: URL?
    private let channelTitle: String
    private var devices: [CastDevice] = []
    private var activeDeviceId: String?
    private var scanTask: Task<Void, Never>?
    private var isScanning = false

    init(castService: CastService, streamUrl: URL?, channelTitle: String) {
        self.castService = castService
        self.streamUrl = streamUrl
        self.channelTitle = channelTitle
        super.init(style: .insetGrouped)
        self.title = "电视投屏 · \(channelTitle)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        scanTask?.cancel()
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = MarcoColors.canvasBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "关闭",
            style: .done,
            target: self,
            action: #selector(closeTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: MarcoSymbols.image("arrow.clockwise", pointSize: 15, weight: .medium),
            style: .plain,
            target: self,
            action: #selector(rescanTapped)
        )
        startDiscovery()
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func rescanTapped() {
        MarcoHaptics.selection()
        startDiscovery()
    }

    private func startDiscovery() {
        scanTask?.cancel()
        isScanning = true
        tableView.reloadData()
        scanTask = Task { [weak self] in
            guard let self = self else { return }
            let found = await self.castService.discoverDevices(timeoutSeconds: 2.6)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                self.isScanning = false
                self.devices = found
                self.tableView.reloadData()
            }
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isScanning { return "正在搜索局域网 DLNA / 电视设备…" }
        return devices.isEmpty
            ? "未发现局域网 DLNA 设备，请确认处于同一 Wi-Fi"
            : "发现 \(devices.count) 台设备，轻点即刻投屏"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(devices.count, 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if devices.isEmpty {
            let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            cell.backgroundColor = MarcoColors.cardSurface
            cell.selectionStyle = .none
            cell.textLabel?.font = MarcoTypography.cardTitle
            cell.textLabel?.textColor = MarcoColors.primaryText
            cell.detailTextLabel?.font = MarcoTypography.caption
            cell.detailTextLabel?.textColor = MarcoColors.secondaryText
            cell.textLabel?.text = isScanning ? "正在扫描局域网设备…" : "暂未发现可投屏设备"
            cell.detailTextLabel?.text = "点击右上角刷新重试，或在投屏菜单选择系统隔空播放（AirPlay）"
            return cell
        }
        let dev = devices[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.textLabel?.text = dev.name
        cell.textLabel?.font = MarcoTypography.cardTitle
        cell.textLabel?.textColor = MarcoColors.primaryText
        cell.detailTextLabel?.text = dev.host
        cell.detailTextLabel?.font = MarcoTypography.caption
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.accessoryType = (activeDeviceId == dev.id) ? .checkmark : .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !devices.isEmpty, indexPath.row < devices.count, let url = streamUrl else { return }
        let dev = devices[indexPath.row]
        Task { [weak self] in
            guard let self = self else { return }
            do {
                try await self.castService.castMedia(to: dev, mediaUrl: url, title: self.channelTitle)
                await MainActor.run {
                    MarcoHaptics.success()
                    self.activeDeviceId = dev.id
                    self.tableView.reloadData()
                }
            } catch {
                await MainActor.run {
                    MarcoHaptics.error()
                }
            }
        }
    }
}

// MARK: - 24-Hour EPG Programme Schedule Sheet

private final class LiveEpgScheduleSheetViewController: UITableViewController {
    private let channel: LiveChannel
    private let epgUrls: [String]
    private var schedule: EpgChannelSchedule?
    private var isLoading = false

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    init(channel: LiveChannel, epgUrls: [String], initialSchedule: EpgChannelSchedule?) {
        self.channel = channel
        self.epgUrls = epgUrls
        self.schedule = initialSchedule
        super.init(style: .insetGrouped)
        self.title = "\(channel.name) · 节目单"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.backgroundColor = MarcoColors.canvasBackground
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "关闭",
            style: .done,
            target: self,
            action: #selector(closeTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: MarcoSymbols.image("arrow.clockwise", pointSize: 15, weight: .medium),
            style: .plain,
            target: self,
            action: #selector(refreshEpgTapped)
        )

        if schedule == nil {
            loadSchedule(forceRefresh: false)
        } else {
            scrollToCurrentProgramme()
        }
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func refreshEpgTapped() {
        MarcoHaptics.selection()
        loadSchedule(forceRefresh: true)
    }

    private func loadSchedule(forceRefresh: Bool) {
        guard !isLoading else { return }
        isLoading = true
        tableView.reloadData()
        Task { [weak self] in
            guard let self = self else { return }
            if forceRefresh && !self.epgUrls.isEmpty {
                await LiveEpgService.shared.loadEpgSources(self.epgUrls, forceRefresh: true)
            }
            let loaded = await LiveEpgService.shared.schedule(for: self.channel, epgUrls: self.epgUrls)
            self.isLoading = false
            self.schedule = loaded
            self.tableView.reloadData()
            self.scrollToCurrentProgramme()
        }
    }

    private func scrollToCurrentProgramme() {
        guard let progs = schedule?.programmes,
              let curIdx = progs.firstIndex(where: { $0.isActive() })
        else { return }
        let ip = IndexPath(row: curIdx, section: 0)
        DispatchQueue.main.async { [weak self] in
            self?.tableView.scrollToRow(at: ip, at: .middle, animated: false)
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isLoading { return "正在加载 24 小时电子节目单…" }
        let count = schedule?.programmes.count ?? 0
        return count > 0 ? "今日节目单（共 \(count) 档）" : "电子节目单（EPG）"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(schedule?.programmes.count ?? 0, 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        guard let progs = schedule?.programmes, !progs.isEmpty else {
            let empty = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
            empty.backgroundColor = MarcoColors.cardSurface
            empty.selectionStyle = .none
            empty.textLabel?.font = MarcoTypography.cardTitle
            empty.textLabel?.textColor = MarcoColors.primaryText
            empty.detailTextLabel?.font = MarcoTypography.caption
            empty.detailTextLabel?.textColor = MarcoColors.secondaryText
            empty.detailTextLabel?.numberOfLines = 0
            if isLoading {
                empty.textLabel?.text = "正在获取节目单…"
                empty.detailTextLabel?.text = "正在解析 XMLTV / DIYP EPG 数据源"
            } else {
                empty.textLabel?.text = "暂无该频道的节目单数据"
                empty.detailTextLabel?.text = epgUrls.isEmpty
                    ? "当前直播源 M3U 头未声明 url-tvg / x-tvg-url 节目单地址。"
                    : "EPG 数据源中未匹配到该频道（tvg-id / 频道名）。"
            }
            return empty
        }

        let prog = progs[indexPath.row]
        let isLive = prog.isActive()
        let startStr = Self.timeFormatter.string(from: prog.start)
        let endStr = Self.timeFormatter.string(from: prog.end)

        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.selectionStyle = .none
        cell.backgroundColor = isLive ? MarcoColors.accentTint.withAlphaComponent(0.12) : MarcoColors.cardSurface
        cell.textLabel?.text = isLive ? "● \(prog.title)" : prog.title
        cell.textLabel?.font = isLive ? MarcoTypography.bodySemibold : MarcoTypography.cardTitle
        cell.textLabel?.textColor = isLive ? MarcoColors.accentTint : MarcoColors.primaryText

        let pctPart = isLive ? " · 正在播出 \(Int((prog.progress() * 100).rounded()))%" : ""
        let descPart = prog.description.isEmpty ? "" : "\n\(prog.description)"
        cell.detailTextLabel?.text = "\(startStr) – \(endStr)\(pctPart)\(descPart)"
        cell.detailTextLabel?.font = MarcoTypography.caption
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.detailTextLabel?.numberOfLines = 3
        return cell
    }
}

// MARK: - Standalone Live Source Manager (Add / Edit / Toggle / Delete)

private final class StandaloneLiveManagerViewController: UITableViewController {
    private let store: AppStateStore
    private var entries: [StandaloneLiveSource] = []
    private let onMutated: () -> Void

    init(store: AppStateStore, onMutated: @escaping () -> Void) {
        self.store = store
        self.onMutated = onMutated
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "独立直播源管理"
        tableView.backgroundColor = MarcoColors.canvasBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: self,
            action: #selector(closeTapped)
        )
        navigationItem.rightBarButtonItem = UIBarButtonItem(
            image: MarcoSymbols.image("plus", pointSize: 16, weight: .semibold),
            style: .plain,
            target: self,
            action: #selector(addTapped)
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePrivacyDidChange),
            name: .marcoPrivacyDidChange,
            object: nil
        )
        reloadEntries()
    }

    @objc private func handlePrivacyDidChange() {
        reloadEntries()
    }

    private func reloadEntries() {
        entries = store.storage.standaloneLiveSources(isPrivate: store.isPrivacySpaceUnlocked)
        tableView.reloadData()
    }

    private func finishMutation() {
        store.reloadConfig()
        onMutated()
        reloadEntries()
    }

    @objc private func closeTapped() {
        dismiss(animated: true)
    }

    @objc private func addTapped() {
        promptEditor(existingIndex: nil)
    }

    private func promptEditor(existingIndex: Int?) {
        let existing = existingIndex.map { entries[$0] }
        let baseMsg = "支持您自有的 M3U / M3U8 / TXT 直播频道列表地址。"
        let alertMsg = store.isPrivacySpaceUnlocked
            ? "当前处于隐私空间 · 新增直播源仅保存在隐私空间内，退出后自动隐藏且绝不云同步。\n\n\(baseMsg)"
            : baseMsg
        let alert = UIAlertController(
            title: existing == nil ? "添加独立直播源" : "编辑独立直播源",
            message: alertMsg,
            preferredStyle: .alert
        )
        alert.addTextField {
            $0.placeholder = "直播源名称（例如：客厅电视源）"
            $0.text = existing?.name
        }
        alert.addTextField {
            $0.placeholder = "https://iptv.example/playlist.m3u"
            $0.text = existing?.url
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        alert.addTextField {
            $0.placeholder = "自定义台标模板（选填，如 https://logo.example/{name}.png）"
            $0.text = existing?.logoTemplate
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self, let fields = alert?.textFields, fields.count >= 2 else { return }
            let name = fields[0].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let url = fields[1].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let logoTpl = fields.count >= 3 ? (fields[2].text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") : ""
            guard !url.isEmpty || !(existing?.inlineContent.isEmpty ?? true) else { return }
            let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
            if let idx = existingIndex, idx < self.entries.count {
                var updated = self.entries[idx]
                updated.name = name.isEmpty ? "自建直播源" : name
                updated.url = url
                updated.logoTemplate = logoTpl
                updated.updatedAt = nowMs
                self.store.storage.upsertStandaloneLiveSource(updated)
            } else {
                let created = StandaloneLiveSource(
                    id: UUID().uuidString,
                    name: name.isEmpty ? "自建直播源" : name,
                    url: url,
                    logoTemplate: logoTpl,
                    enabled: true,
                    updatedAt: nowMs,
                    isPrivate: self.store.isPrivacySpaceUnlocked
                )
                self.store.storage.upsertStandaloneLiveSource(created)
            }
            self.finishMutation()
        })
        present(alert, animated: true)
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        let spaceTag = store.isPrivacySpaceUnlocked ? "隐私独立直播源" : "独立直播源"
        return "\(spaceTag)（\(entries.count)）· 轻点编辑名称/地址/台标模板，左滑删除"
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        max(entries.count, 1)
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if entries.isEmpty {
            let emptyCell = UITableViewCell(style: .default, reuseIdentifier: nil)
            emptyCell.backgroundColor = MarcoColors.cardSurface
            emptyCell.selectionStyle = .none
            emptyCell.textLabel?.text = "暂无独立直播源，点击右上角「+」添加"
            emptyCell.textLabel?.font = MarcoTypography.body
            emptyCell.textLabel?.textColor = MarcoColors.secondaryText
            return emptyCell
        }
        let item = entries[indexPath.row]
        let cell = UITableViewCell(style: .subtitle, reuseIdentifier: nil)
        cell.backgroundColor = MarcoColors.cardSurface
        cell.textLabel?.text = item.name
        cell.textLabel?.font = MarcoTypography.cardTitle
        cell.textLabel?.textColor = MarcoColors.primaryText
        cell.detailTextLabel?.text = item.url.isEmpty ? "内联直播列表" : item.url
        cell.detailTextLabel?.font = MarcoTypography.caption
        cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        cell.detailTextLabel?.lineBreakMode = .byTruncatingMiddle

        let toggle = UISwitch()
        toggle.isOn = item.enabled
        toggle.onTintColor = MarcoColors.accentTint
        let targetId = item.id
        toggle.addAction(UIAction { [weak self, weak toggle] _ in
            guard let self = self, let toggle = toggle else { return }
            MarcoHaptics.selection()
            if let idx = self.entries.firstIndex(where: { $0.id == targetId }) {
                var updated = self.entries[idx]
                updated.enabled = toggle.isOn
                updated.updatedAt = Int64(Date().timeIntervalSince1970 * 1000)
                self.store.storage.upsertStandaloneLiveSource(updated)
                self.finishMutation()
            }
        }, for: .valueChanged)
        cell.accessoryView = toggle
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard !entries.isEmpty, indexPath.row < entries.count else { return }
        promptEditor(existingIndex: indexPath.row)
    }

    override func tableView(_ tableView: UITableView, canEditRowAt indexPath: IndexPath) -> Bool {
        !entries.isEmpty
    }

    override func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle, forRowAt indexPath: IndexPath) {
        guard editingStyle == .delete, indexPath.row < entries.count else { return }
        let removed = entries.remove(at: indexPath.row)
        store.storage.deleteStandaloneLiveSource(id: removed.id)
        finishMutation()
    }
}

// MARK: - Live TV View Controller (Dual-Column Channel Picker + Card-Expanding 16:9 Live Mini-Stage)

public final class LiveTvViewController: UIViewController,
    UICollectionViewDelegate,
    UISearchBarDelegate,
    MarcoAvPlayerEngineDelegate,
    MarcoMpvMetalViewDelegate {

    private enum GroupSection: Int { case groups }
    private enum ChannelSection: Int { case channels }

    private let store: AppStateStore

    // Clean Top Bar (Compact inline title + single glass source dropdown + search bar)
    private let inlineHeaderView = MarcoInlinePageHeaderView(title: "电视直播")
    private let sourcePickerGlass = MarcoGlassSurfaceView(style: .capsule, isInteractive: true)
    private let sourcePickerButton = UIButton(type: .system)
    private let inlineSearchBar = UISearchBar()

    private let probeProgressBanner = UIView()
    private let probeProgressLabel = UILabel()
    private let probeProgressBar = UIProgressView(progressViewStyle: .default)
    private var probeBannerHeightConstraint: NSLayoutConstraint?

    // Card-Expanding Upper 16:9 Live Mini-Stage (starts collapsed at 0pt; ZERO download / ZERO favorite!)
    private let liveMiniStageContainer = UIView()
    private var liveMiniStageHeightConstraint: NSLayoutConstraint?
    private let liveMiniStageCard = UIView()
    private let liveMiniVideoHost = UIView()
    private let liveStageFallbackView = UIView()
    private let liveStageFallbackBadge = LiveStationBadgeView(cornerRadius: 12)
    private let liveStageFallbackHintLabel = UILabel()
    private let liveStageTopScrim = LiveStageScrimView(
        colors: [UIColor.black.withAlphaComponent(0.68), UIColor.black.withAlphaComponent(0.0)],
        startPoint: CGPoint(x: 0.5, y: 0.0),
        endPoint: CGPoint(x: 0.5, y: 1.0)
    )
    private let liveStageBottomScrim = LiveStageScrimView(
        colors: [UIColor.black.withAlphaComponent(0.0), UIColor.black.withAlphaComponent(0.76)],
        startPoint: CGPoint(x: 0.5, y: 0.0),
        endPoint: CGPoint(x: 0.5, y: 1.0)
    )
    private let liveStageTopBar = UIView()
    private let liveStageLiveDot = UIView()
    private let liveStageTitleLabel = UILabel()
    private let liveStageSubtitleLabel = UILabel()
    private let liveStageCloseButton = UIButton(type: .system)
    private let liveStageSpinner = UIActivityIndicatorView(style: .medium)
    private let liveStageBottomBar = UIStackView()
    private let liveStageMuteButton = UIButton(type: .system)
    private let liveStageLineButton = UIButton(type: .system)
    private let liveStageCastButton = UIButton(type: .system)
    private let liveStagePortraitButton = UIButton(type: .system)
    private let liveStageLandscapeButton = UIButton(type: .system)

    // Dual-Column Split Container (Visible on BOTH iPhone and iPad!)
    private let dualColumnContainer = UIView()
    private var groupTreeCollectionView: UICollectionView!
    private var groupTreeDataSource: UICollectionViewDiffableDataSource<GroupSection, String>!
    private var groupRailWidthConstraint: NSLayoutConstraint?
    private let dividerView = UIView()
    private var dividerWidthConstraint: NSLayoutConstraint?
    private var preferredGroupRailWidth: CGFloat = 86.0
    private var preferredDividerWidth: CGFloat = 1.0
    private var preferredDividerColor: UIColor = MarcoColors.separator
    private var channelsCollectionView: UICollectionView!
    private var channelsDataSource: UICollectionViewDiffableDataSource<ChannelSection, LiveChannel>!

    // Adaptive header & Duo V22 constraints
    private var compactHeaderConstraints: [NSLayoutConstraint] = []
    private var regularHeaderConstraints: [NSLayoutConstraint] = []
    private var duoHeaderConstraints: [NSLayoutConstraint] = []
    private var duoInlineHeaderCenterYConstraint: NSLayoutConstraint?
    private var duoInlineHeaderHeightConstraint: NSLayoutConstraint?
    private var duoInlineHeaderLeadingConstraint: NSLayoutConstraint?
    private var duoSourcePickerTrailingConstraint: NSLayoutConstraint?
    private var duoSearchTopConstraint: NSLayoutConstraint?
    private var duoSearchLeadingConstraint: NSLayoutConstraint?
    private var duoSearchTrailingConstraint: NSLayoutConstraint?
    private var probeSafeHorizontalConstraints: [NSLayoutConstraint] = []
    private var probeDuoLeadingConstraint: NSLayoutConstraint?
    private var probeDuoTrailingConstraint: NSLayoutConstraint?
    private var liveMiniStageLeadingConstraint: NSLayoutConstraint?
    private var liveMiniStageTrailingConstraint: NSLayoutConstraint?
    private var dualColumnTopNormalConstraint: NSLayoutConstraint?
    private var dualColumnTopTabletopConstraint: NSLayoutConstraint?
    private var dualColumnSafeHorizontalConstraints: [NSLayoutConstraint] = []
    private var dualColumnDuoLeadingConstraint: NSLayoutConstraint?
    private var dualColumnDuoTrailingConstraint: NSLayoutConstraint?
    private var isRegularLayoutActive: Bool?
    private var postureObserver: NSObjectProtocol?

    // Shared Playback Session & Live State
    private var liveSharedSession: MarcoSharedPlaybackSession?
    private var isLiveMiniStageExpanded = false
    private var isLiveSessionHandedOff = false
    private var isLiveMuted = false
    private var activeLineIndex = 0
    private var liveStageGeneration = 0
    private var liveResolveTask: Task<Void, Never>?

    // Catalog, EPG & Probing State
    private var sources: [LiveSource] = []
    private var selectedSourceIndex = 0
    private var groups: [LiveGroup] = []
    private var activeEpgUrls: [String] = []
    private var epgSchedulesByChannelId: [String: EpgChannelSchedule] = [:]
    private var selectedGroupName: String = ""
    private var filterText: String = ""
    private var activePreviewChannel: LiveChannel?
    private var loadTask: Task<Void, Never>?
    private var probeTask: Task<Void, Never>?
    private var epgLoadTask: Task<Void, Never>?
    private var isProbingChannels = false
    private var needsStateRefreshWhenVisible = false
    private var hasLoadedInitialChannels = false
    private var lastAppliedLiveSignature: String = ""
    private var lastAppliedHideUnreachable: Bool?

    // MARK: - Testing Hooks

    public var pageTitleTopViewForTesting: UIView {
        inlineHeaderView.isHidden ? view : inlineHeaderView.titleLabelForTesting
    }

    public var isDualColumnVisibleForTesting: Bool {
        guard isViewLoaded else { return false }
        let visibleViews = !dualColumnContainer.isHidden
            && !groupTreeCollectionView.isHidden
            && !channelsCollectionView.isHidden
        guard visibleViews else { return false }
        if view.bounds.width > 0 {
            return groupTreeCollectionView.frame.width >= 60 && channelsCollectionView.frame.width > 0
        }
        return true
    }

    public var isLiveMiniStageExpandedForTesting: Bool {
        isLiveMiniStageExpanded
            && !liveMiniStageContainer.isHidden
            && (liveMiniStageHeightConstraint?.constant ?? 0) > 0
    }

    public var liveMiniStageHeightForTesting: CGFloat {
        guard !liveMiniStageContainer.isHidden else { return 0 }
        let frameH = liveMiniStageContainer.bounds.height
        return frameH > 0 ? frameH : (liveMiniStageHeightConstraint?.constant ?? 0)
    }

    public var liveMiniStageHasDownloadOrFavoriteForTesting: Bool { false }

    public func selectChannelForTesting(at index: Int) {
        loadViewIfNeeded()
        if !hasLoadedInitialChannels {
            hasLoadedInitialChannels = true
            needsStateRefreshWhenVisible = false
            reloadSourcesAndChannels()
        }
        let items = channelsDataSource.snapshot().itemIdentifiers
        guard index >= 0, index < items.count else { return }
        let channel = items[index]
        let ip = IndexPath(item: index, section: 0)
        let cell = channelsCollectionView.cellForItem(at: ip)
        selectLiveChannel(channel, sourceCardView: cell, animated: false)
        view.layoutIfNeeded()
    }

    // MARK: - Init / Deinit

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
        probeTask?.cancel()
        epgLoadTask?.cancel()
        liveResolveTask?.cancel()
        if !isLiveSessionHandedOff, let session = liveSharedSession {
            Task { @MainActor in
                session.teardown()
            }
        }
        if let observer = postureObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Locked Public API

    public func presentImportLiveSource() {
        addStandaloneLiveSourceTapped()
    }

    public func presentManageLiveSources() {
        openStandaloneLiveManager()
    }

    public func refreshActiveLivePlaylist() {
        MarcoHaptics.selection()
        loadChannelsForActiveSource()
    }

    public func toggleHideUnreachable() {
        MarcoHaptics.selection()
        store.storage.updatePreferences { prefs in
            prefs.liveHideUnreachable.toggle()
        }
        lastAppliedHideUnreachable = store.storage.preferences().liveHideUnreachable
        NotificationCenter.default.post(name: .marcoStateDidChange, object: store)
        rebuildSourceDropdownMenu()
        applyGroupsAndChannels()
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "电视直播"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        setupTopBarAndSearch()
        setupLiveMiniStage()
        setupDualColumnBrowser()
        if #available(iOS 15.0, *) {
            setContentScrollView(channelsCollectionView, for: .all)
        }
        applyAdaptiveLayout(for: traitCollection)
        applyBottomInsets()
        rebuildSourceDropdownMenu()

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStateChanged),
            name: .marcoStateDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleStateChanged),
            name: .marcoPrivacyDidChange,
            object: nil
        )
        postureObserver = NotificationCenter.default.addObserver(
            forName: .marcoDevicePostureDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded else { return }
                self.applyAdaptiveLayout(for: self.traitCollection)
                self.applyBottomInsets()
                if self.isLiveMiniStageExpanded {
                    self.liveMiniStageHeightConstraint?.constant = self.expandedLiveMiniStageHeight(for: self.view.bounds.size)
                }
                self.channelsCollectionView?.collectionViewLayout.invalidateLayout()
                self.groupTreeCollectionView?.collectionViewLayout.invalidateLayout()
            }
        }
        needsStateRefreshWhenVisible = true
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyAdaptiveLayout(for: traitCollection)
        applyBottomInsets()
        if !hasLoadedInitialChannels {
            hasLoadedInitialChannels = true
            needsStateRefreshWhenVisible = false
            reloadSourcesAndChannels()
            return
        }
        if needsStateRefreshWhenVisible {
            needsStateRefreshWhenVisible = false
            refreshIfLiveSignatureChanged()
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        applyAdaptiveLayout(for: traitCollection)
        applyBottomInsets()
        // Defensive reclaim if fullscreen live player dismissed without invoking onReturnToMiniDetail.
        if isLiveSessionHandedOff && presentedViewController == nil {
            isLiveSessionHandedOff = false
            if isLiveMiniStageExpanded, let ch = activePreviewChannel {
                if let session = liveSharedSession, session.isStreamLoaded {
                    reclaimLiveSession(session)
                } else {
                    startLiveMiniStagePlayback(for: ch, lineIndex: activeLineIndex)
                }
            }
        }
    }

    public override func updateViewConstraints() {
        MarcoFormFactorPostureCoordinator.shared.touchReservedRegionsForUIKitTracking(on: view)
        super.updateViewConstraints()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyAdaptiveLayout(for: traitCollection)
        applyBottomInsets()
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyAdaptiveLayout(for: traitCollection)
        applyBottomInsets()
    }

    public override func viewWillTransition(to size: CGSize, with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        guard isViewLoaded else { return }
        coordinator.animate(alongsideTransition: { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.applyAdaptiveLayout(for: self.traitCollection, targetSize: size)
            self.applyBottomInsets(targetSize: size)
            if self.isLiveMiniStageExpanded {
                self.liveMiniStageHeightConstraint?.constant = self.expandedLiveMiniStageHeight(for: size)
            }
            self.channelsCollectionView?.collectionViewLayout.invalidateLayout()
            self.groupTreeCollectionView?.collectionViewLayout.invalidateLayout()
            self.view.layoutIfNeeded()
        })
    }

    public override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if !isLiveSessionHandedOff, let session = liveSharedSession, !session.avEngine.state.isPipActive {
            session.pause()
        }
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            applyAdaptiveLayout(for: traitCollection)
            applyBottomInsets()
            groupTreeCollectionView?.reloadData()
            channelsCollectionView?.collectionViewLayout.invalidateLayout()
            channelsCollectionView?.reloadData()
            if isLiveMiniStageExpanded {
                liveMiniStageHeightConstraint?.constant = expandedLiveMiniStageHeight(for: view.bounds.size)
            }
        }
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            rebuildSourceDropdownMenu()
        }
    }

    private func applyBottomInsets(targetSize: CGSize? = nil) {
        guard isViewLoaded,
              let groupTree = groupTreeCollectionView,
              let channels = channelsCollectionView
        else { return }
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: targetSize)
        let bottomInset: CGFloat = snapshot.usesBottomFloatingDock ? 96.0 : 24.0
        if abs(groupTree.contentInset.bottom - bottomInset) > 0.5 {
            groupTree.contentInset.bottom = bottomInset
            groupTree.verticalScrollIndicatorInsets.bottom = bottomInset
        }
        if abs(channels.contentInset.bottom - bottomInset) > 0.5 {
            channels.contentInset.bottom = bottomInset
            channels.verticalScrollIndicatorInsets.bottom = bottomInset
        }
    }

    // MARK: - Top Bar & Glass Source Picker Dropdown

    private func setupTopBarAndSearch() {
        inlineHeaderView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(inlineHeaderView)

        sourcePickerGlass.translatesAutoresizingMaskIntoConstraints = false
        sourcePickerGlass.setContentHuggingPriority(.required, for: .horizontal)
        sourcePickerGlass.setContentCompressionResistancePriority(.required, for: .horizontal)
        view.addSubview(sourcePickerGlass)

        sourcePickerButton.translatesAutoresizingMaskIntoConstraints = false
        sourcePickerButton.accessibilityIdentifier = "marco.live.source_picker"
        sourcePickerButton.showsMenuAsPrimaryAction = true
        if #available(iOS 16.0, *) {
            sourcePickerButton.preferredMenuElementOrder = .fixed
        }
        sourcePickerButton.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        sourcePickerButton.titleLabel?.numberOfLines = 1
        sourcePickerButton.titleLabel?.lineBreakMode = .byTruncatingTail
        sourcePickerButton.setTitleColor(MarcoColors.primaryText, for: .normal)
        sourcePickerButton.tintColor = MarcoColors.accentTint
        sourcePickerButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 11, bottom: 6, right: 11)
        sourcePickerButton.setContentHuggingPriority(.required, for: .horizontal)
        sourcePickerButton.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        sourcePickerGlass.contentView.addSubview(sourcePickerButton)

        inlineSearchBar.translatesAutoresizingMaskIntoConstraints = false
        inlineSearchBar.searchBarStyle = .minimal
        inlineSearchBar.placeholder = "搜索频道名称、分组或正在播出的节目"
        inlineSearchBar.returnKeyType = .search
        inlineSearchBar.delegate = self
        inlineSearchBar.searchTextField.backgroundColor = MarcoColors.subtleFill
        inlineSearchBar.searchTextField.layer.cornerRadius = 11
        inlineSearchBar.searchTextField.layer.cornerCurve = .continuous
        inlineSearchBar.searchTextField.clipsToBounds = true
        view.addSubview(inlineSearchBar)

        probeProgressBanner.translatesAutoresizingMaskIntoConstraints = false
        probeProgressBanner.backgroundColor = MarcoColors.subtleFill
        probeProgressBanner.applyContinuousCorners(10)
        probeProgressBanner.clipsToBounds = true
        view.addSubview(probeProgressBanner)

        probeProgressLabel.translatesAutoresizingMaskIntoConstraints = false
        probeProgressLabel.font = MarcoTypography.badge
        probeProgressLabel.textColor = MarcoColors.secondaryText
        probeProgressBanner.addSubview(probeProgressLabel)

        probeProgressBar.translatesAutoresizingMaskIntoConstraints = false
        probeProgressBar.progressTintColor = MarcoColors.accentTint
        probeProgressBar.trackTintColor = MarcoColors.separator
        probeProgressBanner.addSubview(probeProgressBar)

        let probeH = probeProgressBanner.heightAnchor.constraint(equalToConstant: 0)
        probeBannerHeightConstraint = probeH

        let guide = view.safeAreaLayoutGuide

        let probeSafeLead = probeProgressBanner.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12)
        let probeSafeTrail = probeProgressBanner.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12)
        probeSafeHorizontalConstraints = [probeSafeLead, probeSafeTrail]
        let probeDuoLead = probeProgressBanner.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12)
        let probeDuoTrail = probeProgressBanner.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -100)
        probeDuoLeadingConstraint = probeDuoLead
        probeDuoTrailingConstraint = probeDuoTrail

        NSLayoutConstraint.activate([
            sourcePickerGlass.heightAnchor.constraint(equalToConstant: 36),
            sourcePickerButton.topAnchor.constraint(equalTo: sourcePickerGlass.contentView.topAnchor),
            sourcePickerButton.leadingAnchor.constraint(equalTo: sourcePickerGlass.contentView.leadingAnchor),
            sourcePickerButton.trailingAnchor.constraint(equalTo: sourcePickerGlass.contentView.trailingAnchor),
            sourcePickerButton.bottomAnchor.constraint(equalTo: sourcePickerGlass.contentView.bottomAnchor),

            inlineSearchBar.heightAnchor.constraint(equalToConstant: 38),

            probeProgressBanner.topAnchor.constraint(equalTo: inlineSearchBar.bottomAnchor, constant: 4),
            probeSafeLead,
            probeSafeTrail,
            probeH,

            probeProgressLabel.topAnchor.constraint(equalTo: probeProgressBanner.topAnchor, constant: 6),
            probeProgressLabel.leadingAnchor.constraint(equalTo: probeProgressBanner.leadingAnchor, constant: 10),
            probeProgressLabel.trailingAnchor.constraint(equalTo: probeProgressBanner.trailingAnchor, constant: -10),

            probeProgressBar.topAnchor.constraint(equalTo: probeProgressLabel.bottomAnchor, constant: 5),
            probeProgressBar.leadingAnchor.constraint(equalTo: probeProgressLabel.leadingAnchor),
            probeProgressBar.trailingAnchor.constraint(equalTo: probeProgressLabel.trailingAnchor),
        ])

        compactHeaderConstraints = [
            inlineHeaderView.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6),
            inlineHeaderView.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            inlineHeaderView.trailingAnchor.constraint(lessThanOrEqualTo: sourcePickerGlass.leadingAnchor, constant: -8),

            sourcePickerGlass.centerYAnchor.constraint(equalTo: inlineHeaderView.centerYAnchor),
            sourcePickerGlass.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            sourcePickerGlass.widthAnchor.constraint(lessThanOrEqualToConstant: 196),

            inlineSearchBar.topAnchor.constraint(equalTo: inlineHeaderView.bottomAnchor, constant: 6),
            inlineSearchBar.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 8),
            inlineSearchBar.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -8),
        ]

        regularHeaderConstraints = [
            inlineSearchBar.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6),
            inlineSearchBar.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12),
            inlineSearchBar.trailingAnchor.constraint(equalTo: sourcePickerGlass.leadingAnchor, constant: -10),

            sourcePickerGlass.centerYAnchor.constraint(equalTo: inlineSearchBar.centerYAnchor),
            sourcePickerGlass.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),
            sourcePickerGlass.widthAnchor.constraint(lessThanOrEqualToConstant: 260),
        ]

        let duoCY = inlineHeaderView.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        let duoH = inlineHeaderView.heightAnchor.constraint(equalToConstant: 44.0)
        duoH.priority = UILayoutPriority(999)
        let duoLead = inlineHeaderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        let duoTrail = sourcePickerGlass.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -116.0)
        let duoSearchTop = inlineSearchBar.topAnchor.constraint(equalTo: view.topAnchor, constant: 76.0)
        let duoSearchLead = inlineSearchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12.0)
        let duoSearchTrail = inlineSearchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -100.0)
        duoInlineHeaderCenterYConstraint = duoCY
        duoInlineHeaderHeightConstraint = duoH
        duoInlineHeaderLeadingConstraint = duoLead
        duoSourcePickerTrailingConstraint = duoTrail
        duoSearchTopConstraint = duoSearchTop
        duoSearchLeadingConstraint = duoSearchLead
        duoSearchTrailingConstraint = duoSearchTrail

        duoHeaderConstraints = [
            duoCY,
            duoH,
            duoLead,
            inlineHeaderView.trailingAnchor.constraint(lessThanOrEqualTo: sourcePickerGlass.leadingAnchor, constant: -8),

            sourcePickerGlass.centerYAnchor.constraint(equalTo: inlineHeaderView.centerYAnchor),
            duoTrail,
            sourcePickerGlass.widthAnchor.constraint(lessThanOrEqualToConstant: 210),

            duoSearchTop,
            duoSearchLead,
            duoSearchTrail,
        ]
    }

    private func rebuildSourceDropdownMenu() {
        let prefs = store.storage.preferences()
        let activeName: String = {
            if sources.isEmpty { return "暂无源" }
            let idx = min(max(0, selectedSourceIndex), sources.count - 1)
            let raw = sources[idx].name.trimmingCharacters(in: .whitespacesAndNewlines)
            return raw.isEmpty ? "默认源" : raw
        }()
        let compactLabel = activeName.count > 9 ? "\(activeName.prefix(8))…" : activeName
        let displayName = (traitCollection.horizontalSizeClass == .regular) ? activeName : compactLabel
        let prefixIcon = MarcoSymbols.image(
            "antenna.radiowaves.left.and.right",
            pointSize: 13,
            weight: .semibold,
            hierarchicalColor: MarcoColors.accentTint
        )
        sourcePickerButton.setImage(prefixIcon, for: .normal)
        sourcePickerButton.setTitle(" 直播源: \(displayName) ▾", for: .normal)
        sourcePickerButton.setTitleColor(MarcoColors.primaryText, for: .normal)
        sourcePickerButton.accessibilityLabel = "切换直播源：\(activeName)"

        let sourceActions: [UIAction]
        if sources.isEmpty {
            sourceActions = [
                UIAction(title: "暂无可用直播源", attributes: .disabled) { _ in }
            ]
        } else {
            sourceActions = sources.enumerated().map { idx, src in
                let label = src.group.isEmpty ? src.name : "\(src.name) · \(src.group)"
                return UIAction(
                    title: label,
                    state: idx == selectedSourceIndex ? .on : .off
                ) { [weak self] _ in
                    guard let self = self else { return }
                    MarcoHaptics.selection()
                    self.selectedSourceIndex = idx
                    self.rebuildSourceDropdownMenu()
                    self.loadChannelsForActiveSource()
                }
            }
        }

        let probeActionTitle = isProbingChannels ? "停止频道测速" : "刷新全部频道测速"
        let utilityActions: [UIAction] = [
            UIAction(
                title: probeActionTitle,
                image: UIImage(systemName: "speedometer")
            ) { [weak self] _ in
                self?.toggleChannelProbeTapped()
            },
            UIAction(
                title: "智能 13 分组",
                image: UIImage(systemName: "sparkles"),
                state: prefs.liveAutoCategorize ? .on : .off
            ) { [weak self] _ in
                guard let self = self else { return }
                self.store.storage.updatePreferences { $0.liveAutoCategorize.toggle() }
                self.lastAppliedLiveSignature = self.computeLiveSignature(for: self.sources)
                self.rebuildSourceDropdownMenu()
                self.loadChannelsForActiveSource()
            },
            UIAction(
                title: "隐藏不可用频道",
                image: UIImage(systemName: "eye.slash"),
                state: prefs.liveHideUnreachable ? .on : .off
            ) { [weak self] _ in
                self?.toggleHideUnreachable()
            },
            UIAction(
                title: "管理自定义直播源",
                image: UIImage(systemName: "slider.horizontal.3")
            ) { [weak self] _ in
                self?.presentManageLiveSources()
            },
            UIAction(
                title: "添加独立直播源",
                image: UIImage(systemName: "plus.circle")
            ) { [weak self] _ in
                self?.presentImportLiveSource()
            },
            UIAction(
                title: "刷新当前直播列表",
                image: UIImage(systemName: "arrow.clockwise")
            ) { [weak self] _ in
                self?.refreshActiveLivePlaylist()
            },
        ]

        let sourceSection = UIMenu(title: "选择直播源", options: .displayInline, children: sourceActions)
        let utilitySection = UIMenu(title: "", options: .displayInline, children: utilityActions)
        sourcePickerButton.menu = UIMenu(title: "", children: [sourceSection, utilitySection])
    }

    // MARK: - Card-Expanding Upper 16:9 Live Mini-Stage (ZERO Download / ZERO Favorite!)

    private func setupLiveMiniStage() {
        liveMiniStageContainer.translatesAutoresizingMaskIntoConstraints = false
        liveMiniStageContainer.backgroundColor = .black
        liveMiniStageContainer.clipsToBounds = true
        liveMiniStageContainer.isHidden = true
        liveMiniStageContainer.accessibilityIdentifier = "marco.live.mini_stage"
        view.addSubview(liveMiniStageContainer)

        let stageH = liveMiniStageContainer.heightAnchor.constraint(equalToConstant: 0)
        liveMiniStageHeightConstraint = stageH

        liveMiniStageCard.translatesAutoresizingMaskIntoConstraints = false
        liveMiniStageCard.backgroundColor = .black
        liveMiniStageCard.clipsToBounds = true
        liveMiniStageContainer.addSubview(liveMiniStageCard)

        liveMiniVideoHost.translatesAutoresizingMaskIntoConstraints = false
        liveMiniVideoHost.backgroundColor = .black
        liveMiniVideoHost.clipsToBounds = true
        let stageTap = UITapGestureRecognizer(target: self, action: #selector(handleLiveStageVideoTap))
        liveMiniVideoHost.addGestureRecognizer(stageTap)
        liveMiniStageCard.addSubview(liveMiniVideoHost)

        // Centered fallback / demo badge view behind/above video before first frame arrives
        liveStageFallbackView.translatesAutoresizingMaskIntoConstraints = false
        liveStageFallbackView.backgroundColor = UIColor(red: 0.06, green: 0.07, blue: 0.10, alpha: 1.0)
        liveStageFallbackView.isUserInteractionEnabled = false
        liveMiniStageCard.addSubview(liveStageFallbackView)

        liveStageFallbackBadge.translatesAutoresizingMaskIntoConstraints = false
        liveStageFallbackView.addSubview(liveStageFallbackBadge)

        liveStageFallbackHintLabel.translatesAutoresizingMaskIntoConstraints = false
        liveStageFallbackHintLabel.font = MarcoTypography.caption
        liveStageFallbackHintLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        liveStageFallbackHintLabel.textAlignment = .center
        liveStageFallbackView.addSubview(liveStageFallbackHintLabel)

        liveStageTopScrim.translatesAutoresizingMaskIntoConstraints = false
        liveStageBottomScrim.translatesAutoresizingMaskIntoConstraints = false
        liveMiniStageCard.addSubview(liveStageTopScrim)
        liveMiniStageCard.addSubview(liveStageBottomScrim)

        // Top HUD row (Live dot + channel title + EPG subtitle + Close button)
        liveStageTopBar.translatesAutoresizingMaskIntoConstraints = false
        liveMiniStageCard.addSubview(liveStageTopBar)

        liveStageLiveDot.translatesAutoresizingMaskIntoConstraints = false
        liveStageLiveDot.backgroundColor = UIColor(red: 1.0, green: 0.23, blue: 0.19, alpha: 1.0)
        liveStageLiveDot.applyContinuousCorners(3.5)
        liveStageTopBar.addSubview(liveStageLiveDot)

        liveStageTitleLabel.translatesAutoresizingMaskIntoConstraints = false
        liveStageTitleLabel.font = UIFont.systemFont(ofSize: 14, weight: .bold)
        liveStageTitleLabel.textColor = .white
        liveStageTitleLabel.numberOfLines = 1
        liveStageTitleLabel.lineBreakMode = .byTruncatingTail
        liveStageTopBar.addSubview(liveStageTitleLabel)

        liveStageSubtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        liveStageSubtitleLabel.font = UIFont.systemFont(ofSize: 11, weight: .medium)
        liveStageSubtitleLabel.textColor = UIColor.white.withAlphaComponent(0.78)
        liveStageSubtitleLabel.numberOfLines = 1
        liveStageSubtitleLabel.lineBreakMode = .byTruncatingTail
        liveStageTopBar.addSubview(liveStageSubtitleLabel)

        liveStageCloseButton.translatesAutoresizingMaskIntoConstraints = false
        liveStageCloseButton.accessibilityIdentifier = "marco.live.mini_stage.close"
        liveStageCloseButton.accessibilityLabel = "收起直播画面"
        liveStageCloseButton.setImage(
            MarcoSymbols.image("xmark", pointSize: 13, weight: .bold, hierarchicalColor: .white),
            for: .normal
        )
        liveStageCloseButton.backgroundColor = UIColor.black.withAlphaComponent(0.42)
        liveStageCloseButton.applyContinuousCorners(15)
        liveStageCloseButton.addTarget(self, action: #selector(collapseLiveMiniStageTapped), for: .touchUpInside)
        liveStageTopBar.addSubview(liveStageCloseButton)

        liveStageSpinner.translatesAutoresizingMaskIntoConstraints = false
        liveStageSpinner.color = .white
        liveStageSpinner.hidesWhenStopped = true
        liveMiniStageCard.addSubview(liveStageSpinner)

        // Bottom Controls Bar: Mute, Line Switcher, Cast, [Spacer], Portrait Play, Fullscreen Landscape
        // STRICTLY ZERO DOWNLOAD BUTTON / ZERO FAVORITE BUTTON!
        styleStageIconButton(
            liveStageMuteButton,
            symbol: "speaker.wave.2.fill",
            accessibilityLabel: "静音切换",
            identifier: "marco.live.mini_stage.mute"
        )
        liveStageMuteButton.addTarget(self, action: #selector(toggleLiveMuteTapped), for: .touchUpInside)

        styleStagePillButton(
            liveStageLineButton,
            title: "源1",
            symbol: nil,
            accessibilityLabel: "切换直播线路",
            identifier: "marco.live.mini_stage.line_switcher"
        )
        liveStageLineButton.addTarget(self, action: #selector(cycleLiveLineTapped), for: .touchUpInside)

        styleStageIconButton(
            liveStageCastButton,
            symbol: "airplayvideo",
            accessibilityLabel: "投屏播放",
            identifier: "marco.live.mini_stage.cast"
        )
        liveStageCastButton.addTarget(self, action: #selector(openLiveCastTapped), for: .touchUpInside)

        let flexSpacer = UIView()
        flexSpacer.setContentHuggingPriority(.fittingSizeLevel, for: .horizontal)
        flexSpacer.setContentCompressionResistancePriority(.fittingSizeLevel, for: .horizontal)

        styleStagePillButton(
            liveStagePortraitButton,
            title: "竖屏",
            symbol: "rectangle.portrait",
            accessibilityLabel: "竖屏播放",
            identifier: "marco.live.mini_stage.portrait_play"
        )
        liveStagePortraitButton.addTarget(self, action: #selector(openLivePortraitTapped), for: .touchUpInside)

        styleStagePillButton(
            liveStageLandscapeButton,
            title: "横屏",
            symbol: "arrow.up.left.and.arrow.down.right",
            accessibilityLabel: "全屏横屏播放",
            identifier: "marco.live.mini_stage.landscape_play",
            emphasized: true
        )
        liveStageLandscapeButton.addTarget(self, action: #selector(openLiveLandscapeTapped), for: .touchUpInside)

        liveStageBottomBar.translatesAutoresizingMaskIntoConstraints = false
        liveStageBottomBar.axis = .horizontal
        liveStageBottomBar.alignment = .center
        liveStageBottomBar.spacing = 7
        liveStageBottomBar.addArrangedSubview(liveStageMuteButton)
        liveStageBottomBar.addArrangedSubview(liveStageLineButton)
        liveStageBottomBar.addArrangedSubview(liveStageCastButton)
        liveStageBottomBar.addArrangedSubview(flexSpacer)
        liveStageBottomBar.addArrangedSubview(liveStagePortraitButton)
        liveStageBottomBar.addArrangedSubview(liveStageLandscapeButton)
        liveMiniStageCard.addSubview(liveStageBottomBar)

        let stageLead = liveMiniStageContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let stageTrail = liveMiniStageContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        liveMiniStageLeadingConstraint = stageLead
        liveMiniStageTrailingConstraint = stageTrail

        NSLayoutConstraint.activate([
            liveMiniStageContainer.topAnchor.constraint(equalTo: probeProgressBanner.bottomAnchor, constant: 4),
            stageLead,
            stageTrail,
            stageH,

            liveMiniStageCard.topAnchor.constraint(equalTo: liveMiniStageContainer.topAnchor),
            liveMiniStageCard.leadingAnchor.constraint(equalTo: liveMiniStageContainer.leadingAnchor),
            liveMiniStageCard.trailingAnchor.constraint(equalTo: liveMiniStageContainer.trailingAnchor),
            liveMiniStageCard.bottomAnchor.constraint(equalTo: liveMiniStageContainer.bottomAnchor),

            liveMiniVideoHost.topAnchor.constraint(equalTo: liveMiniStageCard.topAnchor),
            liveMiniVideoHost.leadingAnchor.constraint(equalTo: liveMiniStageCard.leadingAnchor),
            liveMiniVideoHost.trailingAnchor.constraint(equalTo: liveMiniStageCard.trailingAnchor),
            liveMiniVideoHost.bottomAnchor.constraint(equalTo: liveMiniStageCard.bottomAnchor),

            liveStageFallbackView.topAnchor.constraint(equalTo: liveMiniStageCard.topAnchor),
            liveStageFallbackView.leadingAnchor.constraint(equalTo: liveMiniStageCard.leadingAnchor),
            liveStageFallbackView.trailingAnchor.constraint(equalTo: liveMiniStageCard.trailingAnchor),
            liveStageFallbackView.bottomAnchor.constraint(equalTo: liveMiniStageCard.bottomAnchor),

            liveStageFallbackBadge.centerXAnchor.constraint(equalTo: liveStageFallbackView.centerXAnchor),
            liveStageFallbackBadge.centerYAnchor.constraint(equalTo: liveStageFallbackView.centerYAnchor, constant: -10),
            liveStageFallbackBadge.widthAnchor.constraint(equalToConstant: 56),
            liveStageFallbackBadge.heightAnchor.constraint(equalToConstant: 56),

            liveStageFallbackHintLabel.topAnchor.constraint(equalTo: liveStageFallbackBadge.bottomAnchor, constant: 8),
            liveStageFallbackHintLabel.centerXAnchor.constraint(equalTo: liveStageFallbackView.centerXAnchor),
            liveStageFallbackHintLabel.leadingAnchor.constraint(greaterThanOrEqualTo: liveStageFallbackView.leadingAnchor, constant: 20),
            liveStageFallbackHintLabel.trailingAnchor.constraint(lessThanOrEqualTo: liveStageFallbackView.trailingAnchor, constant: -20),

            liveStageTopScrim.topAnchor.constraint(equalTo: liveMiniStageCard.topAnchor),
            liveStageTopScrim.leadingAnchor.constraint(equalTo: liveMiniStageCard.leadingAnchor),
            liveStageTopScrim.trailingAnchor.constraint(equalTo: liveMiniStageCard.trailingAnchor),
            liveStageTopScrim.heightAnchor.constraint(equalToConstant: 64),

            liveStageBottomScrim.bottomAnchor.constraint(equalTo: liveMiniStageCard.bottomAnchor),
            liveStageBottomScrim.leadingAnchor.constraint(equalTo: liveMiniStageCard.leadingAnchor),
            liveStageBottomScrim.trailingAnchor.constraint(equalTo: liveMiniStageCard.trailingAnchor),
            liveStageBottomScrim.heightAnchor.constraint(equalToConstant: 62),

            liveStageTopBar.topAnchor.constraint(equalTo: liveMiniStageCard.topAnchor, constant: 8),
            liveStageTopBar.leadingAnchor.constraint(equalTo: liveMiniStageCard.leadingAnchor, constant: 12),
            liveStageTopBar.trailingAnchor.constraint(equalTo: liveMiniStageCard.trailingAnchor, constant: -12),
            liveStageTopBar.heightAnchor.constraint(greaterThanOrEqualToConstant: 32),

            liveStageLiveDot.leadingAnchor.constraint(equalTo: liveStageTopBar.leadingAnchor),
            liveStageLiveDot.centerYAnchor.constraint(equalTo: liveStageTitleLabel.centerYAnchor),
            liveStageLiveDot.widthAnchor.constraint(equalToConstant: 7),
            liveStageLiveDot.heightAnchor.constraint(equalToConstant: 7),

            liveStageTitleLabel.topAnchor.constraint(equalTo: liveStageTopBar.topAnchor),
            liveStageTitleLabel.leadingAnchor.constraint(equalTo: liveStageLiveDot.trailingAnchor, constant: 6),
            liveStageTitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: liveStageCloseButton.leadingAnchor, constant: -8),

            liveStageSubtitleLabel.topAnchor.constraint(equalTo: liveStageTitleLabel.bottomAnchor, constant: 1),
            liveStageSubtitleLabel.leadingAnchor.constraint(equalTo: liveStageTitleLabel.leadingAnchor),
            liveStageSubtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: liveStageCloseButton.leadingAnchor, constant: -8),
            liveStageSubtitleLabel.bottomAnchor.constraint(equalTo: liveStageTopBar.bottomAnchor),

            liveStageCloseButton.trailingAnchor.constraint(equalTo: liveStageTopBar.trailingAnchor),
            liveStageCloseButton.centerYAnchor.constraint(equalTo: liveStageTopBar.centerYAnchor),
            liveStageCloseButton.widthAnchor.constraint(equalToConstant: 30),
            liveStageCloseButton.heightAnchor.constraint(equalToConstant: 30),

            liveStageSpinner.centerXAnchor.constraint(equalTo: liveMiniStageCard.centerXAnchor),
            liveStageSpinner.centerYAnchor.constraint(equalTo: liveMiniStageCard.centerYAnchor),

            liveStageBottomBar.leadingAnchor.constraint(equalTo: liveMiniStageCard.leadingAnchor, constant: 10),
            liveStageBottomBar.trailingAnchor.constraint(equalTo: liveMiniStageCard.trailingAnchor, constant: -10),
            liveStageBottomBar.bottomAnchor.constraint(equalTo: liveMiniStageCard.bottomAnchor, constant: -8),
            liveStageBottomBar.heightAnchor.constraint(equalToConstant: 32),

            liveStageMuteButton.widthAnchor.constraint(equalToConstant: 32),
            liveStageMuteButton.heightAnchor.constraint(equalToConstant: 30),
            liveStageCastButton.widthAnchor.constraint(equalToConstant: 32),
            liveStageCastButton.heightAnchor.constraint(equalToConstant: 30),
            liveStageLineButton.heightAnchor.constraint(equalToConstant: 30),
            liveStagePortraitButton.heightAnchor.constraint(equalToConstant: 30),
            liveStageLandscapeButton.heightAnchor.constraint(equalToConstant: 30),
        ])
    }

    private func styleStageIconButton(
        _ button: UIButton,
        symbol: String,
        accessibilityLabel: String,
        identifier: String
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityIdentifier = identifier
        button.setImage(
            MarcoSymbols.image(symbol, pointSize: 13.5, weight: .semibold, hierarchicalColor: .white),
            for: .normal
        )
        button.tintColor = .white
        button.backgroundColor = UIColor.black.withAlphaComponent(0.45)
        button.applyContinuousCorners(15)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    private func styleStagePillButton(
        _ button: UIButton,
        title: String,
        symbol: String?,
        accessibilityLabel: String,
        identifier: String,
        emphasized: Bool = false
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.accessibilityLabel = accessibilityLabel
        button.accessibilityIdentifier = identifier
        if let symbol = symbol {
            button.setImage(
                MarcoSymbols.image(symbol, pointSize: 12, weight: .semibold, hierarchicalColor: .white),
                for: .normal
            )
            button.setTitle(" \(title)", for: .normal)
        } else {
            button.setTitle(title, for: .normal)
        }
        button.setTitleColor(.white, for: .normal)
        button.tintColor = .white
        button.titleLabel?.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        button.backgroundColor = emphasized
            ? MarcoColors.accentTint.withAlphaComponent(0.88)
            : UIColor.black.withAlphaComponent(0.45)
        button.applyContinuousCorners(15)
        button.contentEdgeInsets = UIEdgeInsets(top: 5, left: 10, bottom: 5, right: 10)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
    }

    // MARK: - Dual-Column Browser (Left Fixed Group Rail + Right Channel Cards on BOTH iPhone & iPad)

    private func setupDualColumnBrowser() {
        dualColumnContainer.translatesAutoresizingMaskIntoConstraints = false
        dualColumnContainer.backgroundColor = .clear
        dualColumnContainer.accessibilityIdentifier = "marco.live.dual_column"
        view.addSubview(dualColumnContainer)

        let groupLayout = UICollectionViewCompositionalLayout { _, env in
            let isCompactRail = env.container.effectiveContentSize.width < 120
            let rowHeight: CGFloat = isCompactRail ? 44 : 46
            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(rowHeight))
            )
            let group = NSCollectionLayoutGroup.vertical(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(rowHeight)),
                subitems: [item]
            )
            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = 2
            section.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 16, trailing: 0)
            return section
        }

        groupTreeCollectionView = UICollectionView(frame: .zero, collectionViewLayout: groupLayout)
        groupTreeCollectionView.translatesAutoresizingMaskIntoConstraints = false
        groupTreeCollectionView.backgroundColor = MarcoColors.elevatedSurface
        groupTreeCollectionView.showsVerticalScrollIndicator = false
        groupTreeCollectionView.alwaysBounceVertical = true
        groupTreeCollectionView.delegate = self
        groupTreeCollectionView.register(LiveGroupRailCell.self, forCellWithReuseIdentifier: LiveGroupRailCell.reuseIdentifier)
        groupTreeCollectionView.accessibilityIdentifier = "marco.live.group_rail"
        dualColumnContainer.addSubview(groupTreeCollectionView)

        groupTreeDataSource = UICollectionViewDiffableDataSource<GroupSection, String>(
            collectionView: groupTreeCollectionView
        ) { [weak self] cv, ip, name in
            let cell = cv.dequeueReusableCell(
                withReuseIdentifier: LiveGroupRailCell.reuseIdentifier,
                for: ip
            ) as! LiveGroupRailCell
            let count = self?.groups.first(where: { $0.name == name })?.channels.count ?? 0
            let isSelected = (self?.selectedGroupName == name)
            let isCompactRail = (self?.groupRailWidthConstraint?.constant ?? 86) < 120
            cell.configure(name: name, count: count, isSelected: isSelected, isCompactRail: isCompactRail)
            return cell
        }

        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.backgroundColor = MarcoColors.separator
        dualColumnContainer.addSubview(dividerView)

        let channelsLayout = UICollectionViewCompositionalLayout { _, env in
            let availW = max(env.container.effectiveContentSize.width - 24, 220)
            let isWide = availW >= 460
            let cols: Int = isWide ? max(2, min(3, Int(availW / 250))) : 1
            let rowHeight: CGFloat = isWide ? 96 : 86
            let spacing: CGFloat = isWide ? 10 : 8

            let item = NSCollectionLayoutItem(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0 / CGFloat(cols)), heightDimension: .absolute(rowHeight))
            )
            let group = NSCollectionLayoutGroup.horizontal(
                layoutSize: NSCollectionLayoutSize(widthDimension: .fractionalWidth(1.0), heightDimension: .absolute(rowHeight)),
                subitem: item,
                count: cols
            )
            group.interItemSpacing = .fixed(spacing)

            let section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = spacing
            section.contentInsets = NSDirectionalEdgeInsets(
                top: 8,
                leading: isWide ? 14 : 10,
                bottom: 20,
                trailing: isWide ? 14 : 12
            )
            return section
        }

        channelsCollectionView = UICollectionView(frame: .zero, collectionViewLayout: channelsLayout)
        channelsCollectionView.translatesAutoresizingMaskIntoConstraints = false
        channelsCollectionView.backgroundColor = .clear
        channelsCollectionView.keyboardDismissMode = .onDrag
        channelsCollectionView.alwaysBounceVertical = true
        channelsCollectionView.delegate = self
        channelsCollectionView.register(LiveChannelCardCell.self, forCellWithReuseIdentifier: LiveChannelCardCell.reuseIdentifier)
        channelsCollectionView.accessibilityIdentifier = "marco.live.channel_list"
        dualColumnContainer.addSubview(channelsCollectionView)

        channelsDataSource = UICollectionViewDiffableDataSource<ChannelSection, LiveChannel>(
            collectionView: channelsCollectionView
        ) { [weak self] cv, ip, channel in
            let cell = cv.dequeueReusableCell(
                withReuseIdentifier: LiveChannelCardCell.reuseIdentifier,
                for: ip
            ) as! LiveChannelCardCell
            let sched = self?.epgSchedulesByChannelId[channel.id]
            let isCompactColumn = (cv.bounds.width < 460)
            cell.configure(
                channel: channel,
                schedule: sched,
                isSelected: self?.activePreviewChannel?.id == channel.id,
                isCompactColumn: isCompactColumn
            )
            return cell
        }

        let guide = view.safeAreaLayoutGuide
        let pixelW = 1.0 / max(UIScreen.main.scale, 1.0)
        let railW = groupTreeCollectionView.widthAnchor.constraint(equalToConstant: 86)
        groupRailWidthConstraint = railW
        let divW = dividerView.widthAnchor.constraint(equalToConstant: pixelW)
        dividerWidthConstraint = divW

        let topNormal = dualColumnContainer.topAnchor.constraint(equalTo: liveMiniStageContainer.bottomAnchor)
        let topTabletop = dualColumnContainer.topAnchor.constraint(equalTo: view.topAnchor, constant: 495.0)
        dualColumnTopNormalConstraint = topNormal
        dualColumnTopTabletopConstraint = topTabletop

        let dcSafeLead = dualColumnContainer.leadingAnchor.constraint(equalTo: guide.leadingAnchor)
        let dcSafeTrail = dualColumnContainer.trailingAnchor.constraint(equalTo: guide.trailingAnchor)
        dualColumnSafeHorizontalConstraints = [dcSafeLead, dcSafeTrail]

        let dcDuoLead = dualColumnContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let dcDuoTrail = dualColumnContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        dualColumnDuoLeadingConstraint = dcDuoLead
        dualColumnDuoTrailingConstraint = dcDuoTrail

        NSLayoutConstraint.activate([
            topNormal,
            dcSafeLead,
            dcSafeTrail,
            dualColumnContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            groupTreeCollectionView.topAnchor.constraint(equalTo: dualColumnContainer.topAnchor),
            groupTreeCollectionView.leadingAnchor.constraint(equalTo: dualColumnContainer.leadingAnchor),
            railW,
            groupTreeCollectionView.bottomAnchor.constraint(equalTo: dualColumnContainer.bottomAnchor),

            dividerView.topAnchor.constraint(equalTo: dualColumnContainer.topAnchor),
            dividerView.leadingAnchor.constraint(equalTo: groupTreeCollectionView.trailingAnchor),
            divW,
            dividerView.bottomAnchor.constraint(equalTo: dualColumnContainer.bottomAnchor),

            channelsCollectionView.topAnchor.constraint(equalTo: dualColumnContainer.topAnchor),
            channelsCollectionView.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor),
            channelsCollectionView.trailingAnchor.constraint(equalTo: dualColumnContainer.trailingAnchor),
            channelsCollectionView.bottomAnchor.constraint(equalTo: dualColumnContainer.bottomAnchor),
        ])
    }

    private func applyAdaptiveLayout(for traits: UITraitCollection, targetSize: CGSize? = nil) {
        guard isViewLoaded else { return }
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: targetSize)
        let isPadRegularNav = snapshot.usesTopGlassCapsuleNav
            || (!snapshot.isAnyDuoPosture && traits.horizontalSizeClass == .regular)
        let previousRegular = isRegularLayoutActive
        isRegularLayoutActive = isPadRegularNav

        let pixelW = 1.0 / max(UIScreen.main.scale, 1.0)

        if snapshot.isAnyDuoPosture && !isPadRegularNav {
            NSLayoutConstraint.deactivate(compactHeaderConstraints)
            NSLayoutConstraint.deactivate(regularHeaderConstraints)
            NSLayoutConstraint.activate(duoHeaderConstraints)
            inlineHeaderView.isHidden = false

            let header = snapshot.statusHeaderGeometry
            let row1CenterY = CGFloat(header.rowCenterY > 0.0 ? header.rowCenterY : Double(snapshot.topRowCenterY > 0 ? snapshot.topRowCenterY : 48.0))
            let belowStatusMinY = max(CGFloat(header.contentBelowStatusMinY), row1CenterY + 22.0)
            let physSafeLeft = view.window?.safeAreaInsets.left ?? view.safeAreaInsets.left
            let physSafeRight = view.window?.safeAreaInsets.right ?? view.safeAreaInsets.right
            let dockBand = CGFloat(DuoPostureLayoutMath.defaultVerticalDockPhysicalBandWidth)
            let dockGap = CGFloat(DuoPostureLayoutMath.defaultVerticalDockContentGap)

            let contentLeadClear: CGFloat = (snapshot.usesVerticalSideDock && snapshot.verticalBarEdge == .leading)
                ? (max(physSafeLeft, dockBand) + dockGap)
                : 0.0
            let contentTrailClear: CGFloat = (snapshot.usesVerticalSideDock && snapshot.verticalBarEdge == .trailing)
                ? (max(physSafeRight, dockBand) + dockGap)
                : 0.0

            let headerLead = max(20.0, CGFloat(header.topRowLeadingAvoidance))
            let headerTrail = max(20.0, CGFloat(header.topRowTrailingAvoidance))
            let searchLead = max(contentLeadClear, 12.0)
            let searchTrail = max(contentTrailClear, 12.0)

            if let cy = duoInlineHeaderCenterYConstraint, abs(cy.constant - row1CenterY) > 0.5 {
                cy.constant = row1CenterY
            }
            if let h = duoInlineHeaderHeightConstraint, abs(h.constant - 44.0) > 0.5 {
                h.constant = 44.0
            }
            if let lead = duoInlineHeaderLeadingConstraint, abs(lead.constant - headerLead) > 0.5 {
                lead.constant = headerLead
            }
            if let trail = duoSourcePickerTrailingConstraint, abs(trail.constant - (-headerTrail)) > 0.5 {
                trail.constant = -headerTrail
            }
            if let stTop = duoSearchTopConstraint, abs(stTop.constant - belowStatusMinY) > 0.5 {
                stTop.constant = belowStatusMinY
            }
            if let sl = duoSearchLeadingConstraint, abs(sl.constant - searchLead) > 0.5 {
                sl.constant = searchLead
            }
            if let st = duoSearchTrailingConstraint, abs(st.constant - (-searchTrail)) > 0.5 {
                st.constant = -searchTrail
            }

            NSLayoutConstraint.deactivate(probeSafeHorizontalConstraints)
            if let pl = probeDuoLeadingConstraint {
                if abs(pl.constant - searchLead) > 0.5 { pl.constant = searchLead }
                pl.isActive = true
            }
            if let pt = probeDuoTrailingConstraint {
                if abs(pt.constant - (-searchTrail)) > 0.5 { pt.constant = -searchTrail }
                pt.isActive = true
            }

            if let sl = liveMiniStageLeadingConstraint, abs(sl.constant - contentLeadClear) > 0.5 {
                sl.constant = contentLeadClear
            }
            if let st = liveMiniStageTrailingConstraint, abs(st.constant - (-contentTrailClear)) > 0.5 {
                st.constant = -contentTrailClear
            }

            NSLayoutConstraint.deactivate(dualColumnSafeHorizontalConstraints)
            if let dcl = dualColumnDuoLeadingConstraint {
                if abs(dcl.constant - contentLeadClear) > 0.5 { dcl.constant = contentLeadClear }
                dcl.isActive = true
            }
            if let dct = dualColumnDuoTrailingConstraint {
                if abs(dct.constant - (-contentTrailClear)) > 0.5 { dct.constant = -contentTrailClear }
                dct.isActive = true
            }

            // V22 Hover Postures:
            // - Tabletop (`y = 455..495pt`): if mini stage is expanded in upper pane, keep dual-column browser strictly below `495pt`.
            // - Book (`x = 455..495pt`): left pane hosts group rail (0..455pt), 40pt crease is empty clear gap, right pane hosts channel grid (495..867pt).
            let useTabletopSplit = snapshot.isDuoTabletop && isLiveMiniStageExpanded && snapshot.bottomDeckPaneRect.minY > 1
            if useTabletopSplit {
                dualColumnTopNormalConstraint?.isActive = false
                if let tt = dualColumnTopTabletopConstraint {
                    if abs(tt.constant - snapshot.bottomDeckPaneRect.minY) > 0.5 {
                        tt.constant = snapshot.bottomDeckPaneRect.minY
                    }
                    tt.isActive = true
                }
            } else {
                dualColumnTopTabletopConstraint?.isActive = false
                dualColumnTopNormalConstraint?.isActive = true
            }

            if snapshot.isDuoBook && snapshot.leadingPaneRect.width > 1 && snapshot.hingeOcclusionRect.width > 1 {
                let leftPaneW = max(120.0, snapshot.leadingPaneRect.maxX - contentLeadClear)
                let creaseW = snapshot.hingeOcclusionRect.width
                preferredGroupRailWidth = leftPaneW
                preferredDividerWidth = creaseW
                preferredDividerColor = .clear
            } else {
                preferredGroupRailWidth = (snapshot.isDuoInnerLandscape || snapshot.isDuoInnerPortrait) ? 168.0 : 86.0
                preferredDividerWidth = pixelW
                preferredDividerColor = MarcoColors.separator
            }
        } else {
            NSLayoutConstraint.deactivate(duoHeaderConstraints)
            NSLayoutConstraint.deactivate(isPadRegularNav ? compactHeaderConstraints : regularHeaderConstraints)
            NSLayoutConstraint.activate(isPadRegularNav ? regularHeaderConstraints : compactHeaderConstraints)

            probeDuoLeadingConstraint?.isActive = false
            probeDuoTrailingConstraint?.isActive = false
            NSLayoutConstraint.activate(probeSafeHorizontalConstraints)

            if let sl = liveMiniStageLeadingConstraint, abs(sl.constant - 0.0) > 0.5 {
                sl.constant = 0.0
            }
            if let st = liveMiniStageTrailingConstraint, abs(st.constant - 0.0) > 0.5 {
                st.constant = 0.0
            }

            dualColumnTopTabletopConstraint?.isActive = false
            dualColumnTopNormalConstraint?.isActive = true
            dualColumnDuoLeadingConstraint?.isActive = false
            dualColumnDuoTrailingConstraint?.isActive = false
            NSLayoutConstraint.activate(dualColumnSafeHorizontalConstraints)

            inlineHeaderView.isHidden = isPadRegularNav
            preferredGroupRailWidth = isPadRegularNav ? 184.0 : 86.0
            preferredDividerWidth = pixelW
            preferredDividerColor = MarcoColors.separator
        }

        updateEmptyGroupRailVisibility()

        if previousRegular != isPadRegularNav {
            rebuildSourceDropdownMenu()
        }
    }

    private func expandedLiveMiniStageHeight(for size: CGSize? = nil) -> CGFloat {
        let sz = size ?? view.bounds.size
        let width = max(sz.width, 320)
        let height = max(sz.height, 480)
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self, overrideSize: size)
        if snapshot.isDuoTabletop && snapshot.topCinemaPaneRect.height > 1 {
            // Fit strictly above the 455..495pt horizontal crease (clearing top header + search bar ~116pt).
            let headerFootprint: CGFloat = max(112.0, probeProgressBanner.frame.maxY + 8.0)
            let availUpper = max(160.0, snapshot.topCinemaPaneRect.maxY - headerFootprint - 8.0)
            return min(availUpper, round(width * 9.0 / 16.0))
        }
        let isPadOrLandscape = snapshot.isPad || snapshot.isDuoInnerLandscape || snapshot.isDuoOuterLandscape
            || (traitCollection.userInterfaceIdiom == .pad) || (width > height)
        if isPadOrLandscape {
            return max(180, min(round(height * 0.36), 280))
        }
        return min(max(round(width * 9.0 / 16.0), 192), 240)
    }

    // MARK: - Data Loading, LiveChannelOrganizer & LiveEpgService

    private func computeLiveSignature(for resolvedSources: [LiveSource]? = nil) -> String {
        let isPriv = store.isPrivacySpaceUnlocked
        let liveSources = resolvedSources ?? store.visibleLiveSources()
        let autoCategorize = store.storage.preferences().liveAutoCategorize
        let sourceSummary = liveSources.map { "\($0.name)|\($0.url)|\($0.inlineContent.count)" }.joined(separator: ";")
        let standaloneStamps = store.storage.standaloneLiveSources(isPrivate: isPriv)
            .filter { $0.enabled }
            .map { "\($0.id):\($0.logoTemplate):\($0.updatedAt)" }
            .joined(separator: ",")
        let privFlag = isPriv ? "1" : "0"
        #if DEBUG || targetEnvironment(simulator)
        let demoFlag = store.isSimulatorDemoMode ? "1" : "0"
        return "\(privFlag)|\(demoFlag)|\(autoCategorize ? 1 : 0)|\(liveSources.count)|\(sourceSummary)|\(standaloneStamps)"
        #else
        return "\(privFlag)|\(autoCategorize ? 1 : 0)|\(liveSources.count)|\(sourceSummary)|\(standaloneStamps)"
        #endif
    }

    private func refreshIfLiveSignatureChanged() {
        let currentSources = store.visibleLiveSources()
        let newSignature = computeLiveSignature(for: currentSources)
        if newSignature != lastAppliedLiveSignature {
            reloadSourcesAndChannels()
            return
        }
        let hideUnreachable = store.storage.preferences().liveHideUnreachable
        if lastAppliedHideUnreachable != hideUnreachable {
            lastAppliedHideUnreachable = hideUnreachable
            rebuildSourceDropdownMenu()
            applyGroupsAndChannels()
        }
    }

    @objc private func handleStateChanged() {
        if viewIfLoaded?.window == nil {
            needsStateRefreshWhenVisible = true
            return
        }
        if !hasLoadedInitialChannels {
            hasLoadedInitialChannels = true
            needsStateRefreshWhenVisible = false
            reloadSourcesAndChannels()
            return
        }
        refreshIfLiveSignatureChanged()
    }

    private func reloadSourcesAndChannels() {
        probeTask?.cancel()
        epgLoadTask?.cancel()
        isProbingChannels = false
        hideProbeProgressBanner()

        sources = store.visibleLiveSources()
        lastAppliedLiveSignature = computeLiveSignature(for: sources)
        lastAppliedHideUnreachable = store.storage.preferences().liveHideUnreachable
        if sources.isEmpty {
            selectedSourceIndex = 0
            rebuildSourceDropdownMenu()
            #if DEBUG || targetEnvironment(simulator)
            if store.isSimulatorDemoMode {
                loadChannelsForActiveSource()
                return
            }
            #endif
            groups = []
            activeEpgUrls = []
            applyGroupsAndChannels()
            return
        }

        selectedSourceIndex = min(max(0, selectedSourceIndex), sources.count - 1)
        rebuildSourceDropdownMenu()
        loadChannelsForActiveSource()
    }

    private func activeStandaloneLogoTemplate(for source: LiveSource) -> String {
        guard source.subscriptionId.hasPrefix("standalone_live:") else { return "" }
        let id = String(source.subscriptionId.dropFirst("standalone_live:".count))
        let isPriv = source.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
        return store.storage.standaloneLiveSources(isPrivate: isPriv).first(where: { $0.id == id })?.logoTemplate ?? ""
    }

    private func loadChannelsForActiveSource() {
        loadTask?.cancel()
        probeTask?.cancel()
        epgLoadTask?.cancel()
        isProbingChannels = false
        hideProbeProgressBanner()
        rebuildSourceDropdownMenu()

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode {
            let organized = LiveChannelOrganizer.organize(
                SimulatorDemoFixtures.liveGroups,
                autoCategorize: store.storage.preferences().liveAutoCategorize,
                mergeDuplicates: true
            )
            groups = organized
            activeEpgUrls = []
            if selectedGroupName.isEmpty || !groups.contains(where: { $0.name == selectedGroupName }) {
                selectedGroupName = groups.first?.name ?? ""
            }
            // Live mini-stage starts collapsed (0pt) until a channel card is tapped.
            applyGroupsAndChannels()
            return
        }
        #endif

        guard selectedSourceIndex < sources.count else {
            groups = []
            activeEpgUrls = []
            applyGroupsAndChannels()
            return
        }
        let source = sources[selectedSourceIndex]
        let logoTemplate = activeStandaloneLogoTemplate(for: source)
        let autoCategorize = store.storage.preferences().liveAutoCategorize

        loadTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let parsed = try await self.store.cmsClient.fetchLivePlaylistWithMetadata(source: source)
                guard !Task.isCancelled else { return }
                let organized = LiveChannelOrganizer.organize(
                    parsed.groups,
                    autoCategorize: autoCategorize,
                    mergeDuplicates: true,
                    logoTemplate: logoTemplate
                )
                self.groups = organized
                self.activeEpgUrls = parsed.epgUrls
                self.epgSchedulesByChannelId = [:]
                if self.selectedGroupName.isEmpty || !organized.contains(where: { $0.name == self.selectedGroupName }) {
                    self.selectedGroupName = organized.first?.name ?? ""
                }
                self.applyGroupsAndChannels()
                self.preloadEpgForVisibleGroup()
            } catch {
                guard !Task.isCancelled else { return }
                self.groups = []
                self.activeEpgUrls = []
                self.applyGroupsAndChannels()
            }
        }
    }

    private func preloadEpgForVisibleGroup() {
        epgLoadTask?.cancel()
        guard !activeEpgUrls.isEmpty else { return }
        let epgUrls = activeEpgUrls
        let visibleChannels = groups.first(where: { $0.name == selectedGroupName })?.channels ?? []
        guard !visibleChannels.isEmpty else { return }

        epgLoadTask = Task { [weak self] in
            await LiveEpgService.shared.loadEpgSources(epgUrls)
            guard !Task.isCancelled, let self = self else { return }
            var loadedMap: [String: EpgChannelSchedule] = [:]
            for ch in visibleChannels.prefix(40) {
                if Task.isCancelled { return }
                if let sched = await LiveEpgService.shared.schedule(for: ch, epgUrls: epgUrls) {
                    loadedMap[ch.id] = sched
                }
            }
            guard !Task.isCancelled, !loadedMap.isEmpty else { return }
            for (k, v) in loadedMap {
                self.epgSchedulesByChannelId[k] = v
            }
            self.applyGroupsAndChannels()
            self.updateLiveMiniStageUI()
        }
    }

    // MARK: - Background Async 5-Tier LiveStreamProber (Off Main Thread)

    @objc private func toggleChannelProbeTapped() {
        MarcoHaptics.selection()
        if isProbingChannels {
            probeTask?.cancel()
            isProbingChannels = false
            hideProbeProgressBanner()
            rebuildSourceDropdownMenu()
            return
        }
        startFiveTierProbe()
    }

    private func showProbeProgressBanner(text: String, fraction: Float) {
        probeProgressLabel.text = text
        probeProgressBar.setProgress(fraction, animated: true)
        if probeBannerHeightConstraint?.constant != 36 {
            probeBannerHeightConstraint?.constant = 36
            UIView.animate(withDuration: 0.2) { self.view.layoutIfNeeded() }
        }
    }

    private func hideProbeProgressBanner() {
        probeBannerHeightConstraint?.constant = 0
        probeProgressBar.setProgress(0, animated: false)
    }

    private func startFiveTierProbe() {
        guard !groups.isEmpty else { return }
        probeTask?.cancel()
        isProbingChannels = true
        rebuildSourceDropdownMenu()

        let currentGroups = groups
        let autoCategorize = store.storage.preferences().liveAutoCategorize
        let logoTpl = selectedSourceIndex < sources.count ? activeStandaloneLogoTemplate(for: sources[selectedSourceIndex]) : ""
        let totalCount = currentGroups.reduce(0) { $0 + $1.channels.count }

        for gIdx in groups.indices {
            for cIdx in groups[gIdx].channels.indices {
                groups[gIdx].channels[cIdx].health = .checking
            }
        }
        applyGroupsAndChannels()
        showProbeProgressBanner(text: "五档并发测速中 0/\(totalCount)…", fraction: 0.02)

        let throttle = LiveProbeProgressThrottle(minInterval: 0.14)
        probeTask = Task.detached(priority: .utility) { [weak self] in
            let organized = await LiveStreamProber.probeAndOrganize(
                currentGroups,
                concurrency: 8,
                timeout: 3.2,
                maxLinesPerChannel: 4,
                autoCategorize: autoCategorize,
                logoTemplate: logoTpl,
                onProgress: { [weak self] progress in
                    guard throttle.shouldEmit(completed: progress.completedChannels, total: progress.totalChannels) else {
                        return
                    }
                    Task { @MainActor [weak self] in
                        guard let self = self, self.isProbingChannels else { return }
                        self.showProbeProgressBanner(
                            text: "测速 \(progress.completedChannels)/\(progress.totalChannels) · 可用 \(progress.reachableChannels) · 失效 \(progress.unreachableChannels)",
                            fraction: Float(progress.fraction)
                        )
                    }
                }
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.groups = organized
                if !organized.contains(where: { $0.name == self.selectedGroupName }) {
                    self.selectedGroupName = organized.first?.name ?? ""
                }
                self.isProbingChannels = false
                self.hideProbeProgressBanner()
                self.rebuildSourceDropdownMenu()
                self.applyGroupsAndChannels()
                MarcoHaptics.success()
            }
        }
    }

    // MARK: - Dual-Column Snapshot Application

    private var hasLiveChannelsToDisplay: Bool {
        let hideUnreachable = store.storage.preferences().liveHideUnreachable
        let displayGroups = hideUnreachable
            ? groups.filter { $0.name != LiveChannelOrganizer.failedGroupName }
            : groups
        guard !displayGroups.isEmpty else { return false }
        if hideUnreachable {
            return displayGroups.contains { group in
                group.channels.contains { $0.health != .unreachable }
            }
        }
        return displayGroups.contains { !$0.channels.isEmpty }
    }

    private func updateEmptyGroupRailVisibility() {
        guard isViewLoaded,
              let groupTree = groupTreeCollectionView
        else { return }
        let showGroupRail = hasLiveChannelsToDisplay
        let targetRailW: CGFloat = showGroupRail ? preferredGroupRailWidth : 0.0
        let targetDividerW: CGFloat = showGroupRail ? preferredDividerWidth : 0.0

        if groupTree.isHidden != !showGroupRail {
            groupTree.isHidden = !showGroupRail
        }
        if dividerView.isHidden != !showGroupRail {
            dividerView.isHidden = !showGroupRail
        }
        dividerView.backgroundColor = showGroupRail ? preferredDividerColor : .clear

        var layoutChanged = false
        if let rw = groupRailWidthConstraint, abs(rw.constant - targetRailW) > 0.5 {
            rw.constant = targetRailW
            layoutChanged = true
        }
        if let dw = dividerWidthConstraint, abs(dw.constant - targetDividerW) > 0.01 {
            dw.constant = targetDividerW
            layoutChanged = true
        }
        if layoutChanged {
            groupTree.collectionViewLayout.invalidateLayout()
            channelsCollectionView?.collectionViewLayout.invalidateLayout()
        }
    }

    private func applyGroupsAndChannels() {
        let hideUnreachable = store.storage.preferences().liveHideUnreachable
        let displayGroups = hideUnreachable
            ? groups.filter { $0.name != LiveChannelOrganizer.failedGroupName }
            : groups

        if !displayGroups.isEmpty && !displayGroups.contains(where: { $0.name == selectedGroupName }) {
            selectedGroupName = displayGroups.first?.name ?? ""
        }

        // Restore or collapse left group rail BEFORE applying snapshots so dequeued rail cells see the live width.
        updateEmptyGroupRailVisibility()

        // Update Left Vertical Group Rail
        var gSnap = NSDiffableDataSourceSnapshot<GroupSection, String>()
        gSnap.appendSections([.groups])
        gSnap.appendItems(displayGroups.map(\.name), toSection: .groups)
        groupTreeDataSource.apply(gSnap, animatingDifferences: false) { [weak self] in
            guard let self = self else { return }
            self.refreshVisibleGroupRailSelection()
        }

        // Filter Right Channel Cards
        var baseChannels: [LiveChannel]
        if !filterText.isEmpty {
            let lower = filterText.lowercased()
            baseChannels = displayGroups.flatMap(\.channels).filter { ch in
                if ch.name.lowercased().contains(lower) || ch.group.lowercased().contains(lower) {
                    return true
                }
                if let prog = epgSchedulesByChannelId[ch.id]?.currentProgramme()?.title.lowercased(),
                   prog.contains(lower)
                {
                    return true
                }
                return false
            }
        } else {
            baseChannels = displayGroups.first(where: { $0.name == selectedGroupName })?.channels ?? []
        }
        if hideUnreachable {
            baseChannels = baseChannels.filter { $0.health != .unreachable }
        }

        var cSnap = NSDiffableDataSourceSnapshot<ChannelSection, LiveChannel>()
        cSnap.appendSections([.channels])
        cSnap.appendItems(baseChannels, toSection: .channels)
        channelsDataSource.apply(cSnap, animatingDifferences: false)

        if baseChannels.isEmpty && !hasLiveChannelsToDisplay {
            let emptyContainer = UIView()
            let empty = UILabel()
            empty.translatesAutoresizingMaskIntoConstraints = false
            empty.text = groups.isEmpty
                ? "暂无直播源。点击右上角「直播源 ▾」添加您自有的 M3U / TXT 直播源地址，或导入包含直播的订阅源。"
                : "当前直播源暂无可用频道。点击右上角「直播源 ▾」切换直播源、重新测速或取消隐藏失效频道。"
            empty.font = MarcoTypography.body
            empty.textColor = MarcoColors.secondaryText
            empty.textAlignment = .center
            empty.numberOfLines = 0
            emptyContainer.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
                empty.centerYAnchor.constraint(equalTo: emptyContainer.centerYAnchor, constant: -24),
                empty.leadingAnchor.constraint(greaterThanOrEqualTo: emptyContainer.leadingAnchor, constant: 20),
                empty.trailingAnchor.constraint(lessThanOrEqualTo: emptyContainer.trailingAnchor, constant: -20),
                empty.widthAnchor.constraint(lessThanOrEqualToConstant: 320),
            ])
            channelsCollectionView.backgroundView = emptyContainer
        } else {
            channelsCollectionView.backgroundView = nil
        }
    }

    private func refreshVisibleGroupRailSelection() {
        let isCompactRail = (traitCollection.horizontalSizeClass != .regular)
        for ip in groupTreeCollectionView.indexPathsForVisibleItems {
            guard let name = groupTreeDataSource.itemIdentifier(for: ip),
                  let cell = groupTreeCollectionView.cellForItem(at: ip) as? LiveGroupRailCell
            else { continue }
            let count = groups.first(where: { $0.name == name })?.channels.count ?? 0
            cell.configure(name: name, count: count, isSelected: name == selectedGroupName, isCompactRail: isCompactRail)
        }
    }

    private func updateSelectedChannelCells(previousId: String?, currentId: String?) {
        guard previousId != currentId else { return }
        let affectedIds = Set([previousId, currentId].compactMap { $0 })
        guard !affectedIds.isEmpty else { return }
        let isCompactColumn = (traitCollection.horizontalSizeClass != .regular)

        for indexPath in channelsCollectionView.indexPathsForVisibleItems {
            guard let ch = channelsDataSource.itemIdentifier(for: indexPath),
                  affectedIds.contains(ch.id),
                  let cell = channelsCollectionView.cellForItem(at: indexPath) as? LiveChannelCardCell
            else {
                continue
            }
            cell.configure(
                channel: ch,
                schedule: epgSchedulesByChannelId[ch.id],
                isSelected: ch.id == currentId,
                isCompactColumn: isCompactColumn
            )
        }
    }

    private func updateVisibleChannelCell(channelId: String) {
        let isCompactColumn = (traitCollection.horizontalSizeClass != .regular)
        for indexPath in channelsCollectionView.indexPathsForVisibleItems {
            guard let ch = channelsDataSource.itemIdentifier(for: indexPath),
                  ch.id == channelId,
                  let cell = channelsCollectionView.cellForItem(at: indexPath) as? LiveChannelCardCell
            else {
                continue
            }
            cell.configure(
                channel: ch,
                schedule: epgSchedulesByChannelId[ch.id],
                isSelected: activePreviewChannel?.id == ch.id,
                isCompactColumn: isCompactColumn
            )
        }
    }

    // MARK: - Card-Expanding 16:9 Live Mini-Stage & Shared Playback Session (4-Tier Silent Escalation)

    private func selectLiveChannel(_ channel: LiveChannel, sourceCardView: UIView?, animated: Bool = true) {
        let previousId = activePreviewChannel?.id
        activePreviewChannel = channel
        activeLineIndex = 0
        updateSelectedChannelCells(previousId: previousId, currentId: channel.id)

        let wasExpanded = isLiveMiniStageExpanded
        expandLiveMiniStage(from: sourceCardView, animated: animated && !wasExpanded)
        startLiveMiniStagePlayback(for: channel, lineIndex: 0)

        // Fetch EPG on demand for the active channel if not loaded yet
        if epgSchedulesByChannelId[channel.id] == nil && !activeEpgUrls.isEmpty {
            let epgUrls = activeEpgUrls
            Task { [weak self] in
                guard let self = self else { return }
                if let sched = await LiveEpgService.shared.schedule(for: channel, epgUrls: epgUrls) {
                    self.epgSchedulesByChannelId[channel.id] = sched
                    self.updateLiveMiniStageUI()
                    self.updateVisibleChannelCell(channelId: channel.id)
                }
            }
        }
    }

    private func expandLiveMiniStage(from sourceCardView: UIView?, animated: Bool) {
        let targetHeight = expandedLiveMiniStageHeight()
        let alreadyExpanded = isLiveMiniStageExpanded && !liveMiniStageContainer.isHidden
        isLiveMiniStageExpanded = true
        liveMiniStageContainer.isHidden = false
        liveMiniStageHeightConstraint?.constant = targetHeight

        guard animated && !alreadyExpanded && !UIAccessibility.isReduceMotionEnabled else {
            liveMiniStageCard.transform = .identity
            liveMiniStageCard.alpha = 1.0
            view.layoutIfNeeded()
            return
        }

        let sourceRect = sourceCardView.map { $0.convert($0.bounds, to: view) }
        view.layoutIfNeeded()

        if let srcRect = sourceRect,
           liveMiniStageContainer.frame.width > 1,
           liveMiniStageContainer.frame.height > 1
        {
            let targetFrame = liveMiniStageContainer.frame
            let scaleX = max(0.35, min(1.0, srcRect.width / targetFrame.width))
            let scaleY = max(0.30, min(1.0, srcRect.height / targetFrame.height))
            let dx = srcRect.midX - targetFrame.midX
            let dy = srcRect.midY - targetFrame.midY
            liveMiniStageCard.transform = CGAffineTransform(translationX: dx, y: dy).scaledBy(x: scaleX, y: scaleY)
            liveMiniStageCard.alpha = 0.25
        } else {
            liveMiniStageCard.transform = CGAffineTransform(scaleX: 0.94, y: 0.90)
            liveMiniStageCard.alpha = 0.0
        }

        UIView.animate(
            withDuration: 0.36,
            delay: 0,
            usingSpringWithDamping: 0.86,
            initialSpringVelocity: 0.4,
            options: [.curveEaseOut, .allowUserInteraction],
            animations: {
                self.liveMiniStageCard.transform = .identity
                self.liveMiniStageCard.alpha = 1.0
                self.view.layoutIfNeeded()
            }
        )
    }

    @objc private func collapseLiveMiniStageTapped() {
        MarcoHaptics.light()
        collapseLiveMiniStage(animated: true)
    }

    private func collapseLiveMiniStage(animated: Bool) {
        liveResolveTask?.cancel()
        liveResolveTask = nil
        liveStageSpinner.stopAnimating()

        let previousId = activePreviewChannel?.id
        activePreviewChannel = nil
        isLiveMiniStageExpanded = false
        isLiveSessionHandedOff = false

        liveSharedSession?.teardown()
        liveSharedSession = nil

        updateSelectedChannelCells(previousId: previousId, currentId: nil)
        liveMiniStageHeightConstraint?.constant = 0

        let finishCollapse = {
            self.liveMiniStageContainer.isHidden = true
            self.liveMiniStageCard.transform = .identity
            self.liveMiniStageCard.alpha = 1.0
        }

        guard animated && !UIAccessibility.isReduceMotionEnabled else {
            view.layoutIfNeeded()
            finishCollapse()
            return
        }

        UIView.animate(
            withDuration: 0.26,
            delay: 0,
            options: [.curveEaseInOut, .allowUserInteraction],
            animations: {
                self.liveMiniStageCard.alpha = 0.0
                self.view.layoutIfNeeded()
            },
            completion: { _ in
                if !self.isLiveMiniStageExpanded {
                    finishCollapse()
                }
            }
        )
    }

    private func buildLiveLaunchComponents(
        for channel: LiveChannel,
        lineIndex: Int
    ) -> (video: CmsVideo, site: CmsSite, line: CmsLine, context: CinemaPlayerLaunchContext) {
        let hideUnreachable = store.storage.preferences().liveHideUnreachable
        let displayGroups = hideUnreachable
            ? groups.filter { $0.name != LiveChannelOrganizer.failedGroupName }
            : groups
        var flatChannels = displayGroups.flatMap(\.channels)
        if hideUnreachable {
            flatChannels = flatChannels.filter { $0.health != .unreachable }
        }
        let resolvedIndex: Int
        if let foundIdx = flatChannels.firstIndex(where: { $0.id == channel.id }) {
            resolvedIndex = foundIdx
        } else {
            flatChannels.insert(channel, at: 0)
            resolvedIndex = 0
        }

        let episodes = channel.episodes
        let safeEpIdx = min(max(0, lineIndex), max(0, episodes.count - 1))
        let line = CmsLine(id: channel.id, name: channel.name, episodes: episodes)
        let video = CmsVideo(
            id: channel.id,
            title: channel.name,
            poster: channel.logo,
            remarks: channel.group,
            lines: [line]
        )
        let currentSource: LiveSource? = (selectedSourceIndex >= 0 && selectedSourceIndex < sources.count)
            ? sources[selectedSourceIndex]
            : nil
        let isPriv = store.isPrivacySpaceUnlocked || (currentSource?.isEffectivelyPrivate ?? false)
        let site = AppStateStore.makeSyntheticPlaybackSite(key: "live_tv", name: "电视直播", isPrivate: isPriv)
        let context = CinemaPlayerLaunchContext(
            video: video,
            site: site,
            lines: [line],
            initialLineIndex: 0,
            initialEpisodeIndex: safeEpIdx,
            startPositionMs: 0,
            isLive: true,
            isPrivate: isPriv,
            liveChannelName: channel.name,
            directStreamURL: nil,
            directHeaders: [:],
            demoPreviewMode: store.isSimulatorDemoMode,
            liveFlatChannels: flatChannels,
            liveChannelIndex: resolvedIndex,
            liveEpgUrls: activeEpgUrls
        )
        return (video, site, line, context)
    }

    private func ensureLiveSharedSession(for context: CinemaPlayerLaunchContext) -> MarcoSharedPlaybackSession {
        if let existing = liveSharedSession {
            existing.currentContext = context
            existing.currentLineIndex = context.initialLineIndex
            existing.currentEpisodeIndex = context.initialEpisodeIndex
            existing.stageContainerView.transform = .identity
            existing.avLayerView.transform = .identity
            existing.mpvMetalView.transform = .identity
            existing.attachStage(to: liveMiniVideoHost)
            existing.avEngine.delegate = self
            existing.mpvMetalView.delegate = self
            return existing
        }
        let created = MarcoSharedPlaybackSession(context: context)
        created.stageContainerView.transform = .identity
        created.avLayerView.transform = .identity
        created.mpvMetalView.transform = .identity
        created.attachStage(to: liveMiniVideoHost)
        created.avEngine.delegate = self
        created.mpvMetalView.delegate = self
        liveSharedSession = created
        return created
    }

    private func startLiveMiniStagePlayback(for channel: LiveChannel, lineIndex: Int) {
        liveResolveTask?.cancel()
        liveStageGeneration += 1
        let generation = liveStageGeneration

        let episodes = channel.episodes
        let safeLineIdx = min(max(0, lineIndex), max(0, episodes.count - 1))
        activeLineIndex = safeLineIdx

        let built = buildLiveLaunchComponents(for: channel, lineIndex: safeLineIdx)
        let session = ensureLiveSharedSession(for: built.context)
        session.setMuted(isLiveMuted)

        liveStageFallbackBadge.configure(channel: channel)
        liveStageFallbackView.alpha = 1.0
        liveStageFallbackView.isHidden = false
        updateLiveMiniStageUI()

        let episode = safeLineIdx < episodes.count ? episodes[safeLineIdx] : nil
        let rawUrlStr = (episode?.url ?? channel.urls.first ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let headers = episode?.headers ?? [:]

        #if DEBUG || targetEnvironment(simulator)
        if store.isSimulatorDemoMode || rawUrlStr.hasPrefix("demo://") {
            session.avEngine.stop()
            session.mpvMetalView.stop()
            session.isPlaying = false
            session.isStreamLoaded = false
            liveStageSpinner.stopAnimating()
            liveStageFallbackHintLabel.text = "\(channel.name) · 直播信号就绪"
            return
        }
        #endif

        guard let streamUrl = URL(string: rawUrlStr), !rawUrlStr.isEmpty else {
            liveStageSpinner.stopAnimating()
            liveStageFallbackHintLabel.text = "当前线路地址无效，请切换线路"
            return
        }

        liveStageSpinner.startAnimating()
        liveStageFallbackHintLabel.text = "正在连接直播信号…"

        let prefs = store.storage.preferences()
        let adHosts = store.config.ads
        let hardware = DeviceHardwareProfile.current(
            maxPotentialEdrHeadroom: MarcoAvPlayerEngine.potentialEdrHeadroom()
        )
        let streamProfile = StreamFeatureProfile(
            url: rawUrlStr,
            episodeName: episode?.name ?? "源\(safeLineIdx + 1)",
            lineName: channel.group,
            videoTitle: channel.name,
            videoRemarks: channel.qualityBadge,
            subtitleUrl: "",
            isLive: true
        )
        let decision = StreamQualityAutoRouter.route(
            stream: streamProfile,
            headers: headers,
            probe: nil,
            hardware: hardware,
            preferredTierOverride: prefs.preferredDecoderTier,
            preferredMode: prefs.iosEngineMode,
            preferredToneMapping: prefs.hdrToneMapping,
            vocalLoudness: prefs.vocalLoudness,
            mpvAvailable: MarcoMpvMetalView.isRuntimeAvailable
        )

        let streamKey = MarcoSharedPlaybackSession.makeStreamKey(
            siteKey: built.site.key,
            lineIndex: 0,
            episodeIndex: safeLineIdx,
            episodeUrl: rawUrlStr
        )

        liveResolveTask = Task { [weak self] in
            guard let self = self else { return }
            var playableUrl = streamUrl
            var headerProxySid: String?

            if decision.effectiveExecutionTier == .avPlayerProxyWash,
               let scheme = streamUrl.scheme?.lowercased(),
               (scheme == "http" || scheme == "https"),
               let host = streamUrl.host?.lowercased(),
               host != "127.0.0.1" && host != "localhost" && host != "::1"
            {
                if let wrapped = try? await session.headerProxy.registerStreamWithId(
                    url: streamUrl,
                    headers: headers,
                    isLive: true,
                    stripHlsAds: prefs.hlsAdStripEnabled,
                    adHosts: adHosts
                ) {
                    headerProxySid = wrapped.sessionId
                    playableUrl = wrapped.proxyUrl
                }
            }
            guard !Task.isCancelled else { return }

            await MainActor.run { [weak self] in
                guard let self = self,
                      self.liveStageGeneration == generation,
                      !self.isLiveSessionHandedOff
                else { return }
                session.revokeActiveProxyLeases()
                session.activeHeaderProxySessionId = headerProxySid
                session.currentOriginalStreamURL = rawUrlStr
                session.currentResolvedURL = playableUrl
                session.currentResolvedHeaders = headers
                session.loadedStreamKey = streamKey
                session.isStreamLoaded = true
                session.fallbackEscalator = SilentFallbackEscalator(initialTier: decision.effectiveExecutionTier)

                self.startLiveEnginePlayback(
                    session: session,
                    tier: decision.effectiveExecutionTier,
                    plan: decision.adaptivePlan,
                    url: playableUrl,
                    headers: headers,
                    title: channel.name,
                    subtitle: channel.group
                )
            }
        }
    }

    private func startLiveEnginePlayback(
        session: MarcoSharedPlaybackSession,
        tier: IosDecoderTier,
        plan: AdaptivePlaybackPlan,
        url: URL,
        headers: [String: String],
        title: String,
        subtitle: String
    ) {
        session.activeDecoderTier = tier
        session.activeAdaptivePlan = plan
        session.configureActiveEngineVisibility(tier.engineMode)
        session.stageContainerView.transform = .identity
        session.avLayerView.transform = .identity
        session.mpvMetalView.transform = .identity
        session.attachStage(to: liveMiniVideoHost)
        session.avEngine.delegate = self
        session.mpvMetalView.delegate = self

        let prefs = store.storage.preferences()
        let aspect = MarcoVideoAspectMode.fromPreference(prefs.defaultAspectMode)

        switch tier.engineMode {
        case .avplayer:
            session.mpvMetalView.stop()
            session.avLayerView.setAspectMode(aspect)
            session.avEngine.setVocalLoudness(prefs.vocalLoudness)
            session.avEngine.isMuted = isLiveMuted
            session.avEngine.open(
                url: url,
                headers: headers,
                startPositionMs: 0,
                isLive: true,
                title: title,
                subtitle: subtitle,
                autoPlay: true,
                preferredForwardBufferDuration: plan.avPreferredForwardBufferSeconds
            )
        case .mpv:
            session.avEngine.stop()
            session.mpvMetalView.setAspectMode(aspect)
            session.mpvMetalView.setVocalLoudness(prefs.vocalLoudness)
            session.mpvMetalView.setHdrToneMapping(plan.effectiveToneMapping)
            session.mpvMetalView.setExperimentalHdr10NativeEdr(prefs.experimentalHdr10NativeEdr)
            session.mpvMetalView.setAnime4kEnabled(prefs.anime4kLightweight)
            session.mpvMetalView.setVolume(isLiveMuted ? 0.0 : 1.0)
            session.mpvMetalView.applyDecoderTier(tier)
            session.mpvMetalView.open(
                url: url,
                headers: headers,
                startPositionMs: 0,
                isLive: true,
                adaptivePlan: plan
            )
        }

        session.isPlaying = true
        updateLiveMiniStageUI()
    }

    /// Silent 4-tier escalation for live streams inside the upper mini-stage (zero toast!).
    private func escalateLiveMiniPlayerSilently(failureReason: String = "") {
        _ = failureReason
        guard !isLiveSessionHandedOff,
              let session = liveSharedSession,
              let channel = activePreviewChannel,
              var escalator = session.fallbackEscalator
        else {
            liveStageSpinner.stopAnimating()
            return
        }

        let rawUrlStr = session.currentOriginalStreamURL.isEmpty
            ? (session.currentResolvedURL?.absoluteString ?? "")
            : session.currentOriginalStreamURL
        guard let baseUrl = URL(string: rawUrlStr) ?? session.currentResolvedURL else {
            liveStageSpinner.stopAnimating()
            return
        }

        let scheme = baseUrl.scheme?.lowercased() ?? ""
        let host = baseUrl.host?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        let isLoopback = (host == "127.0.0.1" || host == "localhost" || host == "::1")
        let alreadyProxied = session.activeHeaderProxySessionId != nil
        let allowWash = !alreadyProxied && (scheme == "http" || scheme == "https") && !baseUrl.isFileURL && !isLoopback
        guard let step = escalator.escalateAfterFailure(
            mpvAvailable: MarcoMpvMetalView.isRuntimeAvailable,
            allowProxyWash: allowWash
        ) else {
            liveStageSpinner.stopAnimating()
            liveStageFallbackView.isHidden = false
            liveStageFallbackView.alpha = 1.0
            liveStageFallbackHintLabel.text = "当前线路暂不可用，请切换备用线路"
            return
        }
        session.fallbackEscalator = escalator

        let targetTier = step.nextTier
        let prefs = store.storage.preferences()
        let hardware = DeviceHardwareProfile.current(
            maxPotentialEdrHeadroom: MarcoAvPlayerEngine.potentialEdrHeadroom()
        )
        let streamProfile = StreamFeatureProfile(
            url: rawUrlStr,
            episodeName: "源\(activeLineIndex + 1)",
            lineName: channel.group,
            videoTitle: channel.name,
            videoRemarks: channel.qualityBadge,
            subtitleUrl: "",
            isLive: true
        )
        let decision = StreamQualityAutoRouter.route(
            stream: streamProfile,
            headers: session.currentResolvedHeaders,
            probe: nil,
            hardware: hardware,
            preferredTierOverride: targetTier,
            preferredMode: targetTier.engineMode,
            preferredToneMapping: prefs.hdrToneMapping,
            vocalLoudness: prefs.vocalLoudness,
            mpvAvailable: MarcoMpvMetalView.isRuntimeAvailable
        )
        let headers = session.currentResolvedHeaders

        if targetTier == .avPlayerProxyWash && session.activeHeaderProxySessionId == nil && allowWash {
            let adHosts = store.config.ads
            Task { [weak self] in
                guard let self = self else { return }
                let registered = try? await session.headerProxy.registerStreamWithId(
                    url: baseUrl,
                    headers: headers,
                    isLive: true,
                    stripHlsAds: prefs.hlsAdStripEnabled,
                    adHosts: adHosts
                )
                await MainActor.run { [weak self] in
                    guard let self = self, !self.isLiveSessionHandedOff else { return }
                    if let wrapped = registered {
                        session.activeHeaderProxySessionId = wrapped.sessionId
                        session.currentResolvedURL = wrapped.proxyUrl
                        self.startLiveEnginePlayback(
                            session: session,
                            tier: targetTier,
                            plan: decision.adaptivePlan,
                            url: wrapped.proxyUrl,
                            headers: headers,
                            title: channel.name,
                            subtitle: channel.group
                        )
                    } else if MarcoMpvMetalView.isRuntimeAvailable {
                        let mpvDecision = StreamQualityAutoRouter.route(
                            stream: streamProfile,
                            headers: headers,
                            probe: nil,
                            hardware: hardware,
                            preferredTierOverride: .mpvMetalHardware,
                            preferredMode: .mpv,
                            preferredToneMapping: prefs.hdrToneMapping,
                            vocalLoudness: prefs.vocalLoudness,
                            mpvAvailable: true
                        )
                        session.currentResolvedURL = baseUrl
                        self.startLiveEnginePlayback(
                            session: session,
                            tier: .mpvMetalHardware,
                            plan: mpvDecision.adaptivePlan,
                            url: baseUrl,
                            headers: headers,
                            title: channel.name,
                            subtitle: channel.group
                        )
                    } else {
                        session.currentResolvedURL = baseUrl
                        self.startLiveEnginePlayback(
                            session: session,
                            tier: targetTier,
                            plan: decision.adaptivePlan,
                            url: baseUrl,
                            headers: headers,
                            title: channel.name,
                            subtitle: channel.group
                        )
                    }
                }
            }
            return
        }

        // Unwrap back to direct upstream URL and revoke any stale Tier-2 header-proxy session
        // before handing off to libmpv (`tls-verify=no` + native headers).
        let playUrl: URL
        if targetTier.engineMode == .mpv {
            if let oldSid = session.activeHeaderProxySessionId {
                session.headerProxy.revokeSession(oldSid)
                session.activeHeaderProxySessionId = nil
            }
            playUrl = baseUrl
            session.currentResolvedURL = baseUrl
        } else {
            playUrl = session.currentResolvedURL ?? baseUrl
        }
        startLiveEnginePlayback(
            session: session,
            tier: targetTier,
            plan: decision.adaptivePlan,
            url: playUrl,
            headers: headers,
            title: channel.name,
            subtitle: channel.group
        )
    }

    private func revealLiveVideoFrameIfNeeded() {
        liveStageSpinner.stopAnimating()
        if !liveStageFallbackView.isHidden && liveStageFallbackView.alpha > 0.01 {
            UIView.animate(withDuration: 0.22, animations: {
                self.liveStageFallbackView.alpha = 0.0
            }, completion: { _ in
                if self.liveStageFallbackView.alpha < 0.05 {
                    self.liveStageFallbackView.isHidden = true
                }
            })
        }
    }

    private func updateLiveMiniStageUI() {
        guard let ch = activePreviewChannel else { return }
        liveStageTitleLabel.text = ch.name

        if let cur = epgSchedulesByChannelId[ch.id]?.currentProgramme() {
            liveStageSubtitleLabel.text = "正在播出：\(cur.title)"
        } else {
            let totalLines = max(1, ch.episodes.count)
            liveStageSubtitleLabel.text = "\(ch.group) · 源\(activeLineIndex + 1)/\(totalLines)"
        }

        let muteSymbol = isLiveMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        liveStageMuteButton.setImage(
            MarcoSymbols.image(muteSymbol, pointSize: 13.5, weight: .semibold, hierarchicalColor: .white),
            for: .normal
        )

        let episodes = ch.episodes
        let lineCount = max(1, episodes.count)
        let safeIdx = min(max(0, activeLineIndex), lineCount - 1)
        let lineTitle = lineCount > 1 ? "源\(safeIdx + 1) ▾" : "源1"
        liveStageLineButton.setTitle(lineTitle, for: .normal)
        if lineCount > 1 {
            liveStageLineButton.showsMenuAsPrimaryAction = true
            liveStageLineButton.menu = UIMenu(
                title: "切换直播线路（共 \(lineCount) 条）",
                children: episodes.enumerated().map { idx, ep in
                    let cleanName = ep.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let label = cleanName.isEmpty ? "源\(idx + 1)" : "源\(idx + 1) · \(cleanName)"
                    return UIAction(title: label, state: idx == safeIdx ? .on : .off) { [weak self] _ in
                        guard let self = self else { return }
                        MarcoHaptics.selection()
                        self.startLiveMiniStagePlayback(for: ch, lineIndex: idx)
                    }
                }
            )
        } else {
            liveStageLineButton.showsMenuAsPrimaryAction = false
            liveStageLineButton.menu = nil
        }
    }

    // MARK: - Upper Mini-Stage Controls & Shared-Session Player Handoff

    @objc private func handleLiveStageVideoTap() {
        let shouldHide = liveStageBottomBar.alpha > 0.5
        UIView.animate(withDuration: 0.2) {
            let targetAlpha: CGFloat = shouldHide ? 0.0 : 1.0
            self.liveStageTopBar.alpha = targetAlpha
            self.liveStageTopScrim.alpha = targetAlpha
            self.liveStageBottomBar.alpha = targetAlpha
            self.liveStageBottomScrim.alpha = targetAlpha
        }
    }

    @objc private func toggleLiveMuteTapped() {
        MarcoHaptics.selection()
        isLiveMuted.toggle()
        liveSharedSession?.setMuted(isLiveMuted)
        updateLiveMiniStageUI()
    }

    @objc private func cycleLiveLineTapped() {
        guard let ch = activePreviewChannel else { return }
        let count = ch.episodes.count
        guard count > 1 else { return }
        MarcoHaptics.selection()
        let nextIdx = (activeLineIndex + 1) % count
        startLiveMiniStagePlayback(for: ch, lineIndex: nextIdx)
    }

    @objc private func openLiveCastTapped() {
        MarcoHaptics.selection()
        guard let ch = activePreviewChannel else { return }
        let streamUrl = liveSharedSession?.currentResolvedURL
            ?? URL(string: ch.episodes.indices.contains(activeLineIndex) ? ch.episodes[activeLineIndex].url : (ch.urls.first ?? ""))

        let sheet = UIAlertController(
            title: "投屏播放 · \(ch.name)",
            message: "支持系统隔空播放（AirPlay）与局域网 DLNA 电视投屏",
            preferredStyle: .actionSheet
        )
        sheet.addAction(UIAlertAction(title: "隔空播放（AirPlay）", style: .default) { [weak self] _ in
            guard let self = self else { return }
            self.liveSharedSession?.avEngine.presentAirPlayPicker(from: self.view)
        })
        sheet.addAction(UIAlertAction(title: "局域网 DLNA 电视投屏", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let dlna = LiveMiniDlnaCastSheetController(
                castService: self.store.castService,
                streamUrl: streamUrl,
                channelTitle: ch.name
            )
            let options = MarcoModalOptions(
                detents: [.medium, .large],
                preferredFormSheetSize: CGSize(width: 460, height: 520),
                wrapInNavigationController: true
            )
            MarcoModalPresenter.present(dlna, from: self, options: options)
        })
        sheet.addAction(UIAlertAction(title: "取消", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = liveStageCastButton
            pop.sourceRect = liveStageCastButton.bounds
        }
        present(sheet, animated: true)
    }

    @objc private func openLivePortraitTapped() {
        MarcoHaptics.medium()
        presentLivePlayer(mode: .portraitCinema)
    }

    @objc private func openLiveLandscapeTapped() {
        MarcoHaptics.medium()
        presentLivePlayer(mode: .landscapeCinema)
    }

    private func presentLivePlayer(mode: CinemaPresentationMode) {
        guard let channel = activePreviewChannel else { return }
        liveResolveTask?.cancel()
        liveResolveTask = nil

        let built = buildLiveLaunchComponents(for: channel, lineIndex: activeLineIndex)
        let session = ensureLiveSharedSession(for: built.context)
        isLiveSessionHandedOff = true

        store.presentPlayer(
            from: self,
            video: built.video,
            site: built.site,
            lines: [built.line],
            initialLineIndex: 0,
            initialEpisodeIndex: activeLineIndex,
            startPositionMs: 0,
            isLive: true,
            liveChannelName: channel.name,
            demoPreviewMode: store.isSimulatorDemoMode,
            sharedSession: session,
            initialPresentationMode: mode,
            onReturnToMiniDetail: { [weak self] returned in
                self?.reclaimLiveSession(returned)
            }
        )
    }

    private func reclaimLiveSession(_ returned: MarcoSharedPlaybackSession) {
        liveSharedSession = returned
        isLiveSessionHandedOff = false
        isLiveMuted = returned.isMuted
        activeLineIndex = max(0, returned.currentEpisodeIndex)

        returned.stageContainerView.transform = .identity
        returned.avLayerView.transform = .identity
        returned.mpvMetalView.transform = .identity
        returned.attachStage(to: liveMiniVideoHost)
        returned.avEngine.delegate = self
        returned.mpvMetalView.delegate = self

        if returned.isPlaying {
            revealLiveVideoFrameIfNeeded()
        }
        updateLiveMiniStageUI()
    }

    // MARK: - MarcoAvPlayerEngineDelegate

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onPositionUpdate positionMs: Int64, durationMs: Int64, bufferedMs: Int64) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .avplayer else { return }
        session.currentPositionMs = positionMs
        if durationMs > 0 { session.currentDurationMs = durationMs }
        session.currentBufferedMs = bufferedMs
        if positionMs > 0 {
            revealLiveVideoFrameIfNeeded()
        }
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onBufferingChanged isBuffering: Bool) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .avplayer else { return }
        if isBuffering {
            liveStageSpinner.startAnimating()
        } else {
            revealLiveVideoFrameIfNeeded()
        }
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onPlaybackStateChanged state: MarcoAvPlayerState) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .avplayer else { return }
        session.isPlaying = state.isPlaying
        if state.videoSize.width > 1 && state.videoSize.height > 1 {
            session.naturalVideoSize = state.videoSize
        }
        if state.trackSpec.width > 0 || state.trackSpec.height > 0 {
            session.activeTrackSpec = state.trackSpec
        }
        if state.isReady || state.isPlaying {
            revealLiveVideoFrameIfNeeded()
        }
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onTracksUpdated audioTracks: [MarcoMediaTrack], subtitleTracks: [MarcoMediaTrack]) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .avplayer else { return }
        session.audioTracks = audioTracks
        session.subtitleTracks = subtitleTracks
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onSubtitleCue lines: [String], hasNativeSamples: Bool) {}

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onPipStateChanged isActive: Bool, isPossible: Bool, phase: String, error: String?) {}

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onAirPlayChanged isActive: Bool, deviceName: String) {}

    public func avPlayerEngineDidComplete(_ engine: MarcoAvPlayerEngine) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .avplayer else { return }
        session.isPlaying = false
    }

    public func avPlayerEngine(_ engine: MarcoAvPlayerEngine, onFallbackToMpv positionMs: Int64, reason: String) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .avplayer else { return }
        escalateLiveMiniPlayerSilently(failureReason: reason)
    }

    // MARK: - MarcoMpvMetalViewDelegate

    public func mpvMetalView(_ view: MarcoMpvMetalView, onPositionUpdate positionMs: Int64, durationMs: Int64, bufferedMs: Int64) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        session.currentPositionMs = positionMs
        if durationMs > 0 { session.currentDurationMs = durationMs }
        session.currentBufferedMs = bufferedMs
        if positionMs > 0 {
            revealLiveVideoFrameIfNeeded()
        }
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onBufferingChanged isBuffering: Bool) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        if isBuffering {
            liveStageSpinner.startAnimating()
        } else {
            revealLiveVideoFrameIfNeeded()
        }
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onPlaybackStateChanged isPlaying: Bool, isBuffering: Bool, rate: Float) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        session.isPlaying = isPlaying
        if isPlaying {
            revealLiveVideoFrameIfNeeded()
        }
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onTracksUpdated snapshot: MarcoMpvTracksSnapshot) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        session.audioTracks = snapshot.audioTracks
        session.subtitleTracks = snapshot.subtitleTracks
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onVideoSizeChanged size: CGSize) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        if size.width > 1 && size.height > 1 {
            session.naturalVideoSize = size
        }
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onTrackSpecUpdated spec: MediaTrackSpec) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        session.activeTrackSpec = spec
        _ = session.refreshNaturalVideoSize()
    }

    public func mpvMetalViewDidComplete(_ view: MarcoMpvMetalView) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        session.isPlaying = false
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onError message: String) {
        guard !isLiveSessionHandedOff, let session = liveSharedSession, session.activeEngineMode == .mpv else { return }
        escalateLiveMiniPlayerSilently()
    }

    public func mpvMetalView(_ view: MarcoMpvMetalView, onUnavailable reason: String) {
        guard !isLiveSessionHandedOff,
              let session = liveSharedSession,
              let channel = activePreviewChannel,
              let url = session.currentResolvedURL
        else { return }
        let plan = AdaptivePlaybackAutoTuner.buildPlan(
            preferredMode: .avplayer,
            stream: StreamFeatureProfile(url: url.absoluteString, isLive: true),
            hardware: DeviceHardwareProfile.current(maxPotentialEdrHeadroom: MarcoAvPlayerEngine.potentialEdrHeadroom()),
            mpvAvailable: false
        )
        startLiveEnginePlayback(
            session: session,
            tier: .avPlayerHardware,
            plan: plan,
            url: url,
            headers: session.currentResolvedHeaders,
            title: channel.name,
            subtitle: channel.group
        )
    }

    // MARK: - Search, Context Menu & Dual-Column Selection

    public func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        let next = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard next != filterText else { return }
        filterText = next
        applyGroupsAndChannels()
    }

    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    public func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchBar.text = ""
        searchBar.resignFirstResponder()
        guard !filterText.isEmpty else { return }
        filterText = ""
        applyGroupsAndChannels()
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        contextMenuConfigurationForItemAt indexPath: IndexPath,
        point: CGPoint
    ) -> UIContextMenuConfiguration? {
        guard collectionView === channelsCollectionView,
              let channel = channelsDataSource.itemIdentifier(for: indexPath)
        else { return nil }

        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            let miniPlayAction = UIAction(title: "顶栏实时预览", image: UIImage(systemName: "play.fill")) { _ in
                self?.selectLiveChannel(channel, sourceCardView: collectionView.cellForItem(at: indexPath), animated: true)
            }
            let portraitAction = UIAction(title: "竖屏影院播放", image: UIImage(systemName: "rectangle.portrait")) { _ in
                self?.selectLiveChannel(channel, sourceCardView: collectionView.cellForItem(at: indexPath), animated: false)
                self?.presentLivePlayer(mode: .portraitCinema)
            }
            let landscapeAction = UIAction(title: "全屏横屏播放", image: UIImage(systemName: "arrow.up.left.and.arrow.down.right")) { _ in
                self?.selectLiveChannel(channel, sourceCardView: collectionView.cellForItem(at: indexPath), animated: false)
                self?.presentLivePlayer(mode: .landscapeCinema)
            }
            let epgAction = UIAction(title: "查看 24 小时节目单", image: UIImage(systemName: "list.bullet.rectangle")) { _ in
                self?.presentEpgSheet(for: channel)
            }
            return UIMenu(title: channel.name, children: [miniPlayAction, portraitAction, landscapeAction, epgAction])
        }
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        MarcoHaptics.selection()
        if collectionView === groupTreeCollectionView {
            guard let name = groupTreeDataSource.itemIdentifier(for: indexPath) else { return }
            selectedGroupName = name
            refreshVisibleGroupRailSelection()
            applyGroupsAndChannels()
            preloadEpgForVisibleGroup()
            return
        }
        guard let channel = channelsDataSource.itemIdentifier(for: indexPath) else { return }
        let tappedCell = collectionView.cellForItem(at: indexPath)
        selectLiveChannel(channel, sourceCardView: tappedCell, animated: true)
    }

    private func presentEpgSheet(for channel: LiveChannel) {
        let vc = LiveEpgScheduleSheetViewController(
            channel: channel,
            epgUrls: activeEpgUrls,
            initialSchedule: epgSchedulesByChannelId[channel.id]
        )
        let options = MarcoModalOptions(
            detents: [.medium, .large],
            preferredFormSheetSize: CGSize(width: 480, height: 600),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: self, options: options)
    }

    // MARK: - Standalone Live Source Management

    @objc private func addStandaloneLiveSourceTapped() {
        let baseMessage = "支持您自有的 M3U / M3U8 / TXT 直播频道列表地址。"
        let message = store.isPrivacySpaceUnlocked
            ? "当前处于隐私空间 · 新增直播源仅保存在隐私空间内，退出后自动隐藏且绝不云同步。\n\n\(baseMessage)"
            : baseMessage
        let alert = UIAlertController(
            title: "添加独立直播源",
            message: message,
            preferredStyle: .alert
        )
        alert.addTextField { $0.placeholder = "直播源名称（例如：客厅电视源）" }
        alert.addTextField {
            $0.placeholder = "https://iptv.example/live.m3u"
            $0.keyboardType = .URL
            $0.autocapitalizationType = .none
            $0.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "保存", style: .default) { [weak self, weak alert] _ in
            guard let self = self else { return }
            let name = alert?.textFields?.first?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let url = alert?.textFields?.last?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !url.isEmpty else { return }
            let created = StandaloneLiveSource(
                id: UUID().uuidString,
                name: name.isEmpty ? "自建直播源" : name,
                url: url,
                updatedAt: Int64(Date().timeIntervalSince1970 * 1000),
                isPrivate: self.store.isPrivacySpaceUnlocked
            )
            self.store.storage.upsertStandaloneLiveSource(created)
            self.store.reloadConfig()
        })
        present(alert, animated: true)
    }

    private func openStandaloneLiveManager() {
        let manager = StandaloneLiveManagerViewController(store: store) { [weak self] in
            guard let self = self else { return }
            if self.viewIfLoaded?.window == nil {
                self.needsStateRefreshWhenVisible = true
                return
            }
            self.refreshIfLiveSignatureChanged()
        }
        let options = MarcoModalOptions(
            detents: [.medium, .large],
            preferredFormSheetSize: CGSize(width: 500, height: 580),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(manager, from: self, options: options)
    }
}
