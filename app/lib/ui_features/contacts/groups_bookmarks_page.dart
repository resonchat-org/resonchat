// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/contacts/desktop_contacts.dart';
import 'package:resonchat/ui_features/dialog_cell.dart';

class GroupsBookmarksPage extends ConsumerStatefulWidget {
  const GroupsBookmarksPage({super.key, this.initialAccountId});

  /// Display filter carried from Contacts when that tab is already filtered.
  final String? initialAccountId;

  @override
  ConsumerState<GroupsBookmarksPage> createState() =>
      _GroupsBookmarksPageState();
}

class _GroupsBookmarksPageState extends ConsumerState<GroupsBookmarksPage>
    with SingleTickerProviderStateMixin {
  late String? _accountId;
  late final AnimationController _accountPanel;
  late final Animation<Offset> _accountSlide;

  @override
  void initState() {
    super.initState();
    _accountId = widget.initialAccountId;
    _accountPanel = AnimationController(vsync: this, duration: kMotionSlow);
    _accountSlide = Tween<Offset>(
      begin: const Offset(-1, 0),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _accountPanel, curve: kMotionSlowCurve));
  }

  @override
  void dispose() {
    _accountPanel.dispose();
    super.dispose();
  }

  void _openAccountPanel() => unawaited(_accountPanel.forward());

  void _closeAccountPanel() => unawaited(_accountPanel.reverse());

  List<AccountBookmark> _filter(List<AccountBookmark> list) {
    final id = _accountId;
    if (id == null) return list;
    return list.where((b) => b.account.id == id).toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final hub = ref.watch(accountHubProvider);
    final filterId = _accountId;
    if (filterId != null &&
        !hub.accounts.any((a) => a.id == filterId && a.enabled)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _accountId == filterId) {
          setState(() => _accountId = null);
        }
      });
    }

    final bookmarks = ref.watch(bookmarksProvider);

    return Scaffold(
      appBar: AppBar(title: Text(l10n.groupsAndChannels)),
      body: AccountFilterOverlay(
        controller: _accountPanel,
        slide: _accountSlide,
        accounts: hub.accounts,
        selectedAccountId: _accountId,
        onDismiss: _closeAccountPanel,
        onSelected: (id) {
          setState(() => _accountId = id);
          _closeAccountPanel();
        },
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppDimens.chatsHorizontalPadding,
                8,
                AppDimens.chatsHorizontalPadding,
                8,
              ),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: AccountFilterMenuButton(onPressed: _openAccountPanel),
              ),
            ),
            Expanded(
              child: bookmarks.when(
                data: (list) {
                  final filtered = _filter(list);
                  if (filtered.isEmpty) {
                    return Center(
                      child: Text(
                        l10n.roomBookmarksEmpty,
                        style: TextStyle(color: tg.textSecondary),
                      ),
                    );
                  }
                  return ListView.separated(
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => Padding(
                      padding: const EdgeInsets.only(left: 82),
                      child: Divider(height: 0.5, color: tg.separator),
                    ),
                    itemBuilder: (context, i) {
                      return GroupBookmarkTile(
                        row: filtered[i],
                        showAccountColor: _accountId == null,
                      );
                    },
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (e, _) => Center(child: Text('$e')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GroupBookmarkTile extends ConsumerWidget {
  const GroupBookmarkTile({
    super.key,
    required this.row,
    required this.showAccountColor,
  });

  final AccountBookmark row;
  final bool showAccountColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final multi =
        showAccountColor && ref.watch(accountHubProvider).accounts.length > 1;
    final accent = accountAccent(row.account.userId);
    final chat = ref.watch(chatProvider(row.ref.key)).value;
    final title = conversationDisplayName(
      storedLocalNickname: chat?.localNickname,
      title: row.displayName,
      jid: row.roomId,
      isRoom: true,
    );
    final detail = row.autoJoin
        ? '${row.roomId} · ${l10n.bookmarkAutoJoin}'
        : row.roomId;
    final detailStyle = TextStyle(
      color: tg.textSecondary,
      fontSize: AppDimens.timeFontSize,
      height: 1.15,
    );
    final preview = ContactPreview.maybeOf(context);
    final selection = (key: row.ref.key, group: true);
    void open() => openBookmark(context, row);
    return DialogCell(
      selected: preview?.selection == selection,
      onTap: preview == null ? open : () => preview.select(selection),
      onDoubleTap: preview == null ? null : open,
      onLongPress: row.remove == null
          ? null
          : () => _confirmRemove(context, title),
      leading: accountAvatarRing(
        show: multi,
        accent: accent,
        child: ContactAvatar(
          jid: row.roomId,
          chatKey: row.ref.key,
          title: title,
        ),
      ),
      title: title,
      subtitle: Row(
        children: [
          if (multi) ...[
            Flexible(child: accountViaText(row.account.userId, accent)),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              detail,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: detailStyle,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmRemove(BuildContext context, String title) async {
    final l10n = context.l10n;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.removeBookmark),
        content: Text(l10n.removeBookmarkConfirm(title)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.removeBookmark),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await row.remove?.call();
  }
}
