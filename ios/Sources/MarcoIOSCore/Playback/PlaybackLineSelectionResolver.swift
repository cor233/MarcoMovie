// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
// Marco Movie iOS — Deterministic Playback Line Selection & Stage 1/2 Preservation Resolver

import Foundation

/// Stable identity snapshot of a playback line (`CmsLine`) used to keep the user's chosen line
/// locked across netdisk priority sorting, Stage 1 -> Stage 2 share-link expansion, and
/// Stage 1 Detail -> Stage 2 Mini-Player handoff.
public struct SelectedLineSnapshot: Equatable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let canonicalShareKey: String
    public let driveKey: String
    public let fallbackIndex: Int

    public init(
        id: String,
        name: String,
        canonicalShareKey: String = "",
        driveKey: String = "",
        fallbackIndex: Int = 0
    ) {
        self.id = id.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.canonicalShareKey = canonicalShareKey.trimmingCharacters(in: .whitespacesAndNewlines)
        self.driveKey = driveKey.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        self.fallbackIndex = fallbackIndex
    }

    public static func capture(from lines: [CmsLine], index: Int) -> SelectedLineSnapshot? {
        guard lines.indices.contains(index) else { return nil }
        return capture(from: lines[index], index: index)
    }

    public static func capture(from line: CmsLine, index: Int) -> SelectedLineSnapshot {
        SelectedLineSnapshot(
            id: line.id,
            name: line.name,
            canonicalShareKey: PlaybackLineSelectionResolver.canonicalShareKey(for: line),
            driveKey: line.netdiskDriveKey ?? "",
            fallbackIndex: index
        )
    }
}

/// Pure, deterministic line-selection resolver shared across Detail, Split Mini-Player,
/// and Fullscreen Cinema Player so an explicitly tapped line NEVER snaps back to line 0.
public enum PlaybackLineSelectionResolver {
    /// Extracts a normalized share-link or canonical episode identity key from a `CmsLine`.
    /// Handles Stage 2 expanded IDs (`"<rawId>|<canonicalUrl>"`) as well as netdisk share URLs.
    public static func canonicalShareKey(for line: CmsLine) -> String {
        let trimmedId = line.id.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pipeIdx = trimmedId.firstIndex(of: "|") {
            let suffix = trimmedId[trimmedId.index(after: pipeIdx)...]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !suffix.isEmpty {
                return suffix.lowercased()
            }
        }
        guard let firstUrl = line.episodes.first?.url.trimmingCharacters(in: .whitespacesAndNewlines),
              !firstUrl.isEmpty
        else {
            return ""
        }
        if let extracted = extractShareIdentifier(from: firstUrl), !extracted.isEmpty {
            return extracted
        }
        return ""
    }

    private static func extractShareIdentifier(from rawUrl: String) -> String? {
        let trimmed = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Handle custom netdisk scheme URLs such as `mmquark://...`, `mm115://...`, `mmwogg://...`
        if let comps = URLComponents(string: trimmed) {
            let scheme = (comps.scheme ?? "").lowercased()
            if scheme.hasPrefix("mm") {
                if let share = comps.queryItems?.first(where: {
                    let k = $0.name.lowercased()
                    return k == "shareurl" || k == "share_url" || k == "url" || k == "pwd_id" || k == "sharecode" || k == "share_id"
                })?.value?.trimmingCharacters(in: .whitespacesAndNewlines), !share.isEmpty {
                    return normalizeShareUrl(share)
                }
                let hostAndPath = [comps.host ?? "", comps.path].joined().trimmingCharacters(in: .whitespacesAndNewlines)
                if !hostAndPath.isEmpty {
                    return "\(scheme)://\(hostAndPath)".lowercased()
                }
            } else if scheme == "http" || scheme == "https" {
                let host = (comps.host ?? "").lowercased()
                if host.contains("quark.cn") || host.contains("uc.cn") || host.contains("baidu.com")
                    || host.contains("alipan.com") || host.contains("aliyundrive.com")
                    || host.contains("115.com") || host.contains("115cdn.com") || host.contains("anxia.com")
                    || host.contains("xunlei.com") || host.contains("guangyapan.com")
                    || host.contains("189.cn") || host.contains("139.com")
                    || host.contains("123pan") || host.contains("123684") || host.contains("123865")
                    || host.contains("pikpak")
                {
                    return normalizeShareUrl(trimmed)
                }
            }
        }
        return nil
    }

    private static func normalizeShareUrl(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hashIdx = s.firstIndex(of: "#") {
            s = String(s[..<hashIdx])
        }
        if let qIdx = s.firstIndex(of: "?") {
            s = String(s[..<qIdx])
        }
        while s.hasSuffix("/") {
            s.removeLast()
        }
        return s.lowercased()
    }

    /// Strips trailing numeric suffix emitted when Stage 2 splits a multi-share line
    /// (e.g. `"夸克 1"` -> `"夸克"`, `"115网盘#2"` -> `"115网盘"`).
    public static func normalizedBaseLineName(_ name: String) -> String {
        var s = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return "" }
        if let range = s.range(
            of: #"(?:\s*(?:[#\-_]|线路)?\s*\d+|\s*[\(（]\d+[\)）])$"#,
            options: .regularExpression
        ) {
            let stripped = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !stripped.isEmpty {
                s = stripped
            }
        }
        return s
    }

    /// Attempts to relocate a previously captured `SelectedLineSnapshot` inside an updated
    /// (re-sorted or Stage 2 expanded) `lines` array.
    public static func matchPreservedLineIndex(
        snapshot: SelectedLineSnapshot,
        in lines: [CmsLine],
        allowFallbackIndex: Bool = false
    ) -> Int? {
        guard !lines.isEmpty else { return nil }

        // 1. Exact line ID match
        if !snapshot.id.isEmpty,
           let exactIdIdx = lines.firstIndex(where: {
               $0.id.trimmingCharacters(in: .whitespacesAndNewlines) == snapshot.id
           })
        {
            return exactIdIdx
        }

        // 2. Stage 1 -> Stage 2 expanded ID prefix match (`rawId` <-> `rawId|canonicalUrl`)
        if !snapshot.id.isEmpty {
            let prefixMatches = lines.indices.filter { idx in
                let candId = lines[idx].id.trimmingCharacters(in: .whitespacesAndNewlines)
                return candId.hasPrefix("\(snapshot.id)|") || snapshot.id.hasPrefix("\(candId)|")
            }
            if !prefixMatches.isEmpty {
                if !snapshot.canonicalShareKey.isEmpty,
                   let shareHit = prefixMatches.first(where: { canonicalShareKey(for: lines[$0]) == snapshot.canonicalShareKey })
                {
                    return shareHit
                }
                if !snapshot.name.isEmpty,
                   let nameHit = prefixMatches.first(where: {
                       lines[$0].name.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(snapshot.name) == .orderedSame
                   })
                {
                    return nameHit
                }
                return prefixMatches.min(by: { abs($0 - snapshot.fallbackIndex) < abs($1 - snapshot.fallbackIndex) })
            }
        }

        // 3. Shared canonical netdisk share key match
        if !snapshot.canonicalShareKey.isEmpty {
            let shareMatches = lines.indices.filter { canonicalShareKey(for: lines[$0]) == snapshot.canonicalShareKey }
            if !shareMatches.isEmpty {
                return shareMatches.min(by: { abs($0 - snapshot.fallbackIndex) < abs($1 - snapshot.fallbackIndex) })
            }
        }

        // 4. Exact trimmed case-insensitive name match
        if !snapshot.name.isEmpty {
            let exactNameMatches = lines.indices.filter {
                lines[$0].name.trimmingCharacters(in: .whitespacesAndNewlines)
                    .caseInsensitiveCompare(snapshot.name) == .orderedSame
            }
            if !exactNameMatches.isEmpty {
                return exactNameMatches.min(by: { abs($0 - snapshot.fallbackIndex) < abs($1 - snapshot.fallbackIndex) })
            }
        }

        // 5. Base line name match (handles `"夸克"` <-> `"夸克 1"` Stage 2 expansion)
        let targetBase = normalizedBaseLineName(snapshot.name)
        if !targetBase.isEmpty {
            let baseMatches = lines.indices.filter { normalizedBaseLineName(lines[$0].name) == targetBase }
            if !baseMatches.isEmpty {
                return baseMatches.min(by: { abs($0 - snapshot.fallbackIndex) < abs($1 - snapshot.fallbackIndex) })
            }
        }

        // 6. Optional bounded fallback index (only when drive key is compatible)
        if allowFallbackIndex, lines.indices.contains(snapshot.fallbackIndex) {
            if snapshot.driveKey.isEmpty || (lines[snapshot.fallbackIndex].netdiskDriveKey ?? "").lowercased() == snapshot.driveKey {
                return snapshot.fallbackIndex
            }
        }

        return nil
    }

    /// Resolves the active line index with strict precedence:
    /// 1. Explicit user tap (`userExplicitlySelected == true`) ALWAYS wins — never reverted by watch history,
    ///    `preferredLine`, or unlogged netdisk tier checks.
    /// 2. Handoff / preserved initial snapshot (e.g., Detail -> Mini-Player transition).
    /// 3. Matching watch history line.
    /// 4. User global `preferredLine` setting (if playable and non-empty).
    /// 5. Best playable line according to `CmsClient.netdiskLinePlayabilityTier`.
    public static func resolveLineIndex(
        in lines: [CmsLine],
        currentIndex: Int,
        userExplicitlySelected: Bool,
        explicitSnapshot: SelectedLineSnapshot?,
        preferredInitialSnapshot: SelectedLineSnapshot? = nil,
        historyLineId: String? = nil,
        historyLineName: String? = nil,
        preferredLineKeyword: String? = nil,
        loggedInDrives: Set<String>
    ) -> Int {
        guard !lines.isEmpty else { return 0 }

        // 1. Explicit user selection NEVER snaps back!
        if userExplicitlySelected {
            if let snap = explicitSnapshot,
               let matched = matchPreservedLineIndex(snapshot: snap, in: lines, allowFallbackIndex: false)
            {
                return matched
            }
            if lines.indices.contains(currentIndex) {
                return currentIndex
            }
        }

        let bestIdx = bestPlayableLineIndex(in: lines, loggedInDrives: loggedInDrives)
        let bestTier = CmsClient.netdiskLinePlayabilityTier(lines[bestIdx], loggedInDrives: loggedInDrives)
        let anyNonEmpty = lines.contains(where: { !$0.episodes.isEmpty })

        // 2. Preserved initial snapshot (when user did not explicitly click yet, e.g. handoff)
        if let initSnap = preferredInitialSnapshot,
           let matched = matchPreservedLineIndex(snapshot: initSnap, in: lines, allowFallbackIndex: false)
        {
            let line = lines[matched]
            let tier = CmsClient.netdiskLinePlayabilityTier(line, loggedInDrives: loggedInDrives)
            if !(tier >= 3 && bestTier < 3) && !(line.episodes.isEmpty && anyNonEmpty) {
                return matched
            }
        }

        // 3. Watch history
        let cleanHistId = (historyLineId ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanHistName = (historyLineName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanHistId.isEmpty || !cleanHistName.isEmpty {
            let histSnap = SelectedLineSnapshot(id: cleanHistId, name: cleanHistName, fallbackIndex: 0)
            if let matched = matchPreservedLineIndex(snapshot: histSnap, in: lines, allowFallbackIndex: false) {
                let matchedLine = lines[matched]
                if !matchedLine.episodes.isEmpty || !anyNonEmpty {
                    return matched
                }
            }
        }

        // 4. Global preferred line keyword
        let prefLine = (preferredLineKeyword ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !prefLine.isEmpty,
           let idx = lines.firstIndex(where: { $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == prefLine })
        {
            let candidate = lines[idx]
            let candidateTier = CmsClient.netdiskLinePlayabilityTier(candidate, loggedInDrives: loggedInDrives)
            let isUnloggedWithBetter = candidateTier >= 3 && bestTier < 3
            let isEmptyWithNonEmpty = candidate.episodes.isEmpty && anyNonEmpty
            if !isUnloggedWithBetter && !isEmptyWithNonEmpty {
                return idx
            }
        }

        return bestIdx
    }

    public static func bestPlayableLineIndex(in lines: [CmsLine], loggedInDrives: Set<String>) -> Int {
        guard !lines.isEmpty else { return 0 }
        var bestIndex = 0
        var bestTier = Int.max
        for idx in lines.indices {
            let tier = CmsClient.netdiskLinePlayabilityTier(lines[idx], loggedInDrives: loggedInDrives)
            if tier < bestTier {
                bestTier = tier
                bestIndex = idx
                if bestTier == 0 { break }
            }
        }
        return bestIndex
    }

    /// Automatic failover to another line is ONLY permitted when playback was launched automatically
    /// (not when the user explicitly tapped a specific line to try or authorize it).
    public static func shouldAutoFailoverOnPlaybackError(userExplicitlySelectedLine: Bool) -> Bool {
        !userExplicitlySelectedLine
    }
}
