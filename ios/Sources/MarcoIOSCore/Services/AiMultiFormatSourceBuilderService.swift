// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Foundation

// MARK: - Multi-Format Source Builder Workshop Models

public struct AiSourceWorkshopInputFile: Equatable, Hashable, Sendable {
    public let fileName: String
    public let data: Data

    public init(fileName: String, data: Data) {
        self.fileName = fileName
        self.data = data
    }
}

public enum AiWorkshopCandidateKind: String, Codable, Equatable, Hashable, Sendable {
    case vodSite = "vod_site"
    case pythonScript = "python_script"
    case jsScript = "js_script"
    case drpyRule = "drpy_rule"
    case livePlaylist = "live_playlist"
    case remoteConfigUrl = "remote_config_url"

    public var labelZh: String {
        switch self {
        case .vodSite: return "影视片源"
        case .pythonScript: return "Python 脚本源"
        case .jsScript: return "JS 脚本源"
        case .drpyRule: return "DRPY 规则源"
        case .livePlaylist: return "直播频道列表"
        case .remoteConfigUrl: return "远端配置订阅"
        }
    }
}

public struct AiWorkshopCandidate: Codable, Equatable, Hashable, Identifiable, Sendable {
    public let id: String
    public var name: String
    public var key: String
    public var kind: AiWorkshopCandidateKind
    public var api: String
    public var type: Int
    public var extJson: String
    public var sourceFileName: String
    public var sandboxScriptPath: String?
    public var liveChannels: [LiveChannel]
    public var remoteUrl: String?
    public var selected: Bool

    public init(
        id: String,
        name: String,
        key: String,
        kind: AiWorkshopCandidateKind,
        api: String,
        type: Int,
        extJson: String = "",
        sourceFileName: String = "",
        sandboxScriptPath: String? = nil,
        liveChannels: [LiveChannel] = [],
        remoteUrl: String? = nil,
        selected: Bool = true
    ) {
        self.id = id
        self.name = name
        self.key = key
        self.kind = kind
        self.api = api
        self.type = type
        self.extJson = extJson
        self.sourceFileName = sourceFileName
        self.sandboxScriptPath = sandboxScriptPath
        self.liveChannels = liveChannels
        self.remoteUrl = remoteUrl
        self.selected = selected
    }
}

public struct AiWorkshopProbeOutcome: Codable, Equatable, Hashable, Sendable {
    public let candidateId: String
    public let reachable: Bool
    public let latencyMs: Int
    public let itemCount: Int
    public let statusLabel: String
    public let errorDetail: String?

    public init(
        candidateId: String,
        reachable: Bool,
        latencyMs: Int,
        itemCount: Int = 0,
        statusLabel: String,
        errorDetail: String? = nil
    ) {
        self.candidateId = candidateId
        self.reachable = reachable
        self.latencyMs = max(0, latencyMs)
        self.itemCount = max(0, itemCount)
        self.statusLabel = statusLabel
        self.errorDetail = errorDetail
    }
}

public struct AiWorkshopProbedCandidate: Codable, Equatable, Hashable, Identifiable, Sendable {
    public var id: String { candidate.id }
    public var candidate: AiWorkshopCandidate
    public let outcome: AiWorkshopProbeOutcome

    public init(candidate: AiWorkshopCandidate, outcome: AiWorkshopProbeOutcome) {
        self.candidate = candidate
        self.outcome = outcome
    }
}

public struct AiWorkshopIngestResult: Codable, Equatable, Sendable {
    public let sandboxDirectory: URL
    public let materializedScriptPaths: [String]
    public let candidates: [AiWorkshopCandidate]
    public let extractedSummary: String
    public let usedAiSemanticExtraction: Bool

    public init(
        sandboxDirectory: URL,
        materializedScriptPaths: [String],
        candidates: [AiWorkshopCandidate],
        extractedSummary: String,
        usedAiSemanticExtraction: Bool
    ) {
        self.sandboxDirectory = sandboxDirectory
        self.materializedScriptPaths = materializedScriptPaths
        self.candidates = candidates
        self.extractedSummary = extractedSummary
        self.usedAiSemanticExtraction = usedAiSemanticExtraction
    }
}

public struct AiWorkshopSynthesisResult: Codable, Equatable, Sendable {
    public let subscriptionName: String
    public let configJson: String
    public let outputFileUrl: URL
    public let siteCount: Int
    public let liveCount: Int
    public let sandboxScriptPaths: [String]

    public init(
        subscriptionName: String,
        configJson: String,
        outputFileUrl: URL,
        siteCount: Int,
        liveCount: Int,
        sandboxScriptPaths: [String]
    ) {
        self.subscriptionName = subscriptionName
        self.configJson = configJson
        self.outputFileUrl = outputFileUrl
        self.siteCount = siteCount
        self.liveCount = liveCount
        self.sandboxScriptPaths = sandboxScriptPaths
    }
}

// MARK: - AI Multi-Format Source Builder Service

/// 4-stage AI multi-format source workshop pipeline:
/// 1. Ingest & materialize `.zip`/`.py`/`.js`/`.cjs`/`.json`/`.txt`/`.m3u`/`.m3u8`/`.md` into isolated sandbox
/// 2. Semantic AI extraction from unstructured `.txt`/`.md` notes (with deterministic fallback)
/// 3. Strictly bounded 6-way concurrent reachability & latency probing
/// 4. Synthesize clean MarcoMovie JSON config and import directly via `IOSStorageManager.upsertSubscription`.
public final class AiMultiFormatSourceBuilderService: @unchecked Sendable {
    public typealias ProbeHandler = @Sendable (AiWorkshopCandidate) async -> AiWorkshopProbeOutcome

    public static let maxProbeConcurrency: Int = 6
    public static let supportedExtensions: Set<String> = [
        "zip", "py", "js", "cjs", "json", "txt", "m3u", "m3u8", "md",
    ]
    private static let maxZipRecursionDepth: Int = 3
    private static let maxAiExcerptCharacters: Int = 12_000

    private static let fencedBlockRegex = try! NSRegularExpression(
        pattern: #"```([A-Za-z0-9_+-]*)[ \t]*\r?\n([\s\S]*?)```"#,
        options: []
    )
    private static let urlExtractRegex = try! NSRegularExpression(
        pattern: #"https?://[^\s"'<>`|)\]}，。；！？、]+"#,
        options: [.caseInsensitive]
    )

    private let aiService: AiService
    private let storage: IOSStorageManager
    private let cmsClient: CmsClient?
    private let session: URLSession
    private let probeHandler: ProbeHandler?
    private let sandboxBaseDirectory: URL?

    public init(
        aiService: AiService,
        storage: IOSStorageManager? = nil,
        cmsClient: CmsClient? = nil,
        session: URLSession? = nil,
        probeHandler: ProbeHandler? = nil,
        sandboxBaseDirectory: URL? = nil
    ) {
        self.aiService = aiService
        self.storage = storage ?? aiService.storage
        self.cmsClient = cmsClient
        self.probeHandler = probeHandler
        self.sandboxBaseDirectory = sandboxBaseDirectory
        if let session = session {
            self.session = session
        } else {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 6
            cfg.timeoutIntervalForResource = 12
            cfg.httpShouldSetCookies = false
            self.session = URLSession(configuration: cfg)
        }
    }

    // MARK: - Stage 1: Ingest & Sandbox Materialization

    public func ingestAndMaterialize(
        files: [AiSourceWorkshopInputFile],
        pastedText: String = "",
        enableAiSemanticExtraction: Bool = true,
        isPrivateSpace: Bool = false
    ) async throws -> AiWorkshopIngestResult {
        try enforceAccessGates(isPrivateSpace: isPrivateSpace)

        let baseDir = sandboxBaseDirectory ?? storage.storageDirectory
        let sessionSlug = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12).lowercased()
        let sandboxDir = baseDir
            .appendingPathComponent("marco_ai_workshop", isDirectory: true)
            .appendingPathComponent(String(sessionSlug), isDirectory: true)
        let scriptsDir = sandboxDir.appendingPathComponent("scripts", isDirectory: true)
        try FileManager.default.createDirectory(at: scriptsDir, withIntermediateDirectories: true)

        var allInputs = files
        let trimmedPaste = pastedText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedPaste.isEmpty {
            allInputs.append(
                AiSourceWorkshopInputFile(
                    fileName: "pasted_notes.txt",
                    data: Data(trimmedPaste.utf8)
                )
            )
        }

        var state = IngestAccumulator(scriptsDir: scriptsDir)
        for input in allInputs {
            try ingestFile(input, depth: 0, into: &state)
        }

        var usedAiExtraction = false
        let combinedExcerpt = state.joinedAiExcerpt(maxChars: Self.maxAiExcerptCharacters)
        if enableAiSemanticExtraction
            && !combinedExcerpt.isEmpty
            && aiService.storage.aiConfig().enabled
            && aiService.hasUsableCredentials()
        {
            do {
                let aiCandidates = try await extractSemanticCandidatesWithAi(
                    textExcerpt: combinedExcerpt,
                    sourceFileName: state.primaryTextSourceName,
                    isPrivateSpace: isPrivateSpace
                )
                if !aiCandidates.isEmpty {
                    usedAiExtraction = true
                    state.candidates.append(contentsOf: aiCandidates)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Gracefully retain deterministic candidates when AI semantic extraction is unavailable
            }
        }

        let deduplicated = Self.deduplicateCandidates(state.candidates)
        let vodCount = deduplicated.filter { $0.kind == .vodSite }.count
        let scriptCount = deduplicated.filter {
            $0.kind == .pythonScript || $0.kind == .jsScript || $0.kind == .drpyRule
        }.count
        let liveCount = deduplicated.filter { $0.kind == .livePlaylist }.count
        let configCount = deduplicated.filter { $0.kind == .remoteConfigUrl }.count

        let summary = "共提取 \(deduplicated.count) 个候选源（影视 \(vodCount) · 脚本 \(scriptCount) · 直播 \(liveCount) · 订阅 \(configCount)），已物化 \(state.materializedScriptPaths.count) 个本地脚本"

        return AiWorkshopIngestResult(
            sandboxDirectory: sandboxDir,
            materializedScriptPaths: state.materializedScriptPaths,
            candidates: deduplicated,
            extractedSummary: summary,
            usedAiSemanticExtraction: usedAiExtraction
        )
    }

    // MARK: - Stage 2: Semantic AI Candidate Extraction

    public func extractSemanticCandidatesWithAi(
        textExcerpt: String,
        sourceFileName: String = "ai_notes.txt",
        isPrivateSpace: Bool = false
    ) async throws -> [AiWorkshopCandidate] {
        try enforceAccessGates(isPrivateSpace: isPrivateSpace)

        let trimmed = textExcerpt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let boundedExcerpt = String(trimmed.prefix(Self.maxAiExcerptCharacters))

        let sysPrompt = """
        你是影视订阅与源配置结构化提取专家。请仅从用户提供的原始文本中提炼明确出现的片源接口、直播列表链接或配置订阅地址，严禁凭空编造未出现在文本中的地址。
        严格仅输出合法 JSON 对象，禁止输出 Markdown 代码块或多余说明：
        {"sites":[{"name":"源名","key":"英文标识","type":1,"api":"接口地址","ext":""}],"liveUrls":[{"name":"直播名","url":"直播地址"}],"configUrls":[{"name":"订阅名","url":"配置地址"}]}
        """
        let completion = try await aiService.complete(
            systemPrompt: sysPrompt,
            userPrompt: "待解析文本：\n\(boundedExcerpt)",
            preferFastModel: false,
            isPrivateSpace: isPrivateSpace
        )

        guard let slice = AiService.extractJsonObjectSlice(completion.text),
              let root = (try? JSONSerialization.jsonObject(with: Data(slice.utf8))) as? [String: Any]
        else {
            return []
        }

        var extracted: [AiWorkshopCandidate] = []
        var seq = 0

        if let rawSites = root["sites"] as? [[String: Any]] {
            for item in rawSites.prefix(64) {
                let api = Self.cleanText(item["api"])
                guard !api.isEmpty else { continue }
                let lowerApi = api.lowercased()
                let isValidApi = Self.isValidHttpUrl(api) || lowerApi.hasPrefix("csp_")
                guard isValidApi else { continue }

                seq += 1
                let name = Self.firstNonEmpty(
                    Self.cleanText(item["name"]),
                    Self.inferNameFromUrl(api),
                    "AI 提取片源 \(seq)"
                )
                let rawKey = Self.cleanText(item["key"])
                let key = rawKey.isEmpty ? Self.makeStableKey(prefix: "ai_site", seed: "\(name)|\(api)") : rawKey
                let siteType = Self.parseIntValue(item["type"]) ?? (lowerApi.hasPrefix("csp_") ? 3 : 1)
                let extJson = Self.serializeExtField(item["ext"])

                let kind: AiWorkshopCandidateKind
                if lowerApi.hasSuffix(".py") || api == "csp_LocalScript.py" {
                    kind = .pythonScript
                } else if lowerApi.hasSuffix(".js") || lowerApi.hasSuffix(".cjs") || api == "csp_LocalScript.js" {
                    kind = .jsScript
                } else if lowerApi.contains("drpy") || api == "csp_LocalRule.js" {
                    kind = .drpyRule
                } else {
                    kind = .vodSite
                }

                extracted.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "ai_site", seed: "\(key)|\(api)|\(seq)"),
                        name: name,
                        key: key,
                        kind: kind,
                        api: api,
                        type: siteType,
                        extJson: extJson,
                        sourceFileName: sourceFileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: Self.isValidHttpUrl(api) ? api : nil,
                        selected: true
                    )
                )
            }
        }

        if let rawLives = root["liveUrls"] as? [Any] {
            for entry in rawLives.prefix(32) {
                let urlStr: String
                let label: String
                if let s = entry as? String {
                    urlStr = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    label = ""
                } else if let dict = entry as? [String: Any] {
                    urlStr = Self.cleanText(dict["url"])
                    label = Self.cleanText(dict["name"])
                } else {
                    continue
                }
                guard Self.isValidHttpUrl(urlStr) else { continue }
                seq += 1
                let name = Self.firstNonEmpty(label, Self.inferNameFromUrl(urlStr), "AI 直播源 \(seq)")
                extracted.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "ai_live", seed: "\(urlStr)|\(seq)"),
                        name: name,
                        key: Self.makeStableKey(prefix: "ai_live", seed: urlStr),
                        kind: .livePlaylist,
                        api: urlStr,
                        type: 0,
                        extJson: "",
                        sourceFileName: sourceFileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: urlStr,
                        selected: true
                    )
                )
            }
        }

        if let rawConfigs = root["configUrls"] as? [Any] {
            for entry in rawConfigs.prefix(32) {
                let urlStr: String
                let label: String
                if let s = entry as? String {
                    urlStr = s.trimmingCharacters(in: .whitespacesAndNewlines)
                    label = ""
                } else if let dict = entry as? [String: Any] {
                    urlStr = Self.cleanText(dict["url"])
                    label = Self.cleanText(dict["name"])
                } else {
                    continue
                }
                guard Self.isValidHttpUrl(urlStr) else { continue }
                seq += 1
                let name = Self.firstNonEmpty(label, Self.inferNameFromUrl(urlStr), "AI 远端订阅 \(seq)")
                extracted.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "ai_cfg", seed: "\(urlStr)|\(seq)"),
                        name: name,
                        key: Self.makeStableKey(prefix: "ai_cfg", seed: urlStr),
                        kind: .remoteConfigUrl,
                        api: urlStr,
                        type: 1,
                        extJson: "",
                        sourceFileName: sourceFileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: urlStr,
                        selected: true
                    )
                )
            }
        }

        return Self.deduplicateCandidates(extracted)
    }

    // MARK: - Stage 3: Strictly 6-Way Bounded Concurrent Probing

    public func probeCandidatesConcurrently(
        _ candidates: [AiWorkshopCandidate],
        maxConcurrency: Int = AiMultiFormatSourceBuilderService.maxProbeConcurrency,
        perCandidateTimeoutSeconds: TimeInterval = 5.5,
        isPrivateSpace: Bool = false
    ) async throws -> [AiWorkshopProbedCandidate] {
        try enforceAccessGates(isPrivateSpace: isPrivateSpace)
        guard !candidates.isEmpty else { return [] }

        let boundedConcurrency = min(max(1, maxConcurrency), Self.maxProbeConcurrency)
        let clampedTimeout = max(0.3, perCandidateTimeoutSeconds)

        var outcomesByIndex = [AiWorkshopProbeOutcome?](repeating: nil, count: candidates.count)

        await withTaskGroup(of: (Int, AiWorkshopProbeOutcome).self) { group in
            var nextIndex = 0
            let initialCount = min(boundedConcurrency, candidates.count)
            for _ in 0..<initialCount {
                let idx = nextIndex
                let cand = candidates[idx]
                nextIndex += 1
                group.addTask { [self] in
                    let outcome = await self.probeSingleCandidate(cand, timeoutSeconds: clampedTimeout)
                    return (idx, outcome)
                }
            }

            while let (finishedIdx, outcome) = await group.next() {
                outcomesByIndex[finishedIdx] = outcome
                if nextIndex < candidates.count && !Task.isCancelled {
                    let idx = nextIndex
                    let cand = candidates[idx]
                    nextIndex += 1
                    group.addTask { [self] in
                        let nextOutcome = await self.probeSingleCandidate(cand, timeoutSeconds: clampedTimeout)
                        return (idx, nextOutcome)
                    }
                }
            }
        }

        var indexedResults: [(index: Int, item: AiWorkshopProbedCandidate)] = []
        indexedResults.reserveCapacity(candidates.count)
        for (idx, cand) in candidates.enumerated() {
            let outcome = outcomesByIndex[idx] ?? AiWorkshopProbeOutcome(
                candidateId: cand.id,
                reachable: false,
                latencyMs: Int(clampedTimeout * 1000.0),
                itemCount: 0,
                statusLabel: "探测取消",
                errorDetail: "任务已取消"
            )
            var updatedCandidate = cand
            updatedCandidate.selected = outcome.reachable
            indexedResults.append((idx, AiWorkshopProbedCandidate(candidate: updatedCandidate, outcome: outcome)))
        }

        indexedResults.sort { lhs, rhs in
            if lhs.item.outcome.reachable != rhs.item.outcome.reachable {
                return lhs.item.outcome.reachable
            }
            if lhs.item.outcome.latencyMs != rhs.item.outcome.latencyMs {
                return lhs.item.outcome.latencyMs < rhs.item.outcome.latencyMs
            }
            if lhs.item.outcome.itemCount != rhs.item.outcome.itemCount {
                return lhs.item.outcome.itemCount > rhs.item.outcome.itemCount
            }
            return lhs.index < rhs.index
        }

        return indexedResults.map(\.item)
    }

    // MARK: - Stage 4: Synthesis & Direct Subscription Import

    public func synthesizeAndImport(
        probedCandidates: [AiWorkshopProbedCandidate],
        subscriptionName: String,
        sandboxDirectory: URL,
        isPrivateSpace: Bool = false
    ) throws -> AiWorkshopSynthesisResult {
        try enforceAccessGates(isPrivateSpace: isPrivateSpace)

        let selectedItems = probedCandidates.filter { $0.candidate.selected }
        guard !selectedItems.isEmpty else {
            throw MarcoError.invalidFormat("请至少选择一个有效候选源后再合成导入")
        }

        let cleanSubName = subscriptionName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "AI 造源工坊订阅"
            : subscriptionName.trimmingCharacters(in: .whitespacesAndNewlines)

        var sitesArray: [[String: Any]] = []
        var livesArray: [[String: Any]] = []
        var depotsArray: [[String: Any]] = []
        var sandboxScriptPaths: [String] = []
        var seenScriptPaths = Set<String>()
        var seenSiteKeys = Set<String>()

        for (idx, probed) in selectedItems.enumerated() {
            let cand = probed.candidate
            if let scriptPath = cand.sandboxScriptPath,
               !scriptPath.isEmpty,
               seenScriptPaths.insert(scriptPath).inserted
            {
                sandboxScriptPaths.append(scriptPath)
            }

            switch cand.kind {
            case .vodSite, .pythonScript, .jsScript, .drpyRule:
                var uniqueKey = cand.key.trimmingCharacters(in: .whitespacesAndNewlines)
                if uniqueKey.isEmpty {
                    uniqueKey = "workshop_site_\(idx + 1)"
                }
                if !seenSiteKeys.insert(uniqueKey).inserted {
                    uniqueKey = "\(uniqueKey)_\(idx + 1)"
                    seenSiteKeys.insert(uniqueKey)
                }

                var siteObj: [String: Any] = [
                    "key": uniqueKey,
                    "name": cand.name.isEmpty ? uniqueKey : cand.name,
                    "type": cand.type,
                    "api": cand.api,
                    "searchable": 1,
                    "quickSearch": 1,
                    "filterable": 1,
                ]
                if !cand.extJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    if let extData = cand.extJson.data(using: .utf8),
                       let parsedExt = try? JSONSerialization.jsonObject(with: extData),
                       parsedExt is [String: Any] || parsedExt is [Any]
                    {
                        siteObj["ext"] = parsedExt
                    } else {
                        siteObj["ext"] = cand.extJson
                    }
                }
                sitesArray.append(siteObj)

            case .livePlaylist:
                if !cand.liveChannels.isEmpty {
                    var groupOrder: [String] = []
                    var channelsByGroup: [String: [[String: Any]]] = [:]
                    for ch in cand.liveChannels {
                        let gName = ch.group.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            ? "精选频道"
                            : ch.group.trimmingCharacters(in: .whitespacesAndNewlines)
                        if channelsByGroup[gName] == nil {
                            groupOrder.append(gName)
                            channelsByGroup[gName] = []
                        }
                        let streamUrls = ch.urls.isEmpty ? ch.streams.map(\.url) : ch.urls
                        guard !streamUrls.isEmpty else { continue }
                        var chObj: [String: Any] = [
                            "name": ch.name,
                            "urls": streamUrls,
                        ]
                        if !ch.logo.isEmpty { chObj["logo"] = ch.logo }
                        if !ch.tvgId.isEmpty { chObj["tvg-id"] = ch.tvgId }
                        if !ch.tvgName.isEmpty { chObj["tvg-name"] = ch.tvgName }
                        channelsByGroup[gName]?.append(chObj)
                    }
                    let groupsArr: [[String: Any]] = groupOrder.compactMap { gName -> [String: Any]? in
                        guard let list = channelsByGroup[gName], !list.isEmpty else { return nil }
                        let groupObj: [String: Any] = ["name": gName, "channels": list]
                        return groupObj
                    }
                    if !groupsArr.isEmpty {
                        let liveEntry: [String: Any] = [
                            "name": cand.name.isEmpty ? "工坊直播 \(livesArray.count + 1)" : cand.name,
                            "type": 0,
                            "groups": groupsArr,
                        ]
                        livesArray.append(liveEntry)
                    }
                } else if let remoteUrl = cand.remoteUrl, Self.isValidHttpUrl(remoteUrl) {
                    let liveEntry: [String: Any] = [
                        "name": cand.name.isEmpty ? "工坊直播 \(livesArray.count + 1)" : cand.name,
                        "type": 0,
                        "url": remoteUrl,
                    ]
                    livesArray.append(liveEntry)
                }

            case .remoteConfigUrl:
                let urlStr = cand.remoteUrl ?? cand.api
                if Self.isValidHttpUrl(urlStr) {
                    let depotEntry: [String: Any] = [
                        "name": cand.name.isEmpty ? "工坊仓库 \(depotsArray.count + 1)" : cand.name,
                        "url": urlStr,
                    ]
                    depotsArray.append(depotEntry)
                }
            }
        }

        guard !sitesArray.isEmpty || !livesArray.isEmpty || !depotsArray.isEmpty else {
            throw MarcoError.invalidFormat("所选候选源未能合成有效片源、直播或仓库条目")
        }

        let workshopMeta: [String: Any] = [
            "generator": "AiMultiFormatSourceBuilderService",
            "subscriptionName": cleanSubName,
            "generatedAtMs": Int64(Date().timeIntervalSince1970 * 1000),
            "siteCount": sitesArray.count,
            "liveCount": livesArray.count,
            "depotCount": depotsArray.count,
            "sandboxScripts": sandboxScriptPaths,
        ]
        var rootConfig: [String: Any] = [
            "spider": "",
            "sites": sitesArray,
            "lives": livesArray,
            "marcoWorkshopMeta": workshopMeta,
        ]
        if !depotsArray.isEmpty {
            rootConfig["urls"] = depotsArray
        }

        let jsonData = try JSONSerialization.data(
            withJSONObject: rootConfig,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        let configJson = String(decoding: jsonData, as: UTF8.self)

        let synthesizedDir = sandboxDirectory.appendingPathComponent("synthesized", isDirectory: true)
        try FileManager.default.createDirectory(at: synthesizedDir, withIntermediateDirectories: true)
        let safeFileName = Self.sanitizeFileComponent(cleanSubName, fallback: "marco_workshop_source") + ".json"
        let outputFileUrl = synthesizedDir.appendingPathComponent(safeFileName, isDirectory: false)
        try jsonData.write(to: outputFileUrl, options: [.atomic])

        _ = try storage.upsertSubscription(
            name: cleanSubName,
            url: outputFileUrl.absoluteString,
            rawContent: configJson,
            group: "AI 造源工坊",
            isPrivate: false,
            enabled: true
        )

        return AiWorkshopSynthesisResult(
            subscriptionName: cleanSubName,
            configJson: configJson,
            outputFileUrl: outputFileUrl,
            siteCount: sitesArray.count,
            liveCount: livesArray.count,
            sandboxScriptPaths: sandboxScriptPaths
        )
    }

    // MARK: - Recursive Ingestion Helpers

    private struct IngestAccumulator {
        let scriptsDir: URL
        var materializedScriptPaths: [String] = []
        var candidates: [AiWorkshopCandidate] = []
        var aiTextSnippets: [String] = []
        var primaryTextSourceName: String = "notes.txt"
        var usedScriptFileNames: Set<String> = []

        mutating func appendAiSnippet(_ text: String, sourceFileName: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if aiTextSnippets.isEmpty {
                primaryTextSourceName = sourceFileName
            }
            aiTextSnippets.append(trimmed)
        }

        func joinedAiExcerpt(maxChars: Int) -> String {
            guard !aiTextSnippets.isEmpty else { return "" }
            let joined = aiTextSnippets.joined(separator: "\n\n---\n\n")
            return String(joined.prefix(maxChars))
        }
    }

    private func ingestFile(
        _ input: AiSourceWorkshopInputFile,
        depth: Int,
        into state: inout IngestAccumulator
    ) throws {
        guard !input.data.isEmpty else { return }
        let ext = Self.fileExtensionLower(from: input.fileName)

        if ext == "zip" || MarcoZipArchiveReader.isZipData(input.data) {
            guard depth < Self.maxZipRecursionDepth else { return }
            let entries = try MarcoZipArchiveReader.extractAll(from: input.data)
            for entry in entries {
                let entryExt = Self.fileExtensionLower(from: entry.name)
                if Self.supportedExtensions.contains(entryExt) || MarcoZipArchiveReader.isZipData(entry.data) {
                    try ingestFile(
                        AiSourceWorkshopInputFile(fileName: entry.name, data: entry.data),
                        depth: depth + 1,
                        into: &state
                    )
                }
            }
            return
        }

        switch ext {
        case "py":
            try ingestPythonScript(fileName: input.fileName, data: input.data, into: &state)
        case "js", "cjs":
            try ingestJavaScriptFile(fileName: input.fileName, data: input.data, into: &state)
        case "json":
            ingestJsonConfig(fileName: input.fileName, data: input.data, into: &state)
        case "m3u", "m3u8":
            ingestLivePlaylist(fileName: input.fileName, data: input.data, into: &state)
        case "txt", "md":
            try ingestUnstructuredText(fileName: input.fileName, data: input.data, into: &state)
        default:
            // Attempt fallback sniffing for extensionless payloads
            let text = ConfigDecoder.decodeText(input.data)
            if ConfigDecoder.looksLikePythonScript(text) {
                try ingestPythonScript(fileName: "\(input.fileName).py", data: input.data, into: &state)
            } else if ConfigDecoder.looksLikeScript(text) {
                try ingestJavaScriptFile(fileName: "\(input.fileName).js", data: input.data, into: &state)
            } else {
                try ingestUnstructuredText(fileName: input.fileName, data: input.data, into: &state)
            }
        }
    }

    private func ingestPythonScript(
        fileName: String,
        data: Data,
        into state: inout IngestAccumulator
    ) throws {
        let text = ConfigDecoder.decodeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let stem = Self.fileStem(from: fileName, fallback: "python_spider")
        let scriptFileUrl = try writeSandboxScript(
            content: text,
            preferredStem: stem,
            fileExtension: "py",
            into: &state
        )

        _ = JsSourceSyntax.inspect(text)
        let extDict: [String: String] = [
            "script": text,
            "origin": scriptFileUrl.absoluteString,
            "sandboxPath": scriptFileUrl.path,
        ]
        let extJson = Self.encodeJsonDictionary(extDict)
        let key = Self.makeStableKey(prefix: "py", seed: "\(stem)|\(scriptFileUrl.lastPathComponent)")

        state.candidates.append(
            AiWorkshopCandidate(
                id: Self.makeCandidateId(prefix: "py", seed: "\(fileName)|\(scriptFileUrl.lastPathComponent)"),
                name: stem,
                key: key,
                kind: .pythonScript,
                api: "csp_LocalScript.py",
                type: 3,
                extJson: extJson,
                sourceFileName: fileName,
                sandboxScriptPath: scriptFileUrl.path,
                liveChannels: [],
                remoteUrl: nil,
                selected: true
            )
        )
    }

    private func ingestJavaScriptFile(
        fileName: String,
        data: Data,
        into state: inout IngestAccumulator
    ) throws {
        let text = ConfigDecoder.decodeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let originalExt = Self.fileExtensionLower(from: fileName)
        let targetExt = originalExt == "cjs" ? "cjs" : "js"
        let stem = Self.fileStem(from: fileName, fallback: "js_spider")
        let scriptFileUrl = try writeSandboxScript(
            content: text,
            preferredStem: stem,
            fileExtension: targetExt,
            into: &state
        )

        let syntax = JsSourceSyntax.inspect(text)
        let isDrpy = syntax.hasDrpyRule
        let kind: AiWorkshopCandidateKind = isDrpy ? .drpyRule : .jsScript
        let apiName = isDrpy ? "csp_LocalRule.js" : "csp_LocalScript.js"

        let extDict: [String: String] = [
            "script": text,
            "origin": scriptFileUrl.absoluteString,
            "sandboxPath": scriptFileUrl.path,
        ]
        let extJson = Self.encodeJsonDictionary(extDict)
        let key = Self.makeStableKey(prefix: isDrpy ? "drpy" : "js", seed: "\(stem)|\(scriptFileUrl.lastPathComponent)")

        state.candidates.append(
            AiWorkshopCandidate(
                id: Self.makeCandidateId(prefix: kind.rawValue, seed: "\(fileName)|\(scriptFileUrl.lastPathComponent)"),
                name: stem,
                key: key,
                kind: kind,
                api: apiName,
                type: 3,
                extJson: extJson,
                sourceFileName: fileName,
                sandboxScriptPath: scriptFileUrl.path,
                liveChannels: [],
                remoteUrl: nil,
                selected: true
            )
        )
    }

    private func ingestJsonConfig(
        fileName: String,
        data: Data,
        into state: inout IngestAccumulator
    ) {
        let decodedText = (try? ConfigDecoder.decodeConfigDocument(data))
            ?? ConfigDecoder.decodeText(data)
        let stem = Self.fileStem(from: fileName, fallback: "json_config")

        guard let config = try? CmsParser.parseConfig(decodedText, defaultName: stem) else {
            state.appendAiSnippet(decodedText, sourceFileName: fileName)
            return
        }

        appendParsedCmsConfig(config, sourceFileName: fileName, into: &state)
    }

    private func ingestLivePlaylist(
        fileName: String,
        data: Data,
        into state: inout IngestAccumulator
    ) {
        let text = ConfigDecoder.decodeText(data).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let stem = Self.fileStem(from: fileName, fallback: "live_playlist")

        if let parsed = try? LiveCatalogParser.parsePlaylistWithMetadata(text) {
            let channels = parsed.groups.flatMap(\.channels)
            if !channels.isEmpty {
                state.candidates.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "live", seed: "\(fileName)|\(channels.count)"),
                        name: stem,
                        key: Self.makeStableKey(prefix: "live", seed: fileName),
                        kind: .livePlaylist,
                        api: "live_inline",
                        type: 0,
                        extJson: text,
                        sourceFileName: fileName,
                        sandboxScriptPath: nil,
                        liveChannels: channels,
                        remoteUrl: nil,
                        selected: true
                    )
                )
                return
            }
        }

        if let cfg = try? CmsParser.parseConfig(text, defaultName: stem) {
            appendParsedCmsConfig(cfg, sourceFileName: fileName, into: &state)
        }
    }

    private func ingestUnstructuredText(
        fileName: String,
        data: Data,
        into state: inout IngestAccumulator
    ) throws {
        let decoded = (try? ConfigDecoder.decodeConfigDocument(data)) ?? ConfigDecoder.decodeText(data)
        let text = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let stem = Self.fileStem(from: fileName, fallback: "text_source")

        // 1. Extract fenced code blocks (json / python / js / m3u)
        let fullRange = NSRange(text.startIndex..., in: text)
        let matches = Self.fencedBlockRegex.matches(in: text, range: fullRange)
        for (idx, match) in matches.enumerated() {
            guard let langRange = Range(match.range(at: 1), in: text),
                  let bodyRange = Range(match.range(at: 2), in: text)
            else { continue }
            let lang = String(text[langRange]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let body = String(text[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }

            let blockData = Data(body.utf8)
            switch lang {
            case "json", "jsonc", "json5":
                ingestJsonConfig(fileName: "\(stem)_block\(idx + 1).json", data: blockData, into: &state)
            case "py", "python":
                try ingestPythonScript(fileName: "\(stem)_block\(idx + 1).py", data: blockData, into: &state)
            case "js", "javascript", "cjs", "mjs":
                try ingestJavaScriptFile(fileName: "\(stem)_block\(idx + 1).js", data: blockData, into: &state)
            case "m3u", "m3u8":
                ingestLivePlaylist(fileName: "\(stem)_block\(idx + 1).m3u8", data: blockData, into: &state)
            default:
                if body.hasPrefix("{") || body.hasPrefix("[") {
                    ingestJsonConfig(fileName: "\(stem)_block\(idx + 1).json", data: blockData, into: &state)
                } else if ConfigDecoder.looksLikePythonScript(body) {
                    try ingestPythonScript(fileName: "\(stem)_block\(idx + 1).py", data: blockData, into: &state)
                } else if ConfigDecoder.looksLikeScript(body) {
                    try ingestJavaScriptFile(fileName: "\(stem)_block\(idx + 1).js", data: blockData, into: &state)
                } else if body.contains("#EXTM3U") || body.contains("#EXTINF") || body.contains(",#genre#") {
                    ingestLivePlaylist(fileName: "\(stem)_block\(idx + 1).m3u8", data: blockData, into: &state)
                }
            }
        }

        // 2. Check if the text contains TVBox `,#genre#` or `#EXTM3U` live playlists
        if text.contains("#EXTM3U") || text.contains("#EXTINF") || text.contains(",#genre#") {
            if let parsedLive = try? LiveCatalogParser.parsePlaylistWithMetadata(text) {
                let channels = parsedLive.groups.flatMap(\.channels)
                if !channels.isEmpty {
                    state.candidates.append(
                        AiWorkshopCandidate(
                            id: Self.makeCandidateId(prefix: "txt_live", seed: "\(fileName)|\(channels.count)"),
                            name: stem,
                            key: Self.makeStableKey(prefix: "live", seed: fileName),
                            kind: .livePlaylist,
                            api: "live_inline",
                            type: 0,
                            extJson: text,
                            sourceFileName: fileName,
                            sandboxScriptPath: nil,
                            liveChannels: channels,
                            remoteUrl: nil,
                            selected: true
                        )
                    )
                }
            }
        }

        // 3. Check if entire text is directly parseable as a JSON config or standalone script
        if matches.isEmpty {
            if ConfigDecoder.looksLikePythonScript(text) {
                try ingestPythonScript(fileName: "\(stem).py", data: Data(text.utf8), into: &state)
            } else if ConfigDecoder.looksLikeScript(text) {
                try ingestJavaScriptFile(fileName: "\(stem).js", data: Data(text.utf8), into: &state)
            } else if let directConfig = try? CmsParser.parseConfig(text, defaultName: stem),
                      (!directConfig.sites.isEmpty || !directConfig.depots.isEmpty)
            {
                appendParsedCmsConfig(directConfig, sourceFileName: fileName, into: &state)
            }
        }

        // 4. Deterministically extract clean HTTP(S) config / API URLs from prose
        let urlMatches = Self.urlExtractRegex.matches(in: text, range: fullRange)
        var seenLineUrls = Set<String>()
        for match in urlMatches {
            guard let r = Range(match.range, in: text) else { continue }
            var candidateUrl = String(text[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?"))
            guard Self.isValidHttpUrl(candidateUrl), seenLineUrls.insert(candidateUrl.lowercased()).inserted else {
                continue
            }
            let lower = candidateUrl.lowercased()
            let pathOnly = (URL(string: candidateUrl)?.path ?? lower).lowercased()
            let ignoredAssetExts = [".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".ico", ".css", ".woff", ".ttf"]
            if ignoredAssetExts.contains(where: { pathOnly.hasSuffix($0) }) {
                continue
            }

            candidateUrl = CmsParser.normalizeUrl(candidateUrl)
            let inferredName = Self.inferNameFromUrl(candidateUrl)

            if pathOnly.hasSuffix(".m3u") || pathOnly.hasSuffix(".m3u8") {
                state.candidates.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "url_live", seed: candidateUrl),
                        name: inferredName,
                        key: Self.makeStableKey(prefix: "live_url", seed: candidateUrl),
                        kind: .livePlaylist,
                        api: candidateUrl,
                        type: 0,
                        extJson: "",
                        sourceFileName: fileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: candidateUrl,
                        selected: true
                    )
                )
            } else if pathOnly.hasSuffix(".py") {
                state.candidates.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "url_py", seed: candidateUrl),
                        name: inferredName,
                        key: Self.makeStableKey(prefix: "py_url", seed: candidateUrl),
                        kind: .pythonScript,
                        api: candidateUrl,
                        type: 3,
                        extJson: "",
                        sourceFileName: fileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: candidateUrl,
                        selected: true
                    )
                )
            } else if pathOnly.hasSuffix(".js") || pathOnly.hasSuffix(".cjs") || pathOnly.hasSuffix(".mjs") {
                state.candidates.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "url_js", seed: candidateUrl),
                        name: inferredName,
                        key: Self.makeStableKey(prefix: "js_url", seed: candidateUrl),
                        kind: .jsScript,
                        api: candidateUrl,
                        type: 3,
                        extJson: "",
                        sourceFileName: fileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: candidateUrl,
                        selected: true
                    )
                )
            } else if lower.contains("provide/vod") || lower.contains("api.php") || lower.contains("/vod/") {
                let isXml = pathOnly.contains("xml")
                state.candidates.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "url_vod", seed: candidateUrl),
                        name: inferredName,
                        key: Self.makeStableKey(prefix: "vod_url", seed: candidateUrl),
                        kind: .vodSite,
                        api: candidateUrl,
                        type: isXml ? 0 : 1,
                        extJson: "",
                        sourceFileName: fileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: candidateUrl,
                        selected: true
                    )
                )
            } else {
                state.candidates.append(
                    AiWorkshopCandidate(
                        id: Self.makeCandidateId(prefix: "url_cfg", seed: candidateUrl),
                        name: inferredName,
                        key: Self.makeStableKey(prefix: "cfg_url", seed: candidateUrl),
                        kind: .remoteConfigUrl,
                        api: candidateUrl,
                        type: 1,
                        extJson: "",
                        sourceFileName: fileName,
                        sandboxScriptPath: nil,
                        liveChannels: [],
                        remoteUrl: candidateUrl,
                        selected: true
                    )
                )
            }
        }

        // Queue excerpt for Stage 2 AI semantic extraction
        state.appendAiSnippet(text, sourceFileName: fileName)
    }

    private func appendParsedCmsConfig(
        _ config: CmsConfig,
        sourceFileName: String,
        into state: inout IngestAccumulator
    ) {
        for (idx, site) in config.sites.enumerated() {
            let kind: AiWorkshopCandidateKind
            if site.isPythonSource {
                kind = .pythonScript
            } else if site.isDrpySource {
                kind = .drpyRule
            } else if site.isJavaScriptSource {
                kind = .jsScript
            } else {
                kind = .vodSite
            }
            let remote = site.isHttpApi ? site.api : nil
            state.candidates.append(
                AiWorkshopCandidate(
                    id: Self.makeCandidateId(prefix: "cfg_site", seed: "\(sourceFileName)|\(site.key)|\(site.api)|\(idx)"),
                    name: site.name.isEmpty ? site.key : site.name,
                    key: site.key,
                    kind: kind,
                    api: site.api,
                    type: site.type,
                    extJson: site.ext,
                    sourceFileName: sourceFileName,
                    sandboxScriptPath: nil,
                    liveChannels: [],
                    remoteUrl: remote,
                    selected: true
                )
            )
        }

        for (idx, live) in config.lives.enumerated() {
            let channels: [LiveChannel]
            if !live.inlineContent.isEmpty,
               let parsed = try? LiveCatalogParser.parse(live.inlineContent)
            {
                channels = parsed.flatMap(\.channels)
            } else {
                channels = []
            }
            let remote = Self.isValidHttpUrl(live.url) ? live.url : nil
            state.candidates.append(
                AiWorkshopCandidate(
                    id: Self.makeCandidateId(prefix: "cfg_live", seed: "\(sourceFileName)|\(live.name)|\(live.url)|\(idx)"),
                    name: live.name,
                    key: Self.makeStableKey(prefix: "live", seed: "\(live.name)|\(live.url)"),
                    kind: .livePlaylist,
                    api: remote ?? "live_inline",
                    type: 0,
                    extJson: live.inlineContent,
                    sourceFileName: sourceFileName,
                    sandboxScriptPath: nil,
                    liveChannels: channels,
                    remoteUrl: remote,
                    selected: true
                )
            )
        }

        for (idx, depot) in config.depots.enumerated() {
            state.candidates.append(
                AiWorkshopCandidate(
                    id: Self.makeCandidateId(prefix: "cfg_depot", seed: "\(sourceFileName)|\(depot.url)|\(idx)"),
                    name: depot.name,
                    key: Self.makeStableKey(prefix: "depot", seed: depot.url),
                    kind: .remoteConfigUrl,
                    api: depot.url,
                    type: 1,
                    extJson: "",
                    sourceFileName: sourceFileName,
                    sandboxScriptPath: nil,
                    liveChannels: [],
                    remoteUrl: depot.url,
                    selected: true
                )
            )
        }
    }

    private func writeSandboxScript(
        content: String,
        preferredStem: String,
        fileExtension: String,
        into state: inout IngestAccumulator
    ) throws -> URL {
        let baseStem = Self.sanitizeFileComponent(preferredStem, fallback: "script")
        var candidateName = "\(baseStem).\(fileExtension)"
        var counter = 2
        while state.usedScriptFileNames.contains(candidateName.lowercased()) {
            candidateName = "\(baseStem)_\(counter).\(fileExtension)"
            counter += 1
        }
        state.usedScriptFileNames.insert(candidateName.lowercased())
        let targetUrl = state.scriptsDir.appendingPathComponent(candidateName, isDirectory: false)
        try Data(content.utf8).write(to: targetUrl, options: [.atomic])
        state.materializedScriptPaths.append(targetUrl.path)
        return targetUrl
    }

    // MARK: - Default Candidate Probing Logic

    private func probeSingleCandidate(
        _ candidate: AiWorkshopCandidate,
        timeoutSeconds: TimeInterval
    ) async -> AiWorkshopProbeOutcome {
        if let customHandler = probeHandler {
            return await customHandler(candidate)
        }

        let startNs = DispatchTime.now().uptimeNanoseconds
        func elapsedMs() -> Int {
            max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
        }

        switch candidate.kind {
        case .pythonScript:
            let scriptSource = loadScriptContent(for: candidate)
            if !scriptSource.isEmpty {
                let syntax = JsSourceSyntax.inspect(scriptSource)
                let looksValidPy = syntax.hasPythonSpider
                    || scriptSource.contains("def ")
                    || scriptSource.contains("class ")
                if !looksValidPy {
                    return AiWorkshopProbeOutcome(
                        candidateId: candidate.id,
                        reachable: false,
                        latencyMs: elapsedMs(),
                        itemCount: 0,
                        statusLabel: "Python 语法缺失",
                        errorDetail: "未检测到 Spider 类或有效 Python 函数定义"
                    )
                }
                if let client = cmsClient, MarcoBuildCapabilities.hasCPython {
                    let tempSite = buildProbeSite(from: candidate)
                    return await probeViaCmsHome(
                        site: tempSite,
                        candidateId: candidate.id,
                        cmsClient: client,
                        timeoutSeconds: timeoutSeconds,
                        startNs: startNs
                    )
                }
                return AiWorkshopProbeOutcome(
                    candidateId: candidate.id,
                    reachable: true,
                    latencyMs: elapsedMs(),
                    itemCount: 1,
                    statusLabel: "本地 Python 语法有效"
                )
            }
            if let remote = candidate.remoteUrl, Self.isValidHttpUrl(remote) {
                return await probeHttpEndpoint(
                    urlString: remote,
                    candidateId: candidate.id,
                    timeoutSeconds: timeoutSeconds,
                    preferHead: false,
                    startNs: startNs
                )
            }
            return AiWorkshopProbeOutcome(
                candidateId: candidate.id,
                reachable: false,
                latencyMs: elapsedMs(),
                itemCount: 0,
                statusLabel: "脚本内容为空",
                errorDetail: "无法读取 Python 脚本源码"
            )

        case .jsScript, .drpyRule:
            let scriptSource = loadScriptContent(for: candidate)
            if !scriptSource.isEmpty {
                let syntax = JsSourceSyntax.inspect(scriptSource)
                let syntaxOk = candidate.kind == .drpyRule
                    ? (syntax.hasDrpyRule || syntax.hasRuleDeclaration)
                    : (syntax.hasSpiderExports || syntax.isModule || syntax.hasCommonJsExports || syntax.hasCatSpider)
                guard syntaxOk else {
                    return AiWorkshopProbeOutcome(
                        candidateId: candidate.id,
                        reachable: false,
                        latencyMs: elapsedMs(),
                        itemCount: 0,
                        statusLabel: "脚本导出缺失",
                        errorDetail: candidate.kind == .drpyRule
                            ? "未检测到有效的 var rule 规则定义"
                            : "未检测到 ES Module / CommonJS / CatSpider 导出"
                    )
                }
                if let client = cmsClient {
                    let tempSite = buildProbeSite(from: candidate)
                    return await probeViaCmsHome(
                        site: tempSite,
                        candidateId: candidate.id,
                        cmsClient: client,
                        timeoutSeconds: timeoutSeconds,
                        startNs: startNs
                    )
                }
                return AiWorkshopProbeOutcome(
                    candidateId: candidate.id,
                    reachable: true,
                    latencyMs: elapsedMs(),
                    itemCount: 1,
                    statusLabel: candidate.kind == .drpyRule ? "DRPY 规则校验通过" : "JS 脚本校验通过"
                )
            }
            if let remote = candidate.remoteUrl, Self.isValidHttpUrl(remote) {
                return await probeHttpEndpoint(
                    urlString: remote,
                    candidateId: candidate.id,
                    timeoutSeconds: timeoutSeconds,
                    preferHead: false,
                    startNs: startNs
                )
            }
            return AiWorkshopProbeOutcome(
                candidateId: candidate.id,
                reachable: false,
                latencyMs: elapsedMs(),
                itemCount: 0,
                statusLabel: "脚本内容为空",
                errorDetail: "无法读取 JS 脚本源码"
            )

        case .vodSite:
            let tempSite = buildProbeSite(from: candidate)
            if let client = cmsClient, tempSite.supported {
                return await probeViaCmsHome(
                    site: tempSite,
                    candidateId: candidate.id,
                    cmsClient: client,
                    timeoutSeconds: timeoutSeconds,
                    startNs: startNs
                )
            }
            if Self.isValidHttpUrl(candidate.api) {
                return await probeHttpEndpoint(
                    urlString: candidate.api,
                    candidateId: candidate.id,
                    timeoutSeconds: timeoutSeconds,
                    preferHead: false,
                    startNs: startNs
                )
            }
            return AiWorkshopProbeOutcome(
                candidateId: candidate.id,
                reachable: tempSite.supported,
                latencyMs: elapsedMs(),
                itemCount: tempSite.supported ? 1 : 0,
                statusLabel: tempSite.supported ? "内置适配可用" : "暂不支持",
                errorDetail: tempSite.supported ? nil : tempSite.unsupportedReason
            )

        case .livePlaylist:
            if let firstChannel = candidate.liveChannels.first,
               let firstStreamUrl = firstChannel.episodes.first?.url ?? firstChannel.urls.first,
               Self.isValidHttpUrl(firstStreamUrl)
            {
                let httpOutcome = await probeHttpEndpoint(
                    urlString: firstStreamUrl,
                    candidateId: candidate.id,
                    timeoutSeconds: timeoutSeconds,
                    preferHead: true,
                    startNs: startNs
                )
                return AiWorkshopProbeOutcome(
                    candidateId: candidate.id,
                    reachable: httpOutcome.reachable,
                    latencyMs: httpOutcome.latencyMs,
                    itemCount: candidate.liveChannels.count,
                    statusLabel: httpOutcome.reachable
                        ? "直播可达 · \(candidate.liveChannels.count) 频道"
                        : httpOutcome.statusLabel,
                    errorDetail: httpOutcome.errorDetail
                )
            }
            if let remoteUrl = candidate.remoteUrl, Self.isValidHttpUrl(remoteUrl) {
                return await probeHttpEndpoint(
                    urlString: remoteUrl,
                    candidateId: candidate.id,
                    timeoutSeconds: timeoutSeconds,
                    preferHead: false,
                    startNs: startNs
                )
            }
            let hasChannels = !candidate.liveChannels.isEmpty
            return AiWorkshopProbeOutcome(
                candidateId: candidate.id,
                reachable: hasChannels,
                latencyMs: elapsedMs(),
                itemCount: candidate.liveChannels.count,
                statusLabel: hasChannels ? "已解析 \(candidate.liveChannels.count) 频道" : "无有效频道",
                errorDetail: hasChannels ? nil : "直播列表为空"
            )

        case .remoteConfigUrl:
            let targetUrl = candidate.remoteUrl ?? candidate.api
            guard Self.isValidHttpUrl(targetUrl) else {
                return AiWorkshopProbeOutcome(
                    candidateId: candidate.id,
                    reachable: false,
                    latencyMs: elapsedMs(),
                    itemCount: 0,
                    statusLabel: "地址无效",
                    errorDetail: "不是有效的 HTTP(S) 配置地址"
                )
            }
            return await probeHttpEndpoint(
                urlString: targetUrl,
                candidateId: candidate.id,
                timeoutSeconds: timeoutSeconds,
                preferHead: false,
                startNs: startNs
            )
        }
    }

    private func probeViaCmsHome(
        site: CmsSite,
        candidateId: String,
        cmsClient: CmsClient,
        timeoutSeconds: TimeInterval,
        startNs: UInt64
    ) async -> AiWorkshopProbeOutcome {
        let storageRef = storage
        do {
            let home = try await marcoWithHardTimeout(
                seconds: timeoutSeconds,
                timeoutError: MarcoError.networkFailure("片源探测超时")
            ) {
                try await cmsClient.fetchHome(site: site, storage: storageRef)
            }
            let ms = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            let count = home.listing.videos.count > 0 ? home.listing.videos.count : home.categories.count
            let ok = count > 0
            return AiWorkshopProbeOutcome(
                candidateId: candidateId,
                reachable: ok,
                latencyMs: ms,
                itemCount: count,
                statusLabel: ok ? "可用 · \(count) 项 · \(ms)ms" : "返回为空",
                errorDetail: ok ? nil : "接口连通但未返回影片或分类"
            )
        } catch is CancellationError {
            let ms = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            return AiWorkshopProbeOutcome(
                candidateId: candidateId,
                reachable: false,
                latencyMs: ms,
                itemCount: 0,
                statusLabel: "已取消",
                errorDetail: "探测已取消"
            )
        } catch {
            let ms = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            return AiWorkshopProbeOutcome(
                candidateId: candidateId,
                reachable: false,
                latencyMs: ms,
                itemCount: 0,
                statusLabel: "不可达",
                errorDetail: error.localizedDescription
            )
        }
    }

    private struct HttpProbeResponse: Sendable {
        let data: Data
        let statusCode: Int
    }

    private func probeHttpEndpoint(
        urlString: String,
        candidateId: String,
        timeoutSeconds: TimeInterval,
        preferHead: Bool,
        startNs: UInt64
    ) async -> AiWorkshopProbeOutcome {
        guard let url = URL(string: urlString) else {
            return AiWorkshopProbeOutcome(
                candidateId: candidateId,
                reachable: false,
                latencyMs: 1,
                itemCount: 0,
                statusLabel: "URL 无效",
                errorDetail: "无法解析目标地址"
            )
        }

        let activeSession = session
        do {
            let probeResponse: HttpProbeResponse = try await marcoWithHardTimeout(
                seconds: timeoutSeconds,
                timeoutError: MarcoError.networkFailure("HTTP 探测超时")
            ) {
                var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
                req.httpMethod = preferHead ? "HEAD" : "GET"
                if preferHead {
                    req.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
                }
                let (d1, r1) = try await activeSession.marcoData(for: req)
                if preferHead, let h1 = r1 as? HTTPURLResponse, (h1.statusCode == 405 || h1.statusCode == 501) {
                    var fallbackReq = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeoutSeconds)
                    fallbackReq.httpMethod = "GET"
                    fallbackReq.setValue("bytes=0-1023", forHTTPHeaderField: "Range")
                    let (d2, r2) = try await activeSession.marcoData(for: fallbackReq)
                    guard let h2 = r2 as? HTTPURLResponse else {
                        throw MarcoError.networkFailure("未返回 HTTP 响应")
                    }
                    return HttpProbeResponse(data: d2, statusCode: h2.statusCode)
                }
                guard let h1 = r1 as? HTTPURLResponse else {
                    throw MarcoError.networkFailure("未返回 HTTP 响应")
                }
                return HttpProbeResponse(data: d1, statusCode: h1.statusCode)
            }

            let ms = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            let ok = probeResponse.statusCode >= 200 && probeResponse.statusCode < 400
            var parsedCount = ok ? 1 : 0
            if ok && !preferHead && !probeResponse.data.isEmpty {
                if let decoded = try? ConfigDecoder.decodeConfigDocument(probeResponse.data),
                   let cfg = try? CmsParser.parseConfig(decoded, origin: urlString)
                {
                    let total = cfg.sites.count + cfg.lives.count + cfg.depots.count
                    if total > 0 { parsedCount = total }
                } else if let text = String(data: probeResponse.data, encoding: .utf8),
                          let liveGroups = try? LiveCatalogParser.parse(text, origin: urlString)
                {
                    let total = liveGroups.reduce(0) { $0 + $1.channels.count }
                    if total > 0 { parsedCount = total }
                }
            }
            return AiWorkshopProbeOutcome(
                candidateId: candidateId,
                reachable: ok,
                latencyMs: ms,
                itemCount: parsedCount,
                statusLabel: ok ? "HTTP \(probeResponse.statusCode) · \(ms)ms" : "HTTP \(probeResponse.statusCode)",
                errorDetail: ok ? nil : "远端返回状态码 \(probeResponse.statusCode)"
            )
        } catch is CancellationError {
            let ms = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            return AiWorkshopProbeOutcome(
                candidateId: candidateId,
                reachable: false,
                latencyMs: ms,
                itemCount: 0,
                statusLabel: "已取消",
                errorDetail: "探测已取消"
            )
        } catch {
            let ms = max(1, Int((DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000))
            return AiWorkshopProbeOutcome(
                candidateId: candidateId,
                reachable: false,
                latencyMs: ms,
                itemCount: 0,
                statusLabel: "连接失败",
                errorDetail: error.localizedDescription
            )
        }
    }

    private func loadScriptContent(for candidate: AiWorkshopCandidate) -> String {
        if let data = candidate.extJson.data(using: .utf8),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
           let script = obj["script"] as? String,
           !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return script
        }
        if let path = candidate.sandboxScriptPath,
           !path.isEmpty,
           let fileData = try? Data(contentsOf: URL(fileURLWithPath: path))
        {
            return ConfigDecoder.decodeText(fileData)
        }
        return ""
    }

    private func buildProbeSite(from candidate: AiWorkshopCandidate) -> CmsSite {
        CmsSite(
            key: candidate.key,
            name: candidate.name,
            type: candidate.type,
            api: candidate.api,
            ext: candidate.extJson,
            group: "AI 造源工坊",
            isPrivate: false,
            subscriptionId: "ai_workshop_probe"
        )
    }

    // MARK: - Security & Utility Helpers

    private func enforceAccessGates(isPrivateSpace: Bool) throws {
        guard !isPrivateSpace else {
            throw MarcoError.unsupported("隐私空间安全熔断：已禁止 AI 多格式造源工坊")
        }
        guard aiService.isLabUnlocked() else {
            throw MarcoError.unsupported("需先通过 Ed25519 实验室通行证验证")
        }
    }

    private static func deduplicateCandidates(_ input: [AiWorkshopCandidate]) -> [AiWorkshopCandidate] {
        var out: [AiWorkshopCandidate] = []
        var seen = Set<String>()
        for cand in input {
            let sig: String
            switch cand.kind {
            case .pythonScript, .jsScript, .drpyRule:
                sig = "\(cand.kind.rawValue)|\(cand.sandboxScriptPath ?? cand.api)|\(cand.key)"
            case .livePlaylist:
                if let url = cand.remoteUrl, !url.isEmpty {
                    sig = "live_url|\(url.lowercased())"
                } else {
                    sig = "live_inline|\(cand.sourceFileName)|\(cand.name)|\(cand.liveChannels.count)"
                }
            case .vodSite, .remoteConfigUrl:
                sig = "\(cand.kind.rawValue)|\((cand.remoteUrl ?? cand.api).lowercased())|\(cand.key.lowercased())"
            }
            if seen.insert(sig).inserted {
                out.append(cand)
            }
        }
        return out
    }

    private static func isValidHttpUrl(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty
        else { return false }
        return true
    }

    private static func fileExtensionLower(from name: String) -> String {
        let last = (name as NSString).lastPathComponent
        guard let dot = last.lastIndex(of: "."), dot < last.index(before: last.endIndex) else {
            return ""
        }
        return String(last[last.index(after: dot)...]).lowercased()
    }

    private static func fileStem(from name: String, fallback: String) -> String {
        let last = (name as NSString).lastPathComponent
        if let dot = last.lastIndex(of: "."), dot > last.startIndex {
            let stem = String(last[..<dot]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stem.isEmpty { return stem }
        }
        let clean = last.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? fallback : clean
    }

    private static func sanitizeFileComponent(_ raw: String, fallback: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        var out = ""
        for scalar in raw.unicodeScalars {
            if allowed.contains(scalar) || (scalar.value >= 0x4E00 && scalar.value <= 0x9FFF) {
                out.unicodeScalars.append(scalar)
            } else {
                out.append("_")
            }
            if out.count >= 48 { break }
        }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return trimmed.isEmpty ? fallback : trimmed
    }

    private static func inferNameFromUrl(_ rawUrl: String) -> String {
        guard let parsed = URL(string: rawUrl) else { return "网络源" }
        let lastSeg = parsed.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        if !lastSeg.isEmpty && lastSeg != "/" && lastSeg != "vod" && lastSeg != "api.php" {
            return fileStem(from: lastSeg, fallback: parsed.host ?? "网络源")
        }
        return parsed.host ?? "网络源"
    }

    private static func makeStableKey(prefix: String, seed: String) -> String {
        var h: UInt32 = 0x811C_9DC5
        for unit in seed.utf16 {
            h ^= UInt32(unit)
            h = (h &* 0x0100_0193) & 0x7FFF_FFFF
        }
        return "\(prefix)_\(String(h, radix: 36))"
    }

    private static func makeCandidateId(prefix: String, seed: String) -> String {
        makeStableKey(prefix: prefix, seed: seed)
    }

    private static func encodeJsonDictionary(_ dict: [String: String]) -> String {
        guard let data = try? JSONSerialization.data(
            withJSONObject: dict,
            options: [.sortedKeys, .withoutEscapingSlashes]
        ) else {
            return ""
        }
        return String(decoding: data, as: UTF8.self)
    }

    private static func serializeExtField(_ raw: Any?) -> String {
        guard let raw = raw, !(raw is NSNull) else { return "" }
        if let s = raw as? String { return s }
        if JSONSerialization.isValidJSONObject(raw),
           let data = try? JSONSerialization.data(withJSONObject: raw, options: [.sortedKeys, .withoutEscapingSlashes])
        {
            return String(decoding: data, as: UTF8.self)
        }
        return ""
    }

    private static func cleanText(_ any: Any?) -> String {
        guard let any = any, !(any is NSNull) else { return "" }
        if let s = any as? String { return s.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let n = any as? NSNumber { return n.stringValue }
        return ""
    }

    private static func parseIntValue(_ any: Any?) -> Int? {
        guard let any = any, !(any is NSNull) else { return nil }
        if let n = any as? NSNumber { return n.intValue }
        if let s = any as? String { return Int(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func firstNonEmpty(_ values: String...) -> String {
        for v in values {
            let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }
}
