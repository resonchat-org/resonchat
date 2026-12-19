// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Portrait home: tab body, with the floating dock over the bottom.
// Secondary pages are full-screen routes on the root navigator.

import 'package:flutter/material.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/home/navigation_dock.dart';

class PortraitHome extends ConsumerWidget {
  const PortraitHome({
    super.key,
    required this.tab,
    required this.pages,
    required this.onSelect,
  });

  final int tab;
  final List<Widget> pages;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final unread = ref.watch(totalUnreadProvider);

    return Scaffold(
      extendBody: true,
      // Read MediaQuery from the body: Scaffold has already resized for the
      // keyboard and stripped viewInsets. Rebuilding padding from the outer
      // context re-injected those insets and child Scaffolds reserved the
      // keyboard height a second time (white band above the keyboard).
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
                  child: IndexedStack(
                    index: tab,
                    sizing: StackFit.expand,
                    children: pages,
                  ),
                ),
              ),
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
