// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/notifications/quiet_hours.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/locale_controller.dart';
import 'package:resonchat/logging/dev_log.dart';
import 'package:resonchat/media/file_preview.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/persistence/constants.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/persistence/global/quiet_hours.dart';
import 'package:resonchat/platform/android_keepalive.dart';
import 'package:resonchat/protocols/xmpp/chat/history_sync.dart';
import 'package:resonchat/protocols/xmpp/chat/message_expiry.dart';
import 'package:resonchat/protocols/xmpp/encryption/blind_trust_prefs.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/muc/channel_discovery.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/state/conversation.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/translate/translation_labels.dart';
import 'package:resonchat/translate/translation_prefs.dart';
import 'package:resonchat/translate/translation_service.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_core/overlays/confirmation_dialog.dart';
import 'package:resonchat/ui_core/overlays/text_input_dialog.dart';
import 'package:resonchat/ui_core/theme/accent_theme.dart';
import 'package:resonchat/ui_core/theme/motion.dart';
import 'package:resonchat/ui_core/theme/text_scale.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/archive/archive_page.dart';
import 'package:resonchat/ui_features/calls/call_settings.dart';
import 'package:resonchat/ui_features/chat/location/map_prefs.dart';
import 'package:resonchat/ui_features/chats/swipe_action.dart';
import 'package:resonchat/ui_features/security/xmpp/track_presentation.dart';
import 'package:resonchat/ui_features/settings/desktop_licenses_page.dart';
import 'package:resonchat/ui_features/settings/developer_section.dart';
import 'package:resonchat/ui_features/settings/migration_section.dart';
import 'package:resonchat/ui_features/settings/privacy_controls.dart';
import 'package:resonchat/ui_features/settings/security_controls.dart';
import 'package:resonchat/ui_features/settings/setting_picker.dart';
import 'package:resonchat/ui_features/settings/settings_layout.dart';
import 'package:resonchat/ui_features/settings/settings_viewmodel.dart';
import 'package:resonchat/ui_features/settings/socks5_proxy_sheet.dart';
import 'package:resonchat/ui_features/settings/storage_page.dart';
import 'package:resonchat/ui_features/settings/translation_settings_sheet.dart';
import 'package:resonchat/ui_features/settings/wallpaper_settings.dart';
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
  int _cacheLimitMb = defaultCacheLimitMb;
  int _previewMaxBytes = kDefaultPreviewMaxFileSize;

  HistorySyncSetting _historySync = HistorySyncSetting.fallback;
  QuietHours _quietHours = const QuietHours();
  bool _awayWhenScreenOff = false;
  MapPreviewSettings _mapSettings = const MapPreviewSettings();
  bool _notificationPreview = true;

  GlobalDatabase get _prefs => ref.read(globalDatabaseProvider);

  @override
  void initState() {
    super.initState();
    final prefs = _prefs;
    void load<T>(Future<T> result, ValueChanged<T> apply) {
      unawaited(
        result.then((value) {
          if (mounted) setState(() => apply(value));
        }),
      );
    }

    unawaited(_reloadTranslationPrefs());
    load(loadChannelDiscoveryMethod(prefs), (v) => _channelMethod = v);
    load(loadRemoveTrackingEnabled(prefs), (v) => _removeTrackingEnabled = v);
    load(loadOmemoBlindTrust(prefs), (v) => _omemoBlindTrust = v);
    load(loadPreviewMaxFileSize(prefs), (v) => _previewMaxBytes = v);
    load(prefs.preferencesDao.cacheLimitMb(), (v) => _cacheLimitMb = v);
    load(loadHistorySyncSetting(prefs), (v) => _historySync = v);
    load(loadQuietHours(prefs), (v) => _quietHours = v);
    load(
      prefs.preferencesDao.awayWhenScreenOff(),
      (v) => _awayWhenScreenOff = v,
    );
    load(loadMapPreviewSettings(prefs), (v) => _mapSettings = v);
    load(
      prefs.preferencesDao.notificationPreviewEnabled(),
      (v) => _notificationPreview = v,
    );
  }

  Future<void> _saveSetting(Future<void> write) async {
    try {
      await write;
    } catch (_) {
      if (mounted) {
        AppNotice.of(context).error(context.l10n.operationFailed);
      }
    }
  }

  Future<void> _setNotificationPreview(bool enabled) async {
    await _prefs.preferencesDao.setNotificationPreviewEnabled(enabled);
    if (!mounted) return;
    setState(() => _notificationPreview = enabled);
  }

  Future<void> _setMapPreviews(bool enabled) async {
    final next = MapPreviewSettings(
      enabled: enabled,
      tileTemplate: _mapSettings.tileTemplate,
    );
    await _saveMapSettings(next);
  }

  Future<void> _saveMapSettings(MapPreviewSettings next) async {
    await saveMapPreviewSettings(next, prefs: _prefs);
    if (mounted) setState(() => _mapSettings = next);
  }

  Future<void> _editMapTileServer(BuildContext context) async {
    final l10n = context.l10n;
    final result = await showTextInputDialog(
      context,
      l10n.mapTileServer,
      initialValue: _mapSettings.tileTemplate,
      hint: l10n.mapTileServerHint,
      keyboardType: TextInputType.url,
      submit: l10n.save,
      validator: (value) =>
          MapPreviewSettings.isValidTemplate(value?.trim() ?? '')
          ? null
          : l10n.mapTileServerInvalid,
    );
    if (result == null || !mounted) return;
    final next = MapPreviewSettings(
      enabled: _mapSettings.enabled,
      tileTemplate: result.trim(),
    );
    await _saveMapSettings(next);
  }

  Future<void> _setAwayWhenScreenOff(bool enabled) async {
    await _prefs.preferencesDao.setAwayWhenScreenOff(enabled);
    if (!mounted) return;
    setState(() => _awayWhenScreenOff = enabled);
  }

  String _themeModeLabel(AppLocalizations l10n, ThemeMode mode) =>
      switch (mode) {
        ThemeMode.light => l10n.themeModeLight,
        ThemeMode.dark => l10n.themeModeDark,
        ThemeMode.system => l10n.systemDefault,
      };

  Future<void> _saveQuietHours(QuietHours next) async {
    await saveQuietHours(next, prefs: _prefs);
    if (mounted) setState(() => _quietHours = next);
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
    await _saveQuietHours(next);
  }

  String _formatMinutes(int minutes) {
    final h = (minutes ~/ 60).toString().padLeft(2, '0');
    final m = (minutes % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  Future<void> _reloadTranslationPrefs() async {
    final prefs = await globalDatabase.preferencesDao.loadTranslation();
    if (!mounted) return;
    setState(() => _translationPrefs = prefs);
  }

  Future<void> _setOmemoBlindTrust(bool enabled) async {
    await saveOmemoBlindTrust(enabled, _prefs);
    if (!mounted) return;
    setState(() => _omemoBlindTrust = enabled);
  }

  Future<void> _editCacheLimit() async {
    final l10n = context.l10n;
    final result = await showTextInputDialog(
      context,
      l10n.cacheLimit,
      initialValue: '$_cacheLimitMb',
      keyboardType: TextInputType.number,
      suffixText: 'MB',
      submit: l10n.save,
      validator: (value) {
        final parsed = int.tryParse(value?.trim() ?? '', radix: 10);
        return parsed == null || parsed <= 0 || parsed > maxCacheLimitMb
            ? l10n.cacheLimitInvalid
            : null;
      },
    );
    if (!mounted || result == null) return;
    final limit = int.parse(result, radix: 10);
    if (limit == _cacheLimitMb) return;
    final hub = ref.read(accountHubProvider);
    await _prefs.preferencesDao.setCacheLimitMb(limit);
    if (mounted) setState(() => _cacheLimitMb = limit);
    await hub.setCacheLimitMb(limit);
  }

  /// Conversations-style: explain first, then open the system allow-list dialog.
  Future<void> _requestBatteryOptimizations(BuildContext context) async {
    final l10n = context.l10n;
    final already = await AndroidKeepAlive.isIgnoringBatteryOptimizations();
    if (!context.mounted) return;
    if (already) {
      AppNotice.of(context).info(l10n.ignoreBatteryOptimizationsAlready);
      return;
    }
    final go = await showConfirmationDialog(
      context,
      title: l10n.ignoreBatteryOptimizationsDialogTitle,
      body: l10n.ignoreBatteryOptimizationsDialogBody,
      actionLabel: l10n.nextAction,
    );
    if (!go || !context.mounted) return;
    await AndroidKeepAlive.requestIgnoreBatteryOptimizations();
  }

  Future<void> _setRemoveTracking(bool enabled) async {
    await saveRemoveTrackingEnabled(enabled, _prefs);
    if (!mounted) return;
    setState(() => _removeTrackingEnabled = enabled);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final viewLicenses = MaterialLocalizations.of(context)
        .viewLicensesButtonLabel;
    final hasXmpp = ref.watch(hasXmppProvider);
    final showThreads = hasXmpp && ref.watch(showThreadFeatureProvider);
    final showSwipe = !AppLayout.isDesktop;
    final network = [
      if (!kIsWeb) l.socks5Proxy,
      if (AndroidKeepAlive.isSupported) l.ignoreBatteryOptimizations,
      if (hasXmpp) l.channelDiscoveryMethod,
    ];

    return SettingsLayout(
      categories: [
        SettingsCategory(
          id: SettingsId.appearance,
          title: l.settingsAppearance,
          icon: Icons.palette_outlined,
          summary: l.settingsAppearanceSummary,
          sections: [
            SettingsSection(l.interface, [
              l.themeColor,
              l.themeColorDynamic,
              l.themeMode,
              l.themeModeDark,
              l.themeModeLight,
              l.appearanceBackground,
              l.wallpaperBlur,
              l.wallpaperFilter,
              l.textSize,
              l.language,
            ], Builder(builder: _appearance)),
          ],
        ),
        SettingsCategory(
          id: SettingsId.messages,
          title: l.settingsMessages,
          icon: Icons.chat_bubble_outline,
          summary: l.settingsMessagesSummary,
          sections: [
            SettingsSection(
              l.settingsConversations,
              [
                if (showSwipe) l.swipeAction,
                l.pinnedStatusMessage,
                if (hasXmpp) l.messageThreads,
                if (showThreads) l.followThreadInRoom,
              ],
              Consumer(
                builder: (context, ref, _) => _display(
                  context,
                  ref,
                  hasXmpp: hasXmpp,
                  showThreads: showThreads,
                  showSwipe: showSwipe,
                ),
              ),
            ),
            SettingsSection(l.settingsSending, [
              l.stickersAsImages,
              if (AppLayout.isDesktop) l.sendWithEnter,
              l.translation,
            ], Consumer(builder: (context, ref, _) => _sending(context, ref))),
            SettingsSection(l.settingsManagement, [
              l.archivedConversations,
              l.automatedSending,
              l.autoReply,
              l.scheduledMessages,
            ], Builder(builder: _management)),
          ],
        ),
        SettingsCategory(
          id: SettingsId.notifications,
          title: l.notifications,
          icon: Icons.notifications_outlined,
          summary: l.joinLabels([l.notificationPreview, l.quietHours]),
          sections: [
            SettingsSection(l.settingsAlerts, [
              if (AndroidKeepAlive.isSupported) ...[
                l.systemNotifications,
                l.connectionNotification,
              ],
              l.notificationPreview,
              l.quietHours,
              if (_quietHours.enabled) ...[l.quietHoursStart, l.quietHoursEnd],
            ], Builder(builder: _notifications)),
          ],
        ),
        SettingsCategory(
          id: SettingsId.privacyAndSecurity,
          title: l.settingsPrivacy,
          icon: Icons.shield_outlined,
          summary: l.settingsPrivacySummary,
          sections: [
            SettingsSection(l.settingsSharing, [
              ...PrivacyControls.titles(l, hasXmpp: hasXmpp, deviceInfo: false),
              l.awayWhenScreenOff,
            ], Builder(builder: (context) => _sharing(context, hasXmpp))),
            SettingsSection(
              l.settingsDeviceInfo,
              PrivacyControls.titles(
                l,
                hasXmpp: hasXmpp,
                deviceInfo: true,
              ).toList(),
              PrivacyControls(hasXmpp: hasXmpp, deviceInfo: true),
            ),
            SettingsSection(
              l.settingsMessageProtection,
              [
                l.removeTracking,
                if (hasXmpp) ...[
                  l.encryption,
                  l.defaultEncryption,
                  l.omemoBlindTrust,
                ],
              ],
              Builder(
                builder: (context) => _messageProtection(context, hasXmpp),
              ),
            ),
            SettingsSection(l.settingsProtection, [
              l.appLock,
              l.appLockMethod,
              l.appLockPassword,
              l.appLockDisguise,
              l.lockDelay,
              l.appLockNow,
              if (SecurityControls.supportsScreenshots) l.preventScreenshots,
            ], const SecurityControls()),
            SettingsSection(l.settingsStrangers, [
              l.strangerMessages,
              l.strangerInvites,
              l.strangerCalls,
              l.strangerAlerts,
            ], const StrangerControls()),
            SettingsSection(l.settingsCalls, [
              l.allowCalls,
              l.callRelay,
            ], const CallSettings()),
          ],
        ),
        SettingsCategory(
          id: SettingsId.storage,
          title: l.storageAndMedia,
          icon: Icons.storage_outlined,
          summary: l.joinLabels([
            l.cacheLimit,
            l.automaticLinkPreviews,
            l.previewMaxFileSize,
          ]),
          sections: [
            SettingsSection(l.settingsFiles, [
              l.cacheLimit,
              l.previewMaxFileSize,
              l.automaticLinkPreviews,
            ], Builder(builder: _files)),
            SettingsSection(l.settingsLocation, [
              l.mapPreviews,
              if (_mapSettings.enabled) l.mapTileServer,
            ], Builder(builder: _location)),
            if (hasXmpp)
              SettingsSection(l.settingsHistory, [
                l.historySyncTitle,
                l.automaticMessageDeletion,
              ], Builder(builder: _history)),
          ],
        ),
        if (network.isNotEmpty)
          SettingsCategory(
            id: SettingsId.network,
            title: l.settingsNetwork,
            icon: Icons.wifi,
            summary: l.joinLabels(network),
            sections: [
              SettingsSection(
                l.connection,
                network,
                Builder(builder: (context) => _network(context, hasXmpp)),
              ),
            ],
          ),
        SettingsCategory(
          id: SettingsId.dataManagement,
          title: l.settingsDataManagement,
          icon: Icons.folder_outlined,
          summary: l.joinLabels([
            l.storageSpace,
            l.migrationExport,
            l.migrationImport,
          ]),
          sections: [
            SettingsSection(l.files, [
              l.storageSpace,
              l.storageCache,
              l.storageSpaceSummary,
            ], Builder(builder: _storage)),
            SettingsSection(l.migrationTitle, [
              l.migrationImport,
              l.migrationExport,
            ], const MigrationSection()),
          ],
          keepAlive: true,
        ),
        if (kDebugMode && devLog.supported)
          SettingsCategory(
            id: SettingsId.developer,
            title: l.settingsDeveloper,
            icon: Icons.code,
            summary: l.settingsDeveloperSummary,
            sections: [
              SettingsSection(l.settingsLogs, [
                l.devLogMode,
                l.devLogExport,
              ], const DeveloperSection()),
            ],
          ),
        SettingsCategory(
          id: SettingsId.about,
          title: l.about,
          icon: Icons.info_outline,
          summary: l.appName,
          sections: [
            SettingsSection(
              l.appName,
              [viewLicenses],
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Padding(
                    padding: _rowPadding(context),
                    child: Text(
                      l.aboutBody,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text(viewLicenses),
                    onTap: () {
                      if (!AppLayout.isDesktop) {
                        showLicensePage(
                          context: context,
                          applicationName: l.appName,
                        );
                        return;
                      }
                      Navigator.of(context).push(
                        AppPageRoute<void>(
                          builder: (_) => const DesktopLicensesPage(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _appearance(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        Consumer(
          builder: (context, ref, _) {
            final pref = ref.watch(accentPreferenceProvider);
            final scheme = Theme.of(context).colorScheme;
            final swatch = pref.useDynamic ? scheme.primary : pref.fixed.swatch;
            final colour = pref.useDynamic
                ? l10n.themeColorDynamic
                : l10n.themeColorFixed;
            return ListTile(
              leading: Icon(Icons.palette_outlined, color: swatch),
              title: Text(l10n.themeColor),
              subtitle: SettingSubtitle(l10n.themeColorSummary, value: colour),
              trailing: pref.useDynamic
                  ? _DynamicAccentDot(color: swatch)
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _AccentDot(color: swatch),
                        Text(
                          '#${swatch.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
                          style: Theme.of(context).textTheme.labelSmall,
                        ),
                      ],
                    ),
              onTap: () => unawaited(_pickAccent(context, pref)),
            );
          },
        ),
        Consumer(
          builder: (context, ref, _) {
            return OptionField<ThemeMode>(
              tileIcon: Icons.brightness_6_outlined,
              title: l10n.themeMode,
              description: l10n.themeModeSummary,
              value: ref.watch(themeModeProvider),
              options: ThemeMode.values,
              label: (mode) => _themeModeLabel(l10n, mode),
              onChanged: (mode) => _saveSetting(
                ref.read(themeModeProvider.notifier).setMode(mode),
              ),
            );
          },
        ),
        const WallpaperSetting(),
        const _TextSizeSetting(),
        Consumer(
          builder: (context, ref, _) {
            return OptionField<String>(
              tileIcon: Icons.language,
              title: l10n.language,
              description: l10n.languageSummary,
              value: ref.watch(localeOverrideProvider)?.languageCode ?? '',
              options: const ['', 'en', 'zh'],
              label: (code) =>
                  _languageLabel(l10n, code.isEmpty ? null : Locale(code)),
              onChanged: (code) => _saveSetting(
                ref
                    .read(localeOverrideProvider.notifier)
                    .setOverride(localeFromPref(code.isEmpty ? null : code)),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _sharing(BuildContext context, bool hasXmpp) {
    final l10n = context.l10n;
    return Column(
      children: [
        PrivacyControls(hasXmpp: hasXmpp, deviceInfo: false),
        SwitchListTile(
          secondary: const Icon(Icons.bedtime_outlined),
          title: Text(l10n.awayWhenScreenOff),
          subtitle: Text(l10n.awayWhenScreenOffSummary),
          value: _awayWhenScreenOff,
          onChanged: (v) => _saveSetting(_setAwayWhenScreenOff(v)),
        ),
      ],
    );
  }

  Widget _messageProtection(BuildContext context, bool hasXmpp) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.link_off_outlined),
          title: Text(l10n.removeTracking),
          subtitle: Text(l10n.removeTrackingSummary),
          value: _removeTrackingEnabled,
          onChanged: (v) => _saveSetting(_setRemoveTracking(v)),
        ),
        if (hasXmpp) ...[
          Consumer(
            builder: (context, ref, _) {
              final current =
                  ref.watch(globalTrackProvider).value ?? Track.omemo;
              return OptionField<Track>(
                tileIcon: current.icon,
                tileIconColor: current == Track.none ? scheme.error : null,
                title: l10n.defaultEncryption,
                description: l10n.defaultEncryptionSummary,
                value: current,
                options: Track.values,
                leading: (track) => Icon(
                  track.icon,
                  color: track == Track.none ? scheme.error : scheme.primary,
                ),
                label: (track) => track.localizedShortLabel(l10n),
                optionSubtitle: (track) => track.localizedDescription(l10n),
                onChanged: (track) => _saveSetting(
                  ref
                      .read(settingsViewModelProvider.notifier)
                      .setGlobalEncryption(track),
                ),
              );
            },
          ),
          SwitchListTile(
            secondary: const Icon(Icons.shield_outlined),
            title: Text(l10n.omemoBlindTrust),
            subtitle: Text(l10n.omemoBlindTrustSummary),
            value: _omemoBlindTrust,
            onChanged: (v) => _saveSetting(_setOmemoBlindTrust(v)),
          ),
        ],
      ],
    );
  }

  Widget _display(
    BuildContext context,
    WidgetRef ref, {
    required bool hasXmpp,
    required bool showThreads,
    required bool showSwipe,
  }) {
    final l10n = context.l10n;
    return Column(
      children: [
        if (showSwipe)
          OptionField<ChatSwipeAction>(
            tileIcon: Icons.swipe_outlined,
            title: l10n.swipeAction,
            description: l10n.swipeActionSummary,
            value:
                ref.watch(chatSwipeActionProvider).value ??
                ChatSwipeAction.archive,
            options: ChatSwipeAction.values,
            label: (action) => _swipeActionLabel(l10n, action),
            onChanged: (action) => _saveSetting(
              saveChatSwipeAction(action).then((_) {
                if (context.mounted) ref.invalidate(chatSwipeActionProvider);
              }),
            ),
          ),
        SwitchListTile(
          secondary: const Icon(Icons.info_outline),
          title: Text(l10n.pinnedStatusMessage),
          subtitle: Text(l10n.pinnedStatusMessageSummary),
          value: ref.watch(pinnedStatusEnabledProvider).value ?? true,
          onChanged: (value) async {
            await _prefs.preferencesDao.setPinnedStatusMessageEnabled(value);
            if (context.mounted) {
              ref.invalidate(pinnedStatusEnabledProvider);
            }
          },
        ),
        if (hasXmpp) ...[
          SwitchListTile(
            secondary: const Icon(Icons.tag),
            title: Text(l10n.messageThreads),
            subtitle: Text(l10n.messageThreadsSummary),
            value: showThreads,
            onChanged: (v) => _saveSetting(
              ref.read(showThreadFeatureProvider.notifier).setEnabled(v),
            ),
          ),
          if (showThreads)
            SwitchListTile(
              secondary: const Icon(Icons.alt_route),
              title: Text(l10n.followThreadInRoom),
              subtitle: Text(l10n.followThreadInRoomSummary),
              value: ref.watch(followThreadInChannelProvider),
              onChanged: (v) => _saveSetting(
                ref.read(followThreadInChannelProvider.notifier).setEnabled(v),
              ),
            ),
        ],
      ],
    );
  }

  Widget _sending(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.image_outlined),
          title: Text(l10n.stickersAsImages),
          subtitle: Text(l10n.stickersAsImagesHint),
          value: ref.watch(stickersAsImagesProvider),
          onChanged: (v) => _saveSetting(
            ref.read(stickersAsImagesProvider.notifier).setEnabled(v),
          ),
        ),
        if (AppLayout.isDesktop)
          SwitchListTile(
            secondary: const Icon(Icons.keyboard_return),
            title: Text(l10n.sendWithEnter),
            subtitle: Text(l10n.sendWithEnterSummary),
            value: ref.watch(sendWithEnterProvider),
            onChanged: (v) => _saveSetting(
              ref.read(sendWithEnterProvider.notifier).setEnabled(v),
            ),
          ),
        _translation(context),
      ],
    );
  }

  Widget _management(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.inventory_2_outlined),
          title: Text(l10n.archivedConversations),
          subtitle: Text(l10n.archivedConversationsSummary),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => AppNavigator.of(context).openTaskForResult<void>(
            DesktopTask.archive,
            (_) => const ArchivePage(),
          ),
        ),
        ListTile(
          leading: const Icon(Icons.quickreply_outlined),
          title: Text(l10n.automatedSending),
          subtitle: Text(l10n.automationSummary),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => AppNavigator.of(context).openAutomation(),
        ),
      ],
    );
  }

  Widget _notifications(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    return Column(
      children: [
        if (AndroidKeepAlive.isSupported) const _AndroidNotificationSettings(),
        SwitchListTile(
          secondary: const Icon(Icons.notifications_active_outlined),
          title: Text(l10n.notificationPreview),
          subtitle: Text(l10n.notificationPreviewSummary),
          value: _notificationPreview,
          onChanged: (v) => _saveSetting(_setNotificationPreview(v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.do_not_disturb_on_outlined),
          title: Text(l10n.quietHours),
          subtitle: Text(l10n.quietHoursSummary),
          value: _quietHours.enabled,
          onChanged: (v) =>
              unawaited(_saveQuietHours(_quietHours.copyWith(enabled: v))),
        ),
        if (_quietHours.enabled) ...[
          ListTile(
            leading: const Icon(Icons.schedule),
            title: Text(l10n.quietHoursStart),
            subtitle: Text(l10n.quietHoursStartSummary),
            trailing: Text(
              _formatMinutes(_quietHours.startMinutes),
              style: theme.textTheme.labelLarge,
            ),
            onTap: () => unawaited(_pickQuietTime(start: true)),
          ),
          ListTile(
            leading: const Icon(Icons.schedule_outlined),
            title: Text(l10n.quietHoursEnd),
            subtitle: Text(l10n.quietHoursEndSummary),
            trailing: Text(
              _formatMinutes(_quietHours.endMinutes),
              style: theme.textTheme.labelLarge,
            ),
            onTap: () => unawaited(_pickQuietTime(start: false)),
          ),
        ],
      ],
    );
  }

  Widget _storage(BuildContext context) {
    final l10n = context.l10n;
    return ListTile(
      leading: const Icon(Icons.storage_outlined),
      title: Text(l10n.storageSpace),
      subtitle: Text(l10n.storageSpaceSummary),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => AppNavigator.of(context).openTaskForResult<void>(
        DesktopTask.storage,
        (_) => const StoragePage(),
      ),
    );
  }

  Widget _files(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.tune_outlined),
          title: Text(l10n.cacheLimit),
          subtitle: Text(l10n.cacheLimitHint),
          trailing: Text(
            _cacheLimitMb % 1024 == 0
                ? '${_cacheLimitMb ~/ 1024} GB'
                : '$_cacheLimitMb MB',
          ),
          onTap: _editCacheLimit,
        ),
        ListTile(
          leading: const Icon(Icons.download_outlined),
          title: Text(l10n.previewMaxFileSize),
          subtitle: SettingSubtitle(
            l10n.previewMaxFileSizeSummary,
            value: _previewLimitLabel(l10n, _previewMaxBytes),
          ),
          onTap: () => unawaited(_pickPreviewMax(context)),
        ),
        Consumer(
          builder: (context, ref, _) {
            return SwitchListTile(
              secondary: const Icon(Icons.link_outlined),
              title: Text(l10n.automaticLinkPreviews),
              subtitle: Text(l10n.automaticLinkPreviewsSummary),
              value: ref.watch(automaticLinkPreviewsProvider),
              onChanged: (v) => _saveSetting(
                ref.read(automaticLinkPreviewsProvider.notifier).setEnabled(v),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _location(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.map_outlined),
          title: Text(l10n.mapPreviews),
          subtitle: Text(l10n.mapPreviewsSummary),
          value: _mapSettings.enabled,
          onChanged: (v) => _saveSetting(_setMapPreviews(v)),
        ),
        if (_mapSettings.enabled)
          ListTile(
            leading: const Icon(Icons.dns_outlined),
            title: Text(l10n.mapTileServer),
            subtitle: SettingSubtitle(
              l10n.mapTileServerSummary,
              value: _mapSettings.tileTemplate,
            ),
            onTap: () => _saveSetting(_editMapTileServer(context)),
          ),
      ],
    );
  }

  Widget _history(BuildContext context) {
    final l10n = context.l10n;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.history),
          title: Text(l10n.historySyncTitle),
          subtitle: SettingSubtitle(
            l10n.historySyncSummary,
            value: _historySyncLabel(l10n, _historySync),
          ),
          onTap: () => unawaited(_pickHistorySync(context)),
        ),
        Consumer(
          builder: (context, ref, _) {
            final deletion = ref.watch(settingsViewModelProvider);
            return ListTile(
              leading: const Icon(Icons.auto_delete_outlined),
              title: Text(l10n.automaticMessageDeletion),
              subtitle: SettingSubtitle(
                l10n.automaticMessageDeletionSummary,
                value: _deletionLabel(l10n, deletion),
              ),
              onTap: () => unawaited(
                _pickAutomaticDeletion(
                  context,
                  deletion,
                  ref.read(settingsViewModelProvider.notifier),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  Widget _network(BuildContext context, bool hasXmpp) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final proxy = appNetwork.config;
    return Column(
      children: [
        // SOCKS5 is a TCP CONNECT proxy — browsers cannot use it.
        if (!kIsWeb)
          ListTile(
            leading: Icon(
              Icons.vpn_key_outlined,
              color: proxy.enabled ? scheme.primary : null,
            ),
            title: Text(l10n.socks5Proxy),
            subtitle: SettingSubtitle(
              l10n.socks5ProxySummary,
              value: proxy.enabled ? '${proxy.host}:${proxy.port}' : null,
            ),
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
            onTap: () => unawaited(_requestBatteryOptimizations(context)),
          ),
        if (hasXmpp)
          OptionField<ChannelDiscoveryMethod>(
            tileIcon: Icons.travel_explore_outlined,
            title: l10n.channelDiscoveryMethod,
            description: l10n.channelDiscoverySummary,
            value: _channelMethod,
            options: ChannelDiscoveryMethod.values,
            label: (method) => _channelLabel(l10n, method),
            onChanged: (method) =>
                _saveSetting(_setChannelDiscoveryMethod(method)),
          ),
      ],
    );
  }

  Widget _translation(BuildContext context) {
    final l10n = context.l10n;
    final prefs = _translationPrefs;
    final service = prefs != null && translationService.isConfigured(prefs)
        ? translationEngineLabel(l10n, prefs.engine)
        : null;
    return ListTile(
      leading: const Icon(Icons.translate),
      title: Text(l10n.translation),
      subtitle: SettingSubtitle(l10n.translationSummary, value: service),
      onTap: () async {
        await showTranslationSettingsSheet(context);
        if (mounted) await _reloadTranslationPrefs();
      },
    );
  }

  String _languageLabel(AppLocalizations l10n, Locale? override) {
    if (override == null) return l10n.systemDefault;
    if (override.languageCode == 'zh') return l10n.languageChineseSimplified;
    return l10n.languageEnglish;
  }

  String _deletionLabel(
    AppLocalizations l10n,
    AutomaticMessageDeletion value,
  ) => switch (value) {
    AutomaticMessageDeletion.untilClosed =>
      l10n.automaticMessageDeletionUntilClosed,
    AutomaticMessageDeletion.oneDay => l10n.durationDays(1),
    AutomaticMessageDeletion.oneWeek => l10n.durationOneWeek,
    AutomaticMessageDeletion.oneMonth => l10n.durationMonths(1),
    AutomaticMessageDeletion.threeMonths => l10n.durationMonths(3),
    AutomaticMessageDeletion.sixMonths => l10n.durationMonths(6),
    AutomaticMessageDeletion.oneYear => l10n.durationOneYear,
    AutomaticMessageDeletion.never => l10n.never,
  };

  String _swipeActionLabel(AppLocalizations l10n, ChatSwipeAction action) =>
      switch (action) {
        ChatSwipeAction.archive => l10n.archive,
        ChatSwipeAction.pin => l10n.pin,
        ChatSwipeAction.read => l10n.markRead,
        ChatSwipeAction.mute => l10n.mute,
      };

  String _channelLabel(AppLocalizations l10n, ChannelDiscoveryMethod method) =>
      method == ChannelDiscoveryMethod.localServer
      ? l10n.channelDiscoveryLocalServer
      : l10n.channelDiscoveryJabberNetwork;

  Future<void> _setChannelDiscoveryMethod(ChannelDiscoveryMethod chosen) async {
    await saveChannelDiscoveryMethod(chosen, _prefs);
    if (!mounted) return;
    setState(() => _channelMethod = chosen);
  }

  String _historySyncLabel(AppLocalizations l10n, HistorySyncSetting setting) {
    return switch (setting.mode) {
      HistorySyncMode.off => l10n.historySyncOff,
      HistorySyncMode.count => l10n.messageCount(setting.count),
      HistorySyncMode.days => _historySyncDaysLabel(l10n, setting.days),
    };
  }

  String _historySyncDaysLabel(AppLocalizations l10n, int days) {
    return switch (days) {
      7 => l10n.durationOneWeek,
      30 || 90 || 180 => l10n.durationMonths(days ~/ 30),
      365 => l10n.durationOneYear,
      _ => l10n.durationDays(days),
    };
  }

  Future<void> _pickHistorySync(BuildContext context) async {
    final l10n = context.l10n;
    final chosen = await editSetting<HistorySyncSetting>(
      context,
      title: l10n.historySyncTitle,
      current: _historySync,
      editor: (draft, update) => Column(
        children: [
          for (final mode in HistorySyncMode.values)
            PickerOption(
              title: Text(switch (mode) {
                HistorySyncMode.off => l10n.historySyncOff,
                HistorySyncMode.count => l10n.historySyncByCount,
                HistorySyncMode.days => l10n.historySyncByDays,
              }),
              selected: draft.mode == mode,
              onTap: () => update(draft.copyWith(mode: mode)),
              detail: switch (mode) {
                HistorySyncMode.off => null,
                HistorySyncMode.count => SettingSlider(
                  options: HistorySyncSetting.countOptions,
                  value: draft.count,
                  label: l10n.messageCount,
                  onChanged: (count) => update(draft.copyWith(count: count)),
                ),
                HistorySyncMode.days => SettingSlider(
                  options: HistorySyncSetting.dayOptions,
                  value: draft.days,
                  label: (days) => _historySyncDaysLabel(l10n, days),
                  onChanged: (days) => update(draft.copyWith(days: days)),
                ),
              },
            ),
        ],
      ),
    );
    if (chosen == null || !mounted) return;
    await saveHistorySyncSetting(_prefs, chosen);
    if (!mounted) return;
    setState(() => _historySync = chosen);
  }

  Future<void> _pickAutomaticDeletion(
    BuildContext context,
    AutomaticMessageDeletion current,
    SettingsViewModel vm,
  ) async {
    final l10n = context.l10n;
    final chosen = await editSetting<AutomaticMessageDeletion>(
      context,
      title: l10n.automaticMessageDeletion,
      current: current,
      editor: (draft, update) => SettingSlider(
        options: AutomaticMessageDeletion.values,
        value: draft,
        label: (option) => _deletionLabel(l10n, option),
        onChanged: update,
      ),
    );
    if (chosen == null || !mounted) return;
    await vm.setAutomaticMessageDeletion(chosen);
  }

  Future<void> _pickAccent(
    BuildContext context,
    AccentPreference current,
  ) async {
    final l10n = context.l10n;
    final notices = AppNotice.of(context);
    final dynamicSwatch = Theme.of(context).colorScheme.primary;
    final chosen = await pickGrid<AccentPreference>(
      context: context,
      title: l10n.themeColor,
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: _DynamicAccentDot(color: dynamicSwatch),
                title: Text(l10n.themeColorDynamic),
                subtitle: Text(l10n.themeColorDynamicSummary),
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
                          border: !current.useDynamic && current.fixed == option
                              ? Border.all(
                                  color: Theme.of(ctx).colorScheme.onSurface,
                                  width: 3,
                                )
                              : null,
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
      notices.warning(l10n.themeColorDynamicUnavailable);
    }
  }

  String _previewLimitLabel(AppLocalizations l10n, int bytes) {
    return switch (bytes) {
      0 => l10n.autoDownloadDisabled,
      262144 => '256 KiB',
      524288 => '512 KiB',
      1048576 => '1 MiB',
      5242880 => '5 MiB',
      10485760 => '10 MiB',
      26214400 => '25 MiB',
      _ => l10n.autoDownloadDisabled,
    };
  }

  Future<void> _pickPreviewMax(BuildContext context) async {
    final l10n = context.l10n;
    final chosen = await editSetting<int>(
      context,
      title: l10n.previewMaxFileSize,
      current: _previewMaxBytes,
      editor: (draft, update) => SettingSlider(
        options: previewMaxFileSizeChoices,
        value: draft,
        label: (option) => _previewLimitLabel(l10n, option),
        onChanged: update,
      ),
    );
    if (chosen == null || chosen == _previewMaxBytes || !mounted) return;
    await savePreviewMaxFileSize(chosen, _prefs);
    if (!mounted) return;
    setState(() => _previewMaxBytes = chosen);
  }
}

class _AndroidNotificationSettings extends ConsumerWidget {
  const _AndroidNotificationSettings();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final access = ref.watch(androidNotificationAccessProvider).asData?.value;
    Future<void> open({required bool connection}) async {
      final opened = await AndroidKeepAlive.openNotificationSettings(
        connection: connection,
      );
      if (!opened && context.mounted) {
        AppNotice.of(context).error(l.androidNotificationSettingsFailed);
      }
    }

    String status(bool enabled) =>
        enabled ? l.androidNotificationsOn : l.androidNotificationsOff;
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.notifications_outlined),
          title: Text(l.systemNotifications),
          subtitle: access == null ? null : Text(status(access.enabled)),
          trailing: const Icon(Icons.open_in_new),
          onTap: () => open(connection: false),
        ),
        if (access?.connectionEnabled case final enabled?)
          ListTile(
            leading: const Icon(Icons.sync_outlined),
            title: Text(l.connectionNotification),
            subtitle: Text(
              access!.enabled ? status(enabled) : l.androidNotificationsBlocked,
            ),
            trailing: const Icon(Icons.open_in_new),
            onTap: () => open(connection: access.enabled),
          ),
      ],
    );
  }
}

// Standalone content spans the same inset as the icons and trailing actions.
EdgeInsetsGeometry _rowPadding(BuildContext context) =>
    ListTileTheme.of(context).contentPadding ?? AppDimens.listTilePadding;

class _TextSizeSetting extends ConsumerWidget {
  const _TextSizeSetting();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final size = ref.watch(textSizeProvider);
    String label(AppTextSize value) {
      final name = switch (value) {
        AppTextSize.small => l10n.textSizeSmall,
        AppTextSize.large => l10n.textSizeLarge,
        AppTextSize.extraLarge => l10n.textSizeExtraLarge,
        AppTextSize.normal => l10n.textSizeDefault,
      };
      return '$name (${(value.scale * 100).round()}%)';
    }

    void update(AppTextSize value) =>
        unawaited(ref.read(textSizeProvider.notifier).setSize(value));

    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.format_size),
          title: Text(l10n.textSize),
          subtitle: SettingSubtitle(l10n.textSizeSummary, value: label(size)),
          trailing: IconButton(
            tooltip: l10n.reset,
            icon: const Icon(Icons.restore),
            onPressed: size == AppTextSize.normal
                ? null
                : () => update(AppTextSize.normal),
          ),
        ),
        Padding(
          padding: _rowPadding(context),
          child: Row(
            children: [
              ExcludeSemantics(
                child: Text(
                  'A',
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              Expanded(
                child: Semantics(
                  label: l10n.textSize,
                  child: SettingSlider<AppTextSize>(
                    showLabels: false,
                    options: AppTextSize.values,
                    value: size,
                    label: label,
                    onChanged: update,
                  ),
                ),
              ),
              ExcludeSemantics(
                child: Text('A', style: Theme.of(context).textTheme.titleLarge),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AccentDot extends StatelessWidget {
  const _AccentDot({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 22,
      height: 22,
      decoration: BoxDecoration(color: color, shape: BoxShape.circle),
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
            width: 24,
            height: 24,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          Icon(
            Icons.auto_awesome,
            size: 12,
            color: Theme.of(context).colorScheme.onPrimary,
          ),
        ],
      ),
    );
  }
}
