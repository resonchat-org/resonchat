// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/media/wallpaper_image.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/chat/appearance/appearance.dart';
import 'package:resonchat/ui_features/chat/appearance/chat_wallpaper.dart';
import 'package:resonchat/ui_features/chat/appearance/wallpaper_preferences.dart';
import 'package:resonchat/ui_features/chat/media/mobile_photo_crop.dart';
import 'package:resonchat/ui_features/chat/media/photo_editor.dart';
import 'package:resonchat/ui_features/chat/media/photo_transform.dart';
import 'package:resonchat/ui_features/settings/mobile_wallpaper_preview.dart';
import 'package:resonchat/ui_features/settings/wallpaper_preview.dart';
import 'package:resonchat/ui_features/settings/wallpaper_viewport.dart';

class WallpaperSetting extends ConsumerWidget {
  const WallpaperSetting({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final value = ref.watch(globalWallpaperProvider);
    return ListTile(
      leading: const Icon(Icons.wallpaper_outlined),
      title: Text(l.appearanceBackground),
      subtitle: Text(value.hasError ? l.operationFailed : l.wallpaperSummary),
      trailing: const Icon(Icons.chevron_right),
      onTap: value.isLoading
          ? null
          : () {
              if (value.hasError) {
                ref.invalidate(globalWallpaperProvider);
                return;
              }
              final initial = value.value ?? const ChatAppearance();
              AppNavigator.of(context).openTaskForResult<void>(
                DesktopTask.wallpaper,
                (_) => _WallpaperEditor(initial),
              );
            },
    );
  }
}

class _WallpaperEditor extends ConsumerStatefulWidget {
  const _WallpaperEditor(this.initial);
  final ChatAppearance initial;

  @override
  ConsumerState<_WallpaperEditor> createState() => _WallpaperEditorState();
}

class _WallpaperEditorState extends ConsumerState<_WallpaperEditor> {
  late bool _usePhoto = widget.initial.wallpaper == Wallpaper.custom;
  late double _blur = widget.initial.blur;
  late WallpaperFilter _filter = widget.initial.filter;
  late double _strength = widget.initial.strength;
  late final _crop = ValueNotifier(widget.initial.crop);
  final _previewScroll = ScrollController();
  late PhotoTransform _transform = widget.initial.transform;
  late int? _slot = widget.initial.imageSlot;
  WallpaperImage? _replacement;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _previewScroll.dispose();
    _crop.dispose();
    super.dispose();
  }

  // The picker and crop button can be below the canvas in a narrow window.
  void _revealPreview() {
    if (_previewScroll.hasClients) _previewScroll.jumpTo(0);
  }

  ChatAppearance _draft({Rect? crop}) => ChatAppearance(
    wallpaper: _usePhoto ? Wallpaper.custom : Wallpaper.none,
    blur: _blur,
    filter: _filter,
    strength: _strength,
    crop: crop ?? _crop.value,
    transform: _transform,
    imageSlot: _slot,
  );

  Future<void> _run(String failure, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _error = null;
      _busy = true;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = failure);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _choose() => _run(context.l10n.wallpaperInvalidPhoto, () async {
    final picked = await FilePicker.pickFile(type: FileType.image);
    if (picked == null || !mounted) return;
    final length = picked.lengthSync();
    if (length != null && length > kBackgroundMaxBytes) {
      throw const FormatException();
    }
    final image = await WallpaperImage.read(picked.readAsByteStream());
    if (!mounted) return;
    setState(() {
      _replacement = image;
      _slot = widget.initial.replacementSlot;
      _usePhoto = true;
      _crop.value = ChatAppearance.fullImage;
      _transform = const PhotoTransform();
    });
    _revealPreview();
  });

  Future<void> _save() => _run(context.l10n.operationFailed, () async {
    await ref
        .read(globalWallpaperProvider.notifier)
        .save(_draft(), replacement: _replacement);
    _finish();
  });

  void _finish() {
    if (mounted && ModalRoute.isCurrentOf(context) == true) {
      DesktopWindows.finish(context);
    }
  }

  void _removeImage() {
    _error = null;
    _slot = null;
    _replacement = null;
    _crop.value = ChatAppearance.fullImage;
    _transform = const PhotoTransform();
    _usePhoto = false;
  }

  void _reset() => setState(() {
    // Reset edits, not the original photo. Only explicit removal deletes it.
    const defaults = ChatAppearance();
    _replacement = null;
    _slot = widget.initial.imageSlot;
    _crop.value = defaults.crop;
    _transform = defaults.transform;
    _usePhoto = false;
    _blur = defaults.blur;
    _filter = defaults.filter;
    _strength = defaults.strength;
    _error = null;
  });

  Widget _blurControl(AppLocalizations l) => _Adjustment(
    label: l.wallpaperBlur,
    value: _blur,
    max: ChatAppearance.maxBlur,
    onChanged: (v) => setState(() => _blur = v),
  );

  List<Widget> _filterControls(AppLocalizations l) => [
    Text(l.wallpaperFilter, style: Theme.of(context).textTheme.titleSmall),
    const SizedBox(height: 4),
    Wrap(
      spacing: 8,
      runSpacing: AppLayout.isDesktop ? 4 : 0,
      children: [
        for (final (choice, label) in [
          (WallpaperFilter.none, l.wallpaperOriginal),
          (WallpaperFilter.grayscale, l.wallpaperGray),
          (WallpaperFilter.warm, l.wallpaperWarm),
          (WallpaperFilter.cool, l.wallpaperCool),
          (WallpaperFilter.theme, l.wallpaperTheme),
        ])
          ChoiceChip(
            label: Text(label),
            selected: choice == _filter,
            onSelected: (_) => setState(() => _filter = choice),
          ),
      ],
    ),
    if (_filter != WallpaperFilter.none)
      _Adjustment(
        label: l.wallpaperStrength,
        value: _strength * 100,
        max: 100,
        onChanged: (v) => setState(() => _strength = v / 100),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final l = context.l10n;
    final key = _draft().imageKey;
    final saved = key != null && _replacement == null
        ? ref.watch(wallpaperBytesProvider(key))
        : null;
    final bytes = _replacement?.bytes ?? saved?.value;
    final loading = saved?.isLoading == true;
    final error =
        _error ??
        (key != null && bytes == null && !loading
            ? l.customBackgroundFailed
            : null);
    Widget surface(Rect crop) => WallpaperSurface(
      appearance: _draft(crop: crop),
      bytes: bytes,
      base: scheme.surface,
      accent: scheme.primary,
    );
    Widget cropPreview(Rect crop) => ClipRRect(
      borderRadius: BorderRadius.circular(AppDimens.menuRadius),
      child: surface(crop),
    );
    Future<void> cropPhoto() async {
      if (bytes == null) return;
      final image = wallpaperPhoto(bytes);
      if (!AppLayout.isDesktop) {
        final edit = await Navigator.of(context).push(
          AppPageRoute<PhotoCropResult>(
            builder: (_) => MobilePhotoCrop(
              image: image,
              initial: (crop: _crop.value, transform: _transform),
            ),
          ),
        );
        if (edit != null && mounted) {
          setState(() {
            _transform = edit.transform;
            _crop.value = edit.crop;
          });
        }
        return;
      }
      final next = await showPhotoCropSelection(
        context,
        image,
        _crop.value,
        transform: _transform,
        preview: cropPreview,
      );
      if (next != null && mounted) {
        setState(() => _crop.value = next);
        _revealPreview();
      }
    }

    final canSave = !_busy && (!_usePhoto || bytes != null);
    if (!AppLayout.isDesktop) {
      final photo = _usePhoto ? bytes : null;
      return AbsorbPointer(
        absorbing: _busy,
        child: MobileWallpaperPreview(
          busy: _busy || loading,
          error: error,
          background: photo == null
              ? surface(_crop.value)
              : WallpaperViewport(
                  bytes: photo,
                  crop: _crop,
                  transform: _transform,
                  preview: surface,
                ),
          onCrop: photo == null ? null : cropPhoto,
          onApply: canSave ? _save : null,
          menu: [
            if (_slot != null) ...[
              if (_usePhoto) ...[
                AppMenuEntry(
                  label: l.wallpaperReplace,
                  icon: Icons.add_photo_alternate_outlined,
                  value: _choose,
                ),
                AppMenuEntry(
                  label: l.wallpaperPlain,
                  icon: Icons.format_color_fill,
                  value: () => setState(() => _usePhoto = false),
                ),
              ],
              AppMenuEntry(
                label: l.reset,
                icon: Icons.restart_alt,
                value: _reset,
              ),
              AppMenuEntry(
                label: l.deleteBackground,
                icon: Icons.delete_outline,
                danger: true,
                value: () => setState(_removeImage),
              ),
            ],
          ],
          tools: photo == null
              ? Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  children: [
                    if (bytes != null)
                      FilledButton.tonalIcon(
                        onPressed: () => setState(() => _usePhoto = true),
                        icon: const Icon(Icons.wallpaper_outlined),
                        label: Text(l.wallpaperCustom),
                      ),
                    FilledButton.tonalIcon(
                      onPressed: _choose,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: Text(
                        _slot == null ? l.wallpaperPhoto : l.wallpaperReplace,
                      ),
                    ),
                  ],
                )
              : WallpaperTools(
                  blur: _blurControl(l),
                  filter: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _filterControls(l),
                  ),
                ),
        ),
      );
    }

    final controls = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        FilledButton.tonalIcon(
          onPressed: _choose,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text(_slot == null ? l.wallpaperPhoto : l.wallpaperReplace),
        ),
        const SizedBox(height: 8),
        if (error != null)
          Semantics(
            liveRegion: true,
            child: Text(
              error,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error),
            ),
          )
        else if (_slot == null)
          Text(
            l.wallpaperSummary,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        if (_slot != null)
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              ChoiceChip(
                label: Text(l.wallpaperPlain),
                selected: !_usePhoto,
                onSelected: (_) => setState(() => _usePhoto = false),
              ),
              ChoiceChip(
                label: Text(l.wallpaperCustom),
                selected: _usePhoto,
                onSelected: bytes == null
                    ? null
                    : (_) => setState(() => _usePhoto = true),
              ),
            ],
          ),
        if (_slot != null || widget.initial.imageSlot != null)
          Wrap(
            spacing: 4,
            children: [
              if (bytes != null && _usePhoto)
                TextButton.icon(
                  icon: const Icon(Icons.crop),
                  label: Text(l.photoCrop),
                  onPressed: cropPhoto,
                ),
              TextButton.icon(
                icon: const Icon(Icons.restart_alt),
                label: Text(l.reset),
                onPressed: _reset,
              ),
              if (_slot != null)
                IconButton(
                  tooltip: l.deleteBackground,
                  onPressed: () => setState(_removeImage),
                  icon: const Icon(Icons.delete_outline),
                ),
            ],
          ),
        if (_usePhoto && bytes != null) ...[
          const SizedBox(height: 8),
          _blurControl(l),
          ..._filterControls(l),
        ],
      ],
    );
    final editor = AdaptiveDialog(
      scrollable: false,
      content: AbsorbPointer(
        absorbing: _busy,
        child: DesktopWallpaperPreview(
          background: surface(_crop.value),
          controls: ChipTheme(
            data: ChipTheme.of(context).copyWith(showCheckmark: true),
            child: controls,
          ),
          controller: _previewScroll,
          busy: _busy || loading,
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : _finish, child: Text(l.cancel)),
        FilledButton(
          onPressed: canSave ? _save : null,
          child: Text(l.wallpaperApply),
        ),
      ],
    );
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): _finish},
      child: Focus(
        autofocus: true,
        child: ExpressiveScaffold(
          standalone: true,
          title: l.wallpaperPreview,
          body: editor,
        ),
      ),
    );
  }
}

class _Adjustment extends StatelessWidget {
  const _Adjustment({
    required this.label,
    required this.value,
    required this.max,
    required this.onChanged,
  });
  final String label;
  final double value, max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final reading = '${value.round()}${max == 100 ? '%' : ''}';
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: Theme.of(context).textTheme.titleSmall),
            ),
            Text(reading),
          ],
        ),
        Semantics(
          label: label,
          child: Slider(
            value: value,
            max: max,
            divisions: max.toInt(),
            label: reading,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
