// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/gestures.dart' show DragStartBehavior;

import 'package:material_ui/material_ui.dart';

/// Keep a stable screen-space drag when a pinch starts or loses a finger.
/// The photo itself can change position and size between pointer events.
class PhotoGesture extends StatefulWidget {
  const PhotoGesture({
    super.key,
    required this.onStart,
    required this.onUpdate,
    this.onEnd,
    required this.child,
  });

  final ValueChanged<Offset> onStart;
  final void Function(Offset point, double? pinch) onUpdate;
  final VoidCallback? onEnd;
  final Widget child;

  @override
  State<PhotoGesture> createState() => _PhotoGestureState();
}

class _PhotoGestureState extends State<PhotoGesture> {
  // Each pointer keeps its own hit-test transform, which can be stale once
  // the canvas moves. Save the screen-space centroid when fingers change,
  // before the recognizer restarts on the next move.
  final _contacts = <int, Offset>{};
  Offset? _anchor;
  late Offset _translation;
  bool _pinching = false;

  void _change(PointerEvent event) {
    if (event is PointerDownEvent) {
      _contacts[event.pointer] = event.position;
      // The remaining finger must still pan the photo, even on a handle.
      _pinching = _contacts.length > 1;
    } else {
      _contacts.remove(event.pointer);
    }
    _anchor = _contacts.isEmpty
        ? null
        : _contacts.values.reduce((a, b) => a + b) /
              _contacts.length.toDouble();
  }

  void _start(ScaleStartDetails details) {
    final box = context.findRenderObject()! as RenderBox;
    final origin = _anchor ?? details.focalPoint;
    final local = box.globalToLocal(origin);
    _translation = local - origin;
    widget.onStart(local);
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: _change,
    onPointerMove: (event) => _contacts[event.pointer] = event.position,
    onPointerUp: _change,
    onPointerCancel: _change,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      dragStartBehavior: DragStartBehavior.down,
      onScaleStart: _start,
      onScaleUpdate: (d) => widget.onUpdate(
        d.focalPoint + _translation,
        _pinching || d.pointerCount > 1 ? d.scale : null,
      ),
      onScaleEnd: (_) => widget.onEnd?.call(),
      child: widget.child,
    ),
  );
}
