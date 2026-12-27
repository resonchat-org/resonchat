// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Dialogs for choosing a sending mode and confirming plaintext.
//
// Both dialogs tell the user a true consequence and let them decide. Neither
// one blocks them, and neither one decides for them. What they must not do is
// soften the consequence into something that reads as "probably fine", because
// a user who cannot tell that their contact will not be able to read the
// message will simply send it.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/track_label.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_advice.dart';
import 'package:resonchat/protocols/xmpp/encryption/track_resolver.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/protocols/xmpp/resolve.dart';
import 'package:resonchat/state/xmpp/contacts.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/navigation/app_navigator.dart';
import 'package:resonchat/ui_core/windows/adaptive_form.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/contacts/xmpp/block_dialog.dart';
import 'package:resonchat/ui_features/security/xmpp/security_page.dart';
import 'package:resonchat/ui_features/security/xmpp/track_presentation.dart';

/// The banner shown when a contact's capabilities changed.
///
/// Two shapes, because the two directions are not equally urgent. An upgrade
/// is a quiet offer the user can decline forever. A downgrade that breaks the
/// chosen track is stated plainly, because the alternative to reading it is a
/// message that silently fails to send.
class TrackAdviceBanner extends StatelessWidget {
  const TrackAdviceBanner({
    super.key,
    required this.advice,
    required this.onSwitch,
    required this.onDismiss,
  });

  final TrackAdvice advice;
  final VoidCallback onSwitch;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final urgent = advice.blocked != null;
    return Material(
      color: urgent
          ? theme.colorScheme.errorContainer
          : theme.colorScheme.surfaceContainerHighest,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Icon(
              urgent ? Icons.warning_amber_rounded : Icons.shield,
              size: 18,
              color: urgent
                  ? theme.colorScheme.onErrorContainer
                  : theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                advice.localizedMessage(l10n),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: urgent
                      ? theme.colorScheme.onErrorContainer
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            TextButton(
              onPressed: onSwitch,
              child: Text(l10n.switchToTrack(advice.suggestion.label)),
            ),
            IconButton(
              onPressed: onDismiss,
              icon: const Icon(Icons.close, size: 18),
              tooltip: l10n.close,
              color: urgent
                  ? theme.colorScheme.onErrorContainer
                  : theme.colorScheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }
}

/// The track picker: the user's protocol choice for one conversation.
///
/// Shows every track with its consequences so the user can make an explicit
/// choice, including when the current device list is incomplete.
///
/// The banner at the top says whether the peer can read the current choice —
/// and it says it without changing the selection. A contact's capabilities
/// changing is information, not a decision.
Future<void> showTrackPicker(
  BuildContext context,
  WidgetRef ref,
  String chatJid, {
  required bool isGroup,
}) async {
  // Keep the choice independent of device discovery. Persist using the
  // caller's ref since the panel is disposed as soon as it returns.
  final choice = await showAdaptivePanel<({Track? track})>(
    context: context,
    size: FormSize.large,
    scrollable: false,
    title: context.l10n.encryptionForThisChat,
    builder: (context) => _TrackPicker(chatJid: chatJid, isGroup: isGroup),
  );
  if (choice != null && ref.context.mounted) {
    await setChatTrack(ref, chatJid, choice.track);
  }
}

class _TrackPicker extends ConsumerWidget {
  const _TrackPicker({required this.chatJid, required this.isGroup});

  final String chatJid;
  final bool isGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(chatTrackProvider(chatJid)).value;
    final global = ref.watch(globalTrackProvider).value ?? Track.standard;
    final override = ref.watch(chatTrackOverrideProvider(chatJid)).value;
    final resolution = current == null
        ? null
        : ref
              .watch(chatTrackResolutionProvider((chatJid, isGroup, current)))
              .value;
    final theme = Theme.of(context);
    final l10n = context.l10n;

    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (resolution != null && !resolution.canSend)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                child: Text(
                  '${resolution.blocked!.localizedConsequence(l10n)} '
                  '${l10n.messagesOnTrackWillAsk(resolution.track.label)}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.error,
                  ),
                ),
              ),
            for (final track in Track.values)
              _TrackOption(
                track: track,
                selected: track == current,
                // Marked "default" rather than "selected" when no override
                // exists, so it stays visible that clearing the override is a
                // choice with its own consequences.
                inherited: override == null && track == global,
                onTap: () => Navigator.of(context).pop((track: track)),
              ),
            const SizedBox(height: 8),
            if (override != null)
              TextButton(
                onPressed: () => Navigator.of(context).pop((track: null)),
                child: Text(l10n.useGlobalDefault(global.label)),
              ),
            const SizedBox(height: 12),
            if (!isGroup)
              BlockContactTile(
                contact: resolveChatKey(chatJid).jid,
                blocked: ref.watch(isBlockedProvider(chatJid)),
                onToggle: () async {
                  final messenger = ScaffoldMessenger.of(context);
                  final wasBlocked = ref.read(isBlockedProvider(chatJid));
                  Navigator.of(context).pop();
                  await toggleBlocked(chatJid, currentlyBlocked: wasBlocked);
                  messenger.showSnackBar(
                    SnackBar(
                      content: Text(
                        wasBlocked
                            ? l10n.contactUnblockedDetails
                            : l10n.contactBlockedDetails,
                      ),
                    ),
                  );
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

class _TrackOption extends StatelessWidget {
  const _TrackOption({
    required this.track,
    required this.selected,
    required this.inherited,
    required this.onTap,
  });

  final Track track;
  final bool selected;
  final bool inherited;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    return ListTile(
      leading: Icon(
        track.icon,
        color: track == Track.none ? theme.colorScheme.error : null,
      ),
      title: Text('${track.label}  ${track.localizedDescription(l10n)}'),
      subtitle: inherited ? Text(l10n.currentlyYourGlobalDefault) : null,
      trailing: selected
          ? Icon(Icons.check, color: theme.colorScheme.primary)
          : null,
      selected: selected,
      onTap: onTap,
    );
  }
}

/// Asks the user what to do when their chosen track cannot be used.
///
/// Returns the track to send on instead, or null to cancel. There is no
/// "send anyway" button here: falling through to another track is the user's
/// call, and pressing cancel leaves the text in the box.
Future<Track?> askTrackSubstitute(
  BuildContext context, {
  required TrackBlocked blocked,
  required Track alternative,
}) {
  final l10n = context.l10n;
  return showAdaptiveForm<Track>(
    size: FormSize.confirmation,
    context: context,
    builder: (context) => AdaptiveDialog(
      title: Text(blocked.localizedTitle(l10n)),
      content: Text(
        '${blocked.localizedConsequence(l10n)}\n\n'
        '${blocked.localizedOutcome(l10n)}',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(alternative),
          child: Text(l10n.sendWithTrack(alternative.label)),
        ),
      ],
    ),
  );
}

/// Confirms a choice of plaintext, then returns true if the user agreed.
///
/// Called every time plaintext is selected, not once per conversation. The
/// consequence is per message and depends on who is on the other end, and a
/// confirmation the user has already dismissed teaches them that the prompt
/// is not a real question.
Future<bool> confirmPlaintext(
  BuildContext context, {
  required String contact,
  required Track alternative,
}) async {
  final l10n = context.l10n;
  final agreed = await showAdaptiveForm<bool>(
    size: FormSize.confirmation,
    context: context,
    builder: (context) => AdaptiveDialog(
      title: Text(l10n.sendWithoutEncryption),
      content: Text(l10n.sendWithoutEncryptionBody(contact, alternative.label)),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(context).colorScheme.error,
          ),
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(l10n.sendInTheClear),
        ),
      ],
    ),
  );
  return agreed ?? false;
}

/// Dialog hooks for [ChatViewModel.resolveTrackForSend]. Both answer "no"
/// once this page is gone, so nothing is sent without a decision.
ChatTrackConfirm sendConfirmation(
  BuildContext context, {
  required String chatJid,
}) => ChatTrackConfirm(
  confirmPlaintext: ({required contact, required alternative}) async =>
      context.mounted &&
      await confirmPlaintext(
        context,
        contact: contact,
        alternative: alternative,
      ),
  askTrackSubstitute: ({required blocked, required alternative}) async =>
      context.mounted
      ? await askTrackSubstitute(
          context,
          blocked: blocked,
          alternative: alternative,
        )
      : null,
  reviewTrust: () async {
    if (!context.mounted) return false;
    final result = await AppNavigator.of(context).openTaskForResult<bool>(
      DesktopTask.security,
      (_) => SecurityPage(chatJid: chatJid),
    );
    return result == true;
  },
);
