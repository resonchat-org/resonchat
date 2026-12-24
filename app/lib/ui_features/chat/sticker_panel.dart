// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Composer panel under the input: emoji, kaomoji, or stickers.
//
// Stickers are a Telegram Desktop-style footer strip of pack tabs on desktop
// and a Nagram/Telegram Android-style top pack strip on mobile. Saved custom
// stickers remain the first, local pack; imported and published XEP-0449 packs
// follow it.

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/messaging/sticker.dart';
import 'package:resonchat/domain/messaging/sticker_pack.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/chat/stickers.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/emoji_picker_panel.dart';

enum _ComposerPane { emoji, kaomoji, stickers }

enum _PackMenuAction { share, remove }

enum _AddPackAction { importLink, publishSaved }

class StickerPanel extends StatefulWidget {
  const StickerPanel({
    super.key,
    required this.stickers,
    required this.onInsert,
    required this.onSend,
    required this.onAdd,
    required this.onDelete,
    this.packs,
    this.onLoadPackItem,
    this.onSendPackItem,
    this.onImportPack,
    this.onPublishSaved,
    this.onRemovePack,
    this.onSharePack,
  });

  final Stream<List<SavedSticker>> stickers;
  final ValueChanged<String> onInsert;
  final ValueChanged<SavedSticker> onSend;
  final VoidCallback onAdd;
  final ValueChanged<SavedSticker> onDelete;

  /// Installed XEP-0449 packs. Null/empty hides the pack strip actions that
  /// need it; the saved-sticker pack still works on its own.
  final Stream<List<StickerPackRecord>>? packs;

  /// Fetches/returns verified bytes for one pack item.
  final Future<Uint8List?> Function(StickerPackRecord, StickerItem)?
  onLoadPackItem;

  final void Function(StickerPackRecord, StickerItem)? onSendPackItem;
  final VoidCallback? onImportPack;
  final VoidCallback? onPublishSaved;
  final ValueChanged<StickerPackRecord>? onRemovePack;
  final ValueChanged<StickerPackRecord>? onSharePack;

  @override
  State<StickerPanel> createState() => _StickerPanelState();
}

class _StickerPanelState extends State<StickerPanel> {
  var _pane = _ComposerPane.emoji;

  /// 0 is the local saved-sticker pack; 1..n follow [widget.packs] order.
  var _packIndex = 0;

  Future<void> _confirmDelete(SavedSticker sticker) async {
    final l10n = context.l10n;
    final ok = await showAdaptiveForm<bool>(
      size: FormSize.confirmation,
      context: context,
      builder: (context) => AdaptiveDialog(
        content: Text(l10n.deleteStickerConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.deleteSticker),
          ),
        ],
      ),
    );
    if (ok == true) widget.onDelete(sticker);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Material(
      color: Theme.of(context).colorScheme.surfaceContainer,
      child: Column(
        children: [
          Row(
            children: [
              _Tab(
                label: l10n.stickerEmoji,
                selected: _pane == _ComposerPane.emoji,
                onTap: () => setState(() => _pane = _ComposerPane.emoji),
              ),
              _Tab(
                label: l10n.stickerKaomoji,
                selected: _pane == _ComposerPane.kaomoji,
                onTap: () => setState(() => _pane = _ComposerPane.kaomoji),
              ),
              _Tab(
                label: l10n.stickers,
                selected: _pane == _ComposerPane.stickers,
                onTap: () => setState(() => _pane = _ComposerPane.stickers),
              ),
            ],
          ),
          Expanded(
            child: switch (_pane) {
              _ComposerPane.emoji => EmojiPickerPanel(onPick: widget.onInsert),
              _ComposerPane.kaomoji => EmojiPickerPanel.kaomoji(
                key: const ValueKey(_ComposerPane.kaomoji),
                onPick: widget.onInsert,
              ),
              _ComposerPane.stickers => _stickers(),
            },
          ),
        ],
      ),
    );
  }

  Widget _stickers() {
    final packsStream = widget.packs ?? Stream<List<StickerPackRecord>>.empty();
    return StreamBuilder<List<StickerPackRecord>>(
      stream: packsStream,
      builder: (context, packSnapshot) => StreamBuilder<List<SavedSticker>>(
        stream: widget.stickers,
        builder: (context, stickerSnapshot) {
          final packs = packSnapshot.data ?? const <StickerPackRecord>[];
          final saved = stickerSnapshot.data ?? const <SavedSticker>[];
          final maxIndex = packs.length;
          final selected = _packIndex.clamp(0, maxIndex);
          final desktop = AppLayout.of(context) == AppLayout.desktop;
          final grid = selected == 0
              ? _savedGrid(context, saved)
              : _packGrid(context, packs[selected - 1]);
          final strip = _PackStrip(
            packs: packs,
            selected: selected,
            desktop: desktop,
            onSelect: (index) => setState(() => _packIndex = index),
            onAddAction: _hasAddActions ? _pickAddAction : null,
            onPackMenu: _showPackMenu,
          );
          if (desktop) {
            return Column(
              children: [
                Expanded(child: grid),
                Divider(
                  height: 1,
                  thickness: 1,
                  color: Theme.of(context).dividerColor.withValues(alpha: 0.35),
                ),
                strip,
              ],
            );
          }
          return Column(
            children: [
              strip,
              Expanded(child: grid),
            ],
          );
        },
      ),
    );
  }

  bool get _hasAddActions =>
      widget.onImportPack != null || widget.onPublishSaved != null;

  Future<void> _pickAddAction() async {
    final l10n = context.l10n;
    final action = await showAdaptiveForm<_AddPackAction>(
      context: context,
      builder: (context) => AdaptiveDialog(
        title: Text(l10n.stickerAddPack),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.onImportPack != null)
              ListTile(
                leading: const Icon(Icons.link),
                title: Text(l10n.stickerImportPack),
                onTap: () =>
                    Navigator.of(context).pop(_AddPackAction.importLink),
              ),
            if (widget.onPublishSaved != null)
              ListTile(
                leading: const Icon(Icons.cloud_upload_outlined),
                title: Text(l10n.stickerPackPublishSaved),
                onTap: () =>
                    Navigator.of(context).pop(_AddPackAction.publishSaved),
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
      case _AddPackAction.publishSaved:
        widget.onPublishSaved?.call();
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

  Widget _savedGrid(BuildContext context, List<SavedSticker> rows) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l10n = context.l10n;
    final desktop = AppLayout.of(context) == AppLayout.desktop;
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
          itemCount: rows.length + 1,
          itemBuilder: (context, index) {
            if (index == rows.length) {
              return Material(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(12),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: widget.onAdd,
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
              borderRadius: BorderRadius.circular(12),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => widget.onSend(sticker),
                onLongPress: () => _confirmDelete(sticker),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Image.memory(
                    sticker.image,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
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
      },
    );
  }

  Widget _packGrid(BuildContext context, StickerPackRecord record) {
    final desktop = AppLayout.of(context) == AppLayout.desktop;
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
          itemCount: record.pack.items.length,
          itemBuilder: (context, index) {
            final item = record.pack.items[index];
            return _PackStickerTile(
              key: ValueKey((record.uri, item.id, index)),
              record: record,
              item: item,
              load: widget.onLoadPackItem,
              onSend: widget.onSendPackItem,
            );
          },
        );
      },
    );
  }
}

class _PackStickerTile extends StatefulWidget {
  const _PackStickerTile({
    super.key,
    required this.record,
    required this.item,
    required this.load,
    required this.onSend,
  });

  final StickerPackRecord record;
  final StickerItem item;
  final Future<Uint8List?> Function(StickerPackRecord, StickerItem)? load;
  final void Function(StickerPackRecord, StickerItem)? onSend;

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
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.record.uri != widget.record.uri ||
        oldWidget.load != widget.load) {
      _bytes = _load();
    }
  }

  Future<Uint8List?> _load() async {
    final load = widget.load;
    if (load == null) return null;
    try {
      return await load(widget.record, widget.item);
    } catch (_) {
      return null;
    }
  }

  void _retry() {
    setState(() => _bytes = _load());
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
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onSend == null
              ? null
              : () => widget.onSend!(widget.record, widget.item),
          onLongPress: _retry,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: FutureBuilder<Uint8List?>(
              future: _bytes,
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes != null && bytes.isNotEmpty) {
                  return Image.memory(
                    bytes,
                    fit: BoxFit.contain,
                    gaplessPlayback: true,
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
    required this.desktop,
    required this.onSelect,
    required this.onAddAction,
    required this.onPackMenu,
  });

  final List<StickerPackRecord> packs;
  final int selected;
  final bool desktop;
  final ValueChanged<int> onSelect;
  final VoidCallback? onAddAction;
  final void Function(StickerPackRecord, RelativeRect) onPackMenu;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: desktop ? 46 : 42,
      child: Row(
        children: [
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              children: [
                _PackTab(
                  label: l10n.stickerLocalPack,
                  icon: Icons.bookmarks_outlined,
                  selected: selected == 0,
                  onTap: () => onSelect(0),
                ),
                for (var i = 0; i < packs.length; i++)
                  _PackTab(
                    label: packs[i].pack.name.trim().isEmpty
                        ? l10n.stickerPackUnknownName
                        : packs[i].pack.name.trim(),
                    icon: packs[i].imported
                        ? Icons.emoji_emotions_outlined
                        : Icons.verified_outlined,
                    selected: selected == i + 1,
                    onTap: () => onSelect(i + 1),
                    onMenu: (position) => onPackMenu(packs[i], position),
                  ),
              ],
            ),
          ),
          if (onAddAction != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: IconButton(
                visualDensity: VisualDensity.compact,
                constraints: const BoxConstraints(minWidth: 40, minHeight: 40),
                tooltip: l10n.stickerAddPack,
                icon: Icon(Icons.add, color: scheme.onSurfaceVariant),
                onPressed: onAddAction,
              ),
            ),
        ],
      ),
    );
  }
}

class _PackTab extends StatelessWidget {
  const _PackTab({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
    this.onMenu,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;
  final void Function(RelativeRect)? onMenu;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shape = StadiumBorder(
      side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
    );
    final child = Material(
      color: selected ? scheme.secondaryContainer : scheme.surfaceContainerHigh,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        customBorder: shape,
        onTap: onTap,
        onLongPress: onMenu == null ? null : () => _openFrom(context),
        onSecondaryTapUp: onMenu == null
            ? null
            : (details) => _openAt(context, details.globalPosition),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: selected
                    ? scheme.onSecondaryContainer
                    : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 5),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 120),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: selected
                        ? scheme.onSecondaryContainer
                        : scheme.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: Tooltip(message: label, child: child),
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

class _Tab extends StatelessWidget {
  const _Tab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            label,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              color: selected ? scheme.primary : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}
