// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Horizontal Circular Cast & Crew Portrait Strip (Top-Weighted Face Crop & Privacy Fuse)

import MarcoIOSCore
import UIKit

// MARK: - Single Cast Portrait Cell

private final class CastAvatarItemCell: UICollectionViewCell {
    static let reuseIdentifier = "CastAvatarItemCell"

    private let avatarShadowView = UIView()
    private let avatarRingView = UIView()
    private let monogramGradientLayer = CAGradientLayer()
    private let monogramLabel = UILabel()
    private let portraitImageView = UIImageView()
    private let nameLabel = UILabel()
    private let roleLabel = UILabel()

    private var portraitTask: Task<Void, Never>?
    private var currentAvatarUrl: String = ""

    private static let monogramGradients: [(UIColor, UIColor)] = [
        (UIColor(red: 0.290, green: 0.424, blue: 0.969, alpha: 1.0), UIColor(red: 0.184, green: 0.271, blue: 0.773, alpha: 1.0)),
        (UIColor(red: 0.878, green: 0.365, blue: 0.435, alpha: 1.0), UIColor(red: 0.663, green: 0.212, blue: 0.298, alpha: 1.0)),
        (UIColor(red: 0.169, green: 0.659, blue: 0.612, alpha: 1.0), UIColor(red: 0.098, green: 0.431, blue: 0.424, alpha: 1.0)),
        (UIColor(red: 0.851, green: 0.510, blue: 0.169, alpha: 1.0), UIColor(red: 0.624, green: 0.318, blue: 0.078, alpha: 1.0)),
        (UIColor(red: 0.518, green: 0.369, blue: 0.969, alpha: 1.0), UIColor(red: 0.325, green: 0.200, blue: 0.710, alpha: 1.0)),
        (UIColor(red: 0.227, green: 0.608, blue: 0.863, alpha: 1.0), UIColor(red: 0.118, green: 0.376, blue: 0.569, alpha: 1.0)),
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        portraitTask?.cancel()
    }

    private func setup() {
        contentView.backgroundColor = .clear

        avatarShadowView.translatesAutoresizingMaskIntoConstraints = false
        avatarShadowView.backgroundColor = .clear
        avatarShadowView.layer.shadowColor = UIColor.black.cgColor
        avatarShadowView.layer.shadowOffset = CGSize(width: 0, height: 4)
        avatarShadowView.layer.shadowRadius = 9
        contentView.addSubview(avatarShadowView)

        avatarRingView.translatesAutoresizingMaskIntoConstraints = false
        avatarRingView.layer.cornerRadius = 30
        avatarRingView.clipsToBounds = true
        avatarShadowView.addSubview(avatarRingView)

        monogramGradientLayer.startPoint = CGPoint(x: 0.0, y: 0.0)
        monogramGradientLayer.endPoint = CGPoint(x: 1.0, y: 1.0)
        avatarRingView.layer.addSublayer(monogramGradientLayer)

        monogramLabel.translatesAutoresizingMaskIntoConstraints = false
        monogramLabel.font = UIFont.systemFont(ofSize: 22, weight: .bold)
        monogramLabel.textColor = .white
        monogramLabel.textAlignment = .center
        avatarRingView.addSubview(monogramLabel)

        portraitImageView.translatesAutoresizingMaskIntoConstraints = false
        portraitImageView.contentMode = .scaleAspectFill
        portraitImageView.clipsToBounds = true
        portraitImageView.isHidden = true
        avatarRingView.addSubview(portraitImageView)

        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
        nameLabel.textColor = MarcoColors.primaryText
        nameLabel.textAlignment = .center
        nameLabel.numberOfLines = 1
        nameLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(nameLabel)

        roleLabel.translatesAutoresizingMaskIntoConstraints = false
        roleLabel.font = UIFont.systemFont(ofSize: 10.5, weight: .regular)
        roleLabel.textColor = MarcoColors.tertiaryText
        roleLabel.textAlignment = .center
        roleLabel.numberOfLines = 1
        roleLabel.lineBreakMode = .byTruncatingTail
        contentView.addSubview(roleLabel)

        NSLayoutConstraint.activate([
            avatarShadowView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            avatarShadowView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            avatarShadowView.widthAnchor.constraint(equalToConstant: 60),
            avatarShadowView.heightAnchor.constraint(equalToConstant: 60),

            avatarRingView.topAnchor.constraint(equalTo: avatarShadowView.topAnchor),
            avatarRingView.leadingAnchor.constraint(equalTo: avatarShadowView.leadingAnchor),
            avatarRingView.trailingAnchor.constraint(equalTo: avatarShadowView.trailingAnchor),
            avatarRingView.bottomAnchor.constraint(equalTo: avatarShadowView.bottomAnchor),

            monogramLabel.centerXAnchor.constraint(equalTo: avatarRingView.centerXAnchor),
            monogramLabel.centerYAnchor.constraint(equalTo: avatarRingView.centerYAnchor),

            portraitImageView.topAnchor.constraint(equalTo: avatarRingView.topAnchor),
            portraitImageView.leadingAnchor.constraint(equalTo: avatarRingView.leadingAnchor),
            portraitImageView.trailingAnchor.constraint(equalTo: avatarRingView.trailingAnchor),
            portraitImageView.bottomAnchor.constraint(equalTo: avatarRingView.bottomAnchor),

            nameLabel.topAnchor.constraint(equalTo: avatarShadowView.bottomAnchor, constant: 6),
            nameLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            nameLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),

            roleLabel.topAnchor.constraint(equalTo: nameLabel.bottomAnchor, constant: 1.5),
            roleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            roleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])

        updateSurfaceStyle()
    }

    private var lastShadowBounds: CGRect = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        monogramGradientLayer.frame = avatarRingView.bounds
        let sBounds = avatarShadowView.bounds
        if sBounds != lastShadowBounds && sBounds.width > 0 && sBounds.height > 0 {
            lastShadowBounds = sBounds
            avatarShadowView.layer.shadowPath = UIBezierPath(ovalIn: sBounds).cgPath
        }
        CATransaction.commit()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        if previousTraitCollection?.userInterfaceStyle != traitCollection.userInterfaceStyle {
            updateSurfaceStyle()
        }
    }

    private func updateSurfaceStyle() {
        let isDark = traitCollection.userInterfaceStyle == .dark
        avatarShadowView.layer.shadowOpacity = isDark ? 0.30 : 0.10
        avatarRingView.layer.borderWidth = 1.0
        avatarRingView.layer.borderColor = (isDark
            ? UIColor.white.withAlphaComponent(0.16)
            : UIColor.black.withAlphaComponent(0.08)).cgColor
    }

    override var isHighlighted: Bool {
        didSet {
            guard !UIAccessibility.isReduceMotionEnabled else {
                alpha = isHighlighted ? 0.72 : 1.0
                return
            }
            UIView.animate(
                withDuration: isHighlighted ? 0.12 : 0.24,
                delay: 0,
                usingSpringWithDamping: 0.76,
                initialSpringVelocity: 0.3,
                options: [.allowUserInteraction, .beginFromCurrentState],
                animations: {
                    self.avatarShadowView.transform = self.isHighlighted
                        ? CGAffineTransform(scaleX: 0.92, y: 0.92)
                        : .identity
                }
            )
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        portraitTask?.cancel()
        portraitTask = nil
        currentAvatarUrl = ""
        portraitImageView.image = nil
        portraitImageView.isHidden = true
    }

    func configure(member: CastMember, allowPortraitNetwork: Bool) {
        portraitTask?.cancel()
        portraitTask = nil

        nameLabel.text = member.name
        roleLabel.text = member.role.isEmpty ? "主演" : member.role
        isAccessibilityElement = true
        accessibilityLabel = "\(member.name)，\(roleLabel.text ?? "")"
        accessibilityTraits = .button

        let initial = member.name.first.map { String($0).uppercased() } ?? "?"
        monogramLabel.text = initial

        let paletteIdx = Self.stablePaletteIndex(for: member.name)
        let pair = Self.monogramGradients[paletteIdx]
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        monogramGradientLayer.colors = [pair.0.cgColor, pair.1.cgColor]
        CATransaction.commit()

        portraitImageView.image = nil
        portraitImageView.isHidden = true
        currentAvatarUrl = member.avatarUrl

        guard allowPortraitNetwork, !member.avatarUrl.isEmpty else { return }
        let targetUrl = member.avatarUrl
        portraitTask = Task { [weak self] in
            guard let data = await CastAvatarService.shared.fetchPortraitBytes(url: targetUrl),
                  !Task.isCancelled,
                  let decoded = UIImage(data: data)
            else { return }
            let cropped = Self.makeTopWeightedSquarePortrait(from: decoded)
            await MainActor.run { [weak self] in
                guard let self = self, self.currentAvatarUrl == targetUrl else { return }
                self.portraitImageView.image = cropped
                if self.portraitImageView.isHidden {
                    self.portraitImageView.alpha = 0
                    self.portraitImageView.isHidden = false
                    if UIAccessibility.isReduceMotionEnabled {
                        self.portraitImageView.alpha = 1
                    } else {
                        UIView.animate(withDuration: 0.22) {
                            self.portraitImageView.alpha = 1
                        }
                    }
                }
            }
        }
    }

    /// Crops a portrait image to a crisp 60x60pt Retina square anchored near the top edge
    /// so actor heads and foreheads are never clipped.
    private static func makeTopWeightedSquarePortrait(from image: UIImage) -> UIImage {
        let targetSide: CGFloat = 60
        let format = UIGraphicsImageRendererFormat()
        format.scale = min(UIScreen.main.scale, 3.0)
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: targetSide, height: targetSide), format: format)
        return renderer.image { _ in
            let srcW = max(image.size.width, 1)
            let srcH = max(image.size.height, 1)
            let scale = max(targetSide / srcW, targetSide / srcH)
            let drawW = srcW * scale
            let drawH = srcH * scale
            let drawX = (targetSide - drawW) * 0.5
            // Weight portrait vertical framing strongly toward top (10% headroom bias) to preserve faces.
            let extraH = max(0, drawH - targetSide)
            let drawY = -(extraH * 0.10)
            image.draw(in: CGRect(x: drawX, y: drawY, width: drawW, height: drawH))
        }
    }

    private static func stablePaletteIndex(for name: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in name.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 16_777_619
        }
        return Int(hash % UInt32(monogramGradients.count))
    }
}

// MARK: - Cast Avatar Section View

/// Horizontal circular actor/director avatar strip for the Video Detail screen.
/// Automatically respects the Privacy Space hard fuse (`isPrivacySpaceUnlocked == true` performs
/// zero external network requests and displays local parsed cast monograms only).
public final class CastAvatarSectionView: UIView, UICollectionViewDataSource, UICollectionViewDelegate {
    private let headerStack = UIStackView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let loadingIndicator = UIActivityIndicatorView(style: .medium)
    private var collectionView: UICollectionView!

    private var members: [CastMember] = []
    private var onSelectActor: ((String) -> Void)?
    private var allowPortraitNetwork: Bool = true
    private var loadTask: Task<Void, Never>?
    private var loadGeneration: UInt64 = 0
    private var lastSignature: String = ""
    private var heightConstraint: NSLayoutConstraint?

    /// Optional extra privacy override (e.g. when viewing a private site while public).
    public var isSitePrivate: Bool = false

    public override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        loadTask?.cancel()
    }

    private func setup() {
        backgroundColor = .clear
        clipsToBounds = false

        headerStack.translatesAutoresizingMaskIntoConstraints = false
        headerStack.axis = .horizontal
        headerStack.alignment = .center
        headerStack.spacing = 6
        addSubview(headerStack)

        titleLabel.text = "演职员"
        titleLabel.font = MarcoTypography.sectionHeader
        titleLabel.textColor = MarcoColors.primaryText

        countLabel.font = MarcoTypography.monospacedDigits(size: 12.5, weight: .semibold, textStyle: .caption1)
        countLabel.textColor = MarcoColors.tertiaryText

        loadingIndicator.hidesWhenStopped = true
        loadingIndicator.transform = CGAffineTransform(scaleX: 0.72, y: 0.72)

        let spacer = UIView()
        headerStack.addArrangedSubview(titleLabel)
        headerStack.addArrangedSubview(countLabel)
        headerStack.addArrangedSubview(loadingIndicator)
        headerStack.addArrangedSubview(spacer)

        let flow = UICollectionViewFlowLayout()
        flow.scrollDirection = .horizontal
        flow.itemSize = CGSize(width: 70, height: 102)
        flow.minimumLineSpacing = 12
        flow.sectionInset = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: flow)
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = .clear
        collectionView.showsHorizontalScrollIndicator = false
        collectionView.alwaysBounceHorizontal = true
        collectionView.dataSource = self
        collectionView.delegate = self
        collectionView.register(CastAvatarItemCell.self, forCellWithReuseIdentifier: CastAvatarItemCell.reuseIdentifier)
        addSubview(collectionView)

        let hConstraint = heightAnchor.constraint(equalToConstant: 0)
        hConstraint.priority = .defaultHigh
        heightConstraint = hConstraint

        NSLayoutConstraint.activate([
            hConstraint,
            headerStack.topAnchor.constraint(equalTo: topAnchor),
            headerStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            headerStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),

            collectionView.topAnchor.constraint(equalTo: headerStack.bottomAnchor, constant: 10),
            collectionView.leadingAnchor.constraint(equalTo: leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: trailingAnchor),
            collectionView.heightAnchor.constraint(equalToConstant: 104),
            collectionView.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
        ])

        isHidden = true
    }

    public func updateHorizontalInset(_ inset: CGFloat) {
        if let flow = collectionView.collectionViewLayout as? UICollectionViewFlowLayout {
            if abs(flow.sectionInset.left - inset) > 0.5 || abs(flow.sectionInset.right - inset) > 0.5 {
                flow.sectionInset = UIEdgeInsets(top: 0, left: inset, bottom: 0, right: inset)
            }
        }
    }

    // MARK: - Required Public Configure API

    public func configure(
        video: CmsVideo,
        isPrivacySpaceUnlocked: Bool,
        onSelectActor: @escaping (String) -> Void
    ) {
        self.onSelectActor = onSelectActor
        let effectivePrivate = isPrivacySpaceUnlocked || isSitePrivate
        self.allowPortraitNetwork = !effectivePrivate

        let signature = "\(video.id)|\(video.title)|\(video.year)|\(video.director)|\(video.actor)|\(effectivePrivate)"
        if signature == lastSignature && !members.isEmpty {
            return
        }
        lastSignature = signature

        loadTask?.cancel()
        loadGeneration &+= 1
        let expectedGen = loadGeneration

        // Build immediate local placeholders (director first, then actors) so there is zero empty flash.
        let initialLocal = buildLocalCastFallback(director: video.director, actors: video.actor)
        members = initialLocal
        updateVisibilityAndCounts(isLoading: !effectivePrivate && !video.title.isEmpty)
        collectionView.reloadData()

        guard !effectivePrivate else {
            loadingIndicator.stopAnimating()
            return
        }

        let cleanTitle = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !initialLocal.isEmpty else {
            loadingIndicator.stopAnimating()
            return
        }

        loadingIndicator.startAnimating()
        let rawActors = video.actor
        let rawDirector = video.director
        let year = video.year

        loadTask = Task { [weak self] in
            let resolved = await CastAvatarService.shared.fetchCast(
                title: cleanTitle,
                year: year,
                rawActors: rawActors,
                doubanId: nil,
                isPrivate: false
            )
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self, self.loadGeneration == expectedGen else { return }
                self.loadingIndicator.stopAnimating()
                if !resolved.isEmpty {
                    self.members = self.mergeDirectorIfNeeded(rawDirector: rawDirector, resolved: resolved)
                }
                self.updateVisibilityAndCounts(isLoading: false)
                self.collectionView.reloadData()
            }
        }
    }

    private func buildLocalCastFallback(director: String, actors: String) -> [CastMember] {
        var result: [CastMember] = []
        var seen = Set<String>()
        for d in CastAvatarService.parseRawActors(director) {
            if seen.insert(d.name).inserted {
                result.append(CastMember(name: d.name, role: "导演", avatarUrl: ""))
            }
        }
        for a in CastAvatarService.parseRawActors(actors) {
            if seen.insert(a.name).inserted {
                result.append(a)
            }
            if result.count >= 16 { break }
        }
        return result
    }

    private func mergeDirectorIfNeeded(rawDirector: String, resolved: [CastMember]) -> [CastMember] {
        var merged = resolved
        var seen = Set(merged.map(\.name))
        let directors = CastAvatarService.parseRawActors(rawDirector)
        for d in directors.reversed() where seen.insert(d.name).inserted {
            merged.insert(CastMember(name: d.name, role: "导演", avatarUrl: ""), at: 0)
        }
        return Array(merged.prefix(16))
    }

    private func updateVisibilityAndCounts(isLoading: Bool) {
        let shouldHide = members.isEmpty && !isLoading
        isHidden = shouldHide
        heightConstraint?.constant = shouldHide ? 0 : 144
        countLabel.text = members.isEmpty ? "" : "\(members.count)"
    }

    // MARK: - UICollectionViewDataSource & Delegate

    public func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        members.count
    }

    public func collectionView(
        _ collectionView: UICollectionView,
        cellForItemAt indexPath: IndexPath
    ) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(
            withReuseIdentifier: CastAvatarItemCell.reuseIdentifier,
            for: indexPath
        ) as! CastAvatarItemCell
        cell.configure(member: members[indexPath.item], allowPortraitNetwork: allowPortraitNetwork)
        return cell
    }

    public func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard indexPath.item < members.count else { return }
        MarcoHaptics.selection()
        onSelectActor?(members[indexPath.item].name)
    }
}
