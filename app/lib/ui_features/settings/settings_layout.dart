// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/overlays/context_menu.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/widgets/list_search_field.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';

enum SettingsId {
  appearance,
  messages,
  notifications,
  privacyAndSecurity,
  storage,
  network,
  migration,
  developer,
  about,
}

/// A short category is flat. A grouped category owns only titled sections,
/// so a control cannot sit outside a group or introduce another route.
class SettingsCategory {
  const SettingsCategory({
    required this.id,
    required this.icon,
    required this.title,
    required this.summary,
    required this.keywords,
    required Widget this.content,
    this.keepAlive = false,
  }) : sections = const [];

  const SettingsCategory.grouped({
    required this.id,
    required this.icon,
    required this.title,
    required this.summary,
    required this.sections,
  }) : assert(sections.length > 1),
       content = null,
       keywords = const [],
       keepAlive = false;

  final SettingsId id;
  final IconData icon;
  final String title, summary;
  final List<String> keywords;
  final Widget? content;
  final List<SettingsSection> sections;
  final bool keepAlive;
}

class SettingsSection {
  const SettingsSection(this.title, this.keywords, this.content);
  final String title;
  final List<String> keywords;
  final Widget content;
}

class SettingsLayout extends StatefulWidget {
  const SettingsLayout({super.key, required this.categories});
  final List<SettingsCategory> categories;

  @override
  State<SettingsLayout> createState() => _SettingsLayoutState();
}

class _SettingsLayoutState extends State<SettingsLayout>
    with SingleTickerProviderStateMixin {
  // Keep each page's controls mounted when it moves between layouts.
  final _pageKeys = <SettingsId?, GlobalKey>{};
  final _search = TextEditingController();
  final _focus = FocusNode(skipTraversal: true);
  SettingsId? _selection;
  SettingsId? _previous;
  late final _transition = AnimationController(
    vsync: this,
    duration: kPageTransitionDuration,
    reverseDuration: kPageReverseTransitionDuration,
  );

  @override
  void dispose() {
    _transition.dispose();
    _search.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppLayout.of(context).split ||
        MediaQuery.disableAnimationsOf(context)) {
      _transition.stop();
      _previous = null;
    }
  }

  final _headings = <(SettingsId, int), GlobalKey>{};
  GlobalKey? _destination;

  void _open(SettingsCategory page, [int? section]) {
    _select(page.id);
    if (section == null) return;
    _destination = _heading(page.id, section);
    _revealSection();
  }

  GlobalKey _heading(SettingsId id, int index) =>
      _headings.putIfAbsent((id, index), GlobalKey.new);

  void _revealSection() {
    final target = _destination;
    if (target == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || target != _destination) return;
      final context = target.currentContext;
      if (context != null) Scrollable.ensureVisible(context);
    });
  }

  void _select(SettingsId? next, {bool back = false}) {
    _destination = null;
    _focus.requestFocus();
    if (next == _selection) return;
    final animate =
        !AppLayout.of(context).split &&
        !MediaQuery.disableAnimationsOf(context);
    final returning = _transition.isAnimating && _previous == next;
    setState(() {
      _previous = animate ? _selection : null;
      _selection = next;
    });
    if (!animate) {
      _transition.stop();
      return;
    }
    final motion = back
        ? _transition.reverse(from: returning ? null : 1)
        : _transition.forward(from: returning ? null : 0);
    motion.then((_) {
      if (mounted) setState(() => _previous = null);
    });
  }

  void _clearSearch() {
    _search.clear();
    _focus.requestFocus();
  }

  Widget _content(SettingsCategory page, {bool visible = true}) => KeyedSubtree(
    key: _pageKeys.putIfAbsent(page.id, GlobalKey.new),
    child: NotificationListener<ScrollMetricsNotification>(
      // Asynchronously loaded controls can move a later search result.
      onNotification: (_) {
        if (visible && page.id == _selection) _revealSection();
        return false;
      },
      child: NotificationListener<UserScrollNotification>(
        onNotification: (_) {
          _destination = null;
          return false;
        },
        child: SectionPane(
          key: PageStorageKey(page.id),
          active: visible,
          children: [
            ?page.content,
            for (final (index, section) in page.sections.indexed) ...[
              ExpressiveSectionLabel(
                section.title,
                key: _heading(page.id, index),
              ),
              ExpressiveGroup(children: [section.content]),
            ],
          ],
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final split = AppLayout.of(context).split;
    final categories = widget.categories;
    final active =
        categories.where((page) => page.id == _selection).firstOrNull ??
        (split ? categories.first : null);
    final directory = KeyedSubtree(
      key: _pageKeys.putIfAbsent(null, GlobalKey.new),
      child: _SettingsDirectory(
        categories: categories,
        selected: active?.id,
        controller: _search,
        split: split,
        onOpen: _open,
      ),
    );
    final canGoUp = !split && active != null;
    void goUp() => _select(null, back: true);
    final inWindow = DesktopWindows.containsTask(context);
    final previous = _transition.isAnimating
        ? categories.where((page) => page.id == _previous).firstOrNull
        : null;
    final moving = _transition.isAnimating && previous != active;
    final popping = _transition.status == AnimationStatus.reverse;

    Widget screen(SettingsCategory? page) {
      final current = page == active;
      final child = Scaffold(
        appBar: page == null
            ? null
            : AppBar(
                primary: !split,
                automaticallyImplyLeading: false,
                leading: !split ? BackButton(onPressed: goUp) : null,
                title: Text(page.title),
              ),
        body: page == null ? directory : _content(page),
      );
      if (!moving) return child;
      // On a pop the outgoing screen is on top and its animation runs backwards.
      final top = current != popping;
      return IgnorePointer(
        key: ValueKey(page?.id),
        ignoring: !current,
        child: ExcludeFocus(
          excluding: !current,
          child: const AppPageTransitionsBuilder().buildPageTransition(
            context,
            top ? _transition : kAlwaysCompleteAnimation,
            top ? kAlwaysDismissedAnimation : _transition,
            child,
          ),
        ),
      );
    }

    final panes = Stack(
      fit: StackFit.expand,
      children: [
        for (final page in categories)
          if (page.keepAlive && page != active && page != previous)
            Material(
              type: MaterialType.transparency,
              child: _content(page, visible: false),
            ),
        if (moving && !popping) screen(previous),
        screen(active),
        if (moving && popping) screen(previous),
      ],
    );
    final body = split
        ? TwoColumnLayout(
            listWidth: 280,
            list: Column(
              children: [
                if (!inWindow)
                  AppBar(
                    primary: false,
                    backgroundColor: listTrayColorOf(context),
                    title: Text(context.l10n.settings),
                    leading: const BackButton(),
                  ),
                Expanded(child: directory),
              ],
            ),
            detail: panes,
          )
        : panes;

    return ValueListenableBuilder(
      valueListenable: _search,
      child: SafeArea(top: split, child: body),
      builder: (context, value, child) {
        final back = canGoUp
            ? goUp
            : value.text.isNotEmpty
            ? _clearSearch
            : null;
        return PopScope(
          canPop: back == null,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) back?.call();
          },
          child: CallbackShortcuts(
            bindings: {const SingleActivator(LogicalKeyboardKey.escape): ?back},
            child: Focus(focusNode: _focus, autofocus: true, child: child!),
          ),
        );
      },
    );
  }
}

typedef _Match = ({
  SettingsCategory page,
  int? section,
  String title,
  String subtitle,
});

class _SettingsDirectory extends StatelessWidget {
  const _SettingsDirectory({
    required this.categories,
    required this.selected,
    required this.controller,
    required this.split,
    required this.onOpen,
  });

  final List<SettingsCategory> categories;
  final SettingsId? selected;
  final TextEditingController controller;
  final bool split;
  final void Function(SettingsCategory, [int?]) onOpen;

  List<_Match> _matches(String query) {
    bool matches(String text) => text.toLowerCase().contains(query);
    final results = <_Match>[];
    final summaries = <_Match>[];
    for (final page in categories) {
      final category = (
        page: page,
        section: null,
        title: page.title,
        subtitle: page.summary,
      );
      if (matches(page.title)) {
        results.add(category);
        continue;
      }
      if (matches(page.summary)) summaries.add(category);
      for (final title in page.keywords.where(matches)) {
        results.add((
          page: page,
          section: null,
          title: title,
          subtitle: page.title,
        ));
      }
      for (final (index, section) in page.sections.indexed) {
        if (matches(section.title)) {
          results.add((
            page: page,
            section: index,
            title: section.title,
            subtitle: page.title,
          ));
          continue;
        }
        for (final title in section.keywords.where(matches)) {
          results.add((
            page: page,
            section: index,
            title: title,
            subtitle: '${page.title} › ${section.title}',
          ));
        }
      }
    }
    return results.isEmpty ? summaries : results;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final l = context.l10n;
    final desktop = AppLayout.isDesktop;
    const inset = EdgeInsets.symmetric(horizontal: 8, vertical: 2);
    Widget row(ListTile tile) => Material(
      type: MaterialType.transparency,
      child: desktop ? Padding(padding: inset, child: tile) : tile,
    );

    final directory = CustomScrollView(
      key: const PageStorageKey('settings-directory'),
      primary: false,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      slivers: [
        if (!split)
          SliverAppBar.large(
            title: Text(l.settings),
            pinned: true,
            leading: DesktopWindows.containsTask(context)
                ? null
                : const BackButton(),
          ),
        PinnedHeaderSliver(
          child: Material(
            color: split ? listTrayColorOf(context) : colors.surface,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: ListSearchField(
                controller: controller,
                hint: l.searchSettings,
              ),
            ),
          ),
        ),
        ValueListenableBuilder(
          valueListenable: controller,
          builder: (context, value, _) {
            final query = value.text.trim().toLowerCase();
            if (query.isNotEmpty) {
              final results = _matches(query);
              if (results.isEmpty) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(l.noSettingsFound, textAlign: TextAlign.center),
                  ),
                );
              }
              return SliverList.builder(
                itemCount: results.length,
                itemBuilder: (_, index) {
                  final hit = results[index];
                  return row(
                    ListTile(
                      leading: Icon(hit.page.icon),
                      title: Text(hit.title),
                      subtitle: Text(hit.subtitle),
                      onTap: () => onOpen(hit.page, hit.section),
                    ),
                  );
                },
              );
            }
            return SliverList.builder(
              itemCount: categories.length,
              itemBuilder: (_, index) {
                final page = categories[index];
                final selectedPage = selected == page.id;
                return row(
                  ListTile(
                    selected: selectedPage,
                    selectedTileColor: colors.secondaryContainer,
                    selectedColor: colors.onSecondaryContainer,
                    leading: Icon(page.icon),
                    title: Text(page.title),
                    subtitle: split ? null : Text(page.summary),
                    trailing: !split ? const Icon(Icons.chevron_right) : null,
                    onTap: () => onOpen(page),
                  ),
                );
              },
            );
          },
        ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
      ],
    );
    if (!desktop) return directory;

    // Inset the selection like a picker without shifting the menu icon column.
    const menu = AppMenuMetrics.desktopMetrics;
    return ListTileTheme.merge(
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(AppDimens.menuRadius)),
      ),
      contentPadding: EdgeInsets.symmetric(
        horizontal: menu.rowPadding.left - inset.left,
      ),
      minLeadingWidth: menu.iconSize,
      horizontalTitleGap: menu.iconGap,
      visualDensity: VisualDensity.standard,
      minTileHeight: kMinInteractiveDimension,
      child: directory,
    );
  }
}
