// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Unified Config Center (1:1 Port of flutter/lib/ui/netdisk_sheet.dart)

import MarcoIOSCore
import UIKit

// MARK: - Brand Visual Styling for All 11 Personal Netdisks

internal struct NetdiskBrandStyle {
    let provider: NetdiskProvider
    let colorStart: UIColor
    let colorEnd: UIColor
    let symbolName: String
    let shortTag: String
    let manualPlaceholder: String
    let supportsNativeQr: Bool
    let supportsPersonalBrowse: Bool

    static func style(for provider: NetdiskProvider) -> NetdiskBrandStyle {
        switch provider {
        case .quark:
            return NetdiskBrandStyle(
                provider: .quark,
                colorStart: UIColor(red: 0.24, green: 0.42, blue: 0.98, alpha: 1.0),
                colorEnd: UIColor(red: 0.36, green: 0.24, blue: 0.88, alpha: 1.0),
                symbolName: "bolt.circle.fill",
                shortTag: "夸父4K",
                manualPlaceholder: "粘贴夸克 Cookie（含 __pus / __puus）…",
                supportsNativeQr: true,
                supportsPersonalBrowse: true
            )
        case .uc:
            return NetdiskBrandStyle(
                provider: .uc,
                colorStart: UIColor(red: 0.98, green: 0.54, blue: 0.14, alpha: 1.0),
                colorEnd: UIColor(red: 0.88, green: 0.32, blue: 0.12, alpha: 1.0),
                symbolName: "flame.fill",
                shortTag: "优汐4K",
                manualPlaceholder: "粘贴 UC 网盘 Cookie（含 __pus / __puus）…",
                supportsNativeQr: true,
                supportsPersonalBrowse: true
            )
        case .ali:
            return NetdiskBrandStyle(
                provider: .ali,
                colorStart: UIColor(red: 0.38, green: 0.40, blue: 0.96, alpha: 1.0),
                colorEnd: UIColor(red: 0.24, green: 0.26, blue: 0.78, alpha: 1.0),
                symbolName: "icloud.fill",
                shortTag: "阿狸4K",
                manualPlaceholder: "粘贴阿里云盘 refresh_token 或 ali_token=…",
                supportsNativeQr: true,
                supportsPersonalBrowse: true
            )
        case .baidu:
            return NetdiskBrandStyle(
                provider: .baidu,
                colorStart: UIColor(red: 0.06, green: 0.54, blue: 0.96, alpha: 1.0),
                colorEnd: UIColor(red: 0.04, green: 0.34, blue: 0.82, alpha: 1.0),
                symbolName: "cloud.fill",
                shortTag: "嘟嘟4K",
                manualPlaceholder: "粘贴百度网盘 Cookie（含 BDUSS / STOKEN）…",
                supportsNativeQr: true,
                supportsPersonalBrowse: true
            )
        case .drive115:
            return NetdiskBrandStyle(
                provider: .drive115,
                colorStart: UIColor(red: 0.08, green: 0.66, blue: 0.58, alpha: 1.0),
                colorEnd: UIColor(red: 0.05, green: 0.44, blue: 0.46, alpha: 1.0),
                symbolName: "externaldrive.fill.badge.icloud",
                shortTag: "115原画",
                manualPlaceholder: "粘贴 115 Cookie（含 UID / CID / SEID）…",
                supportsNativeQr: true,
                supportsPersonalBrowse: true
            )
        case .xunlei:
            return NetdiskBrandStyle(
                provider: .xunlei,
                colorStart: UIColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 1.0),
                colorEnd: UIColor(red: 0.008, green: 0.518, blue: 0.780, alpha: 1.0),
                symbolName: "bolt.fill",
                shortTag: "迅雷4K",
                manualPlaceholder: "粘贴迅雷云盘 Cookie 或 refresh_token / access_token…",
                supportsNativeQr: false,
                supportsPersonalBrowse: true
            )
        case .guangya:
            return NetdiskBrandStyle(
                provider: .guangya,
                colorStart: UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1.0),
                colorEnd: UIColor(red: 0.918, green: 0.345, blue: 0.047, alpha: 1.0),
                symbolName: "sparkles",
                shortTag: "光鸭4K",
                manualPlaceholder: "粘贴光鸭网盘 Cookie 或会话 Token…",
                supportsNativeQr: false,
                supportsPersonalBrowse: true
            )
        case .tianyi:
            return NetdiskBrandStyle(
                provider: .tianyi,
                colorStart: UIColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1.0),
                colorEnd: UIColor(red: 0.114, green: 0.306, blue: 0.847, alpha: 1.0),
                symbolName: "cloud.fill",
                shortTag: "天翼189",
                manualPlaceholder: "粘贴天翼云盘 Cookie（含 COOKIE_LOGIN_USER / SESSIONKEY）…",
                supportsNativeQr: false,
                supportsPersonalBrowse: true
            )
        case .yidong:
            return NetdiskBrandStyle(
                provider: .yidong,
                colorStart: UIColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1.0),
                colorEnd: UIColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 1.0),
                symbolName: "antenna.radiowaves.left.and.right",
                shortTag: "移动139",
                manualPlaceholder: "粘贴移动云盘 Cookie（含 ORCHES-C-TOKEN / authorization）…",
                supportsNativeQr: false,
                supportsPersonalBrowse: true
            )
        case .pan123:
            return NetdiskBrandStyle(
                provider: .pan123,
                colorStart: UIColor(red: 0.388, green: 0.400, blue: 0.945, alpha: 1.0),
                colorEnd: UIColor(red: 0.263, green: 0.220, blue: 0.792, alpha: 1.0),
                symbolName: "tray.full.fill",
                shortTag: "123云盘",
                manualPlaceholder: "粘贴 123 云盘 Cookie 或 authorToken…",
                supportsNativeQr: false,
                supportsPersonalBrowse: true
            )
        case .pikpak:
            return NetdiskBrandStyle(
                provider: .pikpak,
                colorStart: UIColor(red: 0.486, green: 0.227, blue: 0.929, alpha: 1.0),
                colorEnd: UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0),
                symbolName: "paperplane.fill",
                shortTag: "PikPak",
                manualPlaceholder: "粘贴 PikPak refresh_token / access_token 或 Cookie…",
                supportsNativeQr: false,
                supportsPersonalBrowse: true
            )
        }
    }
}

// MARK: - Expandable Brand Netdisk Card

private final class ExpandableNetdiskCardView: UIView {
    let provider: NetdiskProvider
    private let brand: NetdiskBrandStyle

    private let mainStack = UIStackView()
    private let headerControl = UIControl()
    private let badgeView = MarcoGradientSquircleView(cornerRadius: 12, iconSize: 28)
    private let titleLabel = UILabel()
    private let lineTagLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let statusPill = UILabel()
    private let chevronView = UIImageView()

    private let detailStack = UIStackView()
    private let divider = UIView()
    private let ucDualQrRow = UIStackView()
    private let actionRowPrimary = UIStackView()
    private let openAppAuthButton = UIButton(type: .system)
    private let qrAuthButton = UIButton(type: .system)
    private let ucTvQrAuthButton = UIButton(type: .system)
    private let webAuthButton = UIButton(type: .system)

    private let actionRowSecondary = UIStackView()
    private let browseButton = UIButton(type: .system)
    private let logoutButton = UIButton(type: .system)

    // Inline QR Container
    private let qrContainer = UIView()
    private let qrImageView = UIImageView()
    private let qrSpinner = UIActivityIndicatorView(style: .medium)
    private let qrStatusLabel = UILabel()
    private let qrActionsStack = UIStackView()
    private let qrOpenAppButton = UIButton(type: .system)
    private let qrShareButton = UIButton(type: .system)
    private let qrRefreshButton = UIButton(type: .system)
    private let qrCancelButton = UIButton(type: .system)

    // Inline Manual Cookie/Token Box
    private let manualContainer = UIView()
    private let manualHeaderLabel = UILabel()
    private let manualTextView = UITextView()
    private let manualFeedbackLabel = UILabel()
    private let manualButtonsStack = UIStackView()
    private let pasteButton = UIButton(type: .system)
    private let verifySaveButton = UIButton(type: .system)

    var onToggleExpand: (() -> Void)?
    var onOpenAppAuth: (() -> Void)?
    var onWebAuth: (() -> Void)?
    var onStartQr: (() -> Void)?
    var onStartUcTvQr: (() -> Void)?
    var onRefreshQr: (() -> Void)?
    var onCancelQr: (() -> Void)?
    var onOpenQrApp: (() -> Void)?
    var onShareQr: ((UIView) -> Void)?
    var onBrowse: (() -> Void)?
    var onQuickSync: (() -> Void)?
    var onLogout: (() -> Void)?
    var onSaveManual: ((String) -> Void)?

    private var isExpandedState = false

    init(provider: NetdiskProvider) {
        self.provider = provider
        self.brand = NetdiskBrandStyle.style(for: provider)
        super.init(frame: .zero)
        badgeView.configure(brand: MarcoResourceBrandIcon.from(provider: provider), iconSize: 28, cornerRadius: 12)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface
        applyContinuousCorners(MarcoRadii.card)
        applyHairlineBorder()

        mainStack.translatesAutoresizingMaskIntoConstraints = false
        mainStack.axis = .vertical
        mainStack.spacing = 0
        addSubview(mainStack)

        NSLayoutConstraint.activate([
            mainStack.topAnchor.constraint(equalTo: topAnchor),
            mainStack.leadingAnchor.constraint(equalTo: leadingAnchor),
            mainStack.trailingAnchor.constraint(equalTo: trailingAnchor),
            mainStack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        setupHeader()
        setupDetailBody()
    }

    private func setupHeader() {
        headerControl.translatesAutoresizingMaskIntoConstraints = false
        headerControl.addTarget(self, action: #selector(handleHeaderTap), for: .touchUpInside)
        mainStack.addArrangedSubview(headerControl)

        badgeView.translatesAutoresizingMaskIntoConstraints = false
        badgeView.isUserInteractionEnabled = false
        headerControl.addSubview(badgeView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = provider.displayName
        titleLabel.font = MarcoTypography.bodySemibold
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        lineTagLabel.translatesAutoresizingMaskIntoConstraints = false
        lineTagLabel.text = "  \(brand.shortTag)  "
        lineTagLabel.font = MarcoTypography.badge
        lineTagLabel.textColor = brand.colorStart
        lineTagLabel.backgroundColor = brand.colorStart.withAlphaComponent(0.14)
        lineTagLabel.applyContinuousCorners(6)
        lineTagLabel.lineBreakMode = .byTruncatingTail
        lineTagLabel.setContentHuggingPriority(.required, for: .horizontal)
        lineTagLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = (provider == .uc) ? 2 : 1
        subtitleLabel.lineBreakMode = .byTruncatingTail

        statusPill.translatesAutoresizingMaskIntoConstraints = false
        statusPill.font = MarcoTypography.badge
        statusPill.textAlignment = .center
        statusPill.applyContinuousCorners(9)
        statusPill.setContentHuggingPriority(.required, for: .horizontal)
        statusPill.setContentCompressionResistancePriority(.required, for: .horizontal)

        chevronView.translatesAutoresizingMaskIntoConstraints = false
        chevronView.image = MarcoSymbols.image(
            "chevron.down",
            pointSize: 13,
            weight: .semibold,
            hierarchicalColor: MarcoColors.tertiaryText
        )
        chevronView.contentMode = .scaleAspectFit

        headerControl.addSubview(titleLabel)
        headerControl.addSubview(lineTagLabel)
        headerControl.addSubview(subtitleLabel)
        headerControl.addSubview(statusPill)
        headerControl.addSubview(chevronView)

        NSLayoutConstraint.activate([
            headerControl.heightAnchor.constraint(greaterThanOrEqualToConstant: 70),

            badgeView.leadingAnchor.constraint(equalTo: headerControl.leadingAnchor, constant: 14),
            badgeView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),
            badgeView.widthAnchor.constraint(equalToConstant: 42),
            badgeView.heightAnchor.constraint(equalToConstant: 42),

            titleLabel.topAnchor.constraint(equalTo: headerControl.topAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: badgeView.trailingAnchor, constant: 12),

            lineTagLabel.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            lineTagLabel.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 6),
            lineTagLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusPill.leadingAnchor, constant: -6),
            lineTagLabel.heightAnchor.constraint(equalToConstant: 18),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(lessThanOrEqualTo: chevronView.leadingAnchor, constant: -10),
            subtitleLabel.bottomAnchor.constraint(equalTo: headerControl.bottomAnchor, constant: -14),

            chevronView.trailingAnchor.constraint(equalTo: headerControl.trailingAnchor, constant: -14),
            chevronView.centerYAnchor.constraint(equalTo: headerControl.centerYAnchor),
            chevronView.widthAnchor.constraint(equalToConstant: 14),
            chevronView.heightAnchor.constraint(equalToConstant: 14),

            statusPill.trailingAnchor.constraint(equalTo: chevronView.leadingAnchor, constant: -8),
            statusPill.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            statusPill.heightAnchor.constraint(equalToConstant: 20),
        ])
    }

    private func setupDetailBody() {
        detailStack.axis = .vertical
        detailStack.spacing = 12
        detailStack.isLayoutMarginsRelativeArrangement = true
        detailStack.layoutMargins = UIEdgeInsets(top: 0, left: 14, bottom: 14, right: 14)
        detailStack.isHidden = true
        mainStack.addArrangedSubview(detailStack)

        divider.backgroundColor = MarcoColors.separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.heightAnchor.constraint(equalToConstant: 1.0 / max(UIScreen.main.scale, 1.0)).isActive = true
        detailStack.addArrangedSubview(divider)

        // Row 1: Open Native App Auth (when supported) + QR Login (when supported) + Web Auth
        let supportsNativeApp = NetdiskService.supportsNativeAppLaunch(driveKey: provider.rawValue)

        styleActionPill(
            openAppAuthButton,
            title: "打开 App 授权",
            symbol: "arrow.up.forward.app",
            fillColor: provider == .uc ? MarcoColors.subtleFill : brand.colorStart,
            foreground: provider == .uc ? MarcoColors.primaryText : .white
        )
        openAppAuthButton.accessibilityIdentifier = "marco.config_center.open_app.\(provider.rawValue)"
        openAppAuthButton.titleLabel?.minimumScaleFactor = 0.72
        openAppAuthButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        openAppAuthButton.addTarget(self, action: #selector(handleOpenAppAuth), for: .touchUpInside)
        openAppAuthButton.isHidden = !supportsNativeApp

        styleActionPill(
            qrAuthButton,
            title: provider == .uc ? "扫码① Cookie" : "扫码登录",
            symbol: "qrcode",
            fillColor: provider == .uc ? brand.colorStart : MarcoColors.subtleFill,
            foreground: provider == .uc ? .white : MarcoColors.primaryText
        )
        qrAuthButton.accessibilityIdentifier = provider == .uc
            ? "marco.config.uc.qr_cookie"
            : "marco.config_center.qr_auth.\(provider.rawValue)"
        qrAuthButton.titleLabel?.minimumScaleFactor = 0.75
        qrAuthButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        qrAuthButton.addTarget(self, action: #selector(handleStartQr), for: .touchUpInside)
        qrAuthButton.isHidden = !brand.supportsNativeQr

        styleActionPill(
            ucTvQrAuthButton,
            title: "扫码② TV原画",
            symbol: "tv",
            fillColor: MarcoColors.accentTint,
            foreground: .white
        )
        ucTvQrAuthButton.accessibilityIdentifier = "marco.config.uc.qr_tv_token"
        ucTvQrAuthButton.titleLabel?.minimumScaleFactor = 0.75
        ucTvQrAuthButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        ucTvQrAuthButton.addTarget(self, action: #selector(handleStartUcTvQr), for: .touchUpInside)
        ucTvQrAuthButton.isHidden = (provider != .uc)

        styleActionPill(
            webAuthButton,
            title: "网页登录",
            symbol: "safari.fill",
            fillColor: (supportsNativeApp || provider == .uc) ? MarcoColors.subtleFill : brand.colorStart,
            foreground: (supportsNativeApp || provider == .uc) ? MarcoColors.primaryText : .white
        )
        webAuthButton.accessibilityIdentifier = "marco.config_center.web_auth.\(provider.rawValue)"
        webAuthButton.titleLabel?.minimumScaleFactor = 0.75
        webAuthButton.contentEdgeInsets = UIEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        webAuthButton.addTarget(self, action: #selector(handleWebAuth), for: .touchUpInside)

        actionRowPrimary.axis = .horizontal
        actionRowPrimary.spacing = 8
        if provider == .uc {
            ucDualQrRow.axis = .horizontal
            ucDualQrRow.spacing = 8
            ucDualQrRow.distribution = .fillEqually
            ucDualQrRow.addArrangedSubview(qrAuthButton)
            ucDualQrRow.addArrangedSubview(ucTvQrAuthButton)
            detailStack.addArrangedSubview(ucDualQrRow)

            actionRowPrimary.distribution = .fillEqually
            if supportsNativeApp {
                actionRowPrimary.addArrangedSubview(openAppAuthButton)
            }
            actionRowPrimary.addArrangedSubview(webAuthButton)
        } else if supportsNativeApp && brand.supportsNativeQr {
            actionRowPrimary.distribution = .fillProportionally
            actionRowPrimary.addArrangedSubview(openAppAuthButton)
            actionRowPrimary.addArrangedSubview(qrAuthButton)
            actionRowPrimary.addArrangedSubview(webAuthButton)
        } else if supportsNativeApp {
            actionRowPrimary.distribution = .fillEqually
            actionRowPrimary.addArrangedSubview(openAppAuthButton)
            actionRowPrimary.addArrangedSubview(webAuthButton)
        } else if brand.supportsNativeQr {
            actionRowPrimary.distribution = .fillEqually
            actionRowPrimary.addArrangedSubview(qrAuthButton)
            actionRowPrimary.addArrangedSubview(webAuthButton)
        } else {
            actionRowPrimary.distribution = .fillEqually
            actionRowPrimary.addArrangedSubview(webAuthButton)
        }
        detailStack.addArrangedSubview(actionRowPrimary)

        // Row 2: Browse (or Sync to Subscriptions for extended drives) + Logout (visible when logged in)
        styleActionPill(
            browseButton,
            title: brand.supportsPersonalBrowse ? "浏览网盘文件" : "同步至订阅源",
            symbol: brand.supportsPersonalBrowse ? "folder.fill" : "arrow.triangle.2.circlepath",
            fillColor: MarcoColors.accentTint.withAlphaComponent(0.14),
            foreground: MarcoColors.accentTint
        )
        browseButton.addTarget(self, action: #selector(handleBrowse), for: .touchUpInside)

        styleActionPill(
            logoutButton,
            title: "退出登录",
            symbol: "arrow.right.square",
            fillColor: MarcoColors.destructive.withAlphaComponent(0.12),
            foreground: MarcoColors.destructive
        )
        logoutButton.addTarget(self, action: #selector(handleLogout), for: .touchUpInside)

        actionRowSecondary.axis = .horizontal
        actionRowSecondary.distribution = .fillEqually
        actionRowSecondary.spacing = 10
        actionRowSecondary.addArrangedSubview(browseButton)
        actionRowSecondary.addArrangedSubview(logoutButton)
        detailStack.addArrangedSubview(actionRowSecondary)

        // Inline QR Panel
        qrContainer.backgroundColor = MarcoColors.elevatedSurface
        qrContainer.applyContinuousCorners(14)
        qrContainer.applyHairlineBorder()
        qrContainer.isHidden = true

        let qrVStack = UIStackView()
        qrVStack.translatesAutoresizingMaskIntoConstraints = false
        qrVStack.axis = .vertical
        qrVStack.alignment = .center
        qrVStack.spacing = 10
        qrContainer.addSubview(qrVStack)

        let qrImageWrap = UIView()
        qrImageWrap.translatesAutoresizingMaskIntoConstraints = false
        qrImageWrap.backgroundColor = .white
        qrImageWrap.applyContinuousCorners(12)
        qrImageWrap.widthAnchor.constraint(equalToConstant: 172).isActive = true
        qrImageWrap.heightAnchor.constraint(equalToConstant: 172).isActive = true

        qrImageView.translatesAutoresizingMaskIntoConstraints = false
        qrImageView.contentMode = .scaleAspectFit
        qrImageWrap.addSubview(qrImageView)

        qrSpinner.translatesAutoresizingMaskIntoConstraints = false
        qrSpinner.color = .darkGray
        qrImageWrap.addSubview(qrSpinner)

        NSLayoutConstraint.activate([
            qrImageView.topAnchor.constraint(equalTo: qrImageWrap.topAnchor, constant: 8),
            qrImageView.leadingAnchor.constraint(equalTo: qrImageWrap.leadingAnchor, constant: 8),
            qrImageView.trailingAnchor.constraint(equalTo: qrImageWrap.trailingAnchor, constant: -8),
            qrImageView.bottomAnchor.constraint(equalTo: qrImageWrap.bottomAnchor, constant: -8),
            qrSpinner.centerXAnchor.constraint(equalTo: qrImageWrap.centerXAnchor),
            qrSpinner.centerYAnchor.constraint(equalTo: qrImageWrap.centerYAnchor),
        ])

        qrStatusLabel.font = MarcoTypography.caption
        qrStatusLabel.textColor = MarcoColors.secondaryText
        qrStatusLabel.textAlignment = .center
        qrStatusLabel.numberOfLines = 0

        styleCompactPill(qrOpenAppButton, title: "打开 App", symbol: "arrow.up.forward.app")
        qrOpenAppButton.addTarget(self, action: #selector(handleOpenQrApp), for: .touchUpInside)

        styleCompactPill(qrShareButton, title: "分享/保存", symbol: "square.and.arrow.up")
        qrShareButton.addTarget(self, action: #selector(handleShareQr), for: .touchUpInside)

        styleCompactPill(qrRefreshButton, title: "刷新码", symbol: "arrow.clockwise")
        qrRefreshButton.addTarget(self, action: #selector(handleRefreshQr), for: .touchUpInside)

        styleCompactPill(qrCancelButton, title: "关闭", symbol: "xmark")
        qrCancelButton.addTarget(self, action: #selector(handleCancelQr), for: .touchUpInside)

        let qrRowTop = UIStackView(arrangedSubviews: [qrOpenAppButton, qrShareButton])
        qrRowTop.axis = .horizontal
        qrRowTop.spacing = 8
        qrRowTop.distribution = .fillEqually

        let qrRowBottom = UIStackView(arrangedSubviews: [qrRefreshButton, qrCancelButton])
        qrRowBottom.axis = .horizontal
        qrRowBottom.spacing = 8
        qrRowBottom.distribution = .fillEqually

        qrActionsStack.axis = .vertical
        qrActionsStack.spacing = 8
        qrActionsStack.alignment = .fill
        qrActionsStack.addArrangedSubview(qrRowTop)
        qrActionsStack.addArrangedSubview(qrRowBottom)

        qrVStack.addArrangedSubview(qrImageWrap)
        qrVStack.addArrangedSubview(qrStatusLabel)
        qrVStack.addArrangedSubview(qrActionsStack)

        NSLayoutConstraint.activate([
            qrVStack.topAnchor.constraint(equalTo: qrContainer.topAnchor, constant: 14),
            qrVStack.leadingAnchor.constraint(equalTo: qrContainer.leadingAnchor, constant: 12),
            qrVStack.trailingAnchor.constraint(equalTo: qrContainer.trailingAnchor, constant: -12),
            qrVStack.bottomAnchor.constraint(equalTo: qrContainer.bottomAnchor, constant: -14),
            qrActionsStack.widthAnchor.constraint(equalTo: qrVStack.widthAnchor),
        ])
        detailStack.addArrangedSubview(qrContainer)

        // Inline Manual Cookie/Token Panel
        manualContainer.backgroundColor = MarcoColors.elevatedSurface
        manualContainer.applyContinuousCorners(12)
        manualContainer.applyHairlineBorder()

        let manualVStack = UIStackView()
        manualVStack.translatesAutoresizingMaskIntoConstraints = false
        manualVStack.axis = .vertical
        manualVStack.spacing = 8
        manualContainer.addSubview(manualVStack)

        manualHeaderLabel.text = "手动粘贴 Cookie / Token（存入 Apple Keychain）"
        manualHeaderLabel.font = MarcoTypography.caption
        manualHeaderLabel.textColor = MarcoColors.secondaryText

        manualTextView.translatesAutoresizingMaskIntoConstraints = false
        manualTextView.font = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        manualTextView.textColor = MarcoColors.primaryText
        manualTextView.backgroundColor = MarcoColors.cardSurface
        manualTextView.autocorrectionType = .no
        manualTextView.autocapitalizationType = .none
        manualTextView.spellCheckingType = .no
        manualTextView.applyContinuousCorners(9)
        manualTextView.applyHairlineBorder()
        manualTextView.textContainerInset = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        manualTextView.heightAnchor.constraint(equalToConstant: 66).isActive = true

        manualFeedbackLabel.font = MarcoTypography.caption
        manualFeedbackLabel.numberOfLines = 0
        manualFeedbackLabel.isHidden = true

        styleCompactPill(pasteButton, title: "粘贴剪贴板", symbol: "doc.on.clipboard")
        pasteButton.addTarget(self, action: #selector(handlePaste), for: .touchUpInside)

        styleActionPill(
            verifySaveButton,
            title: provider == .quark ? "验证并保存" : "立即验证保存",
            symbol: "checkmark.shield.fill",
            fillColor: MarcoColors.primaryActionFill,
            foreground: MarcoColors.primaryActionForeground,
            height: 34
        )
        verifySaveButton.addTarget(self, action: #selector(handleSaveManual), for: .touchUpInside)

        manualButtonsStack.axis = .horizontal
        manualButtonsStack.spacing = 8
        manualButtonsStack.distribution = .fillEqually
        manualButtonsStack.addArrangedSubview(pasteButton)
        manualButtonsStack.addArrangedSubview(verifySaveButton)

        manualVStack.addArrangedSubview(manualHeaderLabel)
        manualVStack.addArrangedSubview(manualTextView)
        manualVStack.addArrangedSubview(manualFeedbackLabel)
        manualVStack.addArrangedSubview(manualButtonsStack)

        NSLayoutConstraint.activate([
            manualVStack.topAnchor.constraint(equalTo: manualContainer.topAnchor, constant: 10),
            manualVStack.leadingAnchor.constraint(equalTo: manualContainer.leadingAnchor, constant: 10),
            manualVStack.trailingAnchor.constraint(equalTo: manualContainer.trailingAnchor, constant: -10),
            manualVStack.bottomAnchor.constraint(equalTo: manualContainer.bottomAnchor, constant: -10),
        ])
        detailStack.addArrangedSubview(manualContainer)
    }

    private func styleActionPill(
        _ button: UIButton,
        title: String,
        symbol: String,
        fillColor: UIColor,
        foreground: UIColor,
        height: CGFloat = 38
    ) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setTitle(" \(title)", for: .normal)
        button.setTitleColor(foreground, for: .normal)
        button.tintColor = foreground
        button.titleLabel?.font = MarcoTypography.caption
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.85
        button.setImage(MarcoSymbols.image(symbol, pointSize: 13, weight: .semibold, hierarchicalColor: foreground), for: .normal)
        button.backgroundColor = fillColor
        button.applyContinuousCorners(10)
        button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        button.heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    private func styleCompactPill(_ button: UIButton, title: String, symbol: String) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setTitle(" \(title)", for: .normal)
        button.setTitleColor(MarcoColors.primaryText, for: .normal)
        button.tintColor = MarcoColors.accentTint
        button.titleLabel?.font = MarcoTypography.badge
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.85
        button.setImage(MarcoSymbols.image(symbol, pointSize: 12, weight: .medium, hierarchicalColor: MarcoColors.accentTint), for: .normal)
        button.backgroundColor = MarcoColors.subtleFill
        button.applyContinuousCorners(9)
        button.contentEdgeInsets = UIEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
    }

    func update(
        isLoggedIn: Bool,
        isUsable: Bool,
        accountSummary: String,
        expanded: Bool,
        existingCredential: String,
        validationNote: (text: String, isError: Bool)?
    ) {
        isExpandedState = expanded
        detailStack.isHidden = !expanded
        chevronView.transform = expanded ? CGAffineTransform(rotationAngle: .pi) : .identity

        if provider == .uc {
            let dual = NetdiskService.parseUcDualCredential(existingCredential)
            if dual.isDualReady {
                statusPill.text = "  双凭据原画  "
                statusPill.textColor = MarcoColors.success
                statusPill.backgroundColor = MarcoColors.success.withAlphaComponent(0.15)
                subtitleLabel.text = "PC Cookie ✓ · TV 原画 Token ✓（免会员满速原画已就绪）"
            } else if dual.hasPcCookie && !dual.hasTvToken {
                statusPill.text = "  已授权  "
                statusPill.textColor = MarcoColors.success
                statusPill.backgroundColor = MarcoColors.success.withAlphaComponent(0.15)
                subtitleLabel.text = "PC Cookie ✓ · 未扫②（补扫 TV Token 解锁免会员满速原画）"
            } else if !dual.hasPcCookie && dual.hasTvToken {
                statusPill.text = "  仅 TV 令牌  "
                statusPill.textColor = MarcoColors.ratingGold
                statusPill.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.16)
                subtitleLabel.text = "TV Token ✓ · 未扫①（补扫网页 Cookie 支持分享转存）"
            } else {
                statusPill.text = "  未登录  "
                statusPill.textColor = MarcoColors.tertiaryText
                statusPill.backgroundColor = MarcoColors.subtleFill
                subtitleLabel.text = "支持扫码①（网页 Cookie）+ 扫码②（TV 原画 Token）免会员满速"
            }
            actionRowSecondary.isHidden = !(isLoggedIn || dual.hasPcCookie || dual.hasTvToken)
        } else {
            if isLoggedIn && isUsable {
                statusPill.text = "  已授权  "
                statusPill.textColor = MarcoColors.success
                statusPill.backgroundColor = MarcoColors.success.withAlphaComponent(0.15)
            } else if isLoggedIn {
                statusPill.text = "  待校验  "
                statusPill.textColor = MarcoColors.ratingGold
                statusPill.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.16)
            } else {
                statusPill.text = "  未登录  "
                statusPill.textColor = MarcoColors.tertiaryText
                statusPill.backgroundColor = MarcoColors.subtleFill
            }
            subtitleLabel.text = accountSummary
            actionRowSecondary.isHidden = !isLoggedIn
        }

        if !manualTextView.isFirstResponder {
            if provider == .uc {
                let dual = NetdiskService.parseUcDualCredential(existingCredential)
                manualTextView.text = dual.hasPcCookie ? dual.pcCookie : ""
                manualTextView.textColor = MarcoColors.primaryText
            } else if !existingCredential.isEmpty {
                let extracted = NetdiskSessionValidator.extractCookieHeader(
                    driveKey: provider.rawValue,
                    credential: existingCredential
                )
                manualTextView.text = extracted
                manualTextView.textColor = MarcoColors.primaryText
            } else if manualTextView.text.isEmpty {
                manualTextView.text = ""
            }
        }
        manualHeaderLabel.text = brand.manualPlaceholder

        if let note = validationNote, !note.text.isEmpty {
            manualFeedbackLabel.isHidden = false
            manualFeedbackLabel.text = note.text
            manualFeedbackLabel.textColor = note.isError ? MarcoColors.destructive : MarcoColors.success
        } else {
            manualFeedbackLabel.isHidden = true
        }
    }

    func updateQrState(active: Bool, loading: Bool, qrImage: UIImage?, statusText: String, canOpenApp: Bool) {
        qrContainer.isHidden = !active
        if loading {
            qrSpinner.startAnimating()
        } else {
            qrSpinner.stopAnimating()
        }
        qrImageView.image = qrImage
        qrStatusLabel.text = statusText
        qrOpenAppButton.isHidden = !canOpenApp
        qrShareButton.isEnabled = qrImage != nil
    }

    func setSavingManual(_ saving: Bool) {
        verifySaveButton.isEnabled = !saving
        let title = saving ? " 正在验证…" : (provider == .quark ? " 验证并保存" : " 立即验证保存")
        verifySaveButton.setTitle(title, for: .normal)
    }

    @objc private func handleHeaderTap() {
        MarcoHaptics.selection()
        onToggleExpand?()
    }

    @objc private func handleOpenAppAuth() {
        MarcoHaptics.selection()
        onOpenAppAuth?()
    }

    @objc private func handleWebAuth() {
        MarcoHaptics.selection()
        onWebAuth?()
    }

    @objc private func handleStartQr() {
        MarcoHaptics.selection()
        onStartQr?()
    }

    @objc private func handleStartUcTvQr() {
        MarcoHaptics.selection()
        onStartUcTvQr?()
    }

    @objc private func handleRefreshQr() {
        MarcoHaptics.selection()
        if let onRefreshQr = onRefreshQr {
            onRefreshQr()
        } else {
            onStartQr?()
        }
    }

    @objc private func handleCancelQr() {
        MarcoHaptics.light()
        onCancelQr?()
    }

    @objc private func handleOpenQrApp() {
        MarcoHaptics.selection()
        onOpenQrApp?()
    }

    @objc private func handleShareQr() {
        MarcoHaptics.selection()
        onShareQr?(qrShareButton)
    }

    @objc private func handleBrowse() {
        MarcoHaptics.selection()
        if brand.supportsPersonalBrowse {
            onBrowse?()
        } else {
            onQuickSync?()
        }
    }

    @objc private func handleLogout() {
        MarcoHaptics.warning()
        onLogout?()
    }

    @objc private func handlePaste() {
        MarcoHaptics.light()
        if let str = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !str.isEmpty {
            manualTextView.text = str
            manualTextView.textColor = MarcoColors.primaryText
        }
    }

    @objc private func handleSaveManual() {
        MarcoHaptics.selection()
        manualTextView.resignFirstResponder()
        onSaveManual?(manualTextView.text ?? "")
    }
}

// MARK: - Unified Config Center View Controller (All 11 Mainstream Drives & Chain C One-Tap Sync)

public final class ConfigCenterViewController: UIViewController {
    private static var displayProviders: [NetdiskProvider] {
        NetdiskProvider.defaultOrder
    }

    private let store: AppStateStore
    private let initialDriveFilter: NetdiskProvider?

    private let scrollView = UIScrollView()
    private let contentStack = UIStackView()
    private var contentLeadingConstraint: NSLayoutConstraint?
    private var contentTrailingConstraint: NSLayoutConstraint?

    /// Exposed for layout verification tests to assert full-width non-shrunk card stacking.
    public var mainContentStackForTesting: UIStackView { contentStack }

    // Privacy Space One-Click Outer Settings Import Banner (shown only when unlocked)
    private let privacyImportBanner = UIView()
    private let privacyImportButton = UIButton(type: .system)

    // Top Summary Card
    private let summaryGlass = MarcoGlassSurfaceView(style: .chrome, cornerRadius: MarcoRadii.card)
    private let summaryTitleLabel = UILabel()
    private let summaryStatsLabel = UILabel()
    private let prioritySummaryLabel = UILabel()
    private let syncAllButton = UIButton(type: .system)
    private let syncReceiptBanner = UIView()
    private let syncReceiptLabel = UILabel()
    private let priorityButton = UIButton(type: .system)
    private let lanTransferButton = UIButton(type: .system)
    private let validateAllButton = UIButton(type: .system)

    // Horizontal Scrollable Filter Pill Strip ("全部" + 11 Drives)
    private let filterScrollView = UIScrollView()
    private let filterPillStack = UIStackView()
    private var selectedFilterProvider: NetdiskProvider?
    private var filterAllPillButton: UIButton?
    private var filterProviderPillButtons: [NetdiskProvider: UIButton] = [:]

    private struct DriveCredentialSnapshot {
        let credential: String
        let isLoggedIn: Bool
        let isUsable: Bool
    }

    private var driveCards: [NetdiskProvider: ExpandableNetdiskCardView] = [:]
    private var lastDriveSnapshots: [NetdiskProvider: DriveCredentialSnapshot] = [:]
    private var expandedProviders: Set<NetdiskProvider> = []
    private var feedbackByProvider: [NetdiskProvider: (text: String, isError: Bool)] = [:]
    private enum UcQrMode {
        case pcCookie
        case tvToken
    }

    private var activeQrProvider: NetdiskProvider?
    private var activeUcQrMode: UcQrMode = .pcCookie
    private var activeQrSession: NetdiskQrSession?
    private var activeQrImage: UIImage?
    private var qrPollTask: Task<Void, Never>?
    private var immediateQrPollTask: Task<Void, Never>?
    private var isImmediateQrPollInFlight = false
    private var didScrollToInitialDrive = false

    private let autoOpenBrowserOnLogin: Bool
    private var didAutoOpenBrowserAfterLogin = false

    public init(
        store: AppStateStore = .shared,
        initialDriveFilter: NetdiskProvider? = nil,
        autoOpenBrowserOnLogin: Bool = false
    ) {
        self.store = store
        self.initialDriveFilter = initialDriveFilter
        self.autoOpenBrowserOnLogin = autoOpenBrowserOnLogin
        super.init(nibName: nil, bundle: nil)
        if let initial = initialDriveFilter {
            expandedProviders.insert(initial)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        qrPollTask?.cancel()
        immediateQrPollTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    public static func presentSheet(
        from presenter: UIViewController,
        store: AppStateStore = .shared,
        initialDriveFilter: NetdiskProvider? = nil,
        autoOpenBrowserOnLogin: Bool = false
    ) {
        let vc = ConfigCenterViewController(
            store: store,
            initialDriveFilter: initialDriveFilter,
            autoOpenBrowserOnLogin: autoOpenBrowserOnLogin
        )
        vc.navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "完成",
            style: .done,
            target: vc,
            action: #selector(closeSheetTapped)
        )
        let options = MarcoModalOptions(
            detents: [.large],
            preferredFormSheetSize: CGSize(width: 580, height: 680),
            prefersGrabberVisible: true,
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: presenter, options: options)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "配置中心"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        navigationItem.rightBarButtonItem = UIBarButtonItem(
            title: "线路排序",
            style: .plain,
            target: self,
            action: #selector(openDrivePriorityTapped)
        )

        setupLayout()
        buildSummaryCard()
        buildFilterAndDriveCards()
        refreshAllUI()

        let nc = NotificationCenter.default
        nc.addObserver(
            self,
            selector: #selector(handleStateChanged),
            name: .marcoStateDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handlePrivacyDidChange),
            name: .marcoPrivacyDidChange,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleAppReturnedToForeground),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleAppReturnedToForeground),
            name: UIApplication.willEnterForegroundNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleKeyboardWillChangeFrame(_:)),
            name: UIResponder.keyboardWillChangeFrameNotification,
            object: nil
        )
        nc.addObserver(
            self,
            selector: #selector(handleKeyboardWillHide(_:)),
            name: UIResponder.keyboardWillHideNotification,
            object: nil
        )
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateContentHorizontalMargins()
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass {
            updateContentHorizontalMargins()
        }
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateFilterPillStyles()
            syncReceiptBanner.applyHairlineBorder(color: MarcoColors.success.withAlphaComponent(0.36))
            privacyImportBanner.applyHairlineBorder(color: MarcoColors.ratingGold.withAlphaComponent(0.45))
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if !didScrollToInitialDrive, let target = initialDriveFilter, let card = driveCards[target] {
            didScrollToInitialDrive = true
            view.layoutIfNeeded()
            let rect = card.convert(card.bounds, to: scrollView)
            scrollView.scrollRectToVisible(rect.insetBy(dx: 0, dy: -16), animated: true)
        }
    }

    @objc private func closeSheetTapped() {
        qrPollTask?.cancel()
        immediateQrPollTask?.cancel()
        dismiss(animated: true)
    }

    @objc private func handleStateChanged() {
        refreshAllUI()
    }

    @objc private func handlePrivacyDidChange() {
        cancelActiveQr()
        feedbackByProvider.removeAll()
        refreshAllUI()
    }

    @objc private func importOuterSettingsTapped(_ sender: UIButton) {
        MarcoHaptics.selection()
        store.presentImportOuterSettingsSheet(from: self, sourceView: sender) { [weak self] _ in
            self?.refreshAllUI()
        }
    }

    @objc private func handleAppReturnedToForeground() {
        pollActiveQrSessionNow()
    }

    @objc private func handleKeyboardWillChangeFrame(_ note: Notification) {
        guard let endFrame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let localFrame = view.convert(endFrame, from: nil)
        let overlap = max(0, view.bounds.maxY - localFrame.minY - view.safeAreaInsets.bottom)
        let bottomInset = max(24, overlap + 16)
        scrollView.contentInset.bottom = bottomInset
        scrollView.verticalScrollIndicatorInsets.bottom = bottomInset
    }

    @objc private func handleKeyboardWillHide(_ note: Notification) {
        scrollView.contentInset.bottom = 24
        scrollView.verticalScrollIndicatorInsets.bottom = 24
    }

    private func updateContentHorizontalMargins() {
        let width = view.bounds.width
        guard width > 0 else { return }
        let sideMargin: CGFloat
        if width > 860 {
            sideMargin = max(24, floor((width - 720) * 0.5))
        } else {
            sideMargin = traitCollection.horizontalSizeClass == .regular ? 24 : 16
        }
        if contentLeadingConstraint?.constant != sideMargin {
            contentLeadingConstraint?.constant = sideMargin
            contentTrailingConstraint?.constant = -sideMargin
        }
    }

    // MARK: - View Construction

    private func setupLayout() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.alwaysBounceVertical = true
        scrollView.keyboardDismissMode = .interactive
        scrollView.contentInset.bottom = 24
        scrollView.verticalScrollIndicatorInsets.bottom = 24
        view.addSubview(scrollView)

        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.axis = .vertical
        contentStack.spacing = 14
        contentStack.alignment = .fill
        scrollView.addSubview(contentStack)

        let guide = view.safeAreaLayoutGuide
        let initialMargin: CGFloat = traitCollection.horizontalSizeClass == .regular ? 24 : 16
        let leadingC = contentStack.leadingAnchor.constraint(
            equalTo: scrollView.contentLayoutGuide.leadingAnchor,
            constant: initialMargin
        )
        let trailingC = contentStack.trailingAnchor.constraint(
            equalTo: scrollView.contentLayoutGuide.trailingAnchor,
            constant: -initialMargin
        )
        contentLeadingConstraint = leadingC
        contentTrailingConstraint = trailingC

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: guide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            scrollView.contentLayoutGuide.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor),

            contentStack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor, constant: 14),
            contentStack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor, constant: -28),
            leadingC,
            trailingC,
        ])
    }

    private func buildSummaryCard() {
        privacyImportBanner.translatesAutoresizingMaskIntoConstraints = false
        privacyImportBanner.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.12)
        privacyImportBanner.applyContinuousCorners(MarcoRadii.card)
        privacyImportBanner.applyHairlineBorder(color: MarcoColors.ratingGold.withAlphaComponent(0.45))
        privacyImportBanner.isHidden = !store.isPrivacySpaceUnlocked

        let privStack = UIStackView()
        privStack.translatesAutoresizingMaskIntoConstraints = false
        privStack.axis = .vertical
        privStack.spacing = 8
        privacyImportBanner.addSubview(privStack)

        let privHeaderRow = UIStackView()
        privHeaderRow.axis = .horizontal
        privHeaderRow.alignment = .center
        privHeaderRow.spacing = 6

        let privIcon = UIImageView(image: MarcoSymbols.image(
            "lock.shield.fill",
            pointSize: 16,
            weight: .semibold,
            hierarchicalColor: MarcoColors.ratingGold
        ))
        privIcon.contentMode = .scaleAspectFit
        privIcon.setContentHuggingPriority(.required, for: .horizontal)

        let privTitle = UILabel()
        privTitle.text = "隐私空间独立网盘配置"
        privTitle.font = MarcoTypography.cardTitle
        privTitle.textColor = MarcoColors.ratingGold

        privHeaderRow.addArrangedSubview(privIcon)
        privHeaderRow.addArrangedSubview(privTitle)

        let privSub = UILabel()
        privSub.text = "当前网盘登录态与排序仅保存在隐私空间内，也可一键深拷贝外部空间的网盘授权与配置。"
        privSub.font = MarcoTypography.caption
        privSub.textColor = MarcoColors.secondaryText
        privSub.numberOfLines = 0

        privacyImportButton.translatesAutoresizingMaskIntoConstraints = false
        privacyImportButton.accessibilityIdentifier = "marco.privacy.import_outer_settings_button"
        privacyImportButton.setTitle(" 一键读取外部空间设置", for: .normal)
        privacyImportButton.setTitleColor(.black, for: .normal)
        privacyImportButton.tintColor = .black
        privacyImportButton.titleLabel?.font = UIFont.systemFont(ofSize: 13.5, weight: .semibold)
        privacyImportButton.setImage(
            MarcoSymbols.image("square.and.arrow.down", pointSize: 13.5, weight: .semibold, hierarchicalColor: .black),
            for: .normal
        )
        privacyImportButton.backgroundColor = MarcoColors.ratingGold
        privacyImportButton.applyContinuousCorners(10)
        privacyImportButton.contentEdgeInsets = UIEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        privacyImportButton.heightAnchor.constraint(equalToConstant: 38).isActive = true
        privacyImportButton.addTarget(self, action: #selector(importOuterSettingsTapped(_:)), for: .touchUpInside)

        privStack.addArrangedSubview(privHeaderRow)
        privStack.addArrangedSubview(privSub)
        privStack.addArrangedSubview(privacyImportButton)

        NSLayoutConstraint.activate([
            privStack.topAnchor.constraint(equalTo: privacyImportBanner.topAnchor, constant: 12),
            privStack.leadingAnchor.constraint(equalTo: privacyImportBanner.leadingAnchor, constant: 14),
            privStack.trailingAnchor.constraint(equalTo: privacyImportBanner.trailingAnchor, constant: -14),
            privStack.bottomAnchor.constraint(equalTo: privacyImportBanner.bottomAnchor, constant: -12),
        ])
        contentStack.addArrangedSubview(privacyImportBanner)

        summaryGlass.translatesAutoresizingMaskIntoConstraints = false
        contentStack.addArrangedSubview(summaryGlass)

        let vStack = UIStackView()
        vStack.translatesAutoresizingMaskIntoConstraints = false
        vStack.axis = .vertical
        vStack.spacing = 10
        summaryGlass.contentView.addSubview(vStack)

        let headerRow = UIStackView()
        headerRow.axis = .horizontal
        headerRow.alignment = .center
        headerRow.spacing = 8

        let icon = UIImageView(image: MarcoSymbols.image(
            "externaldrive.fill.badge.icloud",
            pointSize: 19,
            weight: .semibold,
            hierarchicalColor: MarcoColors.accentTint
        ))
        icon.contentMode = .scaleAspectFit
        icon.setContentHuggingPriority(.required, for: .horizontal)

        summaryTitleLabel.font = MarcoTypography.sectionHeader
        summaryTitleLabel.textColor = MarcoColors.primaryText
        summaryTitleLabel.adjustsFontSizeToFitWidth = true
        summaryTitleLabel.minimumScaleFactor = 0.85

        headerRow.addArrangedSubview(icon)
        headerRow.addArrangedSubview(summaryTitleLabel)

        summaryStatsLabel.font = MarcoTypography.cardSubtitle
        summaryStatsLabel.textColor = MarcoColors.secondaryText
        summaryStatsLabel.numberOfLines = 0

        prioritySummaryLabel.font = MarcoTypography.caption
        prioritySummaryLabel.textColor = MarcoColors.accentTint
        prioritySummaryLabel.numberOfLines = 2

        // Chain C Prominent One-Tap Full-Chain Cookie Sync CTA
        syncAllButton.translatesAutoresizingMaskIntoConstraints = false
        syncAllButton.accessibilityIdentifier = "marco.config_center.sync_all_button"
        syncAllButton.setTitle(" 一键同步 Cookie 至全部订阅源", for: .normal)
        syncAllButton.setTitleColor(.white, for: .normal)
        syncAllButton.tintColor = .white
        syncAllButton.titleLabel?.font = UIFont.systemFont(ofSize: 14, weight: .semibold)
        syncAllButton.titleLabel?.numberOfLines = 1
        syncAllButton.titleLabel?.adjustsFontSizeToFitWidth = true
        syncAllButton.titleLabel?.minimumScaleFactor = 0.85
        syncAllButton.setImage(
            MarcoSymbols.image("arrow.triangle.2.circlepath", pointSize: 14, weight: .semibold, hierarchicalColor: .white),
            for: .normal
        )
        syncAllButton.backgroundColor = MarcoColors.accentTint
        syncAllButton.applyContinuousCorners(12)
        syncAllButton.contentEdgeInsets = UIEdgeInsets(top: 10, left: 14, bottom: 10, right: 14)
        syncAllButton.heightAnchor.constraint(equalToConstant: 42).isActive = true
        syncAllButton.addTarget(self, action: #selector(syncAllNetdiskCredentialsTapped), for: .touchUpInside)

        // Inline Verification Receipt Banner (shown after one-tap or automatic sync)
        syncReceiptBanner.translatesAutoresizingMaskIntoConstraints = false
        syncReceiptBanner.accessibilityIdentifier = "marco.config_center.sync_receipt_banner"
        syncReceiptBanner.backgroundColor = MarcoColors.success.withAlphaComponent(0.13)
        syncReceiptBanner.applyContinuousCorners(10)
        syncReceiptBanner.applyHairlineBorder(color: MarcoColors.success.withAlphaComponent(0.36))
        syncReceiptBanner.isHidden = true

        let receiptIcon = UIImageView(image: MarcoSymbols.image(
            "checkmark.circle.fill",
            pointSize: 15,
            weight: .semibold,
            hierarchicalColor: MarcoColors.success
        ))
        receiptIcon.translatesAutoresizingMaskIntoConstraints = false
        receiptIcon.contentMode = .scaleAspectFit
        receiptIcon.setContentHuggingPriority(.required, for: .horizontal)

        syncReceiptLabel.translatesAutoresizingMaskIntoConstraints = false
        syncReceiptLabel.font = MarcoTypography.caption
        syncReceiptLabel.textColor = MarcoColors.primaryText
        syncReceiptLabel.numberOfLines = 0

        syncReceiptBanner.addSubview(receiptIcon)
        syncReceiptBanner.addSubview(syncReceiptLabel)
        NSLayoutConstraint.activate([
            receiptIcon.leadingAnchor.constraint(equalTo: syncReceiptBanner.leadingAnchor, constant: 10),
            receiptIcon.topAnchor.constraint(equalTo: syncReceiptBanner.topAnchor, constant: 9),
            receiptIcon.widthAnchor.constraint(equalToConstant: 16),
            receiptIcon.heightAnchor.constraint(equalToConstant: 16),

            syncReceiptLabel.leadingAnchor.constraint(equalTo: receiptIcon.trailingAnchor, constant: 8),
            syncReceiptLabel.trailingAnchor.constraint(equalTo: syncReceiptBanner.trailingAnchor, constant: -10),
            syncReceiptLabel.topAnchor.constraint(equalTo: syncReceiptBanner.topAnchor, constant: 8),
            syncReceiptLabel.bottomAnchor.constraint(equalTo: syncReceiptBanner.bottomAnchor, constant: -8),
        ])

        configureSummaryPill(priorityButton, title: "线路排序", symbol: "arrow.up.arrow.down", primary: false)
        priorityButton.addTarget(self, action: #selector(openDrivePriorityTapped), for: .touchUpInside)

        configureSummaryPill(lanTransferButton, title: "扫码快传", symbol: "qrcode.viewfinder", primary: false)
        lanTransferButton.addTarget(self, action: #selector(openLanTransferTapped), for: .touchUpInside)

        configureSummaryPill(validateAllButton, title: "校验会话", symbol: "checkmark.seal", primary: false)
        validateAllButton.addTarget(self, action: #selector(validateAllAccountsTapped), for: .touchUpInside)

        let btnRow = UIStackView(arrangedSubviews: [priorityButton, lanTransferButton, validateAllButton])
        btnRow.axis = .horizontal
        btnRow.spacing = 8
        btnRow.distribution = .fillEqually

        vStack.addArrangedSubview(headerRow)
        vStack.addArrangedSubview(summaryStatsLabel)
        vStack.addArrangedSubview(prioritySummaryLabel)
        vStack.addArrangedSubview(syncAllButton)
        vStack.addArrangedSubview(syncReceiptBanner)
        vStack.addArrangedSubview(btnRow)

        NSLayoutConstraint.activate([
            vStack.topAnchor.constraint(equalTo: summaryGlass.contentView.topAnchor, constant: 14),
            vStack.leadingAnchor.constraint(equalTo: summaryGlass.contentView.leadingAnchor, constant: 16),
            vStack.trailingAnchor.constraint(equalTo: summaryGlass.contentView.trailingAnchor, constant: -16),
            vStack.bottomAnchor.constraint(equalTo: summaryGlass.contentView.bottomAnchor, constant: -14),
        ])
    }

    private func configureSummaryPill(_ button: UIButton, title: String, symbol: String, primary: Bool) {
        let fg = primary ? MarcoColors.primaryActionForeground : MarcoColors.primaryText
        let bg = primary ? MarcoColors.primaryActionFill : MarcoColors.subtleFill
        button.setTitle(" \(title)", for: .normal)
        button.setTitleColor(fg, for: .normal)
        button.tintColor = fg
        button.titleLabel?.font = MarcoTypography.badge
        button.titleLabel?.numberOfLines = 1
        button.titleLabel?.lineBreakMode = .byTruncatingTail
        button.titleLabel?.adjustsFontSizeToFitWidth = true
        button.titleLabel?.minimumScaleFactor = 0.82
        button.setImage(MarcoSymbols.image(symbol, pointSize: 12, weight: .semibold, hierarchicalColor: fg), for: .normal)
        button.backgroundColor = bg
        button.applyContinuousCorners(10)
        button.contentEdgeInsets = UIEdgeInsets(top: 7, left: 6, bottom: 7, right: 6)
        button.heightAnchor.constraint(equalToConstant: 34).isActive = true
    }

    private func buildFilterAndDriveCards() {
        // Sleek Horizontal Scrollable Filter Pill Strip ("全部" + all 11 drives)
        filterScrollView.translatesAutoresizingMaskIntoConstraints = false
        filterScrollView.showsHorizontalScrollIndicator = false
        filterScrollView.showsVerticalScrollIndicator = false
        filterScrollView.alwaysBounceHorizontal = true
        filterScrollView.clipsToBounds = true
        filterScrollView.heightAnchor.constraint(equalToConstant: 36).isActive = true

        filterPillStack.translatesAutoresizingMaskIntoConstraints = false
        filterPillStack.axis = .horizontal
        filterPillStack.spacing = 8
        filterPillStack.alignment = .center
        filterScrollView.addSubview(filterPillStack)

        NSLayoutConstraint.activate([
            filterPillStack.topAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.topAnchor),
            filterPillStack.bottomAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.bottomAnchor),
            filterPillStack.leadingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.leadingAnchor),
            filterPillStack.trailingAnchor.constraint(equalTo: filterScrollView.contentLayoutGuide.trailingAnchor),
            filterPillStack.heightAnchor.constraint(equalTo: filterScrollView.frameLayoutGuide.heightAnchor),
        ])

        let allBtn = makeFilterPillButton(title: "全部", provider: nil)
        filterAllPillButton = allBtn
        filterPillStack.addArrangedSubview(allBtn)

        for provider in Self.displayProviders {
            let shortTitle = IOSDrivePrioritySheetViewController.driveShortName(for: provider.rawValue)
            let pill = makeFilterPillButton(title: shortTitle, provider: provider)
            filterProviderPillButtons[provider] = pill
            filterPillStack.addArrangedSubview(pill)
        }
        contentStack.addArrangedSubview(filterScrollView)

        for provider in Self.displayProviders {
            let card = ExpandableNetdiskCardView(provider: provider)
            card.onToggleExpand = { [weak self] in
                guard let self = self else { return }
                if self.expandedProviders.contains(provider) {
                    self.expandedProviders.remove(provider)
                } else {
                    self.expandedProviders.insert(provider)
                }
                UIView.animate(withDuration: 0.24, delay: 0, options: [.curveEaseInOut, .allowUserInteraction]) {
                    self.refreshCard(for: provider)
                    self.view.layoutIfNeeded()
                }
            }
            card.onOpenAppAuth = { [weak self] in self?.launchNativeAppAuth(for: provider) }
            card.onWebAuth = { [weak self] in self?.startWebAuth(for: provider) }
            card.onStartQr = { [weak self] in
                self?.startQrLogin(for: provider, ucMode: .pcCookie, autoOpenNativeApp: false)
            }
            card.onStartUcTvQr = { [weak self] in
                self?.startQrLogin(for: .uc, ucMode: .tvToken, autoOpenNativeApp: false)
            }
            card.onRefreshQr = { [weak self] in
                guard let self = self else { return }
                let mode: UcQrMode = (provider == .uc && self.activeQrProvider == .uc) ? self.activeUcQrMode : .pcCookie
                self.startQrLogin(for: provider, ucMode: mode, autoOpenNativeApp: false)
            }
            card.onCancelQr = { [weak self] in self?.cancelActiveQr() }
            card.onOpenQrApp = { [weak self] in self?.openNativeDriveAppForActiveQr() }
            card.onShareQr = { [weak self] anchor in self?.shareActiveQrImage(from: anchor) }
            card.onBrowse = { [weak self] in self?.openDriveBrowser(for: provider) }
            card.onQuickSync = { [weak self] in self?.syncAllNetdiskCredentialsTapped() }
            card.onLogout = { [weak self] in self?.confirmLogout(for: provider) }
            card.onSaveManual = { [weak self] raw in self?.saveManualCredential(raw, for: provider) }

            driveCards[provider] = card
            contentStack.addArrangedSubview(card)
        }
    }

    private func makeFilterPillButton(title: String, provider: NetdiskProvider?) -> UIButton {
        let btn = UIButton(type: .system)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.setTitle(title, for: .normal)
        btn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        btn.titleLabel?.numberOfLines = 1
        btn.applyContinuousCorners(16)
        btn.contentEdgeInsets = UIEdgeInsets(top: 6, left: 13, bottom: 6, right: 13)
        btn.heightAnchor.constraint(equalToConstant: 32).isActive = true
        btn.setContentHuggingPriority(.required, for: .horizontal)
        btn.setContentCompressionResistancePriority(.required, for: .horizontal)
        btn.addAction(UIAction { [weak self, weak btn] _ in
            guard let self = self else { return }
            self.selectFilterProvider(provider, sourceButton: btn)
        }, for: .touchUpInside)
        return btn
    }

    private func snapshotDriveCredential(for provider: NetdiskProvider) -> DriveCredentialSnapshot {
        let cred = store.storage.netdiskCredential(for: provider.rawValue)
        let loggedIn = !cred.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let usable: Bool
        if provider == .uc && loggedIn {
            let dual = NetdiskService.parseUcDualCredential(cred)
            usable = dual.hasPcCookie || dual.hasTvToken || NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: cred)
        } else {
            usable = loggedIn && NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: cred)
        }
        return DriveCredentialSnapshot(credential: cred, isLoggedIn: loggedIn, isUsable: usable)
    }

    private func snapshotDriveCredentials(for providers: [NetdiskProvider]) -> [NetdiskProvider: DriveCredentialSnapshot] {
        var snapshots: [NetdiskProvider: DriveCredentialSnapshot] = [:]
        snapshots.reserveCapacity(providers.count)
        for provider in providers {
            snapshots[provider] = snapshotDriveCredential(for: provider)
        }
        return snapshots
    }

    private func updateFilterPillStyles(
        snapshots: [NetdiskProvider: DriveCredentialSnapshot]? = nil
    ) {
        let resolvedSnapshots: [NetdiskProvider: DriveCredentialSnapshot]
        if let provided = snapshots {
            resolvedSnapshots = provided
        } else if !lastDriveSnapshots.isEmpty {
            resolvedSnapshots = lastDriveSnapshots
        } else {
            let fresh = snapshotDriveCredentials(for: Self.displayProviders)
            lastDriveSnapshots = fresh
            resolvedSnapshots = fresh
        }

        let totalLogged = resolvedSnapshots.values.filter(\.isLoggedIn).count
        if let allBtn = filterAllPillButton {
            let isSelected = (selectedFilterProvider == nil)
            allBtn.setTitle("全部 (\(totalLogged)/\(Self.displayProviders.count))", for: .normal)
            allBtn.backgroundColor = isSelected ? MarcoColors.primaryActionFill : MarcoColors.cardSurface
            allBtn.setTitleColor(isSelected ? MarcoColors.primaryActionForeground : MarcoColors.primaryText, for: .normal)
            if isSelected {
                allBtn.layer.borderWidth = 0
                allBtn.layer.borderColor = nil
            } else {
                allBtn.applyHairlineBorder()
            }
        }

        for provider in Self.displayProviders {
            guard let btn = filterProviderPillButtons[provider] else { continue }
            let isSelected = (selectedFilterProvider == provider)
            let isLoggedIn = resolvedSnapshots[provider]?.isLoggedIn ?? false
            let shortName = IOSDrivePrioritySheetViewController.driveShortName(for: provider.rawValue)
            let title = isLoggedIn ? "● \(shortName)" : shortName
            let brand = NetdiskBrandStyle.style(for: provider)

            btn.setTitle(title, for: .normal)
            if isSelected {
                btn.backgroundColor = brand.colorStart
                btn.setTitleColor(.white, for: .normal)
                btn.layer.borderWidth = 0
                btn.layer.borderColor = nil
            } else {
                btn.backgroundColor = isLoggedIn
                    ? brand.colorStart.withAlphaComponent(0.11)
                    : MarcoColors.cardSurface
                btn.setTitleColor(isLoggedIn ? brand.colorStart : MarcoColors.primaryText, for: .normal)
                btn.applyHairlineBorder(
                    color: isLoggedIn ? brand.colorStart.withAlphaComponent(0.35) : MarcoColors.hairlineBorder
                )
            }
        }
    }

    // MARK: - Refresh UI

    private func refreshAllUI() {
        privacyImportBanner.isHidden = !store.isPrivacySpaceUnlocked
        let providers = Self.displayProviders
        let snapshots = snapshotDriveCredentials(for: providers)
        lastDriveSnapshots = snapshots

        let isPriv = store.isPrivacySpaceUnlocked
        let loggedCount = snapshots.values.filter(\.isLoggedIn).count
        let visibleSubs = store.storage.subscriptions().filter { $0.isEffectivelyPrivate == isPriv }
        let mediaCount = store.storage.embyAccounts(isPrivate: isPriv).count
            + store.storage.mediaLibraryAccounts(isPrivate: isPriv).count

        summaryTitleLabel.text = "多源网盘与配置中心（\(loggedCount)/\(providers.count)）"
        summaryStatsLabel.text = "已配置 \(visibleSubs.count) 条片源订阅 · \(mediaCount) 个媒体库 · 一次登录全片源通用（Apple Keychain 加密）"

        let prefs = store.storage.preferences()
        let orderNames = prefs.netdiskDriveOrder.compactMap { NetdiskProvider.fromKey($0)?.tvName }
        let orderText = orderNames.isEmpty
            ? NetdiskProvider.defaultOrder.map(\.tvName).joined(separator: " > ")
            : orderNames.joined(separator: " > ")
        prioritySummaryLabel.text = "当前网盘优先序：\(orderText)"

        updateFilterPillStyles(snapshots: snapshots)

        for provider in providers {
            let visible = (selectedFilterProvider == nil) || (selectedFilterProvider == provider)
            driveCards[provider]?.isHidden = !visible
            refreshCard(for: provider, snapshot: snapshots[provider])
        }
    }

    private func refreshCard(
        for provider: NetdiskProvider,
        snapshot: DriveCredentialSnapshot? = nil
    ) {
        guard let card = driveCards[provider] else { return }
        let resolved: DriveCredentialSnapshot
        if let provided = snapshot {
            resolved = provided
        } else {
            let fresh = snapshotDriveCredential(for: provider)
            lastDriveSnapshots[provider] = fresh
            resolved = fresh
        }
        let summary = buildAccountSummary(
            provider: provider,
            credential: resolved.credential,
            isLoggedIn: resolved.isLoggedIn,
            isUsable: resolved.isUsable
        )

        card.update(
            isLoggedIn: resolved.isLoggedIn,
            isUsable: resolved.isUsable,
            accountSummary: summary,
            expanded: expandedProviders.contains(provider),
            existingCredential: resolved.credential,
            validationNote: feedbackByProvider[provider]
        )

        if activeQrProvider != provider {
            card.updateQrState(active: false, loading: false, qrImage: nil, statusText: "", canOpenApp: false)
        }
    }

    private func buildAccountSummary(
        provider: NetdiskProvider,
        credential: String,
        isLoggedIn: Bool,
        isUsable: Bool
    ) -> String {
        guard isLoggedIn else {
            let supportsApp = NetdiskService.supportsNativeAppLaunch(driveKey: provider.rawValue)
            let brand = NetdiskBrandStyle.style(for: provider)
            if supportsApp && brand.supportsNativeQr {
                return "未授权 · 展开支持打开 App 授权、扫码登录、网页登录或手动粘贴"
            }
            if supportsApp {
                return "未授权 · 展开支持打开 App 授权、网页登录或手动粘贴凭证"
            }
            return "未授权 · 展开支持网页授权自动捕获或手动粘贴凭证"
        }
        let meta = extractCredentialMetadata(credential)
        var parts: [String] = []
        if let nick = meta.nickname, !nick.isEmpty {
            parts.append("账号：\(nick)")
        }
        if let vip = meta.vipBadge, !vip.isEmpty {
            parts.append(vip)
        }
        if parts.isEmpty {
            parts.append(isUsable ? "会话凭证有效 · 已接入全片源网盘解析" : "凭证格式待重新校验，建议重新授权")
        } else {
            parts.append(isUsable ? "会话有效" : "待校验")
        }
        return parts.joined(separator: " · ")
    }

    private func extractCredentialMetadata(_ raw: String) -> (nickname: String?, vipBadge: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"),
              let data = trimmed.data(using: .utf8),
              let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else {
            return (nil, nil)
        }
        let nickname = (dict["nickname"] as? String)
            ?? (dict["userName"] as? String)
            ?? (dict["username"] as? String)
            ?? (dict["nick_name"] as? String)
        let memberType = (dict["memberType"] as? String) ?? (dict["member_type"] as? String) ?? ""
        let isVip = (dict["isVip"] as? Bool) ?? (dict["vip"] as? Bool) ?? !memberType.isEmpty
        let vipBadge: String? = {
            if !memberType.isEmpty { return memberType.uppercased() }
            return isVip ? "VIP 会员" : nil
        }()
        return (nickname, vipBadge)
    }

    private func formatSyncReceipt(_ report: NetdiskSyncAuditReport) -> String {
        "已同步 \(report.loggedInDriveCount) 个已登录网盘凭证至 \(report.matchedSiteCount) 个订阅源站点与本地沙盒（\(report.syncedFileCount) 份配置文件），旧无凭证详情缓存已清空。"
    }

    private func showSyncReceiptBanner(_ message: String) {
        syncReceiptLabel.text = message
        if syncReceiptBanner.isHidden {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) {
                self.syncReceiptBanner.isHidden = false
                self.view.layoutIfNeeded()
            }
        }
    }

    // MARK: - Actions

    private func selectFilterProvider(_ provider: NetdiskProvider?, sourceButton: UIButton?) {
        MarcoHaptics.selection()
        selectedFilterProvider = provider
        if let target = provider {
            expandedProviders.insert(target)
        }
        refreshAllUI()
        if let btn = sourceButton {
            filterScrollView.layoutIfNeeded()
            filterScrollView.scrollRectToVisible(btn.frame.insetBy(dx: -16, dy: 0), animated: true)
        }
    }

    @objc private func syncAllNetdiskCredentialsTapped() {
        MarcoHaptics.success()
        let report = syncAllCredentialsAfterMutation()
        let message = formatSyncReceipt(report)

        let alert = UIAlertController(
            title: "凭证同步完成",
            message: message,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "好", style: .default))
        present(alert, animated: true)
    }

    @objc private func openDrivePriorityTapped() {
        MarcoHaptics.selection()
        IOSDrivePrioritySheetViewController.presentSheet(from: self, store: store)
    }

    @objc private func openLanTransferTapped() {
        MarcoHaptics.selection()
        let vc = CloudSyncAndLanSettingsViewController(store: store)
        if let nav = navigationController {
            nav.pushViewController(vc, animated: true)
        } else {
            MarcoModalPresenter.present(
                vc,
                from: self,
                options: MarcoModalOptions(detents: [.large], wrapInNavigationController: true)
            )
        }
    }

    @objc private func validateAllAccountsTapped() {
        MarcoHaptics.selection()
        validateAllButton.isEnabled = false
        validateAllButton.setTitle(" 校验中…", for: .normal)
        Task { [weak self] in
            guard let self = self else { return }
            defer {
                self.validateAllButton.isEnabled = true
                self.validateAllButton.setTitle(" 校验会话", for: .normal)
            }
            for provider in Self.displayProviders {
                let cred = self.store.storage.netdiskCredential(for: provider.rawValue)
                guard !cred.isEmpty else { continue }
                if provider == .quark {
                    do {
                        let refreshed = try await self.store.netdiskService.validateQuarkSessionCookie(cred)
                        try? self.store.storage.setNetdiskCredential(refreshed, for: provider.rawValue)
                        self.feedbackByProvider[provider] = ("夸克云端会话验证通过，已刷新最新凭据", false)
                    } catch {
                        self.feedbackByProvider[provider] = (error.localizedDescription, true)
                    }
                } else if provider == .uc {
                    let dual = NetdiskService.parseUcDualCredential(cred)
                    if dual.isDualReady {
                        self.feedbackByProvider[provider] = ("UC 双凭据原画有效（PC Cookie + TV 原画 Token 均已就绪）", false)
                    } else if dual.hasPcCookie {
                        self.feedbackByProvider[provider] = ("UC PC Cookie 有效（可补扫② TV 原画 Token 解锁免会员满速原画）", false)
                    } else if dual.hasTvToken {
                        self.feedbackByProvider[provider] = ("UC TV 原画 Token 有效（可补扫① 网页 Cookie 支持分享转存）", false)
                    } else {
                        let ok = NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: cred)
                        self.feedbackByProvider[provider] = ok
                            ? ("\(provider.displayName)本地凭证结构完整有效", false)
                            : ("\(provider.displayName)凭证无效或已失效，请重新登录", true)
                    }
                } else {
                    let ok = NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: cred)
                    self.feedbackByProvider[provider] = ok
                        ? ("\(provider.displayName)本地凭证结构完整有效", false)
                        : ("\(provider.displayName)凭证无效或已失效，请重新登录", true)
                }
            }
            self.syncAllCredentialsAfterMutation()
        }
    }

    private func startWebAuth(for provider: NetdiskProvider) {
        cancelActiveQr()
        guard let kind = NetdiskDriveKind(identifier: provider.rawValue) else { return }
        NetdiskWebAuthViewController.present(from: self, drive: kind) { [weak self] result in
            guard let self = self, let result = result else { return }
            switch result {
            case .credential(let raw):
                self.saveManualCredential(raw, for: provider)
            case .bizExt(let biz):
                if let rt = NetdiskService.extractAliRefreshTokenFromBizExt(biz) {
                    self.saveManualCredential("ali_token=\(rt)", for: provider)
                } else {
                    self.feedbackByProvider[provider] = ("未能从阿里云盘网页回调解析令牌，请改用扫码登录", true)
                    self.refreshCard(for: provider)
                }
            case .openScanApp:
                self.launchNativeAppAuth(for: provider)
            }
        }
    }

    private func launchNativeAppAuth(for provider: NetdiskProvider) {
        let brand = NetdiskBrandStyle.style(for: provider)
        if brand.supportsNativeQr {
            expandedProviders.insert(provider)
            if activeQrProvider == provider, activeQrSession != nil, !(provider == .uc && activeUcQrMode == .tvToken) {
                refreshCard(for: provider)
                openNativeDriveAppForActiveQr()
                pollActiveQrSessionNow()
                return
            }
            startQrLogin(for: provider, ucMode: .pcCookie, autoOpenNativeApp: true)
            return
        }

        // Drives with native app deep links that do not expose a native QR polling endpoint (e.g. Xunlei).
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let webUrl = NetdiskService.buildNativeWebAuthUrl(driveKey: provider.rawValue)
        let links = NetdiskService.buildNativeAppDeepLinks(
            driveKey: provider.rawValue,
            qrContent: webUrl,
            isTablet: isPad
        )
        openFirstSupportedDeepLink(links)
        feedbackByProvider[provider] = ("已尝试唤起 \(provider.displayName) 客户端，若未自动回调可使用「网页登录」完成授权", false)
        refreshCard(for: provider)
    }

    private static func resolveQrImage(for qrUrl: String, size: CGSize) -> UIImage? {
        let trimmed = qrUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.lowercased().hasPrefix("data:image/"),
           let commaRange = trimmed.range(of: ",")
        {
            let b64Payload = String(trimmed[commaRange.upperBound...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let pngData = Data(base64Encoded: b64Payload, options: .ignoreUnknownCharacters),
               let decodedImage = UIImage(data: pngData)
            {
                return decodedImage
            }
        }
        return MarcoQrCodeGenerator.image(for: trimmed, size: size)
    }

    private func startQrLogin(
        for provider: NetdiskProvider,
        ucMode: UcQrMode = .pcCookie,
        autoOpenNativeApp: Bool = false
    ) {
        cancelActiveQr()
        expandedProviders.insert(provider)
        let resolvedUcMode: UcQrMode = (provider == .uc) ? ucMode : .pcCookie
        activeQrProvider = provider
        activeUcQrMode = resolvedUcMode
        activeQrSession = nil
        activeQrImage = nil

        let loadingText: String = {
            if provider == .uc && resolvedUcMode == .tvToken {
                return "正在连接 UC TV 开放平台生成原画授权二维码…"
            }
            if autoOpenNativeApp {
                return "正在创建 \(provider.displayName) 授权会话并唤起客户端…"
            }
            if provider == .uc {
                return "正在连接 UC 网盘生成扫码①（网页 Cookie）二维码…"
            }
            return "正在连接 \(provider.displayName) 生成登录二维码…"
        }()

        let card = driveCards[provider]
        card?.updateQrState(
            active: true,
            loading: true,
            qrImage: nil,
            statusText: loadingText,
            canOpenApp: false
        )
        refreshCard(for: provider)

        qrPollTask = Task { [weak self] in
            guard let self = self else { return }
            do {
                let session: NetdiskQrSession
                if provider == .uc && resolvedUcMode == .tvToken {
                    let existingDual = NetdiskService.parseUcDualCredential(
                        self.store.storage.netdiskCredential(for: "uc")
                    )
                    session = try await self.store.netdiskService.startUcTvQrSession(
                        existingDeviceId: existingDual.tvDeviceId.isEmpty ? nil : existingDual.tvDeviceId
                    )
                } else {
                    session = try await self.store.netdiskService.startQrSession(driveKey: provider.rawValue)
                }
                guard !Task.isCancelled, self.activeQrProvider == provider else { return }
                let img = Self.resolveQrImage(for: session.qrUrl, size: CGSize(width: 240, height: 240))
                let isDataImageQr = session.qrUrl.trimmingCharacters(in: .whitespacesAndNewlines)
                    .lowercased()
                    .hasPrefix("data:image/")
                let isPad = self.traitCollection.userInterfaceIdiom == .pad
                let deepLinks: [String] = isDataImageQr
                    ? []
                    : NetdiskService.buildNativeAppDeepLinks(
                        driveKey: provider.rawValue,
                        qrContent: session.qrUrl,
                        isTablet: isPad
                    )
                let hint: String = {
                    if provider == .uc && resolvedUcMode == .tvToken {
                        return "请使用手机 UC 网盘 App 扫描此 TV 原画二维码，授权后自动解锁免会员满速原画"
                    }
                    return NetdiskDriveInfo.info(for: provider.rawValue)?.appHint ?? "请使用对应网盘 App 扫码确认登录"
                }()

                self.activeQrSession = session
                self.activeQrImage = img
                self.driveCards[provider]?.updateQrState(
                    active: true,
                    loading: false,
                    qrImage: img,
                    statusText: (autoOpenNativeApp && !deepLinks.isEmpty)
                        ? "正在唤起 \(provider.displayName) App，授权确认后返回 Marco Movie 即自动完成"
                        : hint,
                    canOpenApp: !deepLinks.isEmpty
                )

                if autoOpenNativeApp && !deepLinks.isEmpty {
                    self.openNativeDriveAppForActiveQr()
                }

                for _ in 0..<75 {
                    try? await Task.sleep(nanoseconds: 2_500_000_000)
                    guard !Task.isCancelled, self.activeQrProvider == provider, self.activeQrSession?.token == session.token else { return }
                    let poll: NetdiskPollResult
                    if provider == .uc && resolvedUcMode == .tvToken {
                        do {
                            poll = try await self.store.netdiskService.pollUcTvQrSession(session)
                        } catch {
                            poll = NetdiskPollResult(state: .error, message: "TV 扫码状态检查失败：\(error.localizedDescription)")
                        }
                    } else {
                        poll = await self.store.netdiskService.pollQrSession(session)
                    }
                    guard !Task.isCancelled, self.activeQrProvider == provider, self.activeQrSession?.token == session.token else { return }

                    let shouldStop = self.applyQrPollResult(poll, for: provider, session: session, canOpenApp: !deepLinks.isEmpty)
                    if shouldStop {
                        return
                    }
                }
            } catch {
                guard !Task.isCancelled, self.activeQrProvider == provider else { return }
                self.driveCards[provider]?.updateQrState(
                    active: true,
                    loading: false,
                    qrImage: nil,
                    statusText: "二维码获取失败：\(error.localizedDescription)",
                    canOpenApp: false
                )
            }
        }
    }

    /// Immediately executes an out-of-band QR status poll when Marco Movie returns to foreground,
    /// avoiding any 2.5s sleep latency after returning from a native netdisk app authorization flow.
    public func pollActiveQrSessionNow() {
        guard let provider = activeQrProvider,
              let session = activeQrSession,
              !isImmediateQrPollInFlight
        else {
            return
        }
        isImmediateQrPollInFlight = true
        let modeForPoll = activeUcQrMode
        let isDataImageQr = session.qrUrl.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .hasPrefix("data:image/")
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let canOpenApp = isDataImageQr
            ? false
            : !NetdiskService.buildNativeAppDeepLinks(
                driveKey: provider.rawValue,
                qrContent: session.qrUrl,
                isTablet: isPad
            ).isEmpty

        immediateQrPollTask?.cancel()
        immediateQrPollTask = Task { @MainActor [weak self] in
            guard let self = self else { return }
            defer { self.isImmediateQrPollInFlight = false }
            let poll: NetdiskPollResult
            if provider == .uc && modeForPoll == .tvToken {
                do {
                    poll = try await self.store.netdiskService.pollUcTvQrSession(session)
                } catch {
                    poll = NetdiskPollResult(state: .error, message: "TV 扫码状态检查失败：\(error.localizedDescription)")
                }
            } else {
                poll = await self.store.netdiskService.pollQrSession(session)
            }
            guard !Task.isCancelled,
                  self.activeQrProvider == provider,
                  self.activeQrSession?.token == session.token
            else {
                return
            }
            _ = self.applyQrPollResult(poll, for: provider, session: session, canOpenApp: canOpenApp)
        }
    }

    /// Processes a poll result for an active QR/App auth session. Returns `true` when polling should terminate.
    @discardableResult
    private func applyQrPollResult(
        _ poll: NetdiskPollResult,
        for provider: NetdiskProvider,
        session: NetdiskQrSession,
        canOpenApp: Bool
    ) -> Bool {
        guard activeQrProvider == provider, activeQrSession?.token == session.token else {
            return true
        }
        driveCards[provider]?.updateQrState(
            active: true,
            loading: false,
            qrImage: activeQrImage,
            statusText: poll.message,
            canOpenApp: canOpenApp
        )

        if poll.state == .confirmed && !poll.credential.isEmpty {
            do {
                let credentialToStore: String
                let feedbackText: String
                if provider == .uc {
                    let existingRaw = store.storage.netdiskCredential(for: "uc")
                    if activeUcQrMode == .tvToken {
                        let parsed = NetdiskService.parseUcDualCredential(poll.credential)
                        credentialToStore = NetdiskService.mergeUcDualCredential(
                            existing: existingRaw,
                            tvAccessToken: parsed.tvAccessToken.isEmpty ? nil : parsed.tvAccessToken,
                            tvRefreshToken: parsed.tvRefreshToken.isEmpty ? nil : parsed.tvRefreshToken,
                            tvDeviceId: parsed.tvDeviceId.isEmpty ? nil : parsed.tvDeviceId,
                            tvExpiresAtMs: parsed.tvExpiresAtMs > 0 ? parsed.tvExpiresAtMs : nil,
                            tvRawTokenJson: parsed.tvRawTokenJson.isEmpty ? nil : parsed.tvRawTokenJson
                        )
                        let afterDual = NetdiskService.parseUcDualCredential(credentialToStore)
                        feedbackText = afterDual.isDualReady
                            ? "UC TV 原画 Token 已保存，双凭据原画已就绪（免会员满速原画）"
                            : "UC TV 原画 Token 已保存，可继续扫码①网页 Cookie 支持分享转存"
                    } else {
                        let normalized = NetdiskSessionValidator.normalizeCredential(
                            driveKey: provider.rawValue,
                            rawCredential: poll.credential
                        )
                        credentialToStore = NetdiskService.mergeUcDualCredential(
                            existing: existingRaw,
                            pcCookie: normalized
                        )
                        let afterDual = NetdiskService.parseUcDualCredential(credentialToStore)
                        feedbackText = afterDual.isDualReady
                            ? "UC 网页 Cookie 已更新，双凭据原画已就绪（免会员满速原画）"
                            : "UC 网页 Cookie 授权成功，可继续点击「扫码② TV原画」解锁免会员满速原画"
                    }
                } else {
                    credentialToStore = NetdiskSessionValidator.normalizeCredential(
                        driveKey: provider.rawValue,
                        rawCredential: poll.credential
                    )
                    feedbackText = "\(provider.displayName)授权成功，凭证已安全存入钥匙串并同步至全部订阅源"
                }

                try store.storage.setNetdiskCredential(credentialToStore, for: provider.rawValue)
                MarcoHaptics.success()
                feedbackByProvider[provider] = (feedbackText, false)
                cancelActiveQr()
                syncAllCredentialsAfterMutation(receiptPrefix: "\(provider.displayName)授权成功")
                if autoOpenBrowserOnLogin, !didAutoOpenBrowserAfterLogin, initialDriveFilter == provider {
                    didAutoOpenBrowserAfterLogin = true
                    openDriveBrowser(for: provider)
                }
            } catch {
                feedbackByProvider[provider] = ("凭据保存失败：\(error.localizedDescription)", true)
                refreshCard(for: provider)
            }
            return true
        }
        if poll.state == .expired {
            qrPollTask?.cancel()
            qrPollTask = nil
            return true
        }
        return false
    }

    private func cancelActiveQr() {
        qrPollTask?.cancel()
        qrPollTask = nil
        immediateQrPollTask?.cancel()
        immediateQrPollTask = nil
        isImmediateQrPollInFlight = false
        if let prev = activeQrProvider {
            driveCards[prev]?.updateQrState(active: false, loading: false, qrImage: nil, statusText: "", canOpenApp: false)
        }
        activeQrProvider = nil
        activeUcQrMode = .pcCookie
        activeQrSession = nil
        activeQrImage = nil
    }

    private func openNativeDriveAppForActiveQr() {
        guard let provider = activeQrProvider, let session = activeQrSession else { return }
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let links = NetdiskService.buildNativeAppDeepLinks(
            driveKey: provider.rawValue,
            qrContent: session.qrUrl,
            isTablet: isPad
        )
        openFirstSupportedDeepLink(links)
    }

    private func openFirstSupportedDeepLink(_ links: [String]) {
        for raw in links {
            if let url = URL(string: raw), UIApplication.shared.canOpenURL(url) {
                UIApplication.shared.open(url)
                return
            }
        }
        if let first = links.first, let url = URL(string: first) {
            UIApplication.shared.open(url)
        }
    }

    private func shareActiveQrImage(from anchor: UIView) {
        guard let img = activeQrImage else { return }
        let activity = UIActivityViewController(activityItems: [img], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = anchor
            pop.sourceRect = anchor.bounds
        }
        present(activity, animated: true)
    }

    private func saveManualCredential(_ rawInput: String, for provider: NetdiskProvider) {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            feedbackByProvider[provider] = ("请输入有效的 Cookie 或 Refresh Token", true)
            refreshCard(for: provider)
            return
        }

        driveCards[provider]?.setSavingManual(true)
        Task { [weak self] in
            guard let self = self else { return }
            defer { self.driveCards[provider]?.setSavingManual(false) }

            do {
                let credentialToStore: String
                if provider == .uc {
                    let existingRaw = self.store.storage.netdiskCredential(for: "uc")
                    let incomingDual = NetdiskService.parseUcDualCredential(trimmed)
                    if incomingDual.hasTvToken {
                        credentialToStore = NetdiskService.mergeUcDualCredential(
                            existing: existingRaw,
                            pcCookie: incomingDual.hasPcCookie ? incomingDual.pcCookie : nil,
                            tvAccessToken: incomingDual.tvAccessToken.isEmpty ? nil : incomingDual.tvAccessToken,
                            tvRefreshToken: incomingDual.tvRefreshToken.isEmpty ? nil : incomingDual.tvRefreshToken,
                            tvDeviceId: incomingDual.tvDeviceId.isEmpty ? nil : incomingDual.tvDeviceId,
                            tvExpiresAtMs: incomingDual.tvExpiresAtMs > 0 ? incomingDual.tvExpiresAtMs : nil,
                            tvRawTokenJson: incomingDual.tvRawTokenJson.isEmpty ? nil : incomingDual.tvRawTokenJson
                        )
                    } else {
                        let normalized = NetdiskSessionValidator.normalizeCredential(
                            driveKey: provider.rawValue,
                            rawCredential: trimmed
                        )
                        guard NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: normalized) else {
                            throw MarcoError.invalidFormat("凭据格式不符合 \(provider.displayName) 要求，请检查后重试")
                        }
                        credentialToStore = NetdiskService.mergeUcDualCredential(
                            existing: existingRaw,
                            pcCookie: normalized
                        )
                    }
                } else {
                    var normalized = NetdiskSessionValidator.normalizeCredential(
                        driveKey: provider.rawValue,
                        rawCredential: trimmed
                    )
                    if provider == .quark {
                        normalized = try await self.store.netdiskService.validateQuarkSessionCookie(normalized)
                    } else if !NetdiskSessionValidator.isUsable(driveKey: provider.rawValue, credential: normalized) {
                        throw MarcoError.invalidFormat("凭据格式不符合 \(provider.displayName) 要求，请检查后重试")
                    }
                    credentialToStore = normalized
                }
                try self.store.storage.setNetdiskCredential(credentialToStore, for: provider.rawValue)
                MarcoHaptics.success()
                self.feedbackByProvider[provider] = ("验证通过并已加密保存，已同步至全部订阅源", false)
                self.syncAllCredentialsAfterMutation()
                if self.autoOpenBrowserOnLogin, !self.didAutoOpenBrowserAfterLogin, self.initialDriveFilter == provider {
                    self.didAutoOpenBrowserAfterLogin = true
                    self.openDriveBrowser(for: provider)
                }
            } catch {
                MarcoHaptics.error()
                self.feedbackByProvider[provider] = (error.localizedDescription, true)
                self.refreshCard(for: provider)
            }
        }
    }

    private func openDriveBrowser(for provider: NetdiskProvider) {
        let browser = NetdiskAndMediaBrowserViewController(
            mode: .personalNetdisk(
                provider: provider,
                folderId: provider.rootFolderId,
                driveId: "",
                title: provider.displayName
            )
        )
        if let nav = navigationController {
            nav.pushViewController(browser, animated: true)
        } else {
            MarcoModalPresenter.present(
                browser,
                from: self,
                options: MarcoModalOptions(detents: [.large], wrapInNavigationController: true)
            )
        }
    }

    private func confirmLogout(for provider: NetdiskProvider) {
        let alert = UIAlertController(
            title: "退出 \(provider.displayName)",
            message: "将从本机 Keychain 清除该网盘的授权凭证，确认退出？",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "退出登录", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            if self.activeQrProvider == provider {
                self.cancelActiveQr()
            }
            try? self.store.storage.removeNetdiskCredential(for: provider.rawValue)
            self.feedbackByProvider[provider] = ("已清除本地授权凭证并刷新订阅源配置", false)
            self.syncAllCredentialsAfterMutation()
        })
        present(alert, animated: true)
    }

    @discardableResult
    private func syncAllCredentialsAfterMutation(receiptPrefix: String? = nil) -> NetdiskSyncAuditReport {
        let report = store.syncAllNetdiskCredentials()
        let receipt = formatSyncReceipt(report)
        let bannerText = (receiptPrefix?.isEmpty == false) ? "\(receiptPrefix!) · \(receipt)" : receipt
        showSyncReceiptBanner(bannerText)
        return report
    }
}
