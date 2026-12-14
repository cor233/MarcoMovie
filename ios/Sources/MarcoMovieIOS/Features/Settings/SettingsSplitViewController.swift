// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — True iPadOS Master-Detail Two-Column Settings, Live Keyword Search & Adaptive iPhone Settings List

import MarcoIOSCore
import UIKit

// MARK: - Settings Categories

public enum SettingsCategory: Int, CaseIterable, Hashable, Sendable {
    case sources = 0
    case netdisk = 1
    case mediaLibrary = 2
    case playback = 3
    case danmu = 4
    case cloudSync = 5
    case aiLab = 6
    case appearance = 7
    case privacy = 8
    case about = 9

    public var title: String {
        switch self {
        case .sources: return "订阅与片源管理"
        case .netdisk: return "网盘授权与配置中心"
        case .mediaLibrary: return "个人媒体库"
        case .playback: return "播放与解码内核"
        case .danmu: return "弹幕与字幕"
        case .cloudSync: return "云同步与局域网快传"
        case .aiLab: return "AI 观影实验室"
        case .appearance: return "外观与首页定制"
        case .privacy: return "隐私空间"
        case .about: return "关于与检查更新"
        }
    }

    public var subtitle: String {
        switch self {
        case .sources: return "订阅源、多仓切换、蜘蛛网关与运行时"
        case .netdisk: return "夸克 / UC / 阿里 / 百度 / 115 / 迅雷 / 光鸭 / 天翼 / 移动 / 123 / PikPak"
        case .mediaLibrary: return "Emby / Jellyfin / Plex / WebDAV / SMB / AList"
        case .playback: return "AVPlayer / libmpv、双击手势、工具栏与片头片尾"
        case .danmu: return "三轨道、速度字号、屏蔽词与弹弹服务器"
        case .cloudSync: return "WebDAV 预设与连通测试、局域网扫码快传"
        case .aiLab: return "Ed25519 口令、13 家模型预设与连通测试"
        case .appearance: return "深浅外观、海报密度、首页板块排序与缓存"
        case .privacy: return "PBKDF2 PIN、自动锁定、面容 ID 与五连击"
        case .about:
            let info = Bundle.main.infoDictionary
            let ver = (info?["CFBundleShortVersionString"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let build = (info?["CFBundleVersion"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedVer = (ver?.isEmpty == false) ? ver! : "0.8.12"
            let resolvedBuild = (build?.isEmpty == false) ? build! : "119"
            return "版本 \(resolvedVer) (\(resolvedBuild))、更新与数据迁移"
        }
    }

    public var symbolName: String {
        switch self {
        case .sources: return "globe"
        case .netdisk: return "icloud.fill"
        case .mediaLibrary: return "server.rack"
        case .playback: return "play.circle.fill"
        case .danmu: return "text.bubble.fill"
        case .cloudSync: return "arrow.triangle.2.circlepath"
        case .aiLab: return "sparkles"
        case .appearance: return "paintbrush.fill"
        case .privacy: return "lock.shield.fill"
        case .about: return "info.circle.fill"
        }
    }

    public var badgeColor: UIColor {
        switch self {
        case .sources: return UIColor(red: 0.04, green: 0.48, blue: 0.92, alpha: 1.0)
        case .netdisk: return UIColor(red: 0.14, green: 0.56, blue: 0.86, alpha: 1.0)
        case .mediaLibrary: return UIColor(red: 0.34, green: 0.38, blue: 0.82, alpha: 1.0)
        case .playback: return UIColor(red: 0.84, green: 0.28, blue: 0.36, alpha: 1.0)
        case .danmu: return UIColor(red: 0.90, green: 0.52, blue: 0.14, alpha: 1.0)
        case .cloudSync: return UIColor(red: 0.15, green: 0.64, blue: 0.46, alpha: 1.0)
        case .aiLab: return UIColor(red: 0.54, green: 0.34, blue: 0.86, alpha: 1.0)
        case .appearance: return UIColor(red: 0.22, green: 0.50, blue: 0.88, alpha: 1.0)
        case .privacy: return UIColor(red: 0.28, green: 0.32, blue: 0.40, alpha: 1.0)
        case .about: return UIColor(red: 0.44, green: 0.48, blue: 0.54, alpha: 1.0)
        }
    }

    public static let groupedSections: [(title: String, items: [SettingsCategory])] = [
        ("资源与云盘", [.sources, .netdisk]),
        ("播放与弹幕", [.playback, .danmu]),
        ("外观与定制", [.appearance]),
        ("同步、AI 与安全", [.cloudSync, .aiLab, .privacy]),
        ("关于", [.about]),
    ]
}

// MARK: - Live Settings Search Index

private enum SettingsSearchAction {
    case categoryOnly
    case openConfigCenter(NetdiskProvider?)
    case openHomeSectionsOrder
    case openPlayerToolbar
    case openDrivePriority
    case openAddResourceLibrary
}

private struct SettingsSearchEntry {
    let title: String
    let subtitle: String
    let category: SettingsCategory
    let keywords: [String]
    let action: SettingsSearchAction

    func matches(_ query: String) -> Bool {
        let lower = query.lowercased()
        if title.lowercased().contains(lower) || subtitle.lowercased().contains(lower) {
            return true
        }
        if category.title.lowercased().contains(lower) || category.subtitle.lowercased().contains(lower) {
            return true
        }
        return keywords.contains(where: { $0.lowercased().contains(lower) })
    }

    static let index: [SettingsSearchEntry] = [
        // 1. 资源与云盘
        SettingsSearchEntry(title: "订阅与片源管理", subtitle: "导入 URL / JSON / 多仓切换与刷新", category: .sources, keywords: ["订阅", "片源", "多仓", "tvbox", "catvod", "json", "source"], action: .categoryOnly),
        SettingsSearchEntry(title: "蜘蛛网关（Spider Gateway）", subtitle: "Android JAR 源转发网关与连通性检测", category: .sources, keywords: ["蜘蛛", "网关", "jar", "spider", "gateway"], action: .categoryOnly),
        SettingsSearchEntry(title: "本机脚本与解码运行时", subtitle: "QuickJS / CatPaw Node / CPython / libmpv", category: .sources, keywords: ["quickjs", "catpaw", "python", "cpython", "运行时", "内核"], action: .categoryOnly),
        SettingsSearchEntry(title: "添加个人媒体资源库", subtitle: "Emby / Jellyfin / Plex / WebDAV / SMB / AList", category: .sources, keywords: ["资源库", "媒体库", "emby", "jellyfin", "plex", "smb", "nas", "alist", "openlist", "蓝光", "iso"], action: .openAddResourceLibrary),

        SettingsSearchEntry(title: "网盘授权与配置中心（11 大网盘）", subtitle: "夸克 / UC / 阿里 / 百度 / 115 / 迅雷 / 光鸭 / 天翼 / 移动 / 123 / PikPak 一键同步", category: .netdisk, keywords: ["配置中心", "网盘", "11大网盘", "夸克", "quark", "uc", "阿里", "alipan", "百度", "baidu", "115", "迅雷", "xunlei", "光鸭", "guangya", "天翼", "189", "tianyi", "移动", "139", "yidong", "123", "pan123", "pikpak", "cookie", "token", "扫码", "一键同步"], action: .openConfigCenter(nil)),
        SettingsSearchEntry(title: "夸克网盘账号授权", subtitle: "网页登录 / 二维码扫码 / Cookie 验证", category: .netdisk, keywords: ["夸克", "夸父", "quark"], action: .openConfigCenter(.quark)),
        SettingsSearchEntry(title: "UC 网盘账号授权", subtitle: "网页登录 / 二维码扫码 / Cookie 保存", category: .netdisk, keywords: ["uc", "优汐"], action: .openConfigCenter(.uc)),
        SettingsSearchEntry(title: "阿里云盘账号授权", subtitle: "网页登录 / 二维码扫码 / Refresh Token", category: .netdisk, keywords: ["阿里", "阿狸", "alipan", "aliyundrive"], action: .openConfigCenter(.ali)),
        SettingsSearchEntry(title: "百度网盘账号授权", subtitle: "网页登录 / 二维码扫码 / BDUSS", category: .netdisk, keywords: ["百度", "嘟嘟", "baidu"], action: .openConfigCenter(.baidu)),
        SettingsSearchEntry(title: "115 网盘账号授权", subtitle: "网页登录 / 扫码 / UID CID SEID", category: .netdisk, keywords: ["115", "drive115"], action: .openConfigCenter(.drive115)),
        SettingsSearchEntry(title: "迅雷云盘账号授权", subtitle: "网页登录 / 自动捕获 Cookie 与 Token", category: .netdisk, keywords: ["迅雷", "xunlei", "thunder", "xl"], action: .openConfigCenter(.xunlei)),
        SettingsSearchEntry(title: "光鸭网盘账号授权", subtitle: "网页登录 / 自动捕获 Cookie 与 Token", category: .netdisk, keywords: ["光鸭", "guangya", "gy"], action: .openConfigCenter(.guangya)),
        SettingsSearchEntry(title: "天翼云盘账号授权", subtitle: "网页登录 / 189 会话 Cookie 捕获", category: .netdisk, keywords: ["天翼", "189", "tianyi", "cloud189"], action: .openConfigCenter(.tianyi)),
        SettingsSearchEntry(title: "移动云盘账号授权", subtitle: "网页登录 / 139 彩云 Cookie 捕获", category: .netdisk, keywords: ["移动", "139", "yidong", "caiyun", "和彩云"], action: .openConfigCenter(.yidong)),
        SettingsSearchEntry(title: "123 云盘账号授权", subtitle: "网页登录 / authorToken 与 Cookie 保存", category: .netdisk, keywords: ["123", "123pan", "pan123", "123云盘"], action: .openConfigCenter(.pan123)),
        SettingsSearchEntry(title: "PikPak 账号授权", subtitle: "网页登录 / 自动捕获 OAuth Token 与 Cookie", category: .netdisk, keywords: ["pikpak", "mypikpak", "pp"], action: .openConfigCenter(.pikpak)),
        SettingsSearchEntry(title: "网盘线路优先级排序", subtitle: "调整 11 大网盘与普通直链的默认优先顺序", category: .netdisk, keywords: ["网盘", "排序", "优先级", "线路", "priority", "11大网盘"], action: .openDrivePriority),

        // 2. 播放与弹幕
        SettingsSearchEntry(title: "全屏播放双击手势自定义", subtitle: "自定义左区、中区、右区双击快捷操作", category: .playback, keywords: ["双击手势", "左区双击", "中区双击", "右区双击", "快进", "快退", "双击", "手势", "doubletap"], action: .categoryOnly),
        SettingsSearchEntry(title: "自定义播放器工具栏", subtitle: "14 项播放器底栏按钮拖拽排序与增减", category: .playback, keywords: ["工具栏", "按钮", "播放器", "自定义", "toolbar"], action: .openPlayerToolbar),
        SettingsSearchEntry(title: "播放与解码内核（AVPlayer / libmpv）", subtitle: "切换低功耗硬件解码与全能软硬解内核", category: .playback, keywords: ["播放", "解码", "内核", "avplayer", "mpv", "libmpv"], action: .categoryOnly),
        SettingsSearchEntry(title: "HDR 色调映射 / Anime4K / 人声增强", subtitle: "画质映射、超分着色器与夜间对白增强", category: .playback, keywords: ["hdr", "anime4k", "超分", "人声", "音效", "大缓冲", "256"], action: .categoryOnly),
        SettingsSearchEntry(title: "跳过片头片尾 / 倍速 / 自动连播 / 缓存", subtitle: "片头片尾秒数、常驻时钟、Range Proxy 与去广告", category: .playback, keywords: ["片头", "片尾", "跳过", "倍速", "连播", "时钟", "去广告", "hls", "缓存", "proxy"], action: .categoryOnly),

        SettingsSearchEntry(title: "弹幕与字幕（三轨道与排版）", subtitle: "滚动 / 顶部 / 底部轨道、速度、字号与透明度", category: .danmu, keywords: ["弹幕与字幕", "弹幕", "字幕", "轨道", "速度", "字号", "透明度", "行数", "danmu"], action: .categoryOnly),
        SettingsSearchEntry(title: "弹幕屏蔽词与自定义弹弹服务器", subtitle: "管理关键词 / 正则屏蔽规则与 DandanPlay 服务器", category: .danmu, keywords: ["弹幕", "屏蔽", "正则", "弹弹", "dandan", "服务器"], action: .categoryOnly),

        // 3. 外观与定制
        SettingsSearchEntry(title: "外观与首页定制", subtitle: "深浅外观、网格密度、副标题模式与海报缓存", category: .appearance, keywords: ["外观与首页定制", "外观", "主题", "深色", "浅色", "密度", "副标题", "缓存", "tmdb", "镜像"], action: .categoryOnly),
        SettingsSearchEntry(title: "首页板块开关与顺序", subtitle: "拖动调整我的资源库、继续观看、精选发现与片源更新顺序", category: .appearance, keywords: ["首页", "板块", "排序", "顺序", "精选", "首推", "继续观看", "我的资源库", "资源库", "home"], action: .openHomeSectionsOrder),
        SettingsSearchEntry(title: "首页显示「我的资源库」", subtitle: "关闭后仍可在底部「我的」标签访问已挂载媒体库", category: .appearance, keywords: ["我的资源库", "资源库", "显示", "隐藏", "首页", "板块", "emby", "nas", "网盘"], action: .categoryOnly),

        // 4. 同步、AI 与安全
        SettingsSearchEntry(title: "WebDAV 预设与连通测试", subtitle: "坚果云 / Nextcloud / 群晖 NAS / AList 一键填入与测通", category: .cloudSync, keywords: ["webdav", "云同步", "坚果云", "nextcloud", "群晖", "synology", "alist", "同步"], action: .categoryOnly),
        SettingsSearchEntry(title: "一键导出 / 恢复本地备份（.json）", subtitle: "导出备份文件保存至「文件」/ iCloud / 隔空投送，或从文件一键恢复", category: .cloudSync, keywords: ["导出", "备份", "恢复", "还原", "json", "文件", "export", "backup", "restore"], action: .categoryOnly),
        SettingsSearchEntry(title: "局域网扫码快传与接收码", subtitle: "局域网互传配置二维码、电视/电脑互传", category: .cloudSync, keywords: ["扫码", "快传", "局域网", "二维码", "qr", "lan"], action: .categoryOnly),
        SettingsSearchEntry(title: "AI 观影实验室与连通性测试", subtitle: "Ed25519 口令解锁、13 家模型预设与接口测通", category: .aiLab, keywords: ["ai", "实验室", "口令", "ed25519", "模型", "deepseek", "openai", "claude", "gemini", "语义"], action: .categoryOnly),
        SettingsSearchEntry(title: "隐私空间、自动锁定与 PIN 长度", subtitle: "4/6 位 PBKDF2 PIN、自动锁定时长、面容 ID 与五连击", category: .privacy, keywords: ["隐私", "私密", "pin", "密码", "面容", "指纹", "faceid", "自动锁定", "五连击"], action: .categoryOnly),

        // 5. 关于
        SettingsSearchEntry(title: "软件更新与关于（巨魔 / 轻松签一键更新）", subtitle: "检查新版本、SHA-256 校验下载、导入 TrollStore / 轻松签与一键备份", category: .about, keywords: ["更新", "软件更新", "关于", "版本", "迁移", "trollstore", "巨魔", "轻松签", "esign", "自签", "ipa", "备份", "导出", "about", "update"], action: .categoryOnly),
    ]
}

// MARK: - Apple System Settings Single-Line Category Row Cell

private final class SettingsCategoryCell: UITableViewCell {
    static let reuseIdentifier = "SettingsCategoryCell"

    private let iconBadge = UIView()
    private let badgeDepthLayer = CAGradientLayer()
    private let iconView = UIImageView()
    private let textStack = UIStackView()
    private let titleLabel = UILabel()
    private let searchSubtitleLabel = UILabel()
    private let statusLabel = UILabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        setup()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        badgeDepthLayer.frame = iconBadge.bounds
        CATransaction.commit()
    }

    private func setup() {
        backgroundColor = MarcoColors.cardSurface

        iconBadge.translatesAutoresizingMaskIntoConstraints = false
        iconBadge.applyContinuousCorners(9)
        iconBadge.applyHairlineBorder(color: UIColor.white.withAlphaComponent(0.22))
        badgeDepthLayer.colors = [
            UIColor.white.withAlphaComponent(0.22).cgColor,
            UIColor.clear.cgColor,
            UIColor.black.withAlphaComponent(0.12).cgColor,
        ]
        badgeDepthLayer.locations = [0.0, 0.52, 1.0]
        badgeDepthLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        badgeDepthLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        iconBadge.layer.insertSublayer(badgeDepthLayer, at: 0)
        contentView.addSubview(iconBadge)

        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconBadge.addSubview(iconView)

        textStack.translatesAutoresizingMaskIntoConstraints = false
        textStack.axis = .vertical
        textStack.spacing = 2
        textStack.alignment = .fill
        contentView.addSubview(textStack)

        titleLabel.font = MarcoTypography.body
        titleLabel.textColor = MarcoColors.primaryText
        titleLabel.numberOfLines = 1
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        searchSubtitleLabel.font = MarcoTypography.caption
        searchSubtitleLabel.textColor = MarcoColors.secondaryText
        searchSubtitleLabel.numberOfLines = 1
        searchSubtitleLabel.lineBreakMode = .byTruncatingTail
        searchSubtitleLabel.isHidden = true

        textStack.addArrangedSubview(titleLabel)
        textStack.addArrangedSubview(searchSubtitleLabel)

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = MarcoTypography.monospacedDigits(size: 13, weight: .medium)
        statusLabel.textColor = MarcoColors.secondaryText
        statusLabel.textAlignment = .right
        statusLabel.numberOfLines = 1
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.setContentHuggingPriority(.required, for: .horizontal)
        statusLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        contentView.addSubview(statusLabel)

        let minHeight = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 50)
        minHeight.priority = .defaultHigh

        NSLayoutConstraint.activate([
            minHeight,

            iconBadge.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 14),
            iconBadge.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            iconBadge.widthAnchor.constraint(equalToConstant: 32),
            iconBadge.heightAnchor.constraint(equalToConstant: 32),

            iconView.centerXAnchor.constraint(equalTo: iconBadge.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconBadge.centerYAnchor),

            statusLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -10),
            statusLabel.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: iconBadge.trailingAnchor, constant: 12),
            textStack.trailingAnchor.constraint(lessThanOrEqualTo: statusLabel.leadingAnchor, constant: -10),
            textStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            textStack.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 12),
            textStack.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -12),
        ])
    }

    func configure(
        category: SettingsCategory,
        statusText: String,
        isRegularMaster: Bool,
        isSelectedCategory: Bool
    ) {
        iconBadge.backgroundColor = category.badgeColor
        iconView.image = MarcoSymbols.image(
            category.symbolName,
            pointSize: 16,
            weight: .semibold,
            hierarchicalColor: .white
        )
        titleLabel.text = category.title
        searchSubtitleLabel.text = nil
        searchSubtitleLabel.isHidden = true

        // Single-line authentic Apple System Settings style: concise right-aligned live status.
        statusLabel.text = isRegularMaster ? "" : statusText
        statusLabel.isHidden = isRegularMaster || statusText.isEmpty
        accessoryType = isRegularMaster ? .none : .disclosureIndicator

        if isRegularMaster && isSelectedCategory {
            backgroundColor = MarcoColors.accentTint.withAlphaComponent(0.14)
            titleLabel.textColor = MarcoColors.accentTint
        } else {
            backgroundColor = MarcoColors.cardSurface
            titleLabel.textColor = MarcoColors.primaryText
        }
    }

    func configure(searchHit: SettingsSearchEntry, isRegularMaster: Bool) {
        iconBadge.backgroundColor = searchHit.category.badgeColor
        iconView.image = MarcoSymbols.image(
            searchHit.category.symbolName,
            pointSize: 16,
            weight: .semibold,
            hierarchicalColor: .white
        )
        titleLabel.text = searchHit.title
        searchSubtitleLabel.text = searchHit.subtitle
        searchSubtitleLabel.isHidden = false
        statusLabel.text = searchHit.category.title
        statusLabel.isHidden = isRegularMaster
        backgroundColor = MarcoColors.cardSurface
        titleLabel.textColor = MarcoColors.primaryText
        accessoryType = isRegularMaster ? .none : .disclosureIndicator
    }
}

// MARK: - True iPadOS Master-Detail Split Settings View Controller

/// Authentic iPadOS System Settings experience:
/// - **iPad (`.regular` or `.formSheet` modal with `prefersTwoColumnModalLayout`)**: Permanent left category list
///   (`260pt` in `780×660` formSheet / `280pt` full-width) + hairline divider + right detail pane switching in-place.
/// - **iPhone (`.compact`)**: Clean single-line `.insetGrouped` Apple System Settings list with live right-aligned status.
/// - Live `UISearchController` keyword search across all 10 categories & sub-settings.
public final class SettingsSplitViewController: UIViewController,
    UITableViewDataSource,
    UITableViewDelegate,
    UISearchBarDelegate,
    UISearchResultsUpdating {

    /// Set `true` when presenting inside an iPad `.formSheet` modal (where UIKit reports `.compact` horizontal size class)
    /// so the `780×660` sheet renders its authentic two-column `260pt + 520pt` master-detail layout.
    public var prefersTwoColumnModalLayout: Bool = false {
        didSet {
            if isViewLoaded {
                applyLayoutMode(for: traitCollection)
            }
        }
    }

    private let store: AppStateStore

    private let inlineHeaderView = MarcoInlinePageHeaderView(title: "设置")
    private let inlineSearchBar = UISearchBar()
    private let masterTableView = UITableView(frame: .zero, style: .insetGrouped)
    private let verticalDivider = UIView()
    private let detailContainerView = UIView()
    private let detailNavController = UINavigationController()
    private let searchController = UISearchController(searchResultsController: nil)

    private var selectedCategory: SettingsCategory = .sources
    private var defaultHeaderConstraints: [NSLayoutConstraint] = []
    private var duoHeaderConstraints: [NSLayoutConstraint] = []
    private var duoHeaderCenterYConstraint: NSLayoutConstraint?
    private var duoHeaderHeightConstraint: NSLayoutConstraint?
    private var duoHeaderLeadingConstraint: NSLayoutConstraint?
    private var duoHeaderTrailingConstraint: NSLayoutConstraint?
    private var duoSearchTopConstraint: NSLayoutConstraint?
    private var duoSearchLeadingConstraint: NSLayoutConstraint?
    private var duoSearchTrailingConstraint: NSLayoutConstraint?
    private var compactConstraints: [NSLayoutConstraint] = []
    private var regularConstraints: [NSLayoutConstraint] = []
    private var duoSingleColumnConstraints: [NSLayoutConstraint] = []
    private var duoSingleMasterLeadingConstraint: NSLayoutConstraint?
    private var duoSingleMasterTrailingConstraint: NSLayoutConstraint?
    private var duoTabletopConstraints: [NSLayoutConstraint] = []
    private var duoTabletopMasterBottomConstraint: NSLayoutConstraint?
    private var duoTabletopDetailTopConstraint: NSLayoutConstraint?
    private var duoBookConstraints: [NSLayoutConstraint] = []
    private var duoBookMasterLeadingConstraint: NSLayoutConstraint?
    private var duoBookMasterWidthConstraint: NSLayoutConstraint?
    private var duoBookDetailTopConstraint: NSLayoutConstraint?
    private var duoBookDetailLeadingConstraint: NSLayoutConstraint?
    private var duoBookDetailTrailingConstraint: NSLayoutConstraint?
    private var duoInnerLandscapeConstraints: [NSLayoutConstraint] = []
    private var duoInnerMasterLeadingConstraint: NSLayoutConstraint?
    private var duoInnerMasterWidthConstraint: NSLayoutConstraint?
    private var duoInnerDetailTopConstraint: NSLayoutConstraint?
    private var duoInnerDividerTopConstraint: NSLayoutConstraint?
    private var duoInnerDetailTrailingConstraint: NSLayoutConstraint?
    private var masterWidthConstraint: NSLayoutConstraint?
    private var isRegularSplitActive: Bool?
    private var activeSettingsLayoutModeKey: String = ""
    private var isDuoTabletopSplitActive: Bool = false
    private var isDuoBookSplitActive: Bool = false
    private var postureObserver: NSObjectProtocol?

    private var searchQuery: String = ""
    private var filteredSearchHits: [SettingsSearchEntry] = []
    private var needsStateRefreshWhenVisible = false
    private var lastPrivacyBannerWidth: CGFloat = 0

    private func visibleGroupedSections() -> [(title: String, items: [SettingsCategory])] {
        let unlocked = store.isPrivacySpaceUnlocked
        return SettingsCategory.groupedSections.map { group in
            if unlocked {
                return group
            }
            return (
                title: group.title,
                items: group.items.filter { $0 != .privacy }
            )
        }
    }

    public var pageTitleTopViewForTesting: UIView {
        inlineHeaderView.isHidden ? view : inlineHeaderView.titleLabelForTesting
    }

    public var inlineHeaderFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return inlineHeaderView.frame
    }

    public var inlineSearchBarFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return inlineSearchBar.frame
    }

    public var settingsGroupCountForTesting: Int {
        visibleGroupedSections().count
    }

    public var settingsGroupTitlesForTesting: [String] {
        visibleGroupedSections().map(\.title)
    }

    public var isDuoTabletopSplitActiveForTesting: Bool {
        isDuoTabletopSplitActive
    }

    public var isDuoBookSplitActiveForTesting: Bool {
        isDuoBookSplitActive
    }

    public var masterTableFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return masterTableView.frame
    }

    public var detailContainerFrameForTesting: CGRect {
        view.layoutIfNeeded()
        return detailContainerView.frame
    }

    public init(store: AppStateStore = .shared) {
        self.store = store
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let observer = postureObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        NotificationCenter.default.removeObserver(self)
    }

    public override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "设置"
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = MarcoColors.canvasBackground

        setupSearchController()
        setupViews()
        if #available(iOS 15.0, *) {
            setContentScrollView(masterTableView, for: .all)
        }
        applyLayoutMode(for: traitCollection)
        updatePrivacyHeaderBanner(force: true)
        observeStatusUpdates()
    }

    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        applyLayoutMode(for: traitCollection)
        if !store.isPrivacySpaceUnlocked && selectedCategory == .privacy {
            selectedCategory = .sources
            if isRegularSplitActive == true,
               detailNavController.viewControllers.contains(where: { $0 is PrivacySpaceSettingsViewController })
            {
                showDetailInPlace(for: selectedCategory)
            }
        }
        updatePrivacyHeaderBanner(force: true)
        let shouldRebuildSearch = needsStateRefreshWhenVisible && isSearching
        needsStateRefreshWhenVisible = false
        if shouldRebuildSearch {
            applySearchQuery(searchQuery, forceReload: true)
        } else {
            masterTableView.reloadData()
        }
    }

    public override func updateViewConstraints() {
        MarcoFormFactorPostureCoordinator.shared.touchReservedRegionsForUIKitTracking(on: view)
        super.updateViewConstraints()
    }

    public override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        applyLayoutMode(for: traitCollection)
        if isRegularSplitActive == true && !isDuoTabletopSplitActive && !isDuoBookSplitActive {
            let w = view.bounds.width
            if w > 0 {
                let targetMaster: CGFloat = (w >= 720 && w <= 860)
                    ? 260
                    : (w > 860 ? 280 : max(240, floor(w * 0.35)))
                if masterWidthConstraint?.constant != targetMaster {
                    masterWidthConstraint?.constant = targetMaster
                }
            }
        }
        let tableW = masterTableView.bounds.width
        if store.isPrivacySpaceUnlocked && !isSearching && tableW > 0 && abs(tableW - lastPrivacyBannerWidth) > 0.5 {
            updatePrivacyHeaderBanner(force: false)
        }
    }

    public override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        applyLayoutMode(for: traitCollection)
    }

    public override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard isViewLoaded else { return }
        if previousTraitCollection?.horizontalSizeClass != traitCollection.horizontalSizeClass
            || previousTraitCollection?.verticalSizeClass != traitCollection.verticalSizeClass
        {
            applyLayoutMode(for: traitCollection)
        }
    }

    public override func willTransition(
        to newCollection: UITraitCollection,
        with coordinator: UIViewControllerTransitionCoordinator
    ) {
        super.willTransition(to: newCollection, with: coordinator)
        guard isViewLoaded else { return }
        coordinator.animate(alongsideTransition: nil) { [weak self] _ in
            guard let self = self, self.isViewLoaded else { return }
            self.applyLayoutMode(for: newCollection)
        }
    }

    private func observeStatusUpdates() {
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(handleLiveStatusChanged), name: .marcoStateDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handlePrivacyDidChange), name: .marcoPrivacyDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleLiveStatusChanged), name: .marcoThemeDidChange, object: nil)
        nc.addObserver(self, selector: #selector(handleLiveStatusChanged), name: MarcoThemeManager.didChangeThemeNotification, object: nil)
        postureObserver = nc.addObserver(
            forName: .marcoDevicePostureDidChange,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.isViewLoaded else { return }
                self.applyLayoutMode(for: self.traitCollection)
            }
        }
    }

    @objc private func handleLiveStatusChanged() {
        guard viewIfLoaded?.window != nil else {
            needsStateRefreshWhenVisible = true
            return
        }
        needsStateRefreshWhenVisible = false
        masterTableView.reloadData()
    }

    @objc private func handlePrivacyDidChange() {
        needsStateRefreshWhenVisible = false
        let unlocked = store.isPrivacySpaceUnlocked
        if !unlocked {
            if selectedCategory == .privacy {
                selectedCategory = .sources
            }
            if let nav = navigationController,
               let privacyIdx = nav.viewControllers.firstIndex(where: { $0 is PrivacySpaceSettingsViewController })
            {
                let targetVC = privacyIdx > 0 ? nav.viewControllers[privacyIdx - 1] : self
                nav.popToViewController(targetVC, animated: true)
            }
        }
        guard isViewLoaded else { return }
        if isRegularSplitActive == true {
            let showingPrivacyVC = detailNavController.viewControllers.contains(where: { $0 is PrivacySpaceSettingsViewController })
            let shouldRefreshDetail: Bool = {
                if !unlocked && showingPrivacyVC { return true }
                guard detailNavController.viewControllers.count <= 1 else { return false }
                switch selectedCategory {
                case .sources, .netdisk, .mediaLibrary, .playback, .danmu, .appearance, .privacy:
                    return true
                case .cloudSync, .aiLab, .about:
                    return false
                }
            }()
            if shouldRefreshDetail {
                showDetailInPlace(for: selectedCategory)
            }
        }
        updatePrivacyHeaderBanner(force: true)
        if isSearching {
            applySearchQuery(searchQuery, forceReload: true)
        } else {
            masterTableView.reloadData()
        }
    }

    @objc private func importOuterSettingsTapped(_ sender: UIButton) {
        MarcoHaptics.selection()
        store.presentImportOuterSettingsSheet(from: self, sourceView: sender) { [weak self] _ in
            guard let self = self else { return }
            self.masterTableView.reloadData()
            if self.isRegularSplitActive == true, self.detailNavController.viewControllers.count <= 1 {
                self.showDetailInPlace(for: self.selectedCategory)
            }
        }
    }

    private func updatePrivacyHeaderBanner(force: Bool) {
        guard store.isPrivacySpaceUnlocked && !isSearching else {
            if masterTableView.tableHeaderView != nil {
                masterTableView.tableHeaderView = nil
            }
            lastPrivacyBannerWidth = 0
            return
        }
        let targetWidth = max(masterTableView.bounds.width, isRegularSplitActive == true ? 260 : 320)
        if !force && masterTableView.tableHeaderView != nil && abs(targetWidth - lastPrivacyBannerWidth) <= 0.5 {
            return
        }
        lastPrivacyBannerWidth = targetWidth

        let sideInset: CGFloat = (isRegularSplitActive == true) ? 12 : 16
        let wrapper = UIView(frame: CGRect(x: 0, y: 0, width: targetWidth, height: 112))
        wrapper.backgroundColor = .clear

        let card = UIView()
        card.translatesAutoresizingMaskIntoConstraints = false
        card.backgroundColor = MarcoColors.ratingGold.withAlphaComponent(0.12)
        card.applyContinuousCorners(MarcoRadii.card)
        card.applyHairlineBorder(color: MarcoColors.ratingGold.withAlphaComponent(0.45))
        wrapper.addSubview(card)

        let iconView = UIImageView(image: MarcoSymbols.image(
            "lock.shield.fill",
            pointSize: 16,
            weight: .semibold,
            hierarchicalColor: MarcoColors.ratingGold
        ))
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentMode = .scaleAspectFit
        iconView.setContentHuggingPriority(.required, for: .horizontal)

        let titleLabel = UILabel()
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.text = "隐私空间独立配置模式"
        titleLabel.font = MarcoTypography.cardTitle
        titleLabel.textColor = MarcoColors.ratingGold
        titleLabel.numberOfLines = 1
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.82

        let subtitleLabel = UILabel()
        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.text = "外观、首页、播放、弹幕、网盘与片源均与外部隔离，可一键深拷贝外部配置。"
        subtitleLabel.font = MarcoTypography.caption
        subtitleLabel.textColor = MarcoColors.secondaryText
        subtitleLabel.numberOfLines = 0

        let importBtn = UIButton(type: .system)
        importBtn.translatesAutoresizingMaskIntoConstraints = false
        importBtn.accessibilityIdentifier = "marco.privacy.import_outer_settings_button"
        importBtn.setTitle(" 一键读取外部空间设置", for: .normal)
        importBtn.setTitleColor(.black, for: .normal)
        importBtn.tintColor = .black
        importBtn.titleLabel?.font = UIFont.systemFont(ofSize: 13, weight: .semibold)
        importBtn.titleLabel?.numberOfLines = 1
        importBtn.titleLabel?.adjustsFontSizeToFitWidth = true
        importBtn.titleLabel?.minimumScaleFactor = 0.80
        importBtn.setImage(
            MarcoSymbols.image("square.and.arrow.down", pointSize: 13, weight: .semibold, hierarchicalColor: .black),
            for: .normal
        )
        importBtn.backgroundColor = MarcoColors.ratingGold
        importBtn.applyContinuousCorners(10)
        importBtn.contentEdgeInsets = UIEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)
        importBtn.addTarget(self, action: #selector(importOuterSettingsTapped(_:)), for: .touchUpInside)

        card.addSubview(iconView)
        card.addSubview(titleLabel)
        card.addSubview(subtitleLabel)
        card.addSubview(importBtn)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: wrapper.topAnchor, constant: 8),
            card.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: sideInset),
            card.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -sideInset),
            card.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor, constant: -2),

            iconView.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            iconView.topAnchor.constraint(equalTo: card.topAnchor, constant: 11),
            iconView.widthAnchor.constraint(equalToConstant: 18),
            iconView.heightAnchor.constraint(equalToConstant: 18),

            titleLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 6),
            titleLabel.centerYAnchor.constraint(equalTo: iconView.centerYAnchor),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 4),
            subtitleLabel.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            subtitleLabel.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),

            importBtn.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 10),
            importBtn.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 12),
            importBtn.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -12),
            importBtn.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -11),
            importBtn.heightAnchor.constraint(equalToConstant: 36),
        ])

        let fitted = wrapper.systemLayoutSizeFitting(
            CGSize(width: targetWidth, height: UIView.layoutFittingCompressedSize.height),
            withHorizontalFittingPriority: .required,
            verticalFittingPriority: .fittingSizeLevel
        )
        wrapper.frame = CGRect(x: 0, y: 0, width: targetWidth, height: ceil(fitted.height))
        masterTableView.tableHeaderView = wrapper
    }

    private func setupSearchController() {
        searchController.searchResultsUpdater = self
        searchController.obscuresBackgroundDuringPresentation = false
        searchController.hidesNavigationBarDuringPresentation = false
        searchController.searchBar.placeholder = "搜索设置项（如：弹幕、夸克、WebDAV、首页、工具栏）"
        navigationItem.hidesSearchBarWhenScrolling = false
        definesPresentationContext = true
    }

    private func setupViews() {
        inlineHeaderView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(inlineHeaderView)

        inlineSearchBar.translatesAutoresizingMaskIntoConstraints = false
        inlineSearchBar.searchBarStyle = .minimal
        inlineSearchBar.placeholder = "搜索设置项（双击手势 / 弹幕 / 网盘 / WebDAV）"
        inlineSearchBar.returnKeyType = .search
        inlineSearchBar.delegate = self
        inlineSearchBar.searchTextField.backgroundColor = MarcoColors.subtleFill
        inlineSearchBar.searchTextField.layer.cornerRadius = 11
        inlineSearchBar.searchTextField.layer.cornerCurve = .continuous
        inlineSearchBar.searchTextField.clipsToBounds = true
        view.addSubview(inlineSearchBar)

        masterTableView.translatesAutoresizingMaskIntoConstraints = false
        masterTableView.backgroundColor = MarcoColors.canvasBackground
        masterTableView.keyboardDismissMode = .onDrag
        masterTableView.rowHeight = UITableView.automaticDimension
        masterTableView.estimatedRowHeight = 52
        masterTableView.tableHeaderView = nil
        masterTableView.contentInset.bottom = 28
        masterTableView.verticalScrollIndicatorInsets.bottom = 28
        masterTableView.clipsToBounds = true
        masterTableView.dataSource = self
        masterTableView.delegate = self
        masterTableView.register(SettingsCategoryCell.self, forCellReuseIdentifier: SettingsCategoryCell.reuseIdentifier)
        view.addSubview(masterTableView)

        verticalDivider.translatesAutoresizingMaskIntoConstraints = false
        verticalDivider.backgroundColor = MarcoColors.separator
        view.addSubview(verticalDivider)

        detailContainerView.translatesAutoresizingMaskIntoConstraints = false
        detailContainerView.backgroundColor = MarcoColors.canvasBackground
        detailContainerView.clipsToBounds = true
        view.addSubview(detailContainerView)

        addChild(detailNavController)
        detailNavController.view.translatesAutoresizingMaskIntoConstraints = false
        detailNavController.navigationBar.prefersLargeTitles = false
        detailNavController.navigationBar.tintColor = MarcoColors.accentTint
        MarcoInteractivePopCoordinator.install(on: detailNavController)
        detailContainerView.addSubview(detailNavController.view)
        NSLayoutConstraint.activate([
            detailNavController.view.topAnchor.constraint(equalTo: detailContainerView.topAnchor),
            detailNavController.view.leadingAnchor.constraint(equalTo: detailContainerView.leadingAnchor),
            detailNavController.view.trailingAnchor.constraint(equalTo: detailContainerView.trailingAnchor),
            detailNavController.view.bottomAnchor.constraint(equalTo: detailContainerView.bottomAnchor),
        ])
        detailNavController.didMove(toParent: self)

        let guide = view.safeAreaLayoutGuide
        let pixelW = 1.0 / max(UIScreen.main.scale, 1.0)

        defaultHeaderConstraints = [
            inlineHeaderView.topAnchor.constraint(equalTo: guide.topAnchor, constant: 6),
            inlineHeaderView.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 16),
            inlineHeaderView.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -16),

            inlineSearchBar.topAnchor.constraint(equalTo: inlineHeaderView.bottomAnchor, constant: 10),
            inlineSearchBar.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: 12),
            inlineSearchBar.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -12),
        ]

        let duoCY = inlineHeaderView.centerYAnchor.constraint(equalTo: view.topAnchor, constant: 48.0)
        let duoHeaderH = inlineHeaderView.heightAnchor.constraint(equalToConstant: 44.0)
        duoHeaderH.priority = UILayoutPriority(999)
        let duoLead = inlineHeaderView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20.0)
        let duoTrail = inlineHeaderView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -116.0)
        let duoSearchTop = inlineSearchBar.topAnchor.constraint(equalTo: view.topAnchor, constant: 76.0)
        let duoSearchLead = inlineSearchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12.0)
        let duoSearchTrail = inlineSearchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -100.0)
        duoHeaderCenterYConstraint = duoCY
        duoHeaderHeightConstraint = duoHeaderH
        duoHeaderLeadingConstraint = duoLead
        duoHeaderTrailingConstraint = duoTrail
        duoSearchTopConstraint = duoSearchTop
        duoSearchLeadingConstraint = duoSearchLead
        duoSearchTrailingConstraint = duoSearchTrail
        duoHeaderConstraints = [
            duoCY,
            duoHeaderH,
            duoLead,
            duoTrail,
            duoSearchTop,
            duoSearchLead,
            duoSearchTrail,
        ]

        NSLayoutConstraint.activate(defaultHeaderConstraints + [
            inlineSearchBar.heightAnchor.constraint(equalToConstant: 38),
        ])

        compactConstraints = [
            masterTableView.topAnchor.constraint(equalTo: inlineSearchBar.bottomAnchor, constant: 4),
            masterTableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            masterTableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            masterTableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]

        let masterWidth = masterTableView.widthAnchor.constraint(equalToConstant: 260)
        masterWidthConstraint = masterWidth

        regularConstraints = [
            masterTableView.topAnchor.constraint(equalTo: guide.topAnchor),
            masterTableView.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
            masterWidth,
            masterTableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            verticalDivider.topAnchor.constraint(equalTo: guide.topAnchor),
            verticalDivider.leadingAnchor.constraint(equalTo: masterTableView.trailingAnchor),
            verticalDivider.widthAnchor.constraint(equalToConstant: pixelW),
            verticalDivider.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            detailContainerView.topAnchor.constraint(equalTo: guide.topAnchor),
            detailContainerView.leadingAnchor.constraint(equalTo: verticalDivider.trailingAnchor),
            detailContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            detailContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]

        // V22 Duo Single-Column (Outer Portrait, Outer Landscape, Inner Portrait)
        let singleLead = masterTableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let singleTrail = masterTableView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        duoSingleMasterLeadingConstraint = singleLead
        duoSingleMasterTrailingConstraint = singleTrail
        duoSingleColumnConstraints = [
            masterTableView.topAnchor.constraint(equalTo: inlineSearchBar.bottomAnchor, constant: 4),
            singleLead,
            singleTrail,
            masterTableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]

        // V22 Duo Tabletop (Horizontal crease y=455..495pt: upper categories <= 455pt, empty 40pt crease, lower detail >= 495pt)
        let tabletopMasterBottom = masterTableView.bottomAnchor.constraint(equalTo: view.topAnchor, constant: 455.0)
        let tabletopDetailTop = detailContainerView.topAnchor.constraint(equalTo: view.topAnchor, constant: 495.0)
        duoTabletopMasterBottomConstraint = tabletopMasterBottom
        duoTabletopDetailTopConstraint = tabletopDetailTop
        duoTabletopConstraints = [
            masterTableView.topAnchor.constraint(equalTo: inlineSearchBar.bottomAnchor, constant: 4),
            masterTableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            masterTableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabletopMasterBottom,

            tabletopDetailTop,
            detailContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            detailContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            detailContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]

        // V22/V26 Duo Book (Vertical crease x=455..495pt: left 0..455pt categories, empty 40pt crease, right detail top >= 76pt clearing status bar & camera)
        let bookMasterLead = masterTableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let bookMasterW = masterTableView.widthAnchor.constraint(equalToConstant: 455.0)
        let bookDetailTop = detailContainerView.topAnchor.constraint(equalTo: view.topAnchor, constant: 76.0)
        let bookDetailLead = detailContainerView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 495.0)
        let bookDetailTrail = detailContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -84.0)
        duoBookMasterLeadingConstraint = bookMasterLead
        duoBookMasterWidthConstraint = bookMasterW
        duoBookDetailTopConstraint = bookDetailTop
        duoBookDetailLeadingConstraint = bookDetailLead
        duoBookDetailTrailingConstraint = bookDetailTrail
        duoBookConstraints = [
            masterTableView.topAnchor.constraint(equalTo: inlineSearchBar.bottomAnchor, constant: 4),
            bookMasterLead,
            bookMasterW,
            masterTableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            bookDetailTop,
            bookDetailLead,
            bookDetailTrail,
            detailContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]

        // V22/V26 Duo Inner Landscape (Two-column master-detail with dock clearance, right pane top >= 76pt clearing status/camera band)
        let innerMasterLead = masterTableView.leadingAnchor.constraint(equalTo: view.leadingAnchor)
        let innerMasterW = masterTableView.widthAnchor.constraint(equalToConstant: 290.0)
        let innerDividerTop = verticalDivider.topAnchor.constraint(equalTo: view.topAnchor, constant: 76.0)
        let innerDetailTop = detailContainerView.topAnchor.constraint(equalTo: view.topAnchor, constant: 76.0)
        let innerDetailTrail = detailContainerView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -84.0)
        duoInnerMasterLeadingConstraint = innerMasterLead
        duoInnerMasterWidthConstraint = innerMasterW
        duoInnerDividerTopConstraint = innerDividerTop
        duoInnerDetailTopConstraint = innerDetailTop
        duoInnerDetailTrailingConstraint = innerDetailTrail
        duoInnerLandscapeConstraints = [
            masterTableView.topAnchor.constraint(equalTo: inlineSearchBar.bottomAnchor, constant: 4),
            innerMasterLead,
            innerMasterW,
            masterTableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            innerDividerTop,
            verticalDivider.leadingAnchor.constraint(equalTo: masterTableView.trailingAnchor),
            verticalDivider.widthAnchor.constraint(equalToConstant: pixelW),
            verticalDivider.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            innerDetailTop,
            detailContainerView.leadingAnchor.constraint(equalTo: verticalDivider.trailingAnchor),
            innerDetailTrail,
            detailContainerView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ]
    }

    private func shouldUseTwoColumnLayout(for traits: UITraitCollection) -> Bool {
        prefersTwoColumnModalLayout
            || traits.horizontalSizeClass == .regular
            || (traits.userInterfaceIdiom == .pad && view.bounds.width >= 600)
    }

    private func deactivateAllLayoutConstraintGroups() {
        NSLayoutConstraint.deactivate(compactConstraints)
        NSLayoutConstraint.deactivate(regularConstraints)
        NSLayoutConstraint.deactivate(duoSingleColumnConstraints)
        NSLayoutConstraint.deactivate(duoTabletopConstraints)
        NSLayoutConstraint.deactivate(duoBookConstraints)
        NSLayoutConstraint.deactivate(duoInnerLandscapeConstraints)
    }

    private func applyLayoutMode(for traits: UITraitCollection) {
        let snapshot = MarcoFormFactorPostureCoordinator.shared.snapshot(for: self)
        let isDuoManaged = !prefersTwoColumnModalLayout && snapshot.isAnyDuoPosture

        if isDuoManaged {
            let physSafeLeft = view.window?.safeAreaInsets.left ?? view.safeAreaInsets.left
            let physSafeRight = view.window?.safeAreaInsets.right ?? view.safeAreaInsets.right
            let dockBand = CGFloat(DuoPostureLayoutMath.defaultVerticalDockPhysicalBandWidth)
            let totalW = snapshot.bounds.width > 1 ? snapshot.bounds.width : max(view.bounds.width, 1.0)
            let headerGeo = snapshot.statusHeaderGeometry
            let row1CenterY = headerGeo.rowCenterY > 0 ? CGFloat(headerGeo.rowCenterY) : (snapshot.topRowCenterY > 0 ? snapshot.topRowCenterY : 48.0)
            let searchTopY = max(CGFloat(headerGeo.contentBelowStatusMinY), row1CenterY + 22.0)

            NSLayoutConstraint.deactivate(defaultHeaderConstraints)
            NSLayoutConstraint.activate(duoHeaderConstraints)
            duoHeaderCenterYConstraint?.constant = row1CenterY
            duoHeaderHeightConstraint?.constant = 44.0
            duoSearchTopConstraint?.constant = searchTopY
            inlineHeaderView.isHidden = false
            inlineSearchBar.isHidden = false
            navigationItem.searchController = nil
            inlineSearchBar.text = searchQuery

            let modeKey: String
            let wantSplit: Bool

            if snapshot.isDuoTabletop {
                modeKey = "duo_tabletop"
                wantSplit = true
                isDuoTabletopSplitActive = true
                isDuoBookSplitActive = false

                let leadAvoid = max(20.0, CGFloat(headerGeo.topRowLeadingAvoidance))
                let trailAvoid = max(20.0, CGFloat(headerGeo.topRowTrailingAvoidance))
                duoHeaderLeadingConstraint?.constant = leadAvoid
                duoHeaderTrailingConstraint?.constant = -trailAvoid
                duoSearchLeadingConstraint?.constant = 16.0
                duoSearchTrailingConstraint?.constant = -16.0

                let topMaxY = snapshot.topCinemaPaneRect.maxY > 1 ? snapshot.topCinemaPaneRect.maxY : 455.0
                let bottomMinY = snapshot.bottomDeckPaneRect.minY > 1 ? snapshot.bottomDeckPaneRect.minY : 495.0
                duoTabletopMasterBottomConstraint?.constant = topMaxY
                duoTabletopDetailTopConstraint?.constant = bottomMinY

                if activeSettingsLayoutModeKey != modeKey {
                    deactivateAllLayoutConstraintGroups()
                    NSLayoutConstraint.activate(duoTabletopConstraints)
                }
                masterTableView.insetsContentViewsToSafeArea = false
                masterTableView.contentInset.bottom = 12.0
                masterTableView.verticalScrollIndicatorInsets.bottom = 12.0
                detailNavController.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: 0, bottom: 76.0, right: 0)
                verticalDivider.isHidden = true
                detailContainerView.isHidden = false
            } else if snapshot.isDuoBook {
                modeKey = "duo_book"
                wantSplit = true
                isDuoTabletopSplitActive = false
                isDuoBookSplitActive = true

                let leadRect = snapshot.leadingPaneRect
                let trailRect = snapshot.trailingPaneRect
                let leftTrailingInset = max(16.0, totalW - leadRect.maxX + 12.0)
                let leftLeadInset = max(16.0, leadRect.minX + 16.0)
                let rightDetailTop = max(searchTopY, 76.0)

                duoHeaderLeadingConstraint?.constant = leftLeadInset
                duoHeaderTrailingConstraint?.constant = -leftTrailingInset
                duoSearchLeadingConstraint?.constant = max(12.0, leadRect.minX + 12.0)
                duoSearchTrailingConstraint?.constant = -leftTrailingInset

                duoBookMasterLeadingConstraint?.constant = leadRect.minX
                duoBookMasterWidthConstraint?.constant = max(220.0, leadRect.width)
                duoBookDetailTopConstraint?.constant = rightDetailTop
                duoBookDetailLeadingConstraint?.constant = trailRect.minX
                let rightDockClear = max(0.0, totalW - trailRect.maxX)
                duoBookDetailTrailingConstraint?.constant = -rightDockClear

                if activeSettingsLayoutModeKey != modeKey {
                    deactivateAllLayoutConstraintGroups()
                    NSLayoutConstraint.activate(duoBookConstraints)
                }
                masterTableView.insetsContentViewsToSafeArea = false
                masterTableView.contentInset.bottom = 24.0
                masterTableView.verticalScrollIndicatorInsets.bottom = 24.0
                detailNavController.additionalSafeAreaInsets = .zero
                verticalDivider.isHidden = true
                detailContainerView.isHidden = false
            } else if snapshot.isDuoInnerLandscape {
                modeKey = "duo_inner_landscape"
                wantSplit = true
                isDuoTabletopSplitActive = false
                isDuoBookSplitActive = false

                let isLeadingDock = snapshot.verticalBarEdge == .leading
                let dockLeftBand: CGFloat = isLeadingDock ? max(physSafeLeft, dockBand) : 0.0
                let dockRightBand: CGFloat = isLeadingDock ? 0.0 : max(physSafeRight, dockBand)
                let masterW: CGFloat = min(310.0, max(250.0, floor((totalW - dockLeftBand - dockRightBand) * 0.34)))
                let rightDetailTop = max(searchTopY, 76.0)

                let headerLead = max(20.0, CGFloat(headerGeo.topRowLeadingAvoidance))
                let masterRightInset = max(16.0, totalW - (dockLeftBand + masterW) + 12.0)
                duoHeaderLeadingConstraint?.constant = headerLead
                duoHeaderTrailingConstraint?.constant = -masterRightInset
                duoSearchLeadingConstraint?.constant = isLeadingDock ? (dockLeftBand + 12.0) : 12.0
                duoSearchTrailingConstraint?.constant = -masterRightInset

                duoInnerMasterLeadingConstraint?.constant = dockLeftBand
                duoInnerMasterWidthConstraint?.constant = masterW
                duoInnerDividerTopConstraint?.constant = rightDetailTop
                duoInnerDetailTopConstraint?.constant = rightDetailTop
                duoInnerDetailTrailingConstraint?.constant = -dockRightBand

                if activeSettingsLayoutModeKey != modeKey {
                    deactivateAllLayoutConstraintGroups()
                    NSLayoutConstraint.activate(duoInnerLandscapeConstraints)
                }
                masterTableView.insetsContentViewsToSafeArea = false
                masterTableView.contentInset.bottom = 24.0
                masterTableView.verticalScrollIndicatorInsets.bottom = 24.0
                detailNavController.additionalSafeAreaInsets = .zero
                verticalDivider.isHidden = false
                detailContainerView.isHidden = false
            } else {
                // Outer Portrait (`.duoOuterCompact`), Outer Landscape (`.duoOuterLandscape`), Inner Portrait (`.duoInnerPortrait`)
                modeKey = "duo_single"
                wantSplit = false
                isDuoTabletopSplitActive = false
                isDuoBookSplitActive = false

                let isLeadingDock = snapshot.usesVerticalSideDock && snapshot.verticalBarEdge == .leading
                let isTrailingDock = snapshot.usesVerticalSideDock && snapshot.verticalBarEdge == .trailing
                let dockLeftBand: CGFloat = isLeadingDock ? max(physSafeLeft, dockBand) : 0.0
                let dockRightBand: CGFloat = isTrailingDock ? max(physSafeRight, dockBand) : 0.0

                let headerLead = max(20.0, CGFloat(headerGeo.topRowLeadingAvoidance))
                let headerTrail = max(20.0, CGFloat(headerGeo.topRowTrailingAvoidance))
                duoHeaderLeadingConstraint?.constant = headerLead
                duoHeaderTrailingConstraint?.constant = -headerTrail
                duoSearchLeadingConstraint?.constant = isLeadingDock ? (dockLeftBand + 12.0) : 12.0
                duoSearchTrailingConstraint?.constant = isTrailingDock ? -(dockRightBand + 12.0) : -12.0

                duoSingleMasterLeadingConstraint?.constant = dockLeftBand
                duoSingleMasterTrailingConstraint?.constant = -dockRightBand

                if activeSettingsLayoutModeKey != modeKey {
                    deactivateAllLayoutConstraintGroups()
                    NSLayoutConstraint.activate(duoSingleColumnConstraints)
                }
                masterTableView.insetsContentViewsToSafeArea = false
                let bottomInset: CGFloat = snapshot.usesBottomFloatingDock ? 96.0 : 28.0
                masterTableView.contentInset.bottom = bottomInset
                masterTableView.verticalScrollIndicatorInsets.bottom = bottomInset
                detailNavController.additionalSafeAreaInsets = .zero
                verticalDivider.isHidden = true
                detailContainerView.isHidden = true
            }

            let modeChanged = (activeSettingsLayoutModeKey != modeKey) || (isRegularSplitActive != wantSplit)
            activeSettingsLayoutModeKey = modeKey
            isRegularSplitActive = wantSplit
            if modeChanged {
                if wantSplit {
                    if !store.isPrivacySpaceUnlocked && selectedCategory == .privacy {
                        selectedCategory = .sources
                    }
                    showDetailInPlace(for: selectedCategory)
                }
                updatePrivacyHeaderBanner(force: true)
                masterTableView.reloadData()
            }
            return
        }

        // Standard iPad / compact iPhone / iPad .formSheet behavior (preserved intact).
        let isRegular = shouldUseTwoColumnLayout(for: traits)
        let modeKey = isRegular ? "standard_regular" : "standard_compact"
        guard modeKey != activeSettingsLayoutModeKey || isRegular != isRegularSplitActive else { return }
        activeSettingsLayoutModeKey = modeKey
        isRegularSplitActive = isRegular
        isDuoTabletopSplitActive = false
        isDuoBookSplitActive = false

        NSLayoutConstraint.deactivate(duoHeaderConstraints)
        NSLayoutConstraint.activate(defaultHeaderConstraints)
        deactivateAllLayoutConstraintGroups()
        NSLayoutConstraint.activate(isRegular ? regularConstraints : compactConstraints)
        masterTableView.insetsContentViewsToSafeArea = true
        detailNavController.additionalSafeAreaInsets = .zero

        inlineHeaderView.isHidden = isRegular
        inlineSearchBar.isHidden = isRegular
        navigationItem.searchController = isRegular ? searchController : nil
        if isRegular {
            searchController.searchBar.text = searchQuery
            masterTableView.contentInset.bottom = 16
            masterTableView.verticalScrollIndicatorInsets.bottom = 16
        } else {
            inlineSearchBar.text = searchQuery
            masterTableView.contentInset.bottom = 28
            masterTableView.verticalScrollIndicatorInsets.bottom = 28
        }

        verticalDivider.isHidden = !isRegular
        detailContainerView.isHidden = !isRegular

        if isRegular {
            if !store.isPrivacySpaceUnlocked && selectedCategory == .privacy {
                selectedCategory = .sources
            }
            showDetailInPlace(for: selectedCategory)
            view.setNeedsLayout()
        }
        updatePrivacyHeaderBanner(force: true)
        masterTableView.reloadData()
    }

    private func liveStatusText(for category: SettingsCategory) -> String {
        let prefs = store.storage.preferences()
        switch category {
        case .sources:
            let subCount = store.storage.subscriptions().filter {
                $0.isEffectivelyPrivate == store.isPrivacySpaceUnlocked
            }.count
            return "\(subCount) 个订阅"
        case .netdisk:
            return "已登录 \(store.loggedInNetdiskCount) 个"
        case .mediaLibrary:
            let isPriv = store.isPrivacySpaceUnlocked
            let mediaCount = store.storage.embyAccounts(isPrivate: isPriv).count
                + store.storage.mediaLibraryAccounts(isPrivate: isPriv).count
            return "\(mediaCount) 个媒体库"
        case .playback:
            return prefs.iosEngineMode == .mpv ? "libmpv" : "AVPlayer"
        case .danmu:
            return store.storage.danmuSettings().enabled ? "开启" : "关闭"
        case .cloudSync:
            let cfg = store.storage.loadWebDavConfig()
            if !cfg.isConfigured { return "未配置" }
            return cfg.autoSync ? "自动同步" : "已配置"
        case .aiLab:
            if !store.isAiLabUnlocked { return "未解锁" }
            return store.storage.aiConfig().enabled ? "已开启" : "已解锁"
        case .appearance:
            return MarcoThemeManager.shared.mode.displayTitle
        case .privacy:
            return store.isPrivacySpaceUnlocked ? "已解锁" : "未解锁"
        case .about:
            let ver = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return (ver?.isEmpty == false) ? ver! : "0.8.12"
        }
    }

    // MARK: - Locked Public API

    public func openCategory(_ category: SettingsCategory) {
        let effectiveCategory: SettingsCategory = (category == .privacy && !store.isPrivacySpaceUnlocked)
            ? .sources
            : category
        selectedCategory = effectiveCategory
        guard isViewLoaded else { return }
        if isRegularSplitActive == true {
            showDetailInPlace(for: effectiveCategory)
            masterTableView.reloadData()
        } else {
            let detail = makeDetailController(for: effectiveCategory)
            navigationController?.pushViewController(detail, animated: true)
        }
    }

    /// Backwards-compatible alias forwarding to `openCategory(_:)`.
    public func selectCategory(_ category: SettingsCategory) {
        openCategory(category)
    }

    private func showDetailInPlace(for category: SettingsCategory) {
        let detail = makeDetailController(for: category)
        detailNavController.setViewControllers([detail], animated: false)
    }

    private func makeDetailController(for category: SettingsCategory) -> UIViewController {
        switch category {
        case .sources: return SourcesSettingsViewController(store: store)
        case .netdisk: return NetdiskAccountsSettingsViewController(store: store)
        case .mediaLibrary: return MediaLibrarySettingsViewController(store: store)
        case .playback: return PlaybackSettingsViewController(store: store)
        case .danmu: return DanmuSettingsViewController(store: store)
        case .cloudSync: return CloudSyncAndLanSettingsViewController(store: store)
        case .aiLab: return AiLabSettingsViewController(store: store)
        case .appearance: return AppearanceSettingsViewController(store: store)
        case .privacy: return PrivacySpaceSettingsViewController(store: store)
        case .about: return AboutAndUpdateSettingsViewController(store: store)
        }
    }

    // MARK: - Live Search Updating

    private var isSearching: Bool {
        !searchQuery.isEmpty
    }

    private func applySearchQuery(_ rawText: String, forceReload: Bool = false) {
        let q = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard forceReload || q != searchQuery else { return }
        searchQuery = q
        if q.isEmpty {
            filteredSearchHits = []
        } else {
            let unlocked = store.isPrivacySpaceUnlocked
            filteredSearchHits = SettingsSearchEntry.index.filter {
                (unlocked || $0.category != .privacy) && $0.matches(q)
            }
        }
        updatePrivacyHeaderBanner(force: true)
        masterTableView.reloadData()
    }

    public func updateSearchResults(for searchController: UISearchController) {
        applySearchQuery(searchController.searchBar.text ?? "")
    }

    public func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        applySearchQuery(searchText)
    }

    public func searchBarSearchButtonClicked(_ searchBar: UISearchBar) {
        searchBar.resignFirstResponder()
    }

    public func searchBarCancelButtonClicked(_ searchBar: UISearchBar) {
        searchBar.text = ""
        searchBar.resignFirstResponder()
        applySearchQuery("")
    }

    private func handleSearchHit(_ hit: SettingsSearchEntry) {
        searchController.searchBar.resignFirstResponder()
        inlineSearchBar.resignFirstResponder()
        let isRegular = isRegularSplitActive == true
        let targetNav: UINavigationController? = isRegular ? detailNavController : navigationController

        switch hit.action {
        case .categoryOnly:
            openCategory(hit.category)
        case .openConfigCenter(let provider):
            if isRegular { openCategory(hit.category) }
            let vc = ConfigCenterViewController(store: store, initialDriveFilter: provider)
            targetNav?.pushViewController(vc, animated: true)
        case .openHomeSectionsOrder:
            if isRegular { openCategory(hit.category) }
            let vc = HomeSectionsOrderViewController(store: store)
            targetNav?.pushViewController(vc, animated: true)
        case .openPlayerToolbar:
            if isRegular { openCategory(hit.category) }
            let vc = PlayerToolbarCustomizerViewController(store: store)
            targetNav?.pushViewController(vc, animated: true)
        case .openDrivePriority:
            if isRegular { openCategory(hit.category) }
            IOSDrivePrioritySheetViewController.presentSheet(from: self, store: store)
        case .openAddResourceLibrary:
            if isRegular { openCategory(hit.category) }
            AddResourceLibraryViewController.presentSheet(from: self, store: store)
        }
    }

    // MARK: - UITableViewDataSource & Delegate

    public func numberOfSections(in tableView: UITableView) -> Int {
        isSearching ? 1 : visibleGroupedSections().count
    }

    public func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        if isSearching {
            return filteredSearchHits.isEmpty
                ? "未找到与「\(searchQuery)」匹配的设置项"
                : "搜索结果（\(filteredSearchHits.count) 项）"
        }
        let sections = visibleGroupedSections()
        guard section < sections.count else { return nil }
        return sections[section].title
    }

    public func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        if isSearching {
            return filteredSearchHits.count
        }
        let sections = visibleGroupedSections()
        guard section < sections.count else { return 0 }
        return sections[section].items.count
    }

    public func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(
            withIdentifier: SettingsCategoryCell.reuseIdentifier,
            for: indexPath
        ) as! SettingsCategoryCell
        if isSearching {
            cell.configure(
                searchHit: filteredSearchHits[indexPath.row],
                isRegularMaster: isRegularSplitActive == true
            )
            return cell
        }
        let sections = visibleGroupedSections()
        let category = sections[indexPath.section].items[indexPath.row]
        cell.configure(
            category: category,
            statusText: liveStatusText(for: category),
            isRegularMaster: isRegularSplitActive == true,
            isSelectedCategory: category == selectedCategory
        )
        return cell
    }

    public func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        MarcoHaptics.selection()
        if isSearching {
            guard indexPath.row < filteredSearchHits.count else { return }
            handleSearchHit(filteredSearchHits[indexPath.row])
            return
        }
        let sections = visibleGroupedSections()
        guard indexPath.section < sections.count,
              indexPath.row < sections[indexPath.section].items.count
        else { return }
        let category = sections[indexPath.section].items[indexPath.row]
        openCategory(category)
    }
}
