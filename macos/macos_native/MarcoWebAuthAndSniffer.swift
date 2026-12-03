// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import AppKit
import FlutterMacOS
import Foundation
import WebKit

// MARK: - Weak WKScriptMessageHandler Proxy

@MainActor
private final class WeakMarcoWebScriptHandler: NSObject, WKScriptMessageHandler {
  weak var target: WKScriptMessageHandler?

  init(_ target: WKScriptMessageHandler) {
    self.target = target
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    target?.userContentController(userContentController, didReceive: message)
  }
}

// MARK: - Headless macOS WKWebView Media Sniffer (marco_movie/web_sniffer)

@MainActor
final class HeadlessMediaWebSniffer: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
  private static var activeSniffers: Set<HeadlessMediaWebSniffer> = []
  private static let desktopSafariUA =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"

  private struct SniffRuleRawPayload: Sendable {
    let hosts: [String]
    let regexPatterns: [String]
    let excludePatterns: [String]
    let clickScript: String
  }

  private struct SniffRuleEntry {
    let hosts: [String]
    let regexPatterns: [String]
    let excludePatterns: [String]
    let regexes: [NSRegularExpression]
    let excludes: [NSRegularExpression]
    let clickScript: String
  }

  private static func buildHookScript(
    customRegexPatterns: [String],
    excludePatterns: [String],
    adHosts: [String]
  ) -> String {
    let regexJson = (try? String(
      data: JSONSerialization.data(withJSONObject: customRegexPatterns, options: []),
      encoding: .utf8
    )) ?? "[]"
    let excludeJson = (try? String(
      data: JSONSerialization.data(withJSONObject: excludePatterns, options: []),
      encoding: .utf8
    )) ?? "[]"
    let adHostsJson = (try? String(
      data: JSONSerialization.data(withJSONObject: adHosts, options: []),
      encoding: .utf8
    )) ?? "[]"

    return """
    (function() {
      if (window.__marcoMediaSnifferInstalled) return;
      window.__marcoMediaSnifferInstalled = true;
      var customRegexes = (\(regexJson)).map(function(p) {
        try { return new RegExp(p, 'i'); } catch (_) { return null; }
      }).filter(Boolean);
      var excludeRegexes = (\(excludeJson)).map(function(p) {
        try { return new RegExp(p, 'i'); } catch (_) { return null; }
      }).filter(Boolean);
      var adHosts = (\(adHostsJson)).map(function(h) { return String(h || '').toLowerCase(); }).filter(Boolean);

      function isBlocked(u) {
        if (!u) return true;
        var lower = u.toLowerCase();
        for (var i = 0; i < adHosts.length; i++) {
          if (lower.indexOf(adHosts[i]) >= 0) return true;
        }
        for (var j = 0; j < excludeRegexes.length; j++) {
          if (excludeRegexes[j].test(u)) return true;
        }
        return false;
      }

      function looksMedia(raw) {
        if (!raw || typeof raw !== 'string') return false;
        var s = raw.trim();
        if (!s || s.indexOf('blob:') === 0 || s.indexOf('data:') === 0 || s.indexOf('javascript:') === 0) return false;
        var abs = s;
        try { abs = new URL(s, location.href).href; } catch (_) { return false; }
        if (abs.indexOf('http://') !== 0 && abs.indexOf('https://') !== 0 && abs.indexOf('rtmp://') !== 0 && abs.indexOf('rtsp://') !== 0) return false;
        if (isBlocked(abs)) return false;
        for (var i = 0; i < customRegexes.length; i++) {
          if (customRegexes[i].test(abs)) return true;
        }
        var lower = abs.toLowerCase();
        if (/\\.(?:js|mjs|css|png|jpe?g|gif|webp|svg|ico|woff2?|ttf|json|xml|vtt|srt|html?|php)(?:$|[?#])/.test(lower)) return false;
        return /\\.(?:m3u8?|mp4|flv|mkv|mpd|webm|m4v|mov)(?:$|[?#])/.test(lower) || /[?&](?:type|format|mime)=[^&#]*(?:m3u8|mp4|flv|mpegurl|video)/.test(lower);
      }
      function report(raw) {
        try {
          if (!looksMedia(raw)) return;
          var abs = new URL(raw.trim(), location.href).href;
          if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.marcoSniffer) {
            window.webkit.messageHandlers.marcoSniffer.postMessage({
              url: abs,
              pageUrl: String(location.href || '')
            });
          }
        } catch (_) {}
      }
      try {
        var origOpen = XMLHttpRequest.prototype.open;
        XMLHttpRequest.prototype.open = function(m, u) {
          try { report(String(u || '')); } catch (_) {}
          return origOpen.apply(this, arguments);
        };
      } catch (_) {}
      try {
        if (window.fetch) {
          var origFetch = window.fetch;
          window.fetch = function() {
            try {
              var first = arguments[0];
              report(String(first && first.url ? first.url : first || ''));
            } catch (_) {}
            return origFetch.apply(this, arguments);
          };
        }
      } catch (_) {}
      try {
        var desc = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
        if (desc && desc.set) {
          Object.defineProperty(HTMLMediaElement.prototype, 'src', {
            configurable: true,
            get: desc.get,
            set: function(v) {
              try { report(String(v || '')); } catch (_) {}
              return desc.set.call(this, v);
            }
          });
        }
      } catch (_) {}
      function scanDom() {
        try {
          var videos = document.querySelectorAll('video, source');
          for (var i = 0; i < videos.length; i++) {
            var el = videos[i];
            if (el.tagName === 'VIDEO') {
              try { el.muted = true; } catch (_) {}
              if (el.currentSrc) report(el.currentSrc);
            }
            if (el.src) report(el.src);
            var attr = el.getAttribute && el.getAttribute('src');
            if (attr) report(attr);
          }
        } catch (_) {}
      }
      setInterval(scanDom, 350);
      document.addEventListener('DOMContentLoaded', scanDom, true);
    })();
    """
  }

  private let targetUrl: URL
  private let headers: [String: String]
  private let timeoutMs: Int
  private let parsedRules: [SniffRuleEntry]
  private let ads: [String]
  private let explicitClickScript: String
  private var activeCustomRegexes: [NSRegularExpression] = []
  private var activeExcludeRegexes: [NSRegularExpression] = []
  private var effectiveUa: String
  private var completion: FlutterResult?
  private var completed = false
  private var webView: WKWebView?
  private var dataStore: WKWebsiteDataStore?
  private var timeoutTask: Task<Void, Never>?

  private init(
    targetUrl: URL,
    headers: [String: String],
    timeoutMs: Int,
    rules: [SniffRuleRawPayload] = [],
    ads: [String] = [],
    clickScript: String = "",
    completion: @escaping FlutterResult
  ) {
    self.targetUrl = targetUrl
    self.headers = headers
    self.timeoutMs = timeoutMs
    self.ads = ads
      .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
      .filter { !$0.isEmpty }
    self.explicitClickScript = clickScript.trimmingCharacters(in: .whitespacesAndNewlines)

    var entries: [SniffRuleEntry] = []
    for raw in rules {
      let compiledRegexes = raw.regexPatterns.compactMap {
        try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
      }
      let compiledExcludes = raw.excludePatterns.compactMap {
        try? NSRegularExpression(pattern: $0, options: [.caseInsensitive])
      }
      entries.append(
        SniffRuleEntry(
          hosts: raw.hosts,
          regexPatterns: raw.regexPatterns,
          excludePatterns: raw.excludePatterns,
          regexes: compiledRegexes,
          excludes: compiledExcludes,
          clickScript: raw.clickScript
        )
      )
    }
    self.parsedRules = entries

    self.effectiveUa = Self.desktopSafariUA
    for (k, v) in headers {
      if k.lowercased() == "user-agent",
         !v.trimmingCharacters(in: .whitespaces).isEmpty,
         !v.lowercased().hasPrefix("okhttp/") {
        self.effectiveUa = v
        break
      }
    }
    self.completion = completion
    super.init()
    refreshMatchedRules(forHost: targetUrl.host ?? "")
  }

  nonisolated static func register(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "marco_movie/web_sniffer",
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "sniffMedia", let args = call.arguments as? [String: Any] {
        let urlStr = (args["url"] as? String) ?? ""
        let rawHeaders = (args["headers"] as? [String: Any]) ?? [:]
        var headers: [String: String] = [:]
        for (k, v) in rawHeaders {
          headers[k] = String(describing: v)
        }
        let timeoutMs = (args["timeoutMs"] as? Int) ?? 12000
        let rules = (args["rules"] as? [[String: Any]]) ?? []
        let ads = (args["ads"] as? [String]) ?? []
        let clickScript = (args["clickScript"] as? String) ?? ""
        HeadlessMediaWebSniffer.sniff(
          urlString: urlStr,
          headers: headers,
          timeoutMs: timeoutMs,
          rules: rules,
          ads: ads,
          clickScript: clickScript,
          completion: result
        )
      } else if call.method == "clearAdBlockCache" {
        result(true)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  nonisolated static func sniff(
    urlString: String,
    headers: [String: String],
    timeoutMs: Int,
    rules: [[String: Any]] = [],
    ads: [String] = [],
    clickScript: String = "",
    completion: @escaping FlutterResult
  ) {
    let safeRules: [SniffRuleRawPayload] = rules.map { raw in
      let hosts = (raw["hosts"] as? [Any])?
        .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty } ?? []
      let regexStrs = (raw["regex"] as? [Any])?
        .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty } ?? []
      let excludeStrs = (raw["exclude"] as? [Any])?
        .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty } ?? []
      let click = ((raw["click"] as? String) ?? (raw["script"] as? String) ?? "")
        .trimmingCharacters(in: .whitespacesAndNewlines)
      return SniffRuleRawPayload(
        hosts: hosts,
        regexPatterns: regexStrs,
        excludePatterns: excludeStrs,
        clickScript: click
      )
    }
    let safeAds = ads
    let safeClick = clickScript
    Task { @MainActor in
      guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = url.scheme?.lowercased(),
            (scheme == "http" || scheme == "https"),
            url.host != nil else {
        completion(nil)
        return
      }
      let instance = HeadlessMediaWebSniffer(
        targetUrl: url,
        headers: headers,
        timeoutMs: timeoutMs,
        rules: safeRules,
        ads: safeAds,
        clickScript: safeClick,
        completion: completion
      )
      activeSniffers.insert(instance)
      instance.start()
    }
  }

  private static func hostMatches(pattern: String, host: String) -> Bool {
    if pattern.isEmpty || pattern == "*" { return true }
    let lowerHost = host.lowercased()
    let lowerPat = pattern.lowercased()
    if lowerHost == lowerPat || lowerHost.hasSuffix("." + lowerPat) || lowerHost.contains(lowerPat) {
      return true
    }
    if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
      let range = NSRange(location: 0, length: lowerHost.utf16.count)
      if re.firstMatch(in: lowerHost, options: [], range: range) != nil {
        return true
      }
    }
    return false
  }

  private func matchedEntries(forHost host: String) -> [SniffRuleEntry] {
    parsedRules.filter { entry in
      if entry.hosts.isEmpty { return true }
      return entry.hosts.contains { Self.hostMatches(pattern: $0, host: host) }
    }
  }

  private func refreshMatchedRules(forHost host: String) {
    let entries = matchedEntries(forHost: host)
    activeCustomRegexes = entries.flatMap { $0.regexes }
    activeExcludeRegexes = entries.flatMap { $0.excludes }
  }

  private func isAdOrExcluded(_ raw: String) -> Bool {
    let lower = raw.lowercased()
    let host = URL(string: raw)?.host?.lowercased()
    let rawRange = NSRange(location: 0, length: raw.utf16.count)
    for ad in ads {
      if ad.hasPrefix("regex:") {
        let body = String(ad.dropFirst(6)).trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty,
           let re = try? NSRegularExpression(pattern: body, options: [.caseInsensitive]),
           re.firstMatch(in: raw, options: [], range: rawRange) != nil {
          return true
        }
        continue
      }
      if let host = host, (host == ad || host.hasSuffix("." + ad) || lower.contains(ad)) {
        return true
      } else if lower.contains(ad) {
        return true
      }
    }
    for ex in activeExcludeRegexes {
      if ex.firstMatch(in: raw, options: [], range: rawRange) != nil {
        return true
      }
    }
    return false
  }

  private func looksLikePlayableMedia(_ raw: String) -> Bool {
    if isAdOrExcluded(raw) {
      return false
    }
    let nsRange = NSRange(location: 0, length: raw.utf16.count)
    for re in activeCustomRegexes {
      if re.firstMatch(in: raw, options: [], range: nsRange) != nil {
        return true
      }
    }
    let lower = raw.lowercased()
    if lower.range(
      of: #"\.(?:js|mjs|css|png|jpe?g|gif|webp|svg|ico|woff2?|ttf|json|xml|vtt|srt|html?|php)(?:$|[?#])"#,
      options: .regularExpression
    ) != nil {
      return false
    }
    if lower.range(
      of: #"\.(?:m3u8?|mp4|flv|mkv|mpd|webm|m4v|mov)(?:$|[?#])"#,
      options: .regularExpression
    ) != nil {
      return true
    }
    return lower.range(
      of: #"[?&](?:type|format|mime)=[^&#]*(?:m3u8|mp4|flv|mpegurl|video)"#,
      options: .regularExpression
    ) != nil
  }

  private func start() {
    let config = WKWebViewConfiguration()
    let store = WKWebsiteDataStore.nonPersistent()
    self.dataStore = store
    config.websiteDataStore = store
    // Allow muted autoplay inside headless sniffer so lazy JS players trigger their media XHR/fetch immediately.
    config.mediaTypesRequiringUserActionForPlayback = []

    let matched = matchedEntries(forHost: targetUrl.host ?? "")
    let hookSource = Self.buildHookScript(
      customRegexPatterns: matched.flatMap { $0.regexPatterns },
      excludePatterns: matched.flatMap { $0.excludePatterns },
      adHosts: ads.filter { !$0.hasPrefix("regex:") }
    )
    let contentController = WKUserContentController()
    contentController.add(WeakMarcoWebScriptHandler(self), name: "marcoSniffer")
    contentController.addUserScript(
      WKUserScript(source: hookSource, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    )
    config.userContentController = contentController

    let wv = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720), configuration: config)
    wv.navigationDelegate = self
    wv.uiDelegate = self
    wv.customUserAgent = effectiveUa
    self.webView = wv

    var req = URLRequest(url: targetUrl, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12.0)
    for (k, v) in headers {
      if k.lowercased() == "user-agent" { continue }
      req.setValue(v, forHTTPHeaderField: k)
    }
    wv.load(req)

    let boundedMs = min(max(timeoutMs, 2000), 20000)
    timeoutTask?.cancel()
    timeoutTask = Task { @MainActor [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(boundedMs) * 1_000_000)
      guard !Task.isCancelled else { return }
      self?.finish(with: nil)
    }
  }

  func webView(
    _ webView: WKWebView,
    didReceive challenge: URLAuthenticationChallenge,
    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
  ) {
    if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
       let trust = challenge.protectionSpace.serverTrust {
      completionHandler(.useCredential, URLCredential(trust: trust))
      return
    }
    completionHandler(.performDefaultHandling, nil)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    guard !completed else { return }
    let host = webView.url?.host ?? targetUrl.host ?? ""
    refreshMatchedRules(forHost: host)
    var scripts: [String] = []
    if !explicitClickScript.isEmpty {
      scripts.append(explicitClickScript)
    }
    for entry in matchedEntries(forHost: host) where !entry.clickScript.isEmpty {
      scripts.append(entry.clickScript)
    }
    guard !scripts.isEmpty else { return }
    let combined = scripts.joined(separator: "\n")
    Task { @MainActor [weak self, weak webView] in
      try? await Task.sleep(nanoseconds: 250_000_000)
      guard let self = self, !self.completed, let wv = webView else { return }
      wv.evaluateJavaScript(combined, completionHandler: nil)
    }
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.cancel)
      return
    }
    let scheme = (url.scheme ?? "").lowercased()
    if scheme == "rtmp" || scheme == "rtsp" {
      completeWithMedia(url: url, referer: webView.url?.absoluteString ?? targetUrl.absoluteString)
      decisionHandler(.cancel)
      return
    }
    guard ["http", "https", "about", "blob", "data"].contains(scheme) else {
      decisionHandler(.cancel)
      return
    }
    if (scheme == "http" || scheme == "https") && looksLikePlayableMedia(url.absoluteString) {
      let ref = navigationAction.request.value(forHTTPHeaderField: "Referer")
        ?? webView.url?.absoluteString
        ?? targetUrl.absoluteString
      completeWithMedia(url: url, referer: ref)
      decisionHandler(.cancel)
      return
    }
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationResponse: WKNavigationResponse,
    decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
  ) {
    if let url = navigationResponse.response.url,
       let scheme = url.scheme?.lowercased(),
       (scheme == "http" || scheme == "https") {
      let mime = (navigationResponse.response.mimeType ?? "").lowercased()
      if !isAdOrExcluded(url.absoluteString)
          && (mime.contains("mpegurl")
              || mime.hasPrefix("video/")
              || mime.contains("dash+xml")
              || looksLikePlayableMedia(url.absoluteString)) {
        completeWithMedia(url: url, referer: webView.url?.absoluteString ?? targetUrl.absoluteString)
        decisionHandler(.cancel)
        return
      }
    }
    decisionHandler(.allow)
  }

  func webView(
    _ webView: WKWebView,
    createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    return nil
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    guard message.name == "marcoSniffer", !completed else { return }
    guard let body = message.body as? [String: Any],
          let rawUrl = body["url"] as? String,
          let mediaUrl = URL(string: rawUrl),
          let scheme = mediaUrl.scheme?.lowercased(),
          ["http", "https", "rtmp", "rtsp"].contains(scheme),
          mediaUrl.host != nil,
          looksLikePlayableMedia(mediaUrl.absoluteString) else {
      return
    }
    let pageUrl = (body["pageUrl"] as? String) ?? ""
    let referer = (pageUrl.hasPrefix("http://") || pageUrl.hasPrefix("https://"))
      ? pageUrl
      : (webView?.url?.absoluteString ?? targetUrl.absoluteString)
    completeWithMedia(url: mediaUrl, referer: referer)
  }

  private func completeWithMedia(url: URL, referer: String) {
    guard !completed else { return }
    let mediaHost = (url.host ?? "").lowercased()
    guard let store = dataStore?.httpCookieStore else {
      finish(with: [
        "url": url.absoluteString,
        "headers": ["Referer": referer, "User-Agent": effectiveUa],
      ])
      return
    }
    store.getAllCookies { [weak self] cookies in
      Task { @MainActor [weak self] in
        guard let self = self, !self.completed else { return }
        let now = Date()
        var cookiePairs: [String] = []
        for c in cookies {
          if c.value.isEmpty { continue }
          if let exp = c.expiresDate, exp <= now { continue }
          let rawDom = c.domain.lowercased()
          let cleanDom = rawDom.trimmingCharacters(in: CharacterSet(charactersIn: "."))
          let matched = rawDom.hasPrefix(".")
            ? (mediaHost == cleanDom || mediaHost.hasSuffix("." + cleanDom))
            : (mediaHost == cleanDom)
          if matched {
            cookiePairs.append("\(c.name)=\(c.value)")
          }
        }
        var outHeaders: [String: String] = [
          "Referer": referer,
          "User-Agent": self.effectiveUa,
        ]
        if !cookiePairs.isEmpty {
          outHeaders["Cookie"] = cookiePairs.joined(separator: "; ")
        }
        self.finish(with: [
          "url": url.absoluteString,
          "headers": outHeaders,
        ])
      }
    }
  }

  private func finish(with payload: [String: Any]?) {
    guard !completed else { return }
    completed = true
    timeoutTask?.cancel()
    timeoutTask = nil
    webView?.configuration.userContentController.removeScriptMessageHandler(forName: "marcoSniffer")
    webView?.stopLoading()
    webView?.navigationDelegate = nil
    webView?.uiDelegate = nil
    webView = nil
    dataStore = nil
    let callback = completion
    completion = nil
    Self.activeSniffers.remove(self)
    callback?(payload)
  }
}

// MARK: - Interactive macOS Netdisk Web Auth Window (marco_movie/netdisk_auth)

@MainActor
final class MarcoNetdiskWebAuthWindow: NSObject,
  NSWindowDelegate,
  WKNavigationDelegate,
  WKUIDelegate,
  WKScriptMessageHandler,
  WKHTTPCookieStoreObserver
{
  private static var activeWindows: Set<MarcoNetdiskWebAuthWindow> = []
  private static let desktopSafariUA =
    "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Safari/605.1.15"

  private static let aliHookScript = #"""
  (function() {
    var host = String(location.hostname || '').toLowerCase();
    if (!host.endsWith('aliyundrive.com') && !host.endsWith('alipan.com')) return;
    var reported = false;
    function post(payload) {
      if (reported) return;
      try {
        if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.marcoAuth) {
          reported = true;
          window.webkit.messageHandlers.marcoAuth.postMessage(payload);
        }
      } catch (_) {}
    }
    function inspectObject(obj) {
      if (!obj || reported) return;
      if (typeof obj === 'string') {
        var s = obj.trim();
        if (s.charCodeAt(0) === 123) {
          try { obj = JSON.parse(s); } catch (_) { return; }
        } else {
          return;
        }
      }
      if (typeof obj !== 'object') return;
      var rt = (obj.tokenInfo && (obj.tokenInfo.refresh_token || obj.tokenInfo.refreshToken))
        || obj.refresh_token || obj.refreshToken
        || (obj.pds_login_result && (obj.pds_login_result.refreshToken || obj.pds_login_result.refresh_token))
        || (obj.data && (obj.data.refresh_token || obj.data.refreshToken));
      if (typeof rt === 'string' && rt.length >= 16 && rt.indexOf('=') === -1) {
        post({ type: 'credential', credential: 'ali_token=' + rt });
        return;
      }
      var biz = obj.bizExt || (obj.data && obj.data.bizExt) || (obj.content && obj.content.data && obj.content.data.bizExt);
      if (typeof biz === 'string' && biz.length >= 16) {
        post({ type: 'bizExt', bizExt: biz });
      }
    }
    function scanStorage() {
      try {
        var tok = window.localStorage && window.localStorage.getItem('token');
        if (tok) inspectObject(tok);
      } catch (_) {}
    }
    window.addEventListener('message', function(e) {
      try { inspectObject(e && e.data); } catch (_) {}
    }, true);
    try {
      var origSetItem = Storage.prototype.setItem;
      Storage.prototype.setItem = function(k, v) {
        try {
          if (k === 'token' && typeof v === 'string') inspectObject(v);
        } catch (_) {}
        return origSetItem.apply(this, arguments);
      };
    } catch (_) {}
    try {
      var origOpen = XMLHttpRequest.prototype.open;
      var origSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function(m, u) {
        this.__marcoUrl = String(u || '');
        return origOpen.apply(this, arguments);
      };
      XMLHttpRequest.prototype.send = function() {
        this.addEventListener('load', function() {
          try {
            var u = this.__marcoUrl || '';
            if (u.indexOf('token') !== -1 || u.indexOf('login') !== -1 || u.indexOf('oauth') !== -1) {
              inspectObject(this.responseText);
            }
          } catch (_) {}
        });
        return origSend.apply(this, arguments);
      };
    } catch (_) {}
    try {
      if (window.fetch) {
        var origFetch = window.fetch;
        window.fetch = function() {
          var first = arguments[0];
          var u = String(first && first.url ? first.url : first || '');
          return origFetch.apply(this, arguments).then(function(res) {
            try {
              if (u.indexOf('token') !== -1 || u.indexOf('login') !== -1 || u.indexOf('oauth') !== -1) {
                res.clone().text().then(inspectObject).catch(function() {});
              }
            } catch (_) {}
            return res;
          });
        };
      }
    } catch (_) {}
    setInterval(scanStorage, 900);
    document.addEventListener('DOMContentLoaded', scanStorage, true);
  })();
  """#

  private let driveKey: String
  private let initialUrlString: String
  private var channelCompletion: (([String: Any]?) -> Void)?
  private var completed = false
  private var panAuthTriggered = false
  private var window: NSWindow?
  private var webView: WKWebView?
  private var dataStore: WKWebsiteDataStore?
  private var hintLabel: NSTextField?
  private var baiduFallbackTask: Task<Void, Never>?

  private init(
    drive: String,
    urlString: String,
    channelCompletion: @escaping ([String: Any]?) -> Void
  ) {
    self.driveKey = drive.lowercased()
    self.initialUrlString = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
    self.channelCompletion = channelCompletion
    super.init()
  }

  static func defaultAuthUrl(for drive: String) -> String {
    switch drive.lowercased() {
    case "quark":
      return "https://pan.quark.cn/"
    case "uc":
      return "https://drive.uc.cn/"
    case "baidu":
      return "https://passport.baidu.com/v2/?login&tpl=netdisk&u=https%3A%2F%2Fpan.baidu.com%2Fdisk%2Fhome"
    case "ali":
      return "https://www.alipan.com/"
    default:
      return ""
    }
  }

  nonisolated static func register(binaryMessenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "marco_movie/netdisk_auth",
      binaryMessenger: binaryMessenger
    )
    channel.setMethodCallHandler { call, result in
      if call.method == "startWebAuth", let args = call.arguments as? [String: Any] {
        let drive = (args["drive"] as? String) ?? ""
        let urlStr = (args["url"] as? String) ?? ""
        Task { @MainActor in
          MarcoNetdiskWebAuthWindow.presentForChannel(
            drive: drive,
            urlString: urlStr,
            completion: result
          )
        }
      } else {
        result(FlutterMethodNotImplemented)
      }
    }
  }

  static func present(
    drive: String,
    urlString: String = "",
    completion: @escaping (String?) -> Void
  ) {
    let resolvedUrl = urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? defaultAuthUrl(for: drive)
      : urlString
    presentRaw(drive: drive, urlString: resolvedUrl) { payload in
      guard let payload = payload, let type = payload["type"] as? String else {
        completion(nil)
        return
      }
      if type == "credential", let cred = payload["credential"] as? String, !cred.isEmpty {
        completion(cred)
      } else if type == "bizExt", let biz = payload["bizExt"] as? String {
        completion(Self.decodeAliBizExtToCredential(biz))
      } else {
        completion(nil)
      }
    }
  }

  static func presentForChannel(
    drive: String,
    urlString: String,
    completion: @escaping FlutterResult
  ) {
    let resolvedUrl = urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      ? defaultAuthUrl(for: drive)
      : urlString
    presentRaw(drive: drive, urlString: resolvedUrl) { payload in
      completion(payload)
    }
  }

  private static func presentRaw(
    drive: String,
    urlString: String,
    completion: @escaping ([String: Any]?) -> Void
  ) {
    guard !urlString.isEmpty, let _ = URL(string: urlString) else {
      completion(nil)
      return
    }
    let controller = MarcoNetdiskWebAuthWindow(
      drive: drive,
      urlString: urlString,
      channelCompletion: completion
    )
    activeWindows.insert(controller)
    controller.openWindow()
  }

  private static func decodeAliBizExtToCredential(_ bizExt: String) -> String? {
    guard let data = Data(base64Encoded: bizExt),
          let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
      return nil
    }
    if let pds = obj["pds_login_result"] as? [String: Any] {
      if let rt = (pds["refreshToken"] as? String) ?? (pds["refresh_token"] as? String),
         rt.count >= 16 {
        return "ali_token=\(rt)"
      }
    }
    if let rt = (obj["refresh_token"] as? String) ?? (obj["refreshToken"] as? String),
       rt.count >= 16 {
      return "ali_token=\(rt)"
    }
    return nil
  }

  private func windowTitle() -> String {
    switch driveKey {
    case "baidu": return "百度网盘登录授权"
    case "ali": return "阿里云盘登录授权"
    case "quark": return "夸克网盘登录授权"
    case "uc": return "UC 网盘登录授权"
    case "pan115": return "115 网盘网页登录"
    case "thunder": return "迅雷云盘网页登录"
    case "tianyi": return "天翼云盘网页登录"
    case "guangya": return "光鸭网盘网页登录"
    case "yidong": return "移动云盘网页登录"
    case "pikpak": return "PikPak 网页登录"
    default: return "网盘账号授权"
    }
  }

  private func initialHintText() -> String {
    switch driveKey {
    case "baidu":
      return "请在下方登录百度账号，系统将自动捕获网盘会话凭据并安全保存"
    case "ali":
      return "请在下方登录阿里云盘账号，登录完成后将自动捕获令牌并关闭窗口"
    case "quark":
      return "请在下方登录夸克网盘（支持扫码或账号密码），完成后自动同步"
    case "uc":
      return "请在下方登录 UC 网盘，登录完成后将自动同步账号凭据"
    default:
      return "在下方网页完成登录后，点击右侧「提取 Cookie」即可保存并同步至全部片源"
    }
  }

  private func openWindow() {
    let win = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 540, height: 680),
      styleMask: [.titled, .closable, .miniaturizable, .resizable],
      backing: .buffered,
      defer: false
    )
    win.title = windowTitle()
    win.minSize = NSSize(width: 440, height: 520)
    win.isReleasedWhenClosed = false
    win.isRestorable = false
    win.delegate = self

    let rootView = NSView(frame: win.contentLayoutRect)
    rootView.translatesAutoresizingMaskIntoConstraints = true
    rootView.autoresizingMask = [.width, .height]
    win.contentView = rootView

    let headerBar = NSView()
    headerBar.translatesAutoresizingMaskIntoConstraints = false
    headerBar.wantsLayer = true

    let label = NSTextField(wrappingLabelWithString: initialHintText())
    label.translatesAutoresizingMaskIntoConstraints = false
    label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
    label.textColor = .secondaryLabelColor
    self.hintLabel = label

    let captureBtn = NSButton(title: "提取 Cookie", target: self, action: #selector(captureAllCookiesTapped))
    captureBtn.translatesAutoresizingMaskIntoConstraints = false
    captureBtn.bezelStyle = .rounded
    captureBtn.controlSize = .small
    let showCaptureBtn = !["quark", "uc", "baidu", "ali"].contains(driveKey)
    captureBtn.isHidden = !showCaptureBtn

    let reloadBtn = NSButton(title: "刷新", target: self, action: #selector(reloadTapped))
    reloadBtn.translatesAutoresizingMaskIntoConstraints = false
    reloadBtn.bezelStyle = .rounded
    reloadBtn.controlSize = .small

    let closeBtn = NSButton(title: "关闭", target: self, action: #selector(closeTapped))
    closeBtn.translatesAutoresizingMaskIntoConstraints = false
    closeBtn.bezelStyle = .rounded
    closeBtn.controlSize = .small

    let separator = NSBox()
    separator.translatesAutoresizingMaskIntoConstraints = false
    separator.boxType = .separator

    headerBar.addSubview(label)
    headerBar.addSubview(captureBtn)
    headerBar.addSubview(reloadBtn)
    headerBar.addSubview(closeBtn)

    let config = WKWebViewConfiguration()
    let store = WKWebsiteDataStore.nonPersistent()
    self.dataStore = store
    config.websiteDataStore = store

    let contentController = WKUserContentController()
    contentController.add(WeakMarcoWebScriptHandler(self), name: "marcoAuth")
    if driveKey == "ali" {
      contentController.addUserScript(
        WKUserScript(
          source: Self.aliHookScript,
          injectionTime: .atDocumentStart,
          forMainFrameOnly: false
        )
      )
    }
    config.userContentController = contentController
    store.httpCookieStore.add(self)

    let wv = WKWebView(frame: .zero, configuration: config)
    wv.translatesAutoresizingMaskIntoConstraints = false
    wv.navigationDelegate = self
    wv.uiDelegate = self
    wv.allowsBackForwardNavigationGestures = true
    wv.customUserAgent = Self.desktopSafariUA
    self.webView = wv

    rootView.addSubview(headerBar)
    rootView.addSubview(separator)
    rootView.addSubview(wv)

    let labelTrailingAnchor = showCaptureBtn ? captureBtn.leadingAnchor : reloadBtn.leadingAnchor
    NSLayoutConstraint.activate([
      headerBar.topAnchor.constraint(equalTo: rootView.topAnchor),
      headerBar.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
      headerBar.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

      label.topAnchor.constraint(equalTo: headerBar.topAnchor, constant: 10),
      label.bottomAnchor.constraint(equalTo: headerBar.bottomAnchor, constant: -10),
      label.leadingAnchor.constraint(equalTo: headerBar.leadingAnchor, constant: 14),
      label.trailingAnchor.constraint(lessThanOrEqualTo: labelTrailingAnchor, constant: -10),

      closeBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
      closeBtn.trailingAnchor.constraint(equalTo: headerBar.trailingAnchor, constant: -14),

      reloadBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
      reloadBtn.trailingAnchor.constraint(equalTo: closeBtn.leadingAnchor, constant: -8),

      captureBtn.centerYAnchor.constraint(equalTo: headerBar.centerYAnchor),
      captureBtn.trailingAnchor.constraint(equalTo: reloadBtn.leadingAnchor, constant: -8),

      separator.topAnchor.constraint(equalTo: headerBar.bottomAnchor),
      separator.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
      separator.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),

      wv.topAnchor.constraint(equalTo: separator.bottomAnchor),
      wv.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
      wv.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
      wv.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),
    ])

    self.window = win
    win.center()
    win.makeKeyAndOrderFront(nil)
    NSApp.activate()

    if let targetUrl = URL(string: initialUrlString) {
      wv.load(URLRequest(url: targetUrl))
    }
  }

  @objc private func captureAllCookiesTapped() {
    guard !completed, let store = dataStore?.httpCookieStore else { return }
    store.getAllCookies { [weak self] cookies in
      Task { @MainActor [weak self] in
        guard let self = self, !self.completed else { return }
        let now = Date()
        var map: [String: String] = [:]
        for c in cookies {
          if c.value.isEmpty { continue }
          if let exp = c.expiresDate, exp <= now { continue }
          map[c.name] = c.value
        }
        if map.isEmpty {
          self.hintLabel?.stringValue = "当前页面尚未检测到登录 Cookie，请完成登录后再试"
          return
        }
        let header = map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
        self.finish(with: ["type": "credential", "credential": header], closeWindow: true)
      }
    }
  }

  @objc private func reloadTapped() {
    if let url = webView?.url {
      webView?.load(URLRequest(url: url))
    } else if let targetUrl = URL(string: initialUrlString) {
      webView?.load(URLRequest(url: targetUrl))
    }
  }

  @objc private func closeTapped() {
    finish(with: nil, closeWindow: true)
  }

  func windowWillClose(_ notification: Notification) {
    finish(with: nil, closeWindow: false)
  }

  // MARK: - WKNavigationDelegate & WKUIDelegate

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    guard let url = navigationAction.request.url else {
      decisionHandler(.allow)
      return
    }
    let scheme = (url.scheme ?? "").lowercased()
    if ["http", "https", "about", "data", "blob", "javascript"].contains(scheme) {
      decisionHandler(.allow)
      return
    }
    decisionHandler(.cancel)
  }

  func webView(
    _ webView: WKWebView,
    createWebViewWith configuration: WKWebViewConfiguration,
    for navigationAction: WKNavigationAction,
    windowFeatures: WKWindowFeatures
  ) -> WKWebView? {
    if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
      let scheme = (url.scheme ?? "").lowercased()
      if ["http", "https"].contains(scheme) {
        webView.load(navigationAction.request)
      }
    }
    return nil
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    inspectCookies()
  }

  nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
    Task { @MainActor [weak self] in
      self?.inspectCookies()
    }
  }

  func userContentController(
    _ userContentController: WKUserContentController,
    didReceive message: WKScriptMessage
  ) {
    guard message.name == "marcoAuth", !completed else { return }
    guard let body = message.body as? [String: Any],
          let type = body["type"] as? String else {
      return
    }
    if type == "credential", let cred = body["credential"] as? String, !cred.isEmpty {
      finish(with: ["type": "credential", "credential": cred], closeWindow: true)
    } else if type == "bizExt", let biz = body["bizExt"] as? String, !biz.isEmpty {
      if let decodedCred = Self.decodeAliBizExtToCredential(biz) {
        finish(with: ["type": "credential", "credential": decodedCred], closeWindow: true)
      } else {
        finish(with: ["type": "bizExt", "bizExt": biz], closeWindow: true)
      }
    }
  }

  // MARK: - Cookie Inspection

  private func inspectCookies() {
    guard !completed, let store = dataStore?.httpCookieStore else { return }
    store.getAllCookies { [weak self] cookies in
      Task { @MainActor [weak self] in
        guard let self = self, !self.completed else { return }
        let now = Date()
        let valid = cookies.filter { c in
          if c.value.isEmpty { return false }
          if let exp = c.expiresDate, exp <= now { return false }
          return true
        }
        switch self.driveKey {
        case "baidu":
          self.evaluateBaiduCookies(valid)
        case "quark":
          self.evaluateQuarkCookies(valid)
        case "uc":
          self.evaluateUcCookies(valid)
        default:
          break
        }
      }
    }
  }

  private func evaluateBaiduCookies(_ valid: [HTTPCookie]) {
    var bduss = ""
    var panStoken = ""
    var rootStoken = ""
    var extra: [String: String] = [:]
    let allowedNames: Set<String> = ["BDUSS", "STOKEN", "PTOKEN", "BAIDUID", "PANPSC", "csrfToken"]
    for c in valid {
      guard allowedNames.contains(c.name) else { continue }
      let dom = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
      guard dom == "baidu.com" || dom == "pan.baidu.com" else { continue }
      if c.name == "BDUSS" {
        bduss = c.value
      } else if c.name == "STOKEN" {
        if dom == "pan.baidu.com" {
          panStoken = c.value
        } else {
          rootStoken = c.value
        }
      } else if dom == "pan.baidu.com" || extra[c.name] == nil {
        extra[c.name] = c.value
      }
    }
    guard !bduss.isEmpty else { return }
    let bestStoken = !panStoken.isEmpty ? panStoken : rootStoken
    if !panStoken.isEmpty {
      finishBaiduWith(bduss: bduss, stoken: bestStoken, extra: extra)
      return
    }
    if !panAuthTriggered {
      panAuthTriggered = true
      hintLabel?.stringValue = "已获取百度授权，正在同步网盘会话…"
      if let authUrl = URL(
        string: "https://passport.baidu.com/v3/login/api/auth?return_type=3&tpl=netdisk&u=https%3A%2F%2Fpan.baidu.com%2Fdisk%2Fhome"
      ) {
        webView?.load(URLRequest(url: authUrl))
      }
      baiduFallbackTask?.cancel()
      baiduFallbackTask = Task { @MainActor [weak self] in
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        guard !Task.isCancelled, let self = self, !self.completed else { return }
        self.dataStore?.httpCookieStore.getAllCookies { [weak self] latest in
          Task { @MainActor [weak self] in
            guard let self = self, !self.completed else { return }
            let now = Date()
            var finalBduss = ""
            var finalStoken = ""
            var finalExtra: [String: String] = [:]
            for c in latest {
              if c.value.isEmpty { continue }
              if let exp = c.expiresDate, exp <= now { continue }
              let dom = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
              guard dom == "baidu.com" || dom == "pan.baidu.com" else { continue }
              if c.name == "BDUSS" {
                finalBduss = c.value
              } else if c.name == "STOKEN" {
                if dom == "pan.baidu.com" || finalStoken.isEmpty {
                  finalStoken = c.value
                }
              } else if ["PTOKEN", "BAIDUID", "PANPSC", "csrfToken"].contains(c.name) {
                if dom == "pan.baidu.com" || finalExtra[c.name] == nil {
                  finalExtra[c.name] = c.value
                }
              }
            }
            if !finalBduss.isEmpty {
              self.finishBaiduWith(bduss: finalBduss, stoken: finalStoken, extra: finalExtra)
            }
          }
        }
      }
    } else if webView?.url?.host?.lowercased() == "pan.baidu.com" && !bestStoken.isEmpty {
      finishBaiduWith(bduss: bduss, stoken: bestStoken, extra: extra)
    }
  }

  private func finishBaiduWith(bduss: String, stoken: String, extra: [String: String]) {
    var parts: [String] = ["BDUSS=\(bduss)"]
    if !stoken.isEmpty {
      parts.append("STOKEN=\(stoken)")
    }
    for key in ["PTOKEN", "BAIDUID", "PANPSC", "csrfToken"] {
      if let v = extra[key], !v.isEmpty {
        parts.append("\(key)=\(v)")
      }
    }
    finish(with: ["type": "credential", "credential": parts.joined(separator: "; ")], closeWindow: true)
  }

  private func evaluateQuarkCookies(_ valid: [HTTPCookie]) {
    var map: [String: String] = [:]
    for c in valid {
      let dom = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
      if dom == "quark.cn" || dom.hasSuffix(".quark.cn") {
        map[c.name] = c.value
      }
    }
    guard let pus = map["__pus"], !pus.isEmpty,
          let puus = map["__puus"], !puus.isEmpty else {
      return
    }
    let header = map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    finish(with: ["type": "credential", "credential": header], closeWindow: true)
  }

  private func evaluateUcCookies(_ valid: [HTTPCookie]) {
    var map: [String: String] = [:]
    for c in valid {
      let dom = c.domain.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
      if dom == "uc.cn" || dom.hasSuffix(".uc.cn") {
        map[c.name] = c.value
      }
    }
    let pus = map["__pus"] ?? ""
    let puus = map["__puus"] ?? ""
    guard !pus.isEmpty || !puus.isEmpty else { return }
    let header = map.map { "\($0.key)=\($0.value)" }.joined(separator: "; ")
    finish(with: ["type": "credential", "credential": header], closeWindow: true)
  }

  // MARK: - Cleanup & Finish

  private func finish(with payload: [String: Any]?, closeWindow: Bool) {
    guard !completed else { return }
    completed = true
    baiduFallbackTask?.cancel()
    baiduFallbackTask = nil
    if let store = dataStore?.httpCookieStore {
      store.remove(self)
    }
    webView?.configuration.userContentController.removeScriptMessageHandler(forName: "marcoAuth")
    webView?.stopLoading()
    webView?.navigationDelegate = nil
    webView?.uiDelegate = nil
    webView = nil
    dataStore = nil

    let win = window
    win?.delegate = nil
    window = nil
    if closeWindow {
      win?.close()
    }

    let callback = channelCompletion
    channelCompletion = nil
    Self.activeWindows.remove(self)
    callback?(payload)
  }
}
