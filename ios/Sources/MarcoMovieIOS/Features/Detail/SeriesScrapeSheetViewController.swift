// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — 2-Tab Series Metadata & Episode Number Calibration Sheet

import MarcoIOSCore
import UIKit

// MARK: - Candidate Row Cell (Tab 1)

private final class SeriesCandidateCell: UITableViewCell {
    static let reuseIdentifier = "SeriesCandidateCell"

    private let posterView = UIImageView()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let badgeRow = UIStackView()
    private let scoreBadge = UILabel()
    private let sourceBadge = UILabel()
    private let kindBadge = UILabel()
    private var imageToken: PosterImageLoadToken?
    private var currentCandidateId: String = ""

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface

        posterView.translatesAutoresizingMaskIntoConstraints = false
        posterView.contentMode = .scaleAspectFill
        posterView.clipsToBounds = true
        posterView.backgroundColor = MarcoColors.posterPlaceholderBase
        posterView.applyContinuousCorners(8)
        contentView.addSubview(posterView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 2
        contentView.addSubview(titleLabel)

        metaLabel.translatesAutoresizingMaskIntoConstraints = false
        metaLabel.font = MarcoTypography.caption
        metaLabel.textColor = MarcoColors.secondaryText
        metaLabel.numberOfLines = 1
        contentView.addSubview(metaLabel)

        badgeRow.translatesAutoresizingMaskIntoConstraints = false
        badgeRow.axis = .horizontal
        badgeRow.spacing = 6
        badgeRow.alignment = .center
        contentView.addSubview(badgeRow)

        configureMiniBadge(sourceBadge, bg: MarcoColors.accentTint.withAlphaComponent(0.16), fg: MarcoColors.accentTint)
        configureMiniBadge(kindBadge, bg: MarcoColors.subtleFill, fg: MarcoColors.secondaryText)
        configureMiniBadge(scoreBadge, bg: MarcoColors.ratingGold.withAlphaComponent(0.18), fg: MarcoColors.ratingGold)

        badgeRow.addArrangedSubview(sourceBadge)
        badgeRow.addArrangedSubview(kindBadge)
        badgeRow.addArrangedSubview(scoreBadge)
        badgeRow.addArrangedSubview(UIView())

        NSLayoutConstraint.activate([
            posterView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            posterView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            posterView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10),
            posterView.widthAnchor.constraint(equalToConstant: 52),
            posterView.heightAnchor.constraint(equalToConstant: 74),

            titleLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            titleLabel.leadingAnchor.constraint(equalTo: posterView.trailingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -14),

            metaLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            metaLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            metaLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            badgeRow.topAnchor.constraint(equalTo: metaLabel.bottomAnchor, constant: 6),
            badgeRow.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            badgeRow.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),
            badgeRow.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -10),
        ])
    }

    private func configureMiniBadge(_ label: UILabel, bg: UIColor, fg: UIColor) {
        label.font = UIFont.systemFont(ofSize: 10.5, weight: .semibold)
        label.textColor = fg
        label.backgroundColor = bg
        label.applyContinuousCorners(5)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageToken?.cancel()
        imageToken = nil
        currentCandidateId = ""
        posterView.image = nil
    }

    func configure(candidate: SeriesMetadataCandidate, matchScore: Int, isBound: Bool) {
        titleLabel.text = candidate.title
        var parts: [String] = []
        if !candidate.year.isEmpty { parts.append(candidate.year) }
        if let count = candidate.episodeCount, count > 0 {
            parts.append("共 \(count) 集")
        } else if !candidate.isTv {
            parts.append("电影")
        }
        if !candidate.subtitle.isEmpty {
            parts.append(candidate.subtitle)
        }
        metaLabel.text = parts.isEmpty ? "公开元数据条目" : parts.joined(separator: " · ")

        let sourceTitle: String
        switch candidate.source.lowercased() {
        case "douban": sourceTitle = "豆瓣"
        case "bangumi": sourceTitle = "Bangumi"
        case "bilibili": sourceTitle = "B站 PGC"
        default: sourceTitle = candidate.source.uppercased()
        }
        sourceBadge.text = "  \(sourceTitle)  "

        let badgeLabel = candidate.isMotionComic
            ? "动态漫画"
            : (!candidate.mediaBadge.isEmpty ? candidate.mediaBadge : (candidate.isTv ? "剧集" : "电影"))
        kindBadge.text = "  \(badgeLabel)  "

        if let rating = candidate.rating, rating > 0 {
            scoreBadge.text = String(format: "  ★ %.1f · 匹配 %d%%  ", rating, matchScore)
        } else {
            scoreBadge.text = "  匹配 \(matchScore)%  "
        }

        accessoryType = isBound ? .checkmark : .disclosureIndicator
        tintColor = MarcoColors.accentTint

        imageToken?.cancel()
        imageToken = nil
        let targetCandidateId = candidate.id
        currentCandidateId = targetCandidateId

        if !candidate.posterUrl.isEmpty,
           let cached = PosterImageLoader.shared.cachedImage(
               urlString: candidate.posterUrl,
               isPrivate: false,
               maxPixelDimension: 220
           )
        {
            posterView.image = cached
        } else {
            posterView.image = PosterImageLoader.makeStudioPlaceholder(
                title: candidate.title,
                subtitle: candidate.year,
                seed: candidate.id,
                aspectRatio: 2.0 / 3.0,
                includeText: false
            )
            if !candidate.posterUrl.isEmpty {
                imageToken = PosterImageLoader.shared.loadImage(
                    urlString: candidate.posterUrl,
                    isPrivate: false,
                    maxPixelDimension: 220
                ) { [weak self] img in
                    guard let self = self,
                          self.currentCandidateId == targetCandidateId,
                          let img = img
                    else {
                        return
                    }
                    self.posterView.image = img
                }
            }
        }
    }
}

// MARK: - Series Scrape Sheet View Controller

/// 2-tab manual scraping & episode calibration modal sheet:
/// - Tab 1 (`作品刮削匹配`): search public Douban / Bangumi / Bilibili candidates and persist `SeriesScrapeOverride`.
/// - Tab 2 (`剧集集数刮削`): episode offset stepper (`-50...+50`), auto-sort switch, hide specials switch,
///   per-episode manual calibration list, and reset-to-default action.
public final class SeriesScrapeSheetViewController: UIViewController, UISearchBarDelegate, UITableViewDataSource, UITableViewDelegate {
    private let store: AppStateStore
    private let site: CmsSite
    private let video: CmsVideo
    private let lineName: String
    private let episodes: [CmsEpisode]
    private let onUpdated: () -> Void

    private let tabSegment = UISegmentedControl(items: ["作品刮削匹配", "剧集集数刮削"])

    // Tab 1 (Work Match)
    private let workTabContainer = UIView()
    private let searchBar = UISearchBar()
    private let workStatusLabel = UILabel()
    private let workSpinner = UIActivityIndicatorView(style: .medium)
    private let candidatesTableView = UITableView(frame: .zero, style: .insetGrouped)

    // Tab 2 (Episode Calibration)
    private let episodeTabContainer = UIView()
    private let offsetValueLabel = UILabel()
    private let offsetStepper = UIStepper()
    private let autoSortSwitch = UISwitch()
    private let hideSpecialsSwitch = UISwitch()
    private let scrapeSummaryLabel = UILabel()
    private let episodesTableView = UITableView(frame: .zero, style: .insetGrouped)

    private var candidates: [(candidate: SeriesMetadataCandidate, score: Int)] = []
    private var seriesDraft: SeriesScrapeOverride
    private var episodeDraft: EpisodeScrapeOverride
    private var scrapedResult: LineEpisodeScrapeResult = LineEpisodeScrapeResult()
    private var searchTask: Task<Void, Never>?
    private var bindTask: Task<Void, Never>?
    private var isHydratingCandidate = false

    // MARK: - Shared Storage Key Helpers

    public static func seriesOverrideKey(site: CmsSite, video: CmsVideo) -> String {
        "\(site.key)\n\(video.id)"
    }

    public static func episodeOverrideKey(site: CmsSite, video: CmsVideo) -> String {
        "\(site.key)::\(video.id)"
    }

    public static func loadSeriesOverride(
        storage: IOSStorageManager,
        site: CmsSite,
        video: CmsVideo
    ) -> SeriesScrapeOverride? {
        guard !site.isEffectivelyPrivate else { return nil }
        let map = storage.seriesScrapeOverrides()
        return map[seriesOverrideKey(site: site, video: video)]
            ?? map["\(site.sourceKey)\n\(video.id)"]
    }

    public static func loadEpisodeOverride(
        storage: IOSStorageManager,
        site: CmsSite,
        video: CmsVideo
    ) -> EpisodeScrapeOverride? {
        guard !site.isEffectivelyPrivate else { return nil }
        let map = storage.episodeScrapeOverrides()
        return map[episodeOverrideKey(site: site, video: video)]
            ?? map["\(site.sourceKey)::\(video.id)"]
    }

    // MARK: - Required Static Presenter

    public static func presentSheet(
        from presenter: UIViewController,
        store: AppStateStore,
        site: CmsSite,
        video: CmsVideo,
        lineName: String,
        episodes: [CmsEpisode],
        onUpdated: @escaping () -> Void
    ) {
        let vc = SeriesScrapeSheetViewController(
            store: store,
            site: site,
            video: video,
            lineName: lineName,
            episodes: episodes,
            onUpdated: onUpdated
        )
        let options = MarcoModalOptions(
            detents: [.large],
            preferredFormSheetSize: CGSize(width: 580, height: 700),
            wrapInNavigationController: true
        )
        MarcoModalPresenter.present(vc, from: presenter, options: options)
    }

    // MARK: - Init

    public init(
        store: AppStateStore,
        site: CmsSite,
        video: CmsVideo,
        lineName: String,
        episodes: [CmsEpisode],
        onUpdated: @escaping () -> Void
    ) {
        self.store = store
        self.site = site
        self.video = video
        self.lineName = lineName
        self.episodes = episodes
        self.onUpdated = onUpdated
        self.seriesDraft = Self.loadSeriesOverride(storage: store.storage, site: site, video: video) ?? SeriesScrapeOverride()
        self.episodeDraft = Self.loadEpisodeOverride(storage: store.storage, site: site, video: video) ?? EpisodeScrapeOverride()
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        searchTask?.cancel()
        bindTask?.cancel()
    }

    // MARK: - Lifecycle

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "剧集刮削与校准"
        navigationItem.prompt = lineName.isEmpty ? video.title : "\(video.title) · \(lineName)"
        view.backgroundColor = MarcoColors.canvasBackground

        let resetBtn = UIBarButtonItem(
            title: "恢复默认",
            style: .plain,
            target: self,
            action: #selector(handleResetDefault)
        )
        resetBtn.tintColor = MarcoColors.destructive
        navigationItem.leftBarButtonItem = resetBtn

        let saveBtn = UIBarButtonItem(
            title: "保存",
            style: .done,
            target: self,
            action: #selector(handleSaveAndClose)
        )
        navigationItem.rightBarButtonItem = saveBtn

        setupLayout()
        syncEpisodeControlsFromDraft()
        recomputeLineScrape()
        updateActiveTab()

        if !isPrivacyBlocked {
            runCandidateSearch()
        } else {
            workStatusLabel.text = "隐私空间已自动禁用外部作品刮削，可切换至「剧集集数刮削」进行本地校准。"
        }
    }

    private var isPrivacyBlocked: Bool {
        site.isEffectivelyPrivate || store.isPrivacySpaceUnlocked
    }

    // MARK: - UI Setup

    private func setupLayout() {
        tabSegment.translatesAutoresizingMaskIntoConstraints = false
        tabSegment.selectedSegmentIndex = 0
        tabSegment.addTarget(self, action: #selector(handleTabChanged), for: .valueChanged)
        view.addSubview(tabSegment)

        workTabContainer.translatesAutoresizingMaskIntoConstraints = false
        episodeTabContainer.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(workTabContainer)
        view.addSubview(episodeTabContainer)

        let guide = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            tabSegment.topAnchor.constraint(equalTo: guide.topAnchor, constant: 10),
            tabSegment.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            tabSegment.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),

            workTabContainer.topAnchor.constraint(equalTo: tabSegment.bottomAnchor, constant: 8),
            workTabContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            workTabContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            workTabContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            episodeTabContainer.topAnchor.constraint(equalTo: tabSegment.bottomAnchor, constant: 8),
            episodeTabContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            episodeTabContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            episodeTabContainer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        setupWorkTab()
        setupEpisodeTab()
    }

    private func setupWorkTab() {
        searchBar.translatesAutoresizingMaskIntoConstraints = false
        searchBar.searchBarStyle = .minimal
        searchBar.placeholder = "输入准确片名重新匹配豆瓣 / Bangumi"
        searchBar.delegate = self
        let cleaned = SeriesScraperService.cleanSearchTitle(video.title)
        searchBar.text = !seriesDraft.matchedTitle.isEmpty
            ? seriesDraft.matchedTitle
            : (!cleaned.isEmpty ? cleaned : video.title)
        workTabContainer.addSubview(searchBar)

        workStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        workStatusLabel.font = MarcoTypography.caption
        workStatusLabel.textColor = MarcoColors.secondaryText
        workStatusLabel.numberOfLines = 2
        workTabContainer.addSubview(workStatusLabel)

        workSpinner.translatesAutoresizingMaskIntoConstraints = false
        workSpinner.hidesWhenStopped = true
        workTabContainer.addSubview(workSpinner)

        candidatesTableView.translatesAutoresizingMaskIntoConstraints = false
        candidatesTableView.backgroundColor = .clear
        candidatesTableView.keyboardDismissMode = .onDrag
        candidatesTableView.dataSource = self
        candidatesTableView.delegate = self
        candidatesTableView.register(SeriesCandidateCell.self, forCellReuseIdentifier: SeriesCandidateCell.reuseIdentifier)
        workTabContainer.addSubview(candidatesTableView)

        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: workTabContainer.topAnchor),
            searchBar.leadingAnchor.constraint(equalTo: workTabContainer.leadingAnchor, constant: 8),
            searchBar.trailingAnchor.constraint(equalTo: workTabContainer.trailingAnchor, constant: -8),

            workStatusLabel.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 2),
            workStatusLabel.leadingAnchor.constraint(equalTo: workTabContainer.leadingAnchor, constant: 18),
            workStatusLabel.trailingAnchor.constraint(equalTo: workSpinner.leadingAnchor, constant: -8),

            workSpinner.centerYAnchor.constraint(equalTo: workStatusLabel.centerYAnchor),
            workSpinner.trailingAnchor.constraint(equalTo: workTabContainer.trailingAnchor, constant: -18),

            candidatesTableView.topAnchor.constraint(equalTo: workStatusLabel.bottomAnchor, constant: 6),
            candidatesTableView.leadingAnchor.constraint(equalTo: workTabContainer.leadingAnchor),
            candidatesTableView.trailingAnchor.constraint(equalTo: workTabContainer.trailingAnchor),
            candidatesTableView.bottomAnchor.constraint(equalTo: workTabContainer.bottomAnchor),
        ])
    }

    private func setupEpisodeTab() {
        let controlsCard = UIView()
        controlsCard.translatesAutoresizingMaskIntoConstraints = false
        controlsCard.backgroundColor = MarcoColors.cardSurface
        controlsCard.applyContinuousCorners(MarcoRadii.card)
        controlsCard.applyHairlineBorder()
        episodeTabContainer.addSubview(controlsCard)

        let controlsStack = UIStackView()
        controlsStack.translatesAutoresizingMaskIntoConstraints = false
        controlsStack.axis = .vertical
        controlsStack.spacing = 12
        controlsCard.addSubview(controlsStack)

        // Row 1: Offset stepper (-50...+50)
        offsetValueLabel.font = MarcoTypography.cardTitle
        offsetValueLabel.textColor = MarcoColors.primaryText
        offsetStepper.minimumValue = -50
        offsetStepper.maximumValue = 50
        offsetStepper.stepValue = 1
        offsetStepper.addTarget(self, action: #selector(handleOffsetChanged), for: .valueChanged)
        let offsetRow = makeControlRow(leftView: offsetValueLabel, rightView: offsetStepper)
        controlsStack.addArrangedSubview(offsetRow)

        // Row 2: Auto sort by scraped episode number
        let sortLabel = UILabel()
        sortLabel.text = "自动按集号排序"
        sortLabel.font = MarcoTypography.cardTitle
        sortLabel.textColor = MarcoColors.primaryText
        autoSortSwitch.onTintColor = MarcoColors.accentTint
        autoSortSwitch.addTarget(self, action: #selector(handleSortSwitchChanged), for: .valueChanged)
        controlsStack.addArrangedSubview(makeControlRow(leftView: sortLabel, rightView: autoSortSwitch))

        // Row 3: Hide specials / trailers
        let specialsLabel = UILabel()
        specialsLabel.text = "隐藏花絮 / 预告"
        specialsLabel.font = MarcoTypography.cardTitle
        specialsLabel.textColor = MarcoColors.primaryText
        hideSpecialsSwitch.onTintColor = MarcoColors.accentTint
        hideSpecialsSwitch.addTarget(self, action: #selector(handleHideSpecialsChanged), for: .valueChanged)
        controlsStack.addArrangedSubview(makeControlRow(leftView: specialsLabel, rightView: hideSpecialsSwitch))

        scrapeSummaryLabel.translatesAutoresizingMaskIntoConstraints = false
        scrapeSummaryLabel.font = MarcoTypography.caption
        scrapeSummaryLabel.textColor = MarcoColors.secondaryText
        scrapeSummaryLabel.numberOfLines = 2
        episodeTabContainer.addSubview(scrapeSummaryLabel)

        episodesTableView.translatesAutoresizingMaskIntoConstraints = false
        episodesTableView.backgroundColor = .clear
        episodesTableView.dataSource = self
        episodesTableView.delegate = self
        episodeTabContainer.addSubview(episodesTableView)

        NSLayoutConstraint.activate([
            controlsCard.topAnchor.constraint(equalTo: episodeTabContainer.topAnchor, constant: 6),
            controlsCard.leadingAnchor.constraint(equalTo: episodeTabContainer.leadingAnchor, constant: 16),
            controlsCard.trailingAnchor.constraint(equalTo: episodeTabContainer.trailingAnchor, constant: -16),

            controlsStack.topAnchor.constraint(equalTo: controlsCard.topAnchor, constant: 12),
            controlsStack.leadingAnchor.constraint(equalTo: controlsCard.leadingAnchor, constant: 14),
            controlsStack.trailingAnchor.constraint(equalTo: controlsCard.trailingAnchor, constant: -14),
            controlsStack.bottomAnchor.constraint(equalTo: controlsCard.bottomAnchor, constant: -12),

            scrapeSummaryLabel.topAnchor.constraint(equalTo: controlsCard.bottomAnchor, constant: 10),
            scrapeSummaryLabel.leadingAnchor.constraint(equalTo: episodeTabContainer.leadingAnchor, constant: 20),
            scrapeSummaryLabel.trailingAnchor.constraint(equalTo: episodeTabContainer.trailingAnchor, constant: -20),

            episodesTableView.topAnchor.constraint(equalTo: scrapeSummaryLabel.bottomAnchor, constant: 4),
            episodesTableView.leadingAnchor.constraint(equalTo: episodeTabContainer.leadingAnchor),
            episodesTableView.trailingAnchor.constraint(equalTo: episodeTabContainer.trailingAnchor),
            episodesTableView.bottomAnchor.constraint(equalTo: episodeTabContainer.bottomAnchor),
        ])
    }

    private func makeControlRow(leftView: UIView, rightView: UIView) -> UIStackView {
        let row = UIStackView(arrangedSubviews: [leftView, UIView(), rightView])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 10
        return row
    }

    // MARK: - State Sync & Actions

    @objc private func handleTabChanged() {
        MarcoHaptics.selection()
        updateActiveTab()
    }

    private func updateActiveTab() {
        let isWorkTab = tabSegment.selectedSegmentIndex == 0
        workTabContainer.isHidden = !isWorkTab
        episodeTabContainer.isHidden = isWorkTab
    }

    private func syncEpisodeControlsFromDraft() {
        let effectiveOffset = seriesDraft.episodeOffset != 0 ? seriesDraft.episodeOffset : episodeDraft.episodeOffset
        let clampedOffset = min(max(effectiveOffset, -50), 50)
        offsetStepper.value = Double(clampedOffset)
        updateOffsetLabel(clampedOffset)

        autoSortSwitch.isOn = seriesDraft.sortByScrapedEpisode ?? episodeDraft.sortByEpisodeNumber
        hideSpecialsSwitch.isOn = seriesDraft.hideSpecials || episodeDraft.hideSpecials
    }

    private func updateOffsetLabel(_ offset: Int) {
        if offset == 0 {
            offsetValueLabel.text = "集号全局偏移：0（无偏移）"
        } else if offset > 0 {
            offsetValueLabel.text = "集号全局偏移：+\(offset)"
        } else {
            offsetValueLabel.text = "集号全局偏移：\(offset)"
        }
    }

    private func recomputeLineScrape() {
        scrapedResult = SeriesScraperService.scrapeLineEpisodes(
            episodes: episodes,
            seriesTitle: seriesDraft.matchedTitle.isEmpty ? video.title : seriesDraft.matchedTitle,
            override: episodeDraft,
            seriesOverride: seriesDraft
        )
        let pendingCount = scrapedResult.unparsedIndices.count
        var parts = [
            "共 \(episodes.count) 项",
            "正片 \(scrapedResult.regularCount) 集",
        ]
        if scrapedResult.specialCount > 0 { parts.append("花絮/预告 \(scrapedResult.specialCount)") }
        if pendingCount > 0 { parts.append("待确认 \(pendingCount)") }
        if scrapedResult.sourceOrderScrambled { parts.append("检测到源顺序错乱") }
        scrapeSummaryLabel.text = parts.joined(separator: " · ") + "（轻点单集手动校准）"
        episodesTableView.reloadData()
    }

    @objc private func handleOffsetChanged() {
        MarcoHaptics.selection()
        let val = Int(offsetStepper.value)
        seriesDraft.episodeOffset = val
        episodeDraft.episodeOffset = val
        episodeDraft.enabled = true
        updateOffsetLabel(val)
        recomputeLineScrape()
    }

    @objc private func handleSortSwitchChanged() {
        MarcoHaptics.selection()
        seriesDraft.sortByScrapedEpisode = autoSortSwitch.isOn
        episodeDraft.sortByEpisodeNumber = autoSortSwitch.isOn
        episodeDraft.enabled = true
        recomputeLineScrape()
    }

    @objc private func handleHideSpecialsChanged() {
        MarcoHaptics.selection()
        seriesDraft.hideSpecials = hideSpecialsSwitch.isOn
        episodeDraft.hideSpecials = hideSpecialsSwitch.isOn
        episodeDraft.enabled = true
        recomputeLineScrape()
    }

    // MARK: - Tab 1 Search & Bind

    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
        runCandidateSearch()
    }

    private func runCandidateSearch() {
        guard !isPrivacyBlocked else { return }
        let query = (searchBar.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }

        searchTask?.cancel()
        workSpinner.startAnimating()
        workStatusLabel.text = "正在检索豆瓣 / Bangumi / B站公开条目…"

        let targetYear = video.year
        let wantMotionComic = SeriesScraperService.isMotionComicText(video.title, extraContext: "\(video.tag) \(video.remarks)")

        searchTask = Task { [weak self] in
            let found = await EpisodeScraperService.fetchSeriesCandidates(title: query, year: targetYear)
            guard !Task.isCancelled else { return }
            let normQuery = SeriesScraperService.normalizeWorkCoreTitle(query)
            let scored: [(SeriesMetadataCandidate, Int)] = found.map { cand in
                var score = 62
                let normCand = SeriesScraperService.normalizeWorkCoreTitle(cand.title)
                if !normQuery.isEmpty && normCand == normQuery {
                    score = 96
                } else if !normQuery.isEmpty && (normCand.contains(normQuery) || normQuery.contains(normCand)) {
                    score = 84
                }
                if !targetYear.isEmpty && cand.year == targetYear {
                    score = min(99, score + 6)
                }
                if cand.isMotionComic == wantMotionComic {
                    score = min(99, score + 3)
                } else {
                    score = max(35, score - 25)
                }
                return (cand, score)
            }.sorted { $0.1 > $1.1 }

            await MainActor.run { [weak self] in
                guard let self = self else { return }
                self.workSpinner.stopAnimating()
                self.candidates = scored
                if scored.isEmpty {
                    self.workStatusLabel.text = "未找到匹配作品，可精简关键词后重新搜索。"
                } else {
                    self.workStatusLabel.text = "找到 \(scored.count) 个候选作品，轻点绑定即可更新海报、评分与分集简介。"
                }
                self.candidatesTableView.reloadData()
            }
        }
    }

    private func bindCandidate(_ candidate: SeriesMetadataCandidate) {
        guard !isHydratingCandidate else { return }
        isHydratingCandidate = true
        workSpinner.startAnimating()
        workStatusLabel.text = "正在拉取《\(candidate.title)》完整详情与宽屏剧照…"

        bindTask?.cancel()
        bindTask = Task { [weak self] in
            let hydrated = await EpisodeScraperService.hydrateCandidate(candidate)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self = self, !Task.isCancelled else { return }
                self.isHydratingCandidate = false
                self.workSpinner.stopAnimating()

                self.seriesDraft.source = hydrated.source
                self.seriesDraft.subjectId = hydrated.subjectId
                self.seriesDraft.matchedTitle = hydrated.title
                self.seriesDraft.matchedYear = hydrated.year
                self.seriesDraft.isTv = hydrated.isTv
                self.seriesDraft.isMotionComic = hydrated.isMotionComic
                self.seriesDraft.posterUrl = hydrated.posterUrl
                self.seriesDraft.backdropUrl = hydrated.backdropUrl
                self.seriesDraft.synopsis = hydrated.synopsis
                self.seriesDraft.doubanScore = hydrated.rating
                self.seriesDraft.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)

                self.persistOverrides()
                MarcoHaptics.success()
                self.onUpdated()
                self.dismiss(animated: true)
            }
        }
    }

    // MARK: - Tab 2 Per-Episode Calibration Modal

    private func promptCalibrateEpisode(at index: Int) {
        guard index >= 0 && index < episodes.count,
              let info = scrapedResult.infoForOriginalIndex(index)
        else { return }

        let ep = episodes[index]
        let displayTitle = info.originalFileName.isEmpty ? ep.name : info.originalFileName
        let alert = UIAlertController(
            title: "手动校准剧集",
            message: "\(displayTitle)\n当前识别：\(info.readableSeasonEpisodeZh)",
            preferredStyle: .alert
        )
        alert.addTextField { tf in
            tf.placeholder = "季号（可选，例如 1）"
            tf.keyboardType = .numberPad
            if let s = info.seasonNumber ?? info.suggestedSeasonNumber {
                tf.text = "\(s)"
            }
        }
        alert.addTextField { tf in
            tf.placeholder = "真实集号（正整数，例如 5）"
            tf.keyboardType = .numberPad
            if let e = info.resolvedEpisodeNumber ?? info.suggestedEpisodeNumber {
                tf.text = "\(e)"
            }
        }

        alert.addAction(UIAlertAction(title: "保存校准", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let sVal = Int((alert.textFields?[0].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            let eVal = Int((alert.textFields?[1].text ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
            guard let epNum = eVal, epNum > 0 else { return }
            let stableKey = info.stableKey.isEmpty ? SeriesScraperService.stableEpisodeKey(for: ep) : info.stableKey
            let cal = EpisodeManualCalibration(
                seasonNumber: (sVal ?? 0) > 0 ? sVal : nil,
                episodeNumber: epNum,
                isSpecial: false,
                updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
            )
            self.seriesDraft.episodeCalibrations[stableKey] = cal
            self.seriesDraft.episodeNumberOverrides[ep.name] = epNum
            self.episodeDraft.manualEpisodeMap[stableKey] = epNum
            self.episodeDraft.enabled = true
            self.recomputeLineScrape()
        })

        alert.addAction(UIAlertAction(title: "标记为花絮 / 预告", style: .default) { [weak self] _ in
            guard let self = self else { return }
            let stableKey = info.stableKey.isEmpty ? SeriesScraperService.stableEpisodeKey(for: ep) : info.stableKey
            let cal = EpisodeManualCalibration(
                seasonNumber: nil,
                episodeNumber: nil,
                isSpecial: true,
                updatedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
            )
            self.seriesDraft.episodeCalibrations[stableKey] = cal
            self.seriesDraft.episodeNumberOverrides.removeValue(forKey: ep.name)
            self.episodeDraft.manualEpisodeMap.removeValue(forKey: stableKey)
            self.episodeDraft.enabled = true
            self.recomputeLineScrape()
        })

        alert.addAction(UIAlertAction(title: "恢复该集自动识别", style: .destructive) { [weak self] _ in
            guard let self = self else { return }
            let stableKey = info.stableKey.isEmpty ? SeriesScraperService.stableEpisodeKey(for: ep) : info.stableKey
            self.seriesDraft.episodeCalibrations.removeValue(forKey: stableKey)
            self.seriesDraft.episodeNumberOverrides.removeValue(forKey: ep.name)
            self.episodeDraft.manualEpisodeMap.removeValue(forKey: stableKey)
            self.recomputeLineScrape()
        })

        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        present(alert, animated: true)
    }

    // MARK: - Persist & Reset

    private func persistOverrides() {
        guard !site.isEffectivelyPrivate else { return }
        let sKey = Self.seriesOverrideKey(site: site, video: video)
        var seriesMap = store.storage.seriesScrapeOverrides()
        seriesDraft.updatedAtMs = Int64(Date().timeIntervalSince1970 * 1000)
        if seriesDraft.isEmpty {
            seriesMap.removeValue(forKey: sKey)
        } else {
            seriesMap[sKey] = seriesDraft
        }
        store.storage.saveSeriesScrapeOverrides(seriesMap)

        let eKey = Self.episodeOverrideKey(site: site, video: video)
        var epMap = store.storage.episodeScrapeOverrides()
        if episodeDraft.isDefault {
            epMap.removeValue(forKey: eKey)
        } else {
            epMap[eKey] = episodeDraft
        }
        store.storage.saveEpisodeScrapeOverrides(epMap)

        let scrapedPosterUrl = seriesDraft.posterUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        if !scrapedPosterUrl.isEmpty {
            let targetTitle = video.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let matchedTitle = seriesDraft.matchedTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveYear = seriesDraft.matchedYear.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? video.year
                : seriesDraft.matchedYear
            let animeDecision = AnimeContextResolver.resolve(
                title: targetTitle,
                tag: video.tag,
                remarks: video.remarks,
                wantMotionComic: seriesDraft.isMotionComic ? true : nil
            )
            let effectiveMotionComic = seriesDraft.isMotionComic || animeDecision.isMotionComic
            let effectiveAnime = !effectiveMotionComic && animeDecision.isAnime
            _ = PosterImageLoader.shared.loadImage(
                urlString: scrapedPosterUrl,
                headers: site.headers,
                isPrivate: false,
                title: targetTitle,
                year: effectiveYear,
                maxPixelDimension: 720,
                preferPortrait: true,
                wantMotionComic: effectiveMotionComic,
                isAnime: effectiveAnime
            ) { image in
                guard let image = image else { return }
                if !targetTitle.isEmpty {
                    PosterImageLoader.shared.mirrorScrapedPortraitArtwork(
                        image,
                        resolvedUrl: scrapedPosterUrl,
                        title: targetTitle,
                        year: effectiveYear,
                        wantMotionComic: effectiveMotionComic,
                        isAnime: effectiveAnime,
                        isPrivate: false
                    )
                }
                if !matchedTitle.isEmpty && matchedTitle != targetTitle {
                    PosterImageLoader.shared.mirrorScrapedPortraitArtwork(
                        image,
                        resolvedUrl: scrapedPosterUrl,
                        title: matchedTitle,
                        year: effectiveYear,
                        wantMotionComic: effectiveMotionComic,
                        isAnime: effectiveAnime,
                        isPrivate: false
                    )
                }
            }
        }
    }

    @objc private func handleSaveAndClose() {
        MarcoHaptics.success()
        persistOverrides()
        onUpdated()
        dismiss(animated: true)
    }

    @objc private func handleResetDefault() {
        MarcoHaptics.warning()
        seriesDraft = SeriesScrapeOverride()
        episodeDraft = EpisodeScrapeOverride()
        if !site.isEffectivelyPrivate {
            var sMap = store.storage.seriesScrapeOverrides()
            sMap.removeValue(forKey: Self.seriesOverrideKey(site: site, video: video))
            store.storage.saveSeriesScrapeOverrides(sMap)

            var eMap = store.storage.episodeScrapeOverrides()
            eMap.removeValue(forKey: Self.episodeOverrideKey(site: site, video: video))
            store.storage.saveEpisodeScrapeOverrides(eMap)
        }
        syncEpisodeControlsFromDraft()
        recomputeLineScrape()
        onUpdated()
        dismiss(animated: true)
    }

    // MARK: - UITableViewDataSource & Delegate

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if tableView === candidatesTableView {
            return candidates.count
        }
        return episodes.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        if tableView === candidatesTableView {
            let cell = tableView.dequeueReusableCell(
                withIdentifier: SeriesCandidateCell.reuseIdentifier,
                for: indexPath
            ) as! SeriesCandidateCell
            let entry = candidates[indexPath.row]
            let isBound = !seriesDraft.subjectId.isEmpty
                && seriesDraft.subjectId == entry.candidate.subjectId
                && seriesDraft.source == entry.candidate.source
            cell.configure(candidate: entry.candidate, matchScore: entry.score, isBound: isBound)
            return cell
        }

        let reuseId = "EpisodeCalibrationRow"
        let cell = tableView.dequeueReusableCell(withIdentifier: reuseId)
            ?? UITableViewCell(style: .subtitle, reuseIdentifier: reuseId)
        let ep = episodes[indexPath.row]
        let info = scrapedResult.infoForOriginalIndex(indexPath.row)

        cell.backgroundColor = MarcoColors.cardSurface
        cell.textLabel?.font = MarcoTypography.cardTitle
        cell.textLabel?.textColor = MarcoColors.primaryText
        cell.textLabel?.text = ep.originalFileName.isEmpty ? ep.name : ep.originalFileName

        let badgeText = info?.formattedSeasonEpisode ?? "待确认"
        let statusTag: String
        if info?.hasManualOverride == true {
            statusTag = "已手动校准 · \(badgeText)"
            cell.detailTextLabel?.textColor = MarcoColors.accentTint
        } else if info?.isSpecial == true {
            statusTag = "花絮/预告 · \(badgeText)"
            cell.detailTextLabel?.textColor = MarcoColors.ratingGold
        } else if info?.needsConfirmation == true {
            statusTag = "待确认（点击校准）"
            cell.detailTextLabel?.textColor = MarcoColors.destructive
        } else {
            statusTag = "自动识别 · \(badgeText)"
            cell.detailTextLabel?.textColor = MarcoColors.secondaryText
        }
        cell.detailTextLabel?.font = MarcoTypography.caption
        cell.detailTextLabel?.text = statusTag
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        MarcoHaptics.selection()
        if tableView === candidatesTableView {
            guard indexPath.row < candidates.count else { return }
            bindCandidate(candidates[indexPath.row].candidate)
        } else {
            promptCalibrateEpisode(at: indexPath.row)
        }
    }
}
