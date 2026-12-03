// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Interactive Manual Source Verification Modal (User-Driven Only, Never Auto-Bypasses)

import MarcoIOSCore
import UIKit

/// 1:1 native UIKit port of `flutter/lib/ui/source_verification_dialog.dart`:
/// Presents an explicit manual image-verification modal when a site returns `SourceVerificationChallenge`.
/// Strictly user-driven: displays the challenge image/prompt for human entry, supports manual refresh,
/// submit, or skipping the site cleanly — NEVER attempts to auto-solve or bypass any verification gate.
public final class SourceVerificationViewController: UIViewController, UITextFieldDelegate {
    private let site: CmsSite
    private let cmsClient: CmsClient
    private let storage: IOSStorageManager
    private let onVerified: () -> Void

    private var currentChallenge: SourceVerificationChallenge
    private var isBusy = false
    private var activeTask: Task<Void, Never>?

    private let scrollView = UIScrollView()
    private let stackView = UIStackView()
    private let siteTitleLabel = UILabel()
    private let hintLabel = UILabel()
    private let imageContainer = UIView()
    private let challengeImageView = UIImageView()
    private let imageSpinner = UIActivityIndicatorView(style: .medium)
    private let imageFallbackLabel = UILabel()
    private let refreshButton = UIButton(type: .system)
    private let answerField = UITextField()
    private let errorLabel = UILabel()
    private let skipButton = MarcoSecondaryGlassButton(title: "跳过此源", symbolName: "forward.fill")
    private let submitButton = MarcoPrimaryButton(title: "验证并重试", symbolName: "checkmark.shield.fill")

    // MARK: - Required Static Presenter

    public static func presentSheet(
        from presenter: UIViewController,
        site: CmsSite,
        challenge: SourceVerificationChallenge,
        cmsClient: CmsClient,
        storage: IOSStorageManager,
        onVerified: @escaping () -> Void
    ) {
        let vc = SourceVerificationViewController(
            site: site,
            challenge: challenge,
            cmsClient: cmsClient,
            storage: storage,
            onVerified: onVerified
        )
        let options = MarcoModalOptions(
            detents: [.medium, .large],
            preferredFormSheetSize: CGSize(width: 440, height: 480),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: presenter, options: options)
    }

    // MARK: - Init

    public init(
        site: CmsSite,
        challenge: SourceVerificationChallenge,
        cmsClient: CmsClient,
        storage: IOSStorageManager,
        onVerified: @escaping () -> Void
    ) {
        self.site = site
        self.currentChallenge = challenge
        self.cmsClient = cmsClient
        self.storage = storage
        self.onVerified = onVerified
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        activeTask?.cancel()
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "片源人工验证"
        view.backgroundColor = MarcoColors.canvasBackground

        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "关闭",
            style: .plain,
            target: self,
            action: #selector(handleSkip)
        )

        setupUI()
        applyChallenge(currentChallenge)

        if currentChallenge.imageData.isEmpty {
            refreshChallenge()
        }
    }

    private func setupUI() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive
        view.addSubview(scrollView)

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.axis = .vertical
        stackView.spacing = 14
        stackView.alignment = .fill
        scrollView.addSubview(stackView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            stackView.topAnchor.constraint(equalTo: scrollView.topAnchor, constant: 18),
            stackView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor, constant: 20),
            stackView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor, constant: -20),
            stackView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor, constant: -24),
            stackView.widthAnchor.constraint(equalTo: scrollView.widthAnchor, constant: -40),
        ])

        siteTitleLabel.text = "需要验证片源：\(site.name)"
        siteTitleLabel.font = MarcoTypography.sectionHeader
        siteTitleLabel.textColor = MarcoColors.primaryText
        siteTitleLabel.numberOfLines = 2
        stackView.addArrangedSubview(siteTitleLabel)

        hintLabel.font = MarcoTypography.cardSubtitle
        hintLabel.textColor = MarcoColors.secondaryText
        hintLabel.numberOfLines = 3
        stackView.addArrangedSubview(hintLabel)

        // Challenge image container (pure white backdrop for legibility of dark ink challenge characters)
        imageContainer.translatesAutoresizingMaskIntoConstraints = false
        imageContainer.backgroundColor = .white
        imageContainer.applyContinuousCorners(MarcoRadii.card)
        imageContainer.applyHairlineBorder()
        imageContainer.heightAnchor.constraint(equalToConstant: 112).isActive = true

        challengeImageView.translatesAutoresizingMaskIntoConstraints = false
        challengeImageView.contentMode = .scaleAspectFit
        challengeImageView.isAccessibilityElement = true
        challengeImageView.accessibilityLabel = "片源验证码图片"
        imageContainer.addSubview(challengeImageView)

        imageSpinner.translatesAutoresizingMaskIntoConstraints = false
        imageSpinner.color = .darkGray
        imageSpinner.hidesWhenStopped = true
        imageContainer.addSubview(imageSpinner)

        imageFallbackLabel.translatesAutoresizingMaskIntoConstraints = false
        imageFallbackLabel.font = MarcoTypography.cardSubtitle
        imageFallbackLabel.textColor = .darkGray
        imageFallbackLabel.textAlignment = .center
        imageFallbackLabel.isHidden = true
        imageContainer.addSubview(imageFallbackLabel)

        NSLayoutConstraint.activate([
            challengeImageView.topAnchor.constraint(equalTo: imageContainer.topAnchor, constant: 8),
            challengeImageView.leadingAnchor.constraint(equalTo: imageContainer.leadingAnchor, constant: 12),
            challengeImageView.trailingAnchor.constraint(equalTo: imageContainer.trailingAnchor, constant: -12),
            challengeImageView.bottomAnchor.constraint(equalTo: imageContainer.bottomAnchor, constant: -8),

            imageSpinner.centerXAnchor.constraint(equalTo: imageContainer.centerXAnchor),
            imageSpinner.centerYAnchor.constraint(equalTo: imageContainer.centerYAnchor),

            imageFallbackLabel.centerXAnchor.constraint(equalTo: imageContainer.centerXAnchor),
            imageFallbackLabel.centerYAnchor.constraint(equalTo: imageContainer.centerYAnchor),
            imageFallbackLabel.leadingAnchor.constraint(greaterThanOrEqualTo: imageContainer.leadingAnchor, constant: 12),
            imageFallbackLabel.trailingAnchor.constraint(lessThanOrEqualTo: imageContainer.trailingAnchor, constant: -12),
        ])
        stackView.addArrangedSubview(imageContainer)

        // Refresh row
        refreshButton.setTitle("刷新验证码图片", for: .normal)
        refreshButton.setImage(MarcoSymbols.image("arrow.clockwise", pointSize: 13, weight: .semibold), for: .normal)
        refreshButton.titleLabel?.font = MarcoTypography.cardTitle
        refreshButton.tintColor = MarcoColors.accentTint
        refreshButton.contentHorizontalAlignment = .right
        refreshButton.addTarget(self, action: #selector(handleRefreshTapped), for: .touchUpInside)
        stackView.addArrangedSubview(refreshButton)

        // Manual answer input field
        answerField.backgroundColor = MarcoColors.cardSurface
        answerField.textColor = MarcoColors.primaryText
        answerField.font = UIFont.monospacedSystemFont(ofSize: 18, weight: .semibold)
        answerField.placeholder = "请输入图片中的字符"
        answerField.autocorrectionType = .no
        answerField.autocapitalizationType = .none
        answerField.spellCheckingType = .no
        answerField.keyboardType = .asciiCapable
        answerField.returnKeyType = .done
        answerField.clearButtonMode = .whileEditing
        answerField.delegate = self
        answerField.applyContinuousCorners(MarcoRadii.poster)
        answerField.applyHairlineBorder()
        answerField.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
        answerField.leftViewMode = .always
        answerField.heightAnchor.constraint(equalToConstant: 48).isActive = true
        stackView.addArrangedSubview(answerField)

        errorLabel.font = MarcoTypography.caption
        errorLabel.textColor = MarcoColors.destructive
        errorLabel.numberOfLines = 0
        errorLabel.isHidden = true
        stackView.addArrangedSubview(errorLabel)

        // Action bar: Skip + Submit
        skipButton.addTarget(self, action: #selector(handleSkip), for: .touchUpInside)
        submitButton.addTarget(self, action: #selector(handleSubmit), for: .touchUpInside)

        let buttonRow = UIStackView(arrangedSubviews: [skipButton, submitButton])
        buttonRow.axis = .horizontal
        buttonRow.spacing = 12
        buttonRow.distribution = .fillEqually
        stackView.addArrangedSubview(buttonRow)
    }

    private func applyChallenge(_ challenge: SourceVerificationChallenge) {
        currentChallenge = challenge
        let cleanHint = challenge.hint.trimmingCharacters(in: .whitespacesAndNewlines)
        hintLabel.text = cleanHint.isEmpty
            ? "该片源当前需要人工输入图片中的字符后才能继续检索，您也可以直接点击「跳过此源」。"
            : cleanHint

        if let img = UIImage(data: challenge.imageData), !challenge.imageData.isEmpty {
            challengeImageView.image = img
            challengeImageView.isHidden = false
            imageFallbackLabel.isHidden = true
        } else {
            challengeImageView.image = nil
            challengeImageView.isHidden = true
            imageFallbackLabel.text = isBusy ? "" : "图片无法显示，请点下方「刷新验证码图片」"
            imageFallbackLabel.isHidden = isBusy
        }
        updateControlsEnabled()
    }

    private func updateControlsEnabled() {
        let hasImage = challengeImageView.image != nil
        refreshButton.isEnabled = !isBusy
        answerField.isEnabled = !isBusy && hasImage
        submitButton.isEnabled = !isBusy && hasImage
        submitButton.alpha = submitButton.isEnabled ? 1.0 : 0.5
        submitButton.setContent(title: isBusy ? "验证中…" : "验证并重试", symbolName: "checkmark.shield.fill")
    }

    private func setError(_ message: String?) {
        if let msg = message, !msg.isEmpty {
            errorLabel.text = msg
            errorLabel.isHidden = false
        } else {
            errorLabel.text = nil
            errorLabel.isHidden = true
        }
    }

    // MARK: - Manual Refresh & Submit Actions

    @objc private func handleRefreshTapped() {
        MarcoHaptics.selection()
        refreshChallenge()
    }

    private func refreshChallenge() {
        activeTask?.cancel()
        isBusy = true
        setError(nil)
        answerField.text = ""
        challengeImageView.image = nil
        challengeImageView.isHidden = true
        imageFallbackLabel.isHidden = true
        imageSpinner.startAnimating()
        updateControlsEnabled()

        let client = cmsClient
        let targetSite = site
        let targetStorage = storage

        activeTask = Task { [weak self] in
            do {
                let next = try await client.fetchSourceVerificationChallenge(site: targetSite, storage: targetStorage)
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isBusy = false
                    self.imageSpinner.stopAnimating()
                    self.applyChallenge(next)
                    self.answerField.becomeFirstResponder()
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isBusy = false
                    self.imageSpinner.stopAnimating()
                    self.imageFallbackLabel.text = "验证码暂时无法加载，请刷新或跳过此源"
                    self.imageFallbackLabel.isHidden = false
                    self.setError(error.localizedDescription)
                    self.updateControlsEnabled()
                }
            }
        }
    }

    @objc private func handleSubmit() {
        guard !isBusy, challengeImageView.image != nil else { return }
        let code = (answerField.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !code.isEmpty else {
            MarcoHaptics.warning()
            setError("请输入图片中的字符")
            return
        }

        MarcoHaptics.medium()
        answerField.resignFirstResponder()
        isBusy = true
        setError(nil)
        updateControlsEnabled()

        let client = cmsClient
        let targetSite = site
        let challengeId = currentChallenge.id
        let targetStorage = storage

        activeTask?.cancel()
        activeTask = Task { [weak self] in
            do {
                let verified = try await client.submitSourceVerificationAnswer(
                    site: targetSite,
                    challengeId: challengeId,
                    answer: code,
                    storage: targetStorage
                )
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isBusy = false
                    if verified {
                        MarcoHaptics.success()
                        let callback = self.onVerified
                        self.dismiss(animated: true) {
                            callback()
                        }
                    } else {
                        MarcoHaptics.error()
                        self.setError("验证码不正确，请重新输入或刷新验证码图片")
                        self.answerField.text = ""
                        self.updateControlsEnabled()
                        self.answerField.becomeFirstResponder()
                    }
                }
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    guard let self = self else { return }
                    self.isBusy = false
                    MarcoHaptics.error()
                    self.setError("验证未完成：\(error.localizedDescription)")
                    self.updateControlsEnabled()
                }
            }
        }
    }

    @objc private func handleSkip() {
        MarcoHaptics.light()
        activeTask?.cancel()
        dismiss(animated: true)
    }

    public func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        handleSubmit()
        return true
    }
}
