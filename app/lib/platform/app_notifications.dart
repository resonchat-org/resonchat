// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:logging/logging.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/quiet_hours.dart';
import 'package:resonchat/platform/notification_avatar.dart';
import 'package:resonchat/security/app_lock.dart';

/// Posts the notification text approved by the conversation policy.
///
/// Android permission is requested from the foreground UI. A message may
/// arrive while the activity cannot present a permission dialog.
final class AppNotifications {
  AppNotifications._();

  static final AppNotifications instance = AppNotifications._();

  static const _channelId = 'messages';
  static const _channelName = 'Messages';
  static const _channelDescription = 'Incoming chat messages';

  /// Toast activator GUID for unpackaged Windows builds (stable; do not rotate).
  static const _windowsNotificationGuid =
      '8f3a2c1e-6b4d-4a9f-b7e2-1c5d8a0f3e6b';

  final _log = Logger('AppNotifications');
  final _plugin = FlutterLocalNotificationsPlugin();

  bool _ready = false;
  Future<void>? _init;
  Future<void>? _darwinPermission;

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  /// Called when the user taps a shade entry. Payload is a [ChatRef.key].
  void Function(String chatKey)? onOpenChat;

  /// Initializes the plugin and creates channels without prompting.
  Future<void> ensureReady() {
    return _init ??= _doInit();
  }

  Future<void> _doInit() async {
    if (kIsWeb) {
      _ready = true;
      return;
    }

    const android = AndroidInitializationSettings('ic_stat_message');
    const linux = LinuxInitializationSettings(defaultActionName: 'Open');
    // Required on Windows or initialize() throws and we stay !_ready.
    const windows = WindowsInitializationSettings(
      appName: 'ResonChat',
      appUserModelId: 'org.resonchat.resonchat',
      guid: _windowsNotificationGuid,
    );
    // Same deferral as Android: init must not pop the system prompt.
    const darwin = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(
      android: android,
      iOS: darwin,
      macOS: darwin,
      linux: linux,
      windows: windows,
    );

    try {
      await _plugin.initialize(
        settings: settings,
        onDidReceiveNotificationResponse: _onSelect,
      );
    } catch (e, st) {
      _log.warning('notification plugin init failed: $e', e, st);
      _ready = false;
      return;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      await _android?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          _channelName,
          description: _channelDescription,
          importance: Importance.high,
        ),
      );
    }

    _ready = true;
  }

  /// Null means the request could not be made and may be retried.
  Future<bool?> requestAndroidPermission() async {
    try {
      return await _android?.requestNotificationsPermission();
    } catch (e, st) {
      _log.warning('notification permission request failed', e, st);
      return null;
    }
  }

  Future<void> _requestDarwinPermission() async {
    if (kIsWeb) return;
    try {
      switch (defaultTargetPlatform) {
        case TargetPlatform.iOS:
          final iosPlugin = _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >();
          await iosPlugin?.requestPermissions(
            alert: true,
            badge: false,
            sound: true,
          );
        case TargetPlatform.macOS:
          final macPlugin = _plugin
              .resolvePlatformSpecificImplementation<
                MacOSFlutterLocalNotificationsPlugin
              >();
          await macPlugin?.requestPermissions(
            alert: true,
            badge: false,
            sound: true,
          );
        case TargetPlatform.android:
        case TargetPlatform.linux:
        case TargetPlatform.windows:
        case TargetPlatform.fuchsia:
          return;
      }
    } catch (e, st) {
      _log.fine('notification permission request failed: $e', e, st);
    }
  }

  void _onSelect(NotificationResponse response) {
    final payload = response.payload;
    if (payload == null || payload.isEmpty) return;
    onOpenChat?.call(payload);
  }

  /// Payload of the notification that cold-started the process, if any.
  Future<String?> launchChatKey() async {
    await ensureReady();
    if (!_ready) return null;
    try {
      final details = await _plugin.getNotificationAppLaunchDetails();
      if (details?.didNotificationLaunchApp != true) return null;
      final payload = details!.notificationResponse?.payload;
      if (payload == null || payload.isEmpty) return null;
      return payload;
    } catch (e, st) {
      _log.fine('launch details failed: $e', e, st);
      return null;
    }
  }

  // Cancel or replace outstanding permission, preference and avatar reads.
  final _pending = <int, Object>{};
  static const _callId = -3110;
  Future<void> cancelCall() async {
    _pending.remove(_callId);
    if (_ready) {
      try {
        await _plugin.cancel(id: _callId);
      } catch (_) {}
    }
  }

  Future<void> suspend() async {
    onOpenChat = null;
    _pending.clear();
    if (_ready && !kIsWeb) {
      try {
        await _plugin.cancelAll();
      } catch (_) {
        // Some desktops cannot withdraw notifications already delivered.
      }
    }
  }

  /// Show (or replace) the shade entry for one conversation.
  Future<void> post({
    required String accountId,
    required String chatJid,
    required String title,
    required String body,
    bool call = false,
  }) async {
    if (AppLock.instance.locked) return;
    final chatKey = ChatRef(accountId: accountId, conversationId: chatJid).key;
    final id = call ? _callId : _idFor(chatKey);
    final request = Object();
    _pending[id] = request;
    bool current() => _pending[id] == request && !AppLock.instance.locked;
    try {
      if (await isQuietHoursActive() || !current()) return;
      await ensureReady();
      if (!_ready || !current()) return;
      // A remote caller must never trigger a runtime permission dialog.
      if (!call &&
          (defaultTargetPlatform == TargetPlatform.iOS ||
              defaultTargetPlatform == TargetPlatform.macOS)) {
        await (_darwinPermission ??= _requestDarwinPermission());
      }
      var preview = false;
      try {
        preview = await globalDatabase.preferencesDao
            .notificationPreviewEnabled();
      } catch (_) {}
      if (!current()) return;
      NotificationAvatar? avatar;
      final session = preview ? accountHub.session(accountId) : null;
      if (session != null) {
        Uint8List? png;
        try {
          png = await session.conversations
              .cachedAvatar(chatJid)
              .timeout(const Duration(milliseconds: 300));
        } catch (_) {
          // Treat a busy or unavailable thumbnail cache like a cache miss.
        }
        if (!current() || !identical(session, accountHub.session(accountId))) {
          return;
        }
        try {
          avatar = await NotificationAvatar.prepare(
            png,
            call ? body : title,
            address: chatJid,
          );
        } catch (_) {
          // An image failure must not suppress the alert.
        }
        if (!identical(session, accountHub.session(accountId))) return;
      }

      final shownBody = preview ? body : '';
      Future<void> show(NotificationAvatar? image) => _plugin.show(
        id: id,
        title: title,
        body: shownBody,
        notificationDetails: _details(title, shownBody, call, image),
        payload: chatKey,
      );
      if (!current()) return;
      try {
        await show(avatar);
      } catch (_) {
        // A native attachment can be rejected even after a successful write.
        if (avatar == null) rethrow;
        if (current()) await show(null);
      }
    } catch (e, st) {
      _log.fine('show failed: $e', e, st);
    } finally {
      if (_pending[id] == request) _pending.remove(id);
    }
  }

  static NotificationDetails _details(
    String title,
    String body,
    bool call,
    NotificationAvatar? avatar,
  ) {
    // Messaging notifications use the incoming person’s icon on Android.
    // Keep the large icon for hosts that use the legacy notification layout.
    final icon = avatar?.android;
    final style = !call && icon != null && title.isNotEmpty
        ? MessagingStyleInformation(
            const Person(name: 'ResonChat'),
            messages: [
              Message(
                body,
                DateTime.now(),
                Person(name: title, icon: ByteArrayAndroidIcon(icon.data)),
              ),
            ],
          )
        : BigTextStyleInformation(body);
    final darwin = DarwinNotificationDetails(
      presentAlert: true,
      presentBanner: true,
      presentList: true,
      presentSound: true,
      presentBadge: false,
      attachments: [?avatar?.darwin],
    );
    return NotificationDetails(
      android: AndroidNotificationDetails(
        call ? 'incoming_calls' : _channelId,
        call ? title : _channelName,
        largeIcon: icon,
        playSound: !call,
        channelDescription: call ? null : _channelDescription,
        importance: Importance.high,
        priority: Priority.high,
        category: call
            ? AndroidNotificationCategory.call
            : AndroidNotificationCategory.message,
        styleInformation: style,
      ),
      linux: LinuxNotificationDetails(
        icon: avatar?.linux,
        suppressSound: false,
      ),
      iOS: darwin,
      macOS: darwin,
      windows: WindowsNotificationDetails(
        duration: WindowsNotificationDuration.long,
        images: [?avatar?.windows],
      ),
      web: WebNotificationDetails(iconUrl: avatar?.web),
    );
  }

  /// Clear the shade entry when the user opens the conversation.
  Future<void> cancelChat({
    required String accountId,
    required String chatJid,
  }) async {
    if (AppLock.instance.locked) return;
    final chatKey = ChatRef(accountId: accountId, conversationId: chatJid).key;
    final id = _idFor(chatKey);
    _pending.remove(id);
    if (!_ready) return;
    try {
      await _plugin.cancel(id: id);
    } catch (e, st) {
      _log.fine('cancel failed: $e', e, st);
    }
  }

  /// Stable positive id so successive messages in one chat replace each other.
  static int _idFor(String chatKey) => chatKey.hashCode & 0x7fffffff;
}
