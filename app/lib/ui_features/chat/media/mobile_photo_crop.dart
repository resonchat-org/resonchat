// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/image.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_features/chat/media/crop_rotation_wheel.dart';
import 'package:resonchat/ui_features/chat/media/crop_selection.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';

typedef PhotoCropResult = ({Rect crop, PhotoTransform transform});

class MobilePhotoCrop extends StatefulWidget {
  const MobilePhotoCrop({
    super.key,
    required this.image,
    required this.initial,
  });
  final DisplayImage image;
  final PhotoCropResult initial;

  @override
  State<MobilePhotoCrop> createState() => _MobilePhotoCropState();
}

class _MobilePhotoCropState extends State<MobilePhotoCrop>
    with SingleTickerProviderStateMixin {
  late Rect _crop = widget.initial.crop;
  late PhotoTransform _transform = widget.initial.transform;

  late Rect _window = _crop;
  bool _rotating = false;
  bool _locked = false;
  late final _recenter = AnimationController(vsync: this, value: 1);
  late Rect _released;
  Rect? _dragCanvas;

  @override
  void dispose() {
    _recenter.dispose();
    super.dispose();
  }

  void _reset() => setState(() {
    _recenter.value = 1;
    _window = _crop = CropSelection.full;
    _transform = const PhotoTransform();
    _locked = false;
  });

  void _mirror() => setState(() {
    _recenter.value = 1;
    _transform = _transform.flip();
    _window = _crop = Rect.fromLTRB(
      1 - _crop.right,
      _crop.top,
      1 - _crop.left,
      _crop.bottom,
    );
  });

  void _rotate() => setState(() {
    _recenter.value = 1;
    _transform = _transform.rotateLeft();
    _window = _crop = Rect.fromLTRB(
      _crop.top,
      1 - _crop.right,
      _crop.bottom,
      1 - _crop.left,
    );
  });

  Future<void> _aspectRatio() async {
    final size = widget.image.sourceSize;
    if (size == null) return;
    final l = context.l10n;
    final original = _transform.oriented(size).aspectRatio;
    final wide = original * _crop.width > _crop.height;
    final ratio = await showAdaptiveForm<double>(
      context: context,
      builder: (ctx) {
        Widget choice(String label, double value) => ListTile(
          title: Text(label),
          onTap: () => Navigator.pop(ctx, value),
        );
        return AdaptiveDialog(
          title: Text(l.photoAspectRatio),
          padding: EdgeInsets.zero,
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              choice(l.photoFreeform, 0),
              choice(l.photoOriginal, original),
              choice('1:1', 1),
              for (final (w, h) in const [
                (3, 2),
                (5, 3),
                (4, 3),
                (5, 4),
                (7, 5),
                (16, 9),
              ])
                if (wide) choice('$w:$h', w / h) else choice('$h:$w', h / w),
            ],
          ),
        );
      },
    );
    if (!mounted || ratio == null) return;
    setState(() {
      _locked = ratio > 0;
      if (!_locked) return;
      _recenter.value = 1;
      final bounds = applyBoxFit(
        BoxFit.cover,
        Size(original, 1),
        Size(ratio, 1),
      ).source;
      final w = (bounds.width / original).clamp(0.0, 1.0);
      final h = bounds.height.clamp(0.0, 1.0);
      _window = _crop = Rect.fromLTWH(
        (_crop.center.dx - w / 2).clamp(0.0, 1 - w),
        (_crop.center.dy - h / 2).clamp(0.0, 1 - h),
        w,
        h,
      );
    });
  }

  // Interpolate a single screen rect. Deriving both the photo and the frame
  // from it keeps the same source pixels under the handles throughout.
  Rect _canvasBounds(Size available, Size oriented) {
    if (_dragCanvas != null) return _dragCanvas!;
    // Reserve space *inside* the interactive canvas for the first outward
    // drag. The outer edge is for continued expansion, not the resting fit.
    final margin = math.min(32.0, available.shortestSide * .1);
    final resting = (Offset.zero & available).deflate(margin);
    final base = applyBoxFit(
      BoxFit.contain,
      oriented,
      resting.size,
    ).destination;
    final selection = Size(
      base.width * _window.width,
      base.height * _window.height,
    );
    final zoom = math.min(
      8.0,
      math.min(
        resting.width / selection.width,
        resting.height / selection.height,
      ),
    );
    var frame = Alignment.center.inscribe(selection * zoom, resting);
    if (!_recenter.isCompleted) {
      final progress = motionCurve(
        context,
        kMotionBaseCurve,
      ).transform(_recenter.value);
      frame = Rect.lerp(_released, frame, progress)!;
    }
    return _place(_window, frame);
  }

  Rect _place(Rect selection, Rect frame) {
    final width = frame.width / selection.width;
    final height = frame.height / selection.height;
    return Rect.fromLTWH(
      frame.left - selection.left * width,
      frame.top - selection.top * height,
      width,
      height,
    );
  }

  Rect _frame(Rect canvas) => Rect.fromLTWH(
    canvas.left + _crop.left * canvas.width,
    canvas.top + _crop.top * canvas.height,
    _crop.width * canvas.width,
    _crop.height * canvas.height,
  );

  void _resize(Rect rect, Size available, Size oriented) => setState(() {
    final canvas = _canvasBounds(available, oriented);
    _crop = rect;
    final frame = _frame(canvas);
    // Zoom out only as far as needed to keep the handles on screen. Keep
    // this scale on the way back in, until the user releases the handle.
    final size = applyBoxFit(
      BoxFit.scaleDown,
      frame.size,
      available,
    ).destination;
    final left = (frame.center.dx - size.width / 2).clamp(
      0.0,
      math.max<double>(0, available.width - size.width),
    );
    final top = (frame.center.dy - size.height / 2).clamp(
      0.0,
      math.max<double>(0, available.height - size.height),
    );
    _dragCanvas = _place(_crop, Offset(left, top) & size);
  });

  void _finishDrag(Size source) {
    final canvas = _dragCanvas;
    if (canvas == null) {
      if (!_recenter.isCompleted && !_recenter.isAnimating) _recenter.forward();
      return;
    }
    _released = _frame(canvas);
    _dragCanvas = null;
    setState(() {
      _window = _crop = _transform.projection(source, _window).select(_crop);
    });
    final duration = motionDuration(context, kMotionBase);
    if (duration == Duration.zero) {
      _recenter.value = 1;
    } else {
      _recenter.duration = duration;
      _recenter.forward(from: 0);
    }
  }

  Widget _canvas(Widget image, Size source) {
    final oriented = _transform.oriented(source);
    return LayoutBuilder(
      builder: (_, constraints) {
        final available = constraints.biggest;
        return AnimatedBuilder(
          animation: _recenter,
          child: _transform.apply(image, source, _window, frame: _crop),
          builder: (_, child) {
            final canvas = _canvasBounds(available, oriented);
            return Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fromRect(
                  rect: canvas,
                  child: Listener(
                    onPointerDown: (_) => _recenter.stop(),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        child!,
                        CropSelection(
                          viewport: (Offset.zero & available).shift(
                            -canvas.topLeft,
                          ),
                          selection: _crop,
                          onReframe: (start, rect) => setState(() {
                            _window = _crop = _transform
                                .projection(source, start)
                                .select(rect);
                          }),
                          rotating: _rotating,
                          lockAspect: _locked,
                          onChanged: (rect) =>
                              _resize(rect, available, oriented),
                          onEnd: () => _finishDrag(source),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _wheel(Color ink, Color accent) {
    final l = context.l10n;
    return SizedBox(
      width: 400,
      height: 64,
      child: Row(
        children: [
          SizedBox(
            width: 70,
            height: 64,
            child: Semantics(
              onLongPressHint: l.photoAspectRatio,
              child: IconButton(
                tooltip: l.photoMirror,
                color: _transform.mirrored || _locked ? accent : ink,
                icon: Icon(_locked ? Icons.aspect_ratio : Icons.flip),
                onPressed: _mirror,
                onLongPress: _aspectRatio,
              ),
            ),
          ),
          Expanded(
            child: CropRotationWheel(
              angle: _transform.angle,
              ink: ink,
              accent: accent,
              onChanged: (angle) =>
                  setState(() => _transform = _transform.straighten(angle)),
              onDragging: (active) => setState(() => _rotating = active),
            ),
          ),
          SizedBox(
            width: 70,
            height: 64,
            child: IconButton(
              tooltip: l.photoRotate,
              color: _transform.turns == 0 ? ink : accent,
              icon: const Icon(Icons.rotate_left),
              onPressed: _rotate,
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final ink = dark ? scheme.onSurface : scheme.surface;
    final accent = dark ? scheme.primary : scheme.inversePrimary;
    return Scaffold(
      backgroundColor: scheme.scrim,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Center(
                  child: Image(
                    image: widget.image,
                    fit: BoxFit.cover,
                    excludeFromSemantics: true,
                    errorBuilder: (_, _, _) =>
                        Icon(Icons.broken_image, color: ink),
                    frameBuilder: (_, child, frame, _) {
                      final source = widget.image.sourceSize;
                      if (source == null || frame == null) {
                        return const CircularProgressIndicator();
                      }
                      return _canvas(child, source);
                    },
                  ),
                ),
              ),
            ),
            _wheel(ink, accent),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: TextButton(
                        style: TextButton.styleFrom(foregroundColor: ink),
                        onPressed: () => Navigator.pop(context),
                        child: Text(l.cancel),
                      ),
                    ),
                  ),
                  if (_locked ||
                      _crop != CropSelection.full ||
                      !_transform.isIdentity)
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: ink),
                      onPressed: _reset,
                      child: Text(l.reset),
                    ),
                  Expanded(
                    child: Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        style: TextButton.styleFrom(foregroundColor: accent),
                        onPressed: () => Navigator.pop(context, (
                          crop: _crop,
                          transform: _transform,
                        )),
                        child: Text(l.photoCrop),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
