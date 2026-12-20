// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/presence/presence_lifecycle.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/call_history.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';

class AppWiring extends ConsumerStatefulWidget {
  const AppWiring({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<AppWiring> createState() => _AppWiringState();
}

class _AppWiringState extends ConsumerState<AppWiring>
    with WidgetsBindingObserver {
  StreamSubscription<SessionUpdate>? _updates;
  StreamSubscription<void>? _hubSub;
  late final StreamSubscription<CallSession> _ended;
  final _messageExpiry = MessageExpiryRunner();
  final _presenceLifecycle = PresenceLifecycle();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ended = calls.ended.listen((call) {
      if (accountHub.session(call.account.id) == null) return;
      unawaited(
        accountHub
            .database(call.account.id)
            .recordCall(call)
            .catchError((Object _) {}),
      );
    });
    _updates = accountHub.updates.listen((update) {
      switch (update) {
        case SessionUpdate.reactions:
          ref.read(reactionRevisionProvider.notifier).state++;
        case SessionUpdate.blockedContacts:
          ref.read(blockRevisionProvider.notifier).state++;
      }
    });
    _hubSub = accountHub.sessionChanges.listen((_) {
      final selected = ChatRef.tryParse(ref.read(selectedChatKeyProvider));
      if (selected != null && accountHub.session(selected.accountId) == null) {
        ref.read(selectedChatFocusAnchorProvider.notifier).state = null;
        ref.read(selectedChatThreadProvider.notifier).state = null;
        ref.read(selectedChatKeyProvider.notifier).state = null;
      }
      _applyRoomLabels();
      _messageExpiry.runOnce();
    });
    _messageExpiry.start();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _applyRoomLabels();
  }

  void _applyRoomLabels() {
    final l10n = context.l10n;
    for (final session in accountHub.sessions.whereType<MatrixSession>()) {
      session.rooms.setLocalizations(l10n);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final foreground = state == AppLifecycleState.resumed;

    // Conversations isUiAction → PING_MIN_INTERVAL while the UI is up.
    accountHub.setForeground(foreground);
    // Amarok ScreenStatusReceiver: re-lock when leaving the foreground.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      AppLock.instance.lockAndDisguise();
    }
    // Gajim `cleanup_chat_history` runs from `_shutdown_core`, including
    // max_age 0 ("Until Gajim is Closed"). Not on pause: backgrounding is
    // not closing the app.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      unawaited(_maybeSetAway());
    } else if (state == AppLifecycleState.resumed) {
      _restorePresence();
    }
    if (state == AppLifecycleState.detached) {
      unawaited(expireOldMessagesAcrossAccounts(atShutdown: true));
    }
  }

  Future<void> _maybeSetAway() async {
    bool enabled;
    try {
      enabled = await appPrefs.awayWhenScreenOff();
    } catch (_) {
      return;
    }
    if (!enabled || _presenceLifecycle.isAway) return;
    final sessions = accountHub.xmppSessions.toList(growable: false);
    final changed = _presenceLifecycle.enterBackground({
      for (final s in sessions) s.account.id: s.xmpp.ownShow,
    });
    for (final s in sessions) {
      if (changed.contains(s.account.id)) {
        unawaited(s.xmpp.setOwnPresence(PresenceShow.away));
      }
    }
  }

  void _restorePresence() {
    final restore = _presenceLifecycle.enterForeground();
    if (restore.isEmpty) return;
    for (final s in accountHub.xmppSessions) {
      final show = restore[s.account.id];
      if (show != null) unawaited(s.xmpp.setOwnPresence(show));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _messageExpiry.stop();
    _hubSub?.cancel();
    unawaited(_ended.cancel());
    _updates?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
