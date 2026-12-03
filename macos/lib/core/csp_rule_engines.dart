import 'dart:convert';
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as pkg_crypto;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'catpaw_crypto.dart';
import 'cms_parser.dart';
import 'csp_bridge.dart';
import 'models.dart';
import 'wogg_netdisk_adapter.dart';

typedef CspHttpFormPoster = Future<String> Function(
  String url,
  Map<String, String> form, {
  Map<String, String> headers,
  Duration? requestTimeout,
});

/// Declarative data-only rule engine for TVBox `csp_XBPQ`, `csp_XYQ`/`csp_XYQHiker`,
/// `csp_XP`/`csp_XPath*`, `csp_App*` (`AppYsV2`/`AppV2`/`AppGet`/`AppRJ`/`AppQi`/
/// `App3Q`/`AppDrama*`/`AppV6`/`AppYQK`/`AppFox`/`AppShark`/`AppTT`/`Hxq`/
/// `PanMarket`/etc.), jar-less `csp_T4`, configured `csp_Alist`/`csp_WebDAV`,
/// and adaptive HTTP `csp_*` sources without needing any external `.jar`.
class CspRuleEngines {
  static const String _desktopUa =
      'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String _mobileUa =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 '
      '(KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';
  static const String _okHttpUa = 'okhttp/3.14.9';

  static final Map<String, Map<String, dynamic>> _ruleCache = {};
  static final Map<String, String> _appProtocolCache = {};
  static final Map<String, _AppCandidateConfig> _resolvedAppConfigCache = {};
  static final Map<String, List<String>> _domainPoolCache = {};
  static final Map<String, String> _adaptiveModeCache = {};

  static final RegExp _blockedRuleApiPattern = RegExp(
    r'^csp_(?:sixv|p2p|magnet|thunderbt|xunleibt|music(?:guard|spider)?$|wexaiyueyue|ainewguanying|ainewlibvio|soaipansoo|aipan1me|aidj|manjuai|duanjuai|book|maiduidui|sportai|sssp|fakeai115|local|unknown|unported|testpending|customandroid|wogg(?:guard|spider)?$|s_zps(?:guard|spider)?$|ucss(?:guard|spider)?$|bpanso(?:guard|spider)?$)',
    caseSensitive: false,
  );

  static String _stripApiSuffixes(String rawApi) {
    var s = rawApi.trim().toLowerCase();
    var prev = '';
    while (prev != s) {
      prev = s;
      s = s.replaceFirst(RegExp(r'(?:guard|spider)$'), '');
    }
    return s;
  }

  static bool isXbpqSite(CmsSite site) {
    if (site.type != 3 && site.type != 4) return false;
    final stem = _stripApiSuffixes(site.api);
    return RegExp(r'^csp_xbpq(?:v?\d+)?$').hasMatch(stem);
  }

  static bool isXyqSite(CmsSite site) {
    if (site.type != 3 && site.type != 4) return false;
    final stem = _stripApiSuffixes(site.api);
    return RegExp(r'^csp_xyq(?:hiker)?(?:v?\d+)?$').hasMatch(stem);
  }

  static bool isXpathSite(CmsSite site) {
    if (site.type != 3 && site.type != 4) return false;
    final stem = _stripApiSuffixes(site.api);
    return RegExp(r'^csp_(?:xp|xpath(?:filter|mac|macfilter)?)(?:v?\d+)?$')
        .hasMatch(stem);
  }

  static bool isAppApiSite(CmsSite site) {
    if (site.type != 3 && site.type != 4) return false;
    final lowerApi = site.api.trim().toLowerCase();
    if (_blockedRuleApiPattern.hasMatch(lowerApi)) return false;
    final stem = _stripApiSuffixes(lowerApi);
    return RegExp(
      r'^csp_(?:app[a-z0-9_]*|getapp[a-z0-9_]*|qiji[a-z0-9_]*|hxq[a-z0-9_]*|market[a-z0-9_]*|panmarket[a-z0-9_]*|cms[a-z0-9_]*|maccms[a-z0-9_]*|vod[a-z0-9_]*|apple[a-z0-9_]*)$',
    ).hasMatch(stem);
  }

  static bool isT4RuleSite(CmsSite site) {
    if (site.type != 3 && site.type != 4) return false;
    final stem = _stripApiSuffixes(site.api);
    return RegExp(r'^csp_t4(?:v?\d+)?$').hasMatch(stem);
  }

  static bool isWebDavOrAlistSite(CmsSite site) {
    if (site.type != 3 && site.type != 4) return false;
    final stem = _stripApiSuffixes(site.api);
    return RegExp(r'^csp_(?:alist|webdav)(?:v?\d+)?$').hasMatch(stem);
  }

  static bool isHtmlVodFallbackSite(CmsSite site) {
    if (site.type != 3 || site.pluginReference.trim().isNotEmpty) return false;
    final lowerApi = site.api.trim().toLowerCase();
    if (_blockedRuleApiPattern.hasMatch(lowerApi)) return false;
    final stem = _stripApiSuffixes(lowerApi);
    return RegExp(
      r'^csp_(?:libvio|libo|newcz|czzy|czspp|cz01|changzhang|dm84|auete|bttwoo|bite|fy|fengyun|guazi|wencai|nuomi|nmys|haimian|jpys|jpj|jianpian|nmyswv|hmys|jumitv|rebo|juxiafan|duboku|ikanbot|hanxiaoquan|bobo|modu|qimiao|haokan|ddys|subaibai|saohuo|zxzj|kuaikan|nnyy|bdys|dygang|mp4us|freeok|hdmoli|novipnoad|lowend|yfsp|olevod|sir88|kanqiu|kugou|wexai[a-z0-9_]+|ainew(?:ikanbot|yiys))$',
    ).hasMatch(stem);
  }

  static Map<String, dynamic>? _tryDecodeJsonExtObject(String rawExt) {
    final trimmed = rawExt.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('{')) {
      try {
        return parseLenientJsonObject(trimmed);
      } catch (_) {
        return null;
      }
    }
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      var candidate = trimmed;
      if (candidate.toLowerCase().startsWith('base64://')) {
        candidate = candidate.substring('base64://'.length);
      }
      final compact = candidate.replaceAll(RegExp(r'\s+'), '');
      if (compact.length >= 16 &&
          RegExp(r'^[A-Za-z0-9+/_-]+={0,2}$').hasMatch(compact)) {
        var b64 = compact.replaceAll('-', '+').replaceAll('_', '/');
        while (b64.length % 4 != 0) {
          b64 += '=';
        }
        try {
          final decoded =
              utf8.decode(base64Decode(b64), allowMalformed: true).trim();
          if (decoded.startsWith('{')) {
            return parseLenientJsonObject(decoded);
          }
        } catch (_) {}
      }
    }
    return null;
  }

  static String? _detectRuleKindFromMap(
    Map<String, dynamic> map, {
    String rawExt = '',
  }) {
    if (map.containsKey('分类url') ||
        map.containsKey('数组') ||
        map.containsKey('播放数组') ||
        map.containsKey('主页url')) {
      return 'xbpq';
    }
    if (map.containsKey('分类链接') ||
        map.containsKey('列表数组规则') ||
        map.containsKey('分类列表数组规则') ||
        map.containsKey('首页推荐链接') ||
        map.containsKey('首页片单列表数组规则')) {
      return 'xyq';
    }
    if (map.containsKey('cateUrl') ||
        map.containsKey('homeVodNode') ||
        map.containsKey('dtUrl')) {
      return 'xpath';
    }
    if ((map.containsKey('dataKey') ||
            map.containsKey('dataIv') ||
            map.containsKey('aesKey') ||
            map.containsKey('data_key')) &&
        (rawExt.isEmpty || _extractHttpUrlFromExt(rawExt).isNotEmpty)) {
      return 'app';
    }
    return null;
  }

  static String? _detectInlineRuleKind(String rawExt) {
    final map = _tryDecodeJsonExtObject(rawExt);
    if (map == null) return null;
    return _detectRuleKindFromMap(map, rawExt: rawExt);
  }

  static String _normalizeUrlToken(String raw) {
    var v = raw.trim();
    if (v.isEmpty) return '';
    if (v.startsWith('//')) v = 'https:$v';
    if (!v.contains('://') &&
        RegExp(r'^[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}(?::\d+)?(?:/[^\s]*)?$')
            .hasMatch(v)) {
      v = 'https://$v';
    }
    final uri = Uri.tryParse(v);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      return '';
    }
    return uri.toString();
  }

  static String _extractHttpUrlFromExt(String rawExt) {
    final trimmed = rawExt.trim();
    if (trimmed.isEmpty) return '';
    final map = _tryDecodeJsonExtObject(trimmed);
    if (map != null) {
      for (final key in const [
        'url',
        'urls',
        'api',
        'apiUrl',
        'host',
        'hosts',
        'site',
        'sites',
        'siteUrl',
        'siteUrls',
        'site_url',
        'site_urls',
        'domain',
        'domains',
        'server',
        'servers',
        'baseUrl',
        'base_url',
        'json',
        'rule',
        'config',
      ]) {
        final rawVal = map[key];
        if (rawVal is String) {
          final firstSeg = rawVal.split(RegExp(r'\||\$\$\$|\$|\s')).first;
          final norm = _normalizeUrlToken(firstSeg);
          if (norm.isNotEmpty) return norm;
        } else if (rawVal is List) {
          for (final item in rawVal) {
            if (item is String) {
              final firstSeg = item.split(RegExp(r'\||\$\$\$|\$|\s')).first;
              final norm = _normalizeUrlToken(firstSeg);
              if (norm.isNotEmpty) return norm;
            }
          }
        }
      }
      if (map['drives'] is List) {
        for (final d in map['drives'] as List) {
          if (d is Map) {
            final norm = _normalizeUrlToken('${d['server'] ?? d['url'] ?? ''}');
            if (norm.isNotEmpty) return norm;
          }
        }
      }
      return '';
    }
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      final firstPart = trimmed.split(RegExp(r'\||\$\$\$|\$|[\s;#]')).first;
      return _normalizeUrlToken(firstPart);
    }
    // Support `|` / `$` / `$$$` delimited strings like `url|key|iv` or `token$url`.
    for (final seg in trimmed.split(RegExp(r'\||\$\$\$|\$|[\s,;#]+'))) {
      final norm = _normalizeUrlToken(seg);
      if (norm.isNotEmpty) return norm;
    }
    // Base64-encoded plain URL, `url|key|iv`, or `$`-delimited URL
    var b64Input = trimmed;
    if (b64Input.toLowerCase().startsWith('base64://')) {
      b64Input = b64Input.substring('base64://'.length);
    }
    final compact = b64Input.replaceAll(RegExp(r'\s+'), '');
    if (compact.length >= 16 &&
        RegExp(r'^[A-Za-z0-9+/_-]+={0,2}$').hasMatch(compact)) {
      var b64 = compact.replaceAll('-', '+').replaceAll('_', '/');
      while (b64.length % 4 != 0) {
        b64 += '=';
      }
      try {
        final decoded =
            utf8.decode(base64Decode(b64), allowMalformed: true).trim();
        for (final seg in decoded.split(RegExp(r'\||\$\$\$|\$|[\s,;#]+'))) {
          final norm = _normalizeUrlToken(seg);
          if (norm.isNotEmpty) return norm;
        }
      } catch (_) {}
    }
    return '';
  }

  static List<({String name, String server})> _extractAlistDrivesFromExt(
    String rawExt,
  ) {
    final drives = <({String name, String server})>[];
    final map = _tryDecodeJsonExtObject(rawExt);
    if (map != null && map['drives'] is List) {
      for (final d in map['drives'] as List) {
        if (d is Map) {
          final server = _normalizeUrlToken('${d['server'] ?? d['url'] ?? ''}');
          if (server.isNotEmpty) {
            final name = (d['name'] ?? '网盘 ${drives.length + 1}').toString().trim();
            drives.add((name: name.isEmpty ? '网盘 ${drives.length + 1}' : name, server: server));
          }
        }
      }
      if (drives.isNotEmpty) return drives;
    }
    final trimmed = rawExt.trim();
    if (trimmed.contains(r'$') && !trimmed.startsWith('{')) {
      for (final part in trimmed.split('#')) {
        final idx = part.indexOf(r'$');
        if (idx > 0) {
          final name = part.substring(0, idx).trim();
          final server = _normalizeUrlToken(part.substring(idx + 1).trim());
          if (server.isNotEmpty) {
            drives.add((name: name.isEmpty ? '网盘 ${drives.length + 1}' : name, server: server));
          }
        }
      }
      if (drives.isNotEmpty) return drives;
    }
    final single = _extractHttpUrlFromExt(rawExt);
    if (single.isNotEmpty) {
      drives.add((name: '根目录', server: single));
    }
    return drives;
  }

  static bool supportsExplicitRule(CmsSite site) {
    if ((site.type != 3 && site.type != 4) || site.ext.trim().isEmpty) {
      return false;
    }
    final lowerApi = site.api.trim().toLowerCase();
    if (_blockedRuleApiPattern.hasMatch(lowerApi)) return false;
    if (isXbpqSite(site) || isXyqSite(site) || isXpathSite(site)) return true;
    if (isAppApiSite(site)) {
      return _extractHttpUrlFromExt(site.ext).isNotEmpty;
    }
    if (isT4RuleSite(site)) {
      return _extractHttpUrlFromExt(site.ext).isNotEmpty;
    }
    if (isWebDavOrAlistSite(site)) {
      return _extractAlistDrivesFromExt(site.ext).isNotEmpty;
    }
    if (isHtmlVodFallbackSite(site)) {
      return _extractHttpUrlFromExt(site.ext).isNotEmpty;
    }
    if (lowerApi.startsWith('csp_') && _detectInlineRuleKind(site.ext) != null) {
      return true;
    }
    return false;
  }

  /// True for any non-blocked `type: 3/4` `csp_*` site carrying an explicit
  /// HTTP(S) URL in `ext` (plain URL, remote `.json` rule URL, JSON `siteUrl`/
  /// `url`/`host`/`api`, or Base64 URL) that isn't a script/JAR file or a
  /// built-in utility/blocked plugin.
  static bool isAdaptiveHttpCspSite(CmsSite site) {
    if ((site.type != 3 && site.type != 4) || site.ext.trim().isEmpty) {
      return false;
    }
    if (site.key == 'html' && site.name == 'HTML') return false;
    final lowerApi = site.api.trim().toLowerCase();
    if (!lowerApi.startsWith('csp_') || _blockedRuleApiPattern.hasMatch(lowerApi)) {
      return false;
    }
    if (site.isJavaScriptSource || site.isDrpySource || site.isPythonSource) {
      return false;
    }
    if (CspBridge.isLocalUtilitySite(site) ||
        CspBridge.isDoubanSite(site) ||
        CspBridge.isMyDriveSite(site) ||
        CspBridge.isBiliSite(site) ||
        CspBridge.isTuxiaobeiSite(site) ||
        CspBridge.isFirstAidSite(site) ||
        CspBridge.isHuyaSite(site) ||
        CspBridge.isDouyuSite(site)) {
      return false;
    }
    final url = _extractHttpUrlFromExt(site.ext);
    if (url.isEmpty) return false;
    final path = (Uri.tryParse(url)?.path ?? '').toLowerCase();
    if (path.endsWith('.jar') ||
        path.endsWith('.js') ||
        path.endsWith('.mjs') ||
        path.endsWith('.py')) {
      return false;
    }
    return true;
  }

  static bool supports(CmsSite site) =>
      supportsExplicitRule(site) || isAdaptiveHttpCspSite(site);

  static String _cacheKey(CmsSite site) => jsonEncode([
        site.subscriptionId,
        site.sourceKey,
        site.isEffectivelyPrivate,
        site.api.toLowerCase(),
        site.ext,
      ]);

  /// Strips `//` and `/* ... */` comments and trailing commas outside string
  /// literals, which are commonplace in community `XBPQ` and `XYQ` JSON rules.
  static Map<String, dynamic> parseLenientJsonObject(String raw) {
    final text = raw.replaceFirst('\uFEFF', '').trim();
    if (text.isEmpty) throw const FormatException('规则内容为空');
    try {
      final direct = jsonDecode(text);
      if (direct is Map) {
        return direct.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}

    final sb = StringBuffer();
    var inStr = false;
    var escaped = false;
    for (var i = 0; i < text.length; i++) {
      final ch = text[i];
      if (inStr) {
        sb.write(ch);
        if (escaped) {
          escaped = false;
        } else if (ch == r'\') {
          escaped = true;
        } else if (ch == '"') {
          inStr = false;
        }
        continue;
      }
      if (ch == '"') {
        inStr = true;
        sb.write(ch);
        continue;
      }
      if (ch == '/' && i + 1 < text.length) {
        final next = text[i + 1];
        if (next == '/') {
          i += 2;
          while (i < text.length && text[i] != '\n') {
            i++;
          }
          sb.write('\n');
          continue;
        }
        if (next == '*') {
          i += 2;
          while (i + 1 < text.length && !(text[i] == '*' && text[i + 1] == '/')) {
            i++;
          }
          i++;
          continue;
        }
      }
      sb.write(ch);
    }
    final cleaned = sb
        .toString()
        .replaceAllMapped(RegExp(r',\s*([}\]])'), (m) => m.group(1)!);
    final decoded = jsonDecode(cleaned);
    if (decoded is! Map) throw const FormatException('规则格式不是 JSON 对象');
    return decoded.map((k, v) => MapEntry(k.toString(), v));
  }

  static Future<Map<String, dynamic>> _loadRule(
    CmsSite site,
    CspHttpTextFetcher fetchText,
  ) async {
    final key = _cacheKey(site);
    final cached = _ruleCache[key];
    if (cached != null) return cached;

    var ext = site.ext.trim();
    if (ext.isEmpty) throw const FormatException('缺少规则扩展配置');

    Map<String, dynamic>? rule;
    if (ext.startsWith('{')) {
      final parsed = parseLenientJsonObject(ext);
      final remoteUrl =
          (parsed['url'] ?? parsed['rule'] ?? parsed['json'] ?? '').toString().trim();
      if ((remoteUrl.startsWith('http://') || remoteUrl.startsWith('https://')) &&
          parsed.length <= 3 &&
          !parsed.containsKey('分类url') &&
          !parsed.containsKey('分类链接') &&
          !parsed.containsKey('cateUrl')) {
        final remoteRaw = await fetchText(remoteUrl, headers: site.headers);
        rule = {
          ...parseLenientJsonObject(remoteRaw),
          ...parsed,
        };
      } else {
        rule = parsed;
      }
    } else if (ext.startsWith('http://') || ext.startsWith('https://')) {
      final remoteRaw = await fetchText(ext, headers: site.headers);
      rule = parseLenientJsonObject(remoteRaw);
    } else {
      try {
        var b64 = ext.replaceAll('-', '+').replaceAll('_', '/');
        while (b64.length % 4 != 0) {
          b64 += '=';
        }
        final decoded = utf8.decode(base64Decode(b64), allowMalformed: true).trim();
        if (decoded.startsWith('{')) {
          rule = parseLenientJsonObject(decoded);
        } else if (decoded.startsWith('http://') || decoded.startsWith('https://')) {
          final remoteRaw = await fetchText(decoded, headers: site.headers);
          rule = parseLenientJsonObject(remoteRaw);
        }
      } catch (_) {}
    }

    if (rule == null) throw const FormatException('无法解析规则扩展配置');
    if (_ruleCache.length >= 64) {
      _ruleCache.remove(_ruleCache.keys.first);
    }
    _ruleCache[key] = rule;
    return rule;
  }

  static void _checkChallenge(String html) {
    if (html.isEmpty) return;
    if (RegExp(
          r'(?:SafeLineChallenge|__cdn_pow|sl-challenge-jwt|Checking your browser|challenges\.cloudflare\.com|<title>\s*Just a moment\.\.\.\s*</title>|cf-turnstile|系统安全验证|正在验证您的浏览器|人机验证|verify you are human|请完成滑块验证)',
          caseSensitive: false,
        ).hasMatch(html) ||
        RegExp(r'<input[^>]+(?:name|id)=["\x27]?(?:verify|validate|captcha)',
                caseSensitive: false)
            .hasMatch(html)) {
      throw const FormatException('该站点启用了人机验证，请稍后重试或切换其他片源');
    }
  }

  static Map<String, String> _headersForRule(
    CmsSite site,
    Map<String, dynamic> rule, {
    String? refererOrigin,
  }) {
    final out = <String, String>{
      'User-Agent': _desktopUa,
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      ...site.headers,
    };
    final rawUa = (rule['请求头'] ??
            rule['请求头参数'] ??
            rule['ua'] ??
            rule['User-Agent'] ??
            '')
        .toString()
        .trim();
    if (rawUa == '手机' || rawUa.toLowerCase() == 'mobile' || rawUa == 'MOBILE_UA') {
      out['User-Agent'] = _mobileUa;
    } else if (rawUa == '电脑' || rawUa.toLowerCase() == 'pc' || rawUa == 'PC_UA') {
      out['User-Agent'] = _desktopUa;
    } else if (rawUa.contains('#')) {
      for (final part in rawUa.split('#')) {
        final sep = part.indexOf(r'$');
        if (sep > 0) {
          out[part.substring(0, sep).trim()] = part.substring(sep + 1).trim();
        }
      }
    } else if (rawUa.startsWith('Mozilla/') || rawUa.startsWith('okhttp/')) {
      out['User-Agent'] = rawUa;
    }
    if (refererOrigin != null &&
        refererOrigin.startsWith('http') &&
        !out.keys.any((k) => k.toLowerCase() == 'referer')) {
      out['Referer'] = refererOrigin.endsWith('/') ? refererOrigin : '$refererOrigin/';
    }
    return out;
  }

  /// Fetches an HTML page with full browser headers and retries once using the
  /// alternate (mobile/desktop) browser UA if the upstream WAF responds HTTP 403.
  static Future<String> _fetchHtmlWithUaFallback(
    String url,
    CspHttpTextFetcher fetchText, {
    required Map<String, String> headers,
  }) async {
    try {
      return await fetchText(url, headers: headers);
    } catch (error) {
      final msg = error.toString();
      if (!msg.contains('HTTP 403')) rethrow;
      final currentUa = headers['User-Agent'] ?? '';
      final altUa = currentUa == _mobileUa ? _desktopUa : _mobileUa;
      final uri = Uri.tryParse(url);
      final retryHeaders = <String, String>{
        ...headers,
        'User-Agent': altUa,
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
        if (uri != null &&
            uri.hasScheme &&
            uri.host.isNotEmpty &&
            !headers.keys.any((k) => k.toLowerCase() == 'referer'))
          'Referer': '${uri.scheme}://${uri.host}/',
      };
      return fetchText(url, headers: retryHeaders);
    }
  }

  static String _originOf(Map<String, dynamic> rule) {
    for (final k in const [
      '主页url',
      '首页推荐链接',
      'homeUrl',
      '分类url',
      '分类链接',
      'cateUrl',
      '搜索url',
      '搜索链接',
      'searchUrl',
      'url',
      'siteUrl',
      'site',
      'host',
      'domain',
    ]) {
      final raw = (rule[k] ?? '').toString().trim();
      final m = RegExp(r'^(https?://[^/?#\s\[]+)', caseSensitive: false).firstMatch(raw);
      if (m != null) return m.group(1)!;
    }
    return '';
  }

  static String _resolveHref(String baseOrigin, String raw, {String prefix = '', String suffix = ''}) {
    var v = raw.trim();
    if (v.isEmpty) return '';
    if (prefix.isNotEmpty && !v.startsWith('http://') && !v.startsWith('https://')) {
      v = '$prefix$v';
    }
    if (suffix.isNotEmpty && !v.endsWith(suffix)) {
      v = '$v$suffix';
    }
    if (v.startsWith('//')) return 'https:$v';
    if (v.startsWith('http://') || v.startsWith('https://')) return v;
    if (baseOrigin.isEmpty) return v;
    try {
      return Uri.parse(baseOrigin.endsWith('/') ? baseOrigin : '$baseOrigin/')
          .resolve(v)
          .toString();
    } catch (_) {
      return v;
    }
  }

  static String _safePic(String baseOrigin, String raw) {
    final resolved = _resolveHref(baseOrigin, raw);
    if (resolved.isEmpty || CmsParser.isBrokenPosterUrl(resolved)) return '';
    if (resolved.contains('sogoucdn.com') || resolved.contains('imagehub.cc')) {
      return '';
    }
    return resolved.startsWith('http://') || resolved.startsWith('https://')
        ? resolved
        : '';
  }

  static String _stripHtml(String input) {
    return input
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&#39;', "'")
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _expandUrlTemplate(
    String template, {
    String cateId = '',
    int page = 1,
    String wd = '',
    String area = '',
    String year = '',
    String clazz = '',
    String by = '',
  }) {
    var raw = template.trim();
    String? firstPageAlt;
    final fpMatch = RegExp(r'\[firstPage=([^\]]+)\]').firstMatch(raw);
    if (fpMatch != null) {
      firstPageAlt = fpMatch.group(1)!;
      raw = raw.replaceRange(fpMatch.start, fpMatch.end, '');
    }
    if (page == 1 && firstPageAlt != null && firstPageAlt.trim().isNotEmpty) {
      raw = firstPageAlt.trim();
    }
    // Handle `;;...` XBPQ suffix flags
    final semiIdx = raw.indexOf(';;');
    if (semiIdx >= 0) raw = raw.substring(0, semiIdx);

    // Handle `[||fallback]` or `{catePg}` page-1 brackets like `[-{catePg}]`
    raw = raw.replaceAllMapped(RegExp(r'\[([^\[\]]*\{catePg\}[^\[\]]*)\]'), (m) {
      if (page <= 1) return '';
      return m.group(1)!.replaceAll('{catePg}', '$page');
    });

    return raw
        .replaceAll('{cateId}', Uri.encodeComponent(cateId))
        .replaceAll('{catePg}', '$page')
        .replaceAll('{pg}', '$page')
        .replaceAll('{wd}', Uri.encodeQueryComponent(wd))
        .replaceAll('{area}', Uri.encodeComponent(area))
        .replaceAll('{year}', Uri.encodeComponent(year))
        .replaceAll('{class}', Uri.encodeComponent(clazz))
        .replaceAll('{by}', Uri.encodeComponent(by));
  }

  // ---------------------------------------------------------------------------
  // Entry points called from CspBridge
  // ---------------------------------------------------------------------------

  static Future<(List<CmsCategory>, CmsListing)> fetchHome(
    CmsSite site,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    if (isT4RuleSite(site)) {
      return _t4Home(site, fetchText);
    }
    if (isWebDavOrAlistSite(site)) {
      return _alistHome(site, fetchText);
    }
    if (isAppApiSite(site)) {
      return _appHome(site, fetchText, postForm: postForm);
    }
    if (isHtmlVodFallbackSite(site)) {
      return _htmlVodHome(site, fetchText);
    }
    final inlineKind = _detectInlineRuleKind(site.ext);
    if (inlineKind == 'app' && !isXbpqSite(site) && !isXyqSite(site) && !isXpathSite(site)) {
      return _appHome(site, fetchText, postForm: postForm);
    }
    if (isXbpqSite(site) ||
        isXyqSite(site) ||
        isXpathSite(site) ||
        inlineKind != null) {
      final rule = await _loadRule(site, fetchText);
      if (isXbpqSite(site) || inlineKind == 'xbpq') {
        return _xbpqHome(site, rule, fetchText);
      }
      if (isXyqSite(site) || inlineKind == 'xyq') {
        return _xyqHome(site, rule, fetchText);
      }
      if (isXpathSite(site) || inlineKind == 'xpath') {
        return _xpathHome(site, rule, fetchText);
      }
    }
    if (isAdaptiveHttpCspSite(site)) {
      return _dispatchAdaptiveHttpCspHome(site, fetchText, postForm: postForm);
    }
    throw const FormatException('不支持的规则类型');
  }

  static Future<CmsListing> fetchCategory(
    CmsSite site,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText, {
    CmsFilter? filter,
    CspHttpFormPoster? postForm,
  }) async {
    if (isT4RuleSite(site)) {
      return _t4Category(site, categoryId, page, fetchText, filter: filter);
    }
    if (isWebDavOrAlistSite(site)) {
      return _alistCategory(site, categoryId, page, fetchText);
    }
    if (isAppApiSite(site)) {
      return _appCategory(
        site,
        categoryId,
        page,
        fetchText,
        filter: filter,
        postForm: postForm,
      );
    }
    if (isHtmlVodFallbackSite(site)) {
      return _htmlVodCategory(site, categoryId, page, fetchText);
    }
    final inlineKind = _detectInlineRuleKind(site.ext);
    if (inlineKind == 'app' && !isXbpqSite(site) && !isXyqSite(site) && !isXpathSite(site)) {
      return _appCategory(
        site,
        categoryId,
        page,
        fetchText,
        filter: filter,
        postForm: postForm,
      );
    }
    if (isXbpqSite(site) ||
        isXyqSite(site) ||
        isXpathSite(site) ||
        inlineKind != null) {
      final rule = await _loadRule(site, fetchText);
      if (isXbpqSite(site) || inlineKind == 'xbpq') {
        return _xbpqCategory(site, rule, categoryId, page, fetchText, filter: filter);
      }
      if (isXyqSite(site) || inlineKind == 'xyq') {
        return _xyqCategory(site, rule, categoryId, page, fetchText, filter: filter);
      }
      if (isXpathSite(site) || inlineKind == 'xpath') {
        return _xpathCategory(site, rule, categoryId, page, fetchText);
      }
    }
    if (isAdaptiveHttpCspSite(site)) {
      return _dispatchAdaptiveHttpCspCategory(
        site,
        categoryId,
        page,
        fetchText,
        filter: filter,
        postForm: postForm,
      );
    }
    return const CmsListing();
  }

  static Future<CmsListing> fetchSearch(
    CmsSite site,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final kw = keyword.trim();
    if (kw.isEmpty) return const CmsListing();
    if (isT4RuleSite(site)) {
      return _t4Search(site, kw, page, fetchText);
    }
    if (isWebDavOrAlistSite(site)) {
      return _alistSearch(site, kw, page, fetchText);
    }
    if (isAppApiSite(site)) {
      return _appSearch(site, kw, page, fetchText, postForm: postForm);
    }
    if (isHtmlVodFallbackSite(site)) {
      return _htmlVodSearch(site, kw, page, fetchText);
    }
    final inlineKind = _detectInlineRuleKind(site.ext);
    if (inlineKind == 'app' && !isXbpqSite(site) && !isXyqSite(site) && !isXpathSite(site)) {
      return _appSearch(site, kw, page, fetchText, postForm: postForm);
    }
    if (isXbpqSite(site) ||
        isXyqSite(site) ||
        isXpathSite(site) ||
        inlineKind != null) {
      final rule = await _loadRule(site, fetchText);
      if (isXbpqSite(site) || inlineKind == 'xbpq') {
        return _xbpqSearch(site, rule, kw, page, fetchText);
      }
      if (isXyqSite(site) || inlineKind == 'xyq') {
        return _xyqSearch(site, rule, kw, page, fetchText);
      }
      if (isXpathSite(site) || inlineKind == 'xpath') {
        return _xpathSearch(site, rule, kw, page, fetchText);
      }
    }
    if (isAdaptiveHttpCspSite(site)) {
      return _dispatchAdaptiveHttpCspSearch(
        site,
        kw,
        page,
        fetchText,
        postForm: postForm,
      );
    }
    return const CmsListing();
  }

  static Future<CmsVideo> fetchDetail(
    CmsSite site,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    if (isT4RuleSite(site)) {
      return _t4Detail(site, fallback, fetchText);
    }
    if (isWebDavOrAlistSite(site)) {
      return _alistDetail(site, fallback, fetchText);
    }
    if (isAppApiSite(site)) {
      return _appDetail(site, fallback, fetchText, postForm: postForm);
    }
    if (isHtmlVodFallbackSite(site)) {
      return _htmlVodDetail(site, fallback, fetchText);
    }
    final inlineKind = _detectInlineRuleKind(site.ext);
    if (inlineKind == 'app' && !isXbpqSite(site) && !isXyqSite(site) && !isXpathSite(site)) {
      return _appDetail(site, fallback, fetchText, postForm: postForm);
    }
    if (isXbpqSite(site) ||
        isXyqSite(site) ||
        isXpathSite(site) ||
        inlineKind != null) {
      final rule = await _loadRule(site, fetchText);
      if (isXbpqSite(site) || inlineKind == 'xbpq') {
        return _xbpqDetail(site, rule, fallback, fetchText);
      }
      if (isXyqSite(site) || inlineKind == 'xyq') {
        return _xyqDetail(site, rule, fallback, fetchText);
      }
      if (isXpathSite(site) || inlineKind == 'xpath') {
        return _xpathDetail(site, rule, fallback, fetchText);
      }
    }
    if (isAdaptiveHttpCspSite(site)) {
      return _dispatchAdaptiveHttpCspDetail(
        site,
        fallback,
        fetchText,
        postForm: postForm,
      );
    }
    return fallback;
  }

  static Future<CmsEpisode> resolveEpisodeForPlayback(
    CmsSite site,
    CmsEpisode episode,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final rawUrl = episode.url.trim();
    if (rawUrl.startsWith('mmt4rule://play?')) {
      return _t4ResolvePlay(site, episode, fetchText);
    }
    if (rawUrl.startsWith('mmappget://play?')) {
      return _appResolvePlayback(site, episode, fetchText, postForm: postForm);
    }
    if (RegExp(r'^https?://[^?#]+\.(?:m3u8?|mp4|flv|mkv|webm|ts)(?:[?#]|$)',
            caseSensitive: false)
        .hasMatch(rawUrl)) {
      return episode;
    }
    final adaptiveMode = _adaptiveModeCache[_cacheKey(site)];
    if (isAppApiSite(site) || adaptiveMode == 'app') {
      final resolved = await _appResolvePlayback(
        site,
        episode,
        fetchText,
        postForm: postForm,
      );
      if (resolved.url != episode.url) return resolved;
    }
    if (!rawUrl.startsWith('http://') && !rawUrl.startsWith('https://')) {
      return episode;
    }
    try {
      final useDirectHtmlHeaders = isHtmlVodFallbackSite(site) ||
          (isAdaptiveHttpCspSite(site) &&
              adaptiveMode != 'xbpq' &&
              adaptiveMode != 'xyq' &&
              adaptiveMode != 'xpath');
      final Map<String, dynamic>? rule =
          useDirectHtmlHeaders ? null : await _loadRule(site, fetchText);
      final origin = rule == null
          ? _extractHttpUrlFromExt(site.ext)
          : _originOf(rule);
      final headers = rule == null
          ? {'User-Agent': _desktopUa, ...site.headers}
          : _headersForRule(site, rule, refererOrigin: origin);
      final html = await fetchText(rawUrl, headers: headers);
      _checkChallenge(html);
      final mediaUrl = _extractPlayerMediaUrl(html, origin);
      if (mediaUrl.isNotEmpty) {
        return CmsEpisode(
          name: episode.name,
          url: mediaUrl,
          headers: {
            ...headers,
            ...episode.headers,
          },
        );
      }
      final shareDetail = WoggNetdiskAdapter.parseDetail(
        html,
        Uri.tryParse(rawUrl) ?? Uri.parse(origin),
        CmsVideo(id: rawUrl, title: episode.name),
      );
      if (shareDetail.lines.isNotEmpty &&
          shareDetail.lines.first.episodes.isNotEmpty) {
        return shareDetail.lines.first.episodes.first;
      }
    } catch (_) {}
    return episode;
  }

  static String _extractPlayerMediaUrl(String html, String origin) {
    final m = RegExp(
      r'var\s+player_(?:aaaa|data)\s*=\s*(\{[\s\S]*?\})\s*(?:;|<|\r|\n|$)',
      caseSensitive: false,
    ).firstMatch(html);
    if (m != null) {
      try {
        final obj = jsonDecode(m.group(1)!);
        if (obj is Map && obj['url'] != null) {
          var u = obj['url'].toString().trim();
          final enc = int.tryParse('${obj['encrypt'] ?? 0}') ?? 0;
          if (enc == 1) {
            u = Uri.decodeFull(u);
          } else if (enc == 2) {
            u = Uri.decodeFull(
              utf8.decode(base64Decode(u), allowMalformed: true),
            );
          }
          if (u.startsWith('http://') || u.startsWith('https://') || u.startsWith('//')) {
            return _resolveHref(origin, u);
          }
        }
      } catch (_) {}
    }
    final direct = RegExp(
      r'''["'](https?:\\/\\/|https?://)([^"'\s<>]+\.(?:m3u8|mp4)[^"'\s<>]*)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (direct != null) {
      return '${direct.group(1)}${direct.group(2)}'.replaceAll(r'\/', '/');
    }
    return '';
  }

  // ===========================================================================
  // 1. XBPQ Engine (`before&&after` substring rules)
  // ===========================================================================

  static String _xbpqBetween(String source, String rule, {bool stripTags = false}) {
    if (source.isEmpty || rule.isEmpty) return '';
    // Support `||` fallback rules in XBPQ
    for (final alt in rule.split('||')) {
      final r = alt.trim();
      if (r.isEmpty) continue;
      final val = _xbpqSingleBetween(source, r);
      if (val.isNotEmpty) {
        return stripTags ? _stripHtml(val) : val.trim();
      }
    }
    return '';
  }

  static String _xbpqSingleBetween(String source, String rule) {
    // Strip `[替换:old>>new]` or `[不包含:...]` modifiers at end
    var core = rule;
    final replacements = <(String, String)>[];
    core = core.replaceAllMapped(RegExp(r'\[替换:([^\]]+)\]'), (m) {
      for (final seg in m.group(1)!.split('#')) {
        final idx = seg.indexOf('>>');
        if (idx >= 0) {
          replacements.add((seg.substring(0, idx), seg.substring(idx + 2)));
        }
      }
      return '';
    });
    core = core.replaceAll(RegExp(r'\[[^\]]*\]'), '');
    final parts = core.split('&&');
    String extracted = '';
    if (parts.length == 1) {
      extracted = source;
    } else if (parts.length == 2) {
      final left = parts[0];
      final right = parts[1];
      if (left.isEmpty) {
        final end = right.isEmpty ? source.length : source.indexOf(right);
        extracted = end < 0 ? '' : source.substring(0, end);
      } else {
        var searchFrom = 0;
        while (searchFrom < source.length) {
          final start = source.indexOf(left, searchFrom);
          if (start < 0) break;
          final afterLeft = start + left.length;
          final end = right.isEmpty
              ? source.length
              : source.indexOf(right, afterLeft);
          if (end < 0) break;
          final candidate = source.substring(afterLeft, end);
          if (candidate.trim().isNotEmpty) {
            extracted = candidate;
            break;
          }
          searchFrom = afterLeft;
        }
      }
    } else {
      var cur = source;
      for (var i = 0; i < parts.length - 1; i++) {
        final left = parts[i];
        final right = parts[i + 1];
        final start = left.isEmpty ? 0 : cur.indexOf(left);
        if (start < 0) {
          extracted = '';
          break;
        }
        final afterLeft = start + left.length;
        if (i == parts.length - 2) {
          final end = right.isEmpty ? cur.length : cur.indexOf(right, afterLeft);
          if (end < 0) {
            extracted = '';
            break;
          }
          extracted = cur.substring(afterLeft, end);
        } else {
          cur = cur.substring(afterLeft);
        }
      }
    }
    for (final rep in replacements) {
      extracted = extracted.replaceAll(rep.$1, rep.$2);
    }
    return extracted;
  }

  static List<String> _xbpqSplitArray(String source, String arrayRule) {
    if (source.isEmpty) return const [];
    if (arrayRule.isEmpty) {
      return _xbpqSplitByPair(source, '<li', '</li>');
    }
    for (final alt in arrayRule.split('||')) {
      final clean = alt.replaceAll(RegExp(r'\[[^\]]*\]'), '').trim();
      if (clean.isEmpty) continue;
      final parts = clean.split('&&');
      final left = parts[0];
      final right = parts.length > 1 ? parts[1] : '';
      final items = _xbpqSplitByPair(source, left, right);
      if (items.isNotEmpty) return items;
    }
    return const [];
  }

  static List<String> _xbpqSplitByPair(String source, String left, String right) {
    if (left.isEmpty) return [source];
    final out = <String>[];
    var pos = 0;
    while (pos < source.length) {
      final s = source.indexOf(left, pos);
      if (s < 0) break;
      final contentStart = s + left.length;
      if (right.isEmpty) {
        final nextS = source.indexOf(left, contentStart);
        out.add(source.substring(s, nextS < 0 ? source.length : nextS));
        pos = nextS < 0 ? source.length : nextS;
      } else {
        final e = source.indexOf(right, contentStart);
        if (e < 0) break;
        out.add(source.substring(s, e + right.length));
        pos = e + right.length;
      }
      if (out.length >= 200) break;
    }
    return out;
  }

  static List<CmsCategory> _xbpqParseCategories(Map<String, dynamic> rule, String homeHtml) {
    final cats = <CmsCategory>[];
    final manual = (rule['分类'] ?? '').toString().trim();
    if (manual.isNotEmpty) {
      if (manual.contains(r'$')) {
        for (final seg in manual.split('#')) {
          final p = seg.trim().split(r'$');
          if (p.length >= 2 && p[0].trim().isNotEmpty && p[1].trim().isNotEmpty) {
            cats.add(CmsCategory(id: p[1].trim(), name: p[0].trim()));
          }
        }
      } else if (manual.contains('&') && (rule['分类值'] ?? '').toString().trim().isNotEmpty) {
        final names = manual.split('&');
        final vals = rule['分类值'].toString().trim().split('&');
        for (var i = 0; i < names.length && i < vals.length; i++) {
          if (names[i].trim().isNotEmpty && vals[i].trim().isNotEmpty) {
            cats.add(CmsCategory(id: vals[i].trim(), name: names[i].trim()));
          }
        }
      }
    }
    if (cats.isEmpty && homeHtml.isNotEmpty) {
      final arrRule = (rule['分类数组'] ?? '').toString().trim();
      if (arrRule.isNotEmpty) {
        final blocks = _xbpqSplitArray(homeHtml, arrRule);
        final titleR = (rule['分类标题'] ?? '>&&</a').toString();
        final idR = (rule['分类ID'] ?? 'href="&&"').toString();
        for (final b in blocks) {
          final name = _xbpqBetween(b, titleR, stripTags: true);
          final id = _xbpqBetween(b, idR);
          if (name.isNotEmpty && id.isNotEmpty) {
            cats.add(CmsCategory(id: id, name: name));
          }
        }
      }
    }
    if (cats.isEmpty) {
      return const [
        CmsCategory(id: '1', name: '电影'),
        CmsCategory(id: '2', name: '电视剧'),
        CmsCategory(id: '3', name: '综艺'),
        CmsCategory(id: '4', name: '动漫'),
      ];
    }
    return cats;
  }

  static List<CmsVideo> _xbpqParseVideos(
    String html,
    Map<String, dynamic> rule,
    String origin, {
    bool isSearch = false,
  }) {
    var scope = html;
    final secondR = (isSearch ? (rule['搜索二次截取'] ?? '') : (rule['二次截取'] ?? ''))
        .toString()
        .trim();
    if (secondR.isNotEmpty) {
      final sub = _xbpqBetween(scope, secondR);
      if (sub.isNotEmpty) scope = sub;
    }
    final arrR = (isSearch
            ? (rule['搜索数组'] ?? rule['数组'] ?? '<a&&</a>')
            : (rule['数组'] ?? 'class="module-item"&&</div>||<li&&</li>'))
        .toString();
    final titleR = (isSearch
            ? (rule['搜索标题'] ?? rule['标题'] ?? 'title="&&"||alt="&&"')
            : (rule['标题'] ?? 'title="&&"||alt="&&"'))
        .toString();
    final picR = (isSearch
            ? (rule['搜索图片'] ?? rule['图片'] ?? 'data-original="&&"||data-src="&&"||src="&&"')
            : (rule['图片'] ?? 'data-original="&&"||data-src="&&"||src="&&"'))
        .toString();
    final remR = (isSearch
            ? (rule['搜索副标题'] ?? rule['副标题'] ?? '')
            : (rule['副标题'] ?? 'module-item-note">&&<||pic-text">&&<'))
        .toString();
    final linkR = (isSearch
            ? (rule['搜索链接'] ?? rule['链接'] ?? 'href="&&"')
            : (rule['链接'] ?? 'href="&&"'))
        .toString();
    final linkPre = (isSearch
            ? (rule['搜索链接前缀'] ?? rule['链接前缀'] ?? '')
            : (rule['链接前缀'] ?? ''))
        .toString();
    final linkSuf = (isSearch
            ? (rule['搜索链接后缀'] ?? rule['链接后缀'] ?? '')
            : (rule['链接后缀'] ?? ''))
        .toString();

    final blocks = _xbpqSplitArray(scope, arrR);
    final out = <CmsVideo>[];
    final seen = <String>{};
    for (final b in blocks) {
      final title = _xbpqBetween(b, titleR, stripTags: true);
      final rawLink = _xbpqBetween(b, linkR);
      if (title.isEmpty || rawLink.isEmpty) continue;
      final id = _resolveHref(origin, rawLink, prefix: linkPre, suffix: linkSuf);
      if (!seen.add(id)) continue;
      final pic = _safePic(origin, _xbpqBetween(b, picR));
      final rem = remR.isEmpty ? '' : _xbpqBetween(b, remR, stripTags: true);
      out.add(CmsVideo(id: id, title: title, poster: pic, remarks: rem));
    }
    return out;
  }

  static Future<(List<CmsCategory>, CmsListing)> _xbpqHome(
    CmsSite site,
    Map<String, dynamic> rule,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final homeUrl = _resolveHref(origin, (rule['主页url'] ?? origin).toString());
    String homeHtml = '';
    if (homeUrl.startsWith('http')) {
      try {
        homeHtml = await _fetchHtmlWithUaFallback(
          homeUrl,
          fetchText,
          headers: headers,
        );
        _checkChallenge(homeHtml);
      } catch (e) {
        if (e is FormatException) rethrow;
      }
    }
    final cats = _xbpqParseCategories(rule, homeHtml);
    var videos = homeHtml.isEmpty ? const <CmsVideo>[] : _xbpqParseVideos(homeHtml, rule, origin);
    if (videos.isEmpty && cats.isNotEmpty) {
      final firstCat = await _xbpqCategory(site, rule, cats.first.id, 1, fetchText);
      videos = firstCat.videos;
    }
    return (cats, CmsListing(page: 1, pageCount: videos.isEmpty ? 1 : 2, videos: videos));
  }

  static Future<CmsListing> _xbpqCategory(
    CmsSite site,
    Map<String, dynamic> rule,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText, {
    CmsFilter? filter,
  }) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final tpl = (rule['分类url'] ?? '').toString().trim();
    if (tpl.isEmpty) return const CmsListing();
    final url = _resolveHref(
      origin,
      _expandUrlTemplate(
        tpl,
        cateId: categoryId,
        page: page < 1 ? 1 : page,
        area: filter != null && filter.area != '全部' ? filter.area : '',
        year: filter != null && filter.year != '全部' ? filter.year : '',
        clazz: filter != null && filter.genreLabel != '全部' ? filter.genreLabel : '',
      ),
    );
    if (!url.startsWith('http')) return const CmsListing();
    final html = await _fetchHtmlWithUaFallback(
      url,
      fetchText,
      headers: headers,
    );
    _checkChallenge(html);
    final videos = _xbpqParseVideos(html, rule, origin);
    return CmsListing(
      page: page < 1 ? 1 : page,
      pageCount: videos.isNotEmpty ? page + 1 : page,
      videos: videos,
      sourceFiltered: filter?.hasSubFilter ?? false,
    );
  }

  static Future<CmsListing> _xbpqSearch(
    CmsSite site,
    Map<String, dynamic> rule,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    var tpl = (rule['搜索url'] ?? '').toString().trim();
    if (tpl.isEmpty && origin.isNotEmpty) {
      tpl = '$origin/index.php/vod/search.html?wd={wd}';
    }
    if (tpl.isEmpty) return const CmsListing();
    final url = _resolveHref(
      origin,
      _expandUrlTemplate(tpl, wd: keyword, page: page < 1 ? 1 : page),
    );
    if (!url.startsWith('http')) return const CmsListing();
    final raw = await fetchText(url, headers: headers);
    _checkChallenge(raw);
    if ('${rule['搜索模式'] ?? ''}' == '0' || raw.trimLeft().startsWith('{')) {
      try {
        final doc = jsonDecode(raw);
        final list = (doc is Map ? (doc['list'] ?? doc['data']) : null);
        if (list is List) {
          final pre = (rule['搜索链接前缀'] ?? rule['链接前缀'] ?? '$origin/index.php/vod/detail/id/').toString();
          final suf = (rule['搜索链接后缀'] ?? rule['链接后缀'] ?? '.html').toString();
          final videos = <CmsVideo>[];
          for (final it in list.whereType<Map>()) {
            final id = (it['id'] ?? it['vod_id'] ?? '').toString().trim();
            final name = (it['name'] ?? it['vod_name'] ?? '').toString().trim();
            if (id.isEmpty || name.isEmpty) continue;
            videos.add(CmsVideo(
              id: _resolveHref(origin, id, prefix: pre, suffix: suf),
              title: name,
              poster: _safePic(origin, (it['pic'] ?? it['vod_pic'] ?? '').toString()),
            ));
          }
          if (videos.isNotEmpty) return CmsListing(page: 1, pageCount: 1, videos: videos);
        }
      } catch (_) {}
    }
    final videos = _xbpqParseVideos(raw, rule, origin, isSearch: true);
    return CmsListing(page: page, pageCount: 1, videos: videos);
  }

  static Future<CmsVideo> _xbpqDetail(
    CmsSite site,
    Map<String, dynamic> rule,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final detailUrl = _resolveHref(origin, fallback.id);
    if (!detailUrl.startsWith('http')) return fallback;
    final html = await fetchText(detailUrl, headers: headers);
    _checkChallenge(html);

    final tabR = (rule['线路数组'] ?? 'class="module-tab-item&&</div>||data-dropdown-value=&&</div>').toString();
    final tabTitleR = (rule['线路标题'] ?? '<span>&&</span>||>&&<').toString();
    final playArrR = (rule['播放数组'] ?? 'class="module-play-list"&&</div>||class="stui-content__playlist&&</ul>').toString();
    final epItemR = (rule['播放列表'] ?? '<a&&/a>').toString();
    final epTitleR = (rule['播放标题'] ?? '>&&<').toString();
    final epLinkR = (rule['播放链接'] ?? 'href="&&"').toString();
    final epPre = (rule['播放链接前缀'] ?? '').toString();
    final epSuf = (rule['播放链接后缀'] ?? '').toString();

    final tabBlocks = _xbpqSplitArray(html, tabR);
    final tabNames = [
      for (final tb in tabBlocks) _xbpqBetween(tb, tabTitleR, stripTags: true),
    ].where((s) => s.isNotEmpty).toList();

    final playBlocks = _xbpqSplitArray(html, playArrR);
    final lines = <CmsLine>[];
    for (var i = 0; i < playBlocks.length; i++) {
      final epBlocks = _xbpqSplitArray(playBlocks[i], epItemR);
      final episodes = <CmsEpisode>[];
      for (var j = 0; j < epBlocks.length; j++) {
        final rawHref = _xbpqBetween(epBlocks[j], epLinkR);
        if (rawHref.isEmpty ||
            rawHref.startsWith('javascript:') ||
            rawHref.startsWith('magnet:')) {
          continue;
        }
        final epName = _xbpqBetween(epBlocks[j], epTitleR, stripTags: true);
        final epUrl = _resolveHref(origin, rawHref, prefix: epPre, suffix: epSuf);
        episodes.add(CmsEpisode(
          name: epName.isEmpty ? '第${j + 1}集' : epName,
          url: epUrl,
          headers: headers,
        ));
      }
      if (episodes.isNotEmpty) {
        lines.add(CmsLine(
          name: i < tabNames.length ? tabNames[i] : '线路 ${i + 1}',
          episodes: episodes,
        ));
      }
    }

    final descR = (rule['简介'] ?? 'class="video-info-content">&&</div>||name="description" content="&&"').toString();
    final yearR = (rule['影片年代'] ?? '').toString();
    final areaR = (rule['影片地区'] ?? '').toString();
    final actorR = (rule['主演'] ?? '').toString();
    final desc = _xbpqBetween(html, descR, stripTags: true);
    final year = yearR.isEmpty ? '' : _xbpqBetween(html, yearR, stripTags: true);
    final area = areaR.isEmpty ? '' : _xbpqBetween(html, areaR, stripTags: true);
    final actor = actorR.isEmpty ? '' : _xbpqBetween(html, actorR, stripTags: true);

    return CmsVideo(
      id: fallback.id,
      title: fallback.title,
      poster: fallback.poster,
      remarks: fallback.remarks,
      year: year.isEmpty ? fallback.year : year,
      area: area.isEmpty ? fallback.area : area,
      actor: actor.isEmpty ? fallback.actor : actor,
      description: desc.isEmpty ? fallback.description : desc,
      tag: fallback.tag,
      lines: lines.isEmpty ? fallback.lines : lines,
    );
  }

  // ===========================================================================
  // 2. XYQ Engine (JSoup CSS + `&&` attribute extraction)
  // ===========================================================================

  static bool _elementMatchesSimpleSelector(dom.Element el, String sel) {
    final s = sel.trim();
    if (s.isEmpty) return false;
    if (RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*$').hasMatch(s)) {
      return el.localName?.toLowerCase() == s.toLowerCase();
    }
    if (s.startsWith('#') && !s.contains(' ') && !s.contains('.')) {
      return el.id == s.substring(1);
    }
    if (!s.contains(' ') && !s.contains('>') && !s.contains('[')) {
      final parts = s.split('.');
      final tag = parts.first.trim();
      if (tag.isNotEmpty && el.localName?.toLowerCase() != tag.toLowerCase()) {
        return false;
      }
      for (var i = 1; i < parts.length; i++) {
        final cls = parts[i].trim();
        if (cls.isNotEmpty && !el.classes.contains(cls)) return false;
      }
      return parts.length > 1 || tag.isNotEmpty;
    }
    return false;
  }

  static String _jsoupSelectValue(dom.Element root, String expr) {
    if (expr.trim().isEmpty) return '';
    for (final alt in expr.split('||')) {
      final clean = alt.trim().replaceFirst(RegExp(r'^body&&'), '');
      if (clean.isEmpty) continue;
      final parts = clean.split('&&');
      dom.Element? target = root;
      for (var i = 0; i < parts.length - 1; i++) {
        final sel = _normalizeCssSelector(parts[i]);
        if (sel.isEmpty) continue;
        dom.Element? matched;
        try {
          matched = target?.querySelector(sel);
        } catch (_) {
          matched = null;
        }
        if (matched == null &&
            target != null &&
            _elementMatchesSimpleSelector(target, sel)) {
          matched = target;
        }
        target = matched;
        if (target == null) break;
      }
      if (target == null) continue;
      final attr = parts.last.trim();
      String val = '';
      if (attr.isEmpty || attr.toLowerCase() == 'text') {
        val = target.text.trim();
      } else if (attr.toLowerCase() == 'html') {
        val = target.innerHtml.trim();
      } else {
        val = (target.attributes[attr] ?? '').trim();
      }
      if (val.isNotEmpty) return val;
    }
    return '';
  }

  static String _normalizeCssSelector(String sel) {
    return sel
        .trim()
        .replaceAllMapped(RegExp(r':eq\((\d+)\)'), (m) => ':nth-child(${int.parse(m.group(1)!) + 1})');
  }

  static List<dom.Element> _jsoupSelectAll(dom.Element root, String expr) {
    for (final alt in expr.split('||')) {
      final clean = _normalizeCssSelector(alt.replaceFirst(RegExp(r'^body&&'), ''));
      if (clean.isEmpty) continue;
      final parts = clean.split('&&');
      List<dom.Element> current = [root];
      for (final p in parts) {
        final sel = _normalizeCssSelector(p);
        if (sel.isEmpty) continue;
        final next = <dom.Element>[];
        for (final el in current) {
          try {
            next.addAll(el.querySelectorAll(sel));
          } catch (_) {}
        }
        current = next;
        if (current.isEmpty) break;
      }
      if (current.isNotEmpty) return current;
    }
    return const [];
  }

  static List<CmsVideo> _xyqParseVideos(
    String html,
    Map<String, dynamic> rule,
    String origin, {
    bool isSearch = false,
    bool isHome = false,
  }) {
    String pick(List<String> keys, String fallback) {
      for (final k in keys) {
        final v = (rule[k] ?? '').toString().trim();
        if (v.isNotEmpty) return v;
      }
      return fallback;
    }

    final listSel = isSearch
        ? pick(['搜索列表数组规则', '分类列表数组规则', '列表数组规则'], '')
        : isHome
            ? pick(['首页片单列表数组规则', '首页列表数组规则', '分类列表数组规则', '列表数组规则'], '')
            : pick(['分类列表数组规则', '列表数组规则'], '');
    if (listSel.isEmpty) return const [];
    final doc = html_parser.parse(html);
    final body = doc.body;
    if (body == null) return const [];

    final nodes = _jsoupSelectAll(body, listSel);
    final titleR = isSearch
        ? pick(['搜索片单标题', '分类片单标题', '标题规则'], 'a&&title||a&&Text')
        : isHome
            ? pick(['首页片单标题', '分类片单标题', '标题规则'], 'a&&title||a&&Text')
            : pick(['分类片单标题', '标题规则'], 'a&&title||a&&Text');
    final picR = isSearch
        ? pick(['搜索片单图片', '分类片单图片', '图片规则'],
            'img&&data-original||img&&data-src||img&&src')
        : isHome
            ? pick(['首页片单图片', '分类片单图片', '图片规则'],
                'img&&data-original||img&&data-src||img&&src')
            : pick(['分类片单图片', '图片规则'],
                'img&&data-original||img&&data-src||img&&src');
    final remR = isSearch
        ? pick(['搜索片单副标题', '分类片单副标题', '集数规则'], '')
        : isHome
            ? pick(['首页片单副标题', '分类片单副标题', '集数规则'], '')
            : pick(['分类片单副标题', '集数规则'], '');
    final linkR = isSearch
        ? pick(['搜索片单链接', '分类片单链接', '链接规则'], 'a&&href')
        : isHome
            ? pick(['首页片单链接', '分类片单链接', '链接规则'], 'a&&href')
            : pick(['分类片单链接', '链接规则'], 'a&&href');
    final pre = isSearch
        ? pick(['搜索片单链接加前缀', '分类片单链接加前缀', '链接前缀'], '')
        : isHome
            ? pick(['首页片单链接加前缀', '分类片单链接加前缀', '链接前缀'], '')
            : pick(['分类片单链接加前缀', '链接前缀'], '');
    final suf = isSearch
        ? pick(['搜索片单链接加后缀', '分类片单链接加后缀', '链接后缀'], '')
        : isHome
            ? pick(['首页片单链接加后缀', '分类片单链接加后缀', '链接后缀'], '')
            : pick(['分类片单链接加后缀', '链接后缀'], '');

    final out = <CmsVideo>[];
    final seen = <String>{};
    for (final el in nodes) {
      final title = _stripHtml(_jsoupSelectValue(el, titleR));
      final rawHref = _jsoupSelectValue(el, linkR);
      if (title.isEmpty || rawHref.isEmpty) continue;
      final id = _resolveHref(origin, rawHref, prefix: pre, suffix: suf);
      if (!seen.add(id)) continue;
      final pic = _safePic(origin, _jsoupSelectValue(el, picR));
      final rem = remR.isEmpty ? '' : _stripHtml(_jsoupSelectValue(el, remR));
      out.add(CmsVideo(id: id, title: title, poster: pic, remarks: rem));
    }
    return out;
  }

  static Future<(List<CmsCategory>, CmsListing)> _xyqHome(
    CmsSite site,
    Map<String, dynamic> rule,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final cats = <CmsCategory>[];
    final rawNames = (rule['分类名称'] ?? '').toString().trim();
    final rawVals = (rule['分类值'] ?? rule['分类名称替换词'] ?? '').toString().trim();
    final names = rawNames.isEmpty ? const <String>[] : rawNames.split('&');
    final vals = rawVals.isEmpty ? const <String>[] : rawVals.split('&');
    for (var i = 0; i < names.length; i++) {
      final n = names[i].trim();
      final v = i < vals.length && vals[i].trim().isNotEmpty ? vals[i].trim() : n;
      if (n.isNotEmpty && v.isNotEmpty) {
        cats.add(CmsCategory(id: v, name: n));
      }
    }
    if (cats.isEmpty) {
      cats.addAll(const [
        CmsCategory(id: '1', name: '电影'),
        CmsCategory(id: '2', name: '电视剧'),
        CmsCategory(id: '3', name: '综艺'),
        CmsCategory(id: '4', name: '动漫'),
      ]);
    }

    var videos = const <CmsVideo>[];
    final homeUrl = _resolveHref(origin, (rule['首页推荐链接'] ?? origin).toString());
    if (homeUrl.startsWith('http')) {
      try {
        final html = await fetchText(homeUrl, headers: headers);
        _checkChallenge(html);
        videos = _xyqParseVideos(html, rule, origin, isHome: true);
      } catch (e) {
        if (e is FormatException) rethrow;
      }
    }
    if (videos.isEmpty && cats.isNotEmpty) {
      videos = (await _xyqCategory(site, rule, cats.first.id, 1, fetchText)).videos;
    }
    return (cats, CmsListing(page: 1, pageCount: videos.isEmpty ? 1 : 2, videos: videos));
  }

  static Future<CmsListing> _xyqCategory(
    CmsSite site,
    Map<String, dynamic> rule,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText, {
    CmsFilter? filter,
  }) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final tpl = (rule['分类链接'] ?? '').toString().trim();
    if (tpl.isEmpty) return const CmsListing();
    final url = _resolveHref(
      origin,
      _expandUrlTemplate(
        tpl,
        cateId: categoryId,
        page: page < 1 ? 1 : page,
        area: filter != null && filter.area != '全部' ? filter.area : '',
        year: filter != null && filter.year != '全部' ? filter.year : '',
        clazz: filter != null && filter.genreLabel != '全部' ? filter.genreLabel : '',
      ),
    );
    if (!url.startsWith('http')) return const CmsListing();
    final html = await fetchText(url, headers: headers);
    _checkChallenge(html);
    final videos = _xyqParseVideos(html, rule, origin);
    return CmsListing(
      page: page < 1 ? 1 : page,
      pageCount: videos.isNotEmpty ? page + 1 : page,
      videos: videos,
    );
  }

  static Future<CmsListing> _xyqSearch(
    CmsSite site,
    Map<String, dynamic> rule,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final tpl = (rule['搜索链接'] ?? '').toString().trim();
    if (tpl.isEmpty) return const CmsListing();
    final url = _resolveHref(
      origin,
      _expandUrlTemplate(tpl.split(';').first, wd: keyword, page: page < 1 ? 1 : page),
    );
    if (!url.startsWith('http')) return const CmsListing();
    final html = await fetchText(url, headers: headers);
    _checkChallenge(html);
    if (html.trimLeft().startsWith('{')) {
      try {
        final decoded = jsonDecode(html);
        final list = decoded is Map ? (decoded['list'] ?? decoded['data']) : null;
        if (list is List) {
          final pre = (rule['搜索片单链接加前缀'] ?? rule['链接前缀'] ?? '').toString();
          final suf = (rule['搜索片单链接加后缀'] ?? rule['链接后缀'] ?? '').toString();
          final videos = <CmsVideo>[];
          for (final item in list.whereType<Map>()) {
            final title = (item['name'] ?? item['vod_name'] ?? '').toString().trim();
            final rawId = (item['id'] ?? item['vod_id'] ?? '').toString().trim();
            if (title.isEmpty || rawId.isEmpty) continue;
            videos.add(CmsVideo(
              id: _resolveHref(origin, rawId, prefix: pre, suffix: suf),
              title: title,
              poster: _safePic(origin, (item['pic'] ?? item['vod_pic'] ?? '').toString()),
              remarks: (item['remarks'] ?? item['vod_remarks'] ?? '').toString().trim(),
            ));
          }
          if (videos.isNotEmpty) {
            return CmsListing(page: page, pageCount: 1, videos: videos);
          }
        }
      } catch (_) {}
    }
    final videos = _xyqParseVideos(html, rule, origin, isSearch: true);
    return CmsListing(page: page, pageCount: 1, videos: videos);
  }

  static Future<CmsVideo> _xyqDetail(
    CmsSite site,
    Map<String, dynamic> rule,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final url = _resolveHref(origin, fallback.id);
    if (!url.startsWith('http')) return fallback;
    final html = await fetchText(url, headers: headers);
    _checkChallenge(html);
    final doc = html_parser.parse(html);
    final body = doc.body;
    if (body == null) return fallback;

    final tabSel = (rule['线路列表数组规则'] ?? '.module-tab-item').toString();
    final tabTitleR = (rule['线路标题'] ?? 'Text').toString();
    final playSel = (rule['播放列表数组规则'] ?? '.module-play-list').toString();
    final epSel = (rule['选集列表数组规则'] ?? 'a').toString();
    final epTitleR = (rule['选集标题'] ?? 'a&&Text').toString();
    final epLinkR = (rule['选集链接'] ?? 'a&&href').toString();
    final epPre = (rule['选集链接加前缀'] ?? '').toString();
    final epSuf = (rule['选集链接加后缀'] ?? '').toString();

    final tabEls = _jsoupSelectAll(body, tabSel);
    final tabNames = [
      for (final t in tabEls) _stripHtml(_jsoupSelectValue(t, tabTitleR)),
    ].where((s) => s.isNotEmpty).toList();

    final playEls = _jsoupSelectAll(body, playSel);
    final lines = <CmsLine>[];
    for (var i = 0; i < playEls.length; i++) {
      final epEls = _jsoupSelectAll(playEls[i], epSel);
      final episodes = <CmsEpisode>[];
      for (var j = 0; j < epEls.length; j++) {
        final rawHref = _jsoupSelectValue(epEls[j], epLinkR);
        if (rawHref.isEmpty ||
            rawHref.startsWith('javascript:') ||
            rawHref.startsWith('magnet:')) {
          continue;
        }
        final epName = _stripHtml(_jsoupSelectValue(epEls[j], epTitleR));
        episodes.add(CmsEpisode(
          name: epName.isEmpty ? '第${j + 1}集' : epName,
          url: _resolveHref(origin, rawHref, prefix: epPre, suffix: epSuf),
          headers: headers,
        ));
      }
      if (episodes.isNotEmpty) {
        lines.add(CmsLine(
          name: i < tabNames.length ? tabNames[i] : '线路 ${i + 1}',
          episodes: episodes,
        ));
      }
    }

    final descSel = (rule['简介详情'] ?? rule['详情内容'] ?? '.video-info-content&&Text').toString();
    final yearSel = (rule['年代详情'] ?? '').toString();
    final areaSel = (rule['地区详情'] ?? '').toString();
    final actorSel = (rule['演员详情'] ?? '').toString();
    final desc = _stripHtml(_jsoupSelectValue(body, descSel));
    final year = yearSel.isEmpty ? '' : _stripHtml(_jsoupSelectValue(body, yearSel));
    final area = areaSel.isEmpty ? '' : _stripHtml(_jsoupSelectValue(body, areaSel));
    final actor = actorSel.isEmpty ? '' : _stripHtml(_jsoupSelectValue(body, actorSel));
    return CmsVideo(
      id: fallback.id,
      title: fallback.title,
      poster: fallback.poster,
      remarks: fallback.remarks,
      year: year.isEmpty ? fallback.year : year,
      area: area.isEmpty ? fallback.area : area,
      actor: actor.isEmpty ? fallback.actor : actor,
      description: desc.isEmpty ? fallback.description : desc,
      tag: fallback.tag,
      lines: lines.isEmpty ? fallback.lines : lines,
    );
  }

  // ===========================================================================
  // 3. XPath Engine (lightweight XPath -> package:html DOM conversion)
  // ===========================================================================

  static (String, String) _xpathToCssAndAttr(String rawXpath) {
    var xp = rawXpath.trim();
    if (xp.isEmpty) return ('', 'text');
    // Unwrap `concat('prefix', //xpath)` if simple
    final concatM = RegExp(r'^concat\((.+)\)$').firstMatch(xp);
    if (concatM != null) {
      for (final piece in concatM.group(1)!.split(',')) {
        final t = piece.trim();
        if (t.startsWith('/') || t.startsWith('.')) {
          xp = t;
          break;
        }
      }
    }
    var attr = 'text';
    if (xp.endsWith('/text()')) {
      xp = xp.substring(0, xp.length - 7);
      attr = 'text';
    } else {
      final attrM = RegExp(r'/@([A-Za-z0-9_:-]+)$').firstMatch(xp);
      if (attrM != null) {
        attr = attrM.group(1)!;
        xp = xp.substring(0, attrM.start);
      }
    }
    xp = xp.replaceFirst(RegExp(r'^\.?//+'), '');
    final steps = xp.split(RegExp(r'/+'));
    final cssParts = <String>[];
    for (var s in steps) {
      if (s.isEmpty || s == '.') continue;
      // Convert `tag[contains(@class, 'foo')]` -> `tag.foo`
      s = s.replaceAllMapped(
        RegExp(r'''\[\s*contains\(\s*@class\s*,\s*['"]([^'"]+)['"]\s*\)\s*\]'''),
        (m) => '.${m.group(1)!.trim().split(RegExp(r'\s+')).join('.')}',
      );
      // Convert `tag[@class='foo bar']` -> `tag.foo.bar`
      s = s.replaceAllMapped(
        RegExp(r'''\[\s*@class\s*=\s*['"]([^'"]+)['"]\s*\]'''),
        (m) => '.${m.group(1)!.trim().split(RegExp(r'\s+')).join('.')}',
      );
      // Convert `tag[@id='foo']` -> `tag#foo`
      s = s.replaceAllMapped(
        RegExp(r'''\[\s*@id\s*=\s*['"]([^'"]+)['"]\s*\]'''),
        (m) => '#${m.group(1)!.trim()}',
      );
      // Convert `tag[1]` -> `tag:nth-of-type(1)`
      s = s.replaceAllMapped(
        RegExp(r'\[(\d+)\]'),
        (m) => ':nth-of-type(${m.group(1)})',
      );
      // Convert remaining `[@attr='val']` -> `[attr="val"]`
      s = s.replaceAllMapped(
        RegExp(r'''\[\s*@([A-Za-z0-9_:-]+)\s*=\s*['"]([^'"]+)['"]\s*\]'''),
        (m) => '[${m.group(1)}="${m.group(2)}"]',
      );
      if (s == '*') s = '';
      if (s.isNotEmpty) cssParts.add(s);
    }
    return (cssParts.join(' '), attr);
  }

  static List<dom.Element> _xpathNodes(dom.Element root, String rawXpath) {
    final (css, _) = _xpathToCssAndAttr(rawXpath);
    if (css.isEmpty) return const [];
    try {
      return root.querySelectorAll(css);
    } catch (_) {
      return const [];
    }
  }

  static String _xpathString(dom.Element root, String rawXpath, {String regexGroup = ''}) {
    if (rawXpath.trim().isEmpty) return '';
    final (css, attr) = _xpathToCssAndAttr(rawXpath);
    dom.Element? el = root;
    if (css.isNotEmpty) {
      try {
        el = root.querySelector(css);
      } catch (_) {
        el = null;
      }
    }
    if (el == null) return '';
    var val = attr == 'text' ? el.text.trim() : (el.attributes[attr] ?? '').trim();
    if (val.isNotEmpty && regexGroup.trim().isNotEmpty) {
      final m = RegExp(regexGroup.trim()).firstMatch(val);
      if (m != null && m.groupCount >= 1) val = m.group(1) ?? val;
    }
    return val;
  }

  static List<CmsVideo> _xpathParseVideos(
    String html,
    Map<String, dynamic> rule,
    String origin, {
    required String prefixKey,
  }) {
    final nodeXp = (rule['${prefixKey}VodNode'] ?? rule['scVodNode'] ?? rule['homeVodNode'] ?? '').toString();
    if (nodeXp.trim().isEmpty) return const [];
    final doc = html_parser.parse(html);
    final body = doc.body;
    if (body == null) return const [];

    final nodes = _xpathNodes(body, nodeXp);
    final nameXp = (rule['${prefixKey}VodName'] ?? rule['scVodName'] ?? rule['homeVodName'] ?? '').toString();
    final idXp = (rule['${prefixKey}VodId'] ?? rule['scVodId'] ?? rule['homeVodId'] ?? '').toString();
    final idR = (rule['${prefixKey}VodIdR'] ?? rule['scVodIdR'] ?? rule['homeVodIdR'] ?? '').toString();
    final imgXp = (rule['${prefixKey}VodImg'] ?? rule['scVodImg'] ?? rule['homeVodImg'] ?? '').toString();
    final markXp = (rule['${prefixKey}VodMark'] ?? rule['scVodMark'] ?? rule['homeVodMark'] ?? '').toString();

    final out = <CmsVideo>[];
    for (final el in nodes) {
      final title = _stripHtml(_xpathString(el, nameXp));
      final id = _xpathString(el, idXp, regexGroup: idR);
      if (title.isEmpty || id.isEmpty) continue;
      final pic = _safePic(origin, _xpathString(el, imgXp));
      final rem = _stripHtml(_xpathString(el, markXp));
      out.add(CmsVideo(id: id, title: title, poster: pic, remarks: rem));
    }
    return out;
  }

  static Future<(List<CmsCategory>, CmsListing)> _xpathHome(
    CmsSite site,
    Map<String, dynamic> rule,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final cats = <CmsCategory>[];
    final manual = rule['cateManual'];
    if (manual is Map) {
      manual.forEach((k, v) {
        final n = k.toString().trim();
        final id = v.toString().trim();
        if (n.isNotEmpty && id.isNotEmpty) cats.add(CmsCategory(id: id, name: n));
      });
    }
    var videos = const <CmsVideo>[];
    final homeUrl = _resolveHref(origin, (rule['homeUrl'] ?? origin).toString());
    if (homeUrl.startsWith('http')) {
      try {
        final html = await fetchText(homeUrl, headers: headers);
        _checkChallenge(html);
        videos = _xpathParseVideos(html, rule, origin, prefixKey: 'home');
      } catch (e) {
        if (e is FormatException) rethrow;
      }
    }
    if (videos.isEmpty && cats.isNotEmpty) {
      videos = (await _xpathCategory(site, rule, cats.first.id, 1, fetchText)).videos;
    }
    return (cats, CmsListing(page: 1, pageCount: videos.isEmpty ? 1 : 2, videos: videos));
  }

  static Future<CmsListing> _xpathCategory(
    CmsSite site,
    Map<String, dynamic> rule,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final tpl = (rule['cateUrl'] ?? '').toString().trim();
    if (tpl.isEmpty) return const CmsListing();
    final url = _resolveHref(
      origin,
      _expandUrlTemplate(tpl, cateId: categoryId, page: page < 1 ? 1 : page),
    );
    if (!url.startsWith('http')) return const CmsListing();
    final html = await fetchText(url, headers: headers);
    _checkChallenge(html);
    final videos = _xpathParseVideos(html, rule, origin, prefixKey: 'cate');
    return CmsListing(
      page: page < 1 ? 1 : page,
      pageCount: videos.isNotEmpty ? page + 1 : page,
      videos: videos,
    );
  }

  static Future<CmsListing> _xpathSearch(
    CmsSite site,
    Map<String, dynamic> rule,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final tpl = (rule['searchUrl'] ?? '').toString().trim();
    if (tpl.isEmpty) return const CmsListing();
    final url = _resolveHref(
      origin,
      tpl.replaceAll('{wd}', Uri.encodeQueryComponent(keyword)).replaceAll('{pg}', '$page'),
    );
    if (!url.startsWith('http')) return const CmsListing();
    final raw = await fetchText(url, headers: headers);
    _checkChallenge(raw);
    if ('${rule['scVodNode'] ?? ''}'.startsWith('json:') || raw.trimLeft().startsWith('{')) {
      try {
        final doc = jsonDecode(raw);
        final list = doc is Map ? (doc['list'] ?? doc['data']) : null;
        if (list is List) {
          final videos = <CmsVideo>[];
          for (final it in list.whereType<Map>()) {
            final id = (it['id'] ?? it['vod_id'] ?? '').toString().trim();
            final name = (it['name'] ?? it['vod_name'] ?? '').toString().trim();
            if (id.isNotEmpty && name.isNotEmpty) {
              videos.add(CmsVideo(
                id: id,
                title: name,
                poster: _safePic(origin, (it['pic'] ?? it['vod_pic'] ?? '').toString()),
              ));
            }
          }
          if (videos.isNotEmpty) return CmsListing(page: 1, pageCount: 1, videos: videos);
        }
      } catch (_) {}
    }
    final videos = _xpathParseVideos(raw, rule, origin, prefixKey: 'sc');
    return CmsListing(page: page, pageCount: 1, videos: videos);
  }

  static Future<CmsVideo> _xpathDetail(
    CmsSite site,
    Map<String, dynamic> rule,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _originOf(rule);
    final headers = _headersForRule(site, rule, refererOrigin: origin);
    final dtTpl = (rule['dtUrl'] ?? '{vid}').toString();
    final detailUrl = _resolveHref(origin, dtTpl.replaceAll('{vid}', fallback.id));
    if (!detailUrl.startsWith('http')) return fallback;
    final html = await fetchText(detailUrl, headers: headers);
    _checkChallenge(html);
    final doc = html_parser.parse(html);
    final body = doc.body;
    if (body == null) return fallback;

    final fromNodes = _xpathNodes(body, (rule['dtFromNode'] ?? '').toString());
    final fromNameXp = (rule['dtFromName'] ?? '/text()').toString();
    final tabNames = [
      for (final f in fromNodes) _stripHtml(_xpathString(f, fromNameXp)),
    ].where((s) => s.isNotEmpty).toList();

    final urlNodes = _xpathNodes(body, (rule['dtUrlNode'] ?? '').toString());
    final subXp = (rule['dtUrlSubNode'] ?? '//a').toString();
    final idXp = (rule['dtUrlId'] ?? '/@href').toString();
    final idR = (rule['dtUrlIdR'] ?? '').toString();
    final epNameXp = (rule['dtUrlName'] ?? '/text()').toString();
    final playTpl = (rule['playUrl'] ?? '{playUrl}').toString();

    final lines = <CmsLine>[];
    for (var i = 0; i < urlNodes.length; i++) {
      final epEls = _xpathNodes(urlNodes[i], subXp);
      final episodes = <CmsEpisode>[];
      for (var j = 0; j < epEls.length; j++) {
        final pid = _xpathString(epEls[j], idXp, regexGroup: idR);
        if (pid.isEmpty || pid.startsWith('javascript:')) continue;
        final epName = _stripHtml(_xpathString(epEls[j], epNameXp));
        final epUrl = _resolveHref(origin, playTpl.replaceAll('{playUrl}', pid));
        episodes.add(CmsEpisode(
          name: epName.isEmpty ? '第${j + 1}集' : epName,
          url: epUrl,
          headers: headers,
        ));
      }
      if (episodes.isNotEmpty) {
        lines.add(CmsLine(
          name: i < tabNames.length ? tabNames[i] : '线路 ${i + 1}',
          episodes: episodes,
        ));
      }
    }

    final desc = _stripHtml(_xpathString(body, (rule['dtDesc'] ?? '').toString()));
    return CmsVideo(
      id: fallback.id,
      title: fallback.title,
      poster: fallback.poster,
      remarks: fallback.remarks,
      year: fallback.year,
      area: fallback.area,
      actor: fallback.actor,
      description: desc.isEmpty ? fallback.description : desc,
      tag: fallback.tag,
      lines: lines.isEmpty ? fallback.lines : lines,
    );
  }

  // ===========================================================================
  // 4. App API Engine (`AppYsV2`, `AppV2`, `AppGet`, `AppQi`/`QiJi`, `App3Q`,
  //    `AppDrama*`, `AppV6`, `AppYQK`, `AppRJ`, `AppFox`, `AppShark`, `AppTT`,
  //    `Hxq`, `PanMarket`, `Market`, etc. — full native AES-CBC + POST/GET)
  // ===========================================================================

  static String _preferredAppFlavor(CmsSite site, String urlHint, String explicitHint) {
    final hints = [
      explicitHint.toLowerCase(),
      urlHint.toLowerCase(),
      _stripApiSuffixes(site.api),
    ];
    for (final h in hints) {
      if (h.contains('qijiappapi') || h == 'qiji' || h.startsWith('csp_appqi') || h.startsWith('csp_qiji')) {
        return 'qiji';
      }
      if (h.contains('/api.php/web/') || h == 'app3q' || h.startsWith('csp_app3q')) {
        return 'app3q';
      }
      if (h.contains('getappapi') || h == 'getapp' || h == 'appget' || h.startsWith('csp_appget') || h.startsWith('csp_getapp')) {
        return 'getapp';
      }
      if (h.contains('api.php/v1.vod') || h.contains('api.php/v2.vod') || h == 'v1vod') {
        return 'v1vod';
      }
      if (h.contains('api.php/app') || h.contains('xgapp.php') || h == 'appv2') {
        return 'appv2';
      }
      if (h.contains('/provide/vod') || h == 'maccms') {
        return 'maccms';
      }
    }
    return '';
  }

  static String _cleanOriginUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return rawUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    }
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final nonDefaultPort = uri.hasPort &&
        !((scheme == 'http' && uri.port == 80) ||
            (scheme == 'https' && uri.port == 443));
    return nonDefaultPort ? '$scheme://$host:${uri.port}' : '$scheme://$host';
  }

  static String _cleanAppApiRoot(String rawUrl) {
    final trimmed = rawUrl.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return trimmed.replaceFirst(RegExp(r'/+$'), '');
    }
    final authority = _cleanOriginUrl(trimmed);
    var path = uri.path;
    if (path.isEmpty || path == '/') return authority;
    final lowerPath = path.toLowerCase();
    for (final marker in const [
      '/api.php',
      '/xgapp.php',
      '/provide/vod',
      '/index.php',
    ]) {
      final idx = lowerPath.indexOf(marker);
      if (idx >= 0) {
        path = path.substring(0, idx);
        break;
      }
    }
    path = path.replaceFirst(RegExp(r'/+$'), '');
    final lowerTrimmed = path.toLowerCase();
    if (lowerTrimmed.endsWith('.txt') ||
        lowerTrimmed.endsWith('.json') ||
        lowerTrimmed.endsWith('.html') ||
        lowerTrimmed.endsWith('.php')) {
      return authority;
    }
    return path.isEmpty ? authority : '$authority$path';
  }

  static List<_AppCandidateConfig> _parseAppConfigSeeds(CmsSite site) {
    final seeds = <_AppCandidateConfig>[];
    final seen = <String>{};

    void addCandidate({
      required String rawUrl,
      String dataKey = '',
      String dataIv = '',
      String parseUrl = '',
      String token = '',
      String flavorHint = '',
      Map<String, String> extraHeaders = const {},
    }) {
      final norm = _normalizeUrlToken(rawUrl);
      if (norm.isEmpty) return;
      final pathOnly = (Uri.tryParse(norm)?.path ?? '').toLowerCase();
      if (pathOnly.endsWith('.jar') ||
          pathOnly.endsWith('.js') ||
          pathOnly.endsWith('.mjs') ||
          pathOnly.endsWith('.py')) {
        return;
      }
      final isPool = (pathOnly.endsWith('.txt') || pathOnly.endsWith('.json')) &&
          !pathOnly.contains('provide/vod');
      final resolvedFlavor = _preferredAppFlavor(site, norm, flavorHint);
      final resolvedIv = dataIv.isNotEmpty ? dataIv : dataKey;
      final headers = <String, String>{...site.headers, ...extraHeaders};
      final dedup = '$norm|$dataKey|$resolvedIv|$resolvedFlavor';
      if (seen.add(dedup)) {
        seeds.add(_AppCandidateConfig(
          baseUrl: norm,
          origin: _cleanAppApiRoot(norm),
          dataKey: dataKey,
          dataIv: resolvedIv,
          parseUrl: parseUrl,
          token: token,
          flavor: resolvedFlavor,
          headers: headers,
          isDomainPool: isPool,
        ));
      }
    }

    void parsePipeLine(
      String rawLine, {
      String fallbackKey = '',
      String fallbackIv = '',
      String fallbackParse = '',
      String fallbackToken = '',
      String fallbackFlavor = '',
      Map<String, String> fallbackHeaders = const {},
    }) {
      final parts = rawLine
          .split('|')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
      if (parts.isEmpty) return;
      final urlToken = _normalizeUrlToken(parts.first);
      if (urlToken.isEmpty) return;
      var key = fallbackKey;
      var iv = fallbackIv;
      var token = fallbackToken;
      final hdrs = <String, String>{...fallbackHeaders};
      for (var i = 1; i < parts.length; i++) {
        final p = parts[i];
        final lower = p.toLowerCase();
        if (lower.contains('mozilla/') ||
            lower.contains('okhttp/') ||
            lower.contains('dalvik/') ||
            p.contains(' ')) {
          hdrs.putIfAbsent('User-Agent', () => p);
        } else if (key.isEmpty &&
            (p.length == 16 || p.length == 24 || p.length == 32)) {
          key = p;
        } else if (key.isNotEmpty &&
            iv.isEmpty &&
            (p.length == 16 || p.length == 24 || p.length == 32)) {
          iv = p;
        } else if (key.isEmpty) {
          key = p;
        } else if (iv.isEmpty) {
          iv = p;
        } else if (token.isEmpty) {
          token = p;
        }
      }
      addCandidate(
        rawUrl: urlToken,
        dataKey: key,
        dataIv: iv,
        parseUrl: fallbackParse,
        token: token,
        flavorHint: fallbackFlavor,
        extraHeaders: hdrs,
      );
    }

    void absorbMap(Map<String, dynamic> map) {
      final key = (map['dataKey'] ??
              map['aesKey'] ??
              map['key'] ??
              map['data_key'] ??
              '')
          .toString()
          .trim();
      final iv = (map['dataIv'] ??
              map['aesIv'] ??
              map['iv'] ??
              map['data_iv'] ??
              '')
          .toString()
          .trim();
      final parseUrl = (map['parseUrl'] ??
              map['parseApi'] ??
              map['parse_api'] ??
              map['parse'] ??
              map['jx'] ??
              '')
          .toString()
          .trim();
      final token = (map['token'] ?? '').toString().trim();
      final flavorHint = (map['flavor'] ??
              map['apiPrefix'] ??
              map['api_prefix'] ??
              map['type'] ??
              '')
          .toString()
          .trim();
      final hdrs = <String, String>{};
      final ua = (map['ua'] ?? map['userAgent'] ?? map['User-Agent'] ?? '')
          .toString()
          .trim();
      if (ua.isNotEmpty) hdrs['User-Agent'] = ua;
      if (map['headers'] is Map) {
        (map['headers'] as Map).forEach((k, v) {
          if (k != null && v != null) hdrs[k.toString()] = v.toString();
        });
      }

      for (final k in const [
        'url',
        'api',
        'apiUrl',
        'host',
        'site',
        'siteUrl',
        'site_url',
        'domain',
        'server',
        'baseUrl',
        'base_url',
      ]) {
        final v = map[k];
        if (v is String && v.trim().isNotEmpty) {
          if (v.contains('|')) {
            parsePipeLine(
              v,
              fallbackKey: key,
              fallbackIv: iv,
              fallbackParse: parseUrl,
              fallbackToken: token,
              fallbackFlavor: flavorHint,
              fallbackHeaders: hdrs,
            );
          } else {
            addCandidate(
              rawUrl: v,
              dataKey: key,
              dataIv: iv,
              parseUrl: parseUrl,
              token: token,
              flavorHint: flavorHint,
              extraHeaders: hdrs,
            );
          }
        }
      }
      for (final arrKey in const [
        'urls',
        'domains',
        'hosts',
        'servers',
        'sites',
        'siteUrls',
        'site_urls',
      ]) {
        final arr = map[arrKey];
        if (arr is List) {
          for (final item in arr) {
            if (item is String && item.trim().isNotEmpty) {
              if (item.contains('|')) {
                parsePipeLine(
                  item,
                  fallbackKey: key,
                  fallbackIv: iv,
                  fallbackParse: parseUrl,
                  fallbackToken: token,
                  fallbackFlavor: flavorHint,
                  fallbackHeaders: hdrs,
                );
              } else {
                addCandidate(
                  rawUrl: item,
                  dataKey: key,
                  dataIv: iv,
                  parseUrl: parseUrl,
                  token: token,
                  flavorHint: flavorHint,
                  extraHeaders: hdrs,
                );
              }
            }
          }
        }
      }
    }

    void absorbRawString(String raw) {
      final ext = raw.trim();
      if (ext.isEmpty) return;
      final jsonExt = _tryDecodeJsonExtObject(ext);
      if (jsonExt != null) {
        absorbMap(jsonExt);
        return;
      }
      if (ext.toLowerCase().contains('http://') ||
          ext.toLowerCase().contains('https://')) {
        for (final line in ext.split(RegExp(r'[\r\n#;]+'))) {
          final t = line.trim();
          if (t.isEmpty) continue;
          if (t.contains('|')) {
            parsePipeLine(t);
          } else if (t.contains(r'$$$') || t.contains(r'$')) {
            final parts = t.split(RegExp(r'\$\$\$|\$'));
            var u = '';
            var k = '';
            var iv = '';
            for (final p in parts) {
              final norm = _normalizeUrlToken(p);
              if (norm.isNotEmpty && u.isEmpty) {
                u = norm;
              } else if (u.isNotEmpty &&
                  (p.trim().length == 16 ||
                      p.trim().length == 24 ||
                      p.trim().length == 32)) {
                if (k.isEmpty) {
                  k = p.trim();
                } else if (iv.isEmpty) {
                  iv = p.trim();
                }
              }
            }
            if (u.isNotEmpty) {
              addCandidate(rawUrl: u, dataKey: k, dataIv: iv);
            }
          } else {
            addCandidate(rawUrl: t);
          }
        }
        return;
      }
      var b64Input = ext;
      if (b64Input.toLowerCase().startsWith('base64://')) {
        b64Input = b64Input.substring('base64://'.length);
      }
      final compact = b64Input.replaceAll(RegExp(r'\s+'), '');
      if (compact.length >= 16 &&
          RegExp(r'^[A-Za-z0-9+/_-]+={0,2}$').hasMatch(compact)) {
        var b64 = compact.replaceAll('-', '+').replaceAll('_', '/');
        while (b64.length % 4 != 0) {
          b64 += '=';
        }
        try {
          final decoded =
              utf8.decode(base64Decode(b64), allowMalformed: true).trim();
          if (decoded.isNotEmpty && decoded != ext) {
            absorbRawString(decoded);
          }
        } catch (_) {}
      }
    }

    absorbRawString(site.ext);
    return seeds;
  }

  static Future<List<_AppCandidateConfig>> _loadAppConfigs(
    CmsSite site,
    CspHttpTextFetcher fetchText,
  ) async {
    final cacheKey = _cacheKey(site);
    final cached = _resolvedAppConfigCache[cacheKey];
    final seeds = <_AppCandidateConfig>[
      if (cached != null) cached,
      ..._parseAppConfigSeeds(site),
    ];

    final out = <_AppCandidateConfig>[];
    final seen = <String>{};

    void push(_AppCandidateConfig cfg) {
      final k = '${cfg.baseUrl}|${cfg.dataKey}|${cfg.dataIv}|${cfg.flavor}';
      if (seen.add(k)) out.add(cfg);
    }

    for (final cfg in seeds) {
      if (!cfg.isDomainPool) {
        push(cfg);
        continue;
      }
      // Expand remote `.txt` / `.json` domain pool or remote JSON config file.
      final poolUrls = _domainPoolCache[cfg.baseUrl];
      if (poolUrls != null && poolUrls.isNotEmpty) {
        for (final u in poolUrls) {
          push(cfg.withBaseUrl(u));
        }
        continue;
      }
      try {
        final remoteText = await fetchText(cfg.baseUrl, headers: cfg.headers);
        final trimmed = remoteText.trim();
        final discovered = <String>[];
        if (trimmed.startsWith('{')) {
          try {
            final remoteMap = parseLenientJsonObject(trimmed);
            // Check if remote JSON is a full single-site config object with key/iv/url.
            final remoteSite = site.copyWith(ext: jsonEncode(remoteMap));
            final parsedRemote = _parseAppConfigSeeds(remoteSite);
            for (final rc in parsedRemote) {
              if (!rc.isDomainPool) {
                discovered.add(rc.baseUrl);
                push(_AppCandidateConfig(
                  baseUrl: rc.baseUrl,
                  origin: rc.origin,
                  dataKey: rc.dataKey.isNotEmpty ? rc.dataKey : cfg.dataKey,
                  dataIv: rc.dataIv.isNotEmpty ? rc.dataIv : cfg.dataIv,
                  parseUrl: rc.parseUrl.isNotEmpty ? rc.parseUrl : cfg.parseUrl,
                  token: rc.token.isNotEmpty ? rc.token : cfg.token,
                  flavor: rc.flavor.isNotEmpty ? rc.flavor : cfg.flavor,
                  headers: {...cfg.headers, ...rc.headers},
                ));
              }
            }
            // Also check `list`/`data` arrays of URLs
            for (final k in const ['list', 'data']) {
              final arr = remoteMap[k];
              if (arr is List) {
                for (final item in arr) {
                  if (item is String) {
                    final norm = _normalizeUrlToken(item.split('|').first);
                    if (norm.isNotEmpty) {
                      discovered.add(norm);
                      push(cfg.withBaseUrl(norm));
                    }
                  }
                }
              }
            }
          } catch (_) {}
        } else if (trimmed.startsWith('[')) {
          try {
            final decoded = jsonDecode(CmsParser.stripJsonComments(trimmed));
            if (decoded is List) {
              for (final item in decoded) {
                if (item is String) {
                  final norm = _normalizeUrlToken(item.split('|').first);
                  if (norm.isNotEmpty) {
                    discovered.add(norm);
                    push(cfg.withBaseUrl(norm));
                  }
                }
              }
            }
          } catch (_) {}
        } else {
          for (final token in trimmed.split(RegExp(r'[\r\n,;#]+'))) {
            final first = token.split('|').first.trim();
            final norm = _normalizeUrlToken(first);
            if (norm.isNotEmpty) {
              discovered.add(norm);
              push(cfg.withBaseUrl(norm));
            }
          }
        }
        if (discovered.isNotEmpty) {
          if (_domainPoolCache.length >= 64) {
            _domainPoolCache.remove(_domainPoolCache.keys.first);
          }
          _domainPoolCache[cfg.baseUrl] = discovered;
        }
      } catch (_) {}
    }

    if (out.isEmpty) {
      throw const FormatException('缺少 App 接口地址配置');
    }
    return out;
  }

  static Uint8List _normalizeAesKeyBytes(
    String keyStr, {
    int padByte = 0x30,
  }) {
    final src = utf8.encode(keyStr);
    if (src.length == 16 || src.length == 24 || src.length == 32) {
      return Uint8List.fromList(src);
    }
    if (src.length < 16) {
      final out = Uint8List(16);
      for (var i = 0; i < 16; i++) {
        out[i] = i < src.length ? (src[i] & 0xFF) : padByte;
      }
      return out;
    }
    if (src.length < 32) {
      return Uint8List.fromList(src.sublist(0, 16));
    }
    return Uint8List.fromList(src.sublist(0, 32));
  }

  static Uint8List _normalizeAesIvBytes(
    String ivStr, {
    int padByte = 0x30,
  }) {
    final src = utf8.encode(ivStr);
    if (src.length == 16) return Uint8List.fromList(src);
    final out = Uint8List(16);
    for (var i = 0; i < 16; i++) {
      out[i] = i < src.length ? (src[i] & 0xFF) : padByte;
    }
    return out;
  }

  static String? _aesCbcEncryptBase64(
    String plaintext, {
    required String key,
    required String iv,
  }) {
    if (key.isEmpty) return null;
    final kBytes = _normalizeAesKeyBytes(key, padByte: 0x00);
    final ivBytes = _normalizeAesIvBytes(iv.isNotEmpty ? iv : key, padByte: 0x00);
    final enc = CatPawCrypto.aesCbcEncryptBytes(
      kBytes,
      ivBytes,
      Uint8List.fromList(utf8.encode(plaintext)),
    );
    return enc == null ? null : base64Encode(enc);
  }

  static Uint8List? _decodeBase64OrHex(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    var b64 = trimmed
        .replaceAll('-', '+')
        .replaceAll('_', '/')
        .replaceAll(RegExp(r'\s+'), '');
    while (b64.length % 4 != 0) {
      b64 += '=';
    }
    try {
      final decoded = base64Decode(b64);
      if (decoded.isNotEmpty && decoded.length % 16 == 0) {
        return Uint8List.fromList(decoded);
      }
    } catch (_) {}
    if (trimmed.length >= 32 &&
        trimmed.length.isEven &&
        RegExp(r'^[0-9a-fA-F]+$').hasMatch(trimmed)) {
      final bytes = Uint8List(trimmed.length ~/ 2);
      for (var i = 0; i < bytes.length; i++) {
        bytes[i] = int.parse(trimmed.substring(i * 2, i * 2 + 2), radix: 16);
      }
      if (bytes.length % 16 == 0) return bytes;
    }
    return null;
  }

  static String? _aesCbcDecryptToUtf8(
    String encodedCiphertext, {
    required String key,
    required String iv,
  }) {
    if (key.isEmpty) return null;
    final cipher = _decodeBase64OrHex(encodedCiphertext);
    if (cipher == null || cipher.isEmpty) return null;
    final effectiveIv = iv.isNotEmpty ? iv : key;

    String? tryCombo(String k, String v, int padByte) {
      final plain = CatPawCrypto.tryAesCbcDecryptBytes(
        _normalizeAesKeyBytes(k, padByte: padByte),
        _normalizeAesIvBytes(v, padByte: padByte),
        cipher,
      );
      if (plain == null || plain.isEmpty) return null;
      final text = utf8.decode(plain, allowMalformed: true).trim();
      if (text.startsWith('{') || text.startsWith('[')) return text;
      return null;
    }

    // Try exact/0x30 padding first (compatible with existing fixtures), then 0x00,
    // and auto-retry with `iv == key` when `iv != key` fails.
    for (final pad in const [0x30, 0x00]) {
      final primary = tryCombo(key, effectiveIv, pad);
      if (primary != null) return primary;
      if (effectiveIv != key) {
        final retrySameKey = tryCombo(key, key, pad);
        if (retrySameKey != null) return retrySameKey;
      }
      if (utf8.encode(key).length >= 16 && utf8.encode(effectiveIv).length >= 16) {
        break; // No padding was needed; padByte doesn't affect key/iv.
      }
    }
    return null;
  }

  static String _unwrapAppPayload(
    String raw, {
    required String dataKey,
    required String dataIv,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.startsWith('<')) return trimmed;
    if (dataKey.isEmpty) return trimmed;
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        final decoded = jsonDecode(CmsParser.stripJsonComments(trimmed));
        if (decoded is Map && decoded['data'] is String) {
          final cipherText = (decoded['data'] as String).trim();
          if (cipherText.length >= 16 &&
              !cipherText.startsWith('{') &&
              !cipherText.startsWith('[')) {
            final plainText = _aesCbcDecryptToUtf8(
              cipherText,
              key: dataKey,
              iv: dataIv,
            );
            if (plainText != null) {
              final inner = jsonDecode(CmsParser.stripJsonComments(plainText));
              final mutable = Map<String, dynamic>.from(decoded);
              mutable['data'] = inner;
              return jsonEncode(mutable);
            }
          }
        }
      } catch (_) {}
      return trimmed;
    }
    // Raw AES-CBC ciphertext body without outer JSON envelope.
    final rawDecrypted = _aesCbcDecryptToUtf8(
      trimmed,
      key: dataKey,
      iv: dataIv,
    );
    return rawDecrypted ?? trimmed;
  }

  static Map<String, String> _buildAppGetHeaders(
    CmsSite site,
    _AppCandidateConfig cfg, {
    bool signed = true,
  }) {
    final headers = <String, String>{...cfg.headers};
    if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      headers['User-Agent'] = _okHttpUa;
    }
    if (signed) {
      final ts = '${DateTime.now().millisecondsSinceEpoch ~/ 1000}';
      final deviceHash = pkg_crypto.md5
          .convert(utf8.encode('${site.sourceKey}${cfg.origin}'))
          .toString();
      headers['app-user-device-id'] = deviceHash;
      headers['app-version-code'] = '140';
      headers['app-ui-mode'] = 'light';
      headers['app-api-verify-time'] = ts;
      if (cfg.dataKey.isNotEmpty) {
        final sign = _aesCbcEncryptBase64(
          ts,
          key: cfg.dataKey,
          iv: cfg.dataIv,
        );
        if (sign != null && sign.isNotEmpty) {
          headers['app-api-verify-sign'] = sign;
        }
      }
    }
    return headers;
  }

  static Future<String> _sendAppGetRequest(
    String url,
    Map<String, String> form,
    CmsSite site,
    _AppCandidateConfig cfg,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final headers = _buildAppGetHeaders(site, cfg, signed: true);
    if (postForm != null) {
      try {
        return await postForm(url, form, headers: headers);
      } catch (_) {
        // Fall back to GET with query parameters for servers/mocks expecting GET.
      }
    }
    final getUrl = form.isEmpty ? url : _appUri(url, form).toString();
    return fetchText(getUrl, headers: headers);
  }

  static Uri _appUri(
    String baseUrl,
    Map<String, String> params, {
    String subPath = '',
  }) {
    final base = Uri.parse(baseUrl);
    final nextPath = subPath.isEmpty
        ? base.path
        : '${base.path.endsWith('/') ? base.path : '${base.path}/'}$subPath';
    return base.replace(
      path: nextPath,
      queryParameters: {
        ...base.queryParameters,
        ...params,
      },
    );
  }

  static (List<CmsCategory>, CmsListing) _parseAppHomeJson(String raw) {
    final cats = CmsParser.parseCategories(raw);
    var listing = CmsParser.parseListing(raw);
    if (cats.isNotEmpty && listing.videos.isNotEmpty) {
      return (cats, listing);
    }
    try {
      final decoded = jsonDecode(CmsParser.stripJsonComments(raw));
      if (decoded is Map) {
        final data = decoded['data'] is Map ? decoded['data'] as Map : decoded;
        final parsedCats = cats.isNotEmpty
            ? cats
            : CmsParser.parseCategories(jsonEncode({
                'class': data['type_list'] ??
                    data['typelist'] ??
                    data['class'] ??
                    data['classes'] ??
                    data['categories'] ??
                    data['types'] ??
                    data['list'],
              }));
        final combinedVods = <dynamic>[];
        for (final key in const [
          'recommend_list',
          'search_list',
          'vod_list',
          'list',
          'videos',
          'items',
          'banner_list',
        ]) {
          final v = data[key];
          if (v is List && v.isNotEmpty) {
            combinedVods.addAll(v);
          }
        }
        if (combinedVods.isEmpty && data['type_list'] is List) {
          for (final sec in (data['type_list'] as List).whereType<Map>()) {
            for (final key in const ['recommend_list', 'vod_list', 'list']) {
              final v = sec[key];
              if (v is List && v.isNotEmpty) combinedVods.addAll(v);
            }
          }
        }
        if (listing.videos.isEmpty && combinedVods.isNotEmpty) {
          listing = CmsParser.parseListing(jsonEncode({'list': combinedVods}));
        }
        return (parsedCats, listing);
      }
    } catch (_) {}
    return (cats, listing);
  }

  static void _cacheResolvedApp(
    String key,
    _AppCandidateConfig cfg,
    String proto,
  ) {
    if (_resolvedAppConfigCache.length >= 64) {
      _resolvedAppConfigCache.remove(_resolvedAppConfigCache.keys.first);
    }
    _resolvedAppConfigCache[key] = cfg;
    _appProtocolCache[key] = proto;
  }

  static String _appGetPrefixForProto(String proto) =>
      proto == 'qiji' ? 'api.php/qijiappapi.index' : 'api.php/getappapi.index';

  static Future<(List<CmsCategory>, CmsListing)> _appHome(
    CmsSite site,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final configs = await _loadAppConfigs(site, fetchText);
    final key = _cacheKey(site);
    final stem = _stripApiSuffixes(site.api);

    for (final cfg in configs.take(4)) {
      final lowerUrl = cfg.baseUrl.toLowerCase();

      // Explicit v1.vod / v2.vod URL
      if (lowerUrl.contains('api.php/v1.vod') ||
          lowerUrl.contains('api.php/v2.vod')) {
        try {
          final results = await Future.wait([
            fetchText(
              _appUri(cfg.baseUrl, {}, subPath: 'types').toString(),
              headers: cfg.headers,
            ),
            fetchText(
              _appUri(cfg.baseUrl, {'limit': '20', 'page': '1'}).toString(),
              headers: cfg.headers,
            ),
          ]);
          final cats = CmsParser.parseCategories(
            _unwrapAppPayload(results[0], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
          );
          final listing = CmsParser.parseListing(
            _unwrapAppPayload(results[1], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
          );
          if (cats.isNotEmpty || listing.videos.isNotEmpty) {
            _cacheResolvedApp(key, cfg, 'v1vod');
            return (cats, listing);
          }
        } catch (_) {}
      }

      // Explicit AppV2 (`/api.php/app` or `/xgapp.php`)
      if (lowerUrl.contains('api.php/app') || lowerUrl.contains('xgapp.php')) {
        try {
          final results = await Future.wait([
            fetchText(
              _appUri(cfg.baseUrl, {}, subPath: 'nav').toString(),
              headers: cfg.headers,
            ),
            fetchText(
              _appUri(cfg.baseUrl, {'pg': '1'}, subPath: 'video').toString(),
              headers: cfg.headers,
            ).catchError((_) => fetchText(
                  _appUri(cfg.baseUrl, {}, subPath: 'index_video').toString(),
                  headers: cfg.headers,
                )),
          ]);
          final cats = CmsParser.parseCategories(
            _unwrapAppPayload(results[0], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
          );
          final listing = CmsParser.parseListing(
            _unwrapAppPayload(results[1], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
          );
          if (cats.isNotEmpty || listing.videos.isNotEmpty) {
            _cacheResolvedApp(key, cfg, 'appv2');
            return (cats, listing);
          }
        } catch (_) {}
      }

      // Build ordered protocol attempt list based on site name / URL / AES key hints
      final tryOrder = <String>[];
      void pushProto(String p) {
        if (!tryOrder.contains(p)) tryOrder.add(p);
      }

      if (cfg.flavor == 'qiji' || stem.startsWith('csp_appqi') || stem.startsWith('csp_qiji')) {
        pushProto('qiji');
        pushProto('getapp');
      } else if (cfg.flavor == 'app3q' || stem.startsWith('csp_app3q')) {
        pushProto('app3q');
        pushProto('getapp');
      } else if (cfg.flavor == 'getapp' ||
          stem.startsWith('csp_appget') ||
          stem.startsWith('csp_getapp') ||
          cfg.dataKey.isNotEmpty) {
        pushProto('getapp');
        pushProto('qiji');
      }
      pushProto('maccms');
      pushProto('appv2');
      pushProto('getapp');
      pushProto('qiji');
      pushProto('v1vod');
      pushProto('app3q');

      for (final proto in tryOrder) {
        if (proto == 'getapp' || proto == 'qiji') {
          final prefix = _appGetPrefixForProto(proto);
          final initUrls = <String>[
            if (lowerUrl.contains('getappapi') || lowerUrl.contains('qijiappapi'))
              cfg.baseUrl
            else ...[
              '${cfg.origin}/$prefix/initV119',
              '${cfg.origin}/$prefix/initV120',
              '${cfg.origin}/$prefix/init',
            ],
          ];
          for (final initUrl in initUrls) {
            try {
              final raw = await _sendAppGetRequest(
                initUrl,
                const {},
                site,
                cfg,
                fetchText,
                postForm: postForm,
              );
              final unwrapped = _unwrapAppPayload(
                raw,
                dataKey: cfg.dataKey,
                dataIv: cfg.dataIv,
              );
              final (cats, listing) = _parseAppHomeJson(unwrapped);
              if (cats.isNotEmpty || listing.videos.isNotEmpty) {
                _cacheResolvedApp(key, cfg, proto);
                return (cats, listing);
              }
            } catch (_) {}
          }
        } else if (proto == 'app3q') {
          try {
            final raw = await fetchText(
              '${cfg.origin}/api.php/web/index/home',
              headers: _buildAppGetHeaders(site, cfg, signed: false),
            );
            final unwrapped = _unwrapAppPayload(
              raw,
              dataKey: cfg.dataKey,
              dataIv: cfg.dataIv,
            );
            final (cats, listing) = _parseAppHomeJson(unwrapped);
            if (cats.isNotEmpty || listing.videos.isNotEmpty) {
              _cacheResolvedApp(key, cfg, 'app3q');
              return (cats, listing);
            }
          } catch (_) {}
        } else if (proto == 'maccms') {
          final cmsBases = <String>[
            cfg.baseUrl,
            if (!lowerUrl.contains('api.php') && !lowerUrl.contains('provide/vod'))
              '${cfg.origin}/api.php/provide/vod/',
          ];
          for (final cmsBase in cmsBases) {
            try {
              final results = await Future.wait([
                fetchText(
                  _appUri(cmsBase, {'ac': 'list'}).toString(),
                  headers: cfg.headers,
                ),
                fetchText(
                  _appUri(cmsBase, {'ac': 'detail'}).toString(),
                  headers: cfg.headers,
                ),
              ]);
              final rawCats = _unwrapAppPayload(
                results[0],
                dataKey: cfg.dataKey,
                dataIv: cfg.dataIv,
              );
              final rawList = _unwrapAppPayload(
                results[1],
                dataKey: cfg.dataKey,
                dataIv: cfg.dataIv,
              );
              final cats = CmsParser.parseCategories(rawCats);
              final listing = CmsParser.parseListing(rawList);
              if (cats.isNotEmpty || listing.videos.isNotEmpty) {
                _cacheResolvedApp(key, cfg.withBaseUrl(cmsBase), 'maccms');
                return (cats, listing);
              }
            } catch (_) {}
          }
        } else if (proto == 'appv2') {
          final appBases = <String>[
            if (lowerUrl.contains('api.php') || lowerUrl.contains('xgapp.php'))
              cfg.baseUrl
            else ...[
              '${cfg.origin}/api.php/app',
              '${cfg.origin}/xgapp.php/v2',
              '${cfg.origin}/xgapp.php/v1',
            ],
          ];
          for (final appBase in appBases) {
            try {
              final results = await Future.wait([
                fetchText(
                  _appUri(appBase, {}, subPath: 'nav').toString(),
                  headers: cfg.headers,
                ),
                fetchText(
                  _appUri(appBase, {'pg': '1'}, subPath: 'video').toString(),
                  headers: cfg.headers,
                ).catchError((_) => fetchText(
                      _appUri(appBase, {}, subPath: 'index_video').toString(),
                      headers: cfg.headers,
                    )),
              ]);
              final cats = CmsParser.parseCategories(
                _unwrapAppPayload(results[0], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
              );
              final listing = CmsParser.parseListing(
                _unwrapAppPayload(results[1], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
              );
              if (cats.isNotEmpty || listing.videos.isNotEmpty) {
                _cacheResolvedApp(key, cfg.withBaseUrl(appBase), 'appv2');
                return (cats, listing);
              }
            } catch (_) {}
          }
        } else if (proto == 'v1vod') {
          final vodBase = '${cfg.origin}/api.php/v1.vod';
          try {
            final results = await Future.wait([
              fetchText(
                _appUri(vodBase, {}, subPath: 'types').toString(),
                headers: cfg.headers,
              ),
              fetchText(
                _appUri(vodBase, {'limit': '20', 'page': '1'}).toString(),
                headers: cfg.headers,
              ),
            ]);
            final cats = CmsParser.parseCategories(
              _unwrapAppPayload(results[0], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
            );
            final listing = CmsParser.parseListing(
              _unwrapAppPayload(results[1], dataKey: cfg.dataKey, dataIv: cfg.dataIv),
            );
            if (cats.isNotEmpty || listing.videos.isNotEmpty) {
              _cacheResolvedApp(key, cfg.withBaseUrl(vodBase), 'v1vod');
              return (cats, listing);
            }
          } catch (_) {}
        }
      }

      // Final per-origin fallback: generic MacCMS HTML VOD parsing
      try {
        final htmlRes = await _htmlVodHome(
          site.copyWith(ext: cfg.origin),
          fetchText,
        );
        if (htmlRes.$2.videos.isNotEmpty) {
          _cacheResolvedApp(key, cfg, 'html');
          return htmlRes;
        }
      } catch (_) {}
    }

    throw const FormatException('无法连接该 App 片源接口');
  }

  static String _inferCachedAppProto(CmsSite site, _AppCandidateConfig cfg) {
    final cached = _appProtocolCache[_cacheKey(site)];
    if (cached != null && cached.isNotEmpty) return cached;
    final lower = cfg.baseUrl.toLowerCase();
    if (lower.contains('api.php/v1.vod') || lower.contains('api.php/v2.vod')) {
      return 'v1vod';
    }
    if (lower.contains('api.php/app') || lower.contains('xgapp.php')) {
      return 'appv2';
    }
    if (lower.contains('qijiappapi') || cfg.flavor == 'qiji') {
      return 'qiji';
    }
    if (lower.contains('/api.php/web/') || cfg.flavor == 'app3q') {
      return 'app3q';
    }
    if (_stripApiSuffixes(site.api).startsWith('csp_appget') ||
        cfg.flavor == 'getapp' ||
        cfg.dataKey.isNotEmpty) {
      return 'getapp';
    }
    return 'maccms';
  }

  static Future<CmsListing> _appCategory(
    CmsSite site,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText, {
    CmsFilter? filter,
    CspHttpFormPoster? postForm,
  }) async {
    final configs = await _loadAppConfigs(site, fetchText);
    final cfg = configs.first;
    final pg = (page < 1 ? 1 : page).toString();
    final proto = _inferCachedAppProto(site, cfg);
    if (proto == 'html') {
      return _htmlVodCategory(
        site.copyWith(ext: cfg.origin),
        categoryId,
        page,
        fetchText,
      );
    }
    final extra = <String, String>{
      if (filter != null && filter.area.isNotEmpty && filter.area != '全部')
        'area': filter.area,
      if (filter != null && filter.year.isNotEmpty && filter.year != '全部')
        'year': filter.year,
      if (filter != null &&
          filter.genreLabel.isNotEmpty &&
          filter.genreLabel != '全部')
        'class': filter.genreLabel,
    };

    String raw;
    if (proto == 'getapp' || proto == 'qiji') {
      final prefix = _appGetPrefixForProto(proto);
      raw = await _sendAppGetRequest(
        '${cfg.origin}/$prefix/typeFilterVodList',
        {'type_id': categoryId, 'page': pg, ...extra},
        site,
        cfg,
        fetchText,
        postForm: postForm,
      );
    } else if (proto == 'app3q') {
      final uri = _appUri(
        '${cfg.origin}/api.php/web/filter/vod',
        {
          'type_id': categoryId,
          'type_name': categoryId,
          'page': pg,
          'limit': '20',
          ...extra,
        },
      );
      raw = await fetchText(
        uri.toString(),
        headers: _buildAppGetHeaders(site, cfg, signed: false),
      );
    } else if (proto == 'v1vod') {
      final uri = _appUri(cfg.baseUrl, {
        'page': pg,
        'limit': '20',
        if (categoryId.isNotEmpty) 'type': categoryId,
        if (categoryId.isNotEmpty) 'tid': categoryId,
        ...extra,
      });
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    } else if (proto == 'appv2') {
      final appBase = cfg.baseUrl.toLowerCase().contains('api.php') ||
              cfg.baseUrl.toLowerCase().contains('xgapp.php')
          ? cfg.baseUrl
          : '${cfg.origin}/api.php/app';
      final uri = _appUri(
        appBase,
        {'pg': pg, if (categoryId.isNotEmpty) 'tid': categoryId, ...extra},
        subPath: 'video',
      );
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    } else {
      final uri = _appUri(cfg.baseUrl, {
        'ac': 'detail',
        'pg': pg,
        if (categoryId.isNotEmpty) 't': categoryId,
        ...extra,
      });
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    }
    final unwrapped =
        _unwrapAppPayload(raw, dataKey: cfg.dataKey, dataIv: cfg.dataIv);
    final listing = CmsParser.parseListing(unwrapped);
    if (listing.videos.isNotEmpty) return listing;
    return _parseAppHomeJson(unwrapped).$2;
  }

  static Future<CmsListing> _appSearch(
    CmsSite site,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final configs = await _loadAppConfigs(site, fetchText);
    final cfg = configs.first;
    final pg = (page < 1 ? 1 : page).toString();
    final proto = _inferCachedAppProto(site, cfg);
    if (proto == 'html') {
      return _htmlVodSearch(
        site.copyWith(ext: cfg.origin),
        keyword,
        page,
        fetchText,
      );
    }
    String raw;
    if (proto == 'getapp' || proto == 'qiji') {
      final prefix = _appGetPrefixForProto(proto);
      raw = await _sendAppGetRequest(
        '${cfg.origin}/$prefix/searchList',
        {'keywords': keyword, 'type_id': '0', 'page': pg},
        site,
        cfg,
        fetchText,
        postForm: postForm,
      );
    } else if (proto == 'app3q') {
      final uri = _appUri(
        '${cfg.origin}/api.php/web/search/index',
        {'wd': keyword, 'page': pg, 'limit': '20'},
      );
      raw = await fetchText(
        uri.toString(),
        headers: _buildAppGetHeaders(site, cfg, signed: false),
      );
    } else if (proto == 'v1vod') {
      final uri = _appUri(cfg.baseUrl, {'wd': keyword, 'page': pg, 'limit': '20'});
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    } else if (proto == 'appv2') {
      final appBase = cfg.baseUrl.toLowerCase().contains('api.php') ||
              cfg.baseUrl.toLowerCase().contains('xgapp.php')
          ? cfg.baseUrl
          : '${cfg.origin}/api.php/app';
      final uri = _appUri(appBase, {'text': keyword, 'pg': pg}, subPath: 'search');
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    } else {
      final uri = _appUri(cfg.baseUrl, {'ac': 'detail', 'wd': keyword, 'pg': pg});
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    }
    final unwrapped =
        _unwrapAppPayload(raw, dataKey: cfg.dataKey, dataIv: cfg.dataIv);
    final listing = CmsParser.parseListing(unwrapped);
    if (listing.videos.isNotEmpty) return listing;
    return _parseAppHomeJson(unwrapped).$2;
  }

  static bool _isDirectMediaStreamUrl(String raw) {
    final lower = raw.trim().toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return false;
    }
    final pathOnly = lower.split('#').first.split('?').first;
    const exts = [
      '.m3u8',
      '.m3u',
      '.mp4',
      '.flv',
      '.mkv',
      '.ts',
      '.webm',
      '.mpd',
      '.mov',
      '.avi',
    ];
    return exts.any(pathOnly.endsWith);
  }

  static String _buildAppGetPlayScheme({
    required String url,
    String parseApi = '',
    String token = '',
    String flag = '',
    String nid = '',
    String vid = '',
  }) {
    return Uri(
      scheme: 'mmappget',
      host: 'play',
      queryParameters: {
        'url': url,
        if (parseApi.isNotEmpty) 'parse_api': parseApi,
        if (token.isNotEmpty) 'token': token,
        if (flag.isNotEmpty) 'flag': flag,
        if (nid.isNotEmpty) 'nid': nid,
        if (vid.isNotEmpty) 'vid': vid,
      },
    ).toString();
  }

  static List<CmsLine> _parseAppGetPlayLines(
    Map payload,
    Map vod,
    _AppCandidateConfig cfg,
    String vid,
  ) {
    final lines = <CmsLine>[];
    final playList = payload['vod_play_list'] ?? vod['vod_play_list'];
    if (playList is List) {
      for (var i = 0; i < playList.length; i++) {
        final group = playList[i];
        if (group is! Map) continue;
        final playerInfo =
            group['player_info'] is Map ? group['player_info'] as Map : const {};
        final showName = (playerInfo['show'] ??
                group['show'] ??
                group['name'] ??
                playerInfo['from'] ??
                group['from'] ??
                '')
            .toString()
            .trim();
        final lineName = showName.isEmpty ? '线路 ${i + 1}' : showName;
        final lineFlag =
            (playerInfo['from'] ?? group['from'] ?? lineName).toString().trim();
        final lineParseApi = (playerInfo['parse'] ??
                playerInfo['parse_api'] ??
                group['parse_api'] ??
                cfg.parseUrl)
            .toString()
            .trim();
        final lineToken = (playerInfo['token'] ?? group['token'] ?? cfg.token)
            .toString()
            .trim();

        final episodes = <CmsEpisode>[];
        final urls = group['urls'] ?? group['url_list'];
        if (urls is List) {
          for (var idx = 0; idx < urls.length; idx++) {
            final u = urls[idx];
            if (u is! Map) continue;
            final epName = (u['name'] ?? u['title'] ?? u['key'] ?? '')
                .toString()
                .trim();
            final rawUrl = (u['url'] ?? u['play_url'] ?? '').toString().trim();
            if (rawUrl.isEmpty) continue;
            final epParseApi = (u['parse_api_url'] ?? u['parse_api'] ?? '')
                .toString()
                .trim();
            final effParse = epParseApi.isNotEmpty ? epParseApi : lineParseApi;
            final epToken = (u['token'] ?? '').toString().trim();
            final effToken = epToken.isNotEmpty ? epToken : lineToken;
            final epNid = (u['nid'] ?? u['index'] ?? '${idx + 1}')
                .toString()
                .trim();
            final finalEpUrl = (_isDirectMediaStreamUrl(rawUrl) &&
                    effParse.isEmpty &&
                    effToken.isEmpty)
                ? rawUrl
                : _buildAppGetPlayScheme(
                    url: rawUrl,
                    parseApi: effParse,
                    token: effToken,
                    flag: lineFlag,
                    nid: epNid,
                    vid: vid,
                  );
            episodes.add(CmsEpisode(
              name: epName.isEmpty ? '第${idx + 1}集' : epName,
              url: finalEpUrl,
            ));
          }
        } else if (group['url'] is String && (group['url'] as String).isNotEmpty) {
          final segs = (group['url'] as String).split('#');
          for (var idx = 0; idx < segs.length; idx++) {
            final pair = segs[idx].split(r'$');
            if (pair.length < 2) continue;
            final epName = pair[0].trim();
            final epRaw = pair[1].trim();
            if (epRaw.isEmpty) continue;
            final finalEpUrl =
                (_isDirectMediaStreamUrl(epRaw) && lineParseApi.isEmpty)
                    ? epRaw
                    : _buildAppGetPlayScheme(
                        url: epRaw,
                        parseApi: lineParseApi,
                        token: lineToken,
                        flag: lineFlag,
                        nid: '${idx + 1}',
                        vid: vid,
                      );
            episodes.add(CmsEpisode(
              name: epName.isEmpty ? '第${idx + 1}集' : epName,
              url: finalEpUrl,
            ));
          }
        }
        if (episodes.isNotEmpty) {
          lines.add(CmsLine(name: lineName, episodes: episodes));
        }
      }
    }
    return lines;
  }

  static Future<CmsVideo> _appDetail(
    CmsSite site,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final configs = await _loadAppConfigs(site, fetchText);
    final cfg = configs.first;
    final proto = _inferCachedAppProto(site, cfg);
    if (proto == 'html') {
      return _htmlVodDetail(site.copyWith(ext: cfg.origin), fallback, fetchText);
    }

    String raw = '';
    if (proto == 'getapp' || proto == 'qiji') {
      final prefix = _appGetPrefixForProto(proto);
      try {
        raw = await _sendAppGetRequest(
          '${cfg.origin}/$prefix/vodDetail',
          {'vod_id': fallback.id},
          site,
          cfg,
          fetchText,
          postForm: postForm,
        );
      } catch (_) {
        raw = await _sendAppGetRequest(
          '${cfg.origin}/$prefix/vodDetail2',
          {'vod_id': fallback.id},
          site,
          cfg,
          fetchText,
          postForm: postForm,
        );
      }
    } else if (proto == 'app3q') {
      final uri = _appUri(
        '${cfg.origin}/api.php/web/vod/get_detail',
        {'vod_id': fallback.id},
      );
      raw = await fetchText(
        uri.toString(),
        headers: _buildAppGetHeaders(site, cfg, signed: false),
      );
    } else if (proto == 'v1vod') {
      final uri =
          _appUri(cfg.baseUrl, {'vod_id': fallback.id}, subPath: 'detail');
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    } else if (proto == 'appv2') {
      final appBase = cfg.baseUrl.toLowerCase().contains('api.php') ||
              cfg.baseUrl.toLowerCase().contains('xgapp.php')
          ? cfg.baseUrl
          : '${cfg.origin}/api.php/app';
      final uri =
          _appUri(appBase, {'id': fallback.id}, subPath: 'video_detail');
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    } else {
      final uri = _appUri(cfg.baseUrl, {'ac': 'detail', 'ids': fallback.id});
      raw = await fetchText(uri.toString(), headers: cfg.headers);
    }

    final unwrapped =
        _unwrapAppPayload(raw, dataKey: cfg.dataKey, dataIv: cfg.dataIv);
    List<CmsLine> appGetLines = const [];
    try {
      final decoded = jsonDecode(CmsParser.stripJsonComments(unwrapped));
      if (decoded is Map) {
        final data = decoded['data'] is Map ? decoded['data'] as Map : decoded;
        final vod = data['vod'] is Map
            ? data['vod'] as Map
            : (data['vod_info'] is Map ? data['vod_info'] as Map : data);
        if (proto == 'getapp' || proto == 'qiji' || proto == 'app3q') {
          appGetLines = _parseAppGetPlayLines(data, vod, cfg, fallback.id);
        }
      }
    } catch (_) {}

    var listing = CmsParser.parseListing(unwrapped);
    if (listing.videos.isEmpty) {
      try {
        final decoded = jsonDecode(CmsParser.stripJsonComments(unwrapped));
        final data = decoded is Map
            ? (decoded['data'] is Map ? decoded['data'] as Map : decoded)
            : null;
        if (data is Map && (data['vod'] is Map || data['vod_info'] is Map)) {
          final vod = Map<String, dynamic>.from(
            (data['vod'] ?? data['vod_info']) as Map,
          );
          if (data['vod_play_list'] != null && vod['vod_play_list'] == null) {
            vod['vod_play_list'] = data['vod_play_list'];
          }
          listing = CmsParser.parseListing(jsonEncode({'list': [vod]}));
        }
      } catch (_) {}
    }
    if (listing.videos.isEmpty && appGetLines.isEmpty) return fallback;
    final v = listing.videos.isNotEmpty ? listing.videos.first : fallback;
    final effectiveLines = appGetLines.isNotEmpty
        ? appGetLines
        : (v.lines.isNotEmpty ? v.lines : fallback.lines);
    return CmsVideo(
      id: v.id.isEmpty ? fallback.id : v.id,
      title: v.title.isEmpty ? fallback.title : v.title,
      poster: CmsParser.isBrokenPosterUrl(v.poster) ? fallback.poster : v.poster,
      remarks: v.remarks.isEmpty ? fallback.remarks : v.remarks,
      year: v.year.isEmpty ? fallback.year : v.year,
      area: v.area.isEmpty ? fallback.area : v.area,
      actor: v.actor.isEmpty ? fallback.actor : v.actor,
      description: v.description.isEmpty ? fallback.description : v.description,
      tag: v.tag.isEmpty ? fallback.tag : v.tag,
      doubanScore: v.doubanScore ?? fallback.doubanScore,
      rtScore: v.rtScore ?? fallback.rtScore,
      lines: effectiveLines,
    );
  }

  static ({String url, Map<String, String> headers})? _extractStreamFromPlayObj(
    Map obj,
    Map<String, String> baseHeaders,
  ) {
    final mergedHeaders = <String, String>{...baseHeaders};
    void absorbHeaders(Object? raw) {
      if (raw is Map) {
        raw.forEach((k, v) {
          if (k != null && v != null && v.toString().trim().isNotEmpty) {
            mergedHeaders[k.toString()] = v.toString().trim();
          }
        });
      } else if (raw is String && raw.trim().startsWith('{')) {
        try {
          final decoded = jsonDecode(raw.trim());
          if (decoded is Map) absorbHeaders(decoded);
        } catch (_) {}
      }
    }

    absorbHeaders(obj['header'] ?? obj['headers']);
    if (obj['data'] is Map) {
      final nested = _extractStreamFromPlayObj(obj['data'] as Map, mergedHeaders);
      if (nested != null) return nested;
    }
    final nestedJson = obj['json'];
    if (nestedJson is Map) {
      final nested = _extractStreamFromPlayObj(nestedJson, mergedHeaders);
      if (nested != null) return nested;
    } else if (nestedJson is String && nestedJson.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(nestedJson.trim());
        if (decoded is Map) {
          final nested = _extractStreamFromPlayObj(decoded, mergedHeaders);
          if (nested != null) return nested;
        }
      } catch (_) {}
    }
    for (final k in const ['url', 'play_url', 'playUrl', 'stream_url', 'src']) {
      final candidate = (obj[k] ?? '').toString().trim();
      final lower = candidate.toLowerCase();
      if (lower.startsWith('http://') || lower.startsWith('https://')) {
        return (url: candidate, headers: mergedHeaders);
      }
    }
    return null;
  }

  static Future<CmsEpisode> _appResolvePlayback(
    CmsSite site,
    CmsEpisode episode,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    try {
      final configs = await _loadAppConfigs(site, fetchText);
      final cfg = configs.first;
      final proto = _inferCachedAppProto(site, cfg);
      final trimmed = episode.url.trim();
      var rawTargetUrl = trimmed;
      var parseApi = cfg.parseUrl;
      var token = cfg.token;
      var flag = '';
      var nid = '';
      if (trimmed.toLowerCase().startsWith('mmappget://play?')) {
        final q = Uri.parse(trimmed).queryParameters;
        rawTargetUrl = (q['url'] ?? '').trim();
        if ((q['parse_api'] ?? '').trim().isNotEmpty) {
          parseApi = q['parse_api']!.trim();
        }
        if ((q['token'] ?? '').trim().isNotEmpty) {
          token = q['token']!.trim();
        }
        flag = (q['flag'] ?? '').trim();
        nid = (q['nid'] ?? '').trim();
      }
      if (rawTargetUrl.isEmpty) return episode;

      final playHeaders = <String, String>{
        'User-Agent': _okHttpUa,
        ...cfg.headers,
        ...episode.headers,
      };
      if (_isDirectMediaStreamUrl(rawTargetUrl) &&
          parseApi.isEmpty &&
          token.isEmpty) {
        return CmsEpisode(
          name: episode.name,
          url: rawTargetUrl,
          headers: playHeaders,
        );
      }

      if (proto == 'app3q') {
        final uri = _appUri('${cfg.origin}/api.php/web/vod/get_show', {
          'url': rawTargetUrl,
          if (flag.isNotEmpty) 'from': flag,
          if (token.isNotEmpty) 'token': token,
          if (nid.isNotEmpty) 'nid': nid,
        });
        try {
          final raw = await fetchText(
            uri.toString(),
            headers: _buildAppGetHeaders(site, cfg, signed: false),
          );
          final unwrapped = _unwrapAppPayload(
            raw,
            dataKey: cfg.dataKey,
            dataIv: cfg.dataIv,
          );
          final decoded = jsonDecode(CmsParser.stripJsonComments(unwrapped));
          if (decoded is Map) {
            final extracted = _extractStreamFromPlayObj(decoded, playHeaders);
            if (extracted != null) {
              return CmsEpisode(
                name: episode.name,
                url: extracted.url,
                headers: extracted.headers,
              );
            }
          }
        } catch (_) {}
      } else if (proto == 'getapp' || proto == 'qiji') {
        final prefix = _appGetPrefixForProto(proto);
        final endpoint = '${cfg.origin}/$prefix/vodParse';
        final encryptedUrl = cfg.dataKey.isNotEmpty
            ? (_aesCbcEncryptBase64(
                  rawTargetUrl,
                  key: cfg.dataKey,
                  iv: cfg.dataIv,
                ) ??
                rawTargetUrl)
            : rawTargetUrl;
        for (final candidateUrl in {encryptedUrl, rawTargetUrl}) {
          try {
            final raw = await _sendAppGetRequest(
              endpoint,
              {
                'parse_api': parseApi,
                'url': candidateUrl,
                'token': token,
              },
              site,
              cfg,
              fetchText,
              postForm: postForm,
            );
            final unwrapped = _unwrapAppPayload(
              raw,
              dataKey: cfg.dataKey,
              dataIv: cfg.dataIv,
            );
            final decoded = jsonDecode(CmsParser.stripJsonComments(unwrapped));
            if (decoded is Map) {
              final extracted = _extractStreamFromPlayObj(decoded, playHeaders);
              if (extracted != null) {
                return CmsEpisode(
                  name: episode.name,
                  url: extracted.url,
                  headers: extracted.headers,
                );
              }
            }
          } catch (_) {}
        }
      }

      if (parseApi.startsWith('http://') || parseApi.startsWith('https://')) {
        final target = '$parseApi${Uri.encodeComponent(rawTargetUrl)}';
        final raw = await fetchText(target, headers: playHeaders);
        final unwrapped = _unwrapAppPayload(
          raw,
          dataKey: cfg.dataKey,
          dataIv: cfg.dataIv,
        );
        final decoded = jsonDecode(CmsParser.stripJsonComments(unwrapped));
        if (decoded is Map) {
          final extracted = _extractStreamFromPlayObj(decoded, playHeaders);
          if (extracted != null) {
            return CmsEpisode(
              name: episode.name,
              url: extracted.url,
              headers: extracted.headers,
            );
          }
        }
      }

      if (rawTargetUrl.startsWith('http://') ||
          rawTargetUrl.startsWith('https://')) {
        return CmsEpisode(
          name: episode.name,
          url: rawTargetUrl,
          headers: playHeaders,
        );
      }
    } catch (_) {}
    return episode;
  }

  // ===========================================================================
  // 5. Jar-less HTTP T4 (`csp_T4*` with URL ext and no JAR)
  // ===========================================================================

  static Future<(List<CmsCategory>, CmsListing)> _t4Home(
    CmsSite site,
    CspHttpTextFetcher fetchText,
  ) async {
    final base = _extractHttpUrlFromExt(site.ext);
    if (base.isEmpty) throw const FormatException('T4 站点缺少接口地址');
    final raw = await fetchText(
      _appUri(base, {'filter': 'true'}).toString(),
      headers: site.headers,
    );
    final cats = CmsParser.parseCategories(raw);
    var listing = CmsParser.parseListing(raw);
    if (listing.videos.isEmpty && cats.isNotEmpty) {
      listing = await _t4Category(site, cats.first.id, 1, fetchText);
    }
    return (cats, listing);
  }

  static Future<CmsListing> _t4Category(
    CmsSite site,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText, {
    CmsFilter? filter,
  }) async {
    final base = _extractHttpUrlFromExt(site.ext);
    if (base.isEmpty) return const CmsListing();
    final filters = <String, String>{
      if (filter != null &&
          filter.genreLabel.isNotEmpty &&
          filter.genreLabel != '全部')
        'class': filter.genreLabel,
      if (filter != null && filter.area.isNotEmpty && filter.area != '全部')
        'area': filter.area,
      if (filter != null && filter.year.isNotEmpty && filter.year != '全部')
        'year': filter.year,
    };
    final raw = await fetchText(
      _appUri(base, {
        'ac': 'detail',
        't': categoryId,
        'pg': '${page < 1 ? 1 : page}',
        if (filters.isNotEmpty)
          'ext': base64Url.encode(utf8.encode(jsonEncode(filters))),
      }).toString(),
      headers: site.headers,
    );
    return CmsParser.parseListing(raw);
  }

  static Future<CmsListing> _t4Search(
    CmsSite site,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final base = _extractHttpUrlFromExt(site.ext);
    if (base.isEmpty) return const CmsListing();
    final raw = await fetchText(
      _appUri(base, {
        'wd': keyword,
        'quick': 'false',
        'pg': '${page < 1 ? 1 : page}',
      }).toString(),
      headers: site.headers,
    );
    return CmsParser.parseListing(raw);
  }

  static Future<CmsVideo> _t4Detail(
    CmsSite site,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText,
  ) async {
    final base = _extractHttpUrlFromExt(site.ext);
    if (base.isEmpty) return fallback;
    final raw = await fetchText(
      _appUri(base, {'ac': 'detail', 'ids': fallback.id}).toString(),
      headers: site.headers,
    );
    final listing = CmsParser.parseListing(raw);
    if (listing.videos.isEmpty) return fallback;
    final v = listing.videos.first;
    final wrappedLines = <CmsLine>[
      for (final line in v.lines)
        CmsLine(
          name: line.name,
          episodes: [
            for (final ep in line.episodes)
              ep.isDirectPlayable || ep.url.startsWith('mmshare://')
                  ? ep
                  : CmsEpisode(
                      name: ep.name,
                      url: Uri(
                        scheme: 'mmt4rule',
                        host: 'play',
                        queryParameters: {'flag': line.name, 'id': ep.url},
                      ).toString(),
                      headers: ep.headers,
                    ),
          ],
        ),
    ];
    return CmsVideo(
      id: v.id.isEmpty ? fallback.id : v.id,
      title: v.title.isEmpty ? fallback.title : v.title,
      poster: CmsParser.isBrokenPosterUrl(v.poster) ? fallback.poster : v.poster,
      remarks: v.remarks.isEmpty ? fallback.remarks : v.remarks,
      year: v.year.isEmpty ? fallback.year : v.year,
      area: v.area.isEmpty ? fallback.area : v.area,
      actor: v.actor.isEmpty ? fallback.actor : v.actor,
      description: v.description.isEmpty ? fallback.description : v.description,
      tag: v.tag.isEmpty ? fallback.tag : v.tag,
      lines: wrappedLines.isEmpty ? fallback.lines : wrappedLines,
    );
  }

  static Future<CmsEpisode> _t4ResolvePlay(
    CmsSite site,
    CmsEpisode episode,
    CspHttpTextFetcher fetchText,
  ) async {
    final base = _extractHttpUrlFromExt(site.ext);
    if (base.isEmpty) return episode;
    final params = Uri.parse(episode.url).queryParameters;
    final raw = await fetchText(
      _appUri(base, {
        'play': params['id'] ?? '',
        'flag': params['flag'] ?? '',
      }).toString(),
      headers: site.headers,
    );
    final decoded = jsonDecode(CmsParser.stripJsonComments(raw));
    if (decoded is Map) {
      final url = (decoded['url'] ?? '').toString().trim();
      if (url.isNotEmpty) {
        final hdrs = <String, String>{...site.headers};
        if (decoded['header'] is Map) {
          (decoded['header'] as Map).forEach((k, v) {
            if (k != null && v != null) hdrs[k.toString()] = v.toString();
          });
        }
        return CmsEpisode(name: episode.name, url: url, headers: hdrs);
      }
    }
    return episode;
  }

  // ===========================================================================
  // 6. Configured AList / WebDAV Engine (`csp_Alist*`, `csp_WebDAV*`)
  // ===========================================================================

  static Future<(List<CmsCategory>, CmsListing)> _alistHome(
    CmsSite site,
    CspHttpTextFetcher fetchText,
  ) async {
    final drives = _extractAlistDrivesFromExt(site.ext);
    if (drives.isEmpty) {
      throw const FormatException('请先配置 AList / WebDAV 服务器地址');
    }
    final cats = [
      for (final d in drives) CmsCategory(id: d.server, name: d.name),
    ];
    final listing = await _alistCategory(site, cats.first.id, 1, fetchText);
    return (cats, listing);
  }

  static Future<CmsListing> _alistCategory(
    CmsSite site,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final server = _normalizeUrlToken(categoryId);
    if (server.isEmpty) return const CmsListing();
    final target = _appUri(server, {'path': '/', 'page': '$page'},
        subPath: 'api/fs/list');
    try {
      final raw = await fetchText(target.toString(), headers: site.headers);
      if (raw.trimLeft().startsWith('{')) {
        final decoded = jsonDecode(CmsParser.stripJsonComments(raw));
        final content = decoded is Map && decoded['data'] is Map
            ? (decoded['data'] as Map)['content']
            : null;
        if (content is List) {
          final videos = <CmsVideo>[];
          for (final item in content.whereType<Map>()) {
            final name = (item['name'] ?? '').toString().trim();
            if (name.isEmpty) continue;
            final rawUrl = (item['raw_url'] ?? '').toString().trim();
            final isDir = item['is_dir'] == true;
            if (isDir) continue;
            final fullUrl = rawUrl.isNotEmpty
                ? rawUrl
                : _appUri(server, {}, subPath: 'd/${Uri.encodeComponent(name)}')
                    .toString();
            videos.add(CmsVideo(
              id: fullUrl,
              title: name,
              poster: (item['thumb'] ?? '').toString().trim(),
              lines: [
                CmsLine(
                  name: '直连',
                  episodes: [
                    CmsEpisode(name: name, url: fullUrl, headers: site.headers),
                  ],
                ),
              ],
            ));
          }
          return CmsListing(page: page, pageCount: 1, videos: videos);
        }
      }
    } catch (_) {}
    return const CmsListing();
  }

  static Future<CmsListing> _alistSearch(
    CmsSite site,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final drives = _extractAlistDrivesFromExt(site.ext);
    if (drives.isEmpty) return const CmsListing();
    final listing = await _alistCategory(site, drives.first.server, 1, fetchText);
    final kw = keyword.toLowerCase();
    return CmsListing(
      page: 1,
      pageCount: 1,
      videos: listing.videos
          .where((v) => v.title.toLowerCase().contains(kw))
          .toList(growable: false),
    );
  }

  static Future<CmsVideo> _alistDetail(
    CmsSite site,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText,
  ) async {
    if (fallback.lines.isNotEmpty) return fallback;
    if (fallback.id.startsWith('http://') || fallback.id.startsWith('https://')) {
      return CmsVideo(
        id: fallback.id,
        title: fallback.title,
        poster: fallback.poster,
        lines: [
          CmsLine(
            name: '直连',
            episodes: [
              CmsEpisode(
                name: fallback.title.isEmpty ? '正片' : fallback.title,
                url: fallback.id,
                headers: site.headers,
              ),
            ],
          ),
        ],
      );
    }
    return fallback;
  }

  // ===========================================================================
  // 7. Generic MacCMS HTML VOD Fallback (jar-less Guard VOD & adaptive HTML)
  // ===========================================================================

  static List<String> _extractHtmlOrigins(CmsSite site) {
    final origins = <String>[];
    final seen = <String>{};
    void add(String raw) {
      final norm = _normalizeUrlToken(raw.split(RegExp(r'\||\$\$\$|\$|\s')).first);
      if (norm.isEmpty) return;
      final path = (Uri.tryParse(norm)?.path ?? '').toLowerCase();
      if (path.endsWith('.jar') || path.endsWith('.js') || path.endsWith('.py')) {
        return;
      }
      if (seen.add(norm)) origins.add(norm);
    }

    final map = _tryDecodeJsonExtObject(site.ext);
    if (map != null) {
      for (final k in const [
        'url',
        'urls',
        'siteUrl',
        'siteUrls',
        'site_url',
        'site_urls',
        'site',
        'sites',
        'host',
        'hosts',
        'domain',
        'domains',
        'homeUrl',
        'baseUrl',
        'api',
      ]) {
        final v = map[k];
        if (v is String) {
          add(v);
        } else if (v is List) {
          for (final item in v) {
            if (item is String) add(item);
          }
        }
      }
    }
    final primary = _extractHttpUrlFromExt(site.ext);
    if (primary.isNotEmpty) add(primary);
    return origins;
  }

  static Map<String, String> _browserHtmlHeaders(CmsSite site, String origin) {
    final cleanOrigin = _cleanOriginUrl(origin);
    final headers = <String, String>{
      'User-Agent': _desktopUa,
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      ...site.headers,
    };
    if (cleanOrigin.startsWith('http') &&
        !headers.keys.any((k) => k.toLowerCase() == 'referer')) {
      headers['Referer'] = '$cleanOrigin/';
    }
    return headers;
  }

  static Future<(List<CmsCategory>, CmsListing)> _htmlVodHome(
    CmsSite site,
    CspHttpTextFetcher fetchText, {
    String? prefetchedHtml,
  }) async {
    final origins = _extractHtmlOrigins(site);
    if (origins.isEmpty) throw const FormatException('站点缺少地址配置');
    Object? lastError;
    for (var i = 0; i < origins.length && i < 4; i++) {
      final origin = origins[i];
      final headers = _browserHtmlHeaders(site, origin);
      try {
        final raw = (i == 0 && prefetchedHtml != null)
            ? prefetchedHtml
            : await _fetchHtmlWithUaFallback(
                origin,
                fetchText,
                headers: headers,
              );
        _checkChallenge(raw);
        if (raw.trimLeft().startsWith('{')) {
          return _parseAppHomeJson(raw);
        }
        final doc = html_parser.parse(raw);
        final cats = <CmsCategory>[];
        final seenCat = <String>{};
        for (final a in doc.querySelectorAll('a[href]')) {
          final href = (a.attributes['href'] ?? '').trim();
          final m = RegExp(
            r'/(?:vodtype|vodshow|type|show|vod/type/id)/(\d+)',
          ).firstMatch(href);
          if (m != null) {
            final id = m.group(1)!;
            final name = a.text.trim();
            if (name.isNotEmpty && name.length <= 16 && seenCat.add(id)) {
              cats.add(CmsCategory(id: id, name: name));
            }
          }
        }
        final videos = _parseGenericHtmlCards(doc, origin);
        if (videos.isNotEmpty || cats.isNotEmpty || i == origins.length - 1) {
          return (
            cats.isEmpty
                ? const [
                    CmsCategory(id: '1', name: '电影'),
                    CmsCategory(id: '2', name: '剧集'),
                    CmsCategory(id: '3', name: '综艺'),
                    CmsCategory(id: '4', name: '动漫'),
                  ]
                : cats,
            CmsListing(
              page: 1,
              pageCount: videos.isEmpty ? 1 : 2,
              videos: videos,
            ),
          );
        }
      } on FormatException {
        rethrow;
      } catch (e) {
        lastError = e;
      }
    }
    if (lastError != null) throw lastError;
    throw const FormatException('HTML 源站首页加载失败');
  }

  static List<CmsVideo> _parseGenericHtmlCards(dom.Document doc, String origin) {
    final out = <CmsVideo>[];
    final seen = <String>{};
    for (final a in doc.querySelectorAll('a[href]')) {
      final href = (a.attributes['href'] ?? '').trim();
      if (!RegExp(r'/(?:voddetail|vod/detail|detail|movie|subject|video)[/\-]')
          .hasMatch(href)) {
        continue;
      }
      final id = _resolveHref(origin, href);
      if (!seen.add(id)) continue;
      final img = a.querySelector('img') ?? a.parent?.querySelector('img');
      final title = _stripHtml(
        (a.attributes['title'] ?? img?.attributes['alt'] ?? a.text).trim(),
      );
      if (title.isEmpty) continue;
      final pic = _safePic(
        origin,
        img?.attributes['data-original'] ??
            img?.attributes['data-src'] ??
            img?.attributes['src'] ??
            '',
      );
      out.add(CmsVideo(id: id, title: title, poster: pic));
    }
    return out;
  }

  static Future<CmsListing> _htmlVodCategory(
    CmsSite site,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _extractHttpUrlFromExt(site.ext);
    if (origin.isEmpty) return const CmsListing();
    final headers = _browserHtmlHeaders(site, origin);
    final candidates = <String>[
      _resolveHref(origin, '/vodtype/$categoryId-$page.html'),
      _resolveHref(origin, '/vodshow/$categoryId--------$page---.html'),
      _resolveHref(origin, '/index.php/vod/type/id/$categoryId/page/$page.html'),
      _resolveHref(origin, '/show/$categoryId--------$page---.html'),
      _resolveHref(origin, '/list/$categoryId-$page.html'),
    ];
    for (final url in candidates) {
      try {
        final raw = await _fetchHtmlWithUaFallback(
          url,
          fetchText,
          headers: headers,
        );
        _checkChallenge(raw);
        if (raw.trimLeft().startsWith('{')) {
          final parsed = CmsParser.parseListing(raw);
          if (parsed.videos.isNotEmpty) return parsed;
          continue;
        }
        final videos = _parseGenericHtmlCards(html_parser.parse(raw), origin);
        if (videos.isNotEmpty) {
          return CmsListing(
            page: page,
            pageCount: page + 1,
            videos: videos,
          );
        }
      } on FormatException {
        rethrow;
      } catch (_) {}
    }
    return CmsListing(page: page, pageCount: page, videos: const []);
  }

  static List<CmsVideo> _parseMacCmsAjaxSuggest(String raw, String origin) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{')) return const [];
    try {
      final decoded = jsonDecode(CmsParser.stripJsonComments(trimmed));
      if (decoded is Map && decoded['list'] is List) {
        final out = <CmsVideo>[];
        for (final item in (decoded['list'] as List).whereType<Map>()) {
          final idVal = (item['id'] ?? item['vod_id'] ?? '').toString().trim();
          final name = (item['name'] ?? item['vod_name'] ?? '').toString().trim();
          if (idVal.isEmpty || name.isEmpty) continue;
          final detailHref = idVal.startsWith('http') || idVal.startsWith('/')
              ? _resolveHref(origin, idVal)
              : _resolveHref(origin, '/voddetail/$idVal.html');
          final pic = _safePic(
            origin,
            (item['pic'] ?? item['vod_pic'] ?? '').toString(),
          );
          out.add(CmsVideo(id: detailHref, title: name, poster: pic));
        }
        return out;
      }
    } catch (_) {}
    return const [];
  }

  static Future<CmsListing> _htmlVodSearch(
    CmsSite site,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _extractHttpUrlFromExt(site.ext);
    if (origin.isEmpty) return const CmsListing();
    final headers = _browserHtmlHeaders(site, origin);
    final encoded = Uri.encodeQueryComponent(keyword);
    // Try fast MacCMS v10 AJAX JSON suggest on page 1 first.
    if (page <= 1) {
      try {
        final suggestUrl =
            _resolveHref(origin, '/index.php/ajax/suggest?mid=1&wd=$encoded');
        final rawSuggest = await _fetchHtmlWithUaFallback(
          suggestUrl,
          fetchText,
          headers: headers,
        );
        final suggestVideos = _parseMacCmsAjaxSuggest(rawSuggest, origin);
        if (suggestVideos.isNotEmpty) {
          return CmsListing(page: 1, pageCount: 1, videos: suggestVideos);
        }
      } catch (_) {}
    }
    final candidates = <String>[
      _resolveHref(origin, '/vodsearch/-------------.html?wd=$encoded'),
      _resolveHref(origin, '/vodsearch/$encoded----------$page---.html'),
      _resolveHref(origin, '/index.php/vod/search.html?wd=$encoded&page=$page'),
      _resolveHref(origin, '/search?wd=$encoded&page=$page'),
    ];
    for (final url in candidates) {
      try {
        final raw = await _fetchHtmlWithUaFallback(
          url,
          fetchText,
          headers: headers,
        );
        _checkChallenge(raw);
        if (raw.trimLeft().startsWith('{')) {
          final parsed = CmsParser.parseListing(raw);
          if (parsed.videos.isNotEmpty) return parsed;
          continue;
        }
        final videos = _parseGenericHtmlCards(html_parser.parse(raw), origin);
        if (videos.isNotEmpty) {
          return CmsListing(page: page, pageCount: 1, videos: videos);
        }
      } on FormatException {
        rethrow;
      } catch (_) {}
    }
    return CmsListing(page: page, pageCount: 1, videos: const []);
  }

  static Future<CmsVideo> _htmlVodDetail(
    CmsSite site,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText,
  ) async {
    final origin = _extractHttpUrlFromExt(site.ext);
    final detailUrl = _resolveHref(origin, fallback.id);
    if (!detailUrl.startsWith('http')) return fallback;
    final headers = _browserHtmlHeaders(site, origin);
    final raw = await _fetchHtmlWithUaFallback(
      detailUrl,
      fetchText,
      headers: headers,
    );
    _checkChallenge(raw);
    if (raw.trimLeft().startsWith('{')) {
      final list = CmsParser.parseListing(raw);
      return list.videos.isEmpty ? fallback : list.videos.first;
    }
    final doc = html_parser.parse(raw);
    final playLists = doc.querySelectorAll(
      '.module-play-list, .stui-content__playlist, .myui-content__list, '
      '.hl-plays-list, .play-list, .playlist, .vod-play-list, #playlist',
    );
    final lines = <CmsLine>[];
    for (var i = 0; i < playLists.length; i++) {
      final eps = <CmsEpisode>[];
      for (final a in playLists[i].querySelectorAll('a[href]')) {
        final href = (a.attributes['href'] ?? '').trim();
        if (href.isEmpty || href.startsWith('javascript:')) continue;
        final name = a.text.trim();
        eps.add(CmsEpisode(
          name: name.isEmpty ? '第${eps.length + 1}集' : name,
          url: _resolveHref(origin, href),
          headers: headers,
        ));
      }
      if (eps.isNotEmpty) {
        lines.add(CmsLine(name: '线路 ${i + 1}', episodes: eps));
      }
    }
    if (lines.isEmpty) {
      final loosePlayEps = <CmsEpisode>[];
      final seenPlay = <String>{};
      for (final a in doc.querySelectorAll('a[href]')) {
        final href = (a.attributes['href'] ?? '').trim();
        if (!RegExp(r'/(?:vodplay|vod/play|play)[/\-]').hasMatch(href)) {
          continue;
        }
        final resolved = _resolveHref(origin, href);
        if (!seenPlay.add(resolved)) continue;
        final name = a.text.trim();
        loosePlayEps.add(CmsEpisode(
          name: name.isEmpty ? '第${loosePlayEps.length + 1}集' : name,
          url: resolved,
          headers: headers,
        ));
      }
      if (loosePlayEps.isNotEmpty) {
        lines.add(CmsLine(name: '在线播放', episodes: loosePlayEps));
      }
    }
    // Check inline `player_aaaa` or direct `.m3u8`/`.mp4` stream right on detail page.
    if (lines.isEmpty) {
      final directMedia = _extractPlayerMediaUrl(raw, origin);
      if (directMedia.isNotEmpty) {
        lines.add(CmsLine(
          name: '直连线路',
          episodes: [
            CmsEpisode(
              name: fallback.title.isEmpty ? '正片' : fallback.title,
              url: directMedia,
              headers: headers,
            ),
          ],
        ));
      }
    }
    // Also extract any of the 10 supported cloud drive share links embedded on the page.
    final detailUri = Uri.tryParse(detailUrl) ?? Uri.parse(origin);
    final shareParsed = WoggNetdiskAdapter.parseDetail(raw, detailUri, fallback);
    if (shareParsed.lines.isNotEmpty) {
      lines.addAll(shareParsed.lines);
    }
    return CmsVideo(
      id: fallback.id,
      title: fallback.title.isEmpty ? shareParsed.title : fallback.title,
      poster: fallback.poster.isEmpty ? shareParsed.poster : fallback.poster,
      remarks: fallback.remarks,
      year: fallback.year,
      area: fallback.area,
      actor: fallback.actor,
      description: fallback.description.isEmpty
          ? shareParsed.description
          : fallback.description,
      tag: fallback.tag,
      lines: lines.isEmpty ? fallback.lines : lines,
    );
  }

  // ===========================================================================
  // 8. Adaptive HTTP CSP Engine (remote JSON rules / T4 / MacCMS / App / HTML)
  // ===========================================================================

  static void _cacheAdaptiveMode(String key, String mode) {
    if (_adaptiveModeCache.length >= 64) {
      _adaptiveModeCache.remove(_adaptiveModeCache.keys.first);
    }
    _adaptiveModeCache[key] = mode;
  }

  static Future<({
    String mode,
    Map<String, dynamic>? rule,
    String? prefetchedRaw,
  })> _probeAdaptiveHttpCsp(
    CmsSite site,
    CspHttpTextFetcher fetchText,
  ) async {
    final key = _cacheKey(site);
    final cachedMode = _adaptiveModeCache[key];
    if (cachedMode != null) {
      return (mode: cachedMode, rule: _ruleCache[key], prefetchedRaw: null);
    }

    final url = _extractHttpUrlFromExt(site.ext);
    if (url.isEmpty) {
      throw const FormatException('站点缺少地址配置');
    }
    final lowerUrl = url.toLowerCase();
    final path = (Uri.tryParse(url)?.path ?? '').toLowerCase();
    final extMap = _tryDecodeJsonExtObject(site.ext);
    if (extMap != null &&
        (extMap.containsKey('dataKey') ||
            extMap.containsKey('dataIv') ||
            extMap.containsKey('aesKey') ||
            extMap.containsKey('data_key'))) {
      _cacheAdaptiveMode(key, 'app');
      return (mode: 'app', rule: null, prefetchedRaw: null);
    }
    if (lowerUrl.contains('/api.php/app') ||
        lowerUrl.contains('/xgapp.php') ||
        lowerUrl.contains('/api.php/v1.vod') ||
        lowerUrl.contains('/api.php/v2.vod') ||
        lowerUrl.contains('/getappapi') ||
        lowerUrl.contains('/qijiappapi') ||
        lowerUrl.contains('/api.php/web/')) {
      _cacheAdaptiveMode(key, 'app');
      return (mode: 'app', rule: null, prefetchedRaw: null);
    }
    if (lowerUrl.contains('/provide/vod')) {
      _cacheAdaptiveMode(key, 'app');
      return (mode: 'app', rule: null, prefetchedRaw: null);
    }

    final headers = _browserHtmlHeaders(site, url);
    final raw = await _fetchHtmlWithUaFallback(url, fetchText, headers: headers);
    _checkChallenge(raw);
    final trimmed = raw.trimLeft();

    if (trimmed.startsWith('{') || path.endsWith('.json')) {
      try {
        final parsed = parseLenientJsonObject(raw);
        final ruleKind = _detectRuleKindFromMap(parsed);
        if (ruleKind == 'xbpq' || ruleKind == 'xyq' || ruleKind == 'xpath') {
          if (_ruleCache.length >= 64) {
            _ruleCache.remove(_ruleCache.keys.first);
          }
          _ruleCache[key] = parsed;
          _cacheAdaptiveMode(key, ruleKind!);
          return (mode: ruleKind, rule: parsed, prefetchedRaw: null);
        }
        if (ruleKind == 'app' ||
            (parsed['data'] is Map &&
                ((parsed['data'] as Map).containsKey('type_list') ||
                    (parsed['data'] as Map).containsKey('recommend_list')))) {
          _cacheAdaptiveMode(key, 'app');
          return (mode: 'app', rule: null, prefetchedRaw: raw);
        }
        if (parsed.containsKey('class') ||
            parsed.containsKey('list') ||
            parsed['data'] is List ||
            (parsed['data'] is Map &&
                (parsed['data'] as Map).containsKey('list'))) {
          _cacheAdaptiveMode(key, 't4');
          return (mode: 't4', rule: null, prefetchedRaw: raw);
        }
      } catch (_) {}
    }

    _cacheAdaptiveMode(key, 'html');
    return (mode: 'html', rule: null, prefetchedRaw: raw);
  }

  static Future<(List<CmsCategory>, CmsListing)> _dispatchAdaptiveHttpCspHome(
    CmsSite site,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final probed = await _probeAdaptiveHttpCsp(site, fetchText);
    switch (probed.mode) {
      case 'xbpq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xbpqHome(site, rule, fetchText);
      case 'xyq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xyqHome(site, rule, fetchText);
      case 'xpath':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xpathHome(site, rule, fetchText);
      case 'app':
        if (probed.prefetchedRaw != null) {
          final parsed = _parseAppHomeJson(probed.prefetchedRaw!);
          if (parsed.$1.isNotEmpty || parsed.$2.videos.isNotEmpty) {
            return parsed;
          }
        }
        return _appHome(site, fetchText, postForm: postForm);
      case 't4':
        if (probed.prefetchedRaw != null) {
          final cats = CmsParser.parseCategories(probed.prefetchedRaw!);
          var listing = CmsParser.parseListing(probed.prefetchedRaw!);
          if (listing.videos.isEmpty && cats.isNotEmpty) {
            listing = await _t4Category(site, cats.first.id, 1, fetchText);
          }
          if (cats.isNotEmpty || listing.videos.isNotEmpty) {
            return (cats, listing);
          }
        }
        return _t4Home(site, fetchText);
      default:
        return _htmlVodHome(
          site,
          fetchText,
          prefetchedHtml: probed.prefetchedRaw,
        );
    }
  }

  static Future<CmsListing> _dispatchAdaptiveHttpCspCategory(
    CmsSite site,
    String categoryId,
    int page,
    CspHttpTextFetcher fetchText, {
    CmsFilter? filter,
    CspHttpFormPoster? postForm,
  }) async {
    final probed = await _probeAdaptiveHttpCsp(site, fetchText);
    switch (probed.mode) {
      case 'xbpq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xbpqCategory(site, rule, categoryId, page, fetchText, filter: filter);
      case 'xyq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xyqCategory(site, rule, categoryId, page, fetchText, filter: filter);
      case 'xpath':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xpathCategory(site, rule, categoryId, page, fetchText);
      case 'app':
        return _appCategory(
          site,
          categoryId,
          page,
          fetchText,
          filter: filter,
          postForm: postForm,
        );
      case 't4':
        return _t4Category(site, categoryId, page, fetchText, filter: filter);
      default:
        return _htmlVodCategory(site, categoryId, page, fetchText);
    }
  }

  static Future<CmsListing> _dispatchAdaptiveHttpCspSearch(
    CmsSite site,
    String keyword,
    int page,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final probed = await _probeAdaptiveHttpCsp(site, fetchText);
    switch (probed.mode) {
      case 'xbpq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xbpqSearch(site, rule, keyword, page, fetchText);
      case 'xyq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xyqSearch(site, rule, keyword, page, fetchText);
      case 'xpath':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xpathSearch(site, rule, keyword, page, fetchText);
      case 'app':
        return _appSearch(site, keyword, page, fetchText, postForm: postForm);
      case 't4':
        return _t4Search(site, keyword, page, fetchText);
      default:
        return _htmlVodSearch(site, keyword, page, fetchText);
    }
  }

  static Future<CmsVideo> _dispatchAdaptiveHttpCspDetail(
    CmsSite site,
    CmsVideo fallback,
    CspHttpTextFetcher fetchText, {
    CspHttpFormPoster? postForm,
  }) async {
    final probed = await _probeAdaptiveHttpCsp(site, fetchText);
    switch (probed.mode) {
      case 'xbpq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xbpqDetail(site, rule, fallback, fetchText);
      case 'xyq':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xyqDetail(site, rule, fallback, fetchText);
      case 'xpath':
        final rule = probed.rule ?? await _loadRule(site, fetchText);
        return _xpathDetail(site, rule, fallback, fetchText);
      case 'app':
        return _appDetail(site, fallback, fetchText, postForm: postForm);
      case 't4':
        return _t4Detail(site, fallback, fetchText);
      default:
        return _htmlVodDetail(site, fallback, fetchText);
    }
  }
}

class _AppCandidateConfig {
  final String baseUrl;
  final String origin;
  final String dataKey;
  final String dataIv;
  final String parseUrl;
  final String token;
  final String flavor;
  final Map<String, String> headers;
  final bool isDomainPool;

  const _AppCandidateConfig({
    required this.baseUrl,
    required this.origin,
    this.dataKey = '',
    this.dataIv = '',
    this.parseUrl = '',
    this.token = '',
    this.flavor = '',
    this.headers = const {},
    this.isDomainPool = false,
  });

  _AppCandidateConfig withBaseUrl(String nextUrl) => _AppCandidateConfig(
        baseUrl: nextUrl,
        origin: CspRuleEngines._cleanAppApiRoot(nextUrl),
        dataKey: dataKey,
        dataIv: dataIv,
        parseUrl: parseUrl,
        token: token,
        flavor: flavor,
        headers: headers,
        isDomainPool: false,
      );
}

