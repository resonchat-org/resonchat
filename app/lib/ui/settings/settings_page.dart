// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/domain/notifications/quiet_hours.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/locale_controller.dart';
import 'package:resonchat/logging/dev_log.dart';
import 'package:resonchat/logging/dev_log_prefs.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/persistence/backup_format.dart';
import 'package:resonchat/persistence/backup_service.dart';
import 'package:resonchat/persistence/backup_storage.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/platform/save_destination.dart';
import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/encryption/blind_trust_prefs.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/media/file_preview.dart';
import 'package:resonchat/protocols/xmpp/roster/channel_discovery.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/connection.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/translate/translation_engine.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/ui/accent_theme.dart';
import 'package:resonchat/ui/archive/archive_page.dart';
import 'package:resonchat/ui/calls/call_settings.dart';
import 'package:resonchat/ui/chat/map_prefs.dart';
import 'package:resonchat/ui/chat/send_shortcut_prefs.dart';
import 'package:resonchat/ui/chat/thread_prefs.dart';
import 'package:resonchat/ui/expressive.dart';
import 'package:resonchat/ui/security/xmpp/track_presentation.dart';
import 'package:resonchat/ui/settings/app_lock_pin_sheet.dart';
import 'package:resonchat/ui/settings/auto_reply_page.dart';
import 'package:resonchat/ui/settings/auto_reply_viewmodel.dart';
import 'package:resonchat/ui/settings/settings_viewmodel.dart';
import 'package:resonchat/ui/settings/socks5_proxy_sheet.dart';
import 'package:resonchat/ui/settings/translation_settings_sheet.dart';
import 'package:resonchat/ui/text_scale.dart';
import 'package:resonchat/ui/theme.dart';
import 'package:resonchat/untracker/prefs.dart';

/// Application settings and account-independent preferences.
class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});

  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  TranslationPrefs? _translationPrefs;
  ChannelDiscoveryMethod _channelMethod = ChannelDiscoveryMethod.jabberNetwork;
  bool _removeTrackingEnabled = false;
  bool _omemoBlindTrust = true;
  int _previewMaxBytes = kDefaultPreviewMaxFileSize;
  bool _devLogEnabled = false;

  HistorySyncSetting _historySync = HistorySyncSetting.fallback;
  bool _dailyBackupEnabled = false;
  List<BackupFileEntry> _backupFiles = const [];
  bool _backupBusy = false;
  QuietHours _quietHours = const QuietHours();
  bool _pinnedStatus = true;
  bool _awayWhenScreenOff = false;
  MapPreviewSettings _mapSettings = const MapPreviewSettings();
  String? _mapTemplateError;
  bool _notificationPreview = true;

  @override
  void initState() {
    super.initState();
    unawaited(_reloadTranslationPrefs());
    unawaited(_reloadChannelMethod());
    unawaited(_reloadRemoveTracking());
    unawaited(_reloadOmemoBlindTrust());
    unawaited(_reloadPreviewMax());
    unawaited(_reloadDevLog());

    unawaited(_reloadHistorySync());
    unawaited(_reloadBackupState());
    unawaited(_reloadQuietHours());
    unawaited(_reloadPinnedStatus());
    unawaited(_reloadAwayWhenScreenOff());
    unawaited(_reloadMapSettings());
    unawaited(_reloadNotificationPreview());
  }

  Future<void> _reloadNotificationPreview() async {
    final enabled = await appPrefs.notificationPreviewEnabled();
    if (!mounted) return;
    setState(() => _notificationPreview = enabled);
  }

  Future<void> _setNotificationPreview(bool enabled) async {
    await appPrefs.setNotificationPreviewEnabled(enabled);
    if (!mounted) return;
    setState(() => _notificationPreview = enabled);
  }

  Future<void> _reloadMapSettings() async {
    final settings = await loadMapPreviewSettings();
    if (!mounted) return;
    setState(() => _mapSettings = settings);
  }

  Future<void> _setMapPreviews(bool enabled) async {
    final next = MapPreviewSettings(
      enabled: enabled,
      tileTemplate: _mapSettings.tileTemplate,
    );
    await saveMapPreviewSettings(next);
    if (!mounted) return;
    setState(() => _mapSettings = next);
  }

  Future<void> _editMapTileServer(BuildContext context) async {
    final l10n = context.l10n;
    final controller = TextEditingController(text: _mapSettings.tileTemplate);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.mapTileServer),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            hintText: l10n.mapTileServerHint,
            errorText: _mapTemplateError,
          ),
          onChanged: (v) {
            if (!mounted) return;
            setState(() {
              _mapTemplateError = MapPreviewSettings.isValidTemplate(v)
                  ? null
                  : l10n.mapTileServerInvalid;
            });
          },
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () {
              final raw = controller.text.trim();
              if (!MapPreviewSettings.isValidTemplate(raw)) {
                setState(() => _mapTemplateError = l10n.mapTileServerInvalid);
                return;
              }
              Navigator.pop(ctx, raw);
            },
            child: Text(l10n.save),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || !mounted) return;
    final next = MapPreviewSettings(
      enabled: _mapSettings.enabled,
      tileTemplate: result,
    );
    await saveMapPreviewSettings(next);
    if (!mounted) return;
    setState(() {
      _mapSettings = next;
      _mapTemplateError = null;
    });
  }

  Future<void> _reloadAwayWhenScreenOff() async {
    final enabled = await appPrefs.awayWhenScreenOff();
    if (!mounted) return;
    setState(() => _awayWhenScreenOff = enabled);
  }

  Future<void> _setAwayWhenScreenOff(bool enabled) async {
    await appPrefs.setAwayWhenScreenOff(enabled);
    if (!mounted) return;
    setState(() => _awayWhenScreenOff = enabled);
  }

  Future<void> _pickThemeMode(BuildContext context, ThemeMode current) async {
    final l10n = context.l10n;
    final chosen = await showModalBottomSheet<ThemeMode>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final mode in const [
              ThemeMode.system,
              ThemeMode.light,
              ThemeMode.dark,
            ])
              ListTile(
                title: Text(switch (mode) {
                  ThemeMode.light => l10n.themeModeLight,
                  ThemeMode.dark => l10n.themeModeDark,
                  ThemeMode.system => l10n.themeModeSystem,
                }),
                trailing: current == mode
                    ? Icon(Icons.check, color: context.appColors.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, mode),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !context.mounted) return;
    await ref.read(themeModeProvider.notifier).setMode(chosen);
  }

  Future<void> _pickTextSize(BuildContext context, double current) async {
    final l10n = context.l10n;
    String label(double v) => switch (v) {
      <= 0.9 => l10n.textSizeSmall,
      >= 1.3 => l10n.textSizeExtraLarge,
      >= 1.1 => l10n.textSizeLarge,
      _ => l10n.textSizeDefault,
    };
    final chosen = await showModalBottomSheet<double>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final scale in kTextScaleChoices)
              ListTile(
                leading: Text(
                  'Aa',
                  style: TextStyle(
                    fontSize: 16 * scale,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                title: Text(label(scale)),
                trailing: (current - scale).abs() < 0.001
                    ? Icon(Icons.check, color: context.appColors.accent)
                    : null,
                onTap: () => Navigator.pop(ctx, scale),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    await ref.read(textScaleProvider.notifier).setScale(chosen);
  }

  Future<void> _reloadPinnedStatus() async {
    final enabled = await appPrefs.pinnedStatusMessageEnabled();
    if (!mounted) return;
    setState(() => _pinnedStatus = enabled);
  }

  Future<void> _setPinnedStatus(bool enabled) async {
    await appPrefs.setPinnedStatusMessageEnabled(enabled);
    ref.invalidate(pinnedStatusEnabledProvider);
    if (!mounted) return;
    setState(() => _pinnedStatus = enabled);
  }

  Future<void> _reloadQuietHours() async {
    final quiet = await loadQuietHours();
    if (!mounted) return;
    setState(() => _quietHours = quiet);
  }

  Future<void> _setQuietHoursEnabled(bool enabled) async {
    final next = _quietHours.copyWith(enabled: enabled);
    await saveQuietHours(next);
    if (!mounted) return;
    setState(() => _quietHours = next);
  }

  Future<void> _pickQuietTime({required bool start}) async {
    final initial = start ? _quietHours.startMinutes : _quietHours.endMinutes;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: initial ~/ 60, minute: initial % 60),
    );
    if (picked == null || !mounted) return;
    final minutes = picked.hour * 60 + picked.minute;
    final next = start
        ? _quietHours.copyWith(startMinutes: minutes)
        : _quietHours.copyWith(endMinutes: minutes);
    await saveQuietHours(next);
    if (!mounted) return;
    setState(() => _quietHours = next);
  }

  String _formatMinutes(int minutes) {
    final h = (minutes ~/ 60).toString().padLeft(2, '0');
    final m = (minutes % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _reloadBackupState() async {
    var enabled = false;
    List<BackupFileEntry> files = const [];
    try {
      enabled = await appPrefs.dailyBackupEnabled();
      if (isBackupStorageSupported) files = await listBackupFiles();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _dailyBackupEnabled = enabled;
      _backupFiles = files;
    });
  }

  Future<void> _setDailyBackup(bool enabled) async {
    await appPrefs.setDailyBackupEnabled(enabled);
    if (enabled) {
      try {
        await runDailyBackups(ref.read(accountHubProvider));
      } catch (_) {}
    }
    await _reloadBackupState();
  }

  Future<void> _backupNow() async {
    if (_backupBusy) return;
    final l10n = context.l10n;
    final hub = ref.read(accountHubProvider);
    setState(() => _backupBusy = true);
    var saved = 0;
    Object? failure;
    try {
      for (final account in hub.accounts) {
        if (!account.enabled || hub.session(account.id) == null) continue;
        await createBackupNow(
          accountId: account.id,
          accountJid: account.userId,
          db: hub.database(account.id),
        );
        saved++;
      }
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    setState(() => _backupBusy = false);
    await _reloadBackupState();
    if (!mounted) return;
    final message = failure != null
        ? l10n.backupFailed('$failure')
        : saved == 0
        ? l10n.backupEmpty
        : l10n.backupDone(saved);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _restoreBackup() async {
    if (_backupBusy) return;
    final l10n = context.l10n;
    PlatformFile? picked;
    Object? failure;
    try {
      picked = await FilePicker.pickFile();
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    if (failure != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(l10n.restoreFailed('$failure'))));
      return;
    }
    if (picked == null) return;
    final bytes = await picked.readAsBytes();
    if (!mounted) return;
    final outcome = decodeBackup(bytes);
    final archive = outcome.archive;
    if (archive == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.restoreFailed(outcome.problem))),
      );
      return;
    }
    final hub = ref.read(accountHubProvider);
    final active = hub.accounts
        .where((a) => a.enabled && hub.session(a.id) != null)
        .toList();
    StoredAccount? target;
    for (final account in active) {
      if (account.userId == archive.manifest.accountJid) {
        target = account;
        break;
      }
    }
    target ??= active.length == 1 ? active.single : null;
    if (target == null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.restoreNoAccount)));
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.restoreConfirmTitle),
        content: Text(
          l10n.restoreConfirmBody(
            archive.manifest.accountJid,
            archive.manifest.messageCount,
            archive.manifest.chatCount,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.restoreBackup),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _backupBusy = true);
    var restored = 0;
    Object? restoreError;
    try {
      restored = await restoreBackupInto(hub.database(target.id), archive);
    } catch (e) {
      restoreError = e;
    }
    if (!mounted) return;
    setState(() => _backupBusy = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          restoreError != null
              ? l10n.restoreFailed('$restoreError')
              : l10n.restoreDone(restored),
        ),
      ),
    );
  }

  String _formatBackupTime(DateTime t) {
    final local = t.toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)} '
        '${two(local.hour)}:${two(local.minute)}';
  }

  Future<void> _reloadTranslationPrefs() async {
    final prefs = await TranslationPrefs.load();
    if (!mounted) return;
    setState(() => _translationPrefs = prefs);
  }

  Future<void> _reloadChannelMethod() async {
    final method = await loadChannelDiscoveryMethod();
    if (!mounted) return;
    setState(() => _channelMethod = method);
  }

  Future<void> _reloadRemoveTracking() async {
    final enabled = await loadRemoveTrackingEnabled();
    if (!mounted) return;
    setState(() => _removeTrackingEnabled = enabled);
  }

  Future<void> _reloadOmemoBlindTrust() async {
    final enabled = await loadOmemoBlindTrust();
    if (!mounted) return;
    setState(() => _omemoBlindTrust = enabled);
  }

  Future<void> _setOmemoBlindTrust(bool enabled) async {
    await saveOmemoBlindTrust(enabled);
    if (!mounted) return;
    setState(() => _omemoBlindTrust = enabled);
  }

  Future<void> _reloadPreviewMax() async {
    final bytes = await loadPreviewMaxFileSize();
    if (!mounted) return;
    setState(() => _previewMaxBytes = bytes);
  }

  Future<void> _reloadHistorySync() async {
    final setting = await loadHistorySyncSetting(
      ref.read(prefsDatabaseProvider),
    );
    if (!mounted) return;
    setState(() => _historySync = setting);
  }

  Future<void> _reloadDevLog() async {
    final enabled = await loadDevLogEnabled();
    if (!mounted) return;
    setState(() => _devLogEnabled = enabled);
  }

  /// Turning the mode on raises the log level and opens the file; turning it
  /// off closes it. Logging starts here rather than at the next launch so that
  /// reproducing something means "flip it, do the thing".
  Future<void> _setDevLog(bool enabled) async {
    await devLog.setEnabled(enabled);
    if (!mounted) return;
    setState(() => _devLogEnabled = enabled);
  }

  /// Conversations-style: explain first, then open the system allow-list dialog.
  Future<void> _requestBatteryOptimizations(BuildContext context) async {
    final l10n = context.l10n;
    final already = await AndroidKeepAlive.isIgnoringBatteryOptimizations();
    if (!context.mounted) return;
    if (already) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.ignoreBatteryOptimizationsAlready)),
      );
      return;
    }
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.ignoreBatteryOptimizationsDialogTitle),
        content: Text(l10n.ignoreBatteryOptimizationsDialogBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(l10n.cancel),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(l10n.nextAction),
          ),
        ],
      ),
    );
    if (go != true || !context.mounted) return;
    await AndroidKeepAlive.requestIgnoreBatteryOptimizations();
  }

  /// Copies the newest log into Downloads. This is the whole point of the
  /// mode on a phone: the file has to be reachable by a file manager or a
  /// share sheet without a cable.
  Future<void> _exportDevLog() async {
    final l10n = context.l10n;
    String? path;
    Object? failure;
    try {
      path = await devLog.exportToDownloads();
    } on SaveCancelled {
      return;
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    final message = failure != null
        ? l10n.devLogExportFailed('$failure')
        : path == null
        ? l10n.devLogExportEmpty
        : l10n.savedToPath(path);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setRemoveTracking(bool enabled) async {
    await saveRemoveTrackingEnabled(enabled);
    if (!mounted) return;
    setState(() => _removeTrackingEnabled = enabled);
  }

  @override
  Widget build(BuildContext context) {
    final tg = context.appColors;
    final l10n = context.l10n;
    final settings = ref.watch(settingsViewModelProvider);
    final autoReply =
        ref.watch(autoReplyProvider).valueOrNull ?? AutoReplyConfig.empty;
    final xmpp = ref.watch(xmppServiceOrNullProvider);
    final deliveryReceipts =
        settings.deliveryReceipts ?? xmpp?.sendDeliveryReceipts ?? true;
    final readReceipts =
        settings.readReceipts ?? xmpp?.sendReadReceipts ?? true;
    final chatStates =
        settings.chatStates ?? xmpp?.sendTypingNotifications ?? true;
    final localeOverride = ref.watch(localeOverrideProvider);
    final vm = ref.read(settingsViewModelProvider.notifier);

    return ExpressiveScaffold(
      title: l10n.settings,
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          ExpressiveEntrance(
            child: ExpressiveGroup(
              children: [
                ExpressiveTile(
                  icon: Icons.inventory_2_outlined,
                  title: l10n.archivedConversations,
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const ArchivePage(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          ExpressiveSectionLabel(l10n.interface),
          ExpressiveEntrance(
            index: 1,
            child: ExpressiveGroup(
              children: [
                Consumer(
                  builder: (context, ref, _) {
                    final pref = ref.watch(accentPreferenceProvider);
                    final scheme = Theme.of(context).colorScheme;
                    final swatch = pref.useDynamic
                        ? scheme.primary
                        : pref.fixed.swatch;
                    final subtitle = pref.useDynamic
                        ? l10n.themeColorDynamic
                        : '${l10n.themeColorFixed} · ${pref.fixed.stored}';
                    return ListTile(
                      leading: Icon(Icons.palette_outlined, color: swatch),
                      title: Text(l10n.themeColor),
                      subtitle: Text(subtitle),
                      trailing: pref.useDynamic
                          ? _DynamicAccentDot(color: swatch)
                          : _AccentDot(color: swatch),
                      onTap: () => unawaited(_pickAccent(context, pref)),
                    );
                  },
                ),
                Consumer(
                  builder: (context, ref, _) {
                    final mode = ref.watch(themeModeProvider);
                    final label = switch (mode) {
                      ThemeMode.light => l10n.themeModeLight,
                      ThemeMode.dark => l10n.themeModeDark,
                      ThemeMode.system => l10n.themeModeSystem,
                    };
                    return ListTile(
                      leading: const Icon(Icons.brightness_6_outlined),
                      title: Text(l10n.themeMode),
                      subtitle: Text(label),
                      onTap: () => unawaited(_pickThemeMode(context, mode)),
                    );
                  },
                ),
                Consumer(
                  builder: (context, ref, _) {
                    final scale = ref.watch(textScaleProvider);
                    final label = switch (scale) {
                      <= 0.9 => l10n.textSizeSmall,
                      >= 1.3 => l10n.textSizeExtraLarge,
                      >= 1.1 => l10n.textSizeLarge,
                      _ => l10n.textSizeDefault,
                    };
                    return ListTile(
                      leading: const Icon(Icons.format_size),
                      title: Text(l10n.textSize),
                      subtitle: Text(label),
                      onTap: () => unawaited(_pickTextSize(context, scale)),
                    );
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.language),
                  title: Text(l10n.language),
                  subtitle: Text(_languageLabel(l10n, localeOverride)),
                  onTap: () => _pickLanguage(context, localeOverride),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.info_outline),
                  title: Text(l10n.pinnedStatusMessage),
                  subtitle: Text(l10n.pinnedStatusMessageSummary),
                  value: _pinnedStatus,
                  onChanged: (v) => unawaited(_setPinnedStatus(v)),
                ),
              ],
            ),
          ),
          ExpressiveSectionLabel(l10n.privacy),
          ExpressiveEntrance(
            index: 1,
            child: ExpressiveGroup(
              children: [
                const CallSettings(),
                ListenableBuilder(
                  listenable: AppLock.instance,
                  builder: (context, _) {
                    final lock = AppLock.instance;
                    return SwitchListTile(
                      secondary: const Icon(Icons.visibility_off_outlined),
                      title: Text(l10n.appLock),
                      subtitle: Text(l10n.appLockSummary),
                      value: lock.enabled && lock.hasPassword,
                      onChanged: (v) => unawaited(_toggleAppLock(v)),
                    );
                  },
                ),
                if (xmpp != null)
                  Consumer(
                    builder: (context, ref, _) {
                      final current =
                          ref.watch(globalTrackProvider).value ??
                          Track.standard;
                      return ListTile(
                        leading: Icon(
                          Icons.lock_outline,
                          color: current == Track.none ? tg.danger : null,
                        ),
                        title: Text(l10n.defaultEncryption),
                        subtitle: Text(current.localizedShortLabel(l10n)),
                        onTap: () => unawaited(
                          _pickDefaultEncryption(context, current, vm),
                        ),
                      );
                    },
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.bedtime_outlined),
                  title: Text(l10n.awayWhenScreenOff),
                  subtitle: Text(l10n.awayWhenScreenOffSummary),
                  value: _awayWhenScreenOff,
                  onChanged: (v) => unawaited(_setAwayWhenScreenOff(v)),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.map_outlined),
                  title: Text(l10n.mapPreviews),
                  subtitle: Text(l10n.mapPreviewsSummary),
                  value: _mapSettings.enabled,
                  onChanged: (v) => unawaited(_setMapPreviews(v)),
                ),
                if (_mapSettings.enabled)
                  ListTile(
                    leading: const Icon(Icons.dns_outlined),
                    title: Text(l10n.mapTileServer),
                    subtitle: Text(
                      _mapSettings.tileTemplate,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                    onTap: () => unawaited(_editMapTileServer(context)),
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.link_off_outlined),
                  title: Text(l10n.removeTracking),
                  subtitle: Text(l10n.removeTrackingSummary),
                  value: _removeTrackingEnabled,
                  onChanged: (v) => unawaited(_setRemoveTracking(v)),
                ),
                if (xmpp != null)
                  SwitchListTile(
                    secondary: const Icon(Icons.shield_outlined),
                    title: Text(l10n.omemoBlindTrust),
                    subtitle: Text(l10n.omemoBlindTrustSummary),
                    value: _omemoBlindTrust,
                    onChanged: (v) => unawaited(_setOmemoBlindTrust(v)),
                  ),
              ],
            ),
          ),
          ExpressiveSectionLabel(l10n.backup),
          ExpressiveEntrance(
            index: 2,
            child: ExpressiveGroup(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.backup_outlined),
                  title: Text(l10n.dailyBackup),
                  subtitle: Text(
                    isBackupStorageSupported
                        ? l10n.dailyBackupSummary
                        : l10n.backupUnavailable,
                  ),
                  value: _dailyBackupEnabled,
                  onChanged: isBackupStorageSupported
                      ? (v) => unawaited(_setDailyBackup(v))
                      : null,
                ),
                if (isBackupStorageSupported)
                  ListTile(
                    leading: const Icon(Icons.save_alt),
                    title: Text(l10n.backupNow),
                    subtitle: Text(l10n.backupNowSummary),
                    trailing: _backupBusy
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : null,
                    onTap: _backupBusy ? null : () => unawaited(_backupNow()),
                  ),
                if (_backupFiles.isNotEmpty)
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(
                      l10n.backupLast(
                        _formatBackupTime(_backupFiles.first.savedAt),
                      ),
                    ),
                    subtitle: Text(
                      _backupFiles.first.path,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ListTile(
                  leading: const Icon(Icons.restore),
                  title: Text(l10n.restoreBackup),
                  subtitle: Text(l10n.restoreBackupSummary),
                  trailing: _backupBusy
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : null,
                  onTap: _backupBusy ? null : () => unawaited(_restoreBackup()),
                ),
              ],
            ),
          ),
          ExpressiveSectionLabel(l10n.messages),
          ExpressiveEntrance(
            index: 3,
            child: ExpressiveGroup(
              children: [
                SwitchListTile(
                  secondary: const Icon(Icons.notifications_active_outlined),
                  title: Text(l10n.notificationPreview),
                  subtitle: Text(l10n.notificationPreviewSummary),
                  value: _notificationPreview,
                  onChanged: (v) => unawaited(_setNotificationPreview(v)),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.do_not_disturb_on_outlined),
                  title: Text(l10n.quietHours),
                  subtitle: Text(l10n.quietHoursSummary),
                  value: _quietHours.enabled,
                  onChanged: (v) => unawaited(_setQuietHoursEnabled(v)),
                ),
                if (_quietHours.enabled) ...[
                  ListTile(
                    leading: const Icon(Icons.schedule),
                    title: Text(l10n.quietHoursStart),
                    trailing: Text(
                      _formatMinutes(_quietHours.startMinutes),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    onTap: () => unawaited(_pickQuietTime(start: true)),
                  ),
                  ListTile(
                    leading: const Icon(Icons.schedule_outlined),
                    title: Text(l10n.quietHoursEnd),
                    trailing: Text(
                      _formatMinutes(_quietHours.endMinutes),
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    onTap: () => unawaited(_pickQuietTime(start: false)),
                  ),
                ],
                if (isDesktopSendShortcutHost)
                  SwitchListTile(
                    secondary: const Icon(Icons.keyboard_return),
                    title: Text(l10n.sendWithEnter),
                    subtitle: Text(l10n.sendWithEnterSummary),
                    value: ref.watch(sendWithEnterProvider),
                    onChanged: (v) => unawaited(
                      ref.read(sendWithEnterProvider.notifier).setEnabled(v),
                    ),
                  ),
                if (xmpp != null)
                  SwitchListTile(
                    secondary: const Icon(Icons.done),
                    title: Text(l10n.deliveryReceipts),
                    subtitle: Text(l10n.deliveryReceiptsSummary),
                    value: deliveryReceipts,
                    onChanged: (v) => unawaited(vm.setDeliveryReceipts(v)),
                  ),
                SwitchListTile(
                  secondary: const Icon(Icons.done_all),
                  title: Text(l10n.readReceipts),
                  subtitle: Text(l10n.readReceiptsSummary),
                  value: readReceipts,
                  onChanged: (v) => unawaited(vm.setReadReceipts(v)),
                ),
                SwitchListTile(
                  secondary: const Icon(Icons.edit_outlined),
                  title: Text(l10n.typingNotifications),
                  subtitle: Text(l10n.typingNotificationsSummary),
                  value: chatStates,
                  onChanged: (v) => unawaited(vm.setChatStates(v)),
                ),
                if (xmpp != null) ...[
                  SwitchListTile(
                    secondary: const Icon(Icons.tag),
                    title: Text(l10n.messageThreads),
                    subtitle: Text(l10n.messageThreadsSummary),
                    value: ref.watch(showThreadFeatureProvider),
                    onChanged: (v) => unawaited(
                      ref
                          .read(showThreadFeatureProvider.notifier)
                          .setEnabled(v),
                    ),
                  ),
                  if (ref.watch(showThreadFeatureProvider))
                    SwitchListTile(
                      secondary: const Icon(Icons.alt_route),
                      title: Text(l10n.followThreadInChannel),
                      subtitle: Text(l10n.followThreadInChannelSummary),
                      value: ref.watch(followThreadInChannelProvider),
                      onChanged: (v) => unawaited(
                        ref
                            .read(followThreadInChannelProvider.notifier)
                            .setEnabled(v),
                      ),
                    ),
                  ListTile(
                    leading: const Icon(Icons.history),
                    title: Text(l10n.historySyncTitle),
                    subtitle: Text(
                      '${_historySyncLabel(l10n, _historySync)}\n'
                      '${l10n.historySyncSummary}',
                    ),
                    onTap: () => unawaited(_pickHistorySync(context)),
                  ),
                  ListTile(
                    leading: const Icon(Icons.auto_delete_outlined),
                    title: Text(l10n.automaticMessageDeletion),
                    subtitle: Text(
                      '${_deletionLabel(l10n, settings.automaticDeletion)} · '
                      '${l10n.automaticMessageDeletionSummary}',
                    ),
                    onTap: () => unawaited(
                      _pickAutomaticDeletion(
                        context,
                        settings.automaticDeletion,
                        vm,
                      ),
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.download_outlined),
                    title: Text(l10n.previewMaxFileSize),
                    subtitle: Text(
                      '${_previewLimitLabel(l10n, _previewMaxBytes)}\n'
                      '${l10n.previewMaxFileSizeSummary}',
                    ),
                    onTap: () => unawaited(_pickPreviewMax(context)),
                  ),
                ],
                ListTile(
                  leading: const Icon(Icons.quickreply_outlined),
                  title: Text(l10n.autoReply),
                  subtitle: Text(
                    autoReply.enabled
                        ? l10n.autoReplyRuleCount(autoReply.rules.length)
                        : l10n.off,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () async {
                    await Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const AutoReplyPage(),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          ExpressiveSectionLabel(l10n.connection),
          ExpressiveEntrance(
            index: 4,
            child: ExpressiveGroup(
              children: [
                // SOCKS5 is a TCP CONNECT proxy — browsers cannot use it.
                if (!kIsWeb)
                  ListTile(
                    leading: Icon(
                      Icons.vpn_key_outlined,
                      color: appNetwork.config.enabled ? tg.accent : null,
                    ),
                    title: Text(l10n.socks5Proxy),
                    subtitle: Text(
                      appNetwork.config.enabled
                          ? '${appNetwork.config.host}:${appNetwork.config.port}'
                          : l10n.socks5ProxySummary,
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () async {
                      await showSocks5ProxySheet(context);
                      if (mounted) setState(() {});
                    },
                  ),
                if (AndroidKeepAlive.isSupported)
                  ListTile(
                    leading: const Icon(Icons.battery_saver_outlined),
                    title: Text(l10n.ignoreBatteryOptimizations),
                    subtitle: Text(l10n.ignoreBatteryOptimizationsSummary),
                    onTap: () =>
                        unawaited(_requestBatteryOptimizations(context)),
                  ),
                Builder(
                  builder: (context) {
                    final prefs = _translationPrefs;
                    final subtitle = switch (prefs?.engine) {
                      null => l10n.translationSummary,
                      TranslationEngineId.offlineTranslator =>
                        l10n.translationOfflineTranslator,
                      TranslationEngineId.deepL =>
                        prefs!.apiKey.trim().isEmpty
                            ? l10n.translationSummary
                            : l10n.translationDeepL,
                      TranslationEngineId.libreTranslate =>
                        prefs!.baseUrl.trim().isEmpty
                            ? l10n.translationSummary
                            : prefs.baseUrl.trim(),
                    };
                    return ListTile(
                      leading: const Icon(Icons.translate),
                      title: Text(l10n.translation),
                      subtitle: Text(subtitle),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        await showTranslationSettingsSheet(context);
                        await _reloadTranslationPrefs();
                      },
                    );
                  },
                ),
                if (xmpp != null) ...[
                  SwitchListTile(
                    secondary: const Icon(Icons.g_translate_outlined),
                    title: Text(l10n.peertransAdminsOnly),
                    subtitle: Text(l10n.peertransAdminsOnlySummary),
                    value: settings.peertransAdminsOnly,
                    onChanged: (v) => unawaited(vm.setPeertransAdminsOnly(v)),
                  ),
                  ListTile(
                    leading: const Icon(Icons.travel_explore_outlined),
                    title: Text(l10n.channelDiscoveryMethod),
                    subtitle: Text(
                      _channelMethod == ChannelDiscoveryMethod.localServer
                          ? l10n.channelDiscoveryLocalServer
                          : l10n.channelDiscoveryJabberNetwork,
                    ),
                    onTap: () => unawaited(_pickChannelDiscoveryMethod()),
                  ),
                ],
                // Developer last: it is for diagnosing the app, not for using it.
                if (devLog.supported) ...[
                  _header(context, tg, l10n.developer),
                  SwitchListTile(
                    secondary: const Icon(Icons.bug_report_outlined),
                    title: Text(l10n.devLogMode),
                    subtitle: Text(l10n.devLogModeSummary),
                    value: _devLogEnabled,
                    onChanged: (v) => unawaited(_setDevLog(v)),
                  ),
                  if (_devLogEnabled)
                    ListTile(
                      leading: const Icon(Icons.save_alt),
                      title: Text(l10n.devLogExport),
                      subtitle: Text(l10n.devLogExportSummary),
                      onTap: () => unawaited(_exportDevLog()),
                    ),
                ],
              ],
            ),
          ),
          ExpressiveSectionLabel(l10n.about),
          ExpressiveEntrance(
            index: 5,
            child: ExpressiveGroup(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  child: Text(
                    l10n.aboutBody,
                    style: const TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleAppLock(bool enable) async {
    if (!enable) {
      await AppLock.instance.clearPassword();
      return;
    }
    if (!mounted) return;
    final pin = await showAppLockPinSheet(context);
    if (pin == null || !mounted) return;
    await AppLock.instance.setPassword(pin);
    await AppLock.instance.setEnabled(true);
    // Stay in the real UI after configuring (Amarok unlock-after-set).
    AppLock.instance.unlock();
  }

  String _languageLabel(AppLocalizations l10n, Locale? override) {
    if (override == null) return l10n.languageSystem;
    if (override.languageCode == 'zh') return l10n.languageChineseSimplified;
    return l10n.languageEnglish;
  }

  String _deletionLabel(
    AppLocalizations l10n,
    AutomaticMessageDeletion value,
  ) => switch (value) {
    AutomaticMessageDeletion.untilClosed =>
      l10n.automaticMessageDeletionUntilClosed,
    AutomaticMessageDeletion.oneDay => l10n.durationOneDay,
    AutomaticMessageDeletion.oneWeek => l10n.durationOneWeek,
    AutomaticMessageDeletion.oneMonth => l10n.durationOneMonth,
    AutomaticMessageDeletion.threeMonths =>
      l10n.automaticMessageDeletionThreeMonths,
    AutomaticMessageDeletion.sixMonths => l10n.durationSixMonths,
    AutomaticMessageDeletion.oneYear => l10n.durationOneYear,
    AutomaticMessageDeletion.never => l10n.automaticMessageDeletionNever,
  };

  Future<void> _pickChannelDiscoveryMethod() async {
    final l10n = context.l10n;
    final chosen = await showModalBottomSheet<ChannelDiscoveryMethod>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                l10n.channelDiscoverySummary,
                style: ctx.appText.helper,
              ),
            ),
            for (final method in ChannelDiscoveryMethod.values)
              ListTile(
                title: Text(
                  method == ChannelDiscoveryMethod.localServer
                      ? l10n.channelDiscoveryLocalServer
                      : l10n.channelDiscoveryJabberNetwork,
                ),
                trailing: method == _channelMethod
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(ctx, method),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await saveChannelDiscoveryMethod(chosen);
    setState(() => _channelMethod = chosen);
  }

  String _historySyncLabel(AppLocalizations l10n, HistorySyncSetting setting) {
    return switch (setting.mode) {
      HistorySyncMode.off => l10n.historySyncOff,
      HistorySyncMode.count => l10n.historySyncMessages(setting.count),
      HistorySyncMode.days => _historySyncDaysLabel(l10n, setting.days),
    };
  }

  String _historySyncDaysLabel(AppLocalizations l10n, int days) {
    return switch (days) {
      1 => l10n.durationOneDay,
      2 => l10n.historySyncTwoDays,
      7 => l10n.durationOneWeek,
      30 => l10n.durationOneMonth,
      90 => l10n.historySyncOneQuarter,
      180 => l10n.durationSixMonths,
      365 => l10n.durationOneYear,
      _ => l10n.durationOneWeek,
    };
  }

  Future<void> _pickHistorySync(BuildContext context) async {
    final l10n = context.l10n;
    var draft = _historySync;
    final chosen = await showModalBottomSheet<HistorySyncSetting>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        l10n.historySyncTitle,
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    ListTile(
                      title: Text(l10n.historySyncOff),
                      trailing: draft.mode == HistorySyncMode.off
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => setSheet(
                        () => draft = draft.copyWith(mode: HistorySyncMode.off),
                      ),
                    ),
                    ListTile(
                      title: Text(l10n.historySyncByCount),
                      trailing: draft.mode == HistorySyncMode.count
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => setSheet(
                        () =>
                            draft = draft.copyWith(mode: HistorySyncMode.count),
                      ),
                    ),
                    if (draft.mode == HistorySyncMode.count)
                      _discreteOptionSlider(
                        context: ctx,
                        options: HistorySyncSetting.countOptions,
                        value: draft.count,
                        labelOf: l10n.historySyncMessages,
                        onChanged: (count) => setSheet(
                          () => draft = draft.copyWith(
                            mode: HistorySyncMode.count,
                            count: count,
                          ),
                        ),
                      ),
                    ListTile(
                      title: Text(l10n.historySyncByDays),
                      trailing: draft.mode == HistorySyncMode.days
                          ? const Icon(Icons.check)
                          : null,
                      onTap: () => setSheet(
                        () =>
                            draft = draft.copyWith(mode: HistorySyncMode.days),
                      ),
                    ),
                    if (draft.mode == HistorySyncMode.days)
                      _discreteOptionSlider(
                        context: ctx,
                        options: HistorySyncSetting.dayOptions,
                        value: draft.days,
                        labelOf: (days) => _historySyncDaysLabel(l10n, days),
                        onChanged: (days) => setSheet(
                          () => draft = draft.copyWith(
                            mode: HistorySyncMode.days,
                            days: days,
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx, draft),
                        child: Text(l10n.save),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (chosen == null || !mounted) return;
    await saveHistorySyncSetting(ref.read(prefsDatabaseProvider), chosen);
    setState(() => _historySync = chosen);
  }

  /// A track with tick marks for each discrete option and a draggable thumb.
  Widget _discreteOptionSlider<T>({
    required BuildContext context,
    required List<T> options,
    required T value,
    required String Function(T) labelOf,
    required ValueChanged<T> onChanged,
  }) {
    final index = options.indexOf(value).clamp(0, options.length - 1);
    final scheme = Theme.of(context).colorScheme;
    final tickStyle = Theme.of(context).textTheme.labelSmall
        ?.copyWith(color: scheme.onSurfaceVariant, fontSize: 10);
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              labelOf(options[index]),
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          ),
          Slider(
            value: index.toDouble(),
            min: 0,
            max: (options.length - 1).toDouble(),
            divisions: options.length - 1,
            label: labelOf(options[index]),
            onChanged: (raw) {
              final next = raw.round().clamp(0, options.length - 1);
              onChanged(options[next]);
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                for (final option in options)
                  Expanded(
                    child: Text(
                      labelOf(option),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: tickStyle,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _pickAutomaticDeletion(
    BuildContext context,
    AutomaticMessageDeletion current,
    SettingsViewModel vm,
  ) async {
    final l10n = context.l10n;
    var draft = current;
    final chosen = await showModalBottomSheet<AutomaticMessageDeletion>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        l10n.automaticMessageDeletion,
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    _discreteOptionSlider(
                      context: ctx,
                      options: AutomaticMessageDeletion.values,
                      value: draft,
                      labelOf: (option) => _deletionLabel(l10n, option),
                      onChanged: (option) => setSheet(() => draft = option),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx, draft),
                        child: Text(l10n.save),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (chosen == null || !mounted) return;
    await vm.setAutomaticMessageDeletion(chosen);
  }

  Future<void> _pickDefaultEncryption(
    BuildContext context,
    Track current,
    SettingsViewModel vm,
  ) async {
    final l10n = context.l10n;
    final tg = context.appColors;
    final chosen = await showModalBottomSheet<Track>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final track in Track.values)
              ListTile(
                leading: Icon(
                  track.icon,
                  color: track == Track.none ? tg.danger : tg.accent,
                ),
                title: Text(track.localizedShortLabel(l10n)),
                subtitle: Text(track.localizedDescription(l10n)),
                trailing: track == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, track),
              ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await vm.setGlobalEncryption(chosen);
  }

  Future<void> _pickAccent(
    BuildContext context,
    AccentPreference current,
  ) async {
    final l10n = context.l10n;
    final messenger = ScaffoldMessenger.of(context);
    final dynamicSwatch = Theme.of(context).colorScheme.primary;
    final chosen = await showModalBottomSheet<AccentPreference>(
      context: context,
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _DynamicAccentDot(color: dynamicSwatch),
                  title: Text(l10n.themeColorDynamic),
                  subtitle: Text(l10n.themeColorSummary),
                  trailing: current.useDynamic ? const Icon(Icons.check) : null,
                  onTap: () =>
                      Navigator.pop(ctx, const AccentPreference.dynamic()),
                ),
                const SizedBox(height: 8),
                Text(
                  l10n.themeColorFixed,
                  style: Theme.of(ctx).textTheme.labelLarge,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    for (final option in AccentColor.values)
                      InkWell(
                        onTap: () =>
                            Navigator.pop(ctx, AccentPreference.fixed(option)),
                        customBorder: const CircleBorder(),
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: option.swatch,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color:
                                  !current.useDynamic && current.fixed == option
                                  ? Theme.of(ctx).colorScheme.onSurface
                                  : Colors.black26,
                              width:
                                  !current.useDynamic && current.fixed == option
                                  ? 3
                                  : 1,
                            ),
                          ),
                          child: !current.useDynamic && current.fixed == option
                              ? const Icon(
                                  Icons.check,
                                  color: Colors.white,
                                  size: 22,
                                )
                              : null,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
    if (chosen == null || !mounted) return;
    await ref.read(accentPreferenceProvider.notifier).setPreference(chosen);
    if (!chosen.useDynamic) return;
    // Android S+ / desktop accents — null means we seed-fallback.
    final palette = await DynamicColorPlugin.getCorePalette();
    final accentColor = await DynamicColorPlugin.getAccentColor();
    if (!mounted) return;
    if (palette == null && accentColor == null) {
      messenger.showSnackBar(
        SnackBar(content: Text(l10n.themeColorDynamicUnavailable)),
      );
    }
  }

  String _previewLimitLabel(AppLocalizations l10n, int bytes) {
    return switch (bytes) {
      0 => l10n.noAutomaticPreview,
      262144 => '256 KiB',
      524288 => '512 KiB',
      1048576 => '1 MiB',
      5242880 => '5 MiB',
      10485760 => '10 MiB',
      26214400 => '25 MiB',
      _ => l10n.noAutomaticPreview,
    };
  }

  Future<void> _pickPreviewMax(BuildContext context) async {
    final l10n = context.l10n;
    var draft = _previewMaxBytes;
    final chosen = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 8, 0, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                      child: Text(
                        l10n.previewMaxFileSize,
                        style: Theme.of(ctx).textTheme.titleMedium,
                      ),
                    ),
                    _discreteOptionSlider(
                      context: ctx,
                      options: previewMaxFileSizeChoices,
                      value: draft,
                      labelOf: (bytes) => _previewLimitLabel(l10n, bytes),
                      onChanged: (bytes) => setSheet(() => draft = bytes),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                      child: FilledButton(
                        onPressed: () => Navigator.pop(ctx, draft),
                        child: Text(l10n.save),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
    if (chosen == null || !mounted) return;
    await savePreviewMaxFileSize(chosen);
    setState(() => _previewMaxBytes = chosen);
  }

  Future<void> _pickLanguage(BuildContext context, Locale? current) async {
    final l10n = context.l10n;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(l10n.languageSystem),
              trailing: current == null ? const Icon(Icons.check) : null,
              onTap: () => Navigator.pop(ctx, ''),
            ),
            ListTile(
              title: Text(l10n.languageEnglish),
              trailing: current?.languageCode == 'en'
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(ctx, 'en'),
            ),
            ListTile(
              title: Text(l10n.languageChineseSimplified),
              trailing: current?.languageCode == 'zh'
                  ? const Icon(Icons.check)
                  : null,
              onTap: () => Navigator.pop(ctx, 'zh'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || !mounted) return;
    await ref
        .read(localeOverrideProvider.notifier)
        .setOverride(localeFromPref(chosen.isEmpty ? null : chosen));
  }

  static Widget _header(BuildContext context, AppColors tg, String title) =>
      ExpressiveSectionLabel(title);
}

class _AccentDot extends StatelessWidget {
  const _AccentDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        border: Border.all(color: Colors.black26),
      ),
    );
  }
}

/// Material You mark: primary swatch with a small “auto” badge.
class _DynamicAccentDot extends StatelessWidget {
  const _DynamicAccentDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 28,
      height: 28,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  color,
                  Color.lerp(color, Colors.white, 0.35)!,
                  Color.lerp(color, Colors.black, 0.25)!,
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              shape: BoxShape.circle,
              border: Border.all(color: Colors.black26),
            ),
          ),
          const Icon(Icons.auto_awesome, size: 12, color: Colors.white),
        ],
      ),
    );
  }
}
