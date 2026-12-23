// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/conversation/local_nickname.dart';
import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_features/chat/appearance.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';
import 'package:resonchat/ui_features/profile/chat_preferences.dart';

/// Display name for a contact or a group chat (Gajim's name row).
///
/// The pencil that edits a room's published name stays on the room header.
/// This row is the name only this user sees, for both contacts and rooms.
class ConversationDisplayNameTile extends ConsumerWidget {
  const ConversationDisplayNameTile({
    super.key,
    required this.chatKey,
    required this.jid,
    required this.isRoom,
    this.roomTitle = '',
  });

  final String chatKey;
  final String jid;
  final bool isRoom;

  /// Disco / roomconfig name, used when the stored title is still empty.
  final String roomTitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final chat = ref.watch(chatProvider(chatKey)).value;
    final storedTitle = chat?.title ?? '';
    final title = isRoom
        ? (storedTitle.trim().isNotEmpty ? storedTitle : roomTitle)
        : storedTitle;
    final shown = conversationDisplayName(
      storedLocalNickname: chat?.localNickname,
      title: title,
      jid: jid,
      isRoom: isRoom,
    );
    final original = conversationDisplayName(
      storedLocalNickname: null,
      title: title,
      jid: jid,
      isRoom: isRoom,
    );
    final custom = LocalNickname.decode(chat?.localNickname);
    return ListTile(
      leading: const Icon(Icons.drive_file_rename_outline),
      title: Text(l10n.conversationDisplayName),
      subtitle: Text(custom == null ? original : shown),
      onTap: () => unawaited(
        showAdaptiveForm<void>(
          context: context,
          builder: (context) => _DisplayNameDialog(
            initial: custom?.value ?? '',
            originalName: original,
            onSubmit: (raw) => setConversationDisplayName(ref, chatKey, raw),
          ),
        ),
      ),
    );
  }
}

class _DisplayNameDialog extends StatefulWidget {
  const _DisplayNameDialog({
    required this.initial,
    required this.originalName,
    required this.onSubmit,
  });

  /// The display name already stored, or empty when the original name is in use.
  final String initial;

  /// Roster name or room name, shown so an empty field has an obvious result.
  final String originalName;
  final Future<bool> Function(String raw) onSubmit;

  @override
  State<_DisplayNameDialog> createState() => _DisplayNameDialogState();
}

class _DisplayNameDialogState extends State<_DisplayNameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initial,
  );
  String? _error;
  var _busy = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _commit(String raw) async {
    final l10n = context.l10n;
    final problem = _problem(l10n, raw);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await widget.onSubmit(raw);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = l10n.conversationDisplayNameInvalid;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  String? _problem(AppLocalizations l10n, String raw) {
    if (LocalNickname.tryParse(raw) != null || raw.trim().isEmpty) return null;
    if (raw.trim().runes.length > LocalNickname.maxRunes) {
      return l10n.conversationDisplayNameTooLong(LocalNickname.maxRunes);
    }
    return l10n.conversationDisplayNameInvalid;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AdaptiveDialog(
      title: Text(l10n.conversationDisplayName),
      content: TextField(
        controller: _controller,
        autofocus: true,
        enabled: !_busy,
        textInputAction: TextInputAction.done,
        onSubmitted: (raw) => unawaited(_commit(raw)),
        decoration: InputDecoration(
          helperText: l10n.conversationDisplayNameHelper,
          helperMaxLines: 3,
          hintText: l10n.conversationDisplayNameEmpty(widget.originalName),
          errorText: _error,
          errorMaxLines: 3,
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => unawaited(_commit('')),
          child: Text(l10n.resetToOriginalName),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        TextButton(
          onPressed: _busy ? null : () => unawaited(_commit(_controller.text)),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// Section title used on chat detail / profile lists.
class ChatProfileSectionTitle extends StatelessWidget {
  const ChatProfileSectionTitle(this.title, {super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(title, style: context.appText.sectionHeader),
    );
  }
}

class ChatNotifySection extends StatelessWidget {
  const ChatNotifySection({super.key, required this.mode, required this.onTap});
  final ChatNotifyMode mode;
  final ValueChanged<BuildContext> onTap;
  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChatProfileSectionTitle(l10n.notificationSettings),
        Builder(
          builder: (anchor) => ListTile(
            leading: Icon(notifyModeIcon(mode)),
            title: Text(l10n.notificationSettings),
            subtitle: Text(notifyModeLabel(l10n, mode)),
            onTap: () => onTap(anchor),
          ),
        ),
      ],
    );
  }
}

/// Wallpaper / bubble shape (moved here from the chat AppBar palette).
class ChatAppearanceSection extends ConsumerWidget {
  const ChatAppearanceSection({super.key, required this.chatJid});

  final String chatJid;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ChatProfileSectionTitle(l10n.appearance),
        ListTile(
          leading: const Icon(Icons.palette_outlined),
          title: Text(l10n.appearance),
          subtitle: Text(l10n.appearanceBackground),
          onTap: () => openChatAppearanceSheet(context, ref, chatJid),
        ),
      ],
    );
  }
}

/// Opens the per-chat appearance sheet (wallpaper + bubble shape).
void openChatAppearanceSheet(
  BuildContext context,
  WidgetRef ref,
  String chatJid,
) {
  final appearance =
      ref.read(chatAppearanceProvider(chatJid)).value ?? const ChatAppearance();
  final bare = ChatRef.tryParse(chatJid)!.conversationId;
  unawaited(
    showAdaptivePanel<void>(
      context: context,
      size: FormSize.large,
      title: context.l10n.appearance,
      builder: (_) => AppearancePicker(
        chatJid: bare,
        initial: appearance,
        onChanged: (next) => unawaited(setChatAppearance(ref, chatJid, next)),
      ),
    ),
  );
}
