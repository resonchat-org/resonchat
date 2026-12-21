// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Edit own nickname (XEP-0172) and avatar (XEP-0084), Conversations
// EditAccountActivity + PublishProfilePictureActivity.
// OMEMO fingerprint / regenerate / clear-other-devices match EditAccountActivity.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:moxxmpp/moxxmpp.dart' show PresenceShow;

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/domain/account/account.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account_store.dart';
import 'package:resonchat/protocols/xmpp/account_share_uri.dart';
import 'package:resonchat/protocols/xmpp/config.dart';
import 'package:resonchat/protocols/xmpp/session.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui/accounts/account_identity_editor.dart';
import 'package:resonchat/ui/accounts/xmpp/account_profile_viewmodel.dart';
import 'package:resonchat/ui/avatar/avatar_editor.dart';
import 'package:resonchat/ui/avatar/contact_avatar.dart';
import 'package:resonchat/ui/avatar/presence_status_dot.dart';
import 'package:resonchat/ui/contacts/xmpp/blocked_contacts_page.dart';
import 'package:resonchat/ui/dialogs/confirmation_dialog.dart';
import 'package:resonchat/ui/expressive.dart';
import 'package:resonchat/ui/security/xmpp/fingerprint_box.dart';
import 'package:resonchat/ui/security/xmpp/fingerprint_trust_tile.dart';
import 'package:resonchat/ui/theme.dart';

class AccountProfilePage extends ConsumerStatefulWidget {
  const AccountProfilePage({super.key, required this.accountId});

  final String accountId;

  @override
  ConsumerState<AccountProfilePage> createState() => _AccountProfilePageState();
}

class _AccountProfilePageState extends ConsumerState<AccountProfilePage> {
  final _status = TextEditingController();
  bool _statusEdited = false;

  StoredAccount? get _account {
    for (final a in accountHub.accounts) {
      if (a.id == widget.accountId) return a;
    }
    return null;
  }

  AccountProfileViewModel get _model =>
      ref.read(accountProfileViewModelProvider(widget.accountId).notifier);

  @override
  void initState() {
    super.initState();
    unawaited(_loadStatus());
  }

  Future<void> _loadStatus() async {
    final session = accountHub.xmppSession(widget.accountId);
    final note = session?.xmpp.ownStatus ?? '';
    if (!mounted || _statusEdited) return;
    _status.text = note;
  }

  @override
  void dispose() {
    _status.dispose();
    super.dispose();
  }

  Future<void> _changePassword() async {
    final l10n = context.l10n;
    final account = _account;
    final session = accountHub.xmppSession(widget.accountId);
    if (account == null ||
        session == null ||
        session.xmpp.state != ConnectionStatus.connected) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.notConnectedTryAgain)));
      return;
    }
    final submitted = await showDialog<({String current, String next})>(
      context: context,
      builder: (ctx) => _ChangePasswordDialog(
        currentPassword: (account.config as XmppConfig).password,
      ),
    );
    if (submitted == null || !mounted) return;
    final ok = await accountHub.changeAccountPassword(
      widget.accountId,
      submitted.next,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? l10n.passwordChanged : l10n.couldNotChangePassword),
      ),
    );
  }

  Future<void> _copyFingerprint(String? fp) async {
    if (fp == null || fp.isEmpty) return;
    // monocles copies the raw hex (no spaces); peers often paste that.
    await Clipboard.setData(
      ClipboardData(text: fp.replaceAll(RegExp(r'\s+'), '').toLowerCase()),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(context.l10n.fingerprintCopied)));
  }

  Future<void> _confirmRegenerate({required bool pq}) async {
    final l10n = context.l10n;
    if (!_model.omemoConnected) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.omemoConnectRequired)));
      return;
    }
    final title = l10n.regenerateKey;
    final desc = pq
        ? l10n.regenerateOmemo2KeyDesc
        : l10n.regenerateOmemoKeyDesc;
    final ok = await showConfirmationDialog(
      context,
      title: title,
      body: desc,
      actionLabel: title,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final saved = await _model.regenerateKeys(pq: pq);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved
              ? (pq ? l10n.omemo2KeyRegenerated : l10n.omemoKeyRegenerated)
              : (pq
                    ? l10n.omemo2KeyRegenerateFailed
                    : l10n.omemoKeyRegenerateFailed),
        ),
      ),
    );
  }

  Future<void> _confirmClearDevices({required bool pq}) async {
    final l10n = context.l10n;
    if (!_model.omemoConnected) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.omemoConnectRequired)));
      return;
    }
    final title = pq
        ? l10n.clearOtherOmemo2Devices
        : l10n.clearOtherOmemoDevices;
    final desc = pq
        ? l10n.clearOtherOmemo2DevicesDesc
        : l10n.clearOtherOmemoDevicesDesc;
    final ok = await showConfirmationDialog(
      context,
      title: title,
      body: desc,
      actionLabel: l10n.accept,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final saved = await _model.wipeOtherDevices(pq: pq);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          saved
              ? (pq ? l10n.omemo2DevicesCleared : l10n.omemoDevicesCleared)
              : (pq
                    ? l10n.omemo2DevicesClearFailed
                    : l10n.omemoDevicesClearFailed),
        ),
      ),
    );
  }

  Future<void> _pickAvatar() async {
    final l10n = context.l10n;
    final picked = await pickAvatar(context);
    if (picked == null || !mounted) return;
    final bytes = picked.bytes;
    final ok = await _model.publishAvatar(bytes);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? l10n.avatarPublished : l10n.avatarPublishFailed),
      ),
    );
  }

  Future<void> _saveStatus() async {
    final l10n = context.l10n;
    final ok = await _model.saveStatusMessage(_status.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok ? l10n.statusMessageSaved : l10n.statusMessageSaveFailed,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final ui = ref.watch(accountProfileViewModelProvider(widget.accountId));
    final session = ref.watch(accountSessionProvider(widget.accountId));
    return ListenableBuilder(
      listenable: accountHub,
      builder: (context, _) {
        final account = _account;
        if (account == null) {
          return ExpressiveScaffold(
            title: l10n.editProfile,
            body: ExpressiveEmptyState(
              icon: Icons.person_off_outlined,
              title: l10n.noAccountsYet,
            ),
          );
        }
        final shareUri = accountShareUri(
          bareJid: account.userId,
          deviceId: ui.deviceId,
          legacyFingerprint: ui.legacyFingerprint,
          omemo2ClassicalFingerprint: ui.omemo2ClassicalFingerprint,
          hybridFingerprint: ui.hybridFingerprint,
        );
        final scheme = Theme.of(context).colorScheme;
        return Scaffold(
          backgroundColor: scheme.surface,
          appBar: AppBar(title: Text(l10n.editProfile)),
          body: ExpressiveBackdrop(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 40),
              children: [
                ExpressiveEntrance(
                  child: ExpressiveCard(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    padding: const EdgeInsets.fromLTRB(20, 24, 20, 18),
                    radius: 28,
                    child: Column(
                      children: [
                        Padding(
                          padding: avatarCameraBadgePadding(48),
                          child: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              if (ui.avatarPreview != null)
                                ClipOval(
                                  child: Image.memory(
                                    ui.avatarPreview!,
                                    width: 96,
                                    height: 96,
                                    fit: BoxFit.cover,
                                  ),
                                )
                              else
                                ContactAvatar(
                                  accountId: account.id,
                                  jid: account.userId,
                                  title: account.label,
                                  radius: 48,
                                ),
                              AvatarCameraBadge(
                                avatarRadius: 48,
                                tooltip: l10n.changeAvatar,
                                onPressed: ui.busy
                                    ? null
                                    : () => unawaited(_pickAvatar()),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          account.label,
                          style: const TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 12),
                        AccountIdentityEditor(
                          account: account,
                          shareUri: shareUri,
                          enabled: !ui.busy,
                        ),
                      ],
                    ),
                  ),
                ),
                ExpressiveSectionLabel(l10n.editProfile),
                ExpressiveEntrance(
                  index: 1,
                  child: ExpressiveCard(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    padding: const EdgeInsets.all(16),
                    child: TextField(
                      controller: _status,
                      enabled: !ui.busy,
                      maxLength: 140,
                      decoration: InputDecoration(
                        labelText: l10n.statusMessage,
                        hintText: l10n.statusMessageHint,
                        prefixIcon: const Icon(Icons.mood_outlined),
                        suffixIcon: IconButton(
                          tooltip: l10n.save,
                          onPressed: ui.busy
                              ? null
                              : () => unawaited(_saveStatus()),
                          icon: const Icon(Icons.check),
                        ),
                      ),
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => _statusEdited = true,
                      onSubmitted: (_) => unawaited(_saveStatus()),
                    ),
                  ),
                ),
                ExpressiveSectionLabel(l10n.actions),
                ExpressiveEntrance(
                  index: 2,
                  child: ExpressiveGroup(
                    dividers: true,
                    children: [
                      ExpressiveTile(
                        icon: Icons.key_outlined,
                        title: l10n.changePassword,
                        subtitle: l10n.changePasswordSummary,
                        onTap: ui.busy
                            ? null
                            : () => unawaited(_changePassword()),
                      ),
                      ExpressiveTile(
                        icon: Icons.block_outlined,
                        title: l10n.blockedContacts,
                        subtitle: l10n.blockedContactsSummary,
                        onTap: ui.busy
                            ? null
                            : () {
                                Navigator.of(context).push<void>(
                                  MaterialPageRoute<void>(
                                    builder: (_) => BlockedContactsPage(
                                      accountId: widget.accountId,
                                    ),
                                  ),
                                );
                              },
                      ),
                      if (session is XmppSession) PeerTranslationTile(session),
                    ],
                  ),
                ),
                ExpressiveSectionLabel(
                  l10n.presenceStatus,
                  icon: Icons.circle_outlined,
                ),
                ExpressiveEntrance(
                  index: 3,
                  child: ExpressiveGroup(
                    children: [
                      _PresencePicker(
                        accountId: widget.accountId,
                        enabled: !ui.busy,
                        onSelected: _model.setPresence,
                      ),
                    ],
                  ),
                ),
                ExpressiveSectionLabel(
                  l10n.omemoEncryption,
                  icon: Icons.lock_outline,
                ),
                ExpressiveEntrance(
                  index: 4,
                  child: ExpressiveGroup(
                    dividers: true,
                    children: [
                      ListTile(
                        leading: const ExpressiveIconBadge(
                          icon: Icons.smartphone_outlined,
                        ),
                        title: Text(l10n.thisDeviceId('${ui.deviceId ?? '—'}')),
                      ),
                    ],
                  ),
                ),
                // monocles EditAccount: both stacks shown separately, never merged.
                // Regenerate sits under the fingerprint it replaces.
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 8, 24, 4),
                  child: Text(
                    l10n.omemo2Fingerprint,
                    style: context.appText.caption,
                  ),
                ),
                if (ui.hybridFingerprint != null)
                  ExpressiveCard(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    padding: const EdgeInsets.all(12),
                    child: FingerprintBox(
                      fingerprint: ui.hybridFingerprint!,
                      margin: EdgeInsets.zero,
                      enabled: !ui.busy,
                      onCopy: () =>
                          unawaited(_copyFingerprint(ui.hybridFingerprint)),
                    ),
                  ),
                ExpressiveGroup(
                  children: [
                    ExpressiveTile(
                      icon: Icons.refresh,
                      title: l10n.regenerateKey,
                      onTap: ui.busy
                          ? null
                          : () => unawaited(_confirmRegenerate(pq: true)),
                    ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 10, 24, 4),
                  child: Text(
                    l10n.omemoLegacyFingerprint,
                    style: context.appText.caption,
                  ),
                ),
                if (ui.legacyFingerprint != null)
                  ExpressiveCard(
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    padding: const EdgeInsets.all(12),
                    child: FingerprintBox(
                      fingerprint: ui.legacyFingerprint!,
                      margin: EdgeInsets.zero,
                      enabled: !ui.busy,
                      onCopy: () =>
                          unawaited(_copyFingerprint(ui.legacyFingerprint)),
                    ),
                  ),
                ExpressiveGroup(
                  children: [
                    ExpressiveTile(
                      icon: Icons.refresh,
                      title: l10n.regenerateKey,
                      onTap: ui.busy
                          ? null
                          : () => unawaited(_confirmRegenerate(pq: false)),
                    ),
                  ],
                ),
                ExpressiveSectionLabel(
                  l10n.otherOwnDevices,
                  icon: Icons.devices_other,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 6),
                  child: Text(
                    l10n.otherOwnDevicesIntro,
                    style: context.appText.caption,
                  ),
                ),
                if (ui.otherDevices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 6, 24, 6),
                    child: Text(
                      l10n.noOtherOwnDevices,
                      style: context.appText.helper,
                    ),
                  )
                else
                  ExpressiveGroup(
                    dividers: true,
                    children: [
                      for (final row in ui.otherDevices)
                        FingerprintTrustTile(
                          row: row,
                          margin: EdgeInsets.zero,
                          enabled: !ui.busy,
                          onCopy: () =>
                              unawaited(_copyFingerprint(row.shownFingerprint)),
                          onTrustChanged: (v) =>
                              unawaited(_model.setOtherDeviceTrust(row, v)),
                        ),
                    ],
                  ),
                ExpressiveGroup(
                  dividers: true,
                  children: [
                    ExpressiveTile(
                      icon: Icons.devices_other,
                      iconColor: scheme.primary,
                      title: l10n.clearOtherOmemoDevices,
                      onTap: ui.busy
                          ? null
                          : () => unawaited(_confirmClearDevices(pq: false)),
                    ),
                    ExpressiveTile(
                      icon: Icons.devices_other,
                      iconColor: scheme.primary,
                      title: l10n.clearOtherOmemo2Devices,
                      onTap: ui.busy
                          ? null
                          : () => unawaited(_confirmClearDevices(pq: true)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// RFC 6121 `<show/>` picker. The selected show is published by the view model.
class _PresencePicker extends StatefulWidget {
  const _PresencePicker({
    required this.accountId,
    required this.enabled,
    required this.onSelected,
  });

  final String accountId;
  final bool enabled;
  final Future<void> Function(PresenceShow show) onSelected;

  @override
  State<_PresencePicker> createState() => _PresencePickerState();
}

class _PresencePickerState extends State<_PresencePicker> {
  static const _options = <PresenceShow>[
    PresenceShow.online,
    PresenceShow.chat,
    PresenceShow.away,
    PresenceShow.xa,
    PresenceShow.dnd,
  ];

  late PresenceShow _current;

  @override
  void initState() {
    super.initState();
    _current =
        accountHub.xmppSession(widget.accountId)?.xmpp.ownShow ??
        PresenceShow.chat;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final session = accountHub.xmppSession(widget.accountId);

    String label(PresenceShow show) => switch (show) {
      PresenceShow.online => l10n.presenceOnline,
      PresenceShow.chat => l10n.presenceChat,
      PresenceShow.away => l10n.presenceAway,
      PresenceShow.xa => l10n.presenceXa,
      PresenceShow.dnd => l10n.presenceDnd,
    };

    return Column(
      children: [
        for (final show in _options)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: PresenceStatusDot.colorFor(show),
              ),
            ),
            title: Text(label(show)),
            trailing: _current == show
                ? Icon(Icons.check, color: context.appColors.accent)
                : null,
            onTap: !widget.enabled || session == null
                ? null
                : () => unawaited(_set(show)),
          ),
      ],
    );
  }

  Future<void> _set(PresenceShow show) async {
    await widget.onSelected(show);
    if (mounted) setState(() => _current = show);
  }
}

/// Conversations `ChangePasswordActivity`: current password must match the
/// one stored for this account, and the new one must not be empty.
class _ChangePasswordDialog extends StatefulWidget {
  const _ChangePasswordDialog({required this.currentPassword});

  final String currentPassword;

  @override
  State<_ChangePasswordDialog> createState() => _ChangePasswordDialogState();
}

class _ChangePasswordDialogState extends State<_ChangePasswordDialog> {
  final _current = TextEditingController();
  final _next = TextEditingController();
  String? _currentError;
  String? _nextError;

  @override
  void dispose() {
    _current.dispose();
    _next.dispose();
    super.dispose();
  }

  void _submit() {
    final l10n = context.l10n;
    final current = _current.text;
    final next = _next.text;
    String? currentError;
    String? nextError;
    if (current != widget.currentPassword) {
      currentError = l10n.currentPasswordWrong;
    }
    if (next.trim().isEmpty) {
      nextError = l10n.passwordShouldNotBeEmpty;
    }
    if (currentError != null || nextError != null) {
      setState(() {
        _currentError = currentError;
        _nextError = nextError;
      });
      return;
    }
    Navigator.pop(context, (current: current, next: next));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      title: Text(l10n.changePassword),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _current,
            obscureText: true,
            autofocus: true,
            decoration: InputDecoration(
              labelText: l10n.currentPassword,
              errorText: _currentError,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _next,
            obscureText: true,
            decoration: InputDecoration(
              labelText: l10n.newPassword,
              errorText: _nextError,
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        TextButton(onPressed: _submit, child: Text(l10n.changePassword)),
      ],
    );
  }
}

class PeerTranslationTile extends ConsumerWidget {
  const PeerTranslationTile(this.session, {super.key});
  final XmppSession session;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = peerTranslationProvider(session);
    final current = ref.watch(provider);
    final l = context.l10n;
    return SwitchListTile(
      secondary: const Icon(Icons.g_translate_outlined),
      title: Text(l.peertransAdminsOnly),
      subtitle: Text(l.peertransAdminsOnlySummary),
      value: current.valueOrNull ?? false,
      onChanged: current.hasValue && !current.isLoading
          ? (value) async {
              try {
                await session.db.setPeertransAdminsOnly(value);
                if (context.mounted) ref.invalidate(provider);
              } catch (_) {
                if (!context.mounted) return;
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(l.operationFailed)));
              }
            }
          : null,
    );
  }
}
