// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/domain/presence/presence_lifecycle.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/platform/app_notifications.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/chat_selection.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/translate/local_translation.dart';

/// Connects account events and app lifecycle changes to shared UI state.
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
  bool _background = false;
  bool _checkingNotifications = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (AndroidKeepAlive.isSupported) {
      AppLock.instance.addListener(_checkNotifications);
      ref.listenManual(
        accountHubProvider.select((hub) => hub.hasEnabledAccounts),
        (_, enabled) {
          if (enabled) unawaited(_checkNotifications());
        },
      );
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _checkNotifications(),
      );
    }
    _ended = calls.ended.listen((call) {
      if (accountHub.session(call.account.id) == null) return;
      unawaited(
        accountHub
            .database(call.account.id)
            .callsDao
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
      final selected = ref.read(selectedChatArgsProvider)?.accountId;
      if (selected != null && accountHub.session(selected) == null) {
        ref.read(selectedChatArgsProvider.notifier).state = null;
      }
      _applyRoomLabels();
      _messageExpiry.runOnce();
    });
    _messageExpiry.start();
  }

  bool get _canPrompt =>
      mounted &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
      !AppLock.instance.locked &&
      accountHub.hasEnabledAccounts;

  // The permission dialog itself can pause and resume the activity. Recheck
  // eligibility after each await, especially if the last account was removed.
  Future<void> _checkNotifications() async {
    if (!AndroidKeepAlive.isSupported ||
        _checkingNotifications ||
        !_canPrompt) {
      return;
    }
    _checkingNotifications = true;
    try {
      final access = await ref.refresh(
        androidNotificationAccessProvider.future,
      );
      if (access == null || !_canPrompt) return;
      if (access.enabled) {
        if (!access.posted && access.connectionEnabled != false) {
          final status = accountHub.androidKeepAliveStatus;
          await AndroidKeepAlive.start(
            enabledAccounts: status.enabled,
            connectedAccounts: status.connected,
          );
        }
        return;
      }
      final prefs = ref.read(globalDatabaseProvider);
      if (!access.canRequest ||
          await prefs.preferencesDao.androidNotificationPromptShown() ||
          !_canPrompt) {
        return;
      }
      final granted = await AppNotifications.instance
          .requestAndroidPermission();
      if (granted == null) return;
      await prefs.preferencesDao.markAndroidNotificationPromptShown();
      if (!mounted) return;
      ref.invalidate(androidNotificationAccessProvider);
      if (granted && _canPrompt) {
        final status = accountHub.androidKeepAliveStatus;
        await AndroidKeepAlive.start(
          enabledAccounts: status.enabled,
          connectedAccounts: status.connected,
        );
      }
    } catch (error, stack) {
      Logger('AppWiring')
          .warning('Could not check notification access', error, stack);
    } finally {
      _checkingNotifications = false;
    }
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
  void didHaveMemoryPressure() {
    unawaited(localModelEngine?.release());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (AppLock.instance.locked) return;
    final foreground = state == AppLifecycleState.resumed;

    // Conversations isUiAction → PING_MIN_INTERVAL while the UI is up.
    accountHub.setForeground(foreground);
    // Gajim `cleanup_chat_history` runs from `_shutdown_core`, including
    // max_age 0 ("Until Gajim is Closed"). Not on pause: backgrounding is
    // not closing the app.
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _background = true;
      unawaited(_maybeSetAway());
    } else if (state == AppLifecycleState.resumed) {
      _background = false;
      if (AndroidKeepAlive.isSupported && !accountHub.hasEnabledAccounts) {
        ref.invalidate(androidNotificationAccessProvider);
      }
      unawaited(_checkNotifications());
      _restorePresence();
    }
    if (state == AppLifecycleState.detached) {
      unawaited(expireOldMessagesAcrossAccounts(atShutdown: true));
    }
  }

  Future<void> _maybeSetAway() async {
    bool enabled;
    try {
      enabled = await globalDatabase.preferencesDao.awayWhenScreenOff();
    } catch (_) {
      return;
    }
    if (!mounted || !_background || !enabled || _presenceLifecycle.isAway) {
      return;
    }
    final changed = _presenceLifecycle.enterBackground({
      for (final s in accountHub.sessions)
        s.account.id: s is XmppSession ? s.xmpp.ownShow : PresenceShow.online,
    });
    for (final id in changed) {
      unawaited(_setPresence(id, PresenceShow.away));
    }
  }

  void _restorePresence() {
    _presenceLifecycle.enterForeground().forEach((id, show) {
      unawaited(_setPresence(id, show));
    });
  }

  Future<void> _setPresence(String id, PresenceShow show) async {
    final session = accountHub.session(id);
    try {
      if (session is XmppSession) {
        await session.xmpp.setOwnPresence(show);
      } else if (session is MatrixSession) {
        await session.setAway(show == PresenceShow.away);
      }
    } catch (_) {
      // The next connection or sync uses the current preference.
    }
  }

  @override
  void dispose() {
    AppLock.instance.removeListener(_checkNotifications);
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
