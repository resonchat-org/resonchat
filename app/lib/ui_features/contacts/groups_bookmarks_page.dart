// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/contacts.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/accounts/account_color.dart';
import 'package:resonchat/ui_features/accounts/account_filter_overlay.dart';
import 'package:resonchat/ui_features/accounts/account_list_chrome.dart';
import 'package:resonchat/ui_features/avatar/contact_avatar.dart';
import 'package:resonchat/ui_features/contacts/desktop_contacts.dart';
import 'package:resonchat/ui_features/dialog_cell.dart';
import 'package:resonchat/ui_features/expressive.dart';

class GroupsBookmarksPage extends ConsumerStatefulWidget {
  const GroupsBookmarksPage({super.key, this.initialAccountId});

  /// Display filter carried from Contacts when that tab is already filtered.
  final String? initialAccountId;

  @override
  ConsumerState<GroupsBookmarksPage> createState() =>
      _GroupsBookmarksPageState();
}

class _GroupsBookmarksPageState extends ConsumerState<GroupsBookmarksPage> {
  late String? _accountId = widget.initialAccountId;

  List<AccountBookmark> _filter(List<AccountBookmark> list) {
    final id = _accountId;
    if (id == null) return list;
    return list.where((b) => b.account.id == id).toList();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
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

    return ExpressiveScaffold(
      title: l10n.groupsAndChannels,
      body: AccountFilterOverlay(
        accounts: hub.accounts,
        selectedAccountId: _accountId,
        onSelected: (id) => setState(() => _accountId = id),
        builder: (menuButton) => Column(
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
                child: menuButton,
              ),
            ),
            Expanded(
              child: bookmarks.when(
                data: (list) {
                  final filtered = _filter(list);
                  if (filtered.isEmpty) {
                    return ExpressiveEmptyState(
                      icon: Icons.bookmarks_outlined,
                      title: l10n.roomBookmarksEmpty,
                    );
                  }
                  return ListView.builder(
                    padding: const EdgeInsets.only(top: 4, bottom: 32),
                    itemCount: filtered.length,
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
    final detailStyle = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: tg.textSecondary, height: 1.15);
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
            Flexible(
              child: accountViaText(context, row.account.userId, accent),
            ),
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
    final ok = await showAdaptiveForm<bool>(
      size: FormSize.confirmation,
      context: context,
      builder: (ctx) => AdaptiveDialog(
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
