// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:app_links/app_links.dart';
import 'package:cross_file/cross_file.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/platform/shared_files.dart';
import 'package:resonchat/protocols/matrix/address.dart';
import 'package:resonchat/security/app_lock.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/ui_core/navigation/matrix_link.dart';
import 'package:resonchat/ui_core/navigation/open_chat.dart';
import 'package:resonchat/ui_features/chats/conversation_picker.dart';

typedef SharedDraft = ({String key, String text, List<XFile> files});
final sharedDraft = ValueNotifier<SharedDraft?>(null);

class ExternalInput {
  ExternalInput(this.context) {
    if (kIsWeb) return;
    links = AppLinks().stringLinkStream.listen((raw) {
      if (parseMatrixLink(raw) case final link?) {
        if (queue.length < 10) queue.add(link);
        check();
      }
    }, onError: (Object _) {});

    AppLock.instance.addListener(check);
    if (android) shareChannel.setMethodCallHandler((_) async => check());
    check();
  }
  final BuildContext context;
  final queue = <MatrixLink>[];
  StreamSubscription<String>? links;
  bool get android =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
  bool busy = false, again = false, closed = false;
  Map<dynamic, dynamic>? pending;
  void dispose() {
    closed = true;
    AppLock.instance.removeListener(check);
    links?.cancel();
    if (android) {
      shareChannel.setMethodCallHandler(null);
    }
  }

  void check() {
    if (closed || AppLock.instance.locked) return;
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
      if (closed || !context.mounted || AppLock.instance.locked) return;
      if (queue.isNotEmpty) {
        await openMatrixLink(context, queue.removeAt(0));
        again = true;
        return;
      }
      if (!android) return;
      final data = pending ??= await shareChannel.invokeMapMethod('take');
      if (closed ||
          data == null ||
          !context.mounted ||
          AppLock.instance.locked) {
        return;
      }
      final text = data['text'] as String;
      final files = sharedFiles(data);
      pending = null;
      if (text.isEmpty && files.isEmpty) return;
      final target = await pickConversation(
        context,
        sharePreview: [
          if (text.isNotEmpty) text,
          ...files.map((f) => f.name),
        ].join('\n'),
      );
      if (closed ||
          target == null ||
          !context.mounted ||
          AppLock.instance.locked) {
        return;
      }
      final container = ProviderScope.containerOf(context, listen: false);
      final chat = target.ref;
      if (container.read(accountSessionProvider(chat.accountId)) == null ||
          container.read(conversationProvider(chat.key)) == null) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.shareFailed)));
        return;
      }
      openChat(context, chat.key);
      sharedDraft.value = (key: chat.key, text: text, files: files);
    } on MissingPluginException {
      return;
    } catch (_) {
      if (!closed && context.mounted && !AppLock.instance.locked) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.shareFailed)));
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
