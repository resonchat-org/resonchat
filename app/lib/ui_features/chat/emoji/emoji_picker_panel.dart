// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared emoji palette for reactions and the composer.

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/recent_emoji.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/emoji/emoji_data.dart';

/// Kaomoji for the composer only — not offered as reactions.
const List<String> _classic = [
  '(＾▽＾)',
  '(｡♥‿♥｡)',
  '(╯°□°)╯︵ ┻━┻',
  '(づ｡◕‿‿◕｡)づ',
  '¯\\_(ツ)_/¯',
  '(；′⌒`)',
  '(ノಠ益ಠ)ノ',
  '(✿◠‿◠)',
  '(｡•́︿•̀｡)',
  '(￣▽￣)',
  '(*^▽^*)',
  '(๑•̀ㅂ•́)و✧',
  '(´･ω･`)',
  '(≧▽≦)',
  '(T_T)',
  '(￣ω￣)',
  '╮(╯▽╰)╭',
  '(｡･ω･｡)',
  '(ง •_•)ง',
  '(￣ヘ￣)',
];

/// Shared content and bottom navigation for emoji, kaomoji and stickers.
class PickerWorkspace extends StatelessWidget {
  const PickerWorkspace({super.key, required this.child, this.footer});
  final Widget child;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: child),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: SizedBox(
              height: kMinInteractiveDimension,
              width: double.infinity,
              child: footer,
            ),
          ),
      ],
    );
  }
}

class EmojiPickerPanel extends StatefulWidget {
  const EmojiPickerPanel({super.key, required this.onPick, this.leading})
    : history = RecentEmoji.emoji;

  const EmojiPickerPanel.kaomoji({super.key, required this.onPick})
    : history = RecentEmoji.kaomoji,
      leading = null;

  final ValueChanged<String> onPick;
  final RecentEmoji history;
  final Widget? leading;

  @override
  State<EmojiPickerPanel> createState() => _EmojiPickerPanelState();
}

typedef _Section = ({String title, IconData? icon, List<String> items});

class _EmojiPickerPanelState extends State<EmojiPickerPanel>
    with SingleTickerProviderStateMixin {
  bool get _faces => widget.history == RecentEmoji.kaomoji;
  final _recent = <String>[];
  List<String>? _visibleRecent;
  TabController? _tabs;
  final _scrolls = <int, ScrollController>{};
  String? _query;

  static final _facesByGroup = [
    _classic,
    for (final group in KaomojiCategory.values)
      kaomojiGroups[group]!.where((item) => !_classic.contains(item)).toList(),
  ];
  static final _emojiByGroup = [
    for (final category in EmojiCategory.values)
      if (category != EmojiCategory.people)
        [
          for (final entry in emojiIn(category)) entry.emoji,
          if (category == EmojiCategory.smileys)
            for (final entry in emojiIn(EmojiCategory.people)) entry.emoji,
        ],
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final saved = await widget.history.load();
    if (!mounted) return;
    final groups = _faces ? _facesByGroup : _emojiByGroup;
    _recent.addAll(
      saved.where(
        (v) => _faces
            ? groups.any((items) => items.contains(v))
            : emojiByGlyph.containsKey(v),
      ),
    );
    setState(() {
      _tabs = TabController(
        animationDuration: tabSwitchDuration(context),
        length: groups.length + 1,
        initialIndex: _recent.isEmpty ? 1 : 0,
        vsync: this,
      )..addListener(_updateTab);
    });
  }

  void _updateTab() => setState(() {
    if (_tabs!.index != 0) _visibleRecent = null;
  });

  @override
  void dispose() {
    for (final scroll in _scrolls.values) {
      scroll.dispose();
    }
    _tabs?.dispose();
    super.dispose();
  }

  void _pick(String glyph) {
    // Leave the visible recent grid in place for repeated taps.
    setState(() {
      if (_tabs!.index == 0 && _query == null) {
        _visibleRecent ??= List.of(_recent);
      }
      _recent.remove(glyph);
      _recent.insert(0, glyph);
      if (_recent.length > widget.history.limit) _recent.removeLast();
    });
    unawaited(widget.history.remember(glyph));
    widget.onPick(glyph);
  }

  List<_Section> _sections(AppLocalizations l) {
    final recent = (
      title: l.recentlyUsed,
      icon: Icons.history,
      items: _visibleRecent ?? _recent,
    );
    if (_faces) {
      final labels = [
        l.kaomojiClassic,
        l.kaomojiHappy,
        l.kaomojiCute,
        l.kaomojiLove,
        l.kaomojiAnimals,
        l.kaomojiSurprise,
        l.kaomojiCheer,
        l.kaomojiSad,
        l.kaomojiAngry,
        l.kaomojiSleep,
        l.kaomojiFood,
        l.kaomojiOther,
      ];
      return [
        recent,
        for (final (i, title) in labels.indexed)
          (title: title, icon: null, items: _facesByGroup[i]),
      ];
    }
    final labels = [
      (l.emojiCategorySmileysPeople, Icons.emoji_emotions_outlined),
      (l.emojiCategoryAnimals, Icons.pets),
      (l.emojiCategoryFood, Icons.restaurant),
      (l.emojiCategoryActivity, Icons.sports_soccer),
      (l.emojiCategoryTravel, Icons.flight),
      (l.emojiCategoryObjects, Icons.lightbulb_outline),
      (l.emojiCategorySymbols, Icons.tag),
      (l.emojiCategoryFlags, Icons.flag_outlined),
    ];
    return [
      recent,
      for (final (i, pair) in labels.indexed)
        (title: pair.$1, icon: pair.$2, items: _emojiByGroup[i]),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final tabs = _tabs;
    if (tabs == null) return const SizedBox.expand();
    final l = context.l10n;
    final sections = _sections(l);
    final searching = _query != null;
    final results = searching && _query!.trim().isNotEmpty
        ? searchEmoji(
            _query!,
            locale: l.localeName,
          ).map((e) => e.emoji).toList()
        : null;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final bar = LayoutBuilder(
      builder: (context, constraints) {
        final scrollable =
            constraints.maxWidth < sections.length * kMinInteractiveDimension;
        return TabBar(
          controller: tabs,
          isScrollable: scrollable,
          tabAlignment: scrollable ? TabAlignment.start : TabAlignment.fill,
          dividerHeight: 0,
          indicator: BoxDecoration(
            color: colors.primary,
            borderRadius: BorderRadius.circular(AppDimens.inputRadius),
          ),
          indicatorPadding: const EdgeInsets.symmetric(
            horizontal: 2,
            vertical: 4,
          ),
          splashBorderRadius: BorderRadius.circular(AppDimens.inputRadius),
          labelColor: colors.onPrimary,
          unselectedLabelColor: colors.onSurfaceVariant,
          labelStyle: theme.textTheme.labelLarge,
          labelPadding: EdgeInsets.symmetric(
            horizontal: _faces && scrollable ? 12 : 0,
          ),
          indicatorSize: TabBarIndicatorSize.tab,
          tabs: [
            for (final section in sections)
              Tooltip(
                message: section.title,
                child: Tab(
                  height: kMinInteractiveDimension,
                  child: _faces
                      ? Text(
                          section.title,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        )
                      : SizedBox(
                          width: kMinInteractiveDimension,
                          child: Icon(
                            section.icon,
                            size: 20,
                            semanticLabel: section.title,
                          ),
                        ),
                ),
              ),
          ],
        );
      },
    );
    return PickerWorkspace(
      footer: results == null ? bar : null,
      child: Column(
        children: [
          if (!_faces)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: SizedBox(
                height: 40,
                child: Row(
                  children: [
                    if (widget.leading != null) widget.leading!,
                    const SizedBox(width: 4),
                    Expanded(
                      child: searching
                          ? TextField(
                              autofocus: true,
                              decoration: InputDecoration(
                                isDense: true,
                                filled: true,
                                fillColor: colors.surfaceContainerHighest,
                                hintText: l.emojiSearch,
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppDimens.inputRadius,
                                  ),
                                  borderSide: BorderSide.none,
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppDimens.inputRadius,
                                  ),
                                  borderSide: BorderSide.none,
                                ),
                                focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(
                                    AppDimens.inputRadius,
                                  ),
                                  borderSide: BorderSide(color: colors.primary),
                                ),
                              ),
                              onChanged: (q) => setState(() => _query = q),
                            )
                          : Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: 8,
                              ),
                              child: Text(
                                sections[tabs.index].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleSmall,
                              ),
                            ),
                    ),
                    IconButton(
                      icon: Icon(searching ? Icons.close : Icons.search),
                      tooltip: searching ? l.close : l.emojiSearch,
                      onPressed: () =>
                          setState(() => _query = searching ? null : ''),
                    ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: results != null
                ? results.isEmpty
                      ? Center(child: Text(l.emojiNoMatches))
                      : _grid(results)
                : TabBarView(
                    controller: tabs,
                    children: [
                      for (final (index, section) in sections.indexed)
                        section.items.isEmpty
                            ? Center(child: Text(l.recentEmojiEmpty))
                            : _grid(section.items, index),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _grid(List<String> items, [int page = -1]) {
    final scroll = _scrolls.putIfAbsent(page, ScrollController.new);
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = ((constraints.maxWidth - 12) / (_faces ? 176 : 48))
            .round()
            .clamp(1, 32);
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: Scrollbar(
            controller: scroll,
            thumbVisibility: true,
            thickness: 3,
            child: GridView.builder(
              controller: scroll,
              padding: const EdgeInsets.all(6),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: 46,
                crossAxisSpacing: _faces ? 6 : 0,
                mainAxisSpacing: _faces ? 6 : 0,
              ),
              itemCount: items.length,
              itemBuilder: (context, index) => _tile(context, items[index]),
            ),
          ),
        );
      },
    );
  }

  Widget _tile(BuildContext context, String glyph) {
    if (_faces) {
      final colors = Theme.of(context).colorScheme;
      return Material(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppDimens.controlRadius),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _pick(glyph),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                glyph,
                maxLines: 1,
                style: Theme.of(context).textTheme.bodyLarge
                    ?.copyWith(color: colors.onSurface),
              ),
            ),
          ),
        ),
      );
    }
    final entry = emojiByGlyph[glyph]!;
    final options = entry.variants.isNotEmpty;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppDimens.controlRadius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppDimens.controlRadius),
        onTap: () => _pick(glyph),
        onLongPress: options ? () => _chooseVariant(context, entry) : null,
        child: Stack(
          alignment: Alignment.center,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                glyph,
                style: emojiTextStyle(fontSize: 30),
                semanticsLabel: glyph != entry.emoji
                    ? glyph
                    : entry.localizedName(context.l10n.localeName),
              ),
            ),
            if (options)
              Positioned(
                right: 0,
                bottom: 0,
                child: Icon(
                  Icons.arrow_drop_down,
                  size: 14,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _chooseVariant(BuildContext anchor, EmojiEntry entry) async {
    final glyph = await pickGrid<String>(
      context: anchor,
      title: anchor.l10n.emojiSkinTone,
      builder: (ctx) => Wrap(
        alignment: WrapAlignment.center,
        children: [
          for (final variant in [entry.emoji, ...entry.variants])
            InkWell(
              onTap: () => Navigator.pop(ctx, variant),
              child: SizedBox.square(
                dimension: 48,
                child: Center(
                  child: Text(variant, style: emojiTextStyle(fontSize: 28)),
                ),
              ),
            ),
        ],
      ),
    );
    if (mounted && glyph != null) _pick(glyph);
  }
}
