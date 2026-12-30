// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/navigation/mobile_tab_route.dart';
import 'package:resonchat/ui_core/navigation/mobile_tabs.dart';
import 'package:resonchat/ui_features/home/compact_home.dart';
import 'package:resonchat/ui_features/home/rail_frame.dart';
import 'package:resonchat/ui_features/home/workspace_placeholder.dart';

/// The Navigator owns page history. Resizing only changes its surrounding chrome.
class MobileShell extends ConsumerWidget {
  const MobileShell({
    super.key,
    required this.navigatorKey,
    required this.child,
    required this.page,
    required this.modalOpen,
  });

  final GlobalKey<NavigatorState> navigatorKey;
  final Widget child;
  final String? page;
  final bool modalOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final expanded = AppLayout.of(context).split;
    final tabs = ref.watch(mobileTabsProvider);
    final path = expanded && page == '/chat' ? MobileTab.chats.path : page;
    final tab = tabs.indexWhere((item) => item.path == path);
    if (tab < 0) return child;

    void select(int index) {
      final nav = navigatorKey.currentState;
      if (nav == null || modalOpen || index == tab) return;
      if (index == 0) {
        nav.maybePop();
        return;
      }
      final name = tabs[index].path;
      if (tab == 0) {
        nav.pushNamed(name);
      } else {
        nav.pushReplacementNamed(name);
      }
    }

    if (expanded) {
      return RailFrame(
        navigatorKey: navigatorKey,
        tab: tab,
        onSelect: select,
        blocked: modalOpen,
        child: child,
      );
    }
    return CompactHome(
      tab: tab,
      onSelect: select,
      blocked: modalOpen,
      child: child,
    );
  }
}

/// Keep the same list and detail elements while the viewport changes. Lazily
/// mount the secondary pane on first expansion, then retain it offstage.
class MobileColumns extends StatefulWidget {
  const MobileColumns({super.key, required this.list, this.detail});
  final Widget list;
  final Widget? detail;

  @override
  State<MobileColumns> createState() => _MobileColumnsState();
}

class _MobileColumnsState extends State<MobileColumns> {
  bool _expandedOnce = false;

  @override
  Widget build(BuildContext context) {
    final wide = AppLayout.of(context).split;
    _expandedOnce |= wide;
    final showList = wide || widget.detail == null;
    final showDetail = wide || widget.detail != null;
    return LayoutBuilder(
      builder: (_, constraints) {
        final width = constraints.maxWidth;
        final listWidth = wide ? (width * .4).clamp(300.0, 360.0) : width;
        Widget pane(String key, bool visible, double size, Widget child) =>
            Offstage(
              key: ValueKey(key),
              offstage: !visible,
              child: TickerMode(
                enabled: visible,
                child: ExcludeFocus(
                  excluding: !visible,
                  child: SizedBox(width: size, child: child),
                ),
              ),
            );
        final scheme = Theme.of(context).colorScheme;
        return Material(
          color: scheme.surface,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showList || _expandedOnce)
                pane(
                  'list',
                  showList,
                  listWidth,
                  ColoredBox(
                    color: wide ? listTrayColorOf(context) : Colors.transparent,
                    child: HeroMode(
                      enabled: widget.detail == null,
                      child: widget.list,
                    ),
                  ),
                ),
              if (showDetail || _expandedOnce)
                pane(
                  'detail',
                  showDetail,
                  wide ? width - listWidth : width,
                  MobileTabBody.detail(
                    child: DetailPane(
                      child: widget.detail ?? const WorkspacePlaceholder.chat(),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
