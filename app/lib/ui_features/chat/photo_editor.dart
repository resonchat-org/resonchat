// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart'
    show kStickerSendMaxBytes;
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/adaptive_picker.dart';

enum PhotoQuality { original, high, small }

enum PhotoTool { crop, draw, cover, rotate }

typedef PreparedPhoto = ({Uint8List bytes, String name});
typedef PhotoEdit = ({PhotoTool tool, List<Offset> points});

/// Always render from the source. Flatten edits onto a fresh pixel buffer so
/// embedded previews cannot expose covered or cropped pixels.
PreparedPhoto renderPhoto((PreparedPhoto, List<PhotoEdit>, PhotoQuality) job) {
  final (source, edits, quality) = job;
  return _render(source, edits, quality);
}

PreparedPhoto _render(
  PreparedPhoto source,
  List<PhotoEdit> edits,
  PhotoQuality quality, {
  bool sticker = false,
}) {
  if (edits.isEmpty && quality == PhotoQuality.original) return source;
  final decoder = img.findDecoderForData(source.bytes);
  final info = decoder?.startDecode(source.bytes);
  if (info == null ||
      info.width * info.height > 40000000 ||
      info.numFrames != 1) {
    throw const FormatException();
  }
  var image = img.bakeOrientation(decoder!.decodeFrame(0)!);
  if (image.hasPalette) image = image.convert(numChannels: 4);
  for (final edit in edits) {
    final w = image.width, h = image.height;
    int x(Offset p) => (p.dx * (w - 1)).round().clamp(0, w - 1);
    int y(Offset p) => (p.dy * (h - 1)).round().clamp(0, h - 1);
    final points = edit.points;
    switch (edit.tool) {
      case PhotoTool.rotate:
        image = img.copyRotate(image, angle: 90);
      case PhotoTool.crop:
      case PhotoTool.cover:
        final rect = Rect.fromPoints(points.first, points.last);
        final left = x(rect.topLeft),
            top = y(rect.topLeft),
            right = x(rect.bottomRight),
            bottom = y(rect.bottomRight);
        if (edit.tool == PhotoTool.crop) {
          image = img.copyCrop(
            image,
            x: left,
            y: top,
            width:
                (sticker
                    ? math.min(right - left, bottom - top)
                    : right - left) +
                1,
            height:
                (sticker
                    ? math.min(right - left, bottom - top)
                    : bottom - top) +
                1,
          );
        } else {
          img.fillRect(
            image,
            x1: left,
            y1: top,
            x2: right,
            y2: bottom,
            color: img.ColorRgba8(0, 0, 0, 255),
          );
        }
      case PhotoTool.draw:
        for (var i = 1; i < points.length; i++) {
          img.drawLine(
            image,
            x1: x(points[i - 1]),
            y1: y(points[i - 1]),
            x2: x(points[i]),
            y2: y(points[i]),
            color: img.ColorRgb8(255, 32, 32),
            thickness: math.max(1, w ~/ 120),
          );
        }
    }
  }
  final limit = sticker
      ? 512
      : quality == PhotoQuality.high
      ? 2048
      : 1280;
  if (quality != PhotoQuality.original &&
      math.max(image.width, image.height) > limit) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? limit : null,
      height: image.height > image.width ? limit : null,
      interpolation: img.Interpolation.average,
    );
  }
  final clean = img.Image(
    width: image.width,
    height: image.height,
    numChannels: image.hasAlpha ? 4 : 3,
  );
  img.compositeImage(clean, image, blend: img.BlendMode.direct);
  if (sticker) {
    var square = clean;
    while (true) {
      final bytes = img.encodePng(square);
      if (bytes.length <= kStickerSendMaxBytes) {
        return (bytes: bytes, name: 'sticker.png');
      }
      square = img.copyResize(
        square,
        width: square.width * 3 ~/ 4,
        interpolation: img.Interpolation.average,
      );
    }
  }
  final png = image.hasAlpha || quality == PhotoQuality.original;
  final base = source.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
  return (
    bytes: png
        ? img.encodePng(clean)
        : img.encodeJpg(clean, quality: quality == PhotoQuality.high ? 88 : 70),
    name: '$base.${png ? 'png' : 'jpg'}',
  );
}

class PhotoEditor extends StatefulWidget {
  const PhotoEditor(this.source, {super.key});
  final PreparedPhoto source;
  @override
  State<PhotoEditor> createState() => _PhotoEditorState();
}

class _PhotoEditorState extends State<PhotoEditor> {
  final edits = <PhotoEdit>[];
  late PreparedPhoto preview = widget.source;
  PhotoQuality quality = PhotoQuality.original;
  PhotoTool tool = PhotoTool.cover;
  List<Offset> points = [];
  bool busy = false, failed = false;
  static const keyName = 'photo_quality';
  @override
  void initState() {
    super.initState();
    appPrefs.getString(keyName).then((s) {
      if (mounted && s != null && !busy) {
        setState(
          () => quality =
              PhotoQuality.values.where((v) => v.name == s).firstOrNull ??
              quality,
        );
      }
    });
  }

  Future<void> apply({PhotoEdit? edit, bool send = false}) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
      points = [];
    });
    try {
      final result = await compute(renderPhoto, (
        widget.source,
        [...edits, ?edit],
        send ? quality : PhotoQuality.original,
      ));
      if (!mounted) return;
      if (send) {
        await appPrefs.setString(keyName, quality.name);
        if (mounted) Navigator.pop(context, result);
      } else {
        setState(() {
          edits.add(edit!);
          preview = result;
          busy = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AdaptiveDialog(
      title: Text(
        widget.source.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      scrollable: true,
      content: SizedBox(
        width: 500,
        child: AbsorbPointer(
          absorbing: busy,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .42,
                ),
                child: GestureDetector(
                  onPanStart: (d) => setState(() => points = [d.localPosition]),
                  onPanUpdate: (d) =>
                      setState(() => points = [...points, d.localPosition]),
                  onPanEnd: (_) {
                    if (points.length < 2) return;
                    final size = canvas.currentContext!.size!;
                    final normalized = points
                        .map(
                          (p) => Offset(
                            (p.dx / size.width).clamp(0, 1),
                            (p.dy / size.height).clamp(0, 1),
                          ),
                        )
                        .toList();
                    apply(edit: (tool: tool, points: normalized));
                  },
                  onPanCancel: () => setState(() => points = []),
                  child: CustomPaint(
                    key: canvas,
                    foregroundPainter: _Stroke(tool, points),
                    child: Image.memory(
                      preview.bytes,
                      cacheWidth: 1000,
                      errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
                    ),
                  ),
                ),
              ),
              if (busy) const LinearProgressIndicator(),
              if (failed) Text(l.photoError),
              Wrap(
                children: [
                  for (final item in [
                    (PhotoTool.crop, l.photoCrop, Icons.crop),
                    (PhotoTool.draw, l.photoDraw, Icons.draw),
                    (PhotoTool.cover, l.photoCover, Icons.rectangle),
                  ])
                    IconButton(
                      isSelected: tool == item.$1,
                      tooltip: item.$2,
                      onPressed: () => setState(() => tool = item.$1),
                      icon: Icon(item.$3),
                    ),
                  IconButton(
                    tooltip: l.photoRotate,
                    onPressed: () =>
                        apply(edit: (tool: PhotoTool.rotate, points: const [])),
                    icon: const Icon(Icons.rotate_right),
                  ),
                  IconButton(
                    tooltip: l.photoReset,
                    onPressed: () => setState(() {
                      edits.clear();
                      preview = widget.source;
                      failed = false;
                    }),
                    icon: const Icon(Icons.restore),
                  ),
                ],
              ),
              OptionField<PhotoQuality>(
                title: l.photoQuality,
                value: quality,
                options: PhotoQuality.values,
                label: (q) =>
                    [l.photoOriginal, l.photoHigh, l.photoSmall][q.index],
                onChanged: (q) => setState(() => quality = q),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: busy ? null : () => apply(send: true),
          child: Text(l.sendAction),
        ),
      ],
    );
  }

  final canvas = GlobalKey();
}

class _Stroke extends CustomPainter {
  _Stroke(this.tool, this.points);
  final PhotoTool tool;
  final List<Offset> points;
  @override
  bool shouldRepaint(_Stroke old) => old.points != points || tool != old.tool;
  @override
  void paint(Canvas canvas, Size size) {
    if (points.length < 2) return;
    canvas.clipRect(Offset.zero & size);
    final paint = Paint()
      ..color = Colors.red
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke;
    if (tool == PhotoTool.draw) {
      canvas.drawPath(Path()..addPolygon(points, false), paint);
    } else {
      if (tool == PhotoTool.cover) {
        paint
          ..style = PaintingStyle.fill
          ..color = Colors.black;
      }
      canvas.drawRect(Rect.fromPoints(points.first, points.last), paint);
    }
  }
}

PreparedPhoto renderStickerCrop((Uint8List, Rect) job) => _render(
  (bytes: job.$1, name: 'sticker.png'),
  [
    (tool: PhotoTool.crop, points: [job.$2.topLeft, job.$2.bottomRight]),
  ],
  PhotoQuality.high,
  sticker: true,
);

/// A square viewport over the original. Only Save renders the selected area.
class StickerCropEditor extends StatefulWidget {
  const StickerCropEditor(this.bytes, {super.key});
  final Uint8List bytes;
  @override
  State<StickerCropEditor> createState() => _StickerCropEditorState();
}

class _StickerCropEditorState extends State<StickerCropEditor> {
  final transform = TransformationController();
  Size? source;
  bool busy = false, failed = false;
  double? lastSide;

  @override
  void initState() {
    super.initState();
    _readSize();
  }

  Future<void> _readSize() async {
    try {
      final image = await decodeImageFromList(widget.bytes);
      final size = Size(image.width.toDouble(), image.height.toDouble());
      image.dispose();
      if (mounted) setState(() => source = size);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final size = source!;
    final side = lastSide!;
    final scale = side / size.shortestSide;
    Offset sample(Offset point) {
      final p = transform.toScene(point);
      return Offset(p.dx / (size.width * scale), p.dy / (size.height * scale));
    }

    final rect = Rect.fromPoints(
      sample(Offset.zero),
      sample(Offset(side, side)),
    );
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final photo = await compute(renderStickerCrop, (widget.bytes, rect));
      if (mounted) Navigator.pop(context, photo.bytes);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return AdaptiveDialog(
      title: Text(l.stickerCropTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l.stickerCropHint),
          const SizedBox(height: 12),
          if (source case final size?)
            LayoutBuilder(
              builder: (context, constraints) {
                final side = math.min(
                  constraints.maxWidth,
                  MediaQuery.sizeOf(context).height * .42,
                );
                final target = size * (side / size.shortestSide);
                if (lastSide != side) {
                  lastSide = side;
                  transform.value = Matrix4.translationValues(
                    (side - target.width) / 2,
                    (side - target.height) / 2,
                    0,
                  );
                }
                return SizedBox.square(
                  dimension: side,
                  child: InteractiveViewer(
                    transformationController: transform,
                    constrained: false,
                    child: Image.memory(
                      widget.bytes,
                      width: target.width,
                      height: target.height,
                      fit: BoxFit.fill,
                    ),
                  ),
                );
              },
            ),
          if (busy || (source == null && !failed))
            const LinearProgressIndicator(),
          if (failed) Text(l.photoError),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(
          onPressed: busy || source == null ? null : _save,
          child: Text(l.stickerSaveCrop),
        ),
      ],
    );
  }
}
