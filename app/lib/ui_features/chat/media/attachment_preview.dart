// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:material_ui/material_ui.dart';
import 'package:mime/mime.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_features/chat/media/photo_editor.dart';

typedef PendingAttachment = ({String name, Future<Uint8List> Function() read});

enum PhotoPreview { editable, originalOnly }

PhotoPreview? photoPreview(String name, [Uint8List? bytes]) =>
    switch (lookupMimeType(name, headerBytes: bytes)) {
      'image/jpeg' || 'image/png' || 'image/webp' => PhotoPreview.editable,
      // The editor and quality presets render a single frame.
      'image/gif' => PhotoPreview.originalOnly,
      _ => null,
    };

class AttachmentPreview extends StatefulWidget {
  const AttachmentPreview(this.files, {super.key, this.single});
  final List<PendingAttachment> files;
  final PreparedPhoto? single;

  @override
  State<AttachmentPreview> createState() => _AttachmentPreviewState();
}

class _AttachmentPreviewState extends State<AttachmentPreview> {
  final _edited = <int, PreparedPhoto>{};
  PhotoQuality? _quality;
  bool _qualityChanged = false;
  bool _busy = false, _failed = false;
  late final _editable = {
    for (final (i, file) in widget.files.indexed)
      if (photoPreview(file.name, widget.single?.bytes) ==
          PhotoPreview.editable)
        i,
  };

  @override
  void initState() {
    super.initState();
    if (_editable.isEmpty) return;
    globalDatabase.preferencesDao.photoQuality().then((saved) {
      if (mounted && _quality == null && !_busy) {
        setState(
          () => _quality = PhotoQuality.values
              .where((q) => q.name == saved)
              .firstOrNull,
        );
      }
    });
  }

  // A dismissed sheet stays mounted during its exit transition.
  bool get _isCurrent => ModalRoute.isCurrentOf(context) == true;

  Future<void> _edit(int index) async {
    final file = widget.files[index];
    var source = _edited[index] ?? widget.single;
    if (source == null) {
      setState(() {
        _busy = true;
        _failed = false;
      });
      try {
        source = (name: file.name, bytes: await file.read());
      } catch (_) {
        _failed = true;
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
    if (!mounted || !_isCurrent) return;
    if (photoPreview(source.name, source.bytes) != PhotoPreview.editable) {
      setState(() => _editable.remove(index));
      return;
    }
    final result = await showAdaptiveForm<PreparedPhoto>(
      context: context,
      size: FormSize.large,
      builder: (_) => PhotoEditor(source!),
    );
    if (mounted && result != null) {
      setState(() {
        _edited[index] = result;
        _failed = false;
      });
    }
  }

  Future<void> _send() async {
    final quality = _quality ?? PhotoQuality.original;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final files = widget.files.toList();
      for (final index in _editable) {
        final file = files[index];
        var photo = _edited[index] ?? widget.single;
        if (quality != PhotoQuality.original) {
          photo ??= (name: file.name, bytes: await file.read());
          if (!mounted || !_isCurrent) return;
          if (photoPreview(photo.name, photo.bytes) == PhotoPreview.editable) {
            photo = await compute(renderPhoto, (photo, <PhotoEdit>[], quality));
          }
          if (!mounted || !_isCurrent) return;
        }
        if (photo != null) {
          final ready = photo;
          files[index] = (name: ready.name, read: () async => ready.bytes);
        }
      }
      if (_qualityChanged) {
        await globalDatabase.preferencesDao.setPhotoQuality(quality.name);
      }
      if (mounted && _isCurrent) Navigator.pop(context, files);
    } catch (_) {
      if (mounted) {
        setState(() {
          _failed = true;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final single = widget.files.length == 1
        ? _edited[0] ?? widget.single
        : null;

    return AdaptiveDialog(
      title: Text(
        single?.name ?? l.sendDroppedFiles,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      scrollable: false,
      content: ListView.builder(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        itemCount: widget.files.length + 1,
        itemBuilder: (context, i) {
          if (i == widget.files.length) {
            return Column(
              children: [
                if (_editable.isNotEmpty)
                  OptionField<PhotoQuality>(
                    title: l.photoQuality,
                    value: _quality ?? PhotoQuality.original,
                    options: PhotoQuality.values,
                    label: (q) =>
                        [l.photoOriginal, l.photoHigh, l.photoSmall][q.index],
                    onChanged: _busy
                        ? null
                        : (q) => setState(() {
                            _quality = q;
                            _qualityChanged = true;
                          }),
                  ),
                if (_busy) const LinearProgressIndicator(),
                if (_failed) Text(l.photoError),
              ],
            );
          }
          if (single != null) {
            return AdaptiveImage(
              single.bytes,
              fit: BoxFit.contain,
              height: MediaQuery.sizeOf(context).height * .42,
              errorBuilder: (_, _, _) => const Icon(Icons.broken_image),
            );
          }
          final edited = _edited[i];
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: edited == null
                ? const Icon(Icons.insert_drive_file_outlined)
                : AdaptiveImage(edited.bytes, width: 48, height: 48),
            title: Text(
              edited?.name ?? widget.files[i].name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: _editable.contains(i)
                ? IconButton(
                    tooltip: l.edit,
                    icon: const Icon(Icons.edit_outlined),
                    onPressed: _busy ? null : () => _edit(i),
                  )
                : null,
          );
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l.cancel),
        ),
        if (single != null && _editable.contains(0))
          TextButton.icon(
            onPressed: _busy ? null : () => _edit(0),
            icon: const Icon(Icons.edit_outlined),
            label: Text(l.edit),
          ),
        FilledButton(
          onPressed: _busy ? null : _send,
          child: Text(l.sendAction),
        ),
      ],
    );
  }
}
