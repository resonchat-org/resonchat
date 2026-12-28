// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/gestures.dart';

import 'package:material_ui/material_ui.dart';

/// In GdkWindowEdge order for the undecorated Linux host.
enum WindowEdge {
  northWest(-1, -1, SystemMouseCursors.resizeUpLeftDownRight),
  north(0, -1, SystemMouseCursors.resizeUpDown),
  northEast(1, -1, SystemMouseCursors.resizeUpRightDownLeft),
  west(-1, 0, SystemMouseCursors.resizeLeftRight),
  east(1, 0, SystemMouseCursors.resizeLeftRight),
  southWest(-1, 1, SystemMouseCursors.resizeUpRightDownLeft),
  south(0, 1, SystemMouseCursors.resizeUpDown),
  southEast(1, 1, SystemMouseCursors.resizeUpLeftDownRight);

  const WindowEdge(this.x, this.y, this.cursor);
  final int x, y;
  final MouseCursor cursor;
}

/// Keep the handles outside the content scrollbar on task windows.
class WindowFrame extends StatelessWidget {
  const WindowFrame({
    super.key,
    required this.child,
    this.onStart,
    this.onResize,
  });
  final Widget child;
  final ValueChanged<WindowEdge>? onStart;
  final void Function(WindowEdge, Offset)? onResize;

  @override
  Widget build(BuildContext context) => Stack(
    fit: StackFit.expand,
    children: [
      child,
      if (onStart != null || onResize != null)
        for (final edge in WindowEdge.values) _handle(edge),
    ],
  );

  Widget _handle(WindowEdge edge) {
    const corner = 16.0;
    final thickness = onResize == null ? 5.0 : 8.0;
    final size = edge.x != 0 && edge.y != 0 ? corner : thickness;
    return Positioned(
      left: edge.x == 0
          ? corner
          : edge.x < 0
          ? 0
          : null,
      right: edge.x == 0
          ? corner
          : edge.x > 0
          ? 0
          : null,
      top: edge.y == 0
          ? corner
          : edge.y < 0
          ? 0
          : null,
      bottom: edge.y == 0
          ? corner
          : edge.y > 0
          ? 0
          : null,
      width: edge.x == 0 ? null : size,
      height: edge.y == 0 ? null : size,
      child: MouseRegion(
        cursor: edge.cursor,
        child: onStart != null
            ? Listener(
                behavior: HitTestBehavior.opaque,
                onPointerDown: (e) {
                  if (e.buttons == kPrimaryButton) onStart!(edge);
                },
              )
            : GestureDetector(
                behavior: HitTestBehavior.opaque,
                dragStartBehavior: DragStartBehavior.down,
                onPanUpdate: (event) => onResize!(edge, event.delta),
              ),
      ),
    );
  }
}

class TaskWindowFrame extends StatefulWidget {
  const TaskWindowFrame({
    super.key,
    required this.initialSize,
    required this.child,
  });
  final Size initialSize;
  final Widget child;

  @override
  State<TaskWindowFrame> createState() => _TaskWindowFrameState();
}

class _TaskWindowFrameState extends State<TaskWindowFrame> {
  Rect? _bounds;
  late Size _area;

  Rect get _current => _fit(
    _bounds ??
        Alignment.center.inscribe(
          widget.initialSize + const Offset(12, 12),
          Offset.zero & _area,
        ),
    _area,
  );

  void _move(DragUpdateDetails event) {
    setState(() => _bounds = _fit(_current.shift(event.delta), _area));
  }

  Rect _fit(Rect rect, Size area) {
    final width = math.min(rect.width, area.width);
    final height = math.min(rect.height, area.height);
    return Rect.fromLTWH(
      rect.left.clamp(0.0, area.width - width),
      rect.top.clamp(0.0, area.height - height),
      width,
      height,
    );
  }

  Rect _resize(Rect rect, Size area, WindowEdge edge, Offset delta) {
    final w = math.min(432.0, rect.width);
    final h = math.min(332.0, rect.height);
    return Rect.fromLTRB(
      edge.x < 0
          ? (rect.left + delta.dx).clamp(0.0, rect.right - w)
          : rect.left,
      edge.y < 0 ? (rect.top + delta.dy).clamp(0.0, rect.bottom - h) : rect.top,
      edge.x > 0
          ? (rect.right + delta.dx).clamp(rect.left + w, area.width)
          : rect.right,
      edge.y > 0
          ? (rect.bottom + delta.dy).clamp(rect.top + h, area.height)
          : rect.bottom,
    );
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(10),
    child: LayoutBuilder(
      builder: (context, constraints) {
        _area = constraints.biggest;
        return Stack(
          children: [
            Positioned.fromRect(
              rect: _current,
              child: WindowFrame(
                onResize: (edge, delta) => setState(
                  () => _bounds = _resize(_current, _area, edge, delta),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: widget.child,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class TaskWindowDragArea extends StatelessWidget {
  const TaskWindowDragArea({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => MouseRegion(
    cursor: SystemMouseCursors.move,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onPanUpdate: context
          .findAncestorStateOfType<_TaskWindowFrameState>()!
          ._move,
      child: child,
    ),
  );
}
