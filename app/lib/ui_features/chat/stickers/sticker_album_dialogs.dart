// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/sticker_library.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_features/chat/media/photo_editor.dart';

Future<void> showStickerSaveFeedback(
  BuildContext context,
  Future<String?> Function() save,
) async {
  try {
    final label = await save();
    if (context.mounted && label != null) {
      AppNotice.of(context).success(label);
    }
  } catch (e) {
    if (context.mounted) {
      AppNotice.of(context).error(context.l10n.stickerSaveFailed('$e'));
    }
  }
}

String albumLabel(AppLocalizations l, StickerAlbum album) =>
    album.isDefault ? l.stickerDefaultAlbum : album.name;

Future<bool> confirmStickerRemoval(
  BuildContext context,
  String message,
  String action,
) async =>
    await showAdaptiveForm<bool>(
      context: context,
      size: FormSize.confirmation,
      builder: (context) => AdaptiveDialog(
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ==
    true;

Future<int?> editStickerAlbum(
  BuildContext context,
  StickerLibrary library, {
  StickerAlbum? album,
}) async {
  final l = context.l10n;
  var name = album?.name ?? '';
  String? error;
  var busy = false;
  return showAdaptiveForm<int>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, rebuild) {
        Future<void> submit() async {
          if (busy || name.isEmpty) return;
          rebuild(() => busy = true);
          final id = name == l.stickerDefaultAlbum
              ? null
              : await library.saveAlbum(name, id: album?.id);
          if (!context.mounted) return;
          if (id != null) {
            Navigator.pop(context, id);
            return;
          }
          rebuild(() {
            error = l.stickerAlbumNameTaken;
            busy = false;
          });
        }

        return AdaptiveDialog(
          title: Text(
            album == null ? l.stickerCreateAlbum : l.stickerRenameAlbum,
          ),
          content: TextFormField(
            initialValue: album?.name,
            autofocus: true,
            enabled: !busy,
            decoration: InputDecoration(
              labelText: l.stickerPackName,
              errorText: error,
            ),
            onChanged: (value) => rebuild(() {
              name = value.trim();
              error = null;
            }),
            onFieldSubmitted: (_) => submit(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(l.cancel),
            ),
            FilledButton(
              onPressed: name.isEmpty || busy ? null : submit,
              child: Text(l.save),
            ),
          ],
        );
      },
    ),
  );
}

Future<String?> saveStickerToAlbums(
  BuildContext context,
  StickerLibrary library,
  Uint8List bytes,
  String mime, {
  int initialAlbumId = defaultStickerAlbumId,
}) async {
  final l = context.l10n;
  final result = await _chooseAlbums(context, library, bytes, {initialAlbumId});
  if (result == null) return null;
  final saved = await library.save(
    result.crop ?? bytes,
    result.crop == null ? mime : 'image/png',
    result.ids,
  );
  return saved.alreadySaved ? l.stickerAlreadySaved : l.stickerSaved;
}

Future<void> editStickerAlbums(
  BuildContext context,
  StickerLibrary library,
  AlbumSticker sticker,
) => showStickerSaveFeedback(context, () async {
  final before = await library.albumIds(sticker.resourceId);
  if (!context.mounted || before.isEmpty) return null;
  final result = await _chooseAlbums(
    context,
    library,
    sticker.image,
    before,
    editing: true,
  );
  if (result == null || !context.mounted) return null;
  final after = result.ids;
  final l = context.l10n;
  if (after.isEmpty &&
      !await confirmStickerRemoval(
        context,
        l.deleteStickerConfirm,
        l.deleteSticker,
      )) {
    return null;
  }
  await library.updateAlbums(sticker.resourceId, before, after);
  return null;
});

typedef _AlbumSelection = ({Set<int> ids, Uint8List? crop});

Future<_AlbumSelection?> _chooseAlbums(
  BuildContext context,
  StickerLibrary library,
  Uint8List image,
  Set<int> initial, {
  bool editing = false,
}) async {
  final albums = await library.listAlbums();
  if (!context.mounted) return null;
  final selected = initial.intersection(albums.map((p) => p.id).toSet());
  final canCrop = !editing && stickerImageHeader(image)?.numFrames == 1;
  StickerCrop? crop;
  final l = context.l10n;
  return showAdaptiveForm<_AlbumSelection>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, rebuild) => AdaptiveDialog(
        title: Text(l.stickerChooseAlbums),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AdaptiveImage(
              crop?.bytes ?? image,
              height: 88,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.broken_image_outlined),
            ),
            if (canCrop)
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.crop),
                    label: Text(l.photoCrop),
                    onPressed: () async {
                      final next = await showStickerCropEditor(
                        context,
                        image,
                        initialSelection: crop?.selection,
                      );
                      if (context.mounted && next != null) {
                        rebuild(() => crop = next);
                      }
                    },
                  ),
                  if (crop != null)
                    IconButton(
                      tooltip: l.photoReset,
                      icon: const Icon(Icons.restore),
                      onPressed: () => rebuild(() => crop = null),
                    ),
                ],
              ),
            for (final album in albums)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(albumLabel(l, album)),
                value: selected.contains(album.id),
                onChanged: (value) => rebuild(() {
                  if (value == true) {
                    selected.add(album.id);
                  } else {
                    selected.remove(album.id);
                  }
                }),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(l.cancel),
          ),
          FilledButton(
            onPressed: !editing && selected.isEmpty
                ? null
                : () => Navigator.pop(context, (
                    ids: selected,
                    crop: crop?.bytes,
                  )),
            child: Text(editing && selected.isEmpty ? l.deleteSticker : l.save),
          ),
        ],
      ),
    ),
  );
}
