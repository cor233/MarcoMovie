import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;

import 'cms_parser.dart';
import 'models.dart';

/// Classification of actionable read-only metadata extracted from a TVBox `.jar`.
enum JarSpiderKind {
  none,
  drpyRule,
  ruleJson,
  httpOrigin,
}

/// Read-only inspection summary for a single `csp_*` spider class inside a `.jar`.
class JarInspectionResult {
  final JarSpiderKind kind;
  final String spiderClassName;
  final String embeddedRule;
  final Map<String, dynamic>? ruleMap;
  final List<String> extractedUrls;
  final List<String> candidateDomains;
  final List<String> apiPaths;
  final List<String> aesKeys;
  final List<String> aesIvs;
  final List<String> userAgents;
  final Map<String, String> headers;
  final List<String> domainPoolUrls;
  final bool isNetdiskHint;
  final bool isAppApiHint;
  final String detectedRuleKind;
  final String appFlavorHint;
  final int dexCount;

  const JarInspectionResult({
    required this.kind,
    required this.spiderClassName,
    this.embeddedRule = '',
    this.ruleMap,
    this.extractedUrls = const [],
    this.candidateDomains = const [],
    this.apiPaths = const [],
    this.aesKeys = const [],
    this.aesIvs = const [],
    this.userAgents = const [],
    this.headers = const {},
    this.domainPoolUrls = const [],
    this.isNetdiskHint = false,
    this.isAppApiHint = false,
    this.detectedRuleKind = '',
    this.appFlavorHint = '',
    this.dexCount = 0,
  });

  static const JarInspectionResult empty = JarInspectionResult(
    kind: JarSpiderKind.none,
    spiderClassName: '',
  );

  bool get hasActionablePayload =>
      kind != JarSpiderKind.none &&
      (embeddedRule.isNotEmpty ||
          ruleMap != null ||
          extractedUrls.isNotEmpty ||
          candidateDomains.isNotEmpty ||
          domainPoolUrls.isNotEmpty);
}

/// Pure-Dart, strictly read-only `.jar` ZIP, `.guard` XOR wrapper, & multi-DEX
/// structural inspector.
///
/// **Security invariant:** NEVER executes Dalvik bytecode, Java classes, or
/// native `.so` binaries. Only parses ZIP/guard asset entries, DEX headers,
/// `string_ids`, `type_ids`, `proto_ids`, `field_ids`, `method_ids`,
/// `class_defs`, `static_values`, `fill-array-data` payloads, and
/// `const-string` / `const-string/jumbo` references as passive data so macOS
/// can natively dispatch rule-backed, AppGet/QiJi/App3Q, netdisk, or HTML
/// TVBox spiders.
class JarDexInspector {
  static const int maxJarBytes = 48 * 1024 * 1024;
  static const int maxDexBytes = 24 * 1024 * 1024;
  static const int maxUnpackedBytes = 96 * 1024 * 1024;
  static const int maxZipEntries = 16384;
  static const int maxCacheEntries = 128;
  static const int maxDexCacheEntries = 8;
  static const int _maxStringIds = 524288;
  static const int _maxTypeIds = 262144;
  static const int _maxClassDefs = 262144;
  static const int _maxSingleStringBytes = 256 * 1024;

  static final Map<String, JarInspectionResult> _resultCache = {};
  static final Map<String, _ParsedJarArchive> _archiveCache = {};

  /// APIs that must never be claimed by static JAR inspection (P2P/magnet,
  /// interactive captcha, forum-unlock, proprietary DRM/device-signature,
  /// Android `.so`-dependent families, self-hosted templates, local script
  /// sentinels, and test/placeholder sentinel names).
  static final RegExp _blockedJarApiPattern = RegExp(
    r'^csp_(?:'
    r'sixv|p2p|magnet|thunderbt|xunleibt|'
    r'music(?:guard|spider)?$|aidj|wexaiyueyue|ainewguanying|ainewlibvio|soaipansoo|aipan1me|'
    r'maiduidui|sportaifeiqiu|sssp|'
    r'manjuai|duanjuai|anime|book|childrenai|musicai|sportai|liveaibili|'
    r'emby|alist|webdav|diyvod|fakeai115|'
    r'mydrive|localscript\.|localrule\.|'
    r'unknown|unported|unsupported|testpending|customandroid'
    r')',
    caseSensitive: false,
  );

  static final RegExp _emptyExtExcludedPattern = RegExp(
    r'^csp_(?:pansou|xbpq|xyq|xyqhiker|xp|xpath(?:filter|mac|macfilter)?)(?:v?\d+|guard|spider)*$',
    caseSensitive: false,
  );

  static final RegExp _validSpiderApiPattern = RegExp(
    r'^csp_[a-zA-Z0-9_$]+$',
  );

  static const List<String> _apiPathMarkers = [
    '/api.php/',
    '/xgapp.php/',
    '/vodshow/',
    '/voddetail/',
    '/api/v1/',
    '/initv119',
    '/initv120',
    '/qijiappapi',
    '/getappapi',
    '/provide/vod',
    '/v1.vod',
    '/v2.vod',
    '/api.php/web/',
    '/search',
    '/pansou',
  ];

  static const List<String> _cryptoCueTokens = [
    'aes',
    'cbc',
    'pkcs',
    'secretkeyspec',
    'ivparameterspec',
    'initv119',
    'initv120',
    'qijiappapi',
    'getappapi',
    'datakey',
    'dataiv',
    'encrypt',
    'decrypt',
    'cipher',
  ];

  static const Set<String> _nonKeyNoiseWords = {
    'content-encoding',
    'accept-encoding',
    'x-requested-with',
    'application/json',
    'application/gzip',
    'content-language',
    'proxy-connection',
    'www-authenticate',
    'transfer-encoding',
    'java/lang/string',
    'java/lang/object',
    'androidx/core/os',
    'dalvik/system/dx',
    'android/os/build',
    '0123456789abcdef',
    'abcdef0123456789',
  };

  /// Parses `<url>[;md5;<32-hex>]` from [pluginReference].
  static ({String url, String? expectedMd5}) parseJarReference(
    String pluginReference,
  ) {
    final trimmed = pluginReference.trim();
    if (trimmed.isEmpty) return (url: '', expectedMd5: null);
    final marker = RegExp(';md5;', caseSensitive: false).firstMatch(trimmed);
    final rawUrl =
        (marker == null ? trimmed : trimmed.substring(0, marker.start)).trim();
    final md5Suffix =
        marker == null ? null : trimmed.substring(marker.end).trim();
    return (url: rawUrl, expectedMd5: md5Suffix);
  }

  /// True when [site] is an eligible `type: 3` `csp_*` spider carrying a valid
  /// HTTP(S) `.jar` `pluginReference` and is not in the blocked/sentinel set.
  static bool canInspectJarSite(CmsSite site) {
    if (site.type != 3 || site.isExtTooLarge) return false;
    final rawApi = site.api.trim();
    if (!_validSpiderApiPattern.hasMatch(rawApi)) return false;
    final lowerApi = rawApi.toLowerCase();
    if (_blockedJarApiPattern.hasMatch(lowerApi)) return false;
    if (site.ext.trim().isEmpty && _emptyExtExcludedPattern.hasMatch(lowerApi)) {
      return false;
    }
    final parsed = parseJarReference(site.pluginReference);
    if (parsed.url.isEmpty) return false;
    final uri = Uri.tryParse(parsed.url);
    if (uri == null ||
        !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
        uri.host.isEmpty) {
      return false;
    }
    return true;
  }

  /// Unwraps the byte-level XOR transform used by community `.guard` archives
  /// (`ftyshinidie.guard`, `wexshinidie.guard`, etc.) without executing code.
  static Uint8List unwrapGuardXor(Uint8List raw) {
    final out = Uint8List.fromList(raw);
    for (var i = 0; i < out.length; i++) {
      final b = out[i];
      if (b == 1 || b == 2 || b == 5 || b == 6) {
        out[i] = b ^ 7;
      }
    }
    return out;
  }

  static String _cacheKey(
    String jarUrl,
    String spiderApi, {
    String siteKey = '',
    String extHint = '',
  }) =>
      '${jarUrl.trim()}|${spiderApi.trim().toLowerCase()}|${siteKey.trim().toLowerCase()}|${extHint.trim().length <= 128 ? extHint.trim() : sha256.convert(utf8.encode(extHint.trim())).toString()}';

  static JarInspectionResult? getCached(
    String jarUrl,
    String spiderApi, {
    String siteKey = '',
    String extHint = '',
  }) {
    final key = _cacheKey(
      jarUrl,
      spiderApi,
      siteKey: siteKey,
      extHint: extHint,
    );
    final hit = _resultCache.remove(key);
    if (hit != null) {
      _resultCache[key] = hit; // Refresh LRU order.
    }
    return hit;
  }

  static void _putCache(
    String jarUrl,
    String spiderApi,
    JarInspectionResult result, {
    String siteKey = '',
    String extHint = '',
  }) {
    if (jarUrl.trim().isEmpty) return;
    final key = _cacheKey(
      jarUrl,
      spiderApi,
      siteKey: siteKey,
      extHint: extHint,
    );
    _resultCache.remove(key);
    if (_resultCache.length >= maxCacheEntries) {
      _resultCache.remove(_resultCache.keys.first);
    }
    _resultCache[key] = result;
  }

  @visibleForTesting
  static void clearCache() {
    _resultCache.clear();
    _archiveCache.clear();
  }

  /// Validates optional `;md5;` digest against [jarBytes], throwing
  /// [FormatException] on mismatch or malformed digest.
  static void verifyOptionalMd5(Uint8List jarBytes, String? expectedMd5) {
    if (expectedMd5 == null) return;
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(expectedMd5)) {
      throw const FormatException('插件摘要格式无效，请检查订阅中的完整地址');
    }
    if (md5.convert(jarBytes).toString() != expectedMd5.toLowerCase()) {
      throw const FormatException('插件摘要校验失败，请刷新原订阅后重试');
    }
  }

  /// Checks whether [expectedMd5] is syntactically valid (or null) and whether
  /// [jarBytes] matches it, without throwing on upstream in-place JAR drift.
  static bool matchesOptionalMd5(Uint8List jarBytes, String? expectedMd5) {
    if (expectedMd5 == null) return true;
    if (!RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(expectedMd5)) {
      throw const FormatException('插件摘要格式无效，请检查订阅中的完整地址');
    }
    return md5.convert(jarBytes).toString() == expectedMd5.toLowerCase();
  }

  /// Safely inspects `.jar` / `.guard` / raw `.dex` bytes in pure Dart
  /// (read-only ZIP + `.guard` XOR unwrap + multi-DEX structural & asset
  /// inspection) for the spider declared by [spiderApi].
  static JarInspectionResult inspectJarBytes(
    Uint8List jarBytes, {
    required String spiderApi,
    String jarUrl = '',
    String siteKey = '',
    String siteName = '',
    String extHint = '',
  }) {
    if (jarUrl.isNotEmpty) {
      final cached = getCached(
        jarUrl,
        spiderApi,
        siteKey: siteKey,
        extHint: extHint,
      );
      if (cached != null) return cached;
    }
    if (jarBytes.isEmpty || jarBytes.length > maxJarBytes) {
      throw const FormatException('插件包为空或超过 48 MB');
    }
    final rawClassName = spiderApi
        .trim()
        .replaceFirst(RegExp(r'^csp_', caseSensitive: false), '');
    if (rawClassName.isEmpty) return JarInspectionResult.empty;

    final jarDigest = sha256.convert(jarBytes).toString();
    var parsedArchive = _archiveCache.remove(jarDigest);
    if (parsedArchive == null) {
      parsedArchive = _parseJarArchive(jarBytes);
      if (_archiveCache.length >= maxDexCacheEntries) {
        _archiveCache.remove(_archiveCache.keys.first);
      }
    }
    _archiveCache[jarDigest] = parsedArchive;

    final candidateNames = _buildCandidateClassNames(
      rawClassName: rawClassName,
      siteKey: siteKey,
    );

    // 1. Scan embedded ZIP / unwrapped `.guard` assets (JSON rules / DRPY JS rules).
    final assetResult = _inspectAssets(
      parsedArchive.assets,
      candidateNames,
      rawClassName,
      siteKey: siteKey,
      siteName: siteName,
      extHint: extHint,
      dexCount: parsedArchive.dexFiles.length,
    );
    if (assetResult != null && assetResult.hasActionablePayload) {
      _putCache(
        jarUrl,
        spiderApi,
        assetResult,
        siteKey: siteKey,
        extHint: extHint,
      );
      return assetResult;
    }

    // 2. Scan parsed multi-DEX images (unwrapped `.guard` DEXes first, then outer classes*.dex).
    final dexResult = _inspectDexFiles(
      parsedArchive.dexFiles,
      candidateNames,
      rawClassName,
    );
    _putCache(
      jarUrl,
      spiderApi,
      dexResult,
      siteKey: siteKey,
      extHint: extHint,
    );
    return dexResult;
  }

  static List<String> _buildCandidateClassNames({
    required String rawClassName,
    String siteKey = '',
  }) {
    final out = <String>[];
    final seen = <String>{};
    void add(String name) {
      final clean = name.trim();
      if (clean.isEmpty) return;
      final lower = clean.toLowerCase();
      if (seen.add(lower)) out.add(lower);
    }

    final stemName = _stripSpiderSuffixes(rawClassName);
    add(rawClassName);
    add(stemName);
    if (stemName.isNotEmpty) {
      final lowerStem = stemName.toLowerCase();
      if (!lowerStem.startsWith('wex')) {
        add('wex$stemName');
        add('wexai$stemName');
        add('ainew$stemName');
      } else if (stemName.length > 3) {
        add(stemName.substring(3));
        if (lowerStem.startsWith('wexai') && stemName.length > 5) {
          add(stemName.substring(5));
        }
      }
      if (lowerStem.startsWith('ainew') && stemName.length > 5) {
        add(stemName.substring(5));
      }
    }
    final cleanKey = _stripSpiderSuffixes(
      siteKey.trim().replaceFirst(RegExp(r'^csp_', caseSensitive: false), ''),
    );
    if (cleanKey.isNotEmpty &&
        RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(cleanKey)) {
      add(cleanKey);
      add('wex$cleanKey');
    }
    return out;
  }

  static String _stripSpiderSuffixes(String name) {
    var s = name.trim();
    var prev = '';
    while (prev != s) {
      prev = s;
      s = s.replaceFirst(RegExp(r'(?:Guard|Spider)$', caseSensitive: false), '');
    }
    return s;
  }

  static bool _looksLikeDexMagic(Uint8List data) {
    return data.length >= 0x70 &&
        data[0] == 0x64 &&
        data[1] == 0x65 &&
        data[2] == 0x78 &&
        data[3] == 0x0A &&
        data[4] == 0x30 &&
        (data[5] == 0x33 || data[5] == 0x34) &&
        data[6] >= 0x30 &&
        data[6] <= 0x39 &&
        data[7] == 0x00;
  }

  static bool _looksLikeZipMagic(Uint8List data) {
    return data.length >= 4 &&
        data[0] == 0x50 &&
        data[1] == 0x4B &&
        data[2] == 0x03 &&
        data[3] == 0x04;
  }

  static int _guardPriority(String lowerPath) {
    if (lowerPath == 'assets/ftyshinidie.guard') return 0;
    if (lowerPath == 'assets/wexshinidie.guard') return 1;
    if (lowerPath.startsWith('assets/')) return 2;
    return 3;
  }

  static int _dexNaturalOrder(String lowerBasename) {
    if (lowerBasename == 'classes.dex') return 1;
    final middle = lowerBasename
        .replaceFirst('classes', '')
        .replaceFirst('.dex', '');
    return int.tryParse(middle) ?? 9999;
  }

  static _ParsedJarArchive _parseJarArchive(Uint8List jarBytes) {
    // Support direct raw DEX bytes as input (useful for tests or unpacked dex).
    if (_looksLikeDexMagic(jarBytes) && jarBytes.length <= maxDexBytes) {
      final parsed = _DexImage.tryParse(jarBytes);
      return _ParsedJarArchive(
        assets: const {},
        dexFiles: parsed != null ? [parsed] : const [],
      );
    }

    // Some community TVBox JARs prepend a small fake PNG/JPEG header before the
    // ZIP payload; locate the local file header magic `PK\x03\x04` if needed.
    Uint8List zipSlice = jarBytes;
    if (jarBytes.length >= 4 && !_looksLikeZipMagic(jarBytes)) {
      var pkOffset = -1;
      final limit = jarBytes.length - 4 < 256 * 1024
          ? jarBytes.length - 4
          : 256 * 1024;
      for (var i = 1; i <= limit; i++) {
        if (jarBytes[i] == 0x50 &&
            jarBytes[i + 1] == 0x4B &&
            jarBytes[i + 2] == 0x03 &&
            jarBytes[i + 3] == 0x04) {
          pkOffset = i;
          break;
        }
      }
      if (pkOffset > 0) {
        zipSlice = Uint8List.sublistView(jarBytes, pkOffset);
      }
    }

    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(zipSlice);
    } catch (_) {
      return const _ParsedJarArchive(assets: {}, dexFiles: []);
    }

    if (archive.files.length > maxZipEntries) {
      throw const FormatException('插件包条目数超过安全上限');
    }

    var unpackedTotal = 0;
    final assets = <String, String>{};
    final outerDexEntries = <({int order, String name, Uint8List bytes})>[];
    final guardEntries = <({String lowerPath, ArchiveFile file})>[];

    void maybeStoreAsset(String normalizedPath, ArchiveFile entry) {
      final lowerPath = normalizedPath.toLowerCase();
      if ((lowerPath.startsWith('assets/') ||
              lowerPath.startsWith('res/') ||
              !lowerPath.contains('/')) &&
          RegExp(r'\.(?:json|m?js|txt)$').hasMatch(lowerPath) &&
          entry.size <= 2 * 1024 * 1024 &&
          !assets.containsKey(normalizedPath)) {
        try {
          final bytes = entry.content;
          if (bytes.length <= 2 * 1024 * 1024) {
            assets[normalizedPath] = utf8.decode(bytes, allowMalformed: true);
          }
        } catch (_) {}
      }
    }

    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final declaredSize = entry.size;
      if (declaredSize < 0) {
        throw const FormatException('插件包包含无效文件长度');
      }
      unpackedTotal += declaredSize;
      if (unpackedTotal > maxUnpackedBytes) {
        throw const FormatException('插件包解压体积超过 96 MB 安全上限');
      }
      final normalizedPath = entry.name.replaceAll('\\', '/');
      final lowerPath = normalizedPath.toLowerCase();

      if (RegExp(r'^classes\d*\.dex$').hasMatch(lowerPath)) {
        final dexBytes = entry.content;
        if (dexBytes.length > maxDexBytes) {
          throw const FormatException('DEX 文件体积超过安全上限');
        }
        if (_looksLikeDexMagic(dexBytes)) {
          outerDexEntries.add((
            order: _dexNaturalOrder(lowerPath),
            name: lowerPath,
            bytes: dexBytes,
          ));
        }
        continue;
      }

      if (lowerPath.endsWith('.guard') && declaredSize <= maxJarBytes) {
        guardEntries.add((lowerPath: lowerPath, file: entry));
        continue;
      }

      maybeStoreAsset(normalizedPath, entry);
    }

    // Prioritize canonical `.guard` payloads (`ftyshinidie.guard`, `wexshinidie.guard`).
    guardEntries.sort((a, b) {
      final prio = _guardPriority(a.lowerPath).compareTo(_guardPriority(b.lowerPath));
      if (prio != 0) return prio;
      return a.lowerPath.compareTo(b.lowerPath);
    });

    final guardDexEntries = <({int order, String name, Uint8List bytes})>[];
    for (final g in guardEntries) {
      Uint8List rawGuard;
      try {
        rawGuard = g.file.content;
      } catch (_) {
        continue;
      }
      if (rawGuard.isEmpty || rawGuard.length > maxJarBytes) continue;
      final candidatePayloads = <Uint8List>[
        unwrapGuardXor(rawGuard),
        rawGuard,
      ];
      for (final payload in candidatePayloads) {
        if (_looksLikeDexMagic(payload) && payload.length <= maxDexBytes) {
          guardDexEntries.add((order: 0, name: g.lowerPath, bytes: payload));
          break;
        }
        if (_looksLikeZipMagic(payload)) {
          Archive? innerArchive;
          try {
            innerArchive = ZipDecoder().decodeBytes(payload);
          } catch (_) {
            innerArchive = null;
          }
          if (innerArchive == null || innerArchive.files.length > maxZipEntries) {
            continue;
          }
          var foundInner = false;
          var innerUnpacked = 0;
          for (final inner in innerArchive.files) {
            if (!inner.isFile || inner.size < 0) continue;
            innerUnpacked += inner.size;
            if (innerUnpacked > maxUnpackedBytes) break;
            final innerNorm = inner.name.replaceAll('\\', '/');
            final innerLower = innerNorm.toLowerCase();
            if (RegExp(r'^classes\d*\.dex$').hasMatch(innerLower) &&
                inner.size <= maxDexBytes) {
              try {
                final dexBytes = inner.content;
                if (dexBytes.length <= maxDexBytes &&
                    _looksLikeDexMagic(dexBytes)) {
                  guardDexEntries.add((
                    order: _dexNaturalOrder(innerLower),
                    name: '${g.lowerPath}!$innerLower',
                    bytes: dexBytes,
                  ));
                  foundInner = true;
                }
              } catch (_) {}
            } else {
              maybeStoreAsset(innerNorm, inner);
            }
          }
          if (foundInner) break;
        }
      }
    }

    guardDexEntries.sort((a, b) {
      final cmp = a.order.compareTo(b.order);
      return cmp != 0 ? cmp : a.name.compareTo(b.name);
    });
    outerDexEntries.sort((a, b) {
      final cmp = a.order.compareTo(b.order);
      return cmp != 0 ? cmp : a.name.compareTo(b.name);
    });

    // Guard-unwrapped DEXes come first (real spider classes live there when
    // outer classes.dex is only a loader stub).
    final dexFiles = <_DexImage>[];
    final seenDexDigests = <String>{};
    for (final entry in [...guardDexEntries, ...outerDexEntries]) {
      final digest = sha256.convert(entry.bytes).toString();
      if (!seenDexDigests.add(digest)) continue;
      final parsed = _DexImage.tryParse(entry.bytes);
      if (parsed != null) dexFiles.add(parsed);
    }

    return _ParsedJarArchive(assets: assets, dexFiles: dexFiles);
  }

  static String _normalizeAssetHint(String raw) {
    var s = raw.trim();
    if (s.isEmpty) return '';
    final lower = s.toLowerCase();
    if (lower.startsWith('assets://')) {
      s = s.substring('assets://'.length);
    } else if (lower.startsWith('clan://localhost/')) {
      s = s.substring('clan://localhost/'.length);
    } else if (lower.startsWith('clan://')) {
      s = s.substring('clan://'.length);
    } else if (lower.startsWith('file://')) {
      s = s.substring('file://'.length);
    }
    final qIdx = s.indexOf('?');
    if (qIdx >= 0) s = s.substring(0, qIdx);
    final fIdx = s.indexOf('#');
    if (fIdx >= 0) s = s.substring(0, fIdx);
    s = s.replaceAll('\\', '/');
    while (s.startsWith('./')) {
      s = s.substring(2);
    }
    while (s.startsWith('/')) {
      s = s.substring(1);
    }
    return s;
  }

  static JarInspectionResult? _inspectAssets(
    Map<String, String> assets,
    List<String> candidateNames,
    String rawClassName, {
    String siteKey = '',
    String siteName = '',
    String extHint = '',
    int dexCount = 0,
  }) {
    if (assets.isEmpty) return null;
    final candidateSet = candidateNames.toSet();
    final exactHintPaths = <String>{};
    final cleanHint = _normalizeAssetHint(extHint).toLowerCase();
    if (cleanHint.isNotEmpty) {
      exactHintPaths.add(cleanHint);
      if (!cleanHint.startsWith('assets/')) {
        exactHintPaths.add('assets/$cleanHint');
      }
      final base = cleanHint.split('/').last;
      if (base.isNotEmpty) exactHintPaths.add(base);
    }
    for (final stem in [
      siteKey.trim().toLowerCase(),
      siteName.trim().toLowerCase(),
      ...candidateNames,
    ]) {
      if (stem.isEmpty) continue;
      exactHintPaths.add('$stem.json');
      exactHintPaths.add('assets/$stem.json');
      exactHintPaths.add('assets/json/$stem.json');
      exactHintPaths.add('assets/xbpq/$stem.json');
      exactHintPaths.add('assets/xyq/$stem.json');
      exactHintPaths.add('assets/xpath/$stem.json');
      exactHintPaths.add('assets/biubiu/$stem.json');
    }

    for (final entry in assets.entries) {
      final path = entry.key;
      final lowerPath = path.toLowerCase();
      final fileName = path.split('/').last;
      final lowerFileName = fileName.toLowerCase();
      final dotIdx = fileName.lastIndexOf('.');
      final baseName =
          (dotIdx > 0 ? fileName.substring(0, dotIdx) : fileName).toLowerCase();
      final strippedBase = _stripSpiderSuffixes(baseName).toLowerCase();
      final matched = exactHintPaths.contains(lowerPath) ||
          exactHintPaths.contains(lowerFileName) ||
          candidateSet.contains(baseName) ||
          candidateSet.contains(strippedBase);
      if (!matched) continue;
      final text = entry.value.trim();
      if (text.isEmpty) continue;
      if (lowerPath.endsWith('.js') || lowerPath.endsWith('.mjs')) {
        if (CmsParser.looksLikeDrpyRule(text)) {
          return JarInspectionResult(
            kind: JarSpiderKind.drpyRule,
            spiderClassName: rawClassName,
            embeddedRule: text,
            dexCount: dexCount,
          );
        }
      }
      final parsedMap = _tryParseRuleJson(text);
      if (parsedMap != null) {
        final ruleKind = _classifyRuleMap(parsedMap);
        if (ruleKind.isNotEmpty) {
          return JarInspectionResult(
            kind: JarSpiderKind.ruleJson,
            spiderClassName: rawClassName,
            embeddedRule: text,
            ruleMap: parsedMap,
            detectedRuleKind: ruleKind,
            dexCount: dexCount,
          );
        }
      }
    }
    return null;
  }

  static JarInspectionResult _inspectDexFiles(
    List<_DexImage> dexFiles,
    List<String> candidateNames,
    String rawClassName,
  ) {
    if (dexFiles.isEmpty) return JarInspectionResult.empty;

    final candidateSet = candidateNames.toSet();
    final collectedStrings = <String>[];
    final seenStrings = <String>{};
    final cryptoContextStrings = <String>[];
    final seenCryptoStrings = <String>{};
    var isNetdiskHint = _nameHintsNetdisk(rawClassName);
    var isAppApiHint = _nameHintsAppApi(rawClassName);
    var matchedAnyClass = false;

    void addString(String s) {
      if (s.isNotEmpty && s.length <= 8192 && seenStrings.add(s)) {
        collectedStrings.add(s);
      }
    }

    void addCryptoString(String s) {
      if (s.isNotEmpty && s.length <= 256 && seenCryptoStrings.add(s)) {
        cryptoContextStrings.add(s);
      }
    }

    // Locate target spider classes across all DEX files and traverse direct
    // superclasses, inner `$` classes, and `merge/` helper companions (BFS <= 16).
    final visitedDescriptors = <String>{};
    final queue = <({String descriptor, int depth, String innerPrefix})>[];

    for (final dex in dexFiles) {
      final matchedDefs = dex.findSpiderClasses(candidateSet, candidateNames);
      if (matchedDefs.isEmpty) continue;
      matchedAnyClass = true;
      for (final def in matchedDefs) {
        final superDesc = dex.typeDescriptor(def.superclassIdx) ?? '';
        if (_nameHintsNetdisk(superDesc)) isNetdiskHint = true;
        if (_nameHintsAppApi(superDesc)) isAppApiHint = true;
        final innerPrefix = def.descriptor.endsWith(';')
            ? '${def.descriptor.substring(0, def.descriptor.length - 1)}\$'
            : '';
        queue.add((descriptor: def.descriptor, depth: 0, innerPrefix: innerPrefix));
        if (superDesc.startsWith('Lcom/github/catvod/spider/') &&
            !superDesc.endsWith('/Spider;')) {
          queue.add((descriptor: superDesc, depth: 1, innerPrefix: innerPrefix));
        }
      }
    }

    var companionCount = 0;
    const maxCompanions = 16;

    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      if (!visitedDescriptors.add(current.descriptor)) continue;
      for (final dex in dexFiles) {
        final def = dex.findClassByDescriptor(current.descriptor);
        if (def == null) continue;
        final superDesc = dex.typeDescriptor(def.superclassIdx) ?? '';
        if (_nameHintsNetdisk(superDesc)) isNetdiskHint = true;
        if (_nameHintsAppApi(superDesc)) isAppApiHint = true;

        final extraction = dex.extractClassConstants(def);
        for (final s in extraction.strings) {
          addString(s);
        }
        for (final s in extraction.cryptoContextStrings) {
          addCryptoString(s);
        }

        if (current.depth == 0 &&
            superDesc.startsWith('Lcom/github/catvod/spider/') &&
            !superDesc.endsWith('/Spider;') &&
            !visitedDescriptors.contains(superDesc)) {
          queue.add((
            descriptor: superDesc,
            depth: 1,
            innerPrefix: current.innerPrefix,
          ));
        }

        if (current.depth <= 1 && companionCount < maxCompanions) {
          for (final refDesc in extraction.referencedDescriptors) {
            if (visitedDescriptors.contains(refDesc)) continue;
            final isMergeHelper =
                refDesc.startsWith('Lcom/github/catvod/spider/merge/');
            final isInner = current.innerPrefix.isNotEmpty &&
                refDesc.startsWith(current.innerPrefix);
            final isParentSpider =
                refDesc.startsWith('Lcom/github/catvod/spider/') &&
                    !refDesc.endsWith('/Spider;') &&
                    !refDesc.contains('/crawler/') &&
                    refDesc == superDesc;
            if (isMergeHelper || isInner || isParentSpider) {
              companionCount++;
              queue.add((
                descriptor: refDesc,
                depth: current.depth + 1,
                innerPrefix: current.innerPrefix,
              ));
              if (companionCount >= maxCompanions) break;
            }
          }
        }
      }
    }

    if (!matchedAnyClass || collectedStrings.isEmpty) {
      return JarInspectionResult.empty;
    }

    // Classify strings, expand Base64, collect domains, API paths, UAs, headers, AES keys/IVs.
    final extractedUrls = <String>[];
    final seenUrls = <String>{};
    final candidateDomains = <String>[];
    final seenDomains = <String>{};
    final apiPaths = <String>[];
    final seenPaths = <String>{};
    final domainPoolUrls = <String>[];
    final seenPools = <String>{};
    final userAgents = <String>[];
    final seenUas = <String>{};
    final headers = <String, String>{};

    void absorbCandidateString(String raw, {bool allowBase64 = true}) {
      final s = raw.trim();
      if (s.isEmpty) return;
      final lower = s.toLowerCase();
      if (lower.contains('api.php/app') ||
          lower.contains('api.php/v1.vod') ||
          lower.contains('api.php/v2.vod') ||
          lower.contains('xgapp.php') ||
          lower.contains('getappapi') ||
          lower.contains('qijiappapi') ||
          lower.contains('initv119') ||
          lower.contains('initv120') ||
          lower.contains('/api.php/web/')) {
        isAppApiHint = true;
      }
      if (lower.contains('pan.quark.cn') ||
          lower.contains('drive.uc.cn') ||
          lower.contains('pan.baidu.com') ||
          lower.contains('alipan.com') ||
          lower.contains('aliyundrive.com') ||
          lower.contains('cloud-drive')) {
        isNetdiskHint = true;
      }

      // Extract HTTP(S) URLs, candidate site origins, API paths, and domain-pool URLs.
      for (final url in _extractCandidateUrls(s)) {
        if (seenUrls.add(url)) extractedUrls.add(url);
        final uri = Uri.tryParse(url);
        if (uri != null && uri.host.isNotEmpty) {
          final lowerPath = uri.path.toLowerCase();
          if (_apiPathMarkers.any((m) => lowerPath.contains(m))) {
            if (seenPaths.add(uri.path)) apiPaths.add(uri.path);
          }
          if (lowerPath.endsWith('.txt') || lowerPath.endsWith('.json')) {
            if (seenPools.add(url)) domainPoolUrls.add(url);
          }
          final origin = _originOfUri(uri);
          if (origin.isNotEmpty && seenDomains.add(origin)) {
            candidateDomains.add(origin);
          }
        }
      }

      // Standalone API paths
      if (s.startsWith('/') &&
          s.length <= 256 &&
          !s.contains(' ') &&
          !s.contains('\n')) {
        if (_apiPathMarkers.any((m) => lower.contains(m))) {
          if (seenPaths.add(s)) apiPaths.add(s);
        }
      } else if ((lower.contains('initv119') ||
              lower.contains('initv120') ||
              lower.contains('qijiappapi') ||
              lower.contains('getappapi')) &&
          s.length <= 256 &&
          !s.contains('\n')) {
        if (seenPaths.add(s)) apiPaths.add(s);
      }

      // User-Agents
      if (s.length <= 512 &&
          !s.contains('\n') &&
          !s.contains('\r') &&
          (s.startsWith('Mozilla/') ||
              s.startsWith('okhttp/') ||
              s.startsWith('Dalvik/'))) {
        if (seenUas.add(s)) userAgents.add(s);
      }

      // Inline `Header: Value` pairs
      if (s.length <= 256 && !s.contains('\n')) {
        final colonIdx = s.indexOf(':');
        if (colonIdx > 0 && colonIdx < 32 && !s.startsWith('http')) {
          final hk = s.substring(0, colonIdx).trim();
          final hv = s.substring(colonIdx + 1).trim();
          final lhk = hk.toLowerCase();
          if (const {'referer', 'origin', 'user-agent'}.contains(lhk) &&
              hv.isNotEmpty &&
              !headers.containsKey(hk)) {
            headers[hk] = hv;
          }
        }
      }

      // Base64-encoded strings (URLs, JSON rules, API paths)
      if (allowBase64 &&
          s.length >= 12 &&
          s.length <= 8192 &&
          !s.startsWith('http://') &&
          !s.startsWith('https://') &&
          !s.startsWith('{') &&
          RegExp(r'^[A-Za-z0-9+/_-]+={0,2}$').hasMatch(s)) {
        try {
          var b64 = s.replaceAll('-', '+').replaceAll('_', '/');
          while (b64.length % 4 != 0) {
            b64 += '=';
          }
          final decoded =
              utf8.decode(base64Decode(b64), allowMalformed: true).trim();
          final lowerDec = decoded.toLowerCase();
          if (lowerDec.startsWith('http://') ||
              lowerDec.startsWith('https://') ||
              decoded.startsWith('{') ||
              lowerDec.contains('/api.php/')) {
            absorbCandidateString(decoded, allowBase64: false);
          }
        } catch (_) {}
      }
    }

    for (final raw in collectedStrings) {
      final s = raw.trim();
      if (s.length >= 20 && CmsParser.looksLikeDrpyRule(s)) {
        return JarInspectionResult(
          kind: JarSpiderKind.drpyRule,
          spiderClassName: rawClassName,
          embeddedRule: s,
          isNetdiskHint: isNetdiskHint,
          isAppApiHint: isAppApiHint,
          dexCount: dexFiles.length,
        );
      }
      final parsedMap = _tryParseRuleJson(s);
      if (parsedMap != null) {
        final ruleKind = _classifyRuleMap(parsedMap);
        if (ruleKind.isNotEmpty) {
          return JarInspectionResult(
            kind: JarSpiderKind.ruleJson,
            spiderClassName: rawClassName,
            embeddedRule: s,
            ruleMap: parsedMap,
            detectedRuleKind: ruleKind,
            isNetdiskHint: isNetdiskHint,
            isAppApiHint: isAppApiHint || ruleKind == 'app',
            dexCount: dexFiles.length,
          );
        }
      }
      absorbCandidateString(s);
    }

    // Extract AES keys (16/24/32 bytes) & IVs (16 bytes) from crypto-context methods.
    final aesKeys = <String>[];
    final seenKeys = <String>{};
    final aesIvs = <String>[];
    final seenIvs = <String>{};
    final keyCandidates = <String>[
      for (final s in cryptoContextStrings)
        if (_isLikelyAesKeyOrIv(s.trim())) s.trim(),
    ];
    for (var idx = 0; idx < keyCandidates.length; idx++) {
      final cand = keyCandidates[idx];
      if (idx == 0) {
        if (seenKeys.add(cand)) aesKeys.add(cand);
      } else if (cand.length == 16 && idx == 1) {
        if (seenIvs.add(cand)) aesIvs.add(cand);
        if (seenKeys.add(cand)) aesKeys.add(cand);
      } else {
        if (seenKeys.add(cand)) aesKeys.add(cand);
        if (cand.length == 16 && seenIvs.add(cand)) aesIvs.add(cand);
      }
    }
    if (aesIvs.isEmpty && aesKeys.isNotEmpty && aesKeys.first.length == 16) {
      aesIvs.add(aesKeys.first);
    }
    if (userAgents.isNotEmpty && !headers.containsKey('User-Agent')) {
      headers['User-Agent'] = userAgents.first;
    }

    if (extractedUrls.isNotEmpty || candidateDomains.isNotEmpty) {
      extractedUrls.sort((a, b) => _rankUrl(b).compareTo(_rankUrl(a)));
      final allLower = <String>[
        ...apiPaths.map((p) => p.toLowerCase()),
        ...extractedUrls.map((u) => u.toLowerCase()),
      ];
      String flavorHint = '';
      if (allLower.any((s) => s.contains('qijiappapi'))) {
        flavorHint = 'qiji';
        isAppApiHint = true;
      } else if (allLower.any(
        (s) => s.contains('getappapi') || s.contains('initv119') || s.contains('initv120'),
      )) {
        flavorHint = 'getapp';
        isAppApiHint = true;
      } else if (allLower.any((s) => s.contains('/api.php/web/'))) {
        flavorHint = 'app3q';
        isAppApiHint = true;
      } else if (allLower.any(
        (s) => s.contains('/api.php/v1.vod') || s.contains('/api.php/v2.vod'),
      )) {
        flavorHint = 'v1vod';
        isAppApiHint = true;
      } else if (allLower.any(
        (s) => s.contains('/api.php/app') || s.contains('/xgapp.php'),
      )) {
        flavorHint = 'appv2';
        isAppApiHint = true;
      } else if (allLower.any((s) => s.contains('/provide/vod'))) {
        flavorHint = 'maccms';
        isAppApiHint = true;
      } else if (aesKeys.isNotEmpty && _nameHintsAppApi(rawClassName)) {
        flavorHint = rawClassName.toLowerCase().contains('qi') ? 'qiji' : 'getapp';
        isAppApiHint = true;
      }

      return JarInspectionResult(
        kind: JarSpiderKind.httpOrigin,
        spiderClassName: rawClassName,
        extractedUrls: extractedUrls.take(12).toList(growable: false),
        candidateDomains: candidateDomains.take(8).toList(growable: false),
        apiPaths: apiPaths.take(12).toList(growable: false),
        aesKeys: aesKeys.take(4).toList(growable: false),
        aesIvs: aesIvs.take(4).toList(growable: false),
        userAgents: userAgents.take(4).toList(growable: false),
        headers: Map<String, String>.unmodifiable(headers),
        domainPoolUrls: domainPoolUrls.take(6).toList(growable: false),
        isNetdiskHint: isNetdiskHint,
        isAppApiHint: isAppApiHint,
        appFlavorHint: flavorHint,
        dexCount: dexFiles.length,
      );
    }

    return JarInspectionResult.empty;
  }

  static String _originOfUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    if ((scheme != 'http' && scheme != 'https') || host.isEmpty) return '';
    final hasNonDefaultPort = uri.hasPort &&
        !((scheme == 'http' && uri.port == 80) ||
            (scheme == 'https' && uri.port == 443));
    return hasNonDefaultPort ? '$scheme://$host:${uri.port}' : '$scheme://$host';
  }

  static bool _isLikelyAesKeyOrIv(String value) {
    final bytes = utf8.encode(value);
    if (bytes.length != 16 && bytes.length != 24 && bytes.length != 32) {
      return false;
    }
    final lower = value.toLowerCase();
    if (_nonKeyNoiseWords.contains(lower)) return false;
    if (lower.startsWith('http') ||
        lower.contains('/') ||
        lower.contains(' ') ||
        lower.contains('\n')) {
      return false;
    }
    var hasLetter = false;
    var hasDigit = false;
    var hasSymbol = false;
    for (final b in bytes) {
      if (b < 0x21 || b > 0x7E) return false;
      if ((b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A)) {
        hasLetter = true;
      } else if (b >= 0x30 && b <= 0x39) {
        hasDigit = true;
      } else {
        hasSymbol = true;
      }
    }
    return (hasLetter && hasDigit) || hasSymbol;
  }

  static bool _nameHintsNetdisk(String name) {
    final lower = name.toLowerCase();
    return RegExp(
      r'(?:wogg|wanou|muou|mogg|labi|duoduo|zhizhen|ouge|shandian|huban|xiaomi|erxiao|tudou|pan|cloud|quark|baidu|ali|115|xunlei|tianyi|guangya|pikpak|netdisk|4k)',
    ).hasMatch(lower);
  }

  static bool _nameHintsAppApi(String name) {
    final lower = name.toLowerCase();
    return RegExp(
      r'(?:^|[/_.])(?:app[a-z0-9_]*|qiji[a-z0-9_]*|getapp[a-z0-9_]*|hxq[a-z0-9_]*|maccms[a-z0-9_]*|cms[a-z0-9_]*|vod[a-z0-9_]*|panmarket[a-z0-9_]*)(?:$|;)',
    ).hasMatch(lower);
  }

  static Map<String, dynamic>? _tryParseRuleJson(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.startsWith('{') || trimmed.length < 12) return null;
    try {
      final decoded = jsonDecode(CmsParser.stripJsonComments(trimmed));
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v));
      }
    } catch (_) {}
    return null;
  }

  static String _classifyRuleMap(Map<String, dynamic> map) {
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
        map.containsKey('dtUrl') ||
        map.containsKey('homeUrl')) {
      return 'xpath';
    }
    if (map.containsKey('dataKey') ||
        map.containsKey('dataIv') ||
        map.containsKey('aesKey') ||
        map.containsKey('data_key')) {
      return 'app';
    }
    return '';
  }

  static List<String> _extractCandidateUrls(String text) {
    final out = <String>[];
    final matches = RegExp(
      r'''https?://[^\s"'<>`|\\{}^\[\]]+''',
      caseSensitive: false,
    ).allMatches(text);
    for (final m in matches) {
      var candidate = m.group(0)!.trim();
      candidate = candidate.replaceFirst(RegExp(r'[.,;)\]]+$'), '');
      final uri = Uri.tryParse(candidate);
      if (uri == null ||
          !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        continue;
      }
      if (_isBoilerplateOrAssetUrl(uri)) continue;
      out.add(uri.removeFragment().toString());
    }
    return out;
  }

  static bool _isBoilerplateOrAssetUrl(Uri uri) {
    final host = uri.host.toLowerCase();
    final path = uri.path.toLowerCase();
    // Skip XML/Android/browser/standard SDK boilerplate domains.
    if (host == 'schemas.android.com' ||
        host == 'schemas.xmlsoap.org' ||
        host == 'www.w3.org' ||
        host == 'w3.org' ||
        host == 'apache.org' ||
        host == 'www.apache.org' ||
        host == 'xml.org' ||
        host == 'purl.org' ||
        host == 'opensource.org' ||
        host == 'developer.mozilla.org' ||
        host == 'ns.adobe.com' ||
        host == 'developer.android.com' ||
        host == 'play.google.com' ||
        host == '0.0.0.0' ||
        host == 'dns.alidns.com' ||
        host == 'cloudflare-dns.com' ||
        host == 'dns.google' ||
        host == '223.5.5.5' ||
        host == '1.12.12.12' ||
        host == '119.29.29.29' ||
        host.endsWith('.w3.org') ||
        host.endsWith('.android.com') ||
        host.endsWith('.apache.org') ||
        host.endsWith('.googleapis.com') ||
        host.endsWith('.mozilla.org')) {
      return true;
    }
    // Skip cloud-drive share link hosts (not site origins).
    if (host == 'pan.quark.cn' ||
        host == 'drive.uc.cn' ||
        host == 'fast.uc.cn' ||
        host == 'pan.baidu.com' ||
        host == 'www.alipan.com' ||
        host == 'alipan.com' ||
        host == 'www.aliyundrive.com' ||
        host == 'aliyundrive.com') {
      return true;
    }
    // Skip static image/font/style/binary assets and templates with placeholders.
    if (RegExp(
      r'\.(?:png|jpe?g|gif|webp|svg|ico|css|woff2?|ttf|otf|apk|jar|zip|rar|pdf)$',
    ).hasMatch(path)) {
      return true;
    }
    if (uri.toString().contains('%s') || uri.toString().contains('{')) {
      return true;
    }
    return false;
  }

  static int _rankUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return 0;
    final lower = url.toLowerCase();
    var score = 0;
    if (lower.contains('/api.php/provide/vod') ||
        lower.contains('/api.php/app') ||
        lower.contains('/api.php/v1.vod') ||
        lower.contains('/api.php/v2.vod') ||
        lower.contains('/xgapp.php') ||
        lower.contains('/getappapi') ||
        lower.contains('/qijiappapi') ||
        lower.contains('/api.php/web/')) {
      score += 50;
    }
    if (uri.path.isEmpty || uri.path == '/') score += 30;
    if (uri.query.isEmpty) score += 10;
    if (lower.endsWith('.json') || lower.endsWith('.txt')) score += 20;
    return score;
  }
}

class _ParsedJarArchive {
  final Map<String, String> assets;
  final List<_DexImage> dexFiles;
  const _ParsedJarArchive({required this.assets, required this.dexFiles});
}

class _DexClassDef {
  final String descriptor;
  final int superclassIdx;
  final int classDataOff;
  final int staticValuesOff;
  const _DexClassDef({
    required this.descriptor,
    required this.superclassIdx,
    required this.classDataOff,
    required this.staticValuesOff,
  });
}

class _DexClassExtraction {
  final List<String> strings = [];
  final List<String> cryptoContextStrings = [];
  final Set<String> referencedDescriptors = {};
}

class _DexMethodCode {
  final String name;
  final int protoIdx;
  final int codeOff;
  final int insnsSize;
  const _DexMethodCode({
    required this.name,
    required this.protoIdx,
    required this.codeOff,
    required this.insnsSize,
  });
}

/// Pure-Dart read-only Dalvik Executable (`classes.dex`) structural reader.
class _DexImage {
  final Uint8List bytes;
  final ByteData view;
  final int stringIdsSize;
  final int stringIdsOff;
  final int typeIdsSize;
  final int typeIdsOff;
  final int protoIdsSize;
  final int protoIdsOff;
  final int fieldIdsSize;
  final int fieldIdsOff;
  final int methodIdsSize;
  final int methodIdsOff;
  final int classDefsSize;
  final int classDefsOff;

  final Map<int, String> _stringCache = {};
  List<_DexClassDef>? _classesCache;
  Map<String, _DexClassDef>? _byExactDescriptor;

  _DexImage._({
    required this.bytes,
    required this.view,
    required this.stringIdsSize,
    required this.stringIdsOff,
    required this.typeIdsSize,
    required this.typeIdsOff,
    required this.protoIdsSize,
    required this.protoIdsOff,
    required this.fieldIdsSize,
    required this.fieldIdsOff,
    required this.methodIdsSize,
    required this.methodIdsOff,
    required this.classDefsSize,
    required this.classDefsOff,
  });

  static _DexImage? tryParse(Uint8List bytes) {
    if (bytes.length < 0x70 || bytes.length > JarDexInspector.maxDexBytes) {
      return null;
    }
    // Verify DEX magic `dex\n035\0` .. `dex\n041\0`.
    if (bytes[0] != 0x64 ||
        bytes[1] != 0x65 ||
        bytes[2] != 0x78 ||
        bytes[3] != 0x0A ||
        bytes[4] != 0x30 ||
        bytes[7] != 0x00) {
      return null;
    }
    final view = ByteData.sublistView(bytes);
    final headerSize = view.getUint32(0x24, Endian.little);
    final endianTag = view.getUint32(0x28, Endian.little);
    if (headerSize != 0x70 || endianTag != 0x12345678) return null;

    final stringIdsSize = view.getUint32(0x38, Endian.little);
    final stringIdsOff = view.getUint32(0x3C, Endian.little);
    final typeIdsSize = view.getUint32(0x40, Endian.little);
    final typeIdsOff = view.getUint32(0x44, Endian.little);
    final protoIdsSize = view.getUint32(0x48, Endian.little);
    final protoIdsOff = view.getUint32(0x4C, Endian.little);
    final fieldIdsSize = view.getUint32(0x50, Endian.little);
    final fieldIdsOff = view.getUint32(0x54, Endian.little);
    final methodIdsSize = view.getUint32(0x58, Endian.little);
    final methodIdsOff = view.getUint32(0x5C, Endian.little);
    final classDefsSize = view.getUint32(0x60, Endian.little);
    final classDefsOff = view.getUint32(0x64, Endian.little);

    if (stringIdsSize > JarDexInspector._maxStringIds ||
        typeIdsSize > JarDexInspector._maxTypeIds ||
        classDefsSize > JarDexInspector._maxClassDefs) {
      return null;
    }
    if (stringIdsSize > 0 &&
        (stringIdsOff < 0x70 ||
            stringIdsOff + stringIdsSize * 4 > bytes.length)) {
      return null;
    }
    if (typeIdsSize > 0 &&
        (typeIdsOff < 0x70 || typeIdsOff + typeIdsSize * 4 > bytes.length)) {
      return null;
    }
    if (classDefsSize > 0 &&
        (classDefsOff < 0x70 ||
            classDefsOff + classDefsSize * 32 > bytes.length)) {
      return null;
    }

    final validProto = protoIdsSize > 0 &&
        protoIdsOff >= 0x70 &&
        protoIdsOff + protoIdsSize * 12 <= bytes.length;
    final validField = fieldIdsSize > 0 &&
        fieldIdsOff >= 0x70 &&
        fieldIdsOff + fieldIdsSize * 8 <= bytes.length;
    final validMethod = methodIdsSize > 0 &&
        methodIdsOff >= 0x70 &&
        methodIdsOff + methodIdsSize * 8 <= bytes.length;

    return _DexImage._(
      bytes: bytes,
      view: view,
      stringIdsSize: stringIdsSize,
      stringIdsOff: stringIdsOff,
      typeIdsSize: typeIdsSize,
      typeIdsOff: typeIdsOff,
      protoIdsSize: validProto ? protoIdsSize : 0,
      protoIdsOff: validProto ? protoIdsOff : 0,
      fieldIdsSize: validField ? fieldIdsSize : 0,
      fieldIdsOff: validField ? fieldIdsOff : 0,
      methodIdsSize: validMethod ? methodIdsSize : 0,
      methodIdsOff: validMethod ? methodIdsOff : 0,
      classDefsSize: classDefsSize,
      classDefsOff: classDefsOff,
    );
  }

  int? _u16(int off) =>
      off >= 0 && off + 2 <= bytes.length ? view.getUint16(off, Endian.little) : null;

  int? _u32(int off) =>
      off >= 0 && off + 4 <= bytes.length ? view.getUint32(off, Endian.little) : null;

  int? _s32(int off) =>
      off >= 0 && off + 4 <= bytes.length ? view.getInt32(off, Endian.little) : null;

  String? stringAt(int index) {
    if (index < 0 || index >= stringIdsSize) return null;
    final cached = _stringCache[index];
    if (cached != null) return cached;
    final dataOff = view.getUint32(stringIdsOff + index * 4, Endian.little);
    if (dataOff <= 0 || dataOff >= bytes.length) return null;
    final (_, start) = _readUleb128(dataOff);
    if (start < 0 || start >= bytes.length) return null;
    var end = start;
    final limit = start + JarDexInspector._maxSingleStringBytes < bytes.length
        ? start + JarDexInspector._maxSingleStringBytes
        : bytes.length;
    while (end < limit && bytes[end] != 0) {
      end++;
    }
    final slice = Uint8List.sublistView(bytes, start, end);
    String decoded;
    try {
      decoded = utf8.decode(slice);
    } catch (_) {
      decoded = _decodeMutf8(slice);
    }
    _stringCache[index] = decoded;
    return decoded;
  }

  static String _decodeMutf8(Uint8List raw) {
    final units = <int>[];
    var p = 0;
    while (p < raw.length) {
      final b0 = raw[p++];
      if (b0 < 0x80) {
        units.add(b0);
      } else if ((b0 & 0xE0) == 0xC0 && p < raw.length) {
        final b1 = raw[p++];
        units.add(((b0 & 0x1F) << 6) | (b1 & 0x3F));
      } else if ((b0 & 0xF0) == 0xE0 && p + 1 < raw.length) {
        final b1 = raw[p++];
        final b2 = raw[p++];
        units.add(((b0 & 0x0F) << 12) | ((b1 & 0x3F) << 6) | (b2 & 0x3F));
      }
    }
    return String.fromCharCodes(units);
  }

  String? typeDescriptor(int typeIdx) {
    if (typeIdx < 0 || typeIdx >= typeIdsSize) return null;
    final descIdx = view.getUint32(typeIdsOff + typeIdx * 4, Endian.little);
    return stringAt(descIdx);
  }

  String? _readProtoSignature(int protoIdx) {
    if (protoIdx < 0 || protoIdx >= protoIdsSize) return null;
    final pOff = protoIdsOff + protoIdx * 12;
    final retTypeIdx = _u32(pOff + 4);
    final paramsOff = _u32(pOff + 8);
    if (retTypeIdx == null || paramsOff == null) return null;
    final retType = typeDescriptor(retTypeIdx);
    if (retType == null) return null;
    if (paramsOff == 0) return '$retType()';
    final count = _u32(paramsOff);
    if (count == null || count < 0 || count > 128) return null;
    final params = <String>[];
    for (var i = 0; i < count; i++) {
      final tIdx = _u16(paramsOff + 4 + i * 2);
      if (tIdx == null) return null;
      final t = typeDescriptor(tIdx);
      if (t == null) return null;
      params.add(t);
    }
    return '$retType(${params.join(',')})';
  }

  String? _readFieldOwner(int fieldIdx) {
    if (fieldIdx < 0 || fieldIdx >= fieldIdsSize) return null;
    final clsIdx = _u16(fieldIdsOff + fieldIdx * 8);
    if (clsIdx == null) return null;
    return typeDescriptor(clsIdx);
  }

  String? _readFieldType(int fieldIdx) {
    if (fieldIdx < 0 || fieldIdx >= fieldIdsSize) return null;
    final typeIdx = _u16(fieldIdsOff + fieldIdx * 8 + 2);
    if (typeIdx == null) return null;
    return typeDescriptor(typeIdx);
  }

  ({String owner, int protoIdx, String name})? _readMethodInfo(int methodIdx) {
    if (methodIdx < 0 || methodIdx >= methodIdsSize) return null;
    final mOff = methodIdsOff + methodIdx * 8;
    final clsIdx = _u16(mOff);
    final protoIdx = _u16(mOff + 2);
    final nameIdx = _u32(mOff + 4);
    if (clsIdx == null || protoIdx == null || nameIdx == null) return null;
    final owner = typeDescriptor(clsIdx);
    final name = stringAt(nameIdx);
    if (owner == null || name == null) return null;
    return (owner: owner, protoIdx: protoIdx, name: name);
  }

  List<_DexClassDef> get _classes {
    final existing = _classesCache;
    if (existing != null) return existing;
    final list = <_DexClassDef>[];
    final byExact = <String, _DexClassDef>{};
    for (var i = 0; i < classDefsSize; i++) {
      final base = classDefsOff + i * 32;
      final classIdx = view.getUint32(base, Endian.little);
      final desc = typeDescriptor(classIdx);
      if (desc == null || desc.isEmpty) continue;
      final def = _DexClassDef(
        descriptor: desc,
        superclassIdx: view.getUint32(base + 8, Endian.little),
        classDataOff: view.getUint32(base + 24, Endian.little),
        staticValuesOff: view.getUint32(base + 28, Endian.little),
      );
      list.add(def);
      byExact.putIfAbsent(desc, () => def);
    }
    _classesCache = list;
    _byExactDescriptor = byExact;
    return list;
  }

  _DexClassDef? findClassByDescriptor(String descriptor) {
    _classes;
    return _byExactDescriptor?[descriptor];
  }

  List<_DexClassDef> findSpiderClasses(
    Set<String> candidateNamesLower, [
    List<String> orderedCandidates = const [],
  ]) {
    final exactSpider = <_DexClassDef>[];
    final innerSpider = <_DexClassDef>[];
    final fallbackAnyPackage = <_DexClassDef>[];

    for (final def in _classes) {
      final desc = def.descriptor;
      if (!desc.startsWith('L') || !desc.endsWith(';')) continue;
      final slash = desc.lastIndexOf('/');
      final simple = desc
          .substring(slash >= 0 ? slash + 1 : 1, desc.length - 1)
          .toLowerCase();
      final lowerDesc = desc.toLowerCase();
      final isCatvodSpiderPkg = lowerDesc.contains('/catvod/spider/') ||
          lowerDesc.contains('/spider/');
      if (candidateNamesLower.contains(simple)) {
        if (isCatvodSpiderPkg) {
          exactSpider.add(def);
        } else {
          fallbackAnyPackage.add(def);
        }
      } else {
        final dollar = simple.indexOf(r'$');
        if (dollar > 0 &&
            candidateNamesLower.contains(simple.substring(0, dollar))) {
          if (isCatvodSpiderPkg) {
            innerSpider.add(def);
          }
        }
      }
    }
    if (exactSpider.isNotEmpty) {
      if (orderedCandidates.isNotEmpty && exactSpider.length > 1) {
        int rank(_DexClassDef d) {
          final slash = d.descriptor.lastIndexOf('/');
          final s = d.descriptor
              .substring(slash >= 0 ? slash + 1 : 1, d.descriptor.length - 1)
              .toLowerCase();
          final idx = orderedCandidates.indexOf(s);
          return idx < 0 ? 999 : idx;
        }

        exactSpider.sort((a, b) => rank(a).compareTo(rank(b)));
      }
      return [...exactSpider, ...innerSpider];
    }
    if (innerSpider.isNotEmpty) return innerSpider;
    return fallbackAnyPackage;
  }

  _DexClassExtraction extractClassConstants(_DexClassDef def) {
    final out = _DexClassExtraction();
    final seenStrings = <String>{};
    void addStr(String? s) {
      if (s != null && s.isNotEmpty && seenStrings.add(s)) {
        out.strings.add(s);
      }
    }

    if (def.staticValuesOff > 0 && def.staticValuesOff < bytes.length) {
      _readEncodedArrayStrings(def.staticValuesOff, (idx) => addStr(stringAt(idx)), 0);
    }
    if (def.classDataOff > 0 && def.classDataOff < bytes.length) {
      _scanClassMethods(def.classDataOff, out, addStr);
    }
    return out;
  }

  (int value, int nextOffset) _readUleb128(int offset) {
    var result = 0;
    var shift = 0;
    var pos = offset;
    for (var i = 0; i < 5 && pos < bytes.length; i++) {
      final b = bytes[pos++];
      result |= (b & 0x7F) << shift;
      if ((b & 0x80) == 0) return (result, pos);
      shift += 7;
    }
    return (-1, bytes.length);
  }

  int _readEncodedArrayStrings(
    int offset,
    void Function(int stringIdx) onString,
    int depth,
  ) {
    if (depth > 4 || offset < 0 || offset >= bytes.length) return bytes.length;
    final (size, start) = _readUleb128(offset);
    if (size < 0 || size > 4096) return bytes.length;
    var pos = start;
    for (var i = 0; i < size && pos < bytes.length; i++) {
      pos = _readEncodedValue(pos, onString, depth);
    }
    return pos;
  }

  int _readEncodedValue(
    int offset,
    void Function(int stringIdx) onString,
    int depth,
  ) {
    if (offset < 0 || offset >= bytes.length) return bytes.length;
    final header = bytes[offset++];
    final valueType = header & 0x1F;
    final valueArg = (header >> 5) & 0x07;
    switch (valueType) {
      case 0x00: // VALUE_BYTE
        return offset + 1;
      case 0x02: // SHORT
      case 0x03: // CHAR
      case 0x04: // INT
      case 0x06: // LONG
      case 0x10: // FLOAT
      case 0x11: // DOUBLE
      case 0x15: // METHOD_TYPE
      case 0x16: // METHOD_HANDLE
      case 0x18: // TYPE
      case 0x19: // FIELD
      case 0x1A: // METHOD
      case 0x1B: // ENUM
        return offset + valueArg + 1;
      case 0x17: // VALUE_STRING
        final count = valueArg + 1;
        if (count <= 4 && offset + count <= bytes.length) {
          var idx = 0;
          for (var b = 0; b < count; b++) {
            idx |= bytes[offset + b] << (8 * b);
          }
          onString(idx);
        }
        return offset + count;
      case 0x1C: // VALUE_ARRAY
        return _readEncodedArrayStrings(offset, onString, depth + 1);
      case 0x1D: // VALUE_ANNOTATION
        if (depth > 4) return bytes.length;
        final (_, afterType) = _readUleb128(offset);
        final (count, start) = _readUleb128(afterType);
        if (count < 0 || count > 256) return bytes.length;
        var pos = start;
        for (var i = 0; i < count && pos < bytes.length; i++) {
          final (_, afterName) = _readUleb128(pos);
          pos = _readEncodedValue(afterName, onString, depth + 1);
        }
        return pos;
      case 0x1E: // VALUE_NULL
      case 0x1F: // VALUE_BOOLEAN
        return offset;
      default:
        return bytes.length;
    }
  }

  void _scanClassMethods(
    int classDataOff,
    _DexClassExtraction out,
    void Function(String?) addStr,
  ) {
    final (staticFieldsSize, p1) = _readUleb128(classDataOff);
    final (instanceFieldsSize, p2) = _readUleb128(p1);
    final (directMethodsSize, p3) = _readUleb128(p2);
    final (virtualMethodsSize, p4) = _readUleb128(p3);
    if (staticFieldsSize < 0 ||
        instanceFieldsSize < 0 ||
        directMethodsSize < 0 ||
        virtualMethodsSize < 0 ||
        staticFieldsSize + instanceFieldsSize > 8192 ||
        directMethodsSize + virtualMethodsSize > 8192) {
      return;
    }
    var pos = p4;
    for (final count in [staticFieldsSize, instanceFieldsSize]) {
      var fieldIdx = 0;
      for (var i = 0; i < count && pos < bytes.length; i++) {
        final (delta, a) = _readUleb128(pos);
        final (_, b) = _readUleb128(a);
        pos = b;
        if (delta < 0) break;
        fieldIdx += delta;
        final fType = _readFieldType(fieldIdx);
        if (fType != null) {
          out.referencedDescriptors.add(fType);
        }
      }
    }

    final methods = <_DexMethodCode>[];
    for (final count in [directMethodsSize, virtualMethodsSize]) {
      var methodIdx = 0;
      for (var i = 0; i < count && pos < bytes.length; i++) {
        final (delta, a) = _readUleb128(pos);
        final (_, b) = _readUleb128(a);
        final (codeOff, c) = _readUleb128(b);
        pos = c;
        if (delta < 0) break;
        methodIdx += delta;
        if (codeOff <= 0 || codeOff + 16 > bytes.length) continue;
        final insnsSize = _u32(codeOff + 12);
        if (insnsSize == null ||
            insnsSize <= 0 ||
            insnsSize > 65536 ||
            codeOff + 16 + insnsSize * 2 > bytes.length) {
          continue;
        }
        final info = _readMethodInfo(methodIdx);
        methods.add(_DexMethodCode(
          name: info?.name ?? '',
          protoIdx: info?.protoIdx ?? -1,
          codeOff: codeOff,
          insnsSize: insnsSize,
        ));
      }
    }

    // Pass 1: Capture `fill-array-data` (`0x26` -> `0x0300`) byte[] and short[] payloads
    // (including `<clinit>` short[] string tables used by Dex2C/FTY obfuscators).
    List<int>? classShortTable;
    final allByteArrays = <Uint8List>[];

    for (final m in methods) {
      final codeStart = m.codeOff + 16;
      var pc = 0;
      while (pc < m.insnsSize) {
        final width = _insnWidth(codeStart, pc, m.insnsSize);
        if (width <= 0) break;
        final w0 = view.getUint16(codeStart + pc * 2, Endian.little);
        final op = w0 & 0xFF;
        if (w0 != 0x0100 && w0 != 0x0200 && w0 != 0x0300 && op == 0x26) {
          final rel = _s32(codeStart + pc * 2 + 2);
          if (rel != null) {
            final payloadUnit = pc + rel;
            if (payloadUnit >= 0 && payloadUnit + 4 <= m.insnsSize) {
              final pOff = codeStart + payloadUnit * 2;
              if (_u16(pOff) == 0x0300) {
                final elemWidth = _u16(pOff + 2) ?? 0;
                final elemCount = _u32(pOff + 4) ?? 0;
                if (elemWidth == 2 &&
                    elemCount > 0 &&
                    elemCount <= 8192 &&
                    pOff + 8 + elemCount * 2 <= bytes.length) {
                  final shorts = List<int>.generate(
                    elemCount,
                    (i) => view.getUint16(pOff + 8 + i * 2, Endian.little),
                    growable: false,
                  );
                  if (m.name == '<clinit>' && classShortTable == null) {
                    classShortTable = shorts;
                  }
                  _extractStringsFromShortArray(shorts, addStr);
                } else if (elemWidth == 1 &&
                    elemCount > 0 &&
                    elemCount <= 16384 &&
                    pOff + 8 + elemCount <= bytes.length) {
                  final arr = Uint8List.fromList(
                    Uint8List.sublistView(bytes, pOff + 8, pOff + 8 + elemCount),
                  );
                  allByteArrays.add(arr);
                  _extractStringsFromByteArray(arr, addStr);
                }
              }
            }
          }
        }
        pc += width;
      }
    }

    // Pairwise XOR between neighboring byte[] arrays (obfuscated payload + 4..32-byte key).
    if (allByteArrays.length >= 2) {
      final smallKeys = allByteArrays
          .where((a) => a.length >= 4 && a.length <= 32)
          .take(12)
          .toList(growable: false);
      for (final payload in allByteArrays) {
        if (payload.length < 8 || payload.length > 2048) continue;
        for (final key in smallKeys) {
          if (identical(key, payload)) continue;
          final xored = Uint8List(payload.length);
          for (var i = 0; i < payload.length; i++) {
            xored[i] = payload[i] ^ key[i % key.length];
          }
          final text = _validateReadableDecodedAscii(xored);
          if (text != null) addStr(text);
        }
      }
    }

    // Pass 2: Walk methods for const-string, referenced companion classes,
    // Dex2C short[] XOR slice calls, and crypto-context strings.
    var classHasCryptoCue = false;
    for (final m in methods) {
      final codeStart = m.codeOff + 16;
      final methodStrings = <String>[];
      var hasCryptoCue = false;
      final regs = <int, int>{};
      Map<int, int>? headerRegs;
      var pc = 0;

      while (pc < m.insnsSize) {
        final width = _insnWidth(codeStart, pc, m.insnsSize);
        if (width <= 0) break;
        final ins = codeStart + pc * 2;
        final w0 = view.getUint16(ins, Endian.little);
        final op = w0 & 0xFF;

        if (w0 != 0x0100 && w0 != 0x0200 && w0 != 0x0300) {
          switch (op) {
            case 0x1A: // const-string vAA, string@BBBB
              final strIdx = _u16(ins + 2);
              if (strIdx != null) {
                final s = stringAt(strIdx);
                if (s != null && s.isNotEmpty) {
                  methodStrings.add(s);
                  final lower = s.toLowerCase();
                  if (JarDexInspector._cryptoCueTokens.any(lower.contains)) {
                    hasCryptoCue = true;
                  }
                }
              }
              regs.remove(w0 >> 8);
              break;

            case 0x1B: // const-string/jumbo vAA, string@BBBBBBBB
              final strIdx = _u32(ins + 2);
              if (strIdx != null) {
                final s = stringAt(strIdx);
                if (s != null && s.isNotEmpty) {
                  methodStrings.add(s);
                  final lower = s.toLowerCase();
                  if (JarDexInspector._cryptoCueTokens.any(lower.contains)) {
                    hasCryptoCue = true;
                  }
                }
              }
              regs.remove(w0 >> 8);
              break;

            case 0x12: // const/4
              var v = (w0 >> 12) & 0xF;
              if (v >= 8) v -= 16;
              regs[(w0 >> 8) & 0xF] = v;
              break;

            case 0x13: // const/16
              final raw = _u16(ins + 2);
              if (raw != null) {
                regs[w0 >> 8] = raw >= 0x8000 ? raw - 0x10000 : raw;
              }
              break;

            case 0x14: // const
              final v = _s32(ins + 2);
              if (v != null) regs[w0 >> 8] = v;
              break;

            case 0x15: // const/high16
              final raw = _u16(ins + 2);
              if (raw != null) {
                final signed = (raw << 16);
                regs[w0 >> 8] = signed >= 0x80000000 ? signed - 0x100000000 : signed;
              }
              break;

            case 0x01: // move
              final dst = (w0 >> 8) & 0xF;
              final src = (w0 >> 12) & 0xF;
              if (regs.containsKey(src)) {
                regs[dst] = regs[src]!;
              } else {
                regs.remove(dst);
              }
              break;

            case 0x02: // move/from16
              final src = _u16(ins + 2);
              if (src != null) {
                final dst = w0 >> 8;
                if (regs.containsKey(src)) {
                  regs[dst] = regs[src]!;
                } else {
                  regs.remove(dst);
                }
              }
              break;

            case 0x03: // move/16
              final dst = _u16(ins + 2);
              final src = _u16(ins + 4);
              if (dst != null && src != null) {
                if (regs.containsKey(src)) {
                  regs[dst] = regs[src]!;
                } else {
                  regs.remove(dst);
                }
              }
              break;

            case 0x0A:
            case 0x0C:
              regs.remove(w0 >> 8);
              break;

            case 0x1C: // const-class
            case 0x22: // new-instance
              final typeIdx = _u16(ins + 2);
              if (typeIdx != null) {
                final desc = typeDescriptor(typeIdx);
                if (desc != null && desc.isNotEmpty) {
                  out.referencedDescriptors.add(desc);
                  final lowerDesc = desc.toLowerCase();
                  if (lowerDesc.contains('crypto') ||
                      lowerDesc.contains('cipher')) {
                    hasCryptoCue = true;
                  }
                }
              }
              regs.remove(w0 >> 8);
              break;

            case 0x2B:
            case 0x2C:
              headerRegs ??= Map<int, int>.of(regs);
              break;

            case 0x28:
            case 0x29:
            case 0x2A:
            case 0x0E:
            case 0x0F:
            case 0x10:
            case 0x11:
            case 0x27:
              if (headerRegs != null) {
                regs
                  ..clear()
                  ..addAll(headerRegs);
              }
              break;

            default:
              if (op >= 0x52 && op <= 0x6D) {
                // Field ops
                final fIdx = _u16(ins + 2);
                if (fIdx != null) {
                  final owner = _readFieldOwner(fIdx);
                  if (owner != null && owner.isNotEmpty) {
                    out.referencedDescriptors.add(owner);
                  }
                }
              } else if ((op >= 0x6E && op <= 0x72) ||
                  (op >= 0x74 && op <= 0x78)) {
                // invoke-*
                final mIdx = _u16(ins + 2);
                final mInfo = mIdx != null ? _readMethodInfo(mIdx) : null;
                if (mInfo != null) {
                  out.referencedDescriptors.add(mInfo.owner);
                  final lowerOwner = mInfo.owner.toLowerCase();
                  final lowerName = mInfo.name.toLowerCase();
                  if (lowerOwner.contains('crypto') ||
                      lowerOwner.contains('cipher') ||
                      lowerName.contains('aes') ||
                      lowerName.contains('decrypt') ||
                      lowerName.contains('encrypt')) {
                    hasCryptoCue = true;
                  }
                  // Decode Dex2C/FTY `short[]` XOR string slices: `Ljava/lang/String;([S,I,I,I)`
                  if (classShortTable != null &&
                      (op == 0x71 || op == 0x77) &&
                      pc + 2 < m.insnsSize &&
                      _readProtoSignature(mInfo.protoIdx) ==
                          'Ljava/lang/String;([S,I,I,I)') {
                    int? rS;
                    int? rL;
                    int? rM;
                    if (op == 0x71 && ((w0 >> 12) & 0xF) == 4) {
                      final w2 = _u16(ins + 4);
                      if (w2 != null) {
                        rS = (w2 >> 4) & 0xF;
                        rL = (w2 >> 8) & 0xF;
                        rM = (w2 >> 12) & 0xF;
                      }
                    } else if (op == 0x77 && (w0 >> 8) == 4) {
                      final baseReg = _u16(ins + 4);
                      if (baseReg != null) {
                        rS = baseReg + 1;
                        rL = baseReg + 2;
                        rM = baseReg + 3;
                      }
                    }
                    if (rS != null && rL != null && rM != null) {
                      final st = regs[rS];
                      final ln = regs[rL];
                      final rawMk = regs[rM];
                      if (st != null &&
                          ln != null &&
                          rawMk != null &&
                          st >= 0 &&
                          ln > 0 &&
                          st + ln <= classShortTable.length) {
                        final mk = rawMk & 0xFFFF;
                        final chars = List<int>.generate(
                          ln,
                          (i) => (classShortTable![st + i] ^ mk) & 0xFFFF,
                          growable: false,
                        );
                        final decoded = String.fromCharCodes(chars);
                        if (decoded.isNotEmpty) {
                          methodStrings.add(decoded);
                          final lowerDec = decoded.toLowerCase();
                          if (JarDexInspector._cryptoCueTokens
                              .any(lowerDec.contains)) {
                            hasCryptoCue = true;
                          }
                        }
                      }
                    }
                  }
                }
              }
              break;
          }
        }
        pc += width;
      }

      for (final s in methodStrings) {
        addStr(s);
      }
      if (hasCryptoCue) {
        classHasCryptoCue = true;
        out.cryptoContextStrings.addAll(methodStrings);
      }
    }

    if (classHasCryptoCue) {
      out.cryptoContextStrings.addAll(out.strings);
    }
  }

  int _insnWidth(int codeStart, int pc, int insnsSize) {
    if (pc < 0 || pc >= insnsSize) return 0;
    final ins = codeStart + pc * 2;
    final w0 = view.getUint16(ins, Endian.little);
    final opcode = w0 & 0xFF;
    if (opcode == 0x00 && w0 != 0x0000) {
      if (w0 == 0x0100 && pc + 1 < insnsSize) {
        final size = view.getUint16(ins + 2, Endian.little);
        return 4 + size * 2;
      }
      if (w0 == 0x0200 && pc + 1 < insnsSize) {
        final size = view.getUint16(ins + 2, Endian.little);
        return 2 + size * 4;
      }
      if (w0 == 0x0300 && pc + 3 < insnsSize) {
        final elemWidth = view.getUint16(ins + 2, Endian.little);
        final elemCount = view.getUint32(ins + 4, Endian.little);
        if (elemWidth == 0 || elemWidth > 16 || elemCount > 1000000) return 0;
        return 4 + ((elemCount * elemWidth + 1) ~/ 2);
      }
    }
    final w = _dalvikOpcodeUnits[opcode];
    return w > 0 ? w : 1;
  }

  static void _extractStringsFromByteArray(
    Uint8List raw,
    void Function(String?) addStr,
  ) {
    if (raw.length < 4) return;
    final direct = _validateReadableDecodedAscii(raw);
    if (direct != null) {
      addStr(direct);
      return;
    }
    if (raw.length > 2048) return;
    final decoded = Uint8List(raw.length);
    for (var key = 1; key <= 255; key++) {
      var printable = true;
      for (var i = 0; i < raw.length; i++) {
        final b = raw[i] ^ key;
        if (b < 0x20 || b > 0x7E) {
          if (b != 0x09 && b != 0x0A && b != 0x0D) {
            printable = false;
            break;
          }
        }
        decoded[i] = b;
      }
      if (printable) {
        final text = _validateReadableDecodedAscii(decoded);
        if (text != null) {
          addStr(text);
          return;
        }
      }
    }
  }

  static void _extractStringsFromShortArray(
    List<int> raw,
    void Function(String?) addStr,
  ) {
    if (raw.length < 4) return;
    if (raw.length <= 512 && raw.every((c) => c >= 0x20 && c <= 0x7E)) {
      final s = String.fromCharCodes(raw);
      if (_isInterestingPayloadString(s)) {
        addStr(s);
      }
      return;
    }
    if (raw.length > 256) return;
    const probePrefixes = <List<int>>[
      [0x68, 0x74, 0x74, 0x70], // "http"
      [0x4D, 0x6F, 0x7A, 0x69], // "Mozi"
      [0x2F, 0x61, 0x70, 0x69], // "/api"
    ];
    for (final prefix in probePrefixes) {
      final mask = raw[0] ^ prefix[0];
      if (mask == 0) continue;
      if ((raw[1] ^ mask) == prefix[1] &&
          (raw[2] ^ mask) == prefix[2] &&
          (raw[3] ^ mask) == prefix[3]) {
        final chars = List<int>.generate(
          raw.length,
          (i) => (raw[i] ^ mask) & 0xFFFF,
          growable: false,
        );
        if (chars.every((c) => c >= 0x20 && c <= 0x7E)) {
          final s = String.fromCharCodes(chars);
          if (_isInterestingPayloadString(s)) {
            addStr(s);
            return;
          }
        }
      }
    }
  }

  static String? _validateReadableDecodedAscii(Uint8List bytes) {
    var end = bytes.length;
    while (end > 0 && bytes[end - 1] == 0) {
      end--;
    }
    if (end < 4) return null;
    try {
      final text = utf8.decode(Uint8List.sublistView(bytes, 0, end)).trim();
      return _isInterestingPayloadString(text) ? text : null;
    } catch (_) {
      return null;
    }
  }

  static bool _isInterestingPayloadString(String text) {
    if (text.length < 4) return false;
    final lower = text.toLowerCase();
    return lower.contains('http://') ||
        lower.contains('https://') ||
        lower.contains('/api.php') ||
        lower.contains('/xgapp.php') ||
        lower.contains('initv119') ||
        lower.contains('initv120') ||
        lower.contains('qijiappapi') ||
        lower.contains('getappapi') ||
        lower.contains('user-agent') ||
        lower.contains('mozilla/') ||
        lower.contains('okhttp/') ||
        (text.startsWith('{') && text.endsWith('}'));
  }

  /// Standard Dalvik bytecode instruction width in 16-bit code units (opcodes 0x00..0xFF).
  static const List<int> _dalvikOpcodeUnits = <int>[
    // 0x00..0x0F
    1, 1, 2, 3, 1, 2, 3, 1, 2, 3, 1, 1, 1, 1, 1, 1,
    // 0x10..0x1F
    1, 1, 1, 2, 3, 2, 2, 3, 5, 2, 2, 3, 2, 1, 1, 2,
    // 0x20..0x2F
    2, 1, 2, 2, 3, 3, 3, 1, 1, 2, 3, 3, 3, 2, 2, 2,
    // 0x30..0x3F
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1,
    // 0x40..0x4F
    1, 1, 1, 1, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    // 0x50..0x5F
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    // 0x60..0x6F
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 3,
    // 0x70..0x7F
    3, 3, 3, 1, 3, 3, 3, 3, 3, 1, 1, 1, 1, 1, 1, 1,
    // 0x80..0x8F
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    // 0x90..0x9F
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    // 0xA0..0xAF
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    // 0xB0..0xBF
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    // 0xC0..0xCF
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    // 0xD0..0xDF
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    // 0xE0..0xEF
    2, 2, 2, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    // 0xF0..0xFF
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 4, 4, 3, 3, 2, 2,
  ];
}
