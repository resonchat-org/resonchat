// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Compact home: tab body, with the floating dock over the bottom.
// Secondary pages are full-screen routes on the root navigator.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_features/home/navigation_dock.dart';

class CompactHome extends ConsumerWidget {
  const CompactHome({
    super.key,
    required this.tab,
    required this.child,
    required this.blocked,
    required this.onSelect,
  });

  final int tab;
  final Widget child;
  final bool blocked;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final blogs = ref.watch(hasXmppProvider);
    final unread = ref.watch(totalUnreadProvider);

    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: Builder(
        builder: (context) {
          final media = MediaQuery.of(context);
          final inset = NavigationDock.insetOf(context);
          return Stack(
            children: [
              Positioned.fill(
                child: MediaQuery(
                  data: media.copyWith(
                    padding: media.padding.copyWith(bottom: inset),
                    viewPadding: media.viewPadding.copyWith(bottom: inset),
                  ),
                  child: child,
                ),
              ),
              if (!blocked)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: NavigationDock(
                    selectedIndex: tab,
                    onSelected: onSelect,
                    destinations: [
                      NavigationDockDestination(
                        icon: Icons.chat_bubble,
                        label: l10n.tabChats,
                        badge: unread,
                      ),
                      NavigationDockDestination(
                        icon: Icons.people,
                        label: l10n.contacts,
                      ),
                      if (blogs)
                        NavigationDockDestination(
                          icon: Icons.rss_feed,
                          label: l10n.blogs,
                        ),
                      NavigationDockDestination(
                        icon: Icons.person,
                        label: l10n.tabMe,
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
