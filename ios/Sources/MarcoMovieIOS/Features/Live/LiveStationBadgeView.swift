// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Live TV Brand Station Emblem Badge & 5-Tier Stream Health Visuals

import MarcoIOSCore
import UIKit

// MARK: - 5-Tier Live Stream Health Visual Helpers

public enum LiveHealthVisual {
    /// Converts a packed `0xAARRGGBB` integer into a `UIColor`.
    public static func color(argb: UInt32) -> UIColor {
        let a = CGFloat((argb >> 24) & 0xFF) / 255.0
        let r = CGFloat((argb >> 16) & 0xFF) / 255.0
        let g = CGFloat((argb >> 8) & 0xFF) / 255.0
        let b = CGFloat(argb & 0xFF) / 255.0
        return UIColor(red: r, green: g, blue: b, alpha: a)
    }

    /// Exhaustive status dot color covering all 7 `LiveStreamHealth` states.
    public static func dotColor(for health: LiveStreamHealth) -> UIColor {
        switch health {
        case .fast:
            return UIColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1.0) // #34D399
        case .smooth, .reachable:
            return UIColor(red: 0.220, green: 0.741, blue: 0.973, alpha: 1.0) // #38BDF8
        case .slow, .checking:
            return UIColor(red: 0.984, green: 0.749, blue: 0.141, alpha: 1.0) // #FBBF24
        case .unreachable:
            return UIColor(red: 0.973, green: 0.443, blue: 0.443, alpha: 1.0) // #F87171
        case .unknown:
            return UIColor(red: 0.612, green: 0.639, blue: 0.686, alpha: 0.65)
        }
    }

    /// Soft tinted pill background for latency / health badge display.
    public static func pillBackgroundColor(for health: LiveStreamHealth) -> UIColor {
        dotColor(for: health).withAlphaComponent(0.16)
    }

    /// Concise latency / tier badge label (`38ms`, `极速`, `流畅`, `较慢`, `测速中`, `失效`, or `nil`).
    public static func badgeText(for channel: LiveChannel) -> String? {
        switch channel.health {
        case .unreachable:
            return "失效"
        case .checking:
            return "测速中"
        case .fast:
            if let ms = channel.latencyMs, ms > 0 { return "\(ms)ms" }
            return "极速"
        case .smooth, .reachable:
            if let ms = channel.latencyMs, ms > 0 { return "\(ms)ms" }
            return "流畅"
        case .slow:
            if let ms = channel.latencyMs, ms > 0 { return "\(ms)ms" }
            return "较慢"
        case .unknown:
            return nil
        }
    }

    /// Descriptive status line combining latency and tier for subtitles / accessibility.
    public static func statusDescription(for channel: LiveChannel, isSelected: Bool) -> String {
        switch channel.health {
        case .fast:
            if let ms = channel.latencyMs, ms > 0 { return "\(ms) ms · 极速" }
            return "极速在线"
        case .smooth:
            if let ms = channel.latencyMs, ms > 0 { return "\(ms) ms · 流畅" }
            return "流畅在线"
        case .reachable:
            if let ms = channel.latencyMs, ms > 0 {
                return ms <= 550 ? "\(ms) ms · 极速" : (ms <= 1600 ? "\(ms) ms · 流畅" : "\(ms) ms · 较慢")
            }
            return "在线可用"
        case .slow:
            if let ms = channel.latencyMs, ms > 0 { return "\(ms) ms · 较慢" }
            return "响应较慢"
        case .checking:
            return "测速中…"
        case .unreachable:
            return "线路失效"
        case .unknown:
            return isSelected ? "当前预览" : "实时直播"
        }
    }
}

// MARK: - Live Station Badge View (1:1 Port of flutter/lib/ui/live_station_badge.dart)

/// Shared TV station logo badge:
/// - Renders brand gradient emblems (CCTV-1..17/4K/8K, 35+ provincial satellite TVs, HK/TW/Sports/Movie/Kids/News/Doc)
///   sourced from `LiveChannelOrganizer.resolveStationEmblem(for:)`.
/// - When `channel.logo` (`tvg-logo`) is present, asynchronously loads it via `PosterImageLoader.shared`
///   and smoothly overlays it onto a frosted dark tile while preserving the crisp brand emblem fallback on error.
public final class LiveStationBadgeView: UIView {
    public var badgeCornerRadius: CGFloat {
        didSet {
            applyCorners()
        }
    }

    private let emblemContainer = UIView()
    private let gradientLayer = CAGradientLayer()
    private let glazeLayer = CAGradientLayer()
    private let textStack = UIStackView()
    private let topLineLabel = UILabel()
    private let mainTextLabel = UILabel()

    private let logoTile = UIView()
    private let logoImageView = UIImageView()

    private var imageToken: PosterImageLoadToken?
    private var currentLogoURL: String = ""
    private var currentEmblem: LiveStationEmblem?

    public init(cornerRadius: CGFloat = 11.0) {
        self.badgeCornerRadius = cornerRadius
        super.init(frame: .zero)
        setupHierarchy()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        imageToken?.cancel()
    }

    private func setupHierarchy() {
        backgroundColor = .clear
        clipsToBounds = false

        emblemContainer.translatesAutoresizingMaskIntoConstraints = false
        emblemContainer.clipsToBounds = true
        addSubview(emblemContainer)

        gradientLayer.startPoint = CGPoint(x: 0, y: 0)
        gradientLayer.endPoint = CGPoint(x: 1, y: 1)
        emblemContainer.layer.addSublayer(gradientLayer)

        glazeLayer.colors = [
            UIColor(white: 1.0, alpha: 0.16).cgColor,
            UIColor(white: 1.0, alpha: 0.0).cgColor,
        ]
        glazeLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        glazeLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        emblemContainer.layer.addSublayer(glazeLayer)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.alignment = .center
        textStack.distribution = .fill
        textStack.spacing = 1.0
        emblemContainer.addSubview(textStack)

        topLineLabel.textAlignment = .center
        topLineLabel.numberOfLines = 1
        topLineLabel.lineBreakMode = .byClipping
        topLineLabel.adjustsFontSizeToFitWidth = true
        topLineLabel.minimumScaleFactor = 0.65

        mainTextLabel.textColor = .white
        mainTextLabel.textAlignment = .center
        mainTextLabel.numberOfLines = 1
        mainTextLabel.lineBreakMode = .byClipping
        mainTextLabel.adjustsFontSizeToFitWidth = true
        mainTextLabel.minimumScaleFactor = 0.60

        textStack.addArrangedSubview(topLineLabel)
        textStack.addArrangedSubview(mainTextLabel)

        // Frosted dark tile for remote `tvg-logo` (hidden until image decodes cleanly).
        logoTile.translatesAutoresizingMaskIntoConstraints = false
        logoTile.backgroundColor = UIColor(red: 0.118, green: 0.125, blue: 0.169, alpha: 1.0) // #1E202B
        logoTile.clipsToBounds = true
        logoTile.alpha = 0
        logoTile.isHidden = true
        addSubview(logoTile)

        logoImageView.translatesAutoresizingMaskIntoConstraints = false
        logoImageView.contentMode = .scaleAspectFit
        logoImageView.clipsToBounds = true
        logoTile.addSubview(logoImageView)

        NSLayoutConstraint.activate([
            emblemContainer.topAnchor.constraint(equalTo: topAnchor),
            emblemContainer.leadingAnchor.constraint(equalTo: leadingAnchor),
            emblemContainer.trailingAnchor.constraint(equalTo: trailingAnchor),
            emblemContainer.bottomAnchor.constraint(equalTo: bottomAnchor),

            textStack.centerXAnchor.constraint(equalTo: emblemContainer.centerXAnchor),
            textStack.centerYAnchor.constraint(equalTo: emblemContainer.centerYAnchor),
            textStack.leadingAnchor.constraint(greaterThanOrEqualTo: emblemContainer.leadingAnchor, constant: 2),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: emblemContainer.trailingAnchor, constant: -2),

            logoTile.topAnchor.constraint(equalTo: topAnchor),
            logoTile.leadingAnchor.constraint(equalTo: leadingAnchor),
            logoTile.trailingAnchor.constraint(equalTo: trailingAnchor),
            logoTile.bottomAnchor.constraint(equalTo: bottomAnchor),

            logoImageView.topAnchor.constraint(equalTo: logoTile.topAnchor, constant: 4),
            logoImageView.leadingAnchor.constraint(equalTo: logoTile.leadingAnchor, constant: 4),
            logoImageView.trailingAnchor.constraint(equalTo: logoTile.trailingAnchor, constant: -4),
            logoImageView.bottomAnchor.constraint(equalTo: logoTile.bottomAnchor, constant: -4),
        ])

        applyCorners()
    }

    private func applyCorners() {
        emblemContainer.applyContinuousCorners(badgeCornerRadius)
        emblemContainer.layer.borderWidth = 0.55
        emblemContainer.layer.borderColor = UIColor(white: 1.0, alpha: 0.24).cgColor
        logoTile.applyContinuousCorners(badgeCornerRadius)
        logoTile.layer.borderWidth = 0.55
        logoTile.layer.borderColor = UIColor(white: 1.0, alpha: 0.16).cgColor
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.frame = emblemContainer.bounds
        glazeLayer.frame = CGRect(
            x: 0,
            y: 0,
            width: emblemContainer.bounds.width,
            height: emblemContainer.bounds.height * 0.38
        )
        CATransaction.commit()
        updateTypographyForBounds()
    }

    private func updateTypographyForBounds() {
        guard let emblem = currentEmblem else { return }
        let edge = min(bounds.width, bounds.height)
        let compact = edge > 0 && edge < 38

        if emblem.topLine.isEmpty {
            topLineLabel.isHidden = true
            mainTextLabel.font = UIFont.systemFont(ofSize: compact ? 11.5 : 13.0, weight: .black)
        } else {
            topLineLabel.isHidden = false
            let topFont = UIFont.systemFont(ofSize: compact ? 6.8 : 7.8, weight: .heavy)
            topLineLabel.attributedText = NSAttributedString(
                string: emblem.topLine,
                attributes: [
                    .font: topFont,
                    .foregroundColor: LiveHealthVisual.color(argb: emblem.accentColor).withAlphaComponent(0.85),
                    .kern: 0.3,
                ]
            )
            let mainSize: CGFloat = compact
                ? (emblem.mainText.count >= 3 ? 9.5 : 11.0)
                : (emblem.mainText.count >= 3 ? 11.0 : 12.8)
            mainTextLabel.font = UIFont.systemFont(ofSize: mainSize, weight: .black)
        }
    }

    /// Cancels any in-flight `tvg-logo` download and resets visual state for cell reuse.
    public func prepareForReuse() {
        imageToken?.cancel()
        imageToken = nil
        currentLogoURL = ""
        logoImageView.image = nil
        logoTile.alpha = 0
        logoTile.isHidden = true
    }

    /// Configures the badge for a `LiveChannel` (emblem + optional asynchronous `tvg-logo`).
    public func configure(channel: LiveChannel) {
        let emblem = LiveChannelOrganizer.resolveStationEmblem(for: channel)
        currentEmblem = emblem

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradientLayer.colors = [
            LiveHealthVisual.color(argb: emblem.colorStart).cgColor,
            LiveHealthVisual.color(argb: emblem.colorEnd).cgColor,
        ]
        CATransaction.commit()

        mainTextLabel.text = emblem.mainText
        updateTypographyForBounds()

        let trimmedLogo = channel.logo.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedLogo == currentLogoURL, !trimmedLogo.isEmpty, logoImageView.image != nil {
            logoTile.isHidden = false
            logoTile.alpha = 1
            return
        }

        imageToken?.cancel()
        imageToken = nil
        currentLogoURL = trimmedLogo
        logoImageView.image = nil
        logoTile.alpha = 0
        logoTile.isHidden = true

        guard !trimmedLogo.isEmpty else { return }

        imageToken = PosterImageLoader.shared.loadImage(urlString: trimmedLogo) { [weak self] img in
            guard let self = self, self.currentLogoURL == trimmedLogo, let img = img else { return }
            self.logoImageView.image = img
            self.logoTile.isHidden = false
            UIView.animate(withDuration: 0.18, delay: 0, options: [.allowUserInteraction, .curveEaseOut]) {
                self.logoTile.alpha = 1
            }
        }
    }

    /// Convenience overload configuring by station name, optional group, and optional logo URL.
    public func configure(channelName: String, group: String = "", logoUrl: String = "") {
        let synthetic = LiveChannel(name: channelName, group: group, urls: [], logo: logoUrl)
        configure(channel: synthetic)
    }
}
