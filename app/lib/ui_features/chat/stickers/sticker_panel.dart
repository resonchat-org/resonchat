// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Composer panel under the input: emoji, kaomoji, or stickers.
//
// Local albums and online XEP-0449 packs share the category footer.

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/sticker_library.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/theme/glass_surface.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/adaptive_image.dart';
import 'package:resonchat/ui_features/chat/emoji/emoji_picker_panel.dart';
import 'package:resonchat/ui_features/chat/layout/glass_panel.dart';
import 'package:resonchat/ui_features/chat/stickers/sticker_album_dialogs.dart';

enum _PackMenuAction { share, remove }

enum _AddPackAction { importLink, create }

enum _AlbumAction { publish, rename, delete }

class StickerPanel extends StatefulWidget {
  const StickerPanel({
    super.key,
    required this.library,
    this.desktop = false,
    this.asImage = false,
    this.onModeChanged,
    required this.onInsert,
    required this.onSend,
    required this.onAdd,
    this.packs,
    this.onLoadPackItem,
    this.onSavePackItem,
    this.onImportPack,
    this.onPublishAlbum,
    this.onRemovePack,
    this.onSharePack,
  });

  final StickerLibrary library;
  final bool desktop;
  final bool asImage;
  final ValueChanged<bool>? onModeChanged;
  final ValueChanged<String> onInsert;
  final ValueChanged<StickerSource> onSend;
  final ValueChanged<Uint8List>? onSavePackItem;
  final ValueChanged<int> onAdd;

  /// Online XEP-0449 packs are optional. Local albums work on both protocols.
  final Stream<List<StickerPackRecord>>? packs;

  /// Fetches/returns verified bytes for one pack item.
  final Future<Uint8List?> Function(StickerItem)? onLoadPackItem;

  final VoidCallback? onImportPack;
  final void Function(StickerAlbum, Set<int>)? onPublishAlbum;
  final ValueChanged<StickerPackRecord>? onRemovePack;
  final ValueChanged<StickerPackRecord>? onSharePack;

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  int _albumId = defaultStickerAlbumId;
  String? _remoteUri;
  late Stream<List<AlbumSticker>> _items = widget.library.watchAlbum(_albumId);

  void _selectAlbum(int id) => setState(() {
    _remoteUri = null;
    _albumId = id;
    _items = widget.library.watchAlbum(id);
  });

  Future<void> _albumMenu(StickerAlbum album, RelativeRect position) async {
    final l = context.l10n;
    final custom = !album.isDefault;
    final ids = widget.onPublishAlbum == null
        ? <int>{}
        : await widget.library.resourceIds(album.id);
    if (!mounted || (!custom && ids.isEmpty)) return;
    final choice = await showMenu<_AlbumAction>(
      context: context,
      position: position,
      items: [
        if (ids.isNotEmpty)
          PopupMenuItem(
            value: _AlbumAction.publish,
            child: Text(l.stickerPublishAlbum),
          ),
        if (custom) ...[
          PopupMenuItem(
            value: _AlbumAction.rename,
            child: Text(l.stickerRenameAlbum),
          ),
          PopupMenuItem(
            value: _AlbumAction.delete,
            child: Text(l.stickerDeleteAlbum),
          ),
        ],
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case _AlbumAction.publish:
        widget.onPublishAlbum?.call(album, ids);
      case _AlbumAction.rename:
        await editStickerAlbum(context, widget.library, album: album);
      case _AlbumAction.delete:
        if (await confirmStickerRemoval(
              context,
              l.stickerDeleteAlbumConfirm(album.name),
              l.stickerDeleteAlbum,
            ) &&
            mounted) {
          await widget.library.deleteAlbum(album.id);
          if (mounted && _albumId == album.id && _remoteUri == null) {
            _selectAlbum(defaultStickerAlbumId);
          }
        }
      case null:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final content = DefaultTabController(
      length: 3,
      animationDuration: widget.desktop
          ? Duration.zero
          : tabSwitchDuration(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 8),
            child: Center(
              child: SizedBox(
                width: 288,
                height: kMinInteractiveDimension,
                child: _PickerTabs(),
              ),
            ),
          ),
          Expanded(
            child: TabBarView(
              // The category view inside each picker owns horizontal drags.
              physics: const NeverScrollableScrollPhysics(),
              children: [
                EmojiPickerPanel(onPick: widget.onInsert),
                EmojiPickerPanel.kaomoji(onPick: widget.onInsert),
                _StickerTab(child: _stickers()),
              ],
            ),
          ),
        ],
      ),
    );
    if (!widget.desktop) {
      return GlassPanel(
        radius: AppDimens.chatGlassRadius,
        fill: glassFillColor(colors),
        shadow: true,
        child: content,
      );
    }
    return Material(
      color: colors.surfaceContainer,
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppDimens.cardRadius),
      ),
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }

  Widget _stickers() {
    return StreamBuilder<List<StickerAlbum>>(
      stream: widget.library.albums,
      initialData: const [defaultStickerAlbum],
      builder: (context, locals) {
        final albums = locals.requireData;
        return StreamBuilder<List<StickerPackRecord>>(
          stream: widget.packs,
          builder: (context, packSnapshot) {
            final packs = packSnapshot.data ?? const <StickerPackRecord>[];
            final remote = packs.where((p) => p.uri == _remoteUri).firstOrNull;
            final albumId = albums.any((p) => p.id == _albumId)
                ? _albumId
                : defaultStickerAlbumId;
            final grid = remote != null
                ? _packGrid(context, remote)
                : StreamBuilder<List<AlbumSticker>>(
                    key: ValueKey(albumId),
                    stream: albumId == _albumId
                        ? _items
                        : widget.library.watchAlbum(albumId),
                    builder: (context, snapshot) =>
                        _albumGrid(context, snapshot.data ?? const [], albumId),
                  );
            final strip = _PackStrip(
              albums: albums,
              packs: packs,
              selected: remote?.uri ?? albumId,
              onSelectAlbum: _selectAlbum,
              onSelectRemote: (uri) => setState(() => _remoteUri = uri),
              onAlbumMenu: _albumMenu,
              onAddAction: _pickAddAction,
              onPackMenu: _showPackMenu,
              asImage: widget.asImage,
              onModeChanged: widget.onModeChanged,
            );
            return PickerWorkspace(footer: strip, child: grid);
          },
        );
      },
    );
  }

  Future<void> _pickAddAction() async {
    final l10n = context.l10n;
    final action = widget.onImportPack == null
        ? _AddPackAction.create
        : await showAdaptiveForm<_AddPackAction>(
            context: context,
            builder: (context) => AdaptiveDialog(
              title: Text(l10n.stickerAddPack),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.link),
                    title: Text(l10n.stickerImportPack),
                    onTap: () =>
                        Navigator.of(context).pop(_AddPackAction.importLink),
                  ),
                  ListTile(
                    leading: const Icon(Icons.create_new_folder_outlined),
                    title: Text(l10n.stickerCreateAlbum),
                    onTap: () =>
                        Navigator.of(context).pop(_AddPackAction.create),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(l10n.cancel),
                ),
              ],
            ),
          );
    if (!mounted) return;
    switch (action) {
      case _AddPackAction.importLink:
        widget.onImportPack?.call();
      case _AddPackAction.create:
        final id = await editStickerAlbum(context, widget.library);
        if (mounted && id != null) _selectAlbum(id);
      case null:
        break;
    }
  }

  Future<void> _showPackMenu(
    StickerPackRecord record,
    RelativeRect position,
  ) async {
    final l10n = context.l10n;
    final choice = await showMenu<_PackMenuAction>(
      context: context,
      position: position,
      items: [
        if (widget.onSharePack != null)
          PopupMenuItem(
            value: _PackMenuAction.share,
            child: Row(
              children: [
                const Icon(Icons.share_outlined, size: 20),
                const SizedBox(width: 10),
                Text(l10n.stickerPackShare),
              ],
            ),
          ),
        if (widget.onRemovePack != null)
          PopupMenuItem(
            value: _PackMenuAction.remove,
            child: Row(
              children: [
                Icon(
                  Icons.delete_outline,
                  size: 20,
                  color: Theme.of(context).colorScheme.error,
                ),
                const SizedBox(width: 10),
                Text(l10n.stickerPackRemove),
              ],
            ),
          ),
      ],
    );
    if (!mounted) return;
    switch (choice) {
      case _PackMenuAction.share:
        widget.onSharePack?.call(record);
      case _PackMenuAction.remove:
        widget.onRemovePack?.call(record);
      case null:
        break;
    }
  }

  Widget _stickerGrid(
    BuildContext context, {
    required int itemCount,
    required IndexedWidgetBuilder itemBuilder,
  }) {
    final desktop = AppLayout.isDesktop;
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = (constraints.maxWidth / (desktop ? 84 : 76))
            .floor()
            .clamp(4, 10);
        return GridView.builder(
          padding: const EdgeInsets.all(6),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 4,
            crossAxisSpacing: 4,
          ),
          itemCount: itemCount,
          itemBuilder: itemBuilder,
        );
      },
    );
  }

  Widget _albumGrid(
    BuildContext context,
    List<AlbumSticker> rows,
    int albumId,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    return _stickerGrid(
      context,
      itemCount: rows.length + 1,
      itemBuilder: (context, index) {
        if (index == rows.length) {
          return Material(
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(AppDimens.controlRadius),
            child: InkWell(
              borderRadius: BorderRadius.circular(AppDimens.controlRadius),
              onTap: () => widget.onAdd(albumId),
              child: Tooltip(
                message: l10n.addSticker,
                child: Icon(
                  Icons.add,
                  color: scheme.onSurfaceVariant,
                  size: 30,
                ),
              ),
            ),
          );
        }
        final sticker = rows[index];
        return Material(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppDimens.controlRadius),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.onSend(sticker),
            onLongPress: () =>
                editStickerAlbums(context, widget.library, sticker),
            onSecondaryTap: () =>
                editStickerAlbums(context, widget.library, sticker),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: AdaptiveImage(
                sticker.image,
                fit: BoxFit.contain,
                errorBuilder: (_, _, _) => Icon(
                  Icons.broken_image_outlined,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _packGrid(BuildContext context, StickerPackRecord record) {
    if (record.pack.items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            context.l10n.stickerPackEmpty,
            style: context.appText.helper,
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return _stickerGrid(
      context,
      itemCount: record.pack.items.length,
      itemBuilder: (context, index) {
        final item = record.pack.items[index];
        return _PackStickerTile(
          key: ValueKey((record.uri, item.id, index)),
          item: item,
          load: widget.onLoadPackItem,
          onSave: widget.onSavePackItem,
          onSend: () => widget.onSend(PackSticker(record, index)),
        );
      },
    );
  }
}

class _PickerTabs extends StatefulWidget {
  const _PickerTabs();

  @override
  State<_PickerTabs> createState() => _PickerTabsState();
}

class _PickerTabsState extends State<_PickerTabs> {
  static const _insets = EdgeInsets.symmetric(horizontal: 4, vertical: 8);
  static const _shape = StadiumBorder();
  int? _hovered;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final colors = Theme.of(context).colorScheme;
    final labels = [l.stickerEmoji, l.stickerKaomoji, l.stickers];
    return TabBar(
      dividerHeight: 0,
      labelColor: colors.onPrimary,
      unselectedLabelColor: colors.onSurfaceVariant,
      indicatorSize: TabBarIndicatorSize.tab,
      indicatorWeight: 0,
      indicatorPadding: _insets,
      indicator: ShapeDecoration(color: colors.primary, shape: _shape),
      // TabBar paints hover over the whole hit target, ignoring indicatorPadding.
      overlayColor: const WidgetStateProperty<Color?>.fromMap({
        WidgetState.hovered: Colors.transparent,
      }),
      splashBorderRadius: BorderRadius.circular(kMinInteractiveDimension / 2),
      onHover: (hovering, index) {
        if (hovering || _hovered == index) {
          setState(() => _hovered = hovering ? index : null);
        }
      },
      labelPadding: _insets,
      tabs: [
        for (final (index, label) in labels.indexed)
          Tab(
            height: kMinInteractiveDimension - _insets.vertical,
            child: DecoratedBox(
              decoration: ShapeDecoration(
                color: _hovered == index
                    ? colors.onSurface.withValues(alpha: 0.08)
                    : Colors.transparent,
                shape: _shape,
              ),
              child: Center(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Keep the single-subscription pack stream open until the panel closes.
class _StickerTab extends StatefulWidget {
  const _StickerTab({required this.child});

  final Widget child;

  @override
  State<_StickerTab> createState() => _StickerTabState();
}

class _StickerTabState extends State<_StickerTab>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _PackStickerTile extends StatefulWidget {
  const _PackStickerTile({
    super.key,
    required this.item,
    required this.load,
    required this.onSave,
    required this.onSend,
  });

  final ValueChanged<Uint8List>? onSave;
  final StickerItem item;
  final Future<Uint8List?> Function(StickerItem)? load;
  final VoidCallback onSend;

  @override
  State<_PackStickerTile> createState() => _PackStickerTileState();
}

class _PackStickerTileState extends State<_PackStickerTile> {
  late Future<Uint8List?> _bytes;

  @override
  void initState() {
    super.initState();
    _bytes = _load();
  }

  @override
  void didUpdateWidget(covariant _PackStickerTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item != widget.item || oldWidget.load != widget.load) {
      _bytes = _load();
    }
  }

  Future<Uint8List?> _load() async {
    final load = widget.load;
    if (load == null) return null;
    try {
      return await load(widget.item);
    } catch (_) {
      return null;
    }
  }

  Future<void> _offerSave() async {
    final pending = _bytes;
    final bytes = await pending;
    if (!mounted || pending != _bytes) return;
    if (bytes == null || bytes.isEmpty) {
      setState(() {
        _bytes = _load();
      });
      return;
    }
    widget.onSave?.call(bytes);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fallback = widget.item.description.isNotEmpty
        ? widget.item.description
        : '🖼';
    final label = widget.item.description.isNotEmpty
        ? widget.item.description
        : widget.item.name;
    return Tooltip(
      message: label,
      child: Material(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppDimens.controlRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onSend,
          onLongPress: _offerSave,
          onSecondaryTap: _offerSave,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: FutureBuilder<Uint8List?>(
              key: ObjectKey(_bytes),
              future: _bytes,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes != null && bytes.isNotEmpty) {
                  return AdaptiveImage(
                    bytes,
                    fit: BoxFit.contain,
                    errorBuilder: (_, _, _) => _fallback(scheme, fallback),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return Center(
                    child: SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }
                return _fallback(scheme, fallback);
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _fallback(ColorScheme scheme, String fallback) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            fallback,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 2),
          Icon(
            Icons.cloud_download_outlined,
            size: 14,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

class _PackStrip extends StatelessWidget {
  const _PackStrip({
    required this.packs,
    required this.selected,
    required this.albums,
    required this.onSelectAlbum,
    required this.onSelectRemote,
    required this.onAlbumMenu,
    required this.onAddAction,
    required this.onPackMenu,
    required this.asImage,
    required this.onModeChanged,
  });

  final List<StickerPackRecord> packs;
  final Object selected;
  final List<StickerAlbum> albums;
  final ValueChanged<int> onSelectAlbum;
  final ValueChanged<String> onSelectRemote;
  final void Function(StickerAlbum, RelativeRect) onAlbumMenu;
  final VoidCallback onAddAction;
  final bool asImage;
  final ValueChanged<bool>? onModeChanged;
  final void Function(StickerPackRecord, RelativeRect) onPackMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.zero,
            children: [
              for (final album in albums)
                _PackTab(
                  label: albumLabel(l10n, album),
                  onMenu: (pos) => onAlbumMenu(album, pos),
                  icon: Icons.offline_pin_outlined,
                  hint: l10n.stickerStoredLocally,
                  selected: selected == album.id,
                  onTap: () => onSelectAlbum(album.id),
                ),
              for (final record in packs)
                _PackTab(
                  label: record.pack.name.trim().isEmpty
                      ? l10n.stickerPackUnknownName
                      : record.pack.name.trim(),
                  icon: Icons.cloud_outlined,
                  hint: l10n.stickerOnlinePack,
                  selected: selected == record.uri,
                  onTap: () => onSelectRemote(record.uri),
                  onMenu: (position) => onPackMenu(record, position),
                ),
            ],
          ),
        ),
        if (onModeChanged != null)
          Tooltip(
            message: l10n.switchStickerMode,
            child: TextButton.icon(
              onPressed: () => onModeChanged!(!asImage),
              icon: Icon(
                asImage ? Icons.image_outlined : Icons.sticky_note_2_outlined,
              ),
              label: Text(
                asImage ? l10n.stickerModeImage : l10n.stickerModeSticker,
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(right: 4),
          child: IconButton(
            tooltip: l10n.stickerAddPack,
            icon: Icon(Icons.add, color: scheme.onSurfaceVariant),
            onPressed: onAddAction,
          ),
        ),
      ],
    );
  }
}

class _PackTab extends StatelessWidget {
  const _PackTab({
    required this.label,
    required this.hint,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.onMenu,
  });

  final String label;
  final String hint;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final void Function(RelativeRect)? onMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final foreground = selected ? scheme.onPrimary : scheme.onSurfaceVariant;
    final child = Material(
      color: selected ? scheme.primary : Colors.transparent,
      borderRadius: BorderRadius.circular(AppDimens.inputRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        onLongPress: onMenu == null ? null : () => _openFrom(context),
        onSecondaryTapUp: onMenu == null
            ? null
            : (details) => _openAt(context, details.globalPosition),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: foreground),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge
                      ?.copyWith(color: foreground),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      selected: selected,
      child: Tooltip(message: hint, child: child),
    );
  }

  void _openFrom(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    _openAt(context, topLeft);
  }

  void _openAt(BuildContext context, Offset globalPosition) {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final local = overlay.globalToLocal(globalPosition);
    onMenu?.call(
      RelativeRect.fromLTRB(
        local.dx,
        local.dy,
        overlay.size.width - local.dx,
        overlay.size.height - local.dy,
      ),
    );
  }
}
