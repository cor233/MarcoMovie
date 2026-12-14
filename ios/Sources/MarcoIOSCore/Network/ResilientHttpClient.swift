// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only

import Darwin
import Foundation

/// Normalizes and classifies cloud share links across Quark, UC, Baidu, AliyunDrive, and 115.
public enum CloudShareUrlNormalizer {
    private static let maxInputBytes = 16 * 1024

    private static let quarkHosts: Set<String> = [
        "pan.quark.cn",
        "drive.quark.cn",
        "pan.quark.com",
        "quark.cn",
    ]

    private static let aliHosts: Set<String> = [
        "www.alipan.com",
        "alipan.com",
        "www.aliyundrive.com",
        "aliyundrive.com",
    ]

    private static let drive115Hosts: Set<String> = [
        "115.com",
        "www.115.com",
        "115cdn.com",
        "www.115cdn.com",
        "anxia.com",
        "www.anxia.com",
    ]

    public static func cloudProviderForHost(_ host: String) -> String? {
        let normalized = DohResolver.stripHostBrackets(host)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        if quarkHosts.contains(normalized) { return "quark" }
        if normalized == "drive.uc.cn" || normalized == "fast.uc.cn" { return "uc" }
        if normalized == "pan.baidu.com" { return "baidu" }
        if aliHosts.contains(normalized) { return "ali" }
        if drive115Hosts.contains(normalized) { return "115" }
        return extraSixCloudProviderForHost(normalized)
    }

    public static func cloudProviderForUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let lower = trimmed.lowercased()
        if lower.hasPrefix("mmquark://") || lower.hasPrefix("mmwogg://quark") || lower.hasPrefix("mmcloud://quark") {
            return "quark"
        }
        if lower.hasPrefix("mmwogg://uc") || lower.hasPrefix("mmcloud://uc") {
            return "uc"
        }
        if lower.hasPrefix("mmwogg://baidu") || lower.hasPrefix("mmcloud://baidu") {
            return "baidu"
        }
        if lower.hasPrefix("mmwogg://ali") || lower.hasPrefix("mmcloud://ali") {
            return "ali"
        }
        if lower.hasPrefix("mm115://") || lower.hasPrefix("mmwogg://115") || lower.hasPrefix("mmcloud://115") {
            return "115"
        }
        if let extra = extraSixCloudProviderForCustomScheme(lower) {
            return extra
        }
        if let normalized = try? normalizeCloudShareUrl(trimmed),
           let url = URL(string: normalized),
           let host = url.host
        {
            return cloudProviderForHost(host)
        }
        if let url = URL(string: trimmed), let host = url.host {
            return cloudProviderForHost(host)
        }
        return nil
    }

    /// Strict share-only provider check matching Flutter's `ResilientHttpClient.cloudProviderForShare`.
    public static func cloudProviderForShare(_ raw: String) -> String? {
        guard let normalized = try? normalizeCloudShareUrl(raw),
              let url = URL(string: normalized),
              let host = url.host
        else {
            return nil
        }
        return cloudProviderForHost(host)
    }

    private static let passcodeQueryKeys: [String] = [
        "pwd",
        "passcode",
        "password",
        "share_pwd",
        "sharepwd",
        "accesscode",
        "receive_code",
        "pass_code",
    ]

    private static let chinesePasscodeRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"(?:提取密码|提取码|访问码|密码|口令)\s*[:：=]?\s*([A-Za-z0-9]{4,6})(?![A-Za-z0-9])"#,
            options: [.caseInsensitive]
        )
    }()

    private static let englishPasscodeRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"(?:^|[^A-Za-z0-9_])(?:share_pwd|sharepwd|passcode|password|accesscode|receive_code|pass_code|pwd)\s*(?:[:：=]|\s)\s*([A-Za-z0-9]{4,6})(?![A-Za-z0-9])"#,
            options: [.caseInsensitive]
        )
    }()

    private static let englishCodeKeyRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"(?:^|[^A-Za-z0-9_])code\s*[:：=]\s*([A-Za-z0-9]{4,6})(?![A-Za-z0-9])"#,
            options: [.caseInsensitive]
        )
    }()

    private static let chinesePasscodeLabelOnlyRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"(?:提取密码|提取码|访问码|密码|口令)"#,
            options: [.caseInsensitive]
        )
    }()

    private static let englishPasscodeLabelOnlyRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"(?:^|[\s,;|(\[【（])(?:share_pwd|sharepwd|passcode|password|accesscode|receive_code|pass_code|pwd)\s*[:：=]"#,
            options: [.caseInsensitive]
        )
    }()

    private static let fragmentKeyedPasscodeRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"(?:^|[?&#])(?:share_pwd|sharepwd|passcode|password|accesscode|receive_code|pass_code|pwd)=([A-Za-z0-9]{4,6})(?:&|$)"#,
            options: [.caseInsensitive]
        )
    }()

    private static let bareFragmentPasscodeRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"https?://[^\s<>"'\u4e00-\u9fff，。；！？（）【】|$]+#([A-Za-z0-9]{4})(?=$|[\s,;)】\]）])"#,
            options: [.caseInsensitive]
        )
    }()

    private static let trailingDelimiterPasscodeRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"https?://[^\s<>"'\u4e00-\u9fff，。；！？（）【】|$]+[|$]([A-Za-z0-9]{4})(?=$|[\s,;)】\]）])"#,
            options: [.caseInsensitive]
        )
    }()

    private static let tailOnlyDelimiterPasscodeRegex: NSRegularExpression = {
        try! NSRegularExpression(
            pattern: #"^[|$]([A-Za-z0-9]{4})(?=$|[\s,;)】\]）])"#,
            options: [.caseInsensitive]
        )
    }()

    private static func isValidPasscodeToken(_ value: String) -> Bool {
        matchesFull(value, pattern: #"^[A-Za-z0-9]{4,6}$"#)
    }

    private static func isTianyiCodeShareContext(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("189.cn") && (lower.contains("/web/share") || lower.contains("/t?") || lower.contains("#") && lower.contains("code="))
    }

    private static func firstCapture(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> String? {
        let range = NSRange(text.startIndex..., in: text)
        guard let m = regex.firstMatch(in: text, range: range),
              group < m.numberOfRanges,
              let r = Range(m.range(at: group), in: text)
        else {
            return nil
        }
        return String(text[r])
    }

    private static func allCaptures(_ regex: NSRegularExpression, in text: String, group: Int = 1) -> [String] {
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap { m -> String? in
            guard group < m.numberOfRanges, let r = Range(m.range(at: group), in: text) else { return nil }
            return String(text[r])
        }
    }

    /// Extracts a 4-6 char alphanumeric share passcode from any common format:
    /// Chinese labels (`提取码`/`访问码`/`密码`/`提取密码`/`口令`, with or without colon/space),
    /// English keys (`pwd`/`passcode`/`password`/`code`/`share_pwd`/`sharepwd`/`accesscode`/
    /// `receive_code`/`pass_code`), hash fragments (`#pwd=xxxx` or bare `#xxxx`),
    /// trailing single pipe/dollar (`url|xxxx`, `url$xxxx`), or bracketed prefixes (`夸克[提取码:8888]$url`).
    public static func extractPasscode(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Direct URL query parameter check
        if let comps = URLComponents(string: trimmed), let items = comps.queryItems {
            let isTianyi = (comps.host.flatMap { cloudProviderForHost($0) }) == "tianyi"
            for key in passcodeQueryKeys {
                if let val = items.first(where: { $0.name.lowercased() == key })?.value?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   isValidPasscodeToken(val)
                {
                    return val
                }
            }
            if !isTianyi,
               let codeVal = items.first(where: { $0.name.lowercased() == "code" })?.value?
                   .trimmingCharacters(in: .whitespacesAndNewlines),
               isValidPasscodeToken(codeVal)
            {
                return codeVal
            }
        }

        // 2. Explicit Chinese passcode labels (including no-colon adjacent & bracketed prefix labels)
        if let hit = firstCapture(chinesePasscodeRegex, in: trimmed), isValidPasscodeToken(hit) {
            return hit
        }

        // 3. Explicit English passcode keys (including ?pwd=, #pwd=, pwd: xxxx, pwd xxxx)
        if let hit = firstCapture(englishPasscodeRegex, in: trimmed), isValidPasscodeToken(hit) {
            return hit
        }
        if !isTianyiCodeShareContext(trimmed),
           let hit = firstCapture(englishCodeKeyRegex, in: trimmed),
           isValidPasscodeToken(hit)
        {
            return hit
        }

        // 4. Bare 4-char hash fragment `#xxxx` (never matching `#/list/share/...`)
        if let hit = firstCapture(bareFragmentPasscodeRegex, in: trimmed), hit.count == 4 {
            return hit
        }

        // 5. Trailing single pipe `|xxxx` or single dollar `$xxxx` (strictly 4 alphanumeric chars, never `$$$`)
        if let hit = firstCapture(trailingDelimiterPasscodeRegex, in: trimmed), hit.count == 4 {
            return hit
        }

        return nil
    }

    /// Attaches a passcode extracted from `context` (such as episode name or line name) onto `url`
    /// if `url` does not already contain a passcode.
    public static func attachPasscodeIfMissing(_ url: String, context: String) -> String {
        let trimmedUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUrl.isEmpty else { return url }
        if extractPasscode(from: trimmedUrl) != nil {
            return trimmedUrl
        }
        guard let passcode = extractPasscode(from: context), !passcode.isEmpty else {
            return trimmedUrl
        }

        let lower = trimmedUrl.lowercased()
        for prefix in ["mmshare://", "push://"] {
            if lower.hasPrefix(prefix) {
                let body = String(trimmedUrl.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                let bodyLower = body.lowercased()
                if bodyLower.hasPrefix("http://") || bodyLower.hasPrefix("https://") {
                    let attachedInner = attachPasscodeIfMissing(body, context: context)
                    return "\(String(trimmedUrl.prefix(prefix.count)))\(attachedInner)"
                }
            }
        }

        if var comps = URLComponents(string: trimmedUrl) {
            var items = comps.queryItems ?? []
            let alreadyHas = items.contains { item in
                let key = item.name.lowercased()
                return passcodeQueryKeys.contains(key) && !(item.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            if !alreadyHas {
                items.append(URLQueryItem(name: "pwd", value: passcode))
                comps.queryItems = items
                if let rebuilt = comps.string {
                    return rebuilt
                }
            }
            return trimmedUrl
        }

        return "\(trimmedUrl) 提取码:\(passcode)"
    }

    /// Extracts and normalizes a supported netdisk share URL (including optional 4-6 char passcode
    /// such as `提取码: xxxx`, `提取码xxxx`, `访问码`, `密码`, `口令`, `pwd=xxxx`, `#pwd=xxxx`,
    /// `#xxxx`, `url|xxxx`, `url$xxxx`, `label[提取码:xxxx]$url`, Baidu `/share/init?surl=...` -> `/s/1...`,
    /// and Quark/UC `#/list/share/<dir>` fragments).
    public static func normalizeCloudShareUrl(
        _ raw: String,
        strictClipboard: Bool = false
    ) throws -> String? {
        try normalizeCloudShareUrlInternal(raw, strictClipboard: strictClipboard, depth: 0)
    }

    private static func normalizeCloudShareUrlInternal(
        _ raw: String,
        strictClipboard: Bool,
        depth: Int
    ) throws -> String? {
        guard depth <= 6 else { return nil }
        if raw.utf8.count > maxInputBytes {
            if strictClipboard { throw MarcoError.invalidFormat("分享信息过长") }
            return nil
        }

        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        if !strictClipboard,
           let unwrapped = Self.unwrapCustomSchemeShareWrapper(text),
           unwrapped != text
        {
            return try normalizeCloudShareUrlInternal(unwrapped, strictClipboard: false, depth: depth + 1)
        }

        let schemeRegex = try NSRegularExpression(pattern: #"https?://"#, options: [.caseInsensitive])
        let fullRange = NSRange(text.startIndex..., in: text)
        let schemeMatches = schemeRegex.matches(in: text, range: fullRange)
        if schemeMatches.isEmpty { return nil }
        if strictClipboard && schemeMatches.count != 1 {
            throw MarcoError.invalidFormat("分享链接不明确")
        }

        let urlRegex = try NSRegularExpression(
            pattern: #"https?://[^\s<>"'\u4e00-\u9fff，。；！？（）【】|$]+"#,
            options: [.caseInsensitive]
        )
        guard let urlMatch = urlRegex.firstMatch(in: text, range: fullRange),
              let urlRange = Range(urlMatch.range, in: text)
        else {
            if strictClipboard { throw MarcoError.invalidFormat("分享地址或提取码不明确") }
            return nil
        }

        var candidateLink = String(text[urlRange])
        while let last = candidateLink.last, ",;.|".contains(last) {
            candidateLink.removeLast()
        }
        guard !candidateLink.isEmpty,
              let comps = URLComponents(string: candidateLink),
              let scheme = comps.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = comps.host, !host.isEmpty,
              (comps.user ?? "").isEmpty,
              (comps.password ?? "").isEmpty,
              (comps.port == nil || comps.port == 80 || comps.port == 443)
        else {
            if strictClipboard { throw MarcoError.invalidFormat("分享地址或提取码不明确") }
            return nil
        }

        guard let provider = cloudProviderForHost(host) else {
            return strictClipboard ? raw : nil
        }

        let prefixBeforeUrl = String(text[..<urlRange.lowerBound])
        let tailAfterUrl = String(text[urlRange.upperBound...])
        let outsideText = [prefixBeforeUrl, tailAfterUrl].filter { !$0.isEmpty }.joined(separator: " ")

        let hasChineseCodeLabel = chinesePasscodeLabelOnlyRegex.firstMatch(
            in: outsideText,
            range: NSRange(outsideText.startIndex..., in: outsideText)
        ) != nil
        let hasEnglishCodeLabel = englishPasscodeLabelOnlyRegex.firstMatch(
            in: outsideText,
            range: NSRange(outsideText.startIndex..., in: outsideText)
        ) != nil
        let hasCodeLabel = hasChineseCodeLabel || hasEnglishCodeLabel

        var outsideCodes = allCaptures(chinesePasscodeRegex, in: outsideText)
        if outsideCodes.isEmpty {
            outsideCodes = allCaptures(englishPasscodeRegex, in: outsideText)
        }
        if outsideCodes.isEmpty && provider != "tianyi" {
            outsideCodes = allCaptures(englishCodeKeyRegex, in: outsideText)
        }

        if strictClipboard && text.contains("提取码") && outsideCodes.count != 1 {
            throw MarcoError.invalidFormat("分享地址或提取码不明确")
        }
        let pwdQueryItems = (comps.queryItems ?? []).filter { $0.name.lowercased() == "pwd" }
        if strictClipboard && pwdQueryItems.count > 1 {
            throw MarcoError.invalidFormat("分享地址或提取码不明确")
        }

        var extraPwd: String?
        if outsideCodes.count == 1 {
            extraPwd = outsideCodes[0]
        } else if !strictClipboard, let firstOutside = outsideCodes.first {
            extraPwd = firstOutside
        }
        if extraPwd == nil, let tailPipeOrDollar = firstCapture(tailOnlyDelimiterPasscodeRegex, in: tailAfterUrl) {
            extraPwd = tailPipeOrDollar
        }
        if extraPwd == nil, let fragment = comps.fragment, !fragment.isEmpty {
            if let fragPwd = firstCapture(fragmentKeyedPasscodeRegex, in: fragment) {
                extraPwd = fragPwd
            } else if provider != "yidong" && provider != "guangya" && provider != "tianyi",
                      matchesFull(fragment, pattern: #"^[A-Za-z0-9]{4}$"#)
            {
                extraPwd = fragment
            }
        }

        var normalized = comps
        let originalPath = comps.path

        if provider == "baidu" && originalPath == "/share/init" {
            let surl = (comps.queryItems ?? [])
                .first(where: { $0.name == "surl" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard Self.matchesFull(surl, pattern: #"^[A-Za-z0-9_-]{3,80}$"#) else {
                if strictClipboard { throw MarcoError.invalidFormat("分享地址或提取码不明确") }
                return nil
            }
            let fullId = surl.hasPrefix("1") ? surl : "1\(surl)"
            normalized.path = "/s/\(fullId)"
            let remaining = (comps.queryItems ?? []).filter { $0.name != "surl" }
            normalized.queryItems = remaining.isEmpty ? nil : remaining
        } else if provider == "ali" {
            let segs = originalPath.split(separator: "/").map(String.init)
            let validAliPath = segs.count >= 2
                && segs[0] == "s"
                && Self.matchesFull(segs[1], pattern: #"^[A-Za-z0-9_-]{1,160}$"#)
                && (segs.count == 2
                    || (segs.count == 4
                        && segs[2] == "folder"
                        && Self.matchesFull(segs[3], pattern: #"^[A-Za-z0-9_-]{1,160}$"#)))
            if !validAliPath {
                if strictClipboard { throw MarcoError.invalidFormat("分享地址或提取码不明确") }
                return nil
            }
        } else if provider == "115" {
            guard Self.matchesFull(originalPath, pattern: #"^/s/[A-Za-z0-9_-]{1,128}/?$"#) else {
                if strictClipboard { throw MarcoError.invalidFormat("分享地址或提取码不明确") }
                return nil
            }
        } else if ["xunlei", "guangya", "tianyi", "yidong", "pan123", "pikpak"].contains(provider) {
            guard Self.isValidExtraSixCloudSharePath(provider: provider, comps: comps) else {
                if strictClipboard { throw MarcoError.invalidFormat("分享地址或提取码不明确") }
                return nil
            }
        } else {
            guard Self.matchesFull(
                originalPath,
                pattern: #"^/s/[A-Za-z0-9_-]{1,128}(?:/folder/[A-Za-z0-9_-]{1,128})?/?$"#
            ) else {
                if strictClipboard { throw MarcoError.invalidFormat("分享地址或提取码不明确") }
                return nil
            }
        }

        let currentItems = normalized.queryItems ?? []
        let existingPwd: String? = {
            for key in passcodeQueryKeys {
                if let val = currentItems.first(where: { $0.name.lowercased() == key })?.value, !val.isEmpty {
                    return val
                }
            }
            if provider != "tianyi",
               let val = currentItems.first(where: { $0.name.lowercased() == "code" })?.value,
               isValidPasscodeToken(val)
            {
                return val
            }
            return nil
        }()

        if let extraPwd = extraPwd, !extraPwd.isEmpty {
            if let existing = existingPwd, !existing.isEmpty, existing != extraPwd {
                if strictClipboard { throw MarcoError.invalidFormat("分享提取码不一致") }
                return nil
            }
            if existingPwd == nil || existingPwd?.isEmpty == true {
                var items = currentItems
                items.append(URLQueryItem(name: "pwd", value: extraPwd))
                normalized.queryItems = items
            }
        } else if hasCodeLabel && strictClipboard && (existingPwd ?? "").isEmpty {
            throw MarcoError.invalidFormat("分享地址或提取码不明确")
        }

        let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if depth == 0 && candidateLink == trimmedRaw && extraPwd == nil && normalized.path == originalPath {
            return candidateLink
        }

        if let fragment = comps.fragment, !fragment.isEmpty, (provider == "quark" || provider == "uc") {
            let subFragRe = try NSRegularExpression(
                pattern: #"^(/list/share/[A-Za-z0-9_-]{1,128})(?:-[^?&#]*)?$"#,
                options: []
            )
            if let m = subFragRe.firstMatch(in: fragment, range: NSRange(fragment.startIndex..., in: fragment)),
               let r = Range(m.range(at: 1), in: fragment)
            {
                normalized.fragment = String(fragment[r])
                return normalized.url?.absoluteString
            }
        }

        let keepTianyiFragment: Bool = {
            guard provider == "tianyi", let frag = comps.fragment, !frag.isEmpty else { return false }
            let lower = frag.lowercased()
            return lower.contains("/t/") || lower.contains("code=")
        }()
        if provider != "yidong" && provider != "guangya" && !keepTianyiFragment {
            normalized.fragment = nil
        }
        return normalized.url?.absoluteString
    }

    private static let supportedCustomShareSchemes: [String] = [
        "mmwogg",
        "mmcloud",
        "mmquark",
        "mmshare",
        "push",
        "mm115",
        "mmxunlei",
        "mmguangya",
        "mmtianyi",
        "mmyidong",
        "mmpan123",
        "mm123",
        "mmpikpak",
    ]

    private static func hasUnencodedCustomOrHttpSchemePrefix(_ lower: String) -> Bool {
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") {
            return true
        }
        return supportedCustomShareSchemes.contains { lower.hasPrefix("\($0)://") }
    }

    private static func containsUnencodedCustomOrHttpScheme(_ lower: String) -> Bool {
        if lower.contains("http://") || lower.contains("https://") {
            return true
        }
        return supportedCustomShareSchemes.contains { lower.contains("\($0)://") }
    }

    private static func percentDecodeEmbeddedSchemeIfNeeded(_ raw: String) -> String {
        var current = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for _ in 0..<2 {
            let lower = current.lowercased()
            if containsUnencodedCustomOrHttpScheme(lower) {
                break
            }
            let looksEncodedScheme = lower.hasPrefix("http%3a")
                || lower.hasPrefix("https%3a")
                || supportedCustomShareSchemes.contains { lower.hasPrefix("\($0)%3a") }
                || lower.contains("%3a%2f%2f")
                || lower.contains("%253a%252f%252f")
            guard looksEncodedScheme,
                  let decoded = current.removingPercentEncoding?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !decoded.isEmpty,
                  decoded != current
            else {
                break
            }
            current = decoded
        }
        return current
    }

    private static func unwrapCustomSchemeShareWrapper(_ text: String) -> String? {
        let lower = text.lowercased()
        if !containsUnencodedCustomOrHttpScheme(lower) {
            let decoded = percentDecodeEmbeddedSchemeIfNeeded(text)
            if decoded != text {
                return decoded
            }
            return nil
        }

        if lower.hasPrefix("mmshare://") {
            return unwrapQueryOrDirectBody(text: text, scheme: "mmshare", allowPlainTextFallback: true)
        }
        if lower.hasPrefix("push://") {
            return unwrapQueryOrDirectBody(text: text, scheme: "push", allowPlainTextFallback: true)
        }
        if lower.hasPrefix("mmwogg://") {
            return unwrapQueryOrDirectBody(text: text, scheme: "mmwogg", allowPlainTextFallback: false)
                ?? synthesizeWrappedProviderShareUrl(text)
        }
        if lower.hasPrefix("mmcloud://") {
            return unwrapQueryOrDirectBody(text: text, scheme: "mmcloud", allowPlainTextFallback: false)
                ?? synthesizeWrappedProviderShareUrl(text)
        }
        if lower.hasPrefix("mmquark://") {
            return unwrapMmQuarkUrl(text)
        }
        if lower.hasPrefix("mm115://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mm115", host: "115.com", pathPrefix: "/s/")
        }
        if lower.hasPrefix("mmxunlei://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mmxunlei", host: "pan.xunlei.com", pathPrefix: "/s/")
        }
        if lower.hasPrefix("mmguangya://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mmguangya", host: "pan.guangyapan.com", pathPrefix: "/s/")
        }
        if lower.hasPrefix("mmtianyi://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mmtianyi", host: "cloud.189.cn", pathPrefix: "/t/")
        }
        if lower.hasPrefix("mmyidong://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mmyidong", host: "caiyun.139.com", pathPrefix: "/w/i/")
        }
        if lower.hasPrefix("mmpan123://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mmpan123", host: "www.123pan.com", pathPrefix: "/s/")
        }
        if lower.hasPrefix("mm123://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mm123", host: "www.123pan.com", pathPrefix: "/s/")
        }
        if lower.hasPrefix("mmpikpak://") {
            return unwrapDirectDriveSchemeUrl(text, scheme: "mmpikpak", host: "mypikpak.com", pathPrefix: "/s/")
        }
        return nil
    }

    private static func unwrapQueryOrDirectBody(
        text: String,
        scheme: String,
        allowPlainTextFallback: Bool
    ) -> String? {
        let prefix = "\(scheme)://"
        let body = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }

        let lowerBody = body.lowercased()
        if hasUnencodedCustomOrHttpSchemePrefix(lowerBody) {
            return body
        }

        if let fromQuery = unwrapWrappedShareQueryUrl(scheme: scheme, body: body) {
            return fromQuery
        }

        let decodedBody = percentDecodeEmbeddedSchemeIfNeeded(body)
        if decodedBody != body {
            if hasUnencodedCustomOrHttpSchemePrefix(decodedBody.lowercased()) {
                return decodedBody
            }
            if let fromDecodedQuery = unwrapWrappedShareQueryUrl(scheme: scheme, body: decodedBody) {
                return fromDecodedQuery
            }
            if allowPlainTextFallback {
                return decodedBody
            }
        }

        return allowPlainTextFallback ? body : nil
    }

    private static func extractOuterPasscode(from items: [URLQueryItem], allowCodeKey: Bool) -> String {
        for key in passcodeQueryKeys {
            if let val = items.first(where: { $0.name.lowercased() == key })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !val.isEmpty
            {
                return val
            }
        }
        if allowCodeKey,
           let val = items.first(where: { $0.name.lowercased() == "code" })?.value?
               .trimmingCharacters(in: .whitespacesAndNewlines),
           isValidPasscodeToken(val)
        {
            return val
        }
        return ""
    }

    private static func unwrapWrappedShareQueryUrl(scheme: String, body: String) -> String? {
        let lowerBody = body.lowercased()
        if hasUnencodedCustomOrHttpSchemePrefix(lowerBody) {
            return nil
        }
        if let comps = URLComponents(string: "\(scheme)://\(body)"),
           let items = comps.queryItems
        {
            let allowCode = comps.host?.lowercased() != "tianyi"
            let outerPass = extractOuterPasscode(from: items, allowCodeKey: allowCode)
            for key in ["share", "url", "link"] {
                if let rawVal = items.first(where: { $0.name.lowercased() == key })?.value?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !rawVal.isEmpty
                {
                    let decoded = percentDecodeEmbeddedSchemeIfNeeded(rawVal)
                    if decoded.contains("://") {
                        return outerPass.isEmpty
                            ? decoded
                            : attachPasscodeIfMissing(decoded, context: "pwd=\(outerPass)")
                    }
                }
            }
        }
        if let qIdx = body.firstIndex(of: "?") {
            let queryStr = String(body[body.index(after: qIdx)...])
            let pairs = queryStr.split(separator: "&", omittingEmptySubsequences: true)
            for key in ["share", "url", "link"] {
                for pair in pairs {
                    guard let eqIdx = pair.firstIndex(of: "=") else { continue }
                    let name = String(pair[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard name == key else { continue }
                    let rawVal = String(pair[pair.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !rawVal.isEmpty else { continue }
                    let decoded = percentDecodeEmbeddedSchemeIfNeeded(rawVal)
                    if decoded.contains("://") {
                        return decoded
                    }
                }
            }
        }
        return nil
    }

    private static func buildCanonicalHttpsShareUrl(
        host: String,
        pathPrefix: String,
        shareCode: String,
        passcode: String
    ) -> String? {
        guard matchesFull(shareCode, pattern: #"^[A-Za-z0-9_-]{1,160}$"#) else { return nil }
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = host
        comps.path = "\(pathPrefix)\(shareCode)"
        if !passcode.isEmpty {
            comps.queryItems = [URLQueryItem(name: "pwd", value: passcode)]
        }
        return comps.url?.absoluteString
    }

    /// Synthesizes canonical share URLs for parameter-form custom wrappers such as
    /// `mmwogg://quark?pwd_id=xxx&passcode=8888`, `mmcloud://uc?pwd_id=xxx`, or `mmwogg://ali?share_id=xxx`.
    private static func synthesizeWrappedProviderShareUrl(_ raw: String) -> String? {
        guard let comps = URLComponents(string: raw),
              let host = comps.host?.lowercased()
        else {
            return nil
        }
        let items = comps.queryItems ?? []
        func qVal(_ names: [String]) -> String {
            for name in names {
                if let val = items.first(where: { $0.name.lowercased() == name })?.value?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !val.isEmpty
                {
                    return val
                }
            }
            return ""
        }
        let pathParts = comps.path.split(separator: "/").map(String.init)
        let pathTail: String = {
            if let idx = pathParts.firstIndex(where: { ["s", "share", "t"].contains($0.lowercased()) }),
               idx + 1 < pathParts.count
            {
                return pathParts[idx + 1]
            }
            return pathParts.last ?? ""
        }()

        let allowCodeAsPass = host != "tianyi"
        let passcode = extractOuterPasscode(from: items, allowCodeKey: allowCodeAsPass)

        switch host {
        case "quark":
            let pwdId = qVal(["pwd_id", "share_id", "id"])
            let code = pwdId.isEmpty ? pathTail : pwdId
            return buildCanonicalHttpsShareUrl(host: "pan.quark.cn", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        case "uc":
            let pwdId = qVal(["pwd_id", "share_id", "id"])
            let code = pwdId.isEmpty ? pathTail : pwdId
            return buildCanonicalHttpsShareUrl(host: "drive.uc.cn", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        case "ali":
            let shareId = qVal(["share_id", "pwd_id", "id"])
            let code = shareId.isEmpty ? pathTail : shareId
            return buildCanonicalHttpsShareUrl(host: "www.alipan.com", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        case "baidu":
            let rawCode = qVal(["share_code", "share_id", "surl", "id"])
            let code = rawCode.isEmpty ? pathTail : rawCode
            guard !code.isEmpty else { return nil }
            let fullCode = code.hasPrefix("1") ? code : "1\(code)"
            return buildCanonicalHttpsShareUrl(host: "pan.baidu.com", pathPrefix: "/s/", shareCode: fullCode, passcode: passcode)
        case "115":
            let code = qVal(["share_code", "share_id", "id"]).isEmpty ? pathTail : qVal(["share_code", "share_id", "id"])
            return buildCanonicalHttpsShareUrl(host: "115.com", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        case "xunlei":
            let code = qVal(["share_code", "share_id", "id"]).isEmpty ? pathTail : qVal(["share_code", "share_id", "id"])
            return buildCanonicalHttpsShareUrl(host: "pan.xunlei.com", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        case "guangya":
            let code = qVal(["share_code", "share_id", "id"]).isEmpty ? pathTail : qVal(["share_code", "share_id", "id"])
            return buildCanonicalHttpsShareUrl(host: "pan.guangyapan.com", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        case "tianyi":
            let code = qVal(["share_code", "share_id", "code", "id"]).isEmpty ? pathTail : qVal(["share_code", "share_id", "code", "id"])
            return buildCanonicalHttpsShareUrl(host: "cloud.189.cn", pathPrefix: "/t/", shareCode: code, passcode: passcode)
        case "yidong":
            let code = qVal(["share_code", "share_id", "link_id", "id"]).isEmpty ? pathTail : qVal(["share_code", "share_id", "link_id", "id"])
            return buildCanonicalHttpsShareUrl(host: "caiyun.139.com", pathPrefix: "/w/i/", shareCode: code, passcode: passcode)
        case "pan123", "123":
            let code = qVal(["share_code", "share_key", "share_id", "id"]).isEmpty ? pathTail : qVal(["share_code", "share_key", "share_id", "id"])
            return buildCanonicalHttpsShareUrl(host: "www.123pan.com", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        case "pikpak":
            let code = qVal(["share_code", "share_id", "id"]).isEmpty ? pathTail : qVal(["share_code", "share_id", "id"])
            return buildCanonicalHttpsShareUrl(host: "mypikpak.com", pathPrefix: "/s/", shareCode: code, passcode: passcode)
        default:
            return nil
        }
    }

    private static func unwrapDirectDriveSchemeUrl(
        _ raw: String,
        scheme: String,
        host: String,
        pathPrefix: String
    ) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "\(scheme)://"
        guard trimmed.lowercased().hasPrefix(prefix) else { return nil }
        let body = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if hasUnencodedCustomOrHttpSchemePrefix(body.lowercased()) {
            return body
        }
        if let comps = URLComponents(string: trimmed) {
            let items = comps.queryItems ?? []
            let allowCodeAsPass = scheme != "mmtianyi"
            let passcode = extractOuterPasscode(from: items, allowCodeKey: allowCodeAsPass)
            func qVal(_ names: [String]) -> String {
                for name in names {
                    if let val = items.first(where: { $0.name.lowercased() == name })?.value?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !val.isEmpty
                    {
                        return val
                    }
                }
                return ""
            }
            let inner = qVal(["share", "url", "link"])
            if !inner.isEmpty {
                let decodedInner = percentDecodeEmbeddedSchemeIfNeeded(inner)
                if decodedInner.contains("://") {
                    return passcode.isEmpty
                        ? decodedInner
                        : attachPasscodeIfMissing(decodedInner, context: "pwd=\(passcode)")
                }
            }
            let decodedBody = percentDecodeEmbeddedSchemeIfNeeded(body)
            if hasUnencodedCustomOrHttpSchemePrefix(decodedBody.lowercased()) {
                return decodedBody
            }

            let codeKeys = scheme == "mmtianyi"
                ? ["share_code", "share_id", "pwd_id", "code", "id"]
                : ["share_code", "share_id", "share_key", "pwd_id", "id"]
            var shareCode = qVal(codeKeys)
            if shareCode.isEmpty {
                let parts = comps.path.split(separator: "/").map(String.init)
                if let idx = parts.firstIndex(where: { ["s", "share", "t"].contains($0.lowercased()) }),
                   idx + 1 < parts.count
                {
                    shareCode = parts[idx + 1]
                } else if let last = parts.last, !last.isEmpty {
                    shareCode = last
                }
            }
            if shareCode.isEmpty, let h = comps.host, !h.isEmpty {
                let lh = h.lowercased()
                let reserved: Set<String> = [
                    "share", "play", "file", "open",
                    "115", "xunlei", "guangya", "tianyi", "yidong", "pan123", "123", "pikpak",
                ]
                if !reserved.contains(lh) {
                    shareCode = h
                }
            }
            return buildCanonicalHttpsShareUrl(
                host: host,
                pathPrefix: pathPrefix,
                shareCode: shareCode,
                passcode: passcode
            )
        }
        let decodedBody = percentDecodeEmbeddedSchemeIfNeeded(body)
        if hasUnencodedCustomOrHttpSchemePrefix(decodedBody.lowercased()) {
            return decodedBody
        }
        return nil
    }

    private static func unwrapMmQuarkUrl(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.lowercased().hasPrefix("mmquark://") else { return nil }
        let body = String(trimmed.dropFirst("mmquark://".count)).trimmingCharacters(in: .whitespacesAndNewlines)
        if hasUnencodedCustomOrHttpSchemePrefix(body.lowercased()) {
            return body
        }
        if let comps = URLComponents(string: trimmed) {
            let items = comps.queryItems ?? []
            func qVal(_ names: [String]) -> String {
                for name in names {
                    if let val = items.first(where: { $0.name.lowercased() == name })?.value?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !val.isEmpty
                    {
                        return val
                    }
                }
                return ""
            }
            let passcode = extractOuterPasscode(from: items, allowCodeKey: true)
            let inner = qVal(["share", "url", "link"])
            if !inner.isEmpty {
                let decodedInner = percentDecodeEmbeddedSchemeIfNeeded(inner)
                if decodedInner.contains("://") {
                    return passcode.isEmpty
                        ? decodedInner
                        : attachPasscodeIfMissing(decodedInner, context: "pwd=\(passcode)")
                }
            }
            let decodedBody = percentDecodeEmbeddedSchemeIfNeeded(body)
            if hasUnencodedCustomOrHttpSchemePrefix(decodedBody.lowercased()) {
                return decodedBody
            }
            var pwdId = qVal(["pwd_id", "share_id", "id"])
            if pwdId.isEmpty {
                let parts = comps.path.split(separator: "/").map(String.init)
                if let idx = parts.firstIndex(where: { ["s", "share"].contains($0.lowercased()) }), idx + 1 < parts.count {
                    pwdId = parts[idx + 1]
                } else if let last = parts.last, !last.isEmpty {
                    pwdId = last
                }
            }
            if pwdId.isEmpty, let host = comps.host, !host.isEmpty {
                let lowerHost = host.lowercased()
                if !["quark", "share", "play", "file"].contains(lowerHost) {
                    pwdId = host
                }
            }
            guard matchesFull(pwdId, pattern: #"^[A-Za-z0-9_-]{1,128}$"#) else { return nil }
            var canonical = "https://pan.quark.cn/s/\(pwdId)"
            if !passcode.isEmpty {
                canonical += "?pwd=\(passcode)"
            }
            return canonical
        }
        let decodedBody = percentDecodeEmbeddedSchemeIfNeeded(body)
        if hasUnencodedCustomOrHttpSchemePrefix(decodedBody.lowercased()) {
            return decodedBody
        }
        return nil
    }

    private static func matchesFull(_ value: String, pattern: String) -> Bool {
        guard let re = try? NSRegularExpression(pattern: pattern, options: []) else { return false }
        return re.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)) != nil
    }
}

/// Thread-safe persisted Bilibili visitor fingerprint store (`buvid3` + `b_nut`)
/// preventing HTTP 412 anti-bot rejections while strictly preserving logged-in user cookies.
public final class BilibiliFingerprintStore: @unchecked Sendable {
    public static let shared = BilibiliFingerprintStore()

    public static let buvid3DefaultsKey = "marco.bili.buvid3"
    public static let bNutDefaultsKey = "marco.bili.b_nut"

    private let defaults: UserDefaults
    private let lock = NSLock()
    private var cachedBuvid3: String?
    private var cachedBNut: String?

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func currentFingerprint() -> (buvid3: String, bNut: String) {
        lock.lock()
        defer { lock.unlock() }
        if let b3 = cachedBuvid3, let bn = cachedBNut, Self.isValidBuvid3(b3), Self.isValidBNut(bn) {
            return (b3, bn)
        }
        let storedB3 = defaults.string(forKey: Self.buvid3DefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let storedBN = defaults.string(forKey: Self.bNutDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let b3 = storedB3, let bn = storedBN, Self.isValidBuvid3(b3), Self.isValidBNut(bn) {
            cachedBuvid3 = b3
            cachedBNut = bn
            return (b3, bn)
        }
        return generateAndPersistLocked()
    }

    @discardableResult
    public func regenerateFingerprint() -> (buvid3: String, bNut: String) {
        lock.lock()
        defer { lock.unlock() }
        return generateAndPersistLocked()
    }

    public func cookieHeaderValue() -> String {
        let fp = currentFingerprint()
        return "buvid3=\(fp.buvid3); b_nut=\(fp.bNut)"
    }

    public func resetCacheForTesting() {
        lock.lock()
        cachedBuvid3 = nil
        cachedBNut = nil
        lock.unlock()
    }

    private func generateAndPersistLocked() -> (buvid3: String, bNut: String) {
        let buvid3 = "\(UUID().uuidString.uppercased())infoc"
        let bNut = "\(Int64(Date().timeIntervalSince1970))"
        cachedBuvid3 = buvid3
        cachedBNut = bNut
        defaults.set(buvid3, forKey: Self.buvid3DefaultsKey)
        defaults.set(bNut, forKey: Self.bNutDefaultsKey)
        return (buvid3, bNut)
    }

    private static func isValidBuvid3(_ value: String) -> Bool {
        guard !value.isEmpty,
              value.hasSuffix("infoc"),
              value != "MARCOMOVIE-APPLE-CLIENT-BUVID3-INFOC",
              !value.contains(";"),
              !value.contains("\r"),
              !value.contains("\n")
        else {
            return false
        }
        let prefix = String(value.dropLast("infoc".count))
        return UUID(uuidString: prefix) != nil
    }

    private static func isValidBNut(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isASCII && $0.isNumber }
    }
}

private final class ResilientNoRedirectDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let allowUntrustedTls: Bool

    init(allowUntrustedTls: Bool = false) {
        self.allowUntrustedTls = allowUntrustedTls
        super.init()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleAuthChallenge(challenge, completionHandler: completionHandler)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        handleAuthChallenge(challenge, completionHandler: completionHandler)
    }

    private func handleAuthChallenge(
        _ challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if allowUntrustedTls,
           challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust,
           ResilientHttpClient.allowsRelaxedTls(forHost: challenge.protectionSpace.host)
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
            return
        }
        completionHandler(.performDefaultHandling, nil)
    }
}

/// Resilient HTTP client with manual cross-origin credential-stripping redirect loops,
/// dead loopback system proxy direct fallback, strict-first relaxed TLS fallback for third-party
/// media/spider hosts, DoH direct-IP fallback on DNS failure, and optional User-Agent retry fallback.
public final class ResilientHttpClient: @unchecked Sendable {
    public static let shared = ResilientHttpClient()

    private static let sensitiveCrossOriginHeaders: Set<String> = [
        "authorization",
        "cookie",
        "cookie2",
        "proxy-authorization",
    ]

    public static let fallbackUserAgents: [String] = [
        "okhttp/3.15",
        "okhttp/4.12.0",
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36",
    ]

    private static let tlsCertificateErrorCodes: Set<Int> = [
        NSURLErrorServerCertificateHasBadDate,       // -1201
        NSURLErrorServerCertificateUntrusted,        // -1202
        NSURLErrorServerCertificateHasUnknownRoot,   // -1203
        NSURLErrorServerCertificateNotYetValid,      // -1204
        NSURLErrorClientCertificateRejected,         // -1205
        NSURLErrorClientCertificateRequired,         // -1206
    ]

    /// Hosts and parent domains where strict system TLS verification is ALWAYS mandatory
    /// (GitHub, WebDAV, official netdisk auth/API domains, and AI API providers).
    private static let strictTlsDomainSuffixes: [String] = [
        "github.com",
        "githubusercontent.com",
        "jianguoyun.com",
        "quark.cn",
        "uc.cn",
        "baidu.com",
        "baidupcs.com",
        "aliyundrive.com",
        "alipan.com",
        "aliyunpds.com",
        "115.com",
        "115cdn.com",
        "anxia.com",
        "xunlei.com",
        "guangyapan.com",
        "189.cn",
        "139.com",
        "123pan.com",
        "123pan.cn",
        "123684.com",
        "123865.com",
        "123912.com",
        "mypikpak.com",
        "openai.com",
        "anthropic.com",
        "googleapis.com",
        "deepseek.com",
        "aliyuncs.com",
        "moonshot.cn",
        "bigmodel.cn",
        "siliconflow.cn",
        "openrouter.ai",
        "kimi.com",
    ]

    public static let fastDirectProbeTimeoutSeconds: TimeInterval = 3.5

    private static let builtInProtocolClassNames: Set<String> = {
        var names = Set<String>()
        for cls in URLSessionConfiguration.ephemeral.protocolClasses ?? [] {
            names.insert(NSStringFromClass(cls))
        }
        for cls in URLSessionConfiguration.default.protocolClasses ?? [] {
            names.insert(NSStringFromClass(cls))
        }
        return names
    }()

    private static let fakeIpRegex: NSRegularExpression = {
        try! NSRegularExpression(pattern: #"(?:^|[^0-9])198\.(?:18|19)\.\d{1,3}\.\d{1,3}(?:[^0-9]|$)"#)
    }()

    private let customSessionInjected: Bool
    private let requestTimeout: TimeInterval
    private let resourceTimeout: TimeInterval
    private let redirectDelegate = ResilientNoRedirectDelegate(allowUntrustedTls: false)
    private let relaxedTlsDelegate = ResilientNoRedirectDelegate(allowUntrustedTls: true)
    private let dohResolver: DohResolver
    private let networkCoordinator: NetworkPathTransitionCoordinator
    private var networkTransitionToken: UUID?

    private let stateLock = NSLock()
    private var primarySessionStorage: URLSession
    private var directSessionStorage: URLSession?
    private var relaxedTlsSessionStorage: URLSession?
    private var relaxedTlsDirectSessionStorage: URLSession?
    private var preferDirect = false
    private var sessionGenerationStorage: UInt64 = 0
    private var lastInvalidatedCountStorage: Int = 0

    public init(
        session: URLSession? = nil,
        dohResolver: DohResolver = .shared,
        requestTimeout: TimeInterval = 15,
        resourceTimeout: TimeInterval = 35,
        networkCoordinator: NetworkPathTransitionCoordinator = .shared
    ) {
        self.dohResolver = dohResolver
        self.networkCoordinator = networkCoordinator
        if let session = session {
            let cfgTimeoutReq = session.configuration.timeoutIntervalForRequest
            let cfgTimeoutRes = session.configuration.timeoutIntervalForResource
            self.requestTimeout = cfgTimeoutReq > 0 ? cfgTimeoutReq : requestTimeout
            self.resourceTimeout = cfgTimeoutRes > 0 ? cfgTimeoutRes : resourceTimeout
            let hasCustomProtocol = Self.hasCustomUrlProtocol(session)
            if session.delegate == nil {
                self.primarySessionStorage = URLSession(
                    configuration: session.configuration,
                    delegate: redirectDelegate,
                    delegateQueue: nil
                )
                self.customSessionInjected = hasCustomProtocol
            } else {
                self.primarySessionStorage = session
                self.customSessionInjected = true
            }
        } else {
            self.requestTimeout = requestTimeout
            self.resourceTimeout = resourceTimeout
            self.primarySessionStorage = Self.makeEphemeralSession(
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout,
                directOnly: false,
                delegate: redirectDelegate
            )
            self.customSessionInjected = false
        }

        self.networkTransitionToken = networkCoordinator.registerTransitionHandler { [weak self] _ in
            self?.rotateSessionsOnNetworkTransition()
        }
    }

    deinit {
        if let token = networkTransitionToken {
            networkCoordinator.unregisterTransitionHandler(token)
        }
        if !customSessionInjected {
            stateLock.lock()
            let owned = [
                primarySessionStorage,
                directSessionStorage,
                relaxedTlsSessionStorage,
                relaxedTlsDirectSessionStorage,
            ].compactMap { $0 }
            directSessionStorage = nil
            relaxedTlsSessionStorage = nil
            relaxedTlsDirectSessionStorage = nil
            stateLock.unlock()
            for sess in owned {
                sess.invalidateAndCancel()
            }
        }
    }

    /// Atomically rotates all owned `URLSession` pools, resets `preferDirect = false`,
    /// and invokes `invalidateAndCancel()` on every previous session to immediately sever
    /// half-open HTTP/2 streams stuck on torn-down VPN `utun` interfaces or dead local proxies.
    public func rotateSessionsOnNetworkTransition() {
        var oldSessions: [URLSession] = []
        stateLock.lock()
        preferDirect = false
        sessionGenerationStorage &+= 1
        if !customSessionInjected {
            oldSessions.append(primarySessionStorage)
            if let d = directSessionStorage { oldSessions.append(d) }
            if let r = relaxedTlsSessionStorage { oldSessions.append(r) }
            if let rd = relaxedTlsDirectSessionStorage { oldSessions.append(rd) }
            primarySessionStorage = Self.makeEphemeralSession(
                requestTimeout: requestTimeout,
                resourceTimeout: resourceTimeout,
                directOnly: false,
                delegate: redirectDelegate
            )
            directSessionStorage = nil
            relaxedTlsSessionStorage = nil
            relaxedTlsDirectSessionStorage = nil
            lastInvalidatedCountStorage = oldSessions.count
        }
        stateLock.unlock()

        for old in oldSessions {
            old.marcoCancelTasksAndGracefullyInvalidate()
        }
    }

    public var currentSessionGeneration: UInt64 {
        stateLock.lock()
        defer { stateLock.unlock() }
        return sessionGenerationStorage
    }

    public var primarySessionIdentityForTesting: ObjectIdentifier {
        stateLock.lock()
        defer { stateLock.unlock() }
        return ObjectIdentifier(primarySessionStorage)
    }

    public var isPreferDirectForTesting: Bool {
        stateLock.lock()
        defer { stateLock.unlock() }
        return preferDirect
    }

    public var lastInvalidatedSessionCountForTesting: Int {
        stateLock.lock()
        defer { stateLock.unlock() }
        return lastInvalidatedCountStorage
    }

    private func currentPrimarySession() -> URLSession {
        stateLock.lock()
        defer { stateLock.unlock() }
        return primarySessionStorage
    }

    private static func makeEphemeralSession(
        requestTimeout: TimeInterval,
        resourceTimeout: TimeInterval,
        directOnly: Bool,
        delegate: URLSessionDelegate
    ) -> URLSession {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = requestTimeout
        cfg.timeoutIntervalForResource = resourceTimeout
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        if directOnly {
            cfg.connectionProxyDictionary = [:]
        }
        return URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
    }

    // MARK: - Classification Helpers

    public static func hasCustomUrlProtocol(_ session: URLSession) -> Bool {
        guard let classes = session.configuration.protocolClasses, !classes.isEmpty else {
            return false
        }
        for cls in classes {
            let name = NSStringFromClass(cls)
            if !builtInProtocolClassNames.contains(name) {
                return true
            }
        }
        return false
    }

    public static func isTlsCertificateError(_ error: Error) -> Bool {
        return isTlsCertificateError(error as NSError, depth: 0)
    }

    private static func isTlsCertificateError(_ nsError: NSError, depth: Int) -> Bool {
        guard depth < 6 else { return false }
        if (nsError.domain == NSURLErrorDomain || nsError.domain == "kCFErrorDomainCFNetwork"),
           tlsCertificateErrorCodes.contains(nsError.code)
        {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           isTlsCertificateError(underlying, depth: depth + 1)
        {
            return true
        }
        return false
    }

    public static func allowsRelaxedTls(for url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" else {
            return false
        }
        let lowerPath = url.path.lowercased()
        if lowerPath.contains("webdav") || lowerPath.hasPrefix("/dav/") || lowerPath == "/dav" {
            return false
        }
        guard let host = url.host, !host.isEmpty else {
            return false
        }
        return allowsRelaxedTls(forHost: host)
    }

    public static func allowsRelaxedTls(forHost host: String) -> Bool {
        let clean = DohResolver.stripHostBrackets(host)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !clean.isEmpty else { return false }
        if clean.hasPrefix("dav.") || clean.hasPrefix("webdav.") || clean.contains(".webdav.") {
            return false
        }
        for suffix in strictTlsDomainSuffixes {
            if clean == suffix || clean.hasSuffix("." + suffix) {
                return false
            }
        }
        return true
    }

    public static func isLoopbackHost(_ host: String) -> Bool {
        let clean = DohResolver.stripHostBrackets(host)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard !clean.isEmpty else { return false }
        if clean == "localhost" || clean.hasSuffix(".localhost") || clean == "::1" || clean == "127.0.0.1" {
            return true
        }
        if clean.hasPrefix("127.") {
            return DohResolver.isIPv4Literal(clean)
        }
        return false
    }

    public static func isSameOrigin(_ lhs: URL, _ rhs: URL) -> Bool {
        guard let ls = lhs.scheme?.lowercased(),
              let rs = rhs.scheme?.lowercased(),
              ls == rs,
              let lh = lhs.host?.lowercased(),
              let rh = rhs.host?.lowercased(),
              lh == rh
        else {
            return false
        }
        let lp = lhs.port ?? (ls == "https" ? 443 : 80)
        let rp = rhs.port ?? (rs == "https" ? 443 : 80)
        return lp == rp
    }

    /// Returns `true` if `ip` lies inside RFC 2544 `198.18.0.0/15` (Clash / Shadowrocket Fake-IP pool).
    public static func isFakeIpAddress(_ ip: String) -> Bool {
        DohResolver.isFakeIp(ip)
    }

    /// Returns `true` when `text` references an RFC 2544 `198.18.0.0/15` Fake-IP address.
    public static func containsFakeIpAddress(in text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let range = NSRange(text.startIndex..., in: text)
        return fakeIpRegex.firstMatch(in: text, range: range) != nil
    }

    public static func containsFakeIpError(_ error: Error) -> Bool {
        containsFakeIpError(error as NSError, depth: 0)
    }

    private static func containsFakeIpError(_ nsError: NSError, depth: Int) -> Bool {
        guard depth < 6 else { return false }
        let msg = "\(nsError.localizedDescription) \(nsError.userInfo)"
        if containsFakeIpAddress(in: msg) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           containsFakeIpError(underlying, depth: depth + 1)
        {
            return true
        }
        return false
    }

    public static func isDeadLocalSystemProxyError(targetUrl: URL, error: Error) -> Bool {
        if let host = targetUrl.host, isLoopbackHost(host) {
            return false
        }
        let nsError = error as NSError
        let msg = "\(nsError.localizedDescription) \(nsError.userInfo)"
        let hitsLoopback = msg.contains("127.0.0.1") || msg.contains("::1") || msg.lowercased().contains("localhost")
        let refused = nsError.code == NSURLErrorCannotConnectToHost
            || msg.contains("Connection refused")
            || msg.contains("errno = 61")
            || msg.contains("errno = 111")
            || msg.contains("ECONNREFUSED")
        return hitsLoopback && refused
    }

    /// Detects errors caused by a dead local proxy, torn-down VPN tunnel (`ENETDOWN`, `ENETUNREACH`,
    /// `EADDRNOTAVAIL`, `ECONNRESET`, `NSURLErrorNetworkConnectionLost`), or stale `198.18.0.0/15` Fake-IP route.
    public static func isDeadTunnelOrProxyError(targetUrl: URL, error: Error) -> Bool {
        if let host = targetUrl.host, isLoopbackHost(host) {
            return false
        }
        if isDeadLocalSystemProxyError(targetUrl: targetUrl, error: error) {
            return true
        }
        return matchesDeadTunnelError(error as NSError, depth: 0)
    }

    private static func matchesDeadTunnelError(_ nsError: NSError, depth: Int) -> Bool {
        guard depth < 6 else { return false }
        if (nsError.domain == NSURLErrorDomain || nsError.domain == "kCFErrorDomainCFNetwork"),
           nsError.code == NSURLErrorNetworkConnectionLost
        {
            return true
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch nsError.code {
            case Int(ENETDOWN), Int(ENETUNREACH), Int(EADDRNOTAVAIL), Int(ECONNRESET):
                return true
            default:
                break
            }
        }
        let rawMsg = "\(nsError.localizedDescription) \(nsError.userInfo)"
        if containsFakeIpAddress(in: rawMsg) {
            return true
        }
        let lower = rawMsg.lowercased()
        if lower.contains("enetdown")
            || lower.contains("enetunreach")
            || lower.contains("eaddrnotavail")
            || lower.contains("econnreset")
            || lower.contains("network is down")
            || lower.contains("no route to host")
            || lower.contains("can't assign requested address")
            || lower.contains("connection reset by peer")
            || lower.contains("network connection was lost")
        {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           matchesDeadTunnelError(underlying, depth: depth + 1)
        {
            return true
        }
        return false
    }

    /// Detects timeout or connect errors consistent with iOS `mDNSResponder` holding a stale
    /// `198.18.x.x` Fake-IP cache entry after VPN shutoff (often surfaced as `-1001 TimedOut`
    /// or `-1004 CannotConnectToHost` instead of `-1003 CannotFindHost`).
    public static func isStaleFakeIpTimeoutOrConnectError(_ error: Error) -> Bool {
        matchesStaleFakeIpTimeoutOrConnect(error as NSError, depth: 0)
    }

    private static func matchesStaleFakeIpTimeoutOrConnect(_ nsError: NSError, depth: Int) -> Bool {
        guard depth < 6 else { return false }
        if nsError.domain == NSURLErrorDomain || nsError.domain == "kCFErrorDomainCFNetwork" {
            switch nsError.code {
            case NSURLErrorTimedOut,
                 NSURLErrorCannotConnectToHost,
                 NSURLErrorNetworkConnectionLost,
                 NSURLErrorCannotLoadFromNetwork:
                return true
            default:
                break
            }
        }
        if nsError.domain == NSPOSIXErrorDomain {
            switch nsError.code {
            case Int(ETIMEDOUT), Int(ENETDOWN), Int(ENETUNREACH), Int(EHOSTUNREACH),
                 Int(EADDRNOTAVAIL), Int(ECONNRESET):
                return true
            default:
                break
            }
        }
        let msg = "\(nsError.localizedDescription) \(nsError.userInfo)"
        if containsFakeIpAddress(in: msg) {
            return true
        }
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
           matchesStaleFakeIpTimeoutOrConnect(underlying, depth: depth + 1)
        {
            return true
        }
        return false
    }

    public static func isDnsResolutionError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            if nsError.code == NSURLErrorCannotFindHost
                || nsError.code == NSURLErrorDNSLookupFailed
            {
                return true
            }
        }
        let desc = nsError.localizedDescription.lowercased()
        return desc.contains("cannot find host")
            || desc.contains("could not be found")
            || desc.contains("dns")
            || desc.contains("nodename nor servname")
    }

    // MARK: - Bilibili Anti-412 Visitor Fingerprint & Header Healing

    public static let bilibiliDesktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

    public static let bilibiliReferer = "https://www.bilibili.com/"

    public static func isBilibiliHost(_ host: String) -> Bool {
        let clean = DohResolver.stripHostBrackets(host)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return clean == "bilibili.com" || clean.hasSuffix(".bilibili.com")
    }

    public static func bilibiliVisitorCookieHeader() -> String {
        BilibiliFingerprintStore.shared.cookieHeaderValue()
    }

    private static func isDesktopBrowserUserAgent(_ raw: String?) -> Bool {
        guard let ua = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !ua.isEmpty else {
            return false
        }
        let lower = ua.lowercased()
        guard lower.contains("mozilla/5.0"),
              (lower.contains("applewebkit") || lower.contains("gecko/")),
              (lower.contains("chrome/") || lower.contains("safari/") || lower.contains("firefox/"))
        else {
            return false
        }
        if lower.contains("mobile") || lower.contains("iphone") || lower.contains("android") {
            return false
        }
        return true
    }

    /// Ensures any request targeting `bilibili.com` or `*.bilibili.com` carries persisted
    /// legal `buvid3=<UUID>infoc` + `b_nut=<epoch>` visitor cookies (only when `buvid3=` is missing,
    /// strictly preserving any existing `SESSDATA` / `bili_jct` / `DedeUserID` cookies),
    /// `Referer: https://www.bilibili.com/` if missing, and a desktop browser `User-Agent`.
    public static func applyBilibiliHeadersIfNeeded(to request: inout URLRequest) {
        applyBilibiliHeadersIfNeeded(to: &request, forceRefreshFingerprint: false, store: .shared)
    }

    internal static func applyBilibiliHeadersIfNeeded(
        to request: inout URLRequest,
        forceRefreshFingerprint: Bool,
        store: BilibiliFingerprintStore = .shared
    ) {
        guard let host = request.url?.host, isBilibiliHost(host) else { return }

        let existingCookieHeader = request.value(forHTTPHeaderField: "Cookie") ?? ""
        let rawSegments = existingCookieHeader
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var hasBuvid3 = false
        var hasBNut = false
        for seg in rawSegments {
            guard let eq = seg.firstIndex(of: "=") else { continue }
            let key = String(seg[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let val = String(seg[seg.index(after: eq)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if key == "buvid3" && !val.isEmpty { hasBuvid3 = true }
            if key == "b_nut" && !val.isEmpty { hasBNut = true }
        }

        if forceRefreshFingerprint {
            let fp = store.regenerateFingerprint()
            var preserved = rawSegments.filter { seg in
                guard let eq = seg.firstIndex(of: "=") else { return true }
                let key = String(seg[..<eq]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                return key != "buvid3" && key != "b_nut"
            }
            preserved.append("buvid3=\(fp.buvid3)")
            preserved.append("b_nut=\(fp.bNut)")
            request.setValue(preserved.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        } else if !hasBuvid3 {
            let fp = store.currentFingerprint()
            var merged = rawSegments
            merged.append("buvid3=\(fp.buvid3)")
            if !hasBNut {
                merged.append("b_nut=\(fp.bNut)")
            }
            request.setValue(merged.joined(separator: "; "), forHTTPHeaderField: "Cookie")
        }

        let existingReferer = (request.value(forHTTPHeaderField: "Referer") ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if existingReferer.isEmpty {
            request.setValue(Self.bilibiliReferer, forHTTPHeaderField: "Referer")
        }

        if !isDesktopBrowserUserAgent(request.value(forHTTPHeaderField: "User-Agent")) {
            request.setValue(Self.bilibiliDesktopUserAgent, forHTTPHeaderField: "User-Agent")
        }
    }

    // MARK: - Main Send Loop

    public func send(
        _ request: URLRequest,
        maxRedirects: Int = 5,
        followRedirects: Bool = true,
        retryWithDoh: Bool = true,
        retryUaFallback: Bool = false,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) async throws -> (Data, HTTPURLResponse, URL) {
        try Task.checkCancellation()
        guard let initialUrl = request.url else {
            throw MarcoError.invalidFormat("请求缺少 URL")
        }

        if !isPrivate,
           let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
               for: initialUrl.absoluteString,
               storage: storage
           ),
           let synthetic = Self.makeVirtualLocalConfigResponse(url: initialUrl, payload: virtual)
        {
            return (virtual.data, synthetic, initialUrl)
        }

        var currentRequest = request
        currentRequest.httpShouldHandleCookies = false
        var currentUrl = initialUrl
        var redirects = 0

        while true {
            try Task.checkCancellation()
            var (data, http) = try await performSingleAttempt(
                currentRequest,
                retryWithDoh: retryWithDoh,
                isPrivate: isPrivate,
                storage: storage
            )

            let isBiliTarget = Self.isBilibiliHost(currentUrl.host ?? "")
            if http.statusCode == 412 && isBiliTarget {
                try Task.checkCancellation()
                var healedReq = currentRequest
                Self.applyBilibiliHeadersIfNeeded(to: &healedReq, forceRefreshFingerprint: true)
                let currentUa = healedReq.value(forHTTPHeaderField: "User-Agent") ?? ""
                if currentUa == Self.bilibiliDesktopUserAgent,
                   let altDesktopUa = Self.fallbackUserAgents.first(where: { Self.isDesktopBrowserUserAgent($0) && $0 != currentUa })
                {
                    healedReq.setValue(altDesktopUa, forHTTPHeaderField: "User-Agent")
                } else {
                    healedReq.setValue(Self.bilibiliDesktopUserAgent, forHTTPHeaderField: "User-Agent")
                }
                if let (retryData, retryHttp) = try? await performSingleAttempt(
                    healedReq,
                    retryWithDoh: retryWithDoh,
                    isPrivate: isPrivate,
                    storage: storage
                ) {
                    data = retryData
                    http = retryHttp
                    if (200...399).contains(retryHttp.statusCode) {
                        currentRequest = healedReq
                    }
                }
            }

            if retryUaFallback && Self.shouldRetryWithFallbackUa(statusCode: http.statusCode, data: data) {
                let existingUa = currentRequest.value(forHTTPHeaderField: "User-Agent") ?? ""
                let candidates = isBiliTarget
                    ? Self.fallbackUserAgents.filter { Self.isDesktopBrowserUserAgent($0) && $0 != existingUa }
                    : Self.fallbackUserAgents.filter { $0 != existingUa }
                for candidateUa in candidates {
                    try Task.checkCancellation()
                    var retryReq = currentRequest
                    retryReq.setValue(candidateUa, forHTTPHeaderField: "User-Agent")
                    if isBiliTarget && http.statusCode == 412 {
                        Self.applyBilibiliHeadersIfNeeded(to: &retryReq, forceRefreshFingerprint: true)
                    }
                    if let (retryData, retryHttp) = try? await performSingleAttempt(
                        retryReq,
                        retryWithDoh: retryWithDoh,
                        isPrivate: isPrivate,
                        storage: storage
                    ) {
                        data = retryData
                        http = retryHttp
                        if (200...399).contains(retryHttp.statusCode) {
                            currentRequest = retryReq
                            break
                        }
                    }
                }
            }

            let isRedirect = [301, 302, 303, 307, 308].contains(http.statusCode)
            if followRedirects && isRedirect && redirects < maxRedirects {
                let location = Self.headerValue(in: http, named: "location")
                if let location = location,
                   !location.isEmpty,
                   let nextUrl = URL(string: location, relativeTo: currentUrl)?.absoluteURL,
                   let nextScheme = nextUrl.scheme?.lowercased(),
                   (nextScheme == "http"
                       || nextScheme == "https"
                       || (!isPrivate && NetdiskCredentialSyncBridge.isVirtualLocalConfigUrl(nextUrl.absoluteString)))
                {
                    let sameOrigin = Self.isSameOrigin(currentUrl, nextUrl)
                    var nextRequest = URLRequest(
                        url: nextUrl,
                        cachePolicy: currentRequest.cachePolicy,
                        timeoutInterval: currentRequest.timeoutInterval
                    )
                    nextRequest.httpShouldHandleCookies = false

                    let oldMethod = (currentRequest.httpMethod ?? "GET").uppercased()
                    if http.statusCode == 303 || ((http.statusCode == 301 || http.statusCode == 302) && oldMethod == "POST") {
                        nextRequest.httpMethod = "GET"
                        nextRequest.httpBody = nil
                    } else {
                        nextRequest.httpMethod = oldMethod
                        nextRequest.httpBody = currentRequest.httpBody
                    }

                    let downgradingScheme = (currentUrl.scheme?.lowercased() == "https" && nextScheme == "http")
                    if let fields = currentRequest.allHTTPHeaderFields {
                        for (k, v) in fields {
                            let lk = k.lowercased()
                            if !sameOrigin && Self.sensitiveCrossOriginHeaders.contains(lk) {
                                continue
                            }
                            if downgradingScheme && lk == "referer" {
                                continue
                            }
                            if nextRequest.httpMethod == "GET" && (lk == "content-length" || lk == "content-type") {
                                continue
                            }
                            nextRequest.setValue(v, forHTTPHeaderField: k)
                        }
                    }

                    currentRequest = nextRequest
                    currentUrl = nextUrl
                    redirects += 1
                    continue
                }
            }

            if !isPrivate,
               (200...299).contains(http.statusCode),
               currentUrl != initialUrl,
               !NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(currentUrl.absoluteString),
               NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(initialUrl.absoluteString)
            {
                data = NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                    data,
                    urlString: initialUrl.absoluteString,
                    isPrivate: false,
                    storage: storage
                )
            }
            return (data, http, currentUrl)
        }
    }

    // MARK: - Internal Execution

    private static func makeVirtualLocalConfigResponse(
        url: URL,
        payload: VirtualLocalConfigPayload
    ) -> HTTPURLResponse? {
        let headers = [
            "Content-Type": payload.contentType,
            "Content-Length": "\(payload.data.count)",
            "Cache-Control": "no-store",
        ]
        if let resp = HTTPURLResponse(
            url: url,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        ) {
            return resp
        }
        let fallbackUrl = URL(string: "http://127.0.0.1:9978/file/") ?? url
        return HTTPURLResponse(
            url: fallbackUrl,
            statusCode: 200,
            httpVersion: "HTTP/1.1",
            headerFields: headers
        )
    }

    private func applyRemoteConfigOverlayIfNeeded(
        data: Data,
        http: HTTPURLResponse,
        requestUrl: URL,
        isPrivate: Bool,
        storage: IOSStorageManager
    ) -> Data {
        guard !isPrivate, (200...299).contains(http.statusCode) else {
            return data
        }
        let reqUrlStr = requestUrl.absoluteString
        if NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(reqUrlStr) {
            return NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                data,
                urlString: reqUrlStr,
                isPrivate: false,
                storage: storage
            )
        }
        if let respUrlStr = http.url?.absoluteString,
           respUrlStr != reqUrlStr,
           NetdiskCredentialSyncBridge.isRemoteNetdiskConfigUrl(respUrlStr)
        {
            return NetdiskCredentialSyncBridge.overlayRemoteConfigData(
                data,
                urlString: respUrlStr,
                isPrivate: false,
                storage: storage
            )
        }
        return data
    }

    private func performSingleAttempt(
        _ request: URLRequest,
        retryWithDoh: Bool,
        isPrivate: Bool = false,
        storage: IOSStorageManager = .shared
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else {
            throw MarcoError.invalidFormat("请求缺少 URL")
        }
        if !isPrivate,
           let virtual = NetdiskCredentialSyncBridge.virtualLocalConfigResponse(
               for: url.absoluteString,
               storage: storage
           ),
           let synthetic = Self.makeVirtualLocalConfigResponse(url: url, payload: virtual)
        {
            return (virtual.data, synthetic)
        }
        let host = url.host ?? ""
        let isLoopback = Self.isLoopbackHost(host)

        let useDirectFirst: Bool = {
            if customSessionInjected || isLoopback { return false }
            stateLock.lock()
            defer { stateLock.unlock() }
            return preferDirect
        }()

        let activeSession = useDirectFirst ? getOrCreateDirectSession() : currentPrimarySession()
        let vpnInactive = !networkCoordinator.isVpnOrProxyActive
        let isPublicHostname = !isLoopback && !host.isEmpty && !DohResolver.isIpLiteral(host)
        let shouldCapFastProbe = !customSessionInjected
            && retryWithDoh
            && vpnInactive
            && isPublicHostname
            && !DohResolver.isPrivateOrLocalHost(host)

        var preparedRequest = request
        Self.applyBilibiliHeadersIfNeeded(to: &preparedRequest)

        var initialRequest = preparedRequest
        let baseTimeout = preparedRequest.timeoutInterval > 0 ? preparedRequest.timeoutInterval : requestTimeout
        let initialProbeTimeout = shouldCapFastProbe
            ? min(baseTimeout, Self.fastDirectProbeTimeoutSeconds)
            : baseTimeout
        if shouldCapFastProbe {
            initialRequest.timeoutInterval = initialProbeTimeout
        }

        do {
            let (data, resp): (Data, URLResponse)
            if shouldCapFastProbe {
                let reqCopy = initialRequest
                (data, resp) = try await marcoWithHardTimeout(
                    seconds: initialProbeTimeout,
                    timeoutError: { URLError(.timedOut) }
                ) {
                    try await activeSession.marcoData(for: reqCopy)
                }
            } else {
                (data, resp) = try await activeSession.marcoData(for: initialRequest)
            }
            guard let http = resp as? HTTPURLResponse else {
                throw MarcoError.networkFailure("服务器未返回有效的 HTTP 响应")
            }
            let overlaid = applyRemoteConfigOverlayIfNeeded(
                data: data,
                http: http,
                requestUrl: url,
                isPrivate: isPrivate,
                storage: storage
            )
            return (overlaid, http)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            var lastError: Error = error
            var usedDirect = useDirectFirst

            // 1. Dead local proxy, torn-down VPN tunnel (`ENETDOWN`/`ENETUNREACH`/`EADDRNOTAVAIL`/
            //    `ECONNRESET`/`NSURLErrorNetworkConnectionLost`), or stale `198.18.0.0/15` Fake-IP
            //    -> switch immediately to `directSession` (`connectionProxyDictionary = [:]`).
            if !customSessionInjected && !useDirectFirst && !isLoopback
                && Self.isDeadTunnelOrProxyError(targetUrl: url, error: error)
            {
                markPreferDirect()
                usedDirect = true
                let direct = getOrCreateDirectSession()
                var directReq = preparedRequest
                let directTimeout = shouldCapFastProbe
                    ? min(baseTimeout, Self.fastDirectProbeTimeoutSeconds)
                    : baseTimeout
                if shouldCapFastProbe {
                    directReq.timeoutInterval = directTimeout
                }
                do {
                    let (data, resp): (Data, URLResponse)
                    if shouldCapFastProbe {
                        let reqCopy = directReq
                        (data, resp) = try await marcoWithHardTimeout(
                            seconds: directTimeout,
                            timeoutError: { URLError(.timedOut) }
                        ) {
                            try await direct.marcoData(for: reqCopy)
                        }
                    } else {
                        (data, resp) = try await direct.marcoData(for: directReq)
                    }
                    guard let http = resp as? HTTPURLResponse else {
                        throw MarcoError.networkFailure("服务器未返回有效的 HTTP 响应")
                    }
                    let overlaid = applyRemoteConfigOverlayIfNeeded(
                        data: data,
                        http: http,
                        requestUrl: url,
                        isPrivate: isPrivate,
                        storage: storage
                    )
                    return (overlaid, http)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                }
            }

            // 2. Strict-first relaxed TLS retry for third-party CMS/spider/parse hosts
            //    (strictly skipped for GitHub, WebDAV, official netdisk auth/API & AI providers,
            //    and never overrides injected mock URLProtocol sessions).
            if !customSessionInjected
                && Self.allowsRelaxedTls(for: url)
                && Self.isTlsCertificateError(lastError)
            {
                let relaxedSession = usedDirect
                    ? getOrCreateRelaxedTlsDirectSession()
                    : getOrCreateRelaxedTlsSession()
                do {
                    let (data, resp) = try await relaxedSession.marcoData(for: preparedRequest)
                    guard let http = resp as? HTTPURLResponse else {
                        throw MarcoError.networkFailure("服务器未返回有效的 HTTP 响应")
                    }
                    let overlaid = applyRemoteConfigOverlayIfNeeded(
                        data: data,
                        http: http,
                        requestUrl: url,
                        isPrivate: isPrivate,
                        storage: storage
                    )
                    return (overlaid, http)
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    lastError = error
                }
            }

            // 3. DoH direct-IP escape on DNS failure, explicit `198.18.0.0/15` Fake-IP error,
            //    or VPN-off timeout / cannot-connect (when iOS `mDNSResponder` still serves
            //    a cached `198.18.x.x` Fake-IP that manifests as `-1001 TimedOut` rather than `-1003`).
            let shouldEscapeViaDoh = retryWithDoh
                && isPublicHostname
                && (Self.isDnsResolutionError(lastError)
                    || Self.containsFakeIpError(lastError)
                    || (vpnInactive && Self.isStaleFakeIpTimeoutOrConnectError(lastError)))

            if shouldEscapeViaDoh {
                let dohIps = await dohResolver.resolveViaDohOnly(host: host)
                if !dohIps.isEmpty {
                    let timeout = preparedRequest.timeoutInterval > 0 ? preparedRequest.timeoutInterval : 12
                    let (data, http) = try await dohResolver.fetchOverResolvedIp(
                        request: preparedRequest,
                        ips: dohIps,
                        timeoutSeconds: timeout
                    )
                    let overlaid = applyRemoteConfigOverlayIfNeeded(
                        data: data,
                        http: http,
                        requestUrl: url,
                        isPrivate: isPrivate,
                        storage: storage
                    )
                    return (overlaid, http)
                }
            }

            throw lastError
        }
    }

    private func markPreferDirect() {
        stateLock.lock()
        preferDirect = true
        stateLock.unlock()
    }

    private func getOrCreateDirectSession() -> URLSession {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let existing = directSessionStorage {
            return existing
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = requestTimeout
        cfg.timeoutIntervalForResource = resourceTimeout
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.connectionProxyDictionary = [:]
        let created = URLSession(configuration: cfg, delegate: redirectDelegate, delegateQueue: nil)
        directSessionStorage = created
        return created
    }

    private func getOrCreateRelaxedTlsSession() -> URLSession {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let existing = relaxedTlsSessionStorage {
            return existing
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = requestTimeout
        cfg.timeoutIntervalForResource = resourceTimeout
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        let created = URLSession(configuration: cfg, delegate: relaxedTlsDelegate, delegateQueue: nil)
        relaxedTlsSessionStorage = created
        return created
    }

    private func getOrCreateRelaxedTlsDirectSession() -> URLSession {
        stateLock.lock()
        defer { stateLock.unlock() }
        if let existing = relaxedTlsDirectSessionStorage {
            return existing
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = requestTimeout
        cfg.timeoutIntervalForResource = resourceTimeout
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        cfg.connectionProxyDictionary = [:]
        let created = URLSession(configuration: cfg, delegate: relaxedTlsDelegate, delegateQueue: nil)
        relaxedTlsDirectSessionStorage = created
        return created
    }

    public static func shouldRetryWithFallbackUa(statusCode: Int, data: Data) -> Bool {
        _ = data
        return statusCode == 403 || statusCode == 406 || statusCode == 412 || statusCode == 418 || statusCode == 503
    }

    private static func headerValue(in response: HTTPURLResponse, named target: String) -> String? {
        let lower = target.lowercased()
        for (k, v) in response.allHeaderFields {
            if String(describing: k).lowercased() == lower {
                return String(describing: v).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }
}
