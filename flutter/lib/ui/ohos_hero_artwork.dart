// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';

import '../core/curated_discovery.dart';
import '../core/models.dart';
import 'ohos_mobile_controls.dart';
import 'poster_image.dart';
import 'tv/tv_focus_widgets.dart';

const _canvas = Color(0xFF10151C);

/// Keep the slots scoped to the subscription and work even when two providers
/// use the same numeric ID, or a detail response corrects an artwork URL.
typedef _ArtKey = (
  String,
  String,
  String,
  String,
  String,
  String,
  String,
  bool
);

class OhosHeroArtwork extends StatefulWidget {
  final CmsSite site;
  final CmsVideo video;
  final bool logo;
  final ImageProvider? fallbackImage;
  final ImageProvider? readyBackdrop;
  final bool backdropResolved;
  final BoxFit fit;
  final double titleSize;
  final Alignment alignment;

  const OhosHeroArtwork.backdrop({
    super.key,
    required this.site,
    required this.video,
    this.fallbackImage,
    this.readyBackdrop,
    this.backdropResolved = false,
    this.fit = BoxFit.cover,
    this.alignment = Alignment.center,
  })  : logo = false,
        titleSize = 0;

  const OhosHeroArtwork.title({
    super.key,
    required this.site,
    required this.video,
    this.titleSize = 32,
    this.alignment = Alignment.centerLeft,
  })  : logo = true,
        fallbackImage = null,
        readyBackdrop = null,
        backdropResolved = false,
        fit = BoxFit.contain;

  // Keyed weakly by the validated bytes, including private or replaced art.
  static final _aspectRatios = Expando<double>('validated backdrop ratio');
  static double backdropAspectRatio(Uint8List bytes) => _aspectRatios[bytes] ?? 16 / 9;

  /// Reuse the same validated widescreen still and private-cache rules on the TV wall.
  static Future<Uint8List?> loadBackdrop(CmsSite site, CmsVideo video) async {
    final art = OhosHeroArtwork.backdrop(site: site, video: video);
    return _OhosHeroArtworkState._cached(art) ??
        await _OhosHeroArtworkState._request(art);
  }

  /// Center a source-provided focal point in the visible crop. At the edge,
  /// keep the image covering the viewport instead of revealing the canvas.
  static Alignment cropAlignment(CmsBackdropFocus? focus, Size viewport,
      {Alignment fallback = Alignment.center, double sourceAspectRatio = 16 / 9}) {
    if (focus == null || viewport.isEmpty || !viewport.isFinite) return fallback;
    final original = Size(sourceAspectRatio, 1);
    final visible = applyBoxFit(BoxFit.cover, original, viewport).source;
    double align(double point, double extent, double crop, double defaultAxis) {
      final overflow = extent - crop;
      if (overflow < .00001) return defaultAxis;
      final start = (point * extent - crop / 2).clamp(0.0, overflow);
      return 2 * start / overflow - 1;
    }
    return Alignment(
      align(focus.x, original.width, visible.width, fallback.x),
      align(focus.y, original.height, visible.height, fallback.y),
    );
  }

  String get _sourceUrl {
    if (logo) return video.clearLogo;
    if (video.backdrop.isNotEmpty) return video.backdrop;
    if (CuratedDiscoveryService.isCuratedSite(site)) {
      final still = CuratedDiscoveryService.backdropFor(video);
      if (still != video.poster) return still;
    }
    return '';
  }

  _ArtKey get _identity => (
        site.subscriptionId,
        site.key,
        site.api,
        video.id,
        video.title,
        video.year,
        _sourceUrl,
        logo,
      );

  @override
  State<OhosHeroArtwork> createState() => _OhosHeroArtworkState();
}

class _OhosHeroArtworkState extends State<OhosHeroArtwork> {
  // Store only validated URLs here. PosterLoader owns compressed bytes, its
  // byte budget, request coalescing and the separate lockable private cache.
  static final _urls = LruMap<_ArtKey, String>(128);
  static final _pending = <_ArtKey, Future<Uint8List?>>{};
  static final _misses = LruMap<_ArtKey, DateTime>(128);
  Uint8List? _bytes;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(OhosHeroArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.backdropResolved != oldWidget.backdropResolved ||
        widget._identity != oldWidget._identity ||
        widget.site.isEffectivelyPrivate !=
            oldWidget.site.isEffectivelyPrivate) {
      _load();
    }
  }

  void _load() {
    final epoch = ++_epoch;
    final art = widget;
    if (art.backdropResolved) {
      _bytes = null;
      return;
    }
    _bytes = _cached(art);
    if (_bytes != null) return;
    final future = _request(art);
    future.then((bytes) {
      if (mounted && epoch == _epoch && bytes != null) {
        setState(() => _bytes = bytes);
      }
    });
  }

  static Uint8List? _cached(OhosHeroArtwork art) {
    final url = art.site.isEffectivelyPrivate ? null : _urls[art._identity];
    final bytes = url == null ? null : PosterLoader.peekMemory(url);
    if (bytes == null || (!art.logo && OhosHeroArtwork._aspectRatios[bytes] == null)) {
      return null;
    }
    return bytes;
  }

  static Future<Uint8List?> _request(OhosHeroArtwork art) {
    if (art.site.isEffectivelyPrivate) return _resolve(art);
    final key = art._identity;
    final missed = _misses[key];
    if (missed != null && DateTime.now().difference(missed).inMinutes < 5) {
      return Future.value(null);
    }
    return _pending.putIfAbsent(key, () => _resolve(art).whenComplete(() {
      _pending.remove(key);
    }));
  }

  static Future<Uint8List?> _resolve(OhosHeroArtwork art) async {
    final private = art.site.isEffectivelyPrivate;
    final key = art._identity;
    Future<Uint8List?> tryUrl(String url) async {
      if (url.isEmpty) return null;
      if (!art.logo && _contactSheetPath.hasMatch(Uri.tryParse(url)?.path ?? '')) return null;
      try {
        final bytes = await PosterLoader.load(url, isPrivate: private);
        if (!await _valid(bytes, logo: art.logo)) return null;
        if (!private) _urls[key] = url;
        return bytes;
      } catch (_) {
        return null;
      }
    }

    final direct = await tryUrl(art._sourceUrl);
    if (direct != null) return direct;
    // Resolve a missing title logo only with the exact film title and year.
    // Keep the source's explicit still and logo authoritative for the same work.
    final mayDiscover = art.logo ||
        (art._sourceUrl.isEmpty && art.video.clearLogo.isEmpty);
    if (!private && mayDiscover &&
        RegExp(r'(?:19|20)\d{2}').hasMatch(art.video.year) &&
        !art.site.isEmby && !art.site.isExternalMediaLibrary &&
        art.video.title.trim().isNotEmpty) {
      try {
        final candidates = art.logo
            ? await PosterLoader.officialTitleLogoUrls(art.video.title, art.video.year)
            : await PosterLoader.officialStillUrls(art.video.title, art.video.year);
        for (final candidate in candidates.take(3)) {
          final bytes = await tryUrl(candidate);
          if (bytes != null) return bytes;
        }
      } catch (_) {}
    }
    if (!private) _misses[key] = DateTime.now();
    return null;
  }

  // Storyboard sprites and contact sheets are editorially different from a
  // still even when their outside dimensions happen to match a film frame.
  static final _contactSheetPath = RegExp(
    r'(?:^|[/_.-])(?:contact[-_ ]?sheet|sprite[-_ ]?sheet|storyboards?|filmstrip|poster[-_ ]?(?:grid|collage)|montage|collage|拼图)(?:[/_. -]|$)',
    caseSensitive: false,
  );

  static Future<bool> _valid(Uint8List bytes, {required bool logo}) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    try {
      final image = await ui.ImageDescriptor.encoded(buffer);
      try {
        if (image.height == 0) return false;
        final ratio = image.width / image.height;
        if (!logo) {
          if (image.width < 1280 || image.height < 720 || ratio < 1.70 || ratio > 2.50) {
            return false;
          }
          OhosHeroArtwork._aspectRatios[bytes] = ratio;
          return true;
        }
        if (ratio < 1.12 || ratio > 14 || image.width < 96) return false;
        final codec = await image.instantiateCodec(targetWidth: 96);
        try {
          final frame = await codec.getNextFrame();
          try {
            final rgba = await frame.image
                .toByteData(format: ui.ImageByteFormat.rawRgba);
            if (rgba == null) return false;
            int transparent = 0, ink = 0;
            for (int i = 3; i < rgba.lengthInBytes; i += 4) {
              final alpha = rgba.getUint8(i);
              if (alpha < 16) transparent++;
              if (alpha > 128) ink++;
            }
            final pixels = rgba.lengthInBytes ~/ 4;
            return transparent > pixels * 0.03 && ink > pixels * 0.02;
          } finally {
            frame.image.dispose();
          }
        } finally {
          codec.dispose();
        }
      } finally {
        image.dispose();
      }
    } finally {
      buffer.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (widget.logo) {
      final title = widget.video.title;
      final fallback = Text(title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: widget.alignment == Alignment.center
              ? TextAlign.center
              : TextAlign.start,
          style: TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w800,
              fontSize: widget.titleSize,
              height: 1.06,
              shadows: const [Shadow(color: Colors.black87, blurRadius: 6)]));
      if (bytes == null) return fallback;
      return ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: widget.titleSize * 2.25,
            maxWidth: widget.titleSize * 8.5),
        child: Image.memory(bytes,
              key: ValueKey(widget._identity),
              semanticLabel: title,
              cacheWidth: (widget.titleSize *
                      8.5 *
                      MediaQuery.devicePixelRatioOf(context))
                  .ceil()
                  .clamp(96, 1000),
              fit: BoxFit.contain,
              alignment: widget.alignment,
              gaplessPlayback: false,
              errorBuilder: (_, __, ___) => fallback),
      );
    }
    return LayoutBuilder(builder: (context, box) {
      final displayed = widget.backdropResolved ? widget.readyBackdrop : widget.fallbackImage;
      final provider = displayed is ResizeImage ? displayed.imageProvider : displayed;
      final source = bytes ?? (provider is MemoryImage ? provider.bytes : null);
      final ratio = source == null ? 16 / 9 : OhosHeroArtwork.backdropAspectRatio(source);
      final alignment = widget.fit == BoxFit.cover
          ? OhosHeroArtwork.cropAlignment(widget.video.backdropFocus, box.biggest,
              sourceAspectRatio: ratio, fallback: widget.alignment)
          : widget.alignment;
      final fallback = ColoredBox(
        color: _canvas,
        child: displayed == null ? null : Image(
          key: ValueKey(widget._identity),
          image: displayed,
          fit: widget.backdropResolved ? widget.fit : BoxFit.contain,
          alignment: alignment,
          excludeFromSemantics: true,
          errorBuilder: (_, __, ___) => const SizedBox.expand(),
        ),
      );
      if (bytes == null) return fallback;
      final windowWidth = MediaQuery.sizeOf(context).width;
      final width = box.hasBoundedWidth ? box.maxWidth : windowWidth;
      // A portrait crop displays only a slice of the original wide image. Size
      // the decode for the full scaled still before Flutter crops that slice.
      final paintWidth = widget.fit == BoxFit.cover && box.hasBoundedHeight
          ? math.max(width, box.maxHeight * ratio)
          : width;
      final pixels = (paintWidth * MediaQuery.devicePixelRatioOf(context))
          .ceil().clamp(1, 3840);
      return Image.memory(bytes,
        key: ValueKey(widget._identity),
        fit: widget.fit, alignment: alignment,
        excludeFromSemantics: true,
        // ResizeImage, used by Image.memory, also caps at the native size.
        cacheWidth: pixels,
        gaplessPlayback: false,
        frameBuilder: (context, child, frame, sync) => sync || frame != null ? child : fallback,
        errorBuilder: (_, __, ___) => fallback,
      );
    });
  }
}

class OhosFeaturedHero extends StatelessWidget {
  final CmsSite site;
  final CmsVideo video;
  final bool tv;
  final bool autofocus;
  final VoidCallback? onTvFocus;
  final FocusNode? tvPlayFocus;
  final FocusNode? tvDetailFocus;
  final ImageProvider? readyBackdrop;
  final bool backdropResolved;
  final bool resume;
  final String? playLabel;
  final ValueListenable<double>? scrollOffset;
  final bool showPlay;
  final VoidCallback onOpen;
  final VoidCallback? onChangeSource;
  final VoidCallback onPlay;

  const OhosFeaturedHero({
    super.key,
    required this.site,
    required this.video,
    required this.onOpen,
    this.onChangeSource,
    required this.onPlay,
    this.tv = false,
    this.autofocus = false,
    this.onTvFocus,
    this.tvPlayFocus,
    this.tvDetailFocus,
    this.readyBackdrop,
    this.backdropResolved = false,
    this.resume = false,
    this.playLabel,
    this.scrollOffset,
    this.showPlay = true,
  });

  @override
  Widget build(BuildContext context) {
    final label = playLabel ?? (resume ? '继续观看' : '播放');
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final phone = !tv && width < 600;
        final window = MediaQuery.sizeOf(context);
        final safeInsets = MediaQuery.paddingOf(context);
        final height =
            window.height *
            (tv
                ? .82
                : phone
                ? .73
                : .80);
        final margin = tv
            ? (width * .045).clamp(32.0, 88.0).toDouble()
            : phone
            ? 20.0
            : (width * .044).clamp(28.0, 66.0).toDouble();
        final short = height < 380;
        final titleSize = tv
            ? (width * .035).clamp(30.0, 62.0).toDouble()
            : phone
            ? 32.0
            : (width * .041).clamp(34.0, 54.0).toDouble();
        final metadata = [video.year, video.area, video.remarks]
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toSet()
            .join('  ·  ');
        final synopsis = video.description.trim();
        final background = OhosHeroArtwork.backdrop(
          site: site,
          video: video,
          // Preserve headroom in a wide stage. Portrait crops favour the
          // subject side, away from the information on the left.
          alignment: phone ? const Alignment(.13, -1) : Alignment.topCenter,
          fit: BoxFit.cover,
          readyBackdrop: readyBackdrop,
          backdropResolved: backdropResolved,
        );
        const shadow = [
          Shadow(color: Colors.black87, blurRadius: 6, offset: Offset(0, 1)),
        ];
        return SizedBox(
          key: const ValueKey('ohos-immersive-hero-stage'),
          width: width,
          child: Stack(
            children: [
              // The final transparent pixels show the actual page, including its
              // ambient colour. There is no edge or fixed-colour card below the still.
              Positioned.fill(
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (bounds) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0, .80, .92, 1],
                    colors: [
                      Colors.white,
                      Colors.white,
                      Color(0xCBFFFFFF),
                      Colors.transparent,
                    ],
                  ).createShader(bounds),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (scrollOffset == null)
                        background
                      else
                        ClipRect(
                          child: OhosScrollLayer(
                            key: const ValueKey('ohos-hero-scroll-layer'),
                            offset: scrollOffset!,
                            distance: 12,
                            child: background,
                          ),
                        ),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Color(0x97060A10),
                              Colors.transparent,
                              Colors.transparent,
                            ],
                            stops: [0, .23, 1],
                          ),
                        ),
                      ),
                      if (phone)
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.transparent,
                                Color(0x05060A10),
                                Color(0xCB060A10),
                                Color(0xED060A10),
                              ],
                              stops: [0, .49, .85, 1],
                            ),
                          ),
                        )
                      else
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.bottomLeft,
                              end: Alignment(.46, -.38),
                              colors: [
                                Color(0xE3060910),
                                Color(0xB7060910),
                                Color(0x4B060910),
                                Colors.transparent,
                              ],
                              stops: [0, .26, .58, 1],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              // When a short split window or a large text setting needs more room,
              // the content grows with the page and the actions remain reachable.
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: height),
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    margin + safeInsets.left,
                    safeInsets.top + (tv ? 96 : 72),
                    margin + safeInsets.right,
                    short ? 16 : height * (phone ? .052 : .092),
                  ),
                  child: Align(
                    alignment: Alignment.bottomLeft,
                    child: SizedBox(
                      width: phone
                          ? width - margin * 2
                          : math.min(width * .61, 790),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          OhosHeroArtwork.title(
                            site: site,
                            video: video,
                            titleSize: titleSize,
                          ),
                          if (metadata.isNotEmpty && height >= 225) ...[
                            SizedBox(height: short ? 4 : 10),
                            Text(
                              metadata,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: tv
                                    ? 20
                                    : phone
                                    ? 14
                                    : 16,
                                fontWeight: FontWeight.w600,
                                shadows: shadow,
                              ),
                            ),
                          ],
                          if (synopsis.isNotEmpty &&
                              height >= (phone ? 470 : 385)) ...[
                            const SizedBox(height: 6),
                            Text(
                              synopsis,
                              maxLines: phone ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: const Color(0xFFECEFF3),
                                fontSize: tv
                                    ? 20
                                    : phone
                                    ? 14
                                    : 17,
                                height: 1.3,
                                shadows: shadow,
                              ),
                            ),
                          ],
                          SizedBox(height: short ? 8 : 15),
                          Wrap(
                            key: const ValueKey('ohos-hero-actions'),
                            spacing: phone ? 6 : 12,
                            runSpacing: 4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (showPlay)
                                if (tv)
                                  TvFocusPill(
                                    key: const ValueKey('ohos-home-play'),
                                    focusNode: tvPlayFocus,
                                    prominent: true,
                                    autofocus: autofocus,
                                    onFocusGained: onTvFocus,
                                    onSelect: onPlay,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.play_arrow_rounded,
                                          size: 28,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            label,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 22,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else
                                  OhosPlayButton(
                                    key: const ValueKey('ohos-home-play'),
                                    label: label,
                                    title: video.title,
                                    onPressed: onPlay,
                                  ),
                              if (tv)
                                TvFocusPill(
                                  focusNode: tvDetailFocus,
                                  onFocusGained: onTvFocus,
                                  onSelect: onOpen,
                                  child: const Text(
                                    '详情',
                                    style: TextStyle(fontSize: 20),
                                  ),
                                )
                              else
                                TextButton(
                                  onPressed: onOpen,
                                  style: _secondaryAction,
                                  child: const Text('详情'),
                                ),
                              if (!tv && onChangeSource != null)
                                TextButton(
                                  key: const ValueKey(
                                    'ohos-featured-change-source',
                                  ),
                                  style: _secondaryAction,
                                  onPressed: onChangeSource,
                                  child: const Text('换源'),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static final _secondaryAction = TextButton.styleFrom(
    foregroundColor: Colors.white,
    backgroundColor: const Color(0x75070B12),
    minimumSize: const Size(64, 48),
    padding: const EdgeInsets.symmetric(horizontal: 14),
  );
}
