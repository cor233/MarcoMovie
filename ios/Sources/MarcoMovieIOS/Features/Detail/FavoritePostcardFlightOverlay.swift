// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Collectible 4-Style Favorite Postcard Flight & Dynamic Island Capsule Overlay

import MarcoIOSCore
import UIKit

/// Collectible designer postcard variants cycled randomly on each Favorite add.
public enum FavoritePostcardStyle: Int, CaseIterable, Sendable {
    /// Scalloped wavy postage-stamp border on warm cream cotton paper.
    case wavyPostageStamp = 0
    /// Midnight-obsidian & champagne-gold cinema ticket stub with side notches.
    case cinemaTicketStub = 1
    /// Ivory linen airmail postcard with crimson/navy diagonal stripes.
    case vintageAirMail = 2
    /// Matte 35mm cinema film frame with top/bottom sprocket perforations.
    case filmFrameCard = 3
}

// MARK: - CoreGraphics Decorative Subviews

private final class PostmarkStampView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let ink = UIColor(red: 0.545, green: 0.451, blue: 0.333, alpha: 0.38)
        ctx.setStrokeColor(ink.cgColor)
        ctx.setLineWidth(1.1)

        let cx = rect.width * 0.30
        let cy = rect.height * 0.52
        ctx.strokeEllipse(in: CGRect(x: cx - 13, y: cy - 13, width: 26, height: 26))
        ctx.strokeEllipse(in: CGRect(x: cx - 9.5, y: cy - 9.5, width: 19, height: 19))

        for i in -1...1 {
            let y = cy + CGFloat(i) * 5.0
            let wave = UIBezierPath()
            wave.move(to: CGPoint(x: cx + 15, y: y))
            wave.addQuadCurve(to: CGPoint(x: cx + 34, y: y), controlPoint: CGPoint(x: cx + 24, y: y - 3))
            wave.addQuadCurve(to: CGPoint(x: max(cx + 42, rect.width - 2), y: y), controlPoint: CGPoint(x: cx + 44, y: y + 3))
            wave.lineWidth = 1.1
            ink.setStroke()
            wave.stroke()
        }
    }
}

private final class MiniBarcodeView: UIView {
    private static let bars: [CGFloat] = [1.8, 1.0, 2.6, 1.2, 1.0, 2.8, 1.4, 1.0, 2.2, 1.2, 2.6, 1.0, 1.6]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        let color = UIColor(red: 1.0, green: 0.898, blue: 0.659, alpha: 0.56)
        color.setFill()
        var x: CGFloat = 4
        for (i, w) in Self.bars.enumerated() where x + w < rect.width - 4 {
            let barRect = CGRect(x: x, y: 4, width: w, height: max(8, rect.height - 8))
            UIBezierPath(roundedRect: barRect, cornerRadius: 0.8).fill()
            x += w + (i % 2 == 0 ? 2.4 : 1.8)
        }
    }
}

private final class AirMailStripeBorderView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.980, green: 0.965, blue: 0.925, alpha: 1.0)
        isOpaque = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        UIColor(red: 0.980, green: 0.965, blue: 0.925, alpha: 1.0).setFill()
        UIRectFill(rect)

        let crimson = UIColor(red: 0.839, green: 0.231, blue: 0.282, alpha: 1.0)
        let navy = UIColor(red: 0.133, green: 0.275, blue: 0.541, alpha: 1.0)
        let stripeW: CGFloat = 11
        let gap: CGFloat = 7
        var idx = 0
        var start = -rect.height
        while start < rect.width + rect.height {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: start, y: 0))
            path.addLine(to: CGPoint(x: start + stripeW, y: 0))
            path.addLine(to: CGPoint(x: start + stripeW - rect.height, y: rect.height))
            path.addLine(to: CGPoint(x: start - rect.height, y: rect.height))
            path.close()
            (idx % 2 == 0 ? crimson : navy).setFill()
            path.fill()
            start += stripeW + gap
            idx += 1
        }
    }
}

private final class FilmSprocketFrameView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.078, green: 0.078, blue: 0.094, alpha: 1.0)
        isOpaque = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        UIColor(red: 0.078, green: 0.078, blue: 0.094, alpha: 1.0).setFill()
        UIRectFill(rect)

        let holeFill = UIColor(red: 0.169, green: 0.176, blue: 0.212, alpha: 1.0)
        let holeRim = UIColor(red: 0.965, green: 0.761, blue: 0.420, alpha: 0.24)
        let w: CGFloat = 11
        let h: CGFloat = 8
        let step: CGFloat = 22
        var x: CGFloat = 14
        while x + w < rect.width - 10 {
            let topPath = UIBezierPath(roundedRect: CGRect(x: x, y: 7, width: w, height: h), cornerRadius: 2)
            let botPath = UIBezierPath(roundedRect: CGRect(x: x, y: rect.height - 15, width: w, height: h), cornerRadius: 2)
            holeFill.setFill()
            holeRim.setStroke()
            topPath.lineWidth = 0.6
            botPath.lineWidth = 0.6
            topPath.fill()
            topPath.stroke()
            botPath.fill()
            botPath.stroke()
            x += step
        }
    }
}

private final class TicketDashLineView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        let path = UIBezierPath()
        var y: CGFloat = 12
        while y < rect.height - 12 {
            path.move(to: CGPoint(x: rect.midX, y: y))
            path.addLine(to: CGPoint(x: rect.midX, y: min(y + 4.5, rect.height - 12)))
            y += 9
        }
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        UIColor(red: 0.847, green: 0.722, blue: 0.447, alpha: 0.36).setStroke()
        path.stroke()
    }
}

// MARK: - Collectible Postcard Card View

private final class CollectiblePostcardView: UIView {
    private let style: FavoritePostcardStyle
    private let cardSurface = UIView()
    private let maskShapeLayer = CAShapeLayer()
    private let developWashView = UIView()

    init(
        frame: CGRect,
        style: FavoritePostcardStyle,
        video: CmsVideo,
        posterImage: UIImage?,
        dateStamp: String
    ) {
        self.style = style
        super.init(frame: frame)
        setup(video: video, posterImage: posterImage, dateStamp: dateStamp)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup(video: CmsVideo, posterImage: UIImage?, dateStamp: String) {
        backgroundColor = .clear
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.42
        layer.shadowRadius = 22
        layer.shadowOffset = CGSize(width: 0, height: 12)

        cardSurface.frame = bounds
        cardSurface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        cardSurface.clipsToBounds = true
        addSubview(cardSurface)

        let artwork = posterImage ?? PosterImageLoader.makeStudioPlaceholder(
            title: video.title,
            subtitle: video.year,
            seed: video.id,
            aspectRatio: 2.0 / 3.0,
            includeText: false
        )
        let titleText = video.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "我的收藏" : video.title
        let ratingText: String? = video.doubanScore.flatMap { $0 > 0 ? String(format: "★ %.1f", $0) : nil }

        switch style {
        case .wavyPostageStamp:
            buildWavyPostageStamp(artwork: artwork, title: titleText, rating: ratingText, dateStamp: dateStamp)
        case .cinemaTicketStub:
            buildCinemaTicketStub(artwork: artwork, title: titleText, rating: ratingText, dateStamp: dateStamp)
        case .vintageAirMail:
            buildVintageAirMail(artwork: artwork, title: titleText, rating: ratingText, dateStamp: dateStamp)
        case .filmFrameCard:
            buildFilmFrameCard(artwork: artwork, title: titleText, rating: ratingText, dateStamp: dateStamp)
        }

        developWashView.frame = cardSurface.bounds
        developWashView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        developWashView.backgroundColor = UIColor(red: 1.0, green: 0.973, blue: 0.910, alpha: 0.56)
        developWashView.isUserInteractionEnabled = false
        cardSurface.addSubview(developWashView)
    }

    func fadeOutDevelopWash(duration: TimeInterval) {
        UIView.animate(withDuration: duration, delay: 0, options: [.curveEaseOut]) {
            self.developWashView.alpha = 0
        }
    }

    private var lastShadowBounds: CGRect = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        applyCustomCutoutMaskIfNeeded()
        if bounds != lastShadowBounds && bounds.width > 0 && bounds.height > 0 {
            lastShadowBounds = bounds
            let radius: CGFloat
            switch style {
            case .wavyPostageStamp: radius = 6
            case .cinemaTicketStub: radius = 14
            case .vintageAirMail: radius = 13
            case .filmFrameCard: radius = 11
            }
            layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: radius).cgPath
        }
    }

    private func applyCustomCutoutMaskIfNeeded() {
        switch style {
        case .wavyPostageStamp:
            let path = UIBezierPath(roundedRect: cardSurface.bounds, cornerRadius: 6)
            let r: CGFloat = 6.2
            let step = r * 2.55
            var x = step * 0.7
            while x < cardSurface.bounds.width - step * 0.5 {
                path.append(UIBezierPath(ovalIn: CGRect(x: x - r, y: -r, width: r * 2, height: r * 2)))
                path.append(UIBezierPath(ovalIn: CGRect(x: x - r, y: cardSurface.bounds.height - r, width: r * 2, height: r * 2)))
                x += step
            }
            var y = step * 0.7
            while y < cardSurface.bounds.height - step * 0.5 {
                path.append(UIBezierPath(ovalIn: CGRect(x: -r, y: y - r, width: r * 2, height: r * 2)))
                path.append(UIBezierPath(ovalIn: CGRect(x: cardSurface.bounds.width - r, y: y - r, width: r * 2, height: r * 2)))
                y += step
            }
            maskShapeLayer.path = path.cgPath
            maskShapeLayer.fillRule = .evenOdd
            cardSurface.layer.mask = maskShapeLayer

        case .cinemaTicketStub:
            let path = UIBezierPath(roundedRect: cardSurface.bounds, cornerRadius: 14)
            let notchR: CGFloat = 10.5
            let tearX = cardSurface.bounds.width * 0.68
            path.append(UIBezierPath(ovalIn: CGRect(x: -notchR, y: cardSurface.bounds.midY - notchR, width: notchR * 2, height: notchR * 2)))
            path.append(UIBezierPath(ovalIn: CGRect(x: cardSurface.bounds.width - notchR, y: cardSurface.bounds.midY - notchR, width: notchR * 2, height: notchR * 2)))
            path.append(UIBezierPath(ovalIn: CGRect(x: tearX - 7, y: -7, width: 14, height: 14)))
            path.append(UIBezierPath(ovalIn: CGRect(x: tearX - 7, y: cardSurface.bounds.height - 7, width: 14, height: 14)))
            maskShapeLayer.path = path.cgPath
            maskShapeLayer.fillRule = .evenOdd
            cardSurface.layer.mask = maskShapeLayer

        case .vintageAirMail:
            cardSurface.layer.mask = nil
            cardSurface.applyContinuousCorners(13)

        case .filmFrameCard:
            cardSurface.layer.mask = nil
            cardSurface.applyContinuousCorners(11)
            cardSurface.layer.borderWidth = 0.9
            cardSurface.layer.borderColor = UIColor(red: 0.965, green: 0.761, blue: 0.420, alpha: 0.30).cgColor
        }
    }

    private func makeBrandSeal(bg: UIColor, border: UIColor, textColor: UIColor, label: String, angle: CGFloat) -> UIView {
        let seal = UIView()
        seal.translatesAutoresizingMaskIntoConstraints = false
        seal.backgroundColor = bg
        seal.applyContinuousCorners(6)
        seal.layer.borderWidth = 0.85
        seal.layer.borderColor = border.cgColor

        let lbl = UILabel()
        lbl.translatesAutoresizingMaskIntoConstraints = false
        lbl.text = label
        lbl.font = UIFont.systemFont(ofSize: 8.5, weight: .heavy)
        lbl.textColor = textColor
        seal.addSubview(lbl)
        NSLayoutConstraint.activate([
            lbl.topAnchor.constraint(equalTo: seal.topAnchor, constant: 3.5),
            lbl.bottomAnchor.constraint(equalTo: seal.bottomAnchor, constant: -3.5),
            lbl.leadingAnchor.constraint(equalTo: seal.leadingAnchor, constant: 7),
            lbl.trailingAnchor.constraint(equalTo: seal.trailingAnchor, constant: -7),
        ])
        if angle != 0 {
            seal.transform = CGAffineTransform(rotationAngle: angle)
        }
        return seal
    }

    // Style 1: Wavy Postage Stamp
    private func buildWavyPostageStamp(artwork: UIImage, title: String, rating: String?, dateStamp: String) {
        cardSurface.backgroundColor = UIColor(red: 0.980, green: 0.961, blue: 0.910, alpha: 1.0)

        let iv = UIImageView(image: artwork)
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.applyContinuousCorners(7)
        cardSurface.addSubview(iv)

        let seal = makeBrandSeal(
            bg: UIColor(red: 0.102, green: 0.098, blue: 0.118, alpha: 1.0),
            border: UIColor(red: 0.851, green: 0.706, blue: 0.408, alpha: 1.0),
            textColor: UIColor(red: 1.0, green: 0.918, blue: 0.722, alpha: 1.0),
            label: "MARCO",
            angle: 0.06
        )
        cardSurface.addSubview(seal)

        let postmark = PostmarkStampView()
        postmark.translatesAutoresizingMaskIntoConstraints = false
        cardSurface.addSubview(postmark)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = title
        titleLbl.font = UIFont.systemFont(ofSize: 12.5, weight: .heavy)
        titleLbl.textColor = UIColor(red: 0.122, green: 0.110, blue: 0.094, alpha: 1.0)
        titleLbl.numberOfLines = 2
        cardSurface.addSubview(titleLbl)

        let divider = UIView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.backgroundColor = UIColor(red: 0.835, green: 0.788, blue: 0.698, alpha: 1.0)
        cardSurface.addSubview(divider)

        let footLbl = UILabel()
        footLbl.translatesAutoresizingMaskIntoConstraints = false
        footLbl.text = rating.map { "♥ \($0) · \(dateStamp)" } ?? "♥ \(dateStamp)"
        footLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 9.0, weight: .semibold)
        footLbl.textColor = UIColor(red: 0.514, green: 0.471, blue: 0.408, alpha: 1.0)
        cardSurface.addSubview(footLbl)

        NSLayoutConstraint.activate([
            iv.topAnchor.constraint(equalTo: cardSurface.topAnchor, constant: 14),
            iv.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -14),
            iv.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor, constant: 15),
            iv.widthAnchor.constraint(equalTo: cardSurface.widthAnchor, multiplier: 0.56),

            seal.topAnchor.constraint(equalTo: cardSurface.topAnchor, constant: 14),
            seal.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -15),

            postmark.topAnchor.constraint(equalTo: seal.bottomAnchor, constant: 8),
            postmark.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 10),
            postmark.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -14),
            postmark.heightAnchor.constraint(equalToConstant: 36),

            footLbl.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -14),
            footLbl.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 10),
            footLbl.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -14),

            divider.bottomAnchor.constraint(equalTo: footLbl.topAnchor, constant: -5),
            divider.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 10),
            divider.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -14),
            divider.heightAnchor.constraint(equalToConstant: 0.8),

            titleLbl.bottomAnchor.constraint(equalTo: divider.topAnchor, constant: -6),
            titleLbl.leadingAnchor.constraint(equalTo: iv.trailingAnchor, constant: 10),
            titleLbl.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -14),
        ])
    }

    // Style 2: Cinema Ticket Stub
    private func buildCinemaTicketStub(artwork: UIImage, title: String, rating: String?, dateStamp: String) {
        cardSurface.backgroundColor = UIColor(red: 0.082, green: 0.090, blue: 0.122, alpha: 1.0)

        let iv = UIImageView(image: artwork)
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.clipsToBounds = true
        cardSurface.addSubview(iv)

        let scrim = UIView()
        scrim.translatesAutoresizingMaskIntoConstraints = false
        scrim.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        cardSurface.addSubview(scrim)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = title
        titleLbl.font = UIFont.systemFont(ofSize: 13.5, weight: .heavy)
        titleLbl.textColor = .white
        cardSurface.addSubview(titleLbl)

        let subLbl = UILabel()
        subLbl.translatesAutoresizingMaskIntoConstraints = false
        subLbl.text = rating.map { "SCREEN 01 · \($0) · \(dateStamp)" } ?? "SCREEN 01 · \(dateStamp)"
        subLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 8.8, weight: .bold)
        subLbl.textColor = UIColor(red: 0.847, green: 0.722, blue: 0.447, alpha: 1.0)
        cardSurface.addSubview(subLbl)

        let dashLine = TicketDashLineView()
        dashLine.translatesAutoresizingMaskIntoConstraints = false
        cardSurface.addSubview(dashLine)

        let seal = makeBrandSeal(
            bg: UIColor(red: 0.847, green: 0.722, blue: 0.447, alpha: 0.16),
            border: UIColor(red: 0.847, green: 0.722, blue: 0.447, alpha: 0.65),
            textColor: UIColor(red: 1.0, green: 0.898, blue: 0.659, alpha: 1.0),
            label: "MARCO",
            angle: 0
        )
        cardSurface.addSubview(seal)

        let admitLbl = UILabel()
        admitLbl.translatesAutoresizingMaskIntoConstraints = false
        admitLbl.text = "ADMIT ONE"
        admitLbl.font = UIFont.systemFont(ofSize: 8, weight: .bold)
        admitLbl.textColor = UIColor.white.withAlphaComponent(0.54)
        cardSurface.addSubview(admitLbl)

        let barcode = MiniBarcodeView()
        barcode.translatesAutoresizingMaskIntoConstraints = false
        cardSurface.addSubview(barcode)

        let stubGuide = UILayoutGuide()
        cardSurface.addLayoutGuide(stubGuide)

        NSLayoutConstraint.activate([
            iv.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            iv.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),
            iv.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            iv.widthAnchor.constraint(equalTo: cardSurface.widthAnchor, multiplier: 0.675),

            scrim.leadingAnchor.constraint(equalTo: iv.leadingAnchor),
            scrim.trailingAnchor.constraint(equalTo: iv.trailingAnchor),
            scrim.bottomAnchor.constraint(equalTo: iv.bottomAnchor),
            scrim.heightAnchor.constraint(equalToConstant: 52),

            subLbl.leadingAnchor.constraint(equalTo: iv.leadingAnchor, constant: 14),
            subLbl.trailingAnchor.constraint(equalTo: iv.trailingAnchor, constant: -8),
            subLbl.bottomAnchor.constraint(equalTo: iv.bottomAnchor, constant: -10),

            titleLbl.leadingAnchor.constraint(equalTo: iv.leadingAnchor, constant: 14),
            titleLbl.trailingAnchor.constraint(equalTo: iv.trailingAnchor, constant: -8),
            titleLbl.bottomAnchor.constraint(equalTo: subLbl.topAnchor, constant: -2),

            dashLine.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            dashLine.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),
            dashLine.leadingAnchor.constraint(equalTo: iv.trailingAnchor),
            dashLine.widthAnchor.constraint(equalToConstant: 3),

            stubGuide.leadingAnchor.constraint(equalTo: dashLine.trailingAnchor),
            stubGuide.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            stubGuide.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            stubGuide.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),

            seal.topAnchor.constraint(equalTo: cardSurface.topAnchor, constant: 14),
            seal.centerXAnchor.constraint(equalTo: stubGuide.centerXAnchor),

            admitLbl.topAnchor.constraint(equalTo: seal.bottomAnchor, constant: 8),
            admitLbl.centerXAnchor.constraint(equalTo: stubGuide.centerXAnchor),

            barcode.leadingAnchor.constraint(equalTo: dashLine.trailingAnchor, constant: 6),
            barcode.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -12),
            barcode.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -16),
            barcode.heightAnchor.constraint(equalToConstant: 44),
        ])
    }

    // Style 3: Vintage Air Mail Postcard
    private func buildVintageAirMail(artwork: UIImage, title: String, rating: String?, dateStamp: String) {
        let stripes = AirMailStripeBorderView()
        stripes.translatesAutoresizingMaskIntoConstraints = false
        cardSurface.addSubview(stripes)

        let innerPaper = UIView()
        innerPaper.translatesAutoresizingMaskIntoConstraints = false
        innerPaper.backgroundColor = UIColor(red: 0.988, green: 0.973, blue: 0.941, alpha: 1.0)
        innerPaper.applyContinuousCorners(8.5)
        cardSurface.addSubview(innerPaper)

        let iv = UIImageView(image: artwork)
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.applyContinuousCorners(7)
        innerPaper.addSubview(iv)

        let parAvion = makeBrandSeal(
            bg: UIColor(red: 0.122, green: 0.243, blue: 0.478, alpha: 0.88),
            border: UIColor.white.withAlphaComponent(0.45),
            textColor: .white,
            label: "PAR AVION",
            angle: 0
        )
        innerPaper.addSubview(parAvion)

        let seal = makeBrandSeal(
            bg: UIColor(red: 0.725, green: 0.169, blue: 0.220, alpha: 0.92),
            border: UIColor(red: 1.0, green: 0.847, blue: 0.690, alpha: 1.0),
            textColor: .white,
            label: "MARCO",
            angle: -0.06
        )
        innerPaper.addSubview(seal)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = "♥ \(title)"
        titleLbl.font = UIFont.systemFont(ofSize: 12, weight: .heavy)
        titleLbl.textColor = UIColor(red: 0.114, green: 0.133, blue: 0.188, alpha: 1.0)
        innerPaper.addSubview(titleLbl)

        let dateLbl = UILabel()
        dateLbl.translatesAutoresizingMaskIntoConstraints = false
        dateLbl.text = rating.map { "\($0) · \(dateStamp)" } ?? dateStamp
        dateLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
        dateLbl.textColor = UIColor(red: 0.420, green: 0.451, blue: 0.525, alpha: 1.0)
        dateLbl.setContentHuggingPriority(.required, for: .horizontal)
        dateLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        innerPaper.addSubview(dateLbl)

        NSLayoutConstraint.activate([
            stripes.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            stripes.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            stripes.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            stripes.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),

            innerPaper.topAnchor.constraint(equalTo: cardSurface.topAnchor, constant: 5.5),
            innerPaper.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor, constant: 5.5),
            innerPaper.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -5.5),
            innerPaper.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -5.5),

            iv.topAnchor.constraint(equalTo: innerPaper.topAnchor, constant: 8),
            iv.leadingAnchor.constraint(equalTo: innerPaper.leadingAnchor, constant: 8),
            iv.trailingAnchor.constraint(equalTo: innerPaper.trailingAnchor, constant: -8),
            iv.bottomAnchor.constraint(equalTo: titleLbl.topAnchor, constant: -7),

            parAvion.topAnchor.constraint(equalTo: iv.topAnchor, constant: 7),
            parAvion.leadingAnchor.constraint(equalTo: iv.leadingAnchor, constant: 7),

            seal.topAnchor.constraint(equalTo: iv.topAnchor, constant: 6),
            seal.trailingAnchor.constraint(equalTo: iv.trailingAnchor, constant: -7),

            titleLbl.leadingAnchor.constraint(equalTo: innerPaper.leadingAnchor, constant: 9),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: dateLbl.leadingAnchor, constant: -6),
            titleLbl.bottomAnchor.constraint(equalTo: innerPaper.bottomAnchor, constant: -8),

            dateLbl.trailingAnchor.constraint(equalTo: innerPaper.trailingAnchor, constant: -9),
            dateLbl.centerYAnchor.constraint(equalTo: titleLbl.centerYAnchor),
        ])
    }

    // Style 4: 35mm Cinema Film Frame Card
    private func buildFilmFrameCard(artwork: UIImage, title: String, rating: String?, dateStamp: String) {
        let sprocketBg = FilmSprocketFrameView()
        sprocketBg.translatesAutoresizingMaskIntoConstraints = false
        cardSurface.addSubview(sprocketBg)

        let iv = UIImageView(image: artwork)
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.contentMode = .scaleAspectFill
        iv.applyContinuousCorners(6)
        cardSurface.addSubview(iv)

        let bottomScrim = UIView()
        bottomScrim.translatesAutoresizingMaskIntoConstraints = false
        bottomScrim.backgroundColor = UIColor.black.withAlphaComponent(0.54)
        iv.addSubview(bottomScrim)

        let seal = makeBrandSeal(
            bg: UIColor(red: 0.067, green: 0.067, blue: 0.086, alpha: 0.85),
            border: UIColor(red: 0.965, green: 0.761, blue: 0.420, alpha: 0.75),
            textColor: UIColor(red: 0.965, green: 0.761, blue: 0.420, alpha: 1.0),
            label: "35MM · MARCO",
            angle: 0
        )
        iv.addSubview(seal)

        let titleLbl = UILabel()
        titleLbl.translatesAutoresizingMaskIntoConstraints = false
        titleLbl.text = title
        titleLbl.font = UIFont.systemFont(ofSize: 12.5, weight: .heavy)
        titleLbl.textColor = .white
        iv.addSubview(titleLbl)

        let dateLbl = UILabel()
        dateLbl.translatesAutoresizingMaskIntoConstraints = false
        dateLbl.text = rating.map { "\($0) · \(dateStamp)" } ?? dateStamp
        dateLbl.font = UIFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .bold)
        dateLbl.textColor = UIColor(red: 0.965, green: 0.761, blue: 0.420, alpha: 1.0)
        dateLbl.setContentHuggingPriority(.required, for: .horizontal)
        dateLbl.setContentCompressionResistancePriority(.required, for: .horizontal)
        iv.addSubview(dateLbl)

        NSLayoutConstraint.activate([
            sprocketBg.topAnchor.constraint(equalTo: cardSurface.topAnchor),
            sprocketBg.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor),
            sprocketBg.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor),
            sprocketBg.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor),

            iv.topAnchor.constraint(equalTo: cardSurface.topAnchor, constant: 22),
            iv.bottomAnchor.constraint(equalTo: cardSurface.bottomAnchor, constant: -22),
            iv.leadingAnchor.constraint(equalTo: cardSurface.leadingAnchor, constant: 12),
            iv.trailingAnchor.constraint(equalTo: cardSurface.trailingAnchor, constant: -12),

            bottomScrim.leadingAnchor.constraint(equalTo: iv.leadingAnchor),
            bottomScrim.trailingAnchor.constraint(equalTo: iv.trailingAnchor),
            bottomScrim.bottomAnchor.constraint(equalTo: iv.bottomAnchor),
            bottomScrim.heightAnchor.constraint(equalToConstant: 36),

            seal.topAnchor.constraint(equalTo: iv.topAnchor, constant: 7),
            seal.trailingAnchor.constraint(equalTo: iv.trailingAnchor, constant: -7),

            titleLbl.leadingAnchor.constraint(equalTo: iv.leadingAnchor, constant: 10),
            titleLbl.trailingAnchor.constraint(lessThanOrEqualTo: dateLbl.leadingAnchor, constant: -6),
            titleLbl.bottomAnchor.constraint(equalTo: iv.bottomAnchor, constant: -8),

            dateLbl.trailingAnchor.constraint(equalTo: iv.trailingAnchor, constant: -10),
            dateLbl.centerYAnchor.constraint(equalTo: titleLbl.centerYAnchor),
        ])
    }
}

// MARK: - Favorite Postcard Flight Overlay Coordinator

/// Plays the 2.4s choreographed favorite postcard animation:
/// - Cycles across 4 collectible CoreGraphics / CAShapeLayer cinema postcard styles.
/// - Pop-in scale + tilt -> curved cubic Bézier flight path into the top Dynamic Island / notch capsule -> magnetic settle toast (`"已收入收藏片单"`).
/// - Respects `UIAccessibility.isReduceMotionEnabled` with a clean fade toast fallback.
@MainActor
public final class FavoritePostcardFlightOverlay {
    private static weak var activeOverlayView: UIView?
    private static var lastStyleIndex: Int = -1

    /// Records the last expanded settle-toast capsule frame displayed for simulator UI verification.
    public static var lastDisplayedCapsuleFrameForTesting: CGRect?

    private init() {}

    /// Computes the V6 unified OLED Dynamic Island expanded settle-toast capsule frame.
    /// On Dynamic Island devices (`safeAreaTop >= 50`), locks `minY == 11.0pt` with `356×96` geometry.
    public static func resolvedExpandedCapsuleFrame(in window: UIWindow) -> CGRect {
        let rect = DynamicIslandDockingMath.favoriteExpandedCapsuleRect(
            windowWidth: Double(window.bounds.width),
            safeAreaTop: Double(window.safeAreaInsets.top),
            capsuleHeight: DynamicIslandDockingMath.expandedDynamicIslandHeight
        )
        return CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }

    /// Required public entrypoint triggered when toggling favorite on `VideoDetailViewController` or `SplitMiniPlayerViewController`.
    public static func play(
        in window: UIWindow,
        video: CmsVideo,
        posterImage: UIImage?,
        isFavorite: Bool
    ) {
        activeOverlayView?.layer.removeAllAnimations()
        activeOverlayView?.removeFromSuperview()
        activeOverlayView = nil

        if !isFavorite {
            showReducedMotionOrUnfavoriteToast(
                in: window,
                title: "已移出收藏片单",
                subtitle: video.title,
                posterImage: posterImage,
                isFavorite: false
            )
            return
        }

        if UIAccessibility.isReduceMotionEnabled {
            MarcoHaptics.success()
            showReducedMotionOrUnfavoriteToast(
                in: window,
                title: "已收入收藏片单",
                subtitle: video.title,
                posterImage: posterImage,
                isFavorite: true
            )
            return
        }

        MarcoHaptics.medium()
        playChoreographedFlight(in: window, video: video, posterImage: posterImage)
    }

    private static func pickNextStyle() -> FavoritePostcardStyle {
        let styles = FavoritePostcardStyle.allCases
        var next = Int.random(in: 0..<styles.count)
        if next == lastStyleIndex && styles.count > 1 {
            next = (next + 1 + Int.random(in: 0..<(styles.count - 1))) % styles.count
        }
        lastStyleIndex = next
        return styles[next]
    }

    private static func formatDateStamp() -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: Date())
        return String(format: "%04d.%02d.%02d", comps.year ?? 2026, comps.month ?? 1, comps.day ?? 1)
    }

    private static func resolveIslandTargetRect(in window: UIWindow) -> CGRect {
        let rect = DynamicIslandDockingMath.islandPillRect(
            windowWidth: Double(window.bounds.width),
            safeAreaTop: Double(window.safeAreaInsets.top)
        )
        return CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }

    // MARK: - Full 2.4s Choreographed Flight

    private static func playChoreographedFlight(
        in window: UIWindow,
        video: CmsVideo,
        posterImage: UIImage?
    ) {
        let host = UIView(frame: window.bounds)
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.isUserInteractionEnabled = false
        host.backgroundColor = .clear
        window.addSubview(host)
        activeOverlayView = host

        let initialSafeAreaTop = window.safeAreaInsets.top

        let dimView = UIView(frame: host.bounds)
        dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.30)
        dimView.alpha = 0
        host.addSubview(dimView)

        let flashView = UIView(frame: host.bounds)
        flashView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        flashView.backgroundColor = UIColor(red: 1.0, green: 0.976, blue: 0.902, alpha: 0.78)
        flashView.alpha = 0
        host.addSubview(flashView)

        let cardW = min(312.0, host.bounds.width * 0.84)
        let cardH = cardW / 1.52
        let startCenter = CGPoint(x: host.bounds.midX, y: host.bounds.height * 0.46)
        let islandRect = resolveIslandTargetRect(in: window)
        let endCenter = CGPoint(x: islandRect.midX, y: islandRect.midY)

        let style = pickNextStyle()
        let postcard = CollectiblePostcardView(
            frame: CGRect(x: 0, y: 0, width: cardW, height: cardH),
            style: style,
            video: video,
            posterImage: posterImage,
            dateStamp: formatDateStamp()
        )
        postcard.center = startCenter
        postcard.alpha = 0
        postcard.transform = CGAffineTransform(scaleX: 0.74, y: 0.74).rotated(by: -0.06)
        host.addSubview(postcard)

        // Phase 1 (0.00s - 0.24s): Camera shutter flash + backdrop dim
        UIView.animate(withDuration: 0.08, delay: 0, options: [.curveEaseOut]) {
            flashView.alpha = 0.82
        } completion: { _ in
            UIView.animate(withDuration: 0.20, delay: 0, options: [.curveEaseIn]) {
                flashView.alpha = 0
            }
        }

        // Phase 2 (0.08s - 0.70s): Postcard spring pop-in + subtle tilt showcase
        UIView.animate(
            withDuration: 0.34,
            delay: 0.08,
            usingSpringWithDamping: 0.72,
            initialSpringVelocity: 0.55,
            options: [.curveEaseOut]
        ) {
            dimView.alpha = 1.0
            postcard.alpha = 1.0
            postcard.transform = CGAffineTransform(rotationAngle: 0.025)
        } completion: { _ in
            postcard.fadeOutDevelopWash(duration: 0.22)
        }

        // Phase 3 (0.72s - 1.18s): Curved cubic Bézier flight path into Dynamic Island / top capsule
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
            Task { @MainActor [weak host, weak postcard, weak dimView] in
                guard let host = host, let postcard = postcard, host.superview != nil else { return }

                let flightPath = UIBezierPath()
                flightPath.move(to: startCenter)
                let cp1 = CGPoint(x: host.bounds.width * 0.74, y: startCenter.y - (startCenter.y - endCenter.y) * 0.25)
                let cp2 = CGPoint(x: host.bounds.width * 0.62, y: endCenter.y + (startCenter.y - endCenter.y) * 0.32)
                flightPath.addCurve(to: endCenter, controlPoint1: cp1, controlPoint2: cp2)

                let posAnim = CAKeyframeAnimation(keyPath: "position")
                posAnim.path = flightPath.cgPath
                posAnim.duration = 0.44
                posAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                posAnim.fillMode = .forwards
                posAnim.isRemovedOnCompletion = false

                var endTransform = CATransform3DIdentity
                endTransform.m34 = -1.0 / 680.0
                endTransform = CATransform3DRotate(endTransform, 0.34, 1, 0, 0)
                endTransform = CATransform3DRotate(endTransform, 0.22, 0, 0, 1)
                endTransform = CATransform3DScale(endTransform, 0.16, 0.16, 1.0)

                let transformAnim = CABasicAnimation(keyPath: "transform")
                transformAnim.toValue = NSValue(caTransform3D: endTransform)
                transformAnim.duration = 0.44
                transformAnim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                transformAnim.fillMode = .forwards
                transformAnim.isRemovedOnCompletion = false

                let opacityAnim = CABasicAnimation(keyPath: "opacity")
                opacityAnim.fromValue = 1.0
                opacityAnim.toValue = 0.0
                opacityAnim.beginTime = CACurrentMediaTime() + 0.30
                opacityAnim.duration = 0.14
                opacityAnim.fillMode = .forwards
                opacityAnim.isRemovedOnCompletion = false

                postcard.layer.add(posAnim, forKey: "marcoPostcardFlightPos")
                postcard.layer.add(transformAnim, forKey: "marcoPostcardFlightTransform")
                postcard.layer.add(opacityAnim, forKey: "marcoPostcardFlightOpacity")

                UIView.animate(withDuration: 0.35) {
                    dimView?.alpha = 0
                }
            }
        }

        // Phase 4 (1.10s - 2.40s): V6 Unified OLED Dynamic Island Expansion (`已收入收藏片单`)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.10) {
            Task { @MainActor [weak host, weak window] in
                guard let host = host, host.superview != nil else { return }
                MarcoHaptics.success()

                let liveSafeTop = Double(window?.safeAreaInsets.top ?? initialSafeAreaTop)
                let hasIsland = DynamicIslandDockingMath.hasDynamicIsland(safeAreaTop: liveSafeTop)
                let liveIslandRaw = DynamicIslandDockingMath.islandPillRect(
                    windowWidth: Double(host.bounds.width),
                    safeAreaTop: liveSafeTop
                )
                let liveIslandRect = CGRect(
                    x: liveIslandRaw.x,
                    y: liveIslandRaw.y,
                    width: liveIslandRaw.width,
                    height: liveIslandRaw.height
                )
                let targetRaw = DynamicIslandDockingMath.favoriteExpandedCapsuleRect(
                    windowWidth: Double(host.bounds.width),
                    safeAreaTop: liveSafeTop,
                    capsuleHeight: DynamicIslandDockingMath.expandedDynamicIslandHeight
                )
                let targetFrame = CGRect(
                    x: targetRaw.x,
                    y: targetRaw.y,
                    width: targetRaw.width,
                    height: targetRaw.height
                )
                let localContentRaw = DynamicIslandDockingMath.favoriteExpandedContentLocalRect(
                    capsuleWidth: Double(targetFrame.width),
                    capsuleHeight: Double(targetFrame.height),
                    safeAreaTop: liveSafeTop
                )
                let localContentFrame = CGRect(
                    x: localContentRaw.x,
                    y: localContentRaw.y,
                    width: localContentRaw.width,
                    height: localContentRaw.height
                )
                lastDisplayedCapsuleFrameForTesting = targetFrame

                let pill = makeIslandSettleCapsule(
                    title: "已收入收藏片单",
                    subtitle: video.title,
                    posterImage: posterImage,
                    isFavorite: true,
                    hasDynamicIsland: hasIsland,
                    contentLocalFrame: localContentFrame
                )

                let collapsedRadius = CGFloat(DynamicIslandDockingMath.dynamicIslandPillCornerRadius)
                let expandedRadius: CGFloat = hasIsland ? 36.0 : 26.0

                // Start strictly at hardware pill `(midX - 63, 11, 126, 37, r = 18.5)` with top edge locked at y = 11.0pt.
                pill.frame = liveIslandRect
                pill.layer.cornerRadius = hasIsland ? collapsedRadius : liveIslandRect.height * 0.5
                pill.alpha = hasIsland ? 1.0 : 0.2
                pill.setContentVisible(false)
                host.addSubview(pill)

                // Expand smoothly downward & outward with top edge locked at y = 11.0pt -> 356x96 (r = 36.0).
                UIView.animate(
                    withDuration: 0.38,
                    delay: 0,
                    usingSpringWithDamping: 0.76,
                    initialSpringVelocity: 0.58,
                    options: [.curveEaseOut]
                ) {
                    pill.frame = targetFrame
                    pill.layer.cornerRadius = expandedRadius
                    pill.alpha = 1.0
                    pill.setContentVisible(true)
                }

                // Phase 5 (2.10s - 2.46s): Smoothly contract upward & inward back to `(midX - 63, 11, 126, 37, r = 18.5)`.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.00) {
                    Task { @MainActor [weak host, weak pill] in
                        guard let host = host, let pill = pill, host.superview != nil else { return }
                        UIView.animate(withDuration: 0.14, delay: 0, options: [.curveEaseIn]) {
                            pill.setContentVisible(false)
                        }
                        UIView.animate(
                            withDuration: 0.34,
                            delay: 0.04,
                            usingSpringWithDamping: 0.86,
                            initialSpringVelocity: 0.25,
                            options: [.curveEaseIn],
                            animations: {
                                pill.frame = liveIslandRect
                                pill.layer.cornerRadius = hasIsland ? collapsedRadius : liveIslandRect.height * 0.5
                                pill.alpha = hasIsland ? 0.98 : 0.0
                            },
                            completion: { _ in
                                UIView.animate(withDuration: 0.10, animations: {
                                    pill.alpha = 0.0
                                }, completion: { _ in
                                    if activeOverlayView === host {
                                        activeOverlayView = nil
                                    }
                                    host.removeFromSuperview()
                                })
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Reduce Motion & Unfavorite Clean Fade Fallback

    private static func showReducedMotionOrUnfavoriteToast(
        in window: UIWindow,
        title: String,
        subtitle: String,
        posterImage: UIImage?,
        isFavorite: Bool
    ) {
        let host = UIView(frame: window.bounds)
        host.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.isUserInteractionEnabled = false
        host.backgroundColor = .clear
        window.addSubview(host)
        activeOverlayView = host

        let liveSafeTop = Double(window.safeAreaInsets.top)
        let hasIsland = DynamicIslandDockingMath.hasDynamicIsland(safeAreaTop: liveSafeTop)
        let targetRaw = DynamicIslandDockingMath.favoriteExpandedCapsuleRect(
            windowWidth: Double(host.bounds.width),
            safeAreaTop: liveSafeTop,
            capsuleHeight: DynamicIslandDockingMath.expandedDynamicIslandHeight
        )
        let targetFrame = CGRect(
            x: targetRaw.x,
            y: targetRaw.y,
            width: targetRaw.width,
            height: targetRaw.height
        )
        let localContentRaw = DynamicIslandDockingMath.favoriteExpandedContentLocalRect(
            capsuleWidth: Double(targetFrame.width),
            capsuleHeight: Double(targetFrame.height),
            safeAreaTop: liveSafeTop
        )
        let localContentFrame = CGRect(
            x: localContentRaw.x,
            y: localContentRaw.y,
            width: localContentRaw.width,
            height: localContentRaw.height
        )
        lastDisplayedCapsuleFrameForTesting = targetFrame

        let pill = makeIslandSettleCapsule(
            title: title,
            subtitle: subtitle,
            posterImage: posterImage,
            isFavorite: isFavorite,
            hasDynamicIsland: hasIsland,
            contentLocalFrame: localContentFrame
        )
        pill.frame = targetFrame
        pill.layer.cornerRadius = hasIsland ? 36.0 : 25.0
        pill.setContentVisible(true)
        pill.alpha = 0
        host.addSubview(pill)

        UIView.animate(withDuration: 0.22) {
            pill.alpha = 1.0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.55) {
            Task { @MainActor [weak host, weak pill] in
                guard let host = host, let pill = pill, host.superview != nil else { return }
                UIView.animate(withDuration: 0.24, animations: {
                    pill.alpha = 0
                }, completion: { _ in
                    if activeOverlayView === host {
                        activeOverlayView = nil
                    }
                    host.removeFromSuperview()
                })
            }
        }
    }

    private final class IslandSettleCapsuleView: UIView {
        let contentChamberView = UIView()
        private var expandedContentFrame: CGRect = .zero
        private var lastShadowBounds: CGRect = .zero
        private var lastShadowRadius: CGFloat = -1

        func configureContentChamberFrame(_ rect: CGRect) {
            expandedContentFrame = rect
            contentChamberView.bounds = CGRect(origin: .zero, size: rect.size)
            contentChamberView.center = CGPoint(x: rect.midX, y: rect.midY)
        }

        func setContentVisible(_ visible: Bool) {
            contentChamberView.alpha = visible ? 1.0 : 0.0
            contentChamberView.transform = visible
                ? .identity
                : CGAffineTransform(scaleX: 0.88, y: 0.88)
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if expandedContentFrame.width > 0 && expandedContentFrame.height > 0 {
                let savedTransform = contentChamberView.transform
                contentChamberView.transform = .identity
                contentChamberView.bounds = CGRect(origin: .zero, size: expandedContentFrame.size)
                contentChamberView.center = CGPoint(
                    x: bounds.width * 0.5,
                    y: expandedContentFrame.midY
                )
                contentChamberView.transform = savedTransform
            }
            let r = layer.cornerRadius
            if layer.shadowOpacity > 0 && bounds.width > 0 && bounds.height > 0
                && (bounds != lastShadowBounds || abs(r - lastShadowRadius) > 0.1)
            {
                lastShadowBounds = bounds
                lastShadowRadius = r
                layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: r).cgPath
            }
        }
    }

    private static func makeIslandSettleCapsule(
        title: String,
        subtitle: String,
        posterImage: UIImage?,
        isFavorite: Bool,
        hasDynamicIsland: Bool,
        contentLocalFrame: CGRect
    ) -> IslandSettleCapsuleView {
        let pill = IslandSettleCapsuleView()
        // Pure #000000 OLED black on Dynamic Island devices so top chamber 0..38pt merges invisibly with hardware cutout.
        pill.backgroundColor = hasDynamicIsland
            ? .black
            : UIColor(red: 0.055, green: 0.059, blue: 0.075, alpha: 0.96)
        pill.layer.cornerCurve = .continuous
        pill.layer.borderWidth = hasDynamicIsland ? 0.5 : 0.75
        pill.layer.borderColor = hasDynamicIsland
            ? UIColor.white.withAlphaComponent(0.10).cgColor
            : UIColor.white.withAlphaComponent(0.16).cgColor
        pill.layer.shadowColor = UIColor.black.cgColor
        pill.layer.shadowOpacity = hasDynamicIsland ? 0.34 : 0.40
        pill.layer.shadowRadius = 18
        pill.layer.shadowOffset = CGSize(width: 0, height: 8)
        pill.clipsToBounds = true

        // Content chamber occupies strictly `42..88pt` on Dynamic Island devices (0% occlusion with 0..38pt cutout).
        let chamber = pill.contentChamberView
        chamber.backgroundColor = .clear
        pill.addSubview(chamber)
        pill.configureContentChamberFrame(contentLocalFrame)

        let thumbFrame = UIView()
        thumbFrame.translatesAutoresizingMaskIntoConstraints = false
        thumbFrame.backgroundColor = UIColor(red: 0.980, green: 0.965, blue: 0.933, alpha: 1.0)
        thumbFrame.applyContinuousCorners(7)

        let thumbIv = UIImageView(image: posterImage ?? MarcoSymbols.image("film.fill", pointSize: 14, weight: .medium, hierarchicalColor: .white))
        thumbIv.translatesAutoresizingMaskIntoConstraints = false
        thumbIv.contentMode = posterImage != nil ? .scaleAspectFill : .scaleAspectFit
        thumbIv.applyContinuousCorners(5.5)
        thumbFrame.addSubview(thumbIv)

        let topLabel = UILabel()
        topLabel.translatesAutoresizingMaskIntoConstraints = false
        topLabel.text = title
        topLabel.font = UIFont.systemFont(ofSize: 13.5, weight: .bold)
        topLabel.textColor = .white
        topLabel.numberOfLines = 1
        topLabel.lineBreakMode = .byTruncatingTail

        let subLabel = UILabel()
        subLabel.translatesAutoresizingMaskIntoConstraints = false
        subLabel.text = subtitle
        subLabel.font = UIFont.systemFont(ofSize: 11.5, weight: .medium)
        subLabel.textColor = UIColor.white.withAlphaComponent(0.68)
        subLabel.numberOfLines = 1
        subLabel.lineBreakMode = .byTruncatingTail

        let badgeCircle = UIView()
        badgeCircle.translatesAutoresizingMaskIntoConstraints = false
        let goldTint = UIColor(red: 0.976, green: 0.769, blue: 0.278, alpha: 1.0)
        let badgeTint = isFavorite ? goldTint : UIColor.white.withAlphaComponent(0.65)
        badgeCircle.backgroundColor = badgeTint.withAlphaComponent(0.20)
        badgeCircle.layer.cornerRadius = 15

        let starIv = UIImageView(image: MarcoSymbols.image(
            isFavorite ? "star.fill" : "heart.slash",
            pointSize: 13.5,
            weight: .bold,
            hierarchicalColor: badgeTint
        ))
        starIv.translatesAutoresizingMaskIntoConstraints = false
        starIv.contentMode = .scaleAspectFit
        badgeCircle.addSubview(starIv)

        if isFavorite {
            let checkDot = UIView()
            checkDot.translatesAutoresizingMaskIntoConstraints = false
            checkDot.backgroundColor = goldTint
            checkDot.layer.cornerRadius = 6.0
            checkDot.layer.borderWidth = 1.0
            checkDot.layer.borderColor = UIColor.black.cgColor
            badgeCircle.addSubview(checkDot)

            let checkIv = UIImageView(image: MarcoSymbols.image(
                "checkmark",
                pointSize: 7.0,
                weight: .heavy,
                hierarchicalColor: .black
            ))
            checkIv.translatesAutoresizingMaskIntoConstraints = false
            checkIv.contentMode = .scaleAspectFit
            checkDot.addSubview(checkIv)

            NSLayoutConstraint.activate([
                checkDot.trailingAnchor.constraint(equalTo: badgeCircle.trailingAnchor, constant: 1),
                checkDot.bottomAnchor.constraint(equalTo: badgeCircle.bottomAnchor, constant: 1),
                checkDot.widthAnchor.constraint(equalToConstant: 12),
                checkDot.heightAnchor.constraint(equalToConstant: 12),

                checkIv.centerXAnchor.constraint(equalTo: checkDot.centerXAnchor),
                checkIv.centerYAnchor.constraint(equalTo: checkDot.centerYAnchor),
            ])
        }

        let textStack = UIStackView(arrangedSubviews: [topLabel, subLabel])
        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 2.0

        chamber.addSubview(thumbFrame)
        chamber.addSubview(textStack)
        chamber.addSubview(badgeCircle)

        NSLayoutConstraint.activate([
            thumbFrame.leadingAnchor.constraint(equalTo: chamber.leadingAnchor),
            thumbFrame.centerYAnchor.constraint(equalTo: chamber.centerYAnchor),
            thumbFrame.widthAnchor.constraint(equalToConstant: 32),
            thumbFrame.heightAnchor.constraint(equalToConstant: 38),

            thumbIv.topAnchor.constraint(equalTo: thumbFrame.topAnchor, constant: 1.5),
            thumbIv.leadingAnchor.constraint(equalTo: thumbFrame.leadingAnchor, constant: 1.5),
            thumbIv.trailingAnchor.constraint(equalTo: thumbFrame.trailingAnchor, constant: -1.5),
            thumbIv.bottomAnchor.constraint(equalTo: thumbFrame.bottomAnchor, constant: -1.5),

            badgeCircle.trailingAnchor.constraint(equalTo: chamber.trailingAnchor),
            badgeCircle.centerYAnchor.constraint(equalTo: chamber.centerYAnchor),
            badgeCircle.widthAnchor.constraint(equalToConstant: 30),
            badgeCircle.heightAnchor.constraint(equalToConstant: 30),

            starIv.centerXAnchor.constraint(equalTo: badgeCircle.centerXAnchor),
            starIv.centerYAnchor.constraint(equalTo: badgeCircle.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: thumbFrame.trailingAnchor, constant: 10),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: badgeCircle.leadingAnchor, constant: -10),
            textStack.centerYAnchor.constraint(equalTo: chamber.centerYAnchor),
        ])

        return pill
    }
}
