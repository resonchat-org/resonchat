// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/notify_mode.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/database.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chats/notify_mode.dart';

/// Conversations-style sheet: all / highlighted / never for groups.
Future<void> pickChatNotifyMode(
  BuildContext context, {
  required AppDatabase db,
  required Chat chat,
  required String chatKey,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => _NotifyModeSheet(db: db, chat: chat, chatKey: chatKey),
  );
}

class _Person {
  const _Person({required this.key, required this.nick, this.jid});

  final String key;
  final String nick;
  final String? jid;
}

class _NotifyModeSheet extends StatefulWidget {
  const _NotifyModeSheet({
    required this.db,
    required this.chat,
    required this.chatKey,
  });

  final AppDatabase db;
  final Chat chat;
  final String chatKey;

  @override
  State<_NotifyModeSheet> createState() => _NotifyModeSheetState();
}

class _NotifyModeSheetState extends State<_NotifyModeSheet> {
  late ChatNotifyMode _mode;
  late final Set<String> _selected;
  List<_Person> _people = const [];
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _mode = chatNotifyModeOf(
      muted: widget.chat.muted,
      alwaysNotify: widget.chat.alwaysNotify,
    );
    _selected = decodeNotifyExcept(widget.chat.notifyExcept).toSet();
    if (widget.chat.isGroup) unawaited(_loadPeople());
  }

  Future<void> _loadPeople() async {
    final resolved = resolveChatKey(widget.chatKey);
    final members = await resolved.session.xmpp.roomDisplayMembers(
      resolved.jid,
    );
    if (!mounted) return;
    final mineNick = widget.chat.mucNick.trim();
    final mineJid = resolved.session.account.userId.trim().toLowerCase();
    final people = <_Person>[];
    final seen = <String>{};
    for (final occupant in members) {
      final nick = occupant.nick.trim();
      if (nick.isEmpty) continue;
      if (mineNick.isNotEmpty && nick == mineNick) continue;
      final jid = occupant.realJid?.trim();
      if (jid != null && jid.toLowerCase() == mineJid) continue;
      final key = notifyExceptKey(realJid: jid, nick: nick);
      if (!seen.add(key)) continue;
      people.add(_Person(key: key, nick: nick, jid: jid));
    }
    people.sort((a, b) => a.nick.toLowerCase().compareTo(b.nick.toLowerCase()));
    setState(() => _people = people);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    await widget.db.setChatNotifySettings(
      widget.chat.jid,
      mode: _mode,
      except: widget.chat.isGroup ? _selected.toList() : const [],
    );
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final tg = context.appColors;
    final modes = widget.chat.isGroup
        ? ChatNotifyMode.values
        : const [ChatNotifyMode.all, ChatNotifyMode.never];
    final exceptionsOn = _mode != ChatNotifyMode.all;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                l10n.notificationSettings,
                style: Theme.of(context).textTheme.titleMedium,
              ),
            ),
            for (final mode in modes)
              ListTile(
                leading: Icon(notifyModeIcon(mode)),
                title: Text(notifyModeLabel(l10n, mode)),
                trailing: mode == _mode ? const Icon(Icons.check) : null,
                onTap: _saving ? null : () => setState(() => _mode = mode),
              ),
            if (widget.chat.isGroup) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Text(
                  l10n.notifyStill,
                  style: context.appText.sectionHeader.copyWith(
                    color: exceptionsOn
                        ? tg.textSecondary
                        : tg.textSecondary.withValues(alpha: 0.38),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                child: Text(
                  l10n.notifyStillSummary,
                  style: context.appText.helper.copyWith(
                    color: exceptionsOn
                        ? tg.textSecondary
                        : tg.textSecondary.withValues(alpha: 0.38),
                  ),
                ),
              ),
              IgnorePointer(
                ignoring: !exceptionsOn || _saving,
                child: Opacity(
                  opacity: exceptionsOn ? 1 : 0.38,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 220),
                    child: ListView.builder(
                      shrinkWrap: true,
                      itemCount: _people.length,
                      itemBuilder: (context, i) {
                        final person = _people[i];
                        final on = _selected.contains(person.key);
                        final jid = person.jid;
                        return CheckboxListTile(
                          dense: true,
                          value: on,
                          title: Text(
                            person.nick,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: jid == null || jid == person.nick
                              ? null
                              : Text(
                                  jid,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                          onChanged: (v) {
                            setState(() {
                              if (v == true) {
                                _selected.add(person.key);
                              } else {
                                _selected.remove(person.key);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: FilledButton(
                onPressed: _saving ? null : () => unawaited(_save()),
                child: Text(l10n.save),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
