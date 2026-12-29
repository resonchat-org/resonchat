// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Launch disguise: looks like 2048 (gabrielecirulli/2048).
// Tapping a cell appends a PIN digit (0–9A–F). Score submits and best clears.

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_features/disguise/game_2048.dart';

/// App-wide best score for the disguise board ([PrefsDatabase]).
const prefDisguise2048BestKey = 'pref_disguise_2048_best';

/// Shared width so SCORE / BEST boxes stay aligned across locales.
const _scoreBoxWidth = 96.0;

class Disguise2048Page extends StatefulWidget {
  const Disguise2048Page({super.key, required this.onUnlocked});

  final VoidCallback onUnlocked;

  @override
  State<Disguise2048Page> createState() => _Disguise2048PageState();
}

class _Disguise2048PageState extends State<Disguise2048Page> {
  final _game = Game2048();
  final _pin = StringBuffer();
  PointerDownEvent? _pointerDown;
  var _moveAnimating = false;
  Timer? _moveAnimTimer;

  static const _moveDuration = kMotionFast;

  @override
  void initState() {
    super.initState();
    unawaited(_loadBest());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final t in _game.tiles) {
        t.isNew = false;
      }
    });
  }

  Future<void> _loadBest() async {
    if (AppLock.instance.locked) return;
    try {
      final raw = await appPrefs.getString(prefDisguise2048BestKey);
      final best = int.tryParse(raw ?? '') ?? 0;
      if (!mounted || best <= 0) return;
      setState(() => _game.best = best);
    } catch (_) {
      // Prefs not open yet (cold-start disguise host) — play without a best.
    }
  }

  Future<void> _persistBest() async {
    if (AppLock.instance.locked) return;
    try {
      await appPrefs.setString(prefDisguise2048BestKey, '${_game.best}');
    } catch (_) {}
  }

  @override
  void dispose() {
    _moveAnimTimer?.cancel();
    super.dispose();
  }

  void _beginMoveAnimation() {
    _moveAnimating = true;
    _moveAnimTimer?.cancel();
    _moveAnimTimer = Timer(_moveDuration, () {
      if (!mounted) return;
      setState(() {
        _game.clearGhosts();
        _moveAnimating = false;
        for (final t in _game.tiles) {
          t.isNew = false;
        }
      });
    });
  }

  static const _tileColors = <int, Color>{
    2: Color(0xFFEEE4DA),
    4: Color(0xFFEDE0C8),
    8: Color(0xFFF2B179),
    16: Color(0xFFF59563),
    32: Color(0xFFF67C5F),
    64: Color(0xFFF65E3B),
    128: Color(0xFFEDCF72),
    256: Color(0xFFEDCC61),
    512: Color(0xFFEDC850),
    1024: Color(0xFFEDC53F),
    2048: Color(0xFFEDC22E),
  };

  bool _submitting = false;
  Future<void> _submitPin() async {
    if (_pin.isEmpty || _submitting) return;
    final pin = _pin.toString();
    _clearPin();
    _submitting = true;
    try {
      final ok = await AppLock.instance.tryUnlock(pin);
      if (ok && mounted) widget.onUnlocked();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(context.l10n.operationFailed)));
      }
    } finally {
      _submitting = false;
    }
  }

  void _clearPin() {
    _pin.clear();
  }

  void _appendCell(int row, int col) {
    if (_submitting || _pin.length >= 16) return;
    _pin.write(pinSymbolAt(row, col));
  }

  void _onPointerUp(PointerUpEvent e, _BoardLayout board, bool desktop) {
    final start = _pointerDown;
    if (start == null || start.pointer != e.pointer) return;
    _pointerDown = null;
    final delta = e.localPosition - start.localPosition;
    if (delta.distance < 24) {
      // PIN taps still work during move animation.
      final row = board.indexAt(start.localPosition.dy);
      final col = board.indexAt(start.localPosition.dx);
      if (row != null && col != null) _appendCell(row, col);
      return;
    }
    if (desktop) return;
    final dir = delta.dx.abs() > delta.dy.abs()
        ? (delta.dx > 0 ? Move2048.right : Move2048.left)
        : (delta.dy > 0 ? Move2048.down : Move2048.up);
    _move(dir);
  }

  void _move(Move2048 dir) {
    if (_moveAnimating) return;
    final prevBest = _game.best;
    if (!_game.move(dir)) return;
    if (_game.best > prevBest) {
      unawaited(_persistBest());
    }
    setState(_beginMoveAnimation);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final desktop = AppLayout.isDesktop;
    final page = PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          SystemNavigator.pop();
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFFFAF8EF),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const Expanded(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: AlignmentDirectional.centerStart,
                            child: Text(
                              '2048',
                              style: TextStyle(
                                fontSize: 48,
                                fontWeight: FontWeight.w800,
                                color: Color(0xFF776E65),
                                height: 1,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(
                          width: _scoreBoxWidth,
                          child: _ScoreBox(
                            label: l10n.game2048Score,
                            value: _game.score,
                            onTap: () => unawaited(_submitPin()),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SizedBox(
                          width: _scoreBoxWidth,
                          child: _ScoreBox(
                            label: l10n.game2048Best,
                            value: _game.best,
                            onTap: _clearPin,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        desktop ? l10n.game2048KeyboardHint : l10n.game2048Hint,
                        style: const TextStyle(
                          color: Color(0xFF776E65),
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    AspectRatio(
                      aspectRatio: 1,
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final board = _BoardLayout(
                            constraints.maxWidth,
                            _game.size,
                          );
                          return Listener(
                            behavior: HitTestBehavior.opaque,
                            onPointerDown: (e) => _pointerDown ??= e,
                            onPointerUp: (e) => _onPointerUp(e, board, desktop),
                            onPointerCancel: (e) {
                              if (_pointerDown?.pointer == e.pointer) {
                                _pointerDown = null;
                              }
                            },
                            child: _AnimatedBoard(
                              board: board,
                              game: _game,
                              colors: _tileColors,
                              moveDuration: _moveDuration,
                            ),
                          );
                        },
                      ),
                    ),
                    if (_game.over) ...[
                      const SizedBox(height: 12),
                      TextButton(
                        onPressed: () => setState(_game.reset),
                        child: Text(l10n.retry),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!desktop) return page;
    return CallbackShortcuts(
      bindings: {
        for (final entry in _moves.entries)
          SingleActivator(entry.key): () => _move(entry.value),
      },
      child: Focus(autofocus: true, skipTraversal: true, child: page),
    );
  }

  static final _moves = {
    LogicalKeyboardKey.arrowUp: Move2048.up,
    LogicalKeyboardKey.keyW: Move2048.up,
    LogicalKeyboardKey.arrowLeft: Move2048.left,
    LogicalKeyboardKey.keyA: Move2048.left,
    LogicalKeyboardKey.arrowDown: Move2048.down,
    LogicalKeyboardKey.keyS: Move2048.down,
    LogicalKeyboardKey.arrowRight: Move2048.right,
    LogicalKeyboardKey.keyD: Move2048.right,
  };
}

/// Use the same spacing for drawing tiles and locating PIN taps.
class _BoardLayout {
  const _BoardLayout(this.side, this.count);

  final double side;
  final int count;
  static const gap = 8.0;

  double get _stride => (side - gap) / count;
  double get cell => _stride - gap;
  double offset(int index) => gap + index * _stride;

  int? indexAt(double position) {
    if (position < gap || position > side - gap) return null;
    return ((position - gap) / _stride).floor();
  }
}

class _AnimatedBoard extends StatelessWidget {
  const _AnimatedBoard({
    required this.board,
    required this.game,
    required this.colors,
    required this.moveDuration,
  });

  final _BoardLayout board;
  final Game2048 game;
  final Map<int, Color> colors;
  final Duration moveDuration;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFBBADA0),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Stack(
        children: [
          for (var y = 0; y < board.count; y++)
            for (var x = 0; x < board.count; x++)
              Positioned(
                left: board.offset(x),
                top: board.offset(y),
                width: board.cell,
                height: board.cell,
                child: const DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFFCDC1B4),
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                  ),
                ),
              ),
          for (final tile in game.tiles)
            AnimatedPositioned(
              key: ValueKey(tile.id),
              duration: moveDuration,
              curve: kMotionFastCurve,
              left: board.offset(tile.x),
              top: board.offset(tile.y),
              width: board.cell,
              height: board.cell,
              child: IgnorePointer(
                child: _TileFace(
                  value: tile.value,
                  colors: colors,
                  popIn: tile.isNew,
                  ghost: tile.ghost,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ScoreBox extends StatelessWidget {
  const _ScoreBox({
    required this.label,
    required this.value,
    required this.onTap,
  });

  final String label;
  final int value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: const Color(0xFFBBADA0),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Column(
          children: [
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Color(0xFFEEE4DA),
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              '$value',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TileFace extends StatelessWidget {
  const _TileFace({
    required this.value,
    required this.colors,
    this.popIn = false,
    this.ghost = false,
  });

  final int value;
  final Map<int, Color> colors;
  final bool popIn;
  final bool ghost;

  @override
  Widget build(BuildContext context) {
    final bg = colors[value] ?? const Color(0xFF3C3A32);
    final fg = value <= 4 ? const Color(0xFF776E65) : Colors.white;
    final face = Opacity(
      opacity: ghost ? 0.85 : 1,
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(4),
        ),
        alignment: Alignment.center,
        child: Text(
          '$value',
          style: TextStyle(
            color: fg,
            fontSize: value < 100
                ? 28
                : value < 1000
                ? 22
                : 18,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
    if (!popIn) return face;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.0, end: 1.0),
      duration: kMotionFast,
      curve: kMotionFastCurve,
      builder: (context, t, child) => Transform.scale(scale: t, child: child),
      child: face,
    );
  }
}
