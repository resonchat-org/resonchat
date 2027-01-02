// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/stickers/stickers.dart'
    show kStickerSendMaxBytes;
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/media/crop_selection.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';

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
        if (edit.tool == PhotoTool.crop) {
          final left = (rect.left * w).round().clamp(0, w - 1);
          final top = (rect.top * h).round().clamp(0, h - 1);
          image = img.copyCrop(
            image,
            x: left,
            y: top,
            width: (rect.right * w).round().clamp(left + 1, w) - left,
            height: (rect.bottom * h).round().clamp(top + 1, h) - top,
          );
        } else {
          img.fillRect(
            image,
            x1: x(rect.topLeft),
            y1: y(rect.topLeft),
            x2: x(rect.bottomRight),
            y2: y(rect.bottomRight),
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
  if (sticker) image = _trimStickerTransparency(image);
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
    numChannels: sticker || image.hasAlpha ? 4 : 3,
  );
  img.compositeImage(clean, image, blend: img.BlendMode.direct);
  if (sticker) {
    var stickerImage = clean;
    while (true) {
      final bytes = img.encodePng(stickerImage);
      if (bytes.length <= kStickerSendMaxBytes) {
        return (bytes: bytes, name: 'sticker.png');
      }
      stickerImage = img.copyResize(
        stickerImage,
        width: stickerImage.width >= stickerImage.height
            ? stickerImage.width * 3 ~/ 4
            : null,
        height: stickerImage.height > stickerImage.width
            ? stickerImage.height * 3 ~/ 4
            : null,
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

/// Remove transparent padding introduced by a previous square sticker canvas.
///
/// Sticker shape is intentionally preserved; only the invisible frame is
/// removed so rounded rendering applies to the visible content.
img.Image _trimStickerTransparency(img.Image image) {
  if (!image.hasAlpha) return image;
  var left = image.width;
  var top = image.height;
  var right = -1;
  var bottom = -1;
  for (final pixel in image) {
    if (pixel.a <= 0) continue;
    if (pixel.x < left) left = pixel.x;
    if (pixel.y < top) top = pixel.y;
    if (pixel.x > right) right = pixel.x;
    if (pixel.y > bottom) bottom = pixel.y;
  }
  if (right < left || bottom < top) return image;
  if (left == 0 &&
      top == 0 &&
      right == image.width - 1 &&
      bottom == image.height - 1) {
    return image;
  }
  return img.copyCrop(
    image,
    x: left,
    y: top,
    width: right - left + 1,
    height: bottom - top + 1,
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
  PhotoTool tool = PhotoTool.cover;
  List<Offset> points = [];
  Rect? selection;
  bool busy = false, failed = false;

  Future<void> apply(PhotoEdit edit) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
      points = [];
    });
    try {
      final result = await compute(renderPhoto, (
        widget.source,
        [...edits, edit],
        PhotoQuality.original,
      ));
      if (!mounted) return;
      setState(() {
        edits.add(edit);
        preview = result;
        selection = null;
        busy = false;
      });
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
              if (selection != null) Text(l.photoCropHint),
              _PhotoCanvas(
                image: _photoPreview(preview.bytes),
                selection: selection,
                onChanged: (rect) => setState(() => selection = rect),
                overlay: GestureDetector(
                  behavior: HitTestBehavior.opaque,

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
                    apply((tool: tool, points: normalized));
                  },
                  onPanCancel: () => setState(() => points = []),
                  child: CustomPaint(
                    key: canvas,
                    foregroundPainter: _Stroke(tool, points),
                  ),
                ),
              ),
              if (busy) const LinearProgressIndicator(),
              if (failed) Text(l.photoError),
              if (selection == null)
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
                        onPressed: () => setState(() {
                          if (item.$1 == PhotoTool.crop) {
                            selection = CropSelection.full;
                          } else {
                            tool = item.$1;
                          }
                        }),
                        icon: Icon(item.$3),
                      ),
                    IconButton(
                      tooltip: l.photoRotate,
                      onPressed: () =>
                          apply((tool: PhotoTool.rotate, points: const [])),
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
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: busy
              ? null
              : () {
                  if (selection != null) {
                    setState(() => selection = null);
                  } else {
                    Navigator.pop(context);
                  }
                },
          child: Text(l.cancel),
        ),
        if (selection case final rect?)
          FilledButton(
            onPressed: busy
                ? null
                : () {
                    if (rect == CropSelection.full) {
                      setState(() => selection = null);
                    } else {
                      apply(_crop(rect));
                    }
                  },
            child: Text(l.photoApply),
          )
        else
          FilledButton(
            onPressed: busy ? null : () => Navigator.pop(context, preview),
            child: Text(l.done),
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

PhotoEdit _crop(Rect rect) =>
    (tool: PhotoTool.crop, points: [rect.topLeft, rect.bottomRight]);

/// Edit only the normalized crop. Keep the source for later adjustments.
Future<Rect?> showPhotoCropSelection(
  BuildContext context,
  ImageProvider image,
  Rect initial, {
  required PhotoTransform transform,
  required Widget Function(Rect selection) preview,
}) {
  var selection = initial;
  final l = context.l10n;
  return showAdaptiveForm<Rect>(
    context: context,
    size: FormSize.large,
    builder: (ctx) => StatefulBuilder(
      builder: (_, update) => AdaptiveDialog(
        title: Text(l.photoCrop),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l.photoCropHint),
            const SizedBox(height: 12),
            _PhotoCanvas(
              image: image,
              transform: transform,
              selection: selection,
              onChanged: (rect) => update(() => selection = rect),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 96,
              child: preview(selection),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => update(() => selection = CropSelection.full),
            child: Text(l.reset),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, selection),
            child: Text(l.photoApply),
          ),
        ],
      ),
    ),
  );
}

ResizeImage _photoPreview(Uint8List bytes) =>
    ResizeImage(MemoryImage(bytes), width: 1000);

class _PhotoCanvas extends StatefulWidget {
  const _PhotoCanvas({
    required this.image,
    required this.selection,
    required this.onChanged,
    this.transform = const PhotoTransform(),
    this.overlay,
  });
  final ImageProvider image;
  final PhotoTransform transform;
  final Rect? selection;
  final ValueChanged<Rect> onChanged;
  final Widget? overlay;

  @override
  State<_PhotoCanvas> createState() => _PhotoCanvasState();
}

class _PhotoCanvasState extends State<_PhotoCanvas> {
  late final _listener = ImageStreamListener(
    _loaded,
    onError: (_, _) => setState(() => _failed = true),
  );
  late ImageStream _stream;
  ImageInfo? _image;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(_PhotoCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _release();
      _resolve();
    }
  }

  void _resolve() {
    _failed = false;
    _stream = widget.image.resolve(ImageConfiguration.empty);
    _stream.addListener(_listener);
  }

  void _loaded(ImageInfo info, bool synchronous) {
    setState(() {
      _image?.dispose();
      _image = info;
    });
  }

  void _release() {
    _stream.removeListener(_listener);
    _image?.dispose();
    _image = null;
  }

  @override
  void dispose() {
    _release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) return const Icon(Icons.broken_image);
    final image = _image?.image;
    if (image == null) return const LinearProgressIndicator();
    final size = Size(image.width.toDouble(), image.height.toDouble());
    return Center(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .42,
        ),
        child: AspectRatio(
          aspectRatio: widget.transform.oriented(size).aspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [
              widget.transform.apply(
                RawImage(image: image, fit: BoxFit.contain),
                size,
                widget.selection ?? CropSelection.full,
              ),
              if (widget.selection case final rect?)
                CropSelection(selection: rect, onChanged: widget.onChanged)
              else
                widget.overlay!,
            ],
          ),
        ),
      ),
    );
  }
}

PreparedPhoto renderStickerCrop((Uint8List, Rect) job) => _render(
  (bytes: job.$1, name: 'sticker.png'),
  [if (job.$2 != CropSelection.full) _crop(job.$2)],
  PhotoQuality.high,
  sticker: true,
);

typedef StickerCrop = ({Uint8List bytes, Rect selection});

Future<StickerCrop?> showStickerCropEditor(
  BuildContext context,
  Uint8List bytes, {
  Rect? initialSelection,
  bool showSaveHint = false,
}) => showAdaptiveForm<StickerCrop>(
  context: context,
  size: FormSize.large,
  builder: (_) => StickerCropEditor(
    bytes,
    initialSelection: initialSelection,
    showSaveHint: showSaveHint,
  ),
);

class StickerCropEditor extends StatefulWidget {
  const StickerCropEditor(
    this.bytes, {
    super.key,
    this.initialSelection,
    this.showSaveHint = false,
  });
  final Uint8List bytes;
  final Rect? initialSelection;
  final bool showSaveHint;

  @override
  State<StickerCropEditor> createState() => _StickerCropEditorState();
}

class _StickerCropEditorState extends State<StickerCropEditor> {
  late Rect selection = widget.initialSelection ?? CropSelection.full;
  bool busy = false, failed = false;

  Future<void> _save() async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      final photo = await compute(renderStickerCrop, (widget.bytes, selection));
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, (bytes: photo.bytes, selection: selection));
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
      title: Text(l.stickerCropTitle),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(l.photoCropHint),
          const SizedBox(height: 12),
          AbsorbPointer(
            absorbing: busy,
            child: _PhotoCanvas(
              image: _photoPreview(widget.bytes),
              selection: selection,
              onChanged: (rect) => setState(() => selection = rect),
            ),
          ),
          if (widget.showSaveHint) ...[
            const SizedBox(height: 12),
            Text(l.stickerCropHint),
          ],
          if (busy) const LinearProgressIndicator(),
          if (failed) Text(l.stickerCannotCrop),
        ],
      ),
      actions: [
        TextButton(
          onPressed: busy ? null : () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        FilledButton(onPressed: busy ? null : _save, child: Text(l.photoApply)),
      ],
    );
  }
}
