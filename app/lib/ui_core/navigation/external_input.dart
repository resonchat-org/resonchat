// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:app_links/app_links.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:moxxmpp/moxxmpp.dart' show XmppUri;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/protocols/xmpp/account_share_uri.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_core/navigation/shared_draft.dart';
import 'package:resonchat/ui_features/chat/xmpp/uri_actions.dart';
import 'package:resonchat/ui_features/chats/batch_review.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';
import 'package:resonchat/ui_features/contacts/matrix/matrix_link.dart';

export 'package:resonchat/ui_core/navigation/shared_draft.dart';

class ExternalInput {
  ExternalInput(this.context) {
    if (kIsWeb) return;
    links = AppLinks().stringLinkStream.listen(
      _enqueueLink,
      onError: (Object _) {},
    );

    AppLock.instance.addListener(check);
    if (android) shareChannel.setMethodCallHandler((_) async => check());
    check();
  }
  final BuildContext context;
  final queue = <Object>[];
  StreamSubscription<String>? links;
  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool busy = false, again = false, closed = false;
  bool get _active => !closed && !AppLock.instance.locked;
  Map<dynamic, dynamic>? pending;
  void dispose() {
    closed = true;
    AppLock.instance.removeListener(check);
    links?.cancel();
    if (android) {
      shareChannel.setMethodCallHandler(null);
    }
  }

  void _enqueueLink(String raw) {
    final link = parseExternalLink(raw);
    if (link == null) return;
    if (queue.length < 10) queue.add(link);
    check();
  }

  void check() {
    if (!_active) return;
    if (busy) {
      again = true;
      return;
    }
    busy = true;
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_receive()));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _receive() async {
    try {
      if (!_active || !context.mounted) return;
      if (queue.isNotEmpty) {
        final link = queue.removeAt(0);
        if (link is MatrixLink) {
          await openMatrixLink(context, link);
        } else if (link is XmppUri) {
          await handleXmppUri(context, link);
        }
        again = true;
        return;
      }
      if (!android) return;
      final data = pending ??= await shareChannel.invokeMapMethod('take');
      if (data == null || !_active || !context.mounted) return;
      final text = data['text'] as String;
      final files = sharedFiles(data);
      pending = null;
      if (text.isEmpty && files.isEmpty) return;
      final selection = await pickTargets(
        context,
        preview: [
          if (text.isNotEmpty) text,
          ...files.map((f) => f.name),
        ].join('\n'),
      );
      if (selection == null || !_active || !context.mounted) return;
      final target = selection.single;
      if (target == null) {
        await reviewBatch(
          context,
          selection.multiple,
          title: context.l10n.shareTarget,
          text: text,
          files: [
            for (final file in files) (name: file.name, read: file.readAsBytes),
          ],
          active: () => _active && context.mounted,
        );
        return;
      }
      final container = ProviderScope.containerOf(context, listen: false);
      final chat = target.ref;
      if (container.read(accountSessionProvider(chat.accountId)) == null ||
          container.read(conversationProvider(chat.key)) == null) {
        AppNotice.of(context).error(context.l10n.shareFailed);
        return;
      }
      openChat(context, chat.key);
      sharedDraft.value = SharedDraft(key: chat.key, text: text, files: files);
    } on MissingPluginException {
      return;
    } catch (_) {
      if (_active && context.mounted) {
        AppNotice.of(context).error(context.l10n.shareFailed);
      }
    } finally {
      busy = false;
      if (again) {
        again = false;
        check();
      }
    }
  }
}

/// Parse links that the app is allowed to consume from Android/app links.
/// Unknown XMPP query types are deliberately left to the browser/OS instead
/// of being opened as a chat with silently ignored parameters.
Object? parseExternalLink(String raw) {
  final matrix = parseMatrixLink(raw);
  if (matrix != null) return matrix;
  final xmpp = parseXmppLink(raw);
  return xmpp?.knownQuerytype == null ? null : xmpp;
}
