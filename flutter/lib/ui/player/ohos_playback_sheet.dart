// Copyright (C) 2026 Pilipala. SPDX-License-Identifier: GPL-3.0-only
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

class OhosPlaybackChoice {
  final String label;
  final String? detail;
  final bool enabled;

  const OhosPlaybackChoice(this.label, {this.detail, this.enabled = true});
}

/// A track operation stays in the sheet. A navigation choice returns its index
/// after the sheet closes, so choosing a line can safely open an episode picker.
Future<int?> showOhosPlaybackSheet(
  BuildContext context, {
  required String title,
  required List<OhosPlaybackChoice> choices,
  required int Function() selectedIndex,
  Future<void> Function(int)? applyTrack,
  Stream<dynamic>? trackChanges,
  Listenable? dismissOn,
  ValueChanged<double>? onHeight,
  String? notice,
  Widget? footer,
}) async {
  ModalRoute<dynamic>? sheetRoute;
  try {
    final result = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      barrierColor: const Color(0x4D000000),
      builder: (sheetContext) {
        sheetRoute = ModalRoute.of(sheetContext);
        return _PlaybackSheet(
          title: title,
          choices: choices,
          selectedIndex: selectedIndex,
          applyTrack: applyTrack,
          trackChanges: trackChanges,
          dismissOn: dismissOn,
          onHeight: onHeight,
          notice: notice,
          footer: footer,
        );
      },
    );
    await sheetRoute?.completed;
    return result;
  } finally {
    onHeight?.call(0);
  }
}

class _PlaybackSheet extends StatefulWidget {
  final String title;
  final List<OhosPlaybackChoice> choices;
  final int Function() selectedIndex;
  final Future<void> Function(int)? applyTrack;
  final Stream<dynamic>? trackChanges;
  final Listenable? dismissOn;
  final ValueChanged<double>? onHeight;
  final String? notice;
  final Widget? footer;

  const _PlaybackSheet({
    required this.title,
    required this.choices,
    required this.selectedIndex,
    this.applyTrack,
    this.trackChanges,
    this.dismissOn,
    this.onHeight,
    this.notice,
    this.footer,
  });

  @override
  State<_PlaybackSheet> createState() => _PlaybackSheetState();
}

class _PlaybackSheetState extends State<_PlaybackSheet> {
  final _drag = DraggableScrollableController();
  StreamSubscription<dynamic>? _trackSubscription;
  int? _pending;
  int? _failed;
  bool _aligned = false;
  double _height = -1;

  @override
  void initState() {
    super.initState();
    widget.dismissOn?.addListener(_dismiss);
    _trackSubscription = widget.trackChanges?.listen((_) {
      if (mounted) setState(() {});
    });
  }

  void _dismiss() {
    if (mounted && ModalRoute.of(context)?.isCurrent == true) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    widget.dismissOn?.removeListener(_dismiss);
    _trackSubscription?.cancel();
    _drag.dispose();
    super.dispose();
  }

  Future<void> _activate(int index) async {
    if (_pending != null || !widget.choices[index].enabled) return;
    final apply = widget.applyTrack;
    if (apply == null) {
      Navigator.of(context).pop(index);
      return;
    }
    if (index == widget.selectedIndex()) return;
    setState(() {
      _pending = index;
      _failed = null;
    });
    try {
      await apply(index);
      if (mounted) setState(() => _pending = null);
    } catch (_) {
      if (mounted) {
        setState(() {
          _pending = null;
          _failed = index;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final choiceHeight =
        math.max(62.0, MediaQuery.textScalerOf(context).scale(22) + 38);
    return LayoutBuilder(builder: (context, available) {
      final maximum = available.maxHeight < 400 ? .94 : .86;
      final requiredHeight = 68 +
          choiceHeight +
          MediaQuery.paddingOf(context).bottom +
          (widget.footer == null ? 0 : 48) +
          (widget.notice == null ? 0 : 40);
      final minimum =
          (requiredHeight / available.maxHeight).clamp(.32, maximum).toDouble();
      final initial = math.max(.45, minimum);
      return DraggableScrollableSheet(
        key: const Key('ohos-player-sheet'),
        controller: _drag,
        initialChildSize: initial,
        minChildSize: minimum,
        maxChildSize: maximum,
        expand: false,
        builder: (context, scroll) => LayoutBuilder(builder: (context, box) {
          if (_height != box.maxHeight) {
            _height = box.maxHeight;
            final measured = _height;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && measured == _height) {
                widget.onHeight?.call(measured);
              }
            });
          }
          final selected = widget.selectedIndex();
          if (!_aligned && selected >= 0) {
            _aligned = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !scroll.hasClients) return;
              final p = scroll.position;
              final offset = selected * choiceHeight -
                  (p.viewportDimension - choiceHeight) / 2;
              scroll.jumpTo(offset.clamp(0, p.maxScrollExtent).toDouble());
            });
          }
          final expanded =
              box.maxHeight >= available.maxHeight * (initial + maximum) / 2;
          final canExpand = maximum - initial > .02 &&
              widget.choices.length * choiceHeight + 96 >
                  available.maxHeight * initial;
          return Material(
            key: const Key('ohos-player-sheet-body'),
            color: const Color(0xFF20252E),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: SafeArea(
              top: false,
              child: Column(children: [
                const SizedBox(height: 8),
                Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white38,
                      borderRadius: BorderRadius.circular(2),
                    )),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    Expanded(
                        child: Text(widget.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w700))),
                    if (canExpand)
                      TextButton(
                        onPressed: () {
                          if (!_drag.isAttached) return;
                          final extent = expanded ? initial : maximum;
                          if (MediaQuery.disableAnimationsOf(context)) {
                            _drag.jumpTo(extent);
                          } else {
                            unawaited(_drag.animateTo(extent,
                                duration: const Duration(milliseconds: 170),
                                curve: Curves.easeOut));
                          }
                        },
                        child: Text(expanded ? '收起' : '展开',
                            style: const TextStyle(color: Colors.white)),
                      ),
                    IconButton(
                        tooltip: '关闭',
                        color: Colors.white,
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.of(context).pop()),
                  ]),
                ),
                if (widget.notice != null)
                  Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      child: Text(widget.notice!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Color(0xFFCCD4DD)))),
                if (widget.choices.isEmpty && widget.notice == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('当前没有可选项目',
                        style: TextStyle(color: Colors.white70)),
                  ),
                Expanded(
                    child: ListView.builder(
                  controller: scroll,
                  padding: EdgeInsets.zero,
                  itemCount: widget.choices.length,
                  itemExtent: choiceHeight,
                  itemBuilder: (context, i) {
                    final option = widget.choices[i];
                    final pending = _pending == i;
                    final failed = _failed == i;
                    final status = pending
                        ? '正在切换…'
                        : failed
                            ? '切换失败'
                            : option.detail;
                    final color =
                        option.enabled ? Colors.white : Colors.white54;
                    return ListTile(
                      key: ValueKey('ohos-choice-$i'),
                      selected: selected == i,
                      selectedTileColor: const Color(0xFF303D4B),
                      title: Text(option.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: color)),
                      subtitle: status == null
                          ? null
                          : Text(status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(color: Color(0xFFCAD5E0))),
                      trailing: failed
                          ? TextButton(
                              onPressed: () => _activate(i),
                              child: const Text('重试',
                                  style: TextStyle(color: Colors.white)))
                          : selected == i
                              ? const Icon(Icons.check,
                                  color: Color(0xFF94D8FF))
                              : null,
                      onTap: option.enabled && _pending == null
                          ? () => _activate(i)
                          : null,
                    );
                  },
                )),
                if (widget.footer != null) widget.footer!,
              ]),
            ),
          );
        }),
      );
    });
  }
}
