// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';

/// User-supplied TMDB runtime configuration.
///
/// Marco Movie never bundles or hardcodes TMDB credentials. Users may provide
/// either a TMDB v3 32-character API key (sent as `api_key=...`) or a TMDB v4
/// JWT Read Access Token (sent as `Authorization: Bearer ...`), plus optional
/// custom API and image reverse-proxy base URLs.
class TmdbConfig {
  static const String defaultApiBaseUrl = 'https://api.themoviedb.org';
  static const String defaultImageBaseUrl = 'https://image.tmdb.org';
  static const String defaultLanguage = 'zh-CN';

  final bool enabled;
  final String apiKey;
  final String apiBaseUrl;
  final String imageBaseUrl;
  final String language;

  const TmdbConfig({
    this.enabled = true,
    this.apiKey = '',
    this.apiBaseUrl = defaultApiBaseUrl,
    this.imageBaseUrl = defaultImageBaseUrl,
    this.language = defaultLanguage,
  });

  /// Returns true if [raw] parses as a valid `http://` or `https://` URL with
  /// a non-empty host.
  static bool isValidHttpUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return false;
    final uri = Uri.tryParse(trimmed);
    if (uri == null) return false;
    final scheme = uri.scheme.toLowerCase();
    return (scheme == 'http' || scheme == 'https') && uri.host.isNotEmpty;
  }

  /// Trims whitespace and trailing slashes from [raw], validating `http`/`https`
  /// and falling back to [fallback] if blank or invalid.
  static String normalizeBaseUrl(
    String raw, {
    required String fallback,
  }) {
    var s = raw.trim();
    if (s.isEmpty) return fallback;
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (!isValidHttpUrl(s)) return fallback;
    return s;
  }

  /// Trimmed credential string.
  String get trimmedApiKey => apiKey.trim();

  /// Raw token value with any leading `Bearer ` prefix stripped.
  String get bearerToken {
    final raw = trimmedApiKey;
    final lower = raw.toLowerCase();
    if (lower == 'bearer') return '';
    if (lower.startsWith('bearer ')) {
      return raw.substring(7).trim();
    }
    return raw;
  }

  /// True when TMDB integration is enabled and a non-empty key/token is set.
  bool get isConfigured => enabled && bearerToken.isNotEmpty;

  /// Auto-detects TMDB v4 Bearer Read Access Tokens (`Bearer ...`, 3-segment
  /// JWT starting with `eyJ...`, or tokens longer than 48 characters) vs v3
  /// query-parameter API keys.
  bool get isBearerToken {
    final raw = trimmedApiKey;
    if (raw.isEmpty) return false;
    final lower = raw.toLowerCase();
    if (lower == 'bearer' || lower.startsWith('bearer ')) {
      return true;
    }
    final segments = raw.split('.');
    if (segments.length == 3 &&
        raw.startsWith('eyJ') &&
        segments.every((s) => s.isNotEmpty)) {
      return true;
    }
    return raw.length > 48;
  }

  /// Validated API base URL without trailing slash.
  String get normalizedApiBaseUrl => normalizeBaseUrl(
        apiBaseUrl,
        fallback: defaultApiBaseUrl,
      );

  /// Validated image CDN base URL without trailing slash.
  String get normalizedImageBaseUrl => normalizeBaseUrl(
        imageBaseUrl,
        fallback: defaultImageBaseUrl,
      );

  /// Effective BCP-47 language tag (defaults to `zh-CN`).
  String get normalizedLanguage {
    final l = language.trim();
    return l.isNotEmpty ? l : defaultLanguage;
  }

  /// Returns a copy with all URLs, key, and language normalized.
  TmdbConfig normalized() => TmdbConfig(
        enabled: enabled,
        apiKey: trimmedApiKey,
        apiBaseUrl: normalizedApiBaseUrl,
        imageBaseUrl: normalizedImageBaseUrl,
        language: normalizedLanguage,
      );

  TmdbConfig copyWith({
    bool? enabled,
    String? apiKey,
    String? apiBaseUrl,
    String? imageBaseUrl,
    String? language,
  }) {
    return TmdbConfig(
      enabled: enabled ?? this.enabled,
      apiKey: apiKey ?? this.apiKey,
      apiBaseUrl: apiBaseUrl ?? this.apiBaseUrl,
      imageBaseUrl: imageBaseUrl ?? this.imageBaseUrl,
      language: language ?? this.language,
    );
  }

  Map<String, dynamic> toJson({bool includeApiKey = true}) => <String, dynamic>{
        'enabled': enabled,
        if (includeApiKey) 'apiKey': trimmedApiKey,
        'apiBaseUrl': normalizedApiBaseUrl,
        'imageBaseUrl': normalizedImageBaseUrl,
        'language': normalizedLanguage,
      };

  factory TmdbConfig.fromJson(Map<String, dynamic> json) {
    return TmdbConfig(
      enabled: json['enabled'] != false,
      apiKey: (json['apiKey'] ?? '').toString().trim(),
      apiBaseUrl: normalizeBaseUrl(
        (json['apiBaseUrl'] ?? '').toString(),
        fallback: defaultApiBaseUrl,
      ),
      imageBaseUrl: normalizeBaseUrl(
        (json['imageBaseUrl'] ?? '').toString(),
        fallback: defaultImageBaseUrl,
      ),
      language: (json['language'] ?? '').toString().trim().isNotEmpty
          ? (json['language'] ?? '').toString().trim()
          : defaultLanguage,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TmdbConfig &&
        other.enabled == enabled &&
        other.trimmedApiKey == trimmedApiKey &&
        other.normalizedApiBaseUrl == normalizedApiBaseUrl &&
        other.normalizedImageBaseUrl == normalizedImageBaseUrl &&
        other.normalizedLanguage == normalizedLanguage;
  }

  @override
  int get hashCode => Object.hash(
        enabled,
        trimmedApiKey,
        normalizedApiBaseUrl,
        normalizedImageBaseUrl,
        normalizedLanguage,
      );
}

/// Resolved TMDB poster/backdrop artwork & metadata match.
class TmdbArtworkMatch {
  final int tmdbId;
  final String mediaType; // 'tv' or 'movie'
  final String title;
  final String originalTitle;
  final String year;
  final String posterPath;
  final String backdropPath;
  final String landscapePosterPath;
  final String cleanBackdropPath;
  final String clearLogoPath;
  final String posterUrl;
  final String backdropUrl;
  final String landscapePosterUrl;
  final String cleanBackdropUrl;
  final String clearLogoUrl;
  final String overview;
  final double? voteAverage;
  final int? episodeCount;

  const TmdbArtworkMatch({
    required this.tmdbId,
    required this.mediaType,
    required this.title,
    this.originalTitle = '',
    this.year = '',
    this.posterPath = '',
    this.backdropPath = '',
    this.landscapePosterPath = '',
    this.cleanBackdropPath = '',
    this.clearLogoPath = '',
    this.posterUrl = '',
    this.backdropUrl = '',
    this.landscapePosterUrl = '',
    this.cleanBackdropUrl = '',
    this.clearLogoUrl = '',
    this.overview = '',
    this.voteAverage,
    this.episodeCount,
  });

  bool get isTv => mediaType == 'tv';
  bool get hasPoster => posterUrl.isNotEmpty;
  bool get hasBackdrop => backdropUrl.isNotEmpty;
  bool get hasLandscapePoster => landscapePosterUrl.isNotEmpty;
  bool get hasCleanBackdrop => cleanBackdropUrl.isNotEmpty;
  bool get hasClearLogo => clearLogoUrl.isNotEmpty;
  bool get hasArtwork =>
      hasPoster || hasBackdrop || hasLandscapePoster || hasCleanBackdrop;

  /// Guaranteed horizontal (16:9) artwork URL: prefers localized HD landscape
  /// poster (`landscapePosterUrl`), falling back to landscape still
  /// (`backdropUrl`), and NEVER returning a vertical 2:3 `posterUrl`.
  String get effectiveLandscapeUrl =>
      landscapePosterUrl.isNotEmpty ? landscapePosterUrl : backdropUrl;

  /// Best textless 16:9 backdrop URL for stylized ClearLogo hero cards:
  /// prefers strictly textless `cleanBackdropUrl` (`iso_639_1 == null`, `w1280`),
  /// falling back to `backdropUrl` and then `landscapePosterUrl`.
  String get bestTextlessBackdropUrl => cleanBackdropUrl.isNotEmpty
      ? cleanBackdropUrl
      : (backdropUrl.isNotEmpty ? backdropUrl : landscapePosterUrl);

  TmdbArtworkMatch copyWith({
    int? tmdbId,
    String? mediaType,
    String? title,
    String? originalTitle,
    String? year,
    String? posterPath,
    String? backdropPath,
    String? landscapePosterPath,
    String? cleanBackdropPath,
    String? clearLogoPath,
    String? posterUrl,
    String? backdropUrl,
    String? landscapePosterUrl,
    String? cleanBackdropUrl,
    String? clearLogoUrl,
    String? overview,
    double? voteAverage,
    int? episodeCount,
  }) {
    return TmdbArtworkMatch(
      tmdbId: tmdbId ?? this.tmdbId,
      mediaType: mediaType ?? this.mediaType,
      title: title ?? this.title,
      originalTitle: originalTitle ?? this.originalTitle,
      year: year ?? this.year,
      posterPath: posterPath ?? this.posterPath,
      backdropPath: backdropPath ?? this.backdropPath,
      landscapePosterPath: landscapePosterPath ?? this.landscapePosterPath,
      cleanBackdropPath: cleanBackdropPath ?? this.cleanBackdropPath,
      clearLogoPath: clearLogoPath ?? this.clearLogoPath,
      posterUrl: posterUrl ?? this.posterUrl,
      backdropUrl: backdropUrl ?? this.backdropUrl,
      landscapePosterUrl: landscapePosterUrl ?? this.landscapePosterUrl,
      cleanBackdropUrl: cleanBackdropUrl ?? this.cleanBackdropUrl,
      clearLogoUrl: clearLogoUrl ?? this.clearLogoUrl,
      overview: overview ?? this.overview,
      voteAverage: voteAverage ?? this.voteAverage,
      episodeCount: episodeCount ?? this.episodeCount,
    );
  }

  /// Rebuilds [posterUrl], [backdropUrl], [landscapePosterUrl],
  /// [cleanBackdropUrl] (strictly `w1280`), and [clearLogoUrl] (strictly `w500`)
  /// against [imageBaseUrl] and target sizes when relative TMDB paths exist.
  TmdbArtworkMatch withImageBaseUrl(
    String imageBaseUrl, {
    String posterSize = TmdbArtworkService.defaultPosterSize,
    String backdropSize = TmdbArtworkService.defaultBackdropSize,
  }) {
    final nextPoster = posterPath.isNotEmpty
        ? TmdbArtworkService.buildImageUrl(
            imageBaseUrl,
            posterPath,
            size: posterSize,
          )
        : posterUrl;
    final nextBackdrop = backdropPath.isNotEmpty
        ? TmdbArtworkService.buildImageUrl(
            imageBaseUrl,
            backdropPath,
            size: backdropSize,
          )
        : backdropUrl;
    final nextLandscapePoster = landscapePosterPath.isNotEmpty
        ? TmdbArtworkService.buildImageUrl(
            imageBaseUrl,
            landscapePosterPath,
            size: backdropSize,
          )
        : landscapePosterUrl;
    final nextCleanBackdrop = cleanBackdropPath.isNotEmpty
        ? TmdbArtworkService.buildImageUrl(
            imageBaseUrl,
            cleanBackdropPath,
            size: TmdbArtworkService.cleanBackdropSize,
          )
        : cleanBackdropUrl;
    final nextClearLogo = clearLogoPath.isNotEmpty
        ? TmdbArtworkService.buildImageUrl(
            imageBaseUrl,
            clearLogoPath,
            size: TmdbArtworkService.clearLogoSize,
          )
        : clearLogoUrl;
    if (nextPoster == posterUrl &&
        nextBackdrop == backdropUrl &&
        nextLandscapePoster == landscapePosterUrl &&
        nextCleanBackdrop == cleanBackdropUrl &&
        nextClearLogo == clearLogoUrl) {
      return this;
    }
    return copyWith(
      posterUrl: nextPoster,
      backdropUrl: nextBackdrop,
      landscapePosterUrl: nextLandscapePoster,
      cleanBackdropUrl: nextCleanBackdrop,
      clearLogoUrl: nextClearLogo,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'tmdbId': tmdbId,
        'mediaType': mediaType,
        'title': title,
        'originalTitle': originalTitle,
        'year': year,
        'posterPath': posterPath,
        'backdropPath': backdropPath,
        'landscapePosterPath': landscapePosterPath,
        if (cleanBackdropPath.isNotEmpty)
          'cleanBackdropPath': cleanBackdropPath,
        if (clearLogoPath.isNotEmpty) 'clearLogoPath': clearLogoPath,
        'posterUrl': posterUrl,
        'backdropUrl': backdropUrl,
        'landscapePosterUrl': landscapePosterUrl,
        if (cleanBackdropUrl.isNotEmpty) 'cleanBackdropUrl': cleanBackdropUrl,
        if (clearLogoUrl.isNotEmpty) 'clearLogoUrl': clearLogoUrl,
        'overview': overview,
        if (voteAverage != null) 'voteAverage': voteAverage,
        if (episodeCount != null) 'episodeCount': episodeCount,
      };

  factory TmdbArtworkMatch.fromJson(
    Map<String, dynamic> json, {
    String imageBaseUrl = TmdbConfig.defaultImageBaseUrl,
    String posterSize = TmdbArtworkService.defaultPosterSize,
    String backdropSize = TmdbArtworkService.defaultBackdropSize,
  }) {
    final id = (json['tmdbId'] as num?)?.toInt() ??
        int.tryParse((json['tmdbId'] ?? '').toString()) ??
        0;
    final rawType = (json['mediaType'] ?? '').toString().trim().toLowerCase();
    final mediaType = rawType == 'movie' ? 'movie' : 'tv';
    final posterPath = (json['posterPath'] ?? '').toString().trim();
    final backdropPath = (json['backdropPath'] ?? '').toString().trim();
    final landscapePosterPath =
        (json['landscapePosterPath'] ?? '').toString().trim();
    final cleanBackdropPath =
        (json['cleanBackdropPath'] ?? '').toString().trim();
    final clearLogoPath = (json['clearLogoPath'] ?? '').toString().trim();
    final rawPosterUrl = (json['posterUrl'] ?? '').toString().trim();
    final rawBackdropUrl = (json['backdropUrl'] ?? '').toString().trim();
    final rawLandscapePosterUrl =
        (json['landscapePosterUrl'] ?? '').toString().trim();
    final rawCleanBackdropUrl =
        (json['cleanBackdropUrl'] ?? '').toString().trim();
    final rawClearLogoUrl = (json['clearLogoUrl'] ?? '').toString().trim();
    final rawVote = json['voteAverage'];
    final vote = rawVote is num
        ? rawVote.toDouble()
        : (rawVote != null ? double.tryParse(rawVote.toString()) : null);
    final rawEps = json['episodeCount'];
    final eps = rawEps is num
        ? rawEps.toInt()
        : (rawEps != null ? int.tryParse(rawEps.toString()) : null);
    return TmdbArtworkMatch(
      tmdbId: id,
      mediaType: mediaType,
      title: (json['title'] ?? '').toString().trim(),
      originalTitle: (json['originalTitle'] ?? '').toString().trim(),
      year: (json['year'] ?? '').toString().trim(),
      posterPath: posterPath,
      backdropPath: backdropPath,
      landscapePosterPath: landscapePosterPath,
      cleanBackdropPath: cleanBackdropPath,
      clearLogoPath: clearLogoPath,
      posterUrl: rawPosterUrl.isNotEmpty
          ? rawPosterUrl
          : TmdbArtworkService.buildImageUrl(
              imageBaseUrl,
              posterPath,
              size: posterSize,
            ),
      backdropUrl: rawBackdropUrl.isNotEmpty
          ? rawBackdropUrl
          : TmdbArtworkService.buildImageUrl(
              imageBaseUrl,
              backdropPath,
              size: backdropSize,
            ),
      landscapePosterUrl: rawLandscapePosterUrl.isNotEmpty
          ? rawLandscapePosterUrl
          : TmdbArtworkService.buildImageUrl(
              imageBaseUrl,
              landscapePosterPath,
              size: backdropSize,
            ),
      cleanBackdropUrl: rawCleanBackdropUrl.isNotEmpty
          ? rawCleanBackdropUrl
          : TmdbArtworkService.buildImageUrl(
              imageBaseUrl,
              cleanBackdropPath,
              size: TmdbArtworkService.cleanBackdropSize,
            ),
      clearLogoUrl: rawClearLogoUrl.isNotEmpty
          ? rawClearLogoUrl
          : TmdbArtworkService.buildImageUrl(
              imageBaseUrl,
              clearLogoPath,
              size: TmdbArtworkService.clearLogoSize,
            ),
      overview: (json['overview'] ?? '').toString().trim(),
      voteAverage: (vote != null && vote > 0 && vote <= 10) ? vote : null,
      episodeCount: (eps != null && eps > 0) ? eps : null,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is TmdbArtworkMatch &&
        other.tmdbId == tmdbId &&
        other.mediaType == mediaType &&
        other.title == title &&
        other.originalTitle == originalTitle &&
        other.year == year &&
        other.posterPath == posterPath &&
        other.backdropPath == backdropPath &&
        other.landscapePosterPath == landscapePosterPath &&
        other.cleanBackdropPath == cleanBackdropPath &&
        other.clearLogoPath == clearLogoPath &&
        other.posterUrl == posterUrl &&
        other.backdropUrl == backdropUrl &&
        other.landscapePosterUrl == landscapePosterUrl &&
        other.cleanBackdropUrl == cleanBackdropUrl &&
        other.clearLogoUrl == clearLogoUrl &&
        other.overview == overview &&
        other.voteAverage == voteAverage &&
        other.episodeCount == episodeCount;
  }

  @override
  int get hashCode => Object.hash(
        tmdbId,
        mediaType,
        title,
        originalTitle,
        year,
        posterPath,
        backdropPath,
        landscapePosterPath,
        cleanBackdropPath,
        clearLogoPath,
        posterUrl,
        backdropUrl,
        landscapePosterUrl,
        cleanBackdropUrl,
        clearLogoUrl,
        overview,
        voteAverage,
        episodeCount,
      );
}

/// Textless 16:9 backdrop (`w1280`, never `/original`) and official transparent
/// PNG ClearLogo (`w500`) resolved from TMDB `/3/{tv|movie}/{id}/images`.
class TmdbCleanHeroAssets {
  final int tmdbId;
  final String mediaType; // 'tv' or 'movie'
  final String cleanBackdropUrl;
  final bool isStrictlyTextless;
  final String clearLogoUrl;
  final String clearLogoLanguage;
  final String posterUrl;

  const TmdbCleanHeroAssets({
    required this.tmdbId,
    required this.mediaType,
    this.cleanBackdropUrl = '',
    this.isStrictlyTextless = false,
    this.clearLogoUrl = '',
    this.clearLogoLanguage = '',
    this.posterUrl = '',
  });

  bool get hasCleanBackdrop => cleanBackdropUrl.isNotEmpty;
  bool get hasClearLogo => clearLogoUrl.isNotEmpty;
}

/// Descriptor for a single item in [TmdbArtworkService.enrichArtworkBatch].
class TmdbArtworkQuery {
  final String key;
  final String title;
  final String year;
  final bool? preferTv;

  const TmdbArtworkQuery({
    required this.key,
    required this.title,
    this.year = '',
    this.preferTv,
  });
}

class _RawTmdbCandidate {
  final TmdbArtworkMatch match;
  final double popularity;
  final int orderIndex;

  const _RawTmdbCandidate({
    required this.match,
    required this.popularity,
    required this.orderIndex,
  });

  _RawTmdbCandidate copyWith({TmdbArtworkMatch? match}) {
    return _RawTmdbCandidate(
      match: match ?? this.match,
      popularity: popularity,
      orderIndex: orderIndex,
    );
  }
}

class _EndpointFetchResult {
  final bool succeeded;
  final List<_RawTmdbCandidate> items;

  const _EndpointFetchResult({
    required this.succeeded,
    required this.items,
  });
}

class _LandscapeCandidate {
  final String filePath;
  final int width;
  final double voteAverage;
  final int voteCount;

  const _LandscapeCandidate({
    required this.filePath,
    required this.width,
    required this.voteAverage,
    required this.voteCount,
  });
}

class _ClearLogoCandidate {
  final String filePath;
  final int languageRank;
  final String normalizedLanguage;
  final int width;
  final double voteAverage;
  final int voteCount;

  const _ClearLogoCandidate({
    required this.filePath,
    required this.languageRank,
    required this.normalizedLanguage,
    required this.width,
    required this.voteAverage,
    required this.voteCount,
  });
}

class _JsonFetchOutcome {
  final bool ok;
  final int statusCode;
  final Map<String, dynamic>? body;
  final bool circuitBlocked;

  const _JsonFetchOutcome({
    required this.ok,
    required this.statusCode,
    this.body,
    this.circuitBlocked = false,
  });
}

class _InFlightResolution {
  final bool fetchLandscapePoster;
  late Future<TmdbArtworkMatch?> future;
  TmdbArtworkMatch? preliminary;
  final List<void Function(TmdbArtworkMatch)> preliminaryListeners =
      <void Function(TmdbArtworkMatch)>[];

  _InFlightResolution({required this.fetchLandscapePoster});

  void notifyPreliminary(TmdbArtworkMatch match) {
    preliminary = match;
    final snapshot =
        List<void Function(TmdbArtworkMatch)>.of(preliminaryListeners);
    for (final listener in snapshot) {
      try {
        listener(match);
      } catch (_) {}
    }
  }
}

class _TmdbCacheEntry {
  final TmdbArtworkMatch? match;
  final int cachedAtMs;
  final bool landscapeChecked;

  const _TmdbCacheEntry({
    required this.match,
    required this.cachedAtMs,
    this.landscapeChecked = false,
  });

  bool get isNegative => match == null;

  bool isExpired(int nowMs) {
    final ttlMs = isNegative
        ? TmdbArtworkService.negativeCacheTtl.inMilliseconds
        : TmdbArtworkService.positiveCacheTtl.inMilliseconds;
    return (nowMs - cachedAtMs) > ttlMs;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'cachedAtMs': cachedAtMs,
        'landscapeChecked': landscapeChecked,
        'match': match?.toJson(),
      };

  static _TmdbCacheEntry? fromJson(Map<String, dynamic> json) {
    final ts = (json['cachedAtMs'] as num?)?.toInt();
    if (ts == null || ts <= 0) return null;
    final rawMatch = json['match'];
    final checked = json['landscapeChecked'] == true;
    if (rawMatch == null) {
      return _TmdbCacheEntry(
        match: null,
        cachedAtMs: ts,
        landscapeChecked: checked,
      );
    }
    if (rawMatch is Map) {
      final parsed = TmdbArtworkMatch.fromJson(
        Map<String, dynamic>.from(rawMatch),
      );
      if (parsed.tmdbId <= 0 || parsed.title.isEmpty) return null;
      return _TmdbCacheEntry(
        match: parsed,
        cachedAtMs: ts,
        landscapeChecked: checked || parsed.landscapePosterPath.isNotEmpty,
      );
    }
    return null;
  }
}

/// Production-grade, zero-blocking TMDB poster & backdrop artwork engine.
///
/// Features:
/// - High-throughput persistent HTTP keep-alive connection pool (`IOClient`).
/// - Auto-detection of TMDB v3 API keys and v4 JWT Read Access Tokens.
/// - Noisy Chinese/English video title normalization, year & TV-hint extraction.
/// - Two-phase ultra-fast artwork resolution: immediate 16:9 preliminary
///   callback from `/3/search/multi` followed by strict horizontal HD landscape
///   poster selection via `/3/{tv|movie}/{id}/images` (Chinese > English >
///   textless still fallback, never vertical posters).
/// - Zero-latency synchronous LRU cache peek (`peekCachedArtwork`), in-flight
///   request coalescing, and debounced atomic JSON disk cache.
/// - Bounded-concurrency batch enrichment (default 12) and `/3/configuration`
///   connection diagnostics.
class TmdbArtworkService {
  static const String defaultPosterSize = 'w500';
  static const String defaultBackdropSize = 'w1280';
  static const String cleanBackdropSize = 'w1280';
  static const String clearLogoSize = 'w500';
  static const Duration defaultRequestTimeout = Duration(milliseconds: 3500);
  static const Duration directHostFastTimeout = Duration(milliseconds: 1800);
  static const Duration hostCircuitBreakerCooldown = Duration(minutes: 15);
  static const Duration _landscapeImagesTimeout = Duration(milliseconds: 2600);
  static const Duration defaultSaveDebounce = Duration(milliseconds: 500);
  static const Duration positiveCacheTtl = Duration(days: 7);
  static const Duration negativeCacheTtl = Duration(hours: 6);
  static const int defaultMaxCacheEntries = 1000;
  static const int defaultBatchConcurrency = 12;
  static const String _userAgent = 'MarcoMovie-macOS/1.0';
  static const int _diskCacheVersion = 1;

  static const Set<String> _directTmdbHosts = <String>{
    'api.themoviedb.org',
    'image.tmdb.org',
  };

  /// Per-host circuit breaker expiration timestamps shared across all
  /// `TmdbArtworkService` instances and `StylizedClearLogoService`.
  static final Map<String, DateTime> _trippedHostsUntil = <String, DateTime>{};

  /// Active runtime TMDB configuration updated by the app core when user
  /// preferences load or change.
  static TmdbConfig currentConfig = const TmdbConfig();

  /// Shared singleton instance used by runtime services and `SeriesScraper`.
  static final TmdbArtworkService instance = TmdbArtworkService();

  /// Returns true when [host] is a direct TMDB origin (`api.themoviedb.org` or
  /// `image.tmdb.org`) subject to the strict 1.8s fast timeout & breaker.
  static bool isDirectTmdbHost(String host) {
    final normalized = host.trim().toLowerCase();
    return _directTmdbHosts.contains(normalized);
  }

  /// Returns true when [error] represents a network timeout, socket reset,
  /// DNS failure, or TLS handshake failure that should trip the host breaker.
  static bool isNetworkCircuitError(Object error) {
    if (error is TimeoutException ||
        error is SocketException ||
        error is HandshakeException ||
        error is TlsException ||
        error is HttpException ||
        error is http.ClientException) {
      return true;
    }
    final msg = error.toString().toLowerCase();
    return msg.contains('connection reset') ||
        msg.contains('connection refused') ||
        msg.contains('connection closed') ||
        msg.contains('failed host lookup') ||
        msg.contains('timed out') ||
        msg.contains('handshake');
  }

  /// Clears all tripped host circuit breakers (for unit tests).
  static void resetHostCircuitBreakersForTesting() {
    _trippedHostsUntil.clear();
  }

  // ---------------------------------------------------------------------------
  // Title Normalization & Hint Extraction Regexes
  // ---------------------------------------------------------------------------

  static final RegExp _htmlTagRe = RegExp(r'<[^>]+>');
  static final RegExp _bracketsRe = RegExp(r'[\(（\[【][^\)）\]】]*[\)）\]】]');
  static final RegExp _bookTitleQuotesRe = RegExp(r'[《》]');
  static final RegExp _updateEpisodeRe = RegExp(
    r'(?:更新至|更至|更新到|连载至|连载到)\s*\d+\s*[集期话]?|'
    r'(?:全|共)\s*\d+\s*[集期话篇章]|'
    r'已完结|完结|全集|连载中|更新中',
  );
  static final RegExp _cnSeasonRe = RegExp(
    r'第\s*[0-9一二三四五六七八九十百零〇两]+'
    r'(?:\s*[-~至到]\s*[0-9一二三四五六七八九十百零〇两]+)?\s*[季部]',
  );
  static final RegExp _enSeasonRe = RegExp(
    r'(?<![A-Za-z0-9])Season[\s._\-]*0*\d{1,2}(?:[\s._\-]*-[\s._\-]*0*\d{1,2})?(?![A-Za-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _shortSeasonRe = RegExp(
    r'(?<![A-Za-z0-9])S0?\d{1,2}(?:E\d{1,3}(?:-E?\d{1,3})?)?(?![A-Za-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _nianfanRe = RegExp(
    r'年番\s*[0-9一二三四五六七八九十]*',
  );
  static final RegExp _asciiQualityTagRe = RegExp(
    r'(?<![A-Za-z0-9])(?:'
    r'Dolby[\s._\-]*(?:Vision|Atmos)|'
    r'(?:BD|HD|WEB|UHD)?(?:2160|1080|720|540|480)[pPiI]|'
    r'HDR10\+?|HDR|SDR|HLG|4K|8K|UHD|IMAX|'
    r'Blu-?Ray|WEB-?DL|WEBRip|BDRip|BRRip|DVDRip|HDTV|REMUX|'
    r'HDTC|HDTS|HDCAM|HEVC|H\.?265|H\.?264|X265|X264|AV1|'
    r'DTS(?:-HD)?|ATMOS|FLAC|AAC|AC3|60FPS|120FPS|10bit|8bit|'
    r'HD|BD|TC|TS|DV|CAM|DVD'
    r')(?![A-Za-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _cjkQualityTagRe = RegExp(
    r'杜比视界|杜比全景声|杜比|臻彩视听|臻彩|高码率|高码|原盘|蓝光|'
    r'超清|高清|标清|极清|国粤双语|国英双语|中日双语|中英双语|双语|'
    r'国语|粤语|英语|日语|韩语|原声|中文字幕|中英字幕|双语字幕|中字|简中|繁中|无字|'
    r'未删减版|未删减|完整版|加长版|导演剪辑版|公映版|抢先版|枪版|清晰版|修正版|修复版|重制版|典藏版|精简版',
  );
  static final RegExp _trailingSeparatedYearRe = RegExp(
    r'(?:[\s._\-—:：/]+|(?<=[\u4e00-\u9fff]))(?:19\d{2}|20[0-3]\d)年?\s*$',
  );
  static final RegExp _edgePunctRe = RegExp(
    r'^[\s\-—·:：/|_.,，。、]+|[\s\-—·:：/|_.,，。、]+$',
  );
  static final RegExp _multiSpaceRe = RegExp(r'\s+');
  static final RegExp _year4Re = RegExp(r'(?<!\d)((?:19|20)\d{2})(?!\d)');
  static final RegExp _bracketedYearRe = RegExp(
    r'[\(（\[【][^\)）\]】]*?((?:19|20)\d{2})[^\)）\]】]*?[\)）\]】]',
  );
  static final RegExp _matchStripRe = RegExp(
    r'[\s\-—·:：,，.。!！?？《》〈〉「」『』"“”\x27‘’_/\\]+',
  );
  static final RegExp _subtitleSplitRe = RegExp(r'\s*[：:]\s*|\s+-\s+');

  // TV-hint detection regexes
  static final RegExp _tvStrongRe = RegExp(
    r'更新至|更至|更新到|连载至|连载到|连载中|全集|'
    r'(?:全|共)\s*\d+(?:\s*[集期话篇章季部])?|'
    r'第\s*[0-9一二三四五六七八九十百零〇两]+\s*[集季期话]|'
    r'[集季期]|'
    r'动漫|动画|番剧|国漫|日漫|综艺|真人秀|脱口秀|'
    r'电视剧|连续剧|国产剧|陆剧|大陆剧|美剧|英剧|日剧|韩剧|港剧|台剧|泰剧|海外剧|欧美剧|网剧|短剧|微短剧|剧集|纪录剧|剧版',
  );
  static final RegExp _tvEnSeasonRe = RegExp(
    r'(?<![A-Za-z0-9])(?:S0?\d{1,2}(?:E\d{1,3})?|Season\s*\d{1,2}|EP?\s*0?\d{1,3})(?![A-Za-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _nonTvJuWordsRe = RegExp(
    r'剧情|喜剧|悲剧|剧场版|话剧|歌剧|舞剧|京剧|戏剧|编剧|闹剧|默剧|恶作剧',
  );
  static final RegExp _nonTvQuanWordsRe = RegExp(
    r'全景声|全景|全高清|全网|全新|全球|全明星|全员|全片|全彩|全息',
  );

  // ---------------------------------------------------------------------------
  // Instance State
  // ---------------------------------------------------------------------------

  final http.Client? _injectedClient;
  http.Client? _ownedClient;
  final Duration requestTimeout;
  final Duration saveDebounce;
  final int maxCacheEntries;
  final DateTime Function() _now;

  String? _cacheFilePath;
  bool _diskLoaded = false;
  Future<void>? _diskLoadFuture;
  Timer? _saveTimer;
  bool _saveDirty = false;
  Future<void>? _activeDiskWrite;
  int _cacheGeneration = 0;

  final LinkedHashMap<String, _TmdbCacheEntry> _cache =
      LinkedHashMap<String, _TmdbCacheEntry>();
  final Map<String, _InFlightResolution> _inFlight =
      <String, _InFlightResolution>{};

  TmdbArtworkService({
    http.Client? httpClient,
    String? cacheFilePath,
    this.requestTimeout = defaultRequestTimeout,
    this.saveDebounce = defaultSaveDebounce,
    this.maxCacheEntries = defaultMaxCacheEntries,
    DateTime Function()? now,
  })  : _injectedClient = httpClient,
        _cacheFilePath =
            (cacheFilePath != null && cacheFilePath.trim().isNotEmpty)
                ? cacheFilePath.trim()
                : null,
        _now = now ?? DateTime.now;

  http.Client get _httpClient {
    final injected = _injectedClient;
    if (injected != null) return injected;
    return _ownedClient ??= IOClient(
      HttpClient()
        ..maxConnectionsPerHost = 16
        ..connectionTimeout = const Duration(seconds: 3)
        ..idleTimeout = const Duration(seconds: 45)
        ..autoUncompress = true,
    );
  }

  /// Current number of entries stored in the in-memory LRU cache.
  int get cacheEntryCount => _cache.length;

  /// Returns true if [host]'s circuit breaker is currently open (within its
  /// 15-minute cooldown window), allowing callers to fail-fast in 0ms.
  bool isHostCircuitOpen(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return false;
    final until = _trippedHostsUntil[normalized];
    if (until == null) return false;
    if (_now().isBefore(until)) {
      return true;
    }
    _trippedHostsUntil.remove(normalized);
    return false;
  }

  /// Trips the per-host circuit breaker for [host] for [hostCircuitBreakerCooldown]
  /// (15 minutes).
  void tripHostCircuit(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return;
    _trippedHostsUntil[normalized] = _now().add(hostCircuitBreakerCooldown);
  }

  /// Returns the timestamp when [host]'s circuit breaker will reset, or `null`
  /// if the breaker is closed or expired.
  DateTime? hostCircuitResetAt(String host) {
    final normalized = host.trim().toLowerCase();
    if (normalized.isEmpty) return null;
    final until = _trippedHostsUntil[normalized];
    if (until == null) return null;
    if (_now().isBefore(until)) {
      return until;
    }
    _trippedHostsUntil.remove(normalized);
    return null;
  }

  /// Pure synchronous O(1) lookup in the in-memory LRU cache.
  ///
  /// Ignores expired or negative-miss entries and rewrites artwork URLs against
  /// the active or supplied [config]'s `imageBaseUrl`.
  TmdbArtworkMatch? peekCachedArtwork({
    required String title,
    String year = '',
    bool? preferTv,
    TmdbConfig? config,
    String posterSize = defaultPosterSize,
    String backdropSize = defaultBackdropSize,
  }) {
    final cfg = config ?? currentConfig;
    if (!cfg.enabled) return null;

    final cleaned = cleanSearchTitle(title);
    final query = cleaned.isNotEmpty ? cleaned : title.trim();
    if (query.isEmpty) return null;

    final yearHint = extractYearHint(title, year);
    final lang = cfg.normalizedLanguage;
    final effectivePreferTv =
        preferTv ?? (inferPreferTv(title) ? true : null);
    final nowMs = _now().millisecondsSinceEpoch;

    TmdbArtworkMatch? lookup(String key, {bool checkYearCompat = false}) {
      final entry = _cache[key];
      if (entry == null || entry.isNegative || entry.isExpired(nowMs)) {
        return null;
      }
      final match = entry.match!;
      if (checkYearCompat &&
          yearHint.isNotEmpty &&
          match.year.isNotEmpty &&
          match.year != yearHint) {
        return null;
      }
      return match.withImageBaseUrl(
        cfg.normalizedImageBaseUrl,
        posterSize: posterSize,
        backdropSize: backdropSize,
      );
    }

    final exact = lookup(
      _buildCacheKey(
        query: query,
        year: yearHint,
        preferTv: effectivePreferTv,
        language: lang,
      ),
    );
    if (exact != null) return exact;

    if (effectivePreferTv == false) {
      final anyHit = lookup(
        _buildCacheKey(
          query: query,
          year: yearHint,
          preferTv: null,
          language: lang,
        ),
      );
      if (anyHit != null) return anyHit;
    } else if (effectivePreferTv == null) {
      final movieHit = lookup(
        _buildCacheKey(
          query: query,
          year: yearHint,
          preferTv: false,
          language: lang,
        ),
      );
      if (movieHit != null) return movieHit;
    }

    if (yearHint.isNotEmpty) {
      final noYearHit = lookup(
        _buildCacheKey(
          query: query,
          year: '',
          preferTv: effectivePreferTv,
          language: lang,
        ),
        checkYearCompat: true,
      );
      if (noYearHit != null) return noYearHit;
      if (effectivePreferTv == false) {
        final noYearAnyHit = lookup(
          _buildCacheKey(
            query: query,
            year: '',
            preferTv: null,
            language: lang,
          ),
          checkYearCompat: true,
        );
        if (noYearAnyHit != null) return noYearAnyHit;
      }
    }
    return null;
  }

  /// Configures (or clears) the persistent JSON cache file path.
  void configureCacheFile(String? path) {
    final trimmed = path?.trim();
    final next = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
    if (_cacheFilePath == next) return;
    _cacheFilePath = next;
    _diskLoaded = false;
    _diskLoadFuture = null;
  }

  // ---------------------------------------------------------------------------
  // Static Helpers: URL Building, Title Cleaning, Year & TV Inference
  // ---------------------------------------------------------------------------

  /// Constructs a full TMDB image URL from [imageBaseUrl], [imagePath], and
  /// TMDB [size] (e.g. `w500`, `w780`, `w1280`, `original`).
  static String buildImageUrl(
    String imageBaseUrl,
    String imagePath, {
    String size = defaultPosterSize,
  }) {
    final path = imagePath.trim();
    if (path.isEmpty || path == 'null') return '';
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    final base = TmdbConfig.normalizeBaseUrl(
      imageBaseUrl,
      fallback: TmdbConfig.defaultImageBaseUrl,
    );
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final cleanSize = size.trim().isNotEmpty ? size.trim() : defaultPosterSize;
    if (base.endsWith('/t/p')) {
      return '$base/$cleanSize$normalizedPath';
    }
    return '$base/t/p/$cleanSize$normalizedPath';
  }

  /// Strips brackets (`[4K]`, `【更新至24集】`, `(2025)`, `（国语）`), season
  /// markers (`第X季`, `Season X`, `S02`), update notes, quality/codec/release
  /// tags (`4K`, `HDR`, `杜比视界`, `国语`, `粤语`, `中字`, `HD`, `TC`, `BD`,
  /// `1080P`, `2160P`, `完结`, `未删减`, `蓝光`, `抢先版`), and trailing years
  /// to return a clean base title suitable for TMDB search.
  static String cleanSearchTitle(String rawTitle) {
    final trimmed = rawTitle.trim();
    if (trimmed.isEmpty) return '';

    final stripped = _cleanTitleCore(trimmed, stripBrackets: true);
    if (stripped.isNotEmpty) return stripped;

    // Fallback when the entire input was wrapped inside brackets (e.g. `【流浪地球2】`).
    final unwrapped = trimmed.replaceAll(RegExp(r'[\(\)（）\[\]【】]'), ' ');
    return _cleanTitleCore(unwrapped, stripBrackets: false);
  }

  static String _cleanTitleCore(String input, {required bool stripBrackets}) {
    var s = input.replaceAll(_htmlTagRe, ' ');
    if (stripBrackets) {
      s = s.replaceAll(_bracketsRe, ' ');
    }
    s = s.replaceAll(_bookTitleQuotesRe, ' ');

    final hadNoiseBefore = s;
    s = s
        .replaceAll(_updateEpisodeRe, ' ')
        .replaceAll(_cnSeasonRe, ' ')
        .replaceAll(_enSeasonRe, ' ')
        .replaceAll(_shortSeasonRe, ' ')
        .replaceAll(_nianfanRe, ' ')
        .replaceAll(_asciiQualityTagRe, ' ')
        .replaceAll(_cjkQualityTagRe, ' ');

    // Strip trailing year only if removing it still leaves a non-empty title.
    var candidate = s.replaceAll(_edgePunctRe, '').trim();
    final withoutYear =
        candidate.replaceAll(_trailingSeparatedYearRe, '').trim();
    if (withoutYear.isNotEmpty) {
      candidate = withoutYear;
    }

    // Re-strip any quality/season tags exposed after trailing year removal.
    candidate = candidate
        .replaceAll(_updateEpisodeRe, ' ')
        .replaceAll(_cnSeasonRe, ' ')
        .replaceAll(_enSeasonRe, ' ')
        .replaceAll(_shortSeasonRe, ' ')
        .replaceAll(_asciiQualityTagRe, ' ')
        .replaceAll(_cjkQualityTagRe, ' ')
        .replaceAll(_edgePunctRe, '')
        .replaceAll(_multiSpaceRe, ' ')
        .trim();

    // Handle dot-separated scene release titles like `Dune.Part.Two.2024.2160p`.
    if (candidate != hadNoiseBefore &&
        !candidate.contains(' ') &&
        RegExp(r'\.').allMatches(candidate).length >= 2) {
      candidate = candidate
          .replaceAll(
            RegExp(r'(?<=[A-Za-z0-9\u4e00-\u9fff]{2})\.(?=[A-Za-z0-9\u4e00-\u9fff]{2})'),
            ' ',
          )
          .replaceAll(_edgePunctRe, '')
          .replaceAll(_multiSpaceRe, ' ')
          .trim();
    }

    return candidate;
  }

  /// Extracts a numeric season hint (e.g. `2` from `庆余年 第二季` or `S02`),
  /// or `null` when absent.
  static int? extractSeasonHint(String rawTitle) {
    final cnMatch = RegExp(r'第\s*([0-9一二三四五六七八九十两]+)\s*季')
        .firstMatch(rawTitle);
    if (cnMatch != null) {
      final parsed = _parseCnOrInt(cnMatch.group(1)!);
      if (parsed != null && parsed > 0) return parsed;
    }
    final enMatch = RegExp(
      r'(?<![A-Za-z0-9])(?:Season[\s._\-]*|S)0*(\d{1,2})(?:E\d{1,3})?(?![A-Za-z0-9])',
      caseSensitive: false,
    ).firstMatch(rawTitle);
    if (enMatch != null) {
      final parsed = int.tryParse(enMatch.group(1)!);
      if (parsed != null && parsed > 0) return parsed;
    }
    return null;
  }

  static int? _parseCnOrInt(String raw) {
    final direct = int.tryParse(raw);
    if (direct != null) return direct;
    const digits = <String, int>{
      '一': 1,
      '二': 2,
      '两': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    if (raw == '十') return 10;
    if (raw.length == 1) return digits[raw];
    if (raw.startsWith('十') && raw.length == 2) {
      final ones = digits[raw[1]];
      return ones != null ? 10 + ones : null;
    }
    if (raw.endsWith('十') && raw.length == 2) {
      final tens = digits[raw[0]];
      return tens != null ? tens * 10 : null;
    }
    if (raw.length == 3 && raw[1] == '十') {
      final tens = digits[raw[0]];
      final ones = digits[raw[2]];
      if (tens != null && ones != null) return tens * 10 + ones;
    }
    return null;
  }

  /// Extracts a 4-digit release year (`1900..2099`) from [yearField] first,
  /// then from bracketed or trailing year hints in [rawTitle].
  static String extractYearHint(String rawTitle, [String yearField = '']) {
    final fieldMatch = _year4Re.firstMatch(yearField.trim());
    if (fieldMatch != null) {
      return fieldMatch.group(1)!;
    }
    final bracketMatches = _bracketedYearRe.allMatches(rawTitle).toList();
    if (bracketMatches.isNotEmpty) {
      return bracketMatches.last.group(1)!;
    }
    final trimmedTitle = rawTitle.trim();
    if (trimmedTitle.isEmpty || RegExp(r'^\d{4}$').hasMatch(trimmedTitle)) {
      return '';
    }
    final rawMatches = _year4Re.allMatches(trimmedTitle).toList();
    if (rawMatches.isNotEmpty) {
      return rawMatches.last.group(1)!;
    }
    return '';
  }

  /// Infers whether a title / remarks / tag combination likely refers to a TV
  /// series, anime, or variety show (`true`) rather than a standalone movie.
  static bool inferPreferTv(
    String title, [
    String remarks = '',
    String tag = '',
  ]) {
    final combined = '$title $remarks $tag';
    if (combined.trim().isEmpty) return false;
    if (_tvStrongRe.hasMatch(combined) || _tvEnSeasonRe.hasMatch(combined)) {
      return true;
    }
    final cleanedJu = combined.replaceAll(_nonTvJuWordsRe, '');
    if (cleanedJu.contains('剧')) {
      return true;
    }
    final cleanedQuan = '$remarks $tag'.replaceAll(_nonTvQuanWordsRe, '');
    if (cleanedQuan.contains('全')) {
      return true;
    }
    return false;
  }

  static String _normalizeForMatch(String raw) {
    var s = raw
        .replaceAll('Ⅰ', '1')
        .replaceAll('Ⅱ', '2')
        .replaceAll('Ⅲ', '3')
        .replaceAll('Ⅳ', '4')
        .replaceAll('Ⅴ', '5')
        .replaceAll('Ⅵ', '6')
        .replaceAll('Ⅶ', '7')
        .replaceAll('Ⅷ', '8')
        .replaceAll('Ⅸ', '9')
        .replaceAll('Ⅹ', '10');
    s = s.replaceAll(_matchStripRe, '').toLowerCase();
    return s;
  }

  // ---------------------------------------------------------------------------
  // Core Search & Best-Match Resolution
  // ---------------------------------------------------------------------------

  /// Searches TMDB and returns scored, deduplicated [TmdbArtworkMatch] results.
  ///
  /// Uses `/3/search/multi` first, falls back to targeted `/3/search/tv` or
  /// `/3/search/movie` when empty or missing the preferred media type, and
  /// performs an `en-US` artwork backfill when localized results lack
  /// `poster_path` or `backdrop_path`.
  Future<List<TmdbArtworkMatch>> searchMatches(
    String rawTitle, {
    String year = '',
    bool? preferTv,
    TmdbConfig? config,
    int maxResults = 8,
    String posterSize = defaultPosterSize,
    String backdropSize = defaultBackdropSize,
  }) async {
    final result = await _searchMatchesInternal(
      rawTitle,
      year: year,
      preferTv: preferTv,
      config: config,
      maxResults: maxResults,
      posterSize: posterSize,
      backdropSize: backdropSize,
    );
    return result.matches;
  }

  Future<({bool anyRequestSucceeded, List<TmdbArtworkMatch> matches})>
      _searchMatchesInternal(
    String rawTitle, {
    String year = '',
    bool? preferTv,
    TmdbConfig? config,
    int maxResults = 8,
    String posterSize = defaultPosterSize,
    String backdropSize = defaultBackdropSize,
  }) async {
    final cfg = config ?? currentConfig;
    if (!cfg.isConfigured) {
      return (anyRequestSucceeded: false, matches: const <TmdbArtworkMatch>[]);
    }

    final cleaned = cleanSearchTitle(rawTitle);
    final query = cleaned.isNotEmpty ? cleaned : rawTitle.trim();
    if (query.isEmpty) {
      return (anyRequestSucceeded: false, matches: const <TmdbArtworkMatch>[]);
    }

    final yearHint = extractYearHint(rawTitle, year);
    final lang = cfg.normalizedLanguage;
    final byKey = <String, _RawTmdbCandidate>{};
    var anySucceeded = false;
    var nextOrder = 0;

    void mergeItems(List<_RawTmdbCandidate> items) {
      for (final item in items) {
        final key = '${item.match.mediaType}:${item.match.tmdbId}';
        final existing = byKey[key];
        if (existing == null) {
          byKey[key] = _RawTmdbCandidate(
            match: item.match,
            popularity: item.popularity,
            orderIndex: nextOrder++,
          );
        } else {
          final mergedPosterPath = existing.match.posterPath.isNotEmpty
              ? existing.match.posterPath
              : item.match.posterPath;
          final mergedBackdropPath = existing.match.backdropPath.isNotEmpty
              ? existing.match.backdropPath
              : item.match.backdropPath;
          final mergedOverview = existing.match.overview.isNotEmpty
              ? existing.match.overview
              : item.match.overview;
          final mergedVote =
              existing.match.voteAverage ?? item.match.voteAverage;
          final mergedEps =
              existing.match.episodeCount ?? item.match.episodeCount;
          byKey[key] = existing.copyWith(
            match: existing.match
                .copyWith(
                  posterPath: mergedPosterPath,
                  backdropPath: mergedBackdropPath,
                  overview: mergedOverview,
                  voteAverage: mergedVote,
                  episodeCount: mergedEps,
                )
                .withImageBaseUrl(
                  cfg.normalizedImageBaseUrl,
                  posterSize: posterSize,
                  backdropSize: backdropSize,
                ),
          );
        }
      }
    }

    // 1. Primary `/3/search/multi` lookup.
    final multiRes = await _fetchSearchEndpoint(
      cfg,
      '/search/multi',
      query: query,
      language: lang,
      posterSize: posterSize,
      backdropSize: backdropSize,
    );
    if (multiRes.succeeded) anySucceeded = true;
    mergeItems(multiRes.items);

    // 2. Targeted `/3/search/tv` or `/3/search/movie` fallback when multi
    // yielded no results or missed the preferred mediaType.
    final wantType = preferTv == null ? null : (preferTv ? 'tv' : 'movie');
    final hasPreferredType = wantType != null &&
        byKey.values.any((c) => c.match.mediaType == wantType);
    if (byKey.isEmpty) {
      if (preferTv == true) {
        final tvRes = await _fetchSearchEndpoint(
          cfg,
          '/search/tv',
          query: query,
          language: lang,
          forcedMediaType: 'tv',
          posterSize: posterSize,
          backdropSize: backdropSize,
        );
        if (tvRes.succeeded) anySucceeded = true;
        mergeItems(tvRes.items);
      } else if (preferTv == false) {
        final mvRes = await _fetchSearchEndpoint(
          cfg,
          '/search/movie',
          query: query,
          language: lang,
          forcedMediaType: 'movie',
          posterSize: posterSize,
          backdropSize: backdropSize,
        );
        if (mvRes.succeeded) anySucceeded = true;
        mergeItems(mvRes.items);
      } else {
        final targeted = await Future.wait([
          _fetchSearchEndpoint(
            cfg,
            '/search/tv',
            query: query,
            language: lang,
            forcedMediaType: 'tv',
            posterSize: posterSize,
            backdropSize: backdropSize,
          ),
          _fetchSearchEndpoint(
            cfg,
            '/search/movie',
            query: query,
            language: lang,
            forcedMediaType: 'movie',
            posterSize: posterSize,
            backdropSize: backdropSize,
          ),
        ]);
        for (final r in targeted) {
          if (r.succeeded) anySucceeded = true;
          mergeItems(r.items);
        }
      }
    } else if (wantType != null && !hasPreferredType) {
      final targetedRes = await _fetchSearchEndpoint(
        cfg,
        wantType == 'tv' ? '/search/tv' : '/search/movie',
        query: query,
        language: lang,
        forcedMediaType: wantType,
        posterSize: posterSize,
        backdropSize: backdropSize,
      );
      if (targetedRes.succeeded) anySucceeded = true;
      mergeItems(targetedRes.items);
    }

    // 3. Base-title fallback (strip subtitle after `:` / `：` / ` - `) when still empty.
    var activeQuery = query;
    if (byKey.isEmpty && _subtitleSplitRe.hasMatch(query)) {
      final prefix = query.split(_subtitleSplitRe).first.trim();
      if (prefix.length >= 2 && prefix != query) {
        activeQuery = prefix;
        final baseEndpoint = wantType == null
            ? '/search/multi'
            : (wantType == 'tv' ? '/search/tv' : '/search/movie');
        final baseRes = await _fetchSearchEndpoint(
          cfg,
          baseEndpoint,
          query: prefix,
          language: lang,
          forcedMediaType: wantType,
          posterSize: posterSize,
          backdropSize: backdropSize,
        );
        if (baseRes.succeeded) anySucceeded = true;
        mergeItems(baseRes.items);
      }
    }

    // 4. `en-US` artwork fallback ONLY when search returned zero matches or the
    // top-scored candidate lacks poster/backdrop — never waste an extra serial
    // round trip when the best match already has both posterPath & backdropPath.
    if (lang.toLowerCase() != 'en-us') {
      _RawTmdbCandidate? topBeforeEn;
      if (byKey.isNotEmpty) {
        var bestScore = double.negativeInfinity;
        for (final cand in byKey.values) {
          final score = _scoreCandidate(
            cand,
            targetTitle: query,
            yearHint: yearHint,
            preferTv: preferTv,
          );
          if (topBeforeEn == null ||
              score > bestScore ||
              (score == bestScore && cand.orderIndex < topBeforeEn.orderIndex)) {
            topBeforeEn = cand;
            bestScore = score;
          }
        }
      }
      final topNeedsArtwork = topBeforeEn != null &&
          (topBeforeEn.match.posterPath.isEmpty ||
              topBeforeEn.match.backdropPath.isEmpty);
      if (byKey.isEmpty || topNeedsArtwork) {
        final fallbackType = topBeforeEn?.match.mediaType;
        final fallbackEndpoint = fallbackType == 'tv'
            ? '/search/tv'
            : (fallbackType == 'movie' ? '/search/movie' : '/search/multi');
        final enRes = await _fetchSearchEndpoint(
          cfg,
          fallbackEndpoint,
          query: activeQuery,
          language: 'en-US',
          forcedMediaType: fallbackType,
          posterSize: posterSize,
          backdropSize: backdropSize,
        );
        if (enRes.succeeded) anySucceeded = true;
        if (byKey.isEmpty) {
          mergeItems(enRes.items);
        } else if (enRes.items.isNotEmpty) {
          final enByKey = <String, TmdbArtworkMatch>{
            for (final item in enRes.items)
              '${item.match.mediaType}:${item.match.tmdbId}': item.match,
          };
          for (final entry in byKey.entries.toList()) {
            final cur = entry.value.match;
            if (cur.posterPath.isNotEmpty && cur.backdropPath.isNotEmpty) {
              continue;
            }
            final en = enByKey[entry.key];
            if (en == null) continue;
            final nextPosterPath =
                cur.posterPath.isNotEmpty ? cur.posterPath : en.posterPath;
            final nextBackdropPath = cur.backdropPath.isNotEmpty
                ? cur.backdropPath
                : en.backdropPath;
            byKey[entry.key] = entry.value.copyWith(
              match: cur
                  .copyWith(
                    posterPath: nextPosterPath,
                    backdropPath: nextBackdropPath,
                  )
                  .withImageBaseUrl(
                    cfg.normalizedImageBaseUrl,
                    posterSize: posterSize,
                    backdropSize: backdropSize,
                  ),
            );
          }
        }
      }
    }

    if (byKey.isEmpty) {
      return (
        anyRequestSucceeded: anySucceeded,
        matches: const <TmdbArtworkMatch>[],
      );
    }

    final scored = byKey.values
        .map(
          (cand) => (
            candidate: cand,
            score: _scoreCandidate(
              cand,
              targetTitle: query,
              yearHint: yearHint,
              preferTv: preferTv,
            ),
          ),
        )
        .toList();

    scored.sort((a, b) {
      final scoreCmp = b.score.compareTo(a.score);
      if (scoreCmp != 0) return scoreCmp;
      return a.candidate.orderIndex.compareTo(b.candidate.orderIndex);
    });

    final limit = maxResults.clamp(1, 50);
    return (
      anyRequestSucceeded: anySucceeded,
      matches: List<TmdbArtworkMatch>.unmodifiable(
        scored.take(limit).map((e) => e.candidate.match),
      ),
    );
  }

  /// Fetches `/3/{tv|movie}/{id}/images` and selects the best strictly
  /// horizontal (16:9) localized landscape poster (`landscapePosterPath`),
  /// textless landscape still (`stillBackdropPath`), and best transparent PNG
  /// ClearLogo (`clearLogoPath`).
  ///
  /// Inspects ONLY `backdrops` (never vertical `posters`) and strictly rejects
  /// images whose aspect ratio is `< 1.35` or whose dimensions fail
  /// `width > height * 1.32 && width >= 640`.
  ///
  /// Tiers:
  /// - Tier 1 (Preferred): `zh` / `zh-cn` / `zh-tw` / `zh-hk` / `cn` landscape poster
  /// - Tier 2: `en` landscape poster
  /// - Tier 3 (Fallback): textless (`null` / `''`) landscape still
  Future<({
    String landscapePosterPath,
    String stillBackdropPath,
    String clearLogoPath,
  })?> _fetchBestLandscapeImages(
    TmdbConfig cfg, {
    required String mediaType,
    required int tmdbId,
  }) async {
    if (tmdbId <= 0 || (mediaType != 'tv' && mediaType != 'movie')) {
      return null;
    }
    final uri = _buildApiUri(
      cfg,
      '/$mediaType/$tmdbId/images',
      const <String, String>{
        'include_image_language': 'zh,zh-CN,zh-TW,en,null',
      },
    );
    final headers = _buildHeaders(cfg);
    final effectiveTimeout = requestTimeout < _landscapeImagesTimeout
        ? requestTimeout
        : _landscapeImagesTimeout;

    final outcome = await _getJson(
      uri,
      headers: headers,
      timeout: effectiveTimeout,
    );
    if (!outcome.ok || outcome.body == null) {
      return null;
    }
    final decoded = outcome.body!;
    final bestLogo = _selectBestClearLogo(decoded['logos']);
    final clearLogoPath = bestLogo?.filePath ?? '';

    final rawBackdrops = decoded['backdrops'];
    if (rawBackdrops is! List || rawBackdrops.isEmpty) {
      if (clearLogoPath.isEmpty) return null;
      return (
        landscapePosterPath: '',
        stillBackdropPath: '',
        clearLogoPath: clearLogoPath,
      );
    }

    final tier1 = <_LandscapeCandidate>[];
    final tier2 = <_LandscapeCandidate>[];
    final tier3 = <_LandscapeCandidate>[];

    for (final raw in rawBackdrops) {
      if (raw is! Map) continue;
      final filePath = _cleanImagePath(raw['file_path']);
      if (filePath.isEmpty ||
          filePath.contains('..') ||
          filePath.contains(' ')) {
        continue;
      }

      final rawW = raw['width'];
      final width = rawW is num
          ? rawW.toInt()
          : (rawW != null ? int.tryParse(rawW.toString()) : null);
      final rawH = raw['height'];
      final height = rawH is num
          ? rawH.toInt()
          : (rawH != null ? int.tryParse(rawH.toString()) : null);
      final rawAr = raw['aspect_ratio'];
      final aspectRatio = rawAr is num
          ? rawAr.toDouble()
          : (rawAr != null ? double.tryParse(rawAr.toString()) : null);

      // Strictly reject vertical, square, broken, or low-res candidates.
      if (width != null && height != null) {
        if (width < 640 || height <= 0 || width <= height * 1.32) {
          continue;
        }
        final effectiveRatio = (aspectRatio != null && aspectRatio > 0)
            ? aspectRatio
            : (width / height);
        if (effectiveRatio < 1.35) continue;
      } else if (aspectRatio != null) {
        if (aspectRatio < 1.35) continue;
      } else {
        continue;
      }

      final rawAvg = raw['vote_average'];
      final voteAverage = rawAvg is num
          ? rawAvg.toDouble()
          : (rawAvg != null ? (double.tryParse(rawAvg.toString()) ?? 0.0) : 0.0);
      final rawCnt = raw['vote_count'];
      final voteCount = rawCnt is num
          ? rawCnt.toInt()
          : (rawCnt != null ? (int.tryParse(rawCnt.toString()) ?? 0) : 0);

      final cand = _LandscapeCandidate(
        filePath: filePath,
        width: width ?? 0,
        voteAverage: voteAverage,
        voteCount: voteCount,
      );

      final lang = (raw['iso_639_1'] ?? '').toString().trim().toLowerCase();
      if (lang == 'zh' ||
          lang == 'zh-cn' ||
          lang == 'zh-tw' ||
          lang == 'zh-hk' ||
          lang == 'cn') {
        tier1.add(cand);
      } else if (lang == 'en') {
        tier2.add(cand);
      } else if (lang.isEmpty || lang == 'null' || lang == 'xx') {
        tier3.add(cand);
      }
    }

    if (tier1.isEmpty &&
        tier2.isEmpty &&
        tier3.isEmpty &&
        clearLogoPath.isEmpty) {
      return null;
    }

    tier1.sort(_compareLandscapeCandidate);
    tier2.sort(_compareLandscapeCandidate);
    tier3.sort(_compareLandscapeCandidate);

    final tier1Best = tier1.isNotEmpty ? tier1.first : null;
    final tier2Best = tier2.isNotEmpty ? tier2.first : null;
    final tier3Best = tier3.isNotEmpty ? tier3.first : null;
    final hasHdTextless = tier3Best != null && tier3Best.width >= 1280;

    // Never let a blurry sub-1280px localized fan upload override a crisp
    // >=1280px official studio backdrop.
    String landscapePosterPath = '';
    if (tier1Best != null && (tier1Best.width >= 1280 || !hasHdTextless)) {
      landscapePosterPath = tier1Best.filePath;
    } else if (tier2Best != null && (tier2Best.width >= 1280 || !hasHdTextless)) {
      landscapePosterPath = tier2Best.filePath;
    } else if (tier1Best != null && tier3Best == null) {
      landscapePosterPath = tier1Best.filePath;
    } else if (tier2Best != null && tier3Best == null) {
      landscapePosterPath = tier2Best.filePath;
    }
    final stillBackdropPath = tier3Best?.filePath ?? '';
    if (landscapePosterPath.isEmpty &&
        stillBackdropPath.isEmpty &&
        clearLogoPath.isEmpty) {
      return null;
    }
    return (
      landscapePosterPath: landscapePosterPath,
      stillBackdropPath: stillBackdropPath,
      clearLogoPath: clearLogoPath,
    );
  }

  static int _compareLandscapeCandidate(
    _LandscapeCandidate a,
    _LandscapeCandidate b,
  ) {
    final resTierA = a.width >= 1920 ? 2 : (a.width >= 1280 ? 1 : 0);
    final resTierB = b.width >= 1920 ? 2 : (b.width >= 1280 ? 1 : 0);
    if (resTierA != resTierB) return resTierB.compareTo(resTierA);
    final avgCmp = b.voteAverage.compareTo(a.voteAverage);
    if (avgCmp != 0) return avgCmp;
    final cntCmp = b.voteCount.compareTo(a.voteCount);
    if (cntCmp != 0) return cntCmp;
    return b.width.compareTo(a.width);
  }

  static ({String filePath, bool isStrictlyTextless})? _selectCleanHeroBackdrop(
    Object? rawBackdrops,
  ) {
    if (rawBackdrops is! List || rawBackdrops.isEmpty) return null;
    final textless = <_LandscapeCandidate>[];
    final localized = <_LandscapeCandidate>[];

    for (final raw in rawBackdrops) {
      if (raw is! Map) continue;
      final filePath = _cleanImagePath(raw['file_path']);
      if (filePath.isEmpty ||
          filePath.contains('..') ||
          filePath.contains(' ')) {
        continue;
      }

      final rawW = raw['width'];
      final width = rawW is num
          ? rawW.toInt()
          : (rawW != null ? int.tryParse(rawW.toString()) : null);
      final rawH = raw['height'];
      final height = rawH is num
          ? rawH.toInt()
          : (rawH != null ? int.tryParse(rawH.toString()) : null);
      final rawAr = raw['aspect_ratio'];
      final aspectRatio = rawAr is num
          ? rawAr.toDouble()
          : (rawAr != null ? double.tryParse(rawAr.toString()) : null);

      if (width == null || width < 800) continue;
      if (height != null && (height <= 0 || width <= height * 1.32)) continue;
      final effectiveRatio = (aspectRatio != null && aspectRatio > 0)
          ? aspectRatio
          : (height != null && height > 0 ? width / height : 0.0);
      if (effectiveRatio < 1.35) continue;

      final rawAvg = raw['vote_average'];
      final voteAverage = rawAvg is num
          ? rawAvg.toDouble()
          : (rawAvg != null ? (double.tryParse(rawAvg.toString()) ?? 0.0) : 0.0);
      final rawCnt = raw['vote_count'];
      final voteCount = rawCnt is num
          ? rawCnt.toInt()
          : (rawCnt != null ? (int.tryParse(rawCnt.toString()) ?? 0) : 0);

      final cand = _LandscapeCandidate(
        filePath: filePath,
        width: width,
        voteAverage: voteAverage,
        voteCount: voteCount,
      );

      final rawLang = raw['iso_639_1'];
      final lang = (rawLang ?? '').toString().trim().toLowerCase();
      if (rawLang == null || lang.isEmpty || lang == 'null' || lang == 'xx') {
        textless.add(cand);
      } else {
        localized.add(cand);
      }
    }

    textless.sort(_compareLandscapeCandidate);
    localized.sort(_compareLandscapeCandidate);

    if (textless.isNotEmpty) {
      // Only fall back to localized when textless is sub-HD (< 1280px) and
      // localized has a crisp >= 1280px HD backdrop.
      if (textless.first.width < 1280 &&
          localized.isNotEmpty &&
          localized.first.width >= 1280) {
        return (filePath: localized.first.filePath, isStrictlyTextless: false);
      }
      return (filePath: textless.first.filePath, isStrictlyTextless: true);
    }
    if (localized.isNotEmpty) {
      return (filePath: localized.first.filePath, isStrictlyTextless: false);
    }
    return null;
  }

  static ({int rank, String normalizedLanguage}) _classifyClearLogoLanguage(
    Object? rawIso639,
    Object? rawIso3166,
  ) {
    final lang = (rawIso639 ?? '')
        .toString()
        .trim()
        .toLowerCase()
        .replaceAll('_', '-');
    final region = (rawIso3166 ?? '').toString().trim().toUpperCase();

    if (lang == 'zh-cn' ||
        lang == 'zh-sg' ||
        lang == 'zh-hans' ||
        (lang == 'zh' && (region == 'CN' || region == 'SG'))) {
      return (
        rank: 1,
        normalizedLanguage: (lang == 'zh-sg' || region == 'SG') ? 'zh-SG' : 'zh-CN',
      );
    }
    if (lang == 'zh-tw' ||
        lang == 'zh-hk' ||
        lang == 'zh-mo' ||
        lang == 'zh-hant' ||
        (lang == 'zh' &&
            (region == 'TW' || region == 'HK' || region == 'MO'))) {
      return (
        rank: 2,
        normalizedLanguage: (lang == 'zh-hk' || region == 'HK') ? 'zh-HK' : 'zh-TW',
      );
    }
    if (lang == 'zh' || lang == 'cn') {
      return (rank: 3, normalizedLanguage: 'zh');
    }
    if (lang == 'en' || lang.startsWith('en-')) {
      return (rank: 4, normalizedLanguage: 'en');
    }
    if (lang == 'ja' || lang == 'jp' || lang.startsWith('ja-')) {
      return (rank: 5, normalizedLanguage: 'ja');
    }
    if (lang.isEmpty || lang == 'null' || lang == 'xx') {
      return (rank: 7, normalizedLanguage: '');
    }
    return (rank: 6, normalizedLanguage: lang);
  }

  static _ClearLogoCandidate? _selectBestClearLogo(Object? rawLogos) {
    if (rawLogos is! List || rawLogos.isEmpty) return null;
    final candidates = <_ClearLogoCandidate>[];

    for (final raw in rawLogos) {
      if (raw is! Map) continue;
      final filePath = _cleanImagePath(raw['file_path']);
      if (filePath.isEmpty ||
          filePath.contains('..') ||
          filePath.contains(' ')) {
        continue;
      }
      final lowerPath = filePath.toLowerCase();
      if (lowerPath.endsWith('.svg') || !lowerPath.endsWith('.png')) {
        continue;
      }

      final langInfo = _classifyClearLogoLanguage(
        raw['iso_639_1'],
        raw['iso_3166_1'],
      );
      final rawW = raw['width'];
      final width = rawW is num
          ? rawW.toInt()
          : (rawW != null ? (int.tryParse(rawW.toString()) ?? 0) : 0);
      final rawAvg = raw['vote_average'];
      final voteAverage = rawAvg is num
          ? rawAvg.toDouble()
          : (rawAvg != null ? (double.tryParse(rawAvg.toString()) ?? 0.0) : 0.0);
      final rawCnt = raw['vote_count'];
      final voteCount = rawCnt is num
          ? rawCnt.toInt()
          : (rawCnt != null ? (int.tryParse(rawCnt.toString()) ?? 0) : 0);

      candidates.add(
        _ClearLogoCandidate(
          filePath: filePath,
          languageRank: langInfo.rank,
          normalizedLanguage: langInfo.normalizedLanguage,
          width: width,
          voteAverage: voteAverage,
          voteCount: voteCount,
        ),
      );
    }

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final langCmp = a.languageRank.compareTo(b.languageRank);
      if (langCmp != 0) return langCmp;
      final avgCmp = b.voteAverage.compareTo(a.voteAverage);
      if (avgCmp != 0) return avgCmp;
      final cntCmp = b.voteCount.compareTo(a.voteCount);
      if (cntCmp != 0) return cntCmp;
      return b.width.compareTo(a.width);
    });
    return candidates.first;
  }

  /// Fetches a strictly horizontal clean textless 16:9 backdrop (`w1280`, NEVER
  /// `/original`) and highest-priority transparent PNG ClearLogo (`w500`, never
  /// `.svg`) from TMDB `/3/search/multi` + `/3/{tv|movie}/{id}/images`.
  ///
  /// Respects the per-host 1.8s fast circuit breaker: returns `null` in 0ms if
  /// the API host breaker is already open, and trips the 15-minute cooldown on
  /// timeout/socket/TLS reset errors.
  Future<TmdbCleanHeroAssets?> fetchCleanBackdropAndLogo({
    required String title,
    String year = '',
    bool preferTv = false,
    TmdbConfig? config,
    Duration? timeout,
  }) async {
    final cfg = config ?? currentConfig;
    if (!cfg.isConfigured) return null;

    final cleaned = cleanSearchTitle(title);
    final query = cleaned.isNotEmpty ? cleaned : title.trim();
    if (query.isEmpty) return null;

    final searchUri = _buildApiUri(
      cfg,
      '/search/multi',
      <String, String>{
        'query': query,
        'language': cfg.normalizedLanguage,
        'include_adult': 'false',
      },
    );
    if (isHostCircuitOpen(searchUri.host)) {
      return null;
    }

    final yearHint = extractYearHint(title, year);
    final imageBase = cfg.normalizedImageBaseUrl;
    final searchRes = await _fetchSearchEndpoint(
      cfg,
      '/search/multi',
      query: query,
      language: cfg.normalizedLanguage,
      posterSize: defaultPosterSize,
      backdropSize: cleanBackdropSize,
      timeout: timeout,
    );

    var candidates = searchRes.items;
    if (candidates.isEmpty &&
        searchRes.succeeded &&
        !isHostCircuitOpen(searchUri.host)) {
      final fallbackType = preferTv ? 'tv' : 'movie';
      final targeted = await _fetchSearchEndpoint(
        cfg,
        '/search/$fallbackType',
        query: query,
        language: cfg.normalizedLanguage,
        forcedMediaType: fallbackType,
        posterSize: defaultPosterSize,
        backdropSize: cleanBackdropSize,
        timeout: timeout,
      );
      candidates = targeted.items;
    }
    if (candidates.isEmpty) return null;

    _RawTmdbCandidate? bestCand;
    var bestScore = double.negativeInfinity;
    for (final cand in candidates) {
      final score = _scoreCandidate(
        cand,
        targetTitle: query,
        yearHint: yearHint,
        preferTv: preferTv,
      );
      if (bestCand == null ||
          score > bestScore ||
          (score == bestScore && cand.orderIndex < bestCand.orderIndex)) {
        bestCand = cand;
        bestScore = score;
      }
    }
    if (bestCand == null) return null;
    if (!_isReliableHeroCandidateMatch(
      cand: bestCand,
      targetTitle: query,
      yearHint: yearHint,
    )) {
      return null;
    }

    final bestMatch = bestCand.match;
    final imagesUri = _buildApiUri(
      cfg,
      '/${bestMatch.mediaType}/${bestMatch.tmdbId}/images',
      const <String, String>{
        'include_image_language': 'null,zh,en',
      },
    );
    final imagesOutcome = await _getJson(
      imagesUri,
      headers: _buildHeaders(cfg),
      timeout: timeout,
    );

    String cleanBackdropPath = '';
    bool isStrictlyTextless = false;
    String clearLogoPath = '';
    String clearLogoLang = '';

    if (imagesOutcome.ok && imagesOutcome.body != null) {
      final decoded = imagesOutcome.body!;
      final backdropSelection = _selectCleanHeroBackdrop(decoded['backdrops']);
      if (backdropSelection != null) {
        cleanBackdropPath = backdropSelection.filePath;
        isStrictlyTextless = backdropSelection.isStrictlyTextless;
      }
      final logoSelection = _selectBestClearLogo(decoded['logos']);
      if (logoSelection != null) {
        clearLogoPath = logoSelection.filePath;
        clearLogoLang = logoSelection.normalizedLanguage;
      }
    }

    if (cleanBackdropPath.isEmpty && bestMatch.backdropPath.isNotEmpty) {
      cleanBackdropPath = bestMatch.backdropPath;
      isStrictlyTextless = false;
    }

    final cleanBackdropUrl = cleanBackdropPath.isNotEmpty
        ? buildImageUrl(imageBase, cleanBackdropPath, size: cleanBackdropSize)
        : '';
    final clearLogoUrl = clearLogoPath.isNotEmpty
        ? buildImageUrl(imageBase, clearLogoPath, size: clearLogoSize)
        : '';
    final posterUrl = bestMatch.posterPath.isNotEmpty
        ? buildImageUrl(imageBase, bestMatch.posterPath, size: defaultPosterSize)
        : '';

    if (cleanBackdropUrl.isEmpty && clearLogoUrl.isEmpty && posterUrl.isEmpty) {
      return null;
    }

    return TmdbCleanHeroAssets(
      tmdbId: bestMatch.tmdbId,
      mediaType: bestMatch.mediaType,
      cleanBackdropUrl: cleanBackdropUrl,
      isStrictlyTextless: isStrictlyTextless,
      clearLogoUrl: clearLogoUrl,
      clearLogoLanguage: clearLogoLang,
      posterUrl: posterUrl,
    );
  }

  /// Resolves the single best TMDB artwork match for [rawTitle] using the
  /// in-memory LRU cache, in-flight request deduplication, two-phase landscape
  /// poster upgrade, and optional disk cache.
  ///
  /// When [fetchLandscapePoster] is `true`, fires [onPreliminaryMatch] right
  /// after `/3/search/multi` returns a valid 16:9 `backdropPath`, then fetches
  /// `/3/{tv|movie}/{id}/images` over the pooled keep-alive connection to
  /// upgrade to a localized Chinese/English HD landscape poster (or HD still).
  Future<TmdbArtworkMatch?> resolveArtwork(
    String rawTitle, {
    String year = '',
    bool? preferTv,
    TmdbConfig? config,
    String posterSize = defaultPosterSize,
    String backdropSize = defaultBackdropSize,
    bool forceRefresh = false,
    bool fetchLandscapePoster = true,
    void Function(TmdbArtworkMatch preliminary)? onPreliminaryMatch,
  }) async {
    final cfg = config ?? currentConfig;
    if (!cfg.isConfigured) return null;

    final cleaned = cleanSearchTitle(rawTitle);
    final query = cleaned.isNotEmpty ? cleaned : rawTitle.trim();
    if (query.isEmpty) return null;

    final yearHint = extractYearHint(rawTitle, year);
    final effectivePreferTv =
        preferTv ?? (inferPreferTv(rawTitle) ? true : null);
    final cacheKey = _buildCacheKey(
      query: query,
      year: yearHint,
      preferTv: effectivePreferTv,
      language: cfg.normalizedLanguage,
    );

    if (!_diskLoaded && _cacheFilePath != null) {
      await _ensureDiskCacheLoaded();
    }

    TmdbArtworkMatch? upgradeBase;
    if (!forceRefresh) {
      final cached = _getValidCacheEntry(cacheKey);
      if (cached != null) {
        if (cached.isNegative ||
            !fetchLandscapePoster ||
            cached.landscapeChecked) {
          return cached.match?.withImageBaseUrl(
            cfg.normalizedImageBaseUrl,
            posterSize: posterSize,
            backdropSize: backdropSize,
          );
        }
        upgradeBase = cached.match!.withImageBaseUrl(
          cfg.normalizedImageBaseUrl,
          posterSize: posterSize,
          backdropSize: backdropSize,
        );
      }
      final inflight = _inFlight[cacheKey];
      if (inflight != null &&
          (!fetchLandscapePoster || inflight.fetchLandscapePoster)) {
        if (onPreliminaryMatch != null) {
          final existingPrelim = inflight.preliminary;
          if (existingPrelim != null) {
            try {
              onPreliminaryMatch(
                existingPrelim.withImageBaseUrl(
                  cfg.normalizedImageBaseUrl,
                  posterSize: posterSize,
                  backdropSize: backdropSize,
                ),
              );
            } catch (_) {}
          } else {
            inflight.preliminaryListeners.add((prelim) {
              onPreliminaryMatch(
                prelim.withImageBaseUrl(
                  cfg.normalizedImageBaseUrl,
                  posterSize: posterSize,
                  backdropSize: backdropSize,
                ),
              );
            });
          }
        }
        final res = await inflight.future;
        return res?.withImageBaseUrl(
          cfg.normalizedImageBaseUrl,
          posterSize: posterSize,
          backdropSize: backdropSize,
        );
      }
    }

    final generation = _cacheGeneration;
    final tracker = _InFlightResolution(
      fetchLandscapePoster: fetchLandscapePoster,
    );
    if (onPreliminaryMatch != null) {
      tracker.preliminaryListeners.add(onPreliminaryMatch);
    }
    tracker.future = upgradeBase != null
        ? _upgradeCachedLandscape(
            base: upgradeBase,
            config: cfg,
            posterSize: posterSize,
            backdropSize: backdropSize,
            cacheKey: cacheKey,
            generation: generation,
            tracker: tracker,
          )
        : _resolveAndCache(
            rawTitle: rawTitle,
            yearHint: yearHint,
            preferTv: effectivePreferTv,
            config: cfg,
            posterSize: posterSize,
            backdropSize: backdropSize,
            cacheKey: cacheKey,
            generation: generation,
            fetchLandscapePoster: fetchLandscapePoster,
            tracker: tracker,
          );
    _inFlight[cacheKey] = tracker;
    try {
      return await tracker.future;
    } finally {
      if (identical(_inFlight[cacheKey], tracker)) {
        _inFlight.remove(cacheKey);
      }
    }
  }

  Future<TmdbArtworkMatch?> _upgradeCachedLandscape({
    required TmdbArtworkMatch base,
    required TmdbConfig config,
    required String posterSize,
    required String backdropSize,
    required String cacheKey,
    required int generation,
    required _InFlightResolution tracker,
  }) async {
    try {
      if (base.backdropPath.isNotEmpty) {
        tracker.notifyPreliminary(base);
      }
      var upgraded = base;
      final imgRes = await _fetchBestLandscapeImages(
        config,
        mediaType: base.mediaType,
        tmdbId: base.tmdbId,
      );
      if (imgRes != null) {
        final nextStillPath = imgRes.stillBackdropPath.isNotEmpty
            ? imgRes.stillBackdropPath
            : base.backdropPath;
        final nextLandscapePath = imgRes.landscapePosterPath;
        final nextCleanBackdropPath = imgRes.stillBackdropPath.isNotEmpty
            ? imgRes.stillBackdropPath
            : base.cleanBackdropPath;
        final nextClearLogoPath = imgRes.clearLogoPath.isNotEmpty
            ? imgRes.clearLogoPath
            : base.clearLogoPath;
        upgraded = base
            .copyWith(
              backdropPath: nextStillPath,
              landscapePosterPath: nextLandscapePath,
              cleanBackdropPath: nextCleanBackdropPath,
              clearLogoPath: nextClearLogoPath,
            )
            .withImageBaseUrl(
              config.normalizedImageBaseUrl,
              posterSize: posterSize,
              backdropSize: backdropSize,
            );
      }
      if (generation == _cacheGeneration) {
        _putCacheEntry(
          cacheKey,
          _TmdbCacheEntry(
            match: upgraded,
            cachedAtMs: _now().millisecondsSinceEpoch,
            landscapeChecked: true,
          ),
        );
      }
      return upgraded;
    } catch (_) {
      return base;
    }
  }

  Future<TmdbArtworkMatch?> _resolveAndCache({
    required String rawTitle,
    required String yearHint,
    required bool? preferTv,
    required TmdbConfig config,
    required String posterSize,
    required String backdropSize,
    required String cacheKey,
    required int generation,
    required bool fetchLandscapePoster,
    required _InFlightResolution tracker,
  }) async {
    try {
      final res = await _searchMatchesInternal(
        rawTitle,
        year: yearHint,
        preferTv: preferTv,
        config: config,
        maxResults: 6,
        posterSize: posterSize,
        backdropSize: backdropSize,
      );
      var best = res.matches.isNotEmpty ? res.matches.first : null;
      if (best != null && fetchLandscapePoster) {
        if (best.backdropPath.isNotEmpty) {
          tracker.notifyPreliminary(best);
        }
        final imgRes = await _fetchBestLandscapeImages(
          config,
          mediaType: best.mediaType,
          tmdbId: best.tmdbId,
        );
        if (imgRes != null) {
          final nextStillPath = imgRes.stillBackdropPath.isNotEmpty
              ? imgRes.stillBackdropPath
              : best.backdropPath;
          final nextLandscapePath = imgRes.landscapePosterPath;
          final nextCleanBackdropPath = imgRes.stillBackdropPath.isNotEmpty
              ? imgRes.stillBackdropPath
              : best.cleanBackdropPath;
          final nextClearLogoPath = imgRes.clearLogoPath.isNotEmpty
              ? imgRes.clearLogoPath
              : best.clearLogoPath;
          best = best
              .copyWith(
                backdropPath: nextStillPath,
                landscapePosterPath: nextLandscapePath,
                cleanBackdropPath: nextCleanBackdropPath,
                clearLogoPath: nextClearLogoPath,
              )
              .withImageBaseUrl(
                config.normalizedImageBaseUrl,
                posterSize: posterSize,
                backdropSize: backdropSize,
              );
        }
      }
      // Only write negative misses when TMDB actually responded with 2xx;
      // transient network/auth errors should not poison the 6-hour miss cache.
      if (generation == _cacheGeneration &&
          (best != null || res.anyRequestSucceeded)) {
        _putCacheEntry(
          cacheKey,
          _TmdbCacheEntry(
            match: best,
            cachedAtMs: _now().millisecondsSinceEpoch,
            landscapeChecked:
                fetchLandscapePoster || (best?.landscapePosterPath.isNotEmpty ?? false),
          ),
        );
      }
      return best;
    } catch (_) {
      return null;
    }
  }

  /// Resolves artwork for a batch of [descriptors] with strictly bounded
  /// concurrency (default 12). Streams preliminary and upgraded matches via
  /// [onProgressMatch]. Individual misses or failures never throw.
  Future<Map<String, TmdbArtworkMatch>> enrichArtworkBatch(
    Iterable<TmdbArtworkQuery> descriptors, {
    TmdbConfig? config,
    int maxConcurrency = defaultBatchConcurrency,
    String posterSize = defaultPosterSize,
    String backdropSize = defaultBackdropSize,
    bool fetchLandscapePoster = true,
    void Function(String key, TmdbArtworkMatch match)? onProgressMatch,
  }) async {
    final cfg = config ?? currentConfig;
    if (!cfg.isConfigured) return const <String, TmdbArtworkMatch>{};

    final items = descriptors
        .where((d) => d.key.trim().isNotEmpty && d.title.trim().isNotEmpty)
        .toList(growable: false);
    if (items.isEmpty) return const <String, TmdbArtworkMatch>{};

    final concurrency = math.min(maxConcurrency.clamp(1, 16), items.length);
    final results = <String, TmdbArtworkMatch>{};
    var cursor = 0;

    Future<void> worker() async {
      while (true) {
        final index = cursor++;
        if (index >= items.length) break;
        final item = items[index];
        try {
          var emittedPreliminary = false;
          var lastLandscape = '';
          var lastPoster = '';
          final match = await resolveArtwork(
            item.title,
            year: item.year,
            preferTv: item.preferTv,
            config: cfg,
            posterSize: posterSize,
            backdropSize: backdropSize,
            fetchLandscapePoster: fetchLandscapePoster,
            onPreliminaryMatch: onProgressMatch == null
                ? null
                : (preliminary) {
                    emittedPreliminary = true;
                    lastLandscape = preliminary.effectiveLandscapeUrl;
                    lastPoster = preliminary.posterUrl;
                    try {
                      onProgressMatch(item.key, preliminary);
                    } catch (_) {}
                  },
          );
          if (match != null) {
            results[item.key] = match;
            if (onProgressMatch != null &&
                (!emittedPreliminary ||
                    match.effectiveLandscapeUrl != lastLandscape ||
                    match.posterUrl != lastPoster)) {
              try {
                onProgressMatch(item.key, match);
              } catch (_) {}
            }
          }
        } catch (_) {
          // Individual lookup failures must not fail the batch.
        }
      }
    }

    await Future.wait(
      List<Future<void>>.generate(concurrency, (_) => worker()),
    );
    return results;
  }

  /// Tests connectivity and credentials against TMDB's lightweight official
  /// `/3/configuration` endpoint.
  ///
  /// Returns `{ok, latencyMs, statusCode, message, imageBaseUrl}`.
  Future<Map<String, dynamic>> testConnection(TmdbConfig config) async {
    final imageBase = config.normalizedImageBaseUrl;
    if (config.bearerToken.isEmpty) {
      return <String, dynamic>{
        'ok': false,
        'latencyMs': 0,
        'statusCode': 0,
        'message': '请先填写 TMDB API Key 或 Read Access Token',
        'imageBaseUrl': imageBase,
      };
    }
    if (config.apiBaseUrl.trim().isNotEmpty &&
        !TmdbConfig.isValidHttpUrl(config.apiBaseUrl)) {
      return <String, dynamic>{
        'ok': false,
        'latencyMs': 0,
        'statusCode': 0,
        'message': 'TMDB API 地址无效，请使用 http:// 或 https:// 开头',
        'imageBaseUrl': imageBase,
      };
    }

    final uri = _buildApiUri(config, '/configuration', const <String, String>{});
    final headers = _buildHeaders(config);
    final sw = Stopwatch()..start();

    try {
      final resp =
          await _httpClient.get(uri, headers: headers).timeout(requestTimeout);
      sw.stop();
      final latencyMs = sw.elapsedMilliseconds;
      final statusCode = resp.statusCode;

      if (statusCode >= 200 && statusCode < 300) {
        final decoded = _tryDecodeJsonMap(resp.body);
        if (decoded == null) {
          return <String, dynamic>{
            'ok': false,
            'latencyMs': latencyMs,
            'statusCode': statusCode,
            'message': 'TMDB 接口返回了非 JSON 数据，请检查反代地址',
            'imageBaseUrl': imageBase,
          };
        }
        _trippedHostsUntil.remove(uri.host.trim().toLowerCase());
        var effectiveImageBase = imageBase;
        if (config.imageBaseUrl.trim().isEmpty) {
          final images = decoded['images'];
          if (images is Map) {
            final secure = (images['secure_base_url'] ?? '').toString().trim();
            if (TmdbConfig.isValidHttpUrl(secure)) {
              effectiveImageBase = TmdbConfig.normalizeBaseUrl(
                secure,
                fallback: TmdbConfig.defaultImageBaseUrl,
              );
            }
          }
        }
        return <String, dynamic>{
          'ok': true,
          'latencyMs': latencyMs,
          'statusCode': statusCode,
          'message': 'TMDB 连接成功 (${latencyMs}ms)',
          'imageBaseUrl': effectiveImageBase,
        };
      }

      if (statusCode == 401 || statusCode == 403) {
        return <String, dynamic>{
          'ok': false,
          'latencyMs': latencyMs,
          'statusCode': statusCode,
          'message': 'TMDB 认证失败 (HTTP $statusCode)：请检查 API Key 或 Read Access Token',
          'imageBaseUrl': imageBase,
        };
      }

      return <String, dynamic>{
        'ok': false,
        'latencyMs': latencyMs,
        'statusCode': statusCode,
        'message': 'TMDB 接口响应异常 (HTTP $statusCode)',
        'imageBaseUrl': imageBase,
      };
    } on TimeoutException {
      sw.stop();
      return <String, dynamic>{
        'ok': false,
        'latencyMs': sw.elapsedMilliseconds,
        'statusCode': 0,
        'message': '连接 TMDB 超时，请检查网络或配置 API 反代地址',
        'imageBaseUrl': imageBase,
      };
    } catch (e) {
      sw.stop();
      final sanitized = e.toString().replaceAll(
            RegExp(r'api_key=[^&\s]+', caseSensitive: false),
            'api_key=***',
          );
      return <String, dynamic>{
        'ok': false,
        'latencyMs': sw.elapsedMilliseconds,
        'statusCode': 0,
        'message': '连接 TMDB 失败：$sanitized',
        'imageBaseUrl': imageBase,
      };
    }
  }

  // ---------------------------------------------------------------------------
  // HTTP & Scoring Internals
  // ---------------------------------------------------------------------------

  Uri _buildApiUri(
    TmdbConfig config,
    String endpointPath,
    Map<String, String> params,
  ) {
    final base = config.normalizedApiBaseUrl;
    final cleanEndpoint =
        endpointPath.startsWith('/') ? endpointPath : '/$endpointPath';
    final fullBase = base.endsWith('/3')
        ? '$base$cleanEndpoint'
        : '$base/3$cleanEndpoint';
    final baseUri = Uri.parse(fullBase);
    final mergedParams = <String, String>{
      ...baseUri.queryParameters,
      ...params,
      if (!config.isBearerToken) 'api_key': config.bearerToken,
    };
    return baseUri.replace(
      queryParameters: mergedParams.isEmpty ? null : mergedParams,
    );
  }

  Map<String, String> _buildHeaders(TmdbConfig config) {
    return <String, String>{
      'Accept': 'application/json',
      'User-Agent': _userAgent,
      if (config.isBearerToken) 'Authorization': 'Bearer ${config.bearerToken}',
    };
  }

  Duration _effectiveTimeoutForUri(Uri uri, {Duration? timeout}) {
    final base = timeout ?? requestTimeout;
    if (isDirectTmdbHost(uri.host)) {
      return base < directHostFastTimeout ? base : directHostFastTimeout;
    }
    return base;
  }

  Future<_JsonFetchOutcome> _getJson(
    Uri uri, {
    required Map<String, String> headers,
    Duration? timeout,
    bool enforceCircuitBreaker = true,
  }) async {
    final host = uri.host.trim().toLowerCase();
    if (enforceCircuitBreaker && isHostCircuitOpen(host)) {
      return const _JsonFetchOutcome(
        ok: false,
        statusCode: 0,
        circuitBlocked: true,
      );
    }
    final effectiveTimeout = _effectiveTimeoutForUri(uri, timeout: timeout);
    try {
      final resp =
          await _httpClient.get(uri, headers: headers).timeout(effectiveTimeout);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return _JsonFetchOutcome(ok: false, statusCode: resp.statusCode);
      }
      final decoded = _tryDecodeJsonMap(resp.body);
      if (decoded == null) {
        return _JsonFetchOutcome(ok: false, statusCode: resp.statusCode);
      }
      return _JsonFetchOutcome(
        ok: true,
        statusCode: resp.statusCode,
        body: decoded,
      );
    } catch (e) {
      if (enforceCircuitBreaker && isNetworkCircuitError(e)) {
        tripHostCircuit(host);
      }
      return const _JsonFetchOutcome(ok: false, statusCode: 0);
    }
  }

  Future<_EndpointFetchResult> _fetchSearchEndpoint(
    TmdbConfig config,
    String endpointPath, {
    required String query,
    required String language,
    String? forcedMediaType,
    required String posterSize,
    required String backdropSize,
    Duration? timeout,
  }) async {
    final uri = _buildApiUri(
      config,
      endpointPath,
      <String, String>{
        'query': query,
        'language': language,
        'include_adult': 'false',
      },
    );
    final headers = _buildHeaders(config);
    try {
      final outcome = await _getJson(
        uri,
        headers: headers,
        timeout: timeout,
      );
      if (!outcome.ok || outcome.body == null) {
        return const _EndpointFetchResult(
          succeeded: false,
          items: <_RawTmdbCandidate>[],
        );
      }
      final decoded = outcome.body!;
      final rawResults = decoded['results'];
      if (rawResults is! List) {
        return const _EndpointFetchResult(
          succeeded: true,
          items: <_RawTmdbCandidate>[],
        );
      }

      final imageBase = config.normalizedImageBaseUrl;
      final parsed = <_RawTmdbCandidate>[];
      var order = 0;
      for (final rawItem in rawResults) {
        if (rawItem is! Map) continue;
        final item = Map<String, dynamic>.from(rawItem);
        final mediaType = forcedMediaType ??
            (item['media_type'] ?? '').toString().trim().toLowerCase();
        if (mediaType != 'tv' && mediaType != 'movie') continue;

        final id = (item['id'] as num?)?.toInt() ??
            int.tryParse((item['id'] ?? '').toString()) ??
            0;
        if (id <= 0) continue;

        final title = mediaType == 'tv'
            ? (item['name'] ?? item['title'] ?? item['original_name'] ?? '')
                .toString()
                .trim()
            : (item['title'] ?? item['name'] ?? item['original_title'] ?? '')
                .toString()
                .trim();
        final originalTitle = mediaType == 'tv'
            ? (item['original_name'] ?? item['original_title'] ?? '')
                .toString()
                .trim()
            : (item['original_title'] ?? item['original_name'] ?? '')
                .toString()
                .trim();
        if (title.isEmpty && originalTitle.isEmpty) continue;

        final dateRaw = mediaType == 'tv'
            ? (item['first_air_date'] ?? item['release_date'] ?? '').toString()
            : (item['release_date'] ?? item['first_air_date'] ?? '').toString();
        final yearMatch = _year4Re.firstMatch(dateRaw);
        final year = yearMatch?.group(1) ?? '';

        final posterPath = _cleanImagePath(item['poster_path']);
        final backdropPath = _cleanImagePath(item['backdrop_path']);
        final overview = (item['overview'] ?? '').toString().trim();

        final rawVote = item['vote_average'];
        final vote = rawVote is num
            ? rawVote.toDouble()
            : (rawVote != null ? double.tryParse(rawVote.toString()) : null);
        final validVote =
            (vote != null && vote > 0 && vote <= 10.0) ? vote : null;

        final rawEps = item['number_of_episodes'];
        final eps = rawEps is num
            ? rawEps.toInt()
            : (rawEps != null ? int.tryParse(rawEps.toString()) : null);
        final validEps = (eps != null && eps > 0) ? eps : null;

        final popularity = (item['popularity'] as num?)?.toDouble() ?? 0.0;

        parsed.add(
          _RawTmdbCandidate(
            match: TmdbArtworkMatch(
              tmdbId: id,
              mediaType: mediaType,
              title: title.isNotEmpty ? title : originalTitle,
              originalTitle: originalTitle,
              year: year,
              posterPath: posterPath,
              backdropPath: backdropPath,
              posterUrl: buildImageUrl(imageBase, posterPath, size: posterSize),
              backdropUrl:
                  buildImageUrl(imageBase, backdropPath, size: backdropSize),
              overview: overview,
              voteAverage: validVote,
              episodeCount: validEps,
            ),
            popularity: popularity,
            orderIndex: order++,
          ),
        );
      }
      return _EndpointFetchResult(succeeded: true, items: parsed);
    } catch (_) {
      return const _EndpointFetchResult(
        succeeded: false,
        items: <_RawTmdbCandidate>[],
      );
    }
  }

  static String _cleanImagePath(Object? raw) {
    if (raw == null) return '';
    final s = raw.toString().trim();
    if (s.isEmpty || s == 'null') return '';
    return s;
  }

  static Map<String, dynamic>? _tryDecodeJsonMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }

  static double _scoreCandidate(
    _RawTmdbCandidate cand, {
    required String targetTitle,
    required String yearHint,
    required bool? preferTv,
  }) {
    final m = cand.match;
    var score = 0.0;

    final targetNorm = _normalizeForMatch(targetTitle);
    final titleNorm = _normalizeForMatch(m.title);
    final cleanedTitleNorm = _normalizeForMatch(cleanSearchTitle(m.title));
    final origNorm = _normalizeForMatch(m.originalTitle);

    if (targetNorm.isNotEmpty) {
      if (titleNorm == targetNorm ||
          cleanedTitleNorm == targetNorm ||
          (origNorm.isNotEmpty && origNorm == targetNorm)) {
        score += 100.0;
      } else if (_isPrefixOrContains(titleNorm, targetNorm) ||
          _isPrefixOrContains(cleanedTitleNorm, targetNorm) ||
          (origNorm.isNotEmpty && _isPrefixOrContains(origNorm, targetNorm))) {
        score += 50.0;
        if (titleNorm.startsWith(targetNorm) ||
            origNorm.startsWith(targetNorm)) {
          score += 5.0;
        }
      } else {
        score += _tokenOverlapScore(targetTitle, m.title, m.originalTitle);
      }
    }

    final targetYear = int.tryParse(yearHint);
    final candYear = int.tryParse(m.year);
    if (targetYear != null && candYear != null) {
      final diff = (candYear - targetYear).abs();
      if (diff == 0) {
        score += 35.0;
      } else if (diff == 1) {
        score += 15.0;
      } else if (diff >= 10) {
        score -= 10.0;
      }
    }

    if (preferTv != null) {
      final matchesType = preferTv ? m.mediaType == 'tv' : m.mediaType == 'movie';
      if (matchesType) {
        score += 15.0;
      }
    }

    if (m.posterPath.isNotEmpty) score += 12.0;
    if (m.backdropPath.isNotEmpty) score += 10.0;

    // Popularity & vote tiebreaker (capped so it never overrides title/year).
    if (cand.popularity > 0) {
      score += math.min(8.0, math.log(1.0 + cand.popularity) * 1.5);
    }
    if (m.voteAverage != null && m.voteAverage! > 0) {
      score += math.min(5.0, m.voteAverage! / 2.0);
    }

    return score;
  }

  /// Strict verification before fetching `/images` ClearLogos/Clean Backdrops
  /// so an unrelated TMDB search fallback (`results[0]`) or different-era work
  /// never attaches the wrong movie's ClearLogo.
  static bool _isReliableHeroCandidateMatch({
    required _RawTmdbCandidate cand,
    required String targetTitle,
    required String yearHint,
  }) {
    final m = cand.match;
    final targetNorm = _normalizeForMatch(targetTitle);
    if (targetNorm.isEmpty) return false;

    final titleNorm = _normalizeForMatch(m.title);
    final cleanedTitleNorm = _normalizeForMatch(cleanSearchTitle(m.title));
    final origNorm = _normalizeForMatch(m.originalTitle);

    final isExact = titleNorm == targetNorm ||
        cleanedTitleNorm == targetNorm ||
        (origNorm.isNotEmpty && origNorm == targetNorm);

    bool titleMatches = isExact;
    if (!titleMatches && targetNorm.length >= 4) {
      final prefixMatch = (titleNorm.startsWith(targetNorm) &&
              (titleNorm.length - targetNorm.length) <= 6) ||
          (targetNorm.startsWith(titleNorm) &&
              titleNorm.length >= 4 &&
              (targetNorm.length - titleNorm.length) <= 6) ||
          (cleanedTitleNorm.startsWith(targetNorm) &&
              (cleanedTitleNorm.length - targetNorm.length) <= 6) ||
          (origNorm.isNotEmpty &&
              origNorm.startsWith(targetNorm) &&
              (origNorm.length - targetNorm.length) <= 6);
      final overlap = _tokenOverlapScore(targetTitle, m.title, m.originalTitle);
      titleMatches = prefixMatch || overlap >= 22.0;
    }
    if (!titleMatches) return false;

    final targetYear = int.tryParse(yearHint);
    final candYear = int.tryParse(m.year);
    if (targetYear != null && candYear != null) {
      if ((candYear - targetYear).abs() >= 3) {
        return false;
      }
    }
    return true;
  }

  static bool _isPrefixOrContains(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    return a.startsWith(b) || b.startsWith(a) || a.contains(b) || b.contains(a);
  }

  static double _tokenOverlapScore(
    String target,
    String title,
    String originalTitle,
  ) {
    Set<String> tokenize(String s) => s
        .toLowerCase()
        .split(RegExp(r'[^a-z0-9\u4e00-\u9fff]+'))
        .where((t) => t.length >= 2)
        .toSet();

    final targetTokens = tokenize(target);
    if (targetTokens.isEmpty) return 0.0;
    final candTokens = <String>{
      ...tokenize(title),
      ...tokenize(originalTitle),
    };
    if (candTokens.isEmpty) return 0.0;
    final overlap = targetTokens.intersection(candTokens).length;
    if (overlap == 0) return 0.0;
    return 25.0 * (overlap / targetTokens.length);
  }

  // ---------------------------------------------------------------------------
  // LRU Memory Cache & Debounced Atomic Disk Persistence
  // ---------------------------------------------------------------------------

  static String _buildCacheKey({
    required String query,
    required String year,
    required bool? preferTv,
    required String language,
  }) {
    final norm = _normalizeForMatch(query);
    final typeTag = preferTv == null ? 'any' : (preferTv ? 'tv' : 'movie');
    return '$norm|${year.trim()}|$typeTag|${language.toLowerCase()}';
  }

  _TmdbCacheEntry? _getValidCacheEntry(String key) {
    final entry = _cache.remove(key);
    if (entry == null) return null;
    if (entry.isExpired(_now().millisecondsSinceEpoch)) {
      _scheduleDiskSave();
      return null;
    }
    // Re-insert at tail for LRU recency.
    _cache[key] = entry;
    return entry;
  }

  void _putCacheEntry(String key, _TmdbCacheEntry entry) {
    _cache.remove(key);
    _cache[key] = entry;
    while (_cache.length > maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _scheduleDiskSave();
  }

  Future<void> _ensureDiskCacheLoaded() {
    if (_diskLoaded || _cacheFilePath == null) {
      return Future<void>.value();
    }
    return _diskLoadFuture ??= _loadCacheFromDiskInternal();
  }

  /// Explicitly loads cached entries from the configured disk cache file.
  Future<void> loadCacheFromDisk({bool force = false}) async {
    if (_cacheFilePath == null) return;
    if (force) {
      _diskLoaded = false;
      _diskLoadFuture = null;
    }
    await _ensureDiskCacheLoaded();
  }

  Future<void> _loadCacheFromDiskInternal() async {
    final path = _cacheFilePath;
    if (path == null) {
      _diskLoaded = true;
      return;
    }
    try {
      final file = File(path);
      if (!await file.exists()) {
        _diskLoaded = true;
        return;
      }
      final content = await file.readAsString();
      final decoded = jsonDecode(content);
      if (decoded is Map) {
        final rawEntries = decoded['entries'];
        if (rawEntries is Map) {
          final nowMs = _now().millisecondsSinceEpoch;
          for (final entry in rawEntries.entries) {
            final key = entry.key.toString();
            final val = entry.value;
            if (key.isEmpty || val is! Map) continue;
            final parsed = _TmdbCacheEntry.fromJson(
              Map<String, dynamic>.from(val),
            );
            if (parsed == null || parsed.isExpired(nowMs)) continue;
            if (!_cache.containsKey(key)) {
              _cache[key] = parsed;
              while (_cache.length > maxCacheEntries) {
                _cache.remove(_cache.keys.first);
              }
            }
          }
        }
      }
    } catch (_) {
      // Ignore corrupted or unreadable cache files.
    } finally {
      _diskLoaded = true;
    }
  }

  void _scheduleDiskSave() {
    if (_cacheFilePath == null) return;
    _saveDirty = true;
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDebounce, () {
      unawaited(flushCache());
    });
  }

  /// Immediately persists any pending cache changes using an atomic temp-file
  /// rename so partially written JSON can never corrupt the cache.
  Future<void> flushCache() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final path = _cacheFilePath;
    if (path == null || !_saveDirty) return;

    // Wait for any in-progress disk write before writing the latest snapshot.
    if (_activeDiskWrite != null) {
      try {
        await _activeDiskWrite;
      } catch (_) {}
      if (!_saveDirty) return;
    }

    _saveDirty = false;
    final writeFuture = _writeCacheAtomically(path);
    _activeDiskWrite = writeFuture;
    try {
      await writeFuture;
    } finally {
      if (identical(_activeDiskWrite, writeFuture)) {
        _activeDiskWrite = null;
      }
    }
  }

  Future<void> _writeCacheAtomically(String path) async {
    final nowMs = _now().millisecondsSinceEpoch;
    final entriesPayload = <String, dynamic>{};
    for (final entry in _cache.entries) {
      if (!entry.value.isExpired(nowMs)) {
        entriesPayload[entry.key] = entry.value.toJson();
      }
    }
    final payload = jsonEncode(<String, dynamic>{
      'version': _diskCacheVersion,
      'updatedAtMs': nowMs,
      'entries': entriesPayload,
    });

    final targetFile = File(path);
    final tmpPath = '$path.tmp.${DateTime.now().microsecondsSinceEpoch}';
    final tmpFile = File(tmpPath);
    try {
      final parent = targetFile.parent;
      if (!await parent.exists()) {
        await parent.create(recursive: true);
      }
      await tmpFile.writeAsString(payload, flush: true);
      await tmpFile.rename(targetFile.path);
    } catch (_) {
      try {
        if (await tmpFile.exists()) {
          await tmpFile.delete();
        }
      } catch (_) {}
    }
  }

  /// Clears all in-memory cache entries and optionally deletes the disk cache.
  Future<void> clearCache({bool deleteDiskFile = true}) async {
    _cacheGeneration++;
    _saveTimer?.cancel();
    _saveTimer = null;
    _saveDirty = false;
    _cache.clear();
    _diskLoaded = true;
    _diskLoadFuture = null;
    if (deleteDiskFile && _cacheFilePath != null) {
      try {
        final file = File(_cacheFilePath!);
        if (await file.exists()) {
          await file.delete();
        }
      } catch (_) {}
    }
  }

  /// Releases pending timers and any internally owned HTTP client.
  void dispose() {
    _saveTimer?.cancel();
    _saveTimer = null;
    _ownedClient?.close();
    _ownedClient = null;
  }
}
