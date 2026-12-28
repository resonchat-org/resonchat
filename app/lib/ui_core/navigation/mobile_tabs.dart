// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';

/// Order also determines the direction of a tab transition.
enum MobileTab {
  chats('/chats', Icons.chat_bubble_outline, Icons.chat_bubble),
  contacts('/contacts', Icons.people_outline, Icons.people),
  blogs('/blogs', Icons.rss_feed_outlined, Icons.rss_feed),
  spaces('/spaces', Icons.hub_outlined, Icons.hub),
  me('/me', Icons.person_outline, Icons.person);

  const MobileTab(this.path, this.outline, this.icon);
  final String path;
  final IconData outline;
  final IconData icon;

  String label(AppLocalizations l) => switch (this) {
    chats => l.tabChats,
    contacts => l.contacts,
    blogs => l.blogs,
    spaces => l.matrixSpaces,
    me => l.tabMe,
  };
}

final mobileTabsProvider = Provider<List<MobileTab>>((ref) {
  final blogs = ref.watch(hasXmppProvider);
  final spaces = ref.watch(spaceSessionsProvider.select((s) => s.isNotEmpty));
  return [
    for (final tab in MobileTab.values)
      if ((tab != MobileTab.blogs || blogs) &&
          (tab != MobileTab.spaces || spaces))
        tab,
  ];
});

/// A settings page or dialog can still cover a tab when its last account goes away.
class AccountTab extends ConsumerWidget {
  const AccountTab(this.tab, {super.key, required this.child});
  final MobileTab tab;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(mobileTabsProvider).contains(tab)) return child;
    final route = ModalRoute.of(context)!;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted &&
          route.isActive &&
          !route.isFirst &&
          !ref.read(mobileTabsProvider).contains(tab)) {
        route.navigator!.removeRoute(route);
      }
    });
    return const SizedBox.shrink();
  }
}
