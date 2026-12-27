// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/section_layout.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/expressive.dart';
import 'package:resonchat/ui_features/list_search_field.dart';

enum SettingsId {
  appearance,
  messages,
  notifications,
  privacyAndSecurity,
  sharing,
  protection,
  calls,
  storage,
  network,
  migration,
  developer,
  about,
}

/// The directory, subpage links and search share the same visible entries.
class SettingsCategory {
  const SettingsCategory({
    required this.id,
    required this.icon,
    required this.title,
    required this.summary,
    required this.keywords,
    required this.content,
    this.subpages = const [],
    this.keepAlive = false,
  });

  final SettingsId id;
  final IconData icon;
  final String title, summary;
  final List<String> keywords;
  final Widget content;
  final List<SettingsCategory> subpages;
  final bool keepAlive;

  Widget link(ValueChanged<SettingsCategory> open) => ExpressiveTile(
    icon: icon,
    title: title,
    subtitle: summary,
    onTap: () => open(this),
  );
}

class SettingsLayout extends StatefulWidget {
  const SettingsLayout({super.key, required this.groups});
  final List<List<SettingsCategory>> groups;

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

  void _open(SettingsCategory page) => _select(page.id);

  void _select(SettingsId? next, {bool back = false}) {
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
    child: SectionPane(
      key: PageStorageKey(page.id),
      active: visible,
      children: [
        if (page.subpages.isNotEmpty)
          ExpressiveGroup(
            children: [for (final child in page.subpages) child.link(_open)],
          ),
        page.content,
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final split = AppLayout.of(context).split;
    final categories = widget.groups.expand((group) => group);
    final category =
        categories
            .where(
              (c) =>
                  c.id == _selection ||
                  c.subpages.any((page) => page.id == _selection),
            )
            .firstOrNull ??
        (split ? categories.first : null);
    final subpage = category?.subpages
        .where((p) => p.id == _selection)
        .firstOrNull;
    final active = subpage ?? category;
    final directory = KeyedSubtree(
      key: _pageKeys.putIfAbsent(null, GlobalKey.new),
      child: _SettingsDirectory(
        groups: widget.groups,
        selected: category?.id,
        controller: _search,
        split: split,
        onOpen: _open,
      ),
    );
    final canGoUp = subpage != null || (!split && active != null);
    void goUp() => _select(subpage == null ? null : category!.id, back: true);
    final inWindow = DesktopWindows.containsTask(context);
    final previous = _transition.isAnimating
        ? categories
              .expand((c) => [c, ...c.subpages])
              .where((page) => page.id == _previous)
              .firstOrNull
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
                leading: !split || (inWindow && canGoUp)
                    ? BackButton(onPressed: goUp)
                    : null,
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
            _content(page, visible: false),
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

typedef _Match = ({SettingsCategory page, String title, String subtitle});

class _SettingsDirectory extends StatelessWidget {
  const _SettingsDirectory({
    required this.groups,
    required this.selected,
    required this.controller,
    required this.split,
    required this.onOpen,
  });

  final List<List<SettingsCategory>> groups;
  final SettingsId? selected;
  final TextEditingController controller;
  final bool split;
  final ValueChanged<SettingsCategory> onOpen;

  List<_Match> _matches(String query) {
    bool matches(String text) => text.toLowerCase().contains(query);
    final results = <_Match>[];
    final summaries = <_Match>[];
    for (final parent in groups.expand((g) => g)) {
      for (final page in [parent, ...parent.subpages]) {
        final path = page == parent
            ? page.title
            : '${parent.title} › ${page.title}';
        if (matches(page.title)) {
          results.add((
            page: page,
            title: page.title,
            subtitle: page == parent ? page.summary : parent.title,
          ));
          continue;
        }
        if (matches(page.summary)) {
          summaries.add((
            page: page,
            title: page.title,
            subtitle: page.summary,
          ));
        }
        for (final title in page.keywords.where(matches)) {
          results.add((page: page, title: title, subtitle: path));
        }
      }
    }
    // A parent summary often repeats a setting from a more specific page.
    return results.isEmpty ? summaries : results;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final l = context.l10n;
    return CustomScrollView(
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
                  return Material(
                    type: MaterialType.transparency,
                    child: ListTile(
                      leading: Icon(hit.page.icon),
                      title: Text(hit.title),
                      subtitle: Text(hit.subtitle),
                      onTap: () => onOpen(hit.page),
                    ),
                  );
                },
              );
            }
            return SliverList.list(
              children: [
                for (final group in groups)
                  if (split)
                    for (final page in group)
                      Material(
                        type: MaterialType.transparency,
                        child: ListTile(
                          selected: selected == page.id,
                          selectedTileColor: colors.secondaryContainer,
                          selectedColor: colors.onSecondaryContainer,
                          leading: Icon(page.icon),
                          title: Text(page.title),
                          trailing: selected == page.id
                              ? const Icon(Icons.check)
                              : null,
                          onTap: () => onOpen(page),
                        ),
                      )
                  else
                    ExpressiveGroup(
                      children: [for (final page in group) page.link(onOpen)],
                    ),
              ],
            );
          },
        ),
        const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
      ],
    );
  }
}
