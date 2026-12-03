// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ohos_mobile_controls.dart';

typedef _Geometry = ({
  Rect pixels,
  Size viewport,
  double textScale,
  bool dark,
  bool highContrast,
  bool reduceMotion,
});
typedef _Request = ({_Geometry geometry, int selected});

/// Install in the root Scaffold's bottomNavigationBar. The ArkUI overlay owns
/// painting, touch and accessibility while active. The empty Flutter slot only
/// participates in layout, including the Scaffold's end-of-list clearance.
class OhosNativeDock extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelect;
  final VoidCallback onHomeReselect;
  final ValueChanged<int>? onLongPress;
  final bool visible;

  /// A covering route, including its reverse transition, retains the footprint.
  final bool covered;

  @visibleForTesting
  static bool? debugNativeHost;

  const OhosNativeDock({
    super.key,
    required this.selectedIndex,
    required this.onSelect,
    required this.onHomeReselect,
    this.onLongPress,
    this.visible = true,
    this.covered = false,
  });

  @override
  State<OhosNativeDock> createState() => _OhosNativeDockState();
}

class _OhosNativeDockState extends State<OhosNativeDock>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('com.pilipala.marcomovie/ohos_dock');
  static const _timeout = Duration(seconds: 2);
  static int _sequence = 0;
  static _OhosNativeDockState? _owner;

  final _anchor = GlobalKey();
  ModalRoute<dynamic>? _route;
  Future<int?>? _connecting;
  int? _session;
  int _revision = 0;
  int? _accepted;
  _Request? _sent;
  _Geometry? _failed;
  bool _missing = false;
  bool _scheduled = false;
  late bool _dark;

  // ArkTS has one numeric type; an integral result can cross the codec as a double.
  static int? _wireInt(Object? value) => value is num &&
          value.isFinite &&
          value == value.truncateToDouble() &&
          value >= 0 &&
          value <= 9007199254740991
      ? value.toInt()
      : null;

  bool get _nativeHost =>
      OhosNativeDock.debugNativeHost ??
      (!kIsWeb && Platform.operatingSystem == 'ohos');

  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  bool get _visible =>
      widget.visible &&
      !widget.covered &&
      _foreground &&
      (_route?.isCurrent ?? true) &&
      View.of(context).viewInsets.bottom == 0 &&
      MediaQuery.viewInsetsOf(context).bottom == 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _hide();
    if (mounted) setState(() {});
  }

  void _claimChannel() {
    if (_owner == this) return;
    _owner?._hide();
    _owner = this;
    _connecting = null;
    _session = null;
    _channel.setMethodCallHandler(_onNative);
  }

  bool _current(int revision) =>
      mounted && _owner == this && _revision == revision;

  Future<void> _onNative(MethodCall call) async {
    if (!mounted || _owner != this) return;
    if (call.method == 'availabilityChanged') {
      _accepted = null;
      _revision = ++_sequence;
      if (_session == null) _connecting = null;
      _sent = null;
      setState(() {
        _failed = null;
        _missing = false;
      });
      if (!_visible) _hide(force: true);
      return;
    }
    if (call.method != 'action' || _accepted == null || !_visible) return;
    final args = call.arguments;
    if (args is! Map ||
        args['session'] != _session ||
        args['revision'] != _accepted) {
      return;
    }
    final index = _wireInt(args['index']);
    if (index == null || index >= OhosMobileNavigation.destinations.length) {
      return;
    }
    if (args['kind'] == 'longPress') {
      widget.onLongPress?.call(index);
    } else if (args['kind'] == 'select') {
      if (index == 0 && widget.selectedIndex == 0) {
        widget.onHomeReselect();
      } else {
        widget.onSelect(index);
      }
    }
  }

  Future<void> _sendHide(int session, int revision) async {
    try {
      await _channel.invokeMethod<Object?>('update', {
        'session': session,
        'revision': revision,
        'visible': false,
      }).timeout(_timeout);
    } on Exception {
      // Missing or detached hosts cannot own this Dart widget's controls.
    }
  }

  void _hide({bool force = false}) {
    if ((!force && _sent == null) || _owner != this) return;
    _accepted = null;
    _sent = null;
    _revision = ++_sequence;
    final session = _session;
    if (session != null) unawaited(_sendHide(session, _revision));
  }

  Future<int?> _connect() {
    final handshake = _channel.invokeMethod<Object?>('connect').then(_wireInt);
    // Flutter host tests and other platforms have no ArkUI overlay. Keep the
    // existing Flutter controls usable even when no channel reply is delivered.
    return _nativeHost ? handshake.timeout(_timeout) : handshake;
  }

  Future<void> _show(_Request request, int revision) async {
    bool missing = false;
    try {
      final session = _session;
      if (session == null) {
        final connected = await (_connecting ??= _connect());
        if (!_current(revision)) return;
        if (connected == null || connected <= 0) throw const FormatException();
        // Complete one frame without the Flutter fallback before asking ArkUI
        // to display its own paint, gesture targets and accessibility tree.
        _sent = null;
        setState(() => _session = connected);
        return;
      }
      final g = request.geometry;
      final success = await _channel.invokeMethod<Object?>('update', {
        'session': session,
        'revision': revision,
        'visible': true,
        'selected': request.selected,
        'xPx': g.pixels.left.toInt(),
        'yPx': g.pixels.top.toInt(),
        'widthPx': g.pixels.width.toInt(),
        'heightPx': g.pixels.height.toInt(),
        'viewportWidthPx': g.viewport.width.toInt(),
        'viewportHeightPx': g.viewport.height.toInt(),
        'textScale': g.textScale,
        'dark': g.dark,
        'highContrast': g.highContrast,
        'reduceMotion': g.reduceMotion,
        'labels': [
          for (final entry in OhosMobileNavigation.destinations) entry.$3
        ],
      }).timeout(_timeout);
      if (!_current(revision)) return;
      if (success == true) {
        _accepted = revision;
        return;
      }
    } on MissingPluginException {
      missing = true;
    } on Exception {
      // Timeout and platform errors roll back through the same hide operation.
    }
    if (!_current(revision)) return;
    final rollback = _revision = ++_sequence;
    final session = _session;
    if (session != null) await _sendHide(session, rollback);
    if (!_current(rollback)) return;
    _sent = null;
    if (session == null) _connecting = null;
    setState(() {
      _failed = request.geometry;
      _missing = missing;
    });
  }

  void _sync() {
    if (!mounted || !_visible) {
      if (mounted) _hide();
      return;
    }
    final box = _anchor.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize || box.size.isEmpty) {
      _hide();
      return;
    }
    _claimChannel();
    final view = View.of(context);
    final rect = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    final dpr = view.devicePixelRatio;
    // Round the two edges independently so adjacent panes agree at fractional DPR.
    final pixels = Rect.fromLTRB(
      (rect.left * dpr).roundToDouble(),
      (rect.top * dpr).roundToDouble(),
      (rect.right * dpr).roundToDouble(),
      (rect.bottom * dpr).roundToDouble(),
    );
    if (pixels.isEmpty ||
        pixels.left < 0 ||
        pixels.top < 0 ||
        pixels.right > view.physicalSize.width ||
        pixels.bottom > view.physicalSize.height) {
      _hide();
      return;
    }
    final media = MediaQuery.of(context);
    final geometry = (
      pixels: pixels,
      viewport: view.physicalSize,
      textScale: media.textScaler.scale(12) / 12,
      dark: _dark,
      highContrast: media.highContrast,
      reduceMotion: media.disableAnimations,
    );
    if (_failed != null) {
      if (!_missing && _failed != geometry) setState(() => _failed = null);
      return;
    }
    final request = (geometry: geometry, selected: widget.selectedIndex);
    if (request == _sent) return;
    _sent = request;
    _accepted = null;
    _revision = ++_sequence;
    unawaited(_show(request, _revision));
  }

  void _syncAfterLayout() {
    if (_scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      _sync();
    });
  }

  @override
  Widget build(BuildContext context) {
    _route = ModalRoute.of(context);
    final media = MediaQuery.of(context);
    _dark = Theme.of(context).brightness == Brightness.dark;
    if (!widget.visible || media.viewInsets.bottom > 0) {
      _syncAfterLayout();
      return const SizedBox.shrink();
    }
    return LayoutBuilder(builder: (context, constraints) {
      _syncAfterLayout();
      final width =
          constraints.hasBoundedWidth ? constraints.maxWidth : media.size.width;
      final rect = OhosMobileNavigation.rectFor(media, width: width);
      if (rect.isEmpty) return const SizedBox.shrink();
      return SizedBox(
        width: width,
        height: media.size.height - rect.top,
        child: Stack(children: [
          Positioned(
              left: rect.left,
              top: 0,
              width: rect.width,
              height: rect.height,
              child: SizedBox(key: _anchor)),
          if ((_failed != null || (_session == null && !_nativeHost)) &&
              _visible)
            Positioned.fill(
                child: OhosMobileNavigation(
              selectedIndex: widget.selectedIndex,
              onSelect: widget.onSelect,
              onHomeReselect: widget.onHomeReselect,
              onLongPress: widget.onLongPress,
            )),
        ]),
      );
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_owner == this) {
      _hide();
      _owner = null;
      _channel.setMethodCallHandler(null);
    }
    super.dispose();
  }
}
