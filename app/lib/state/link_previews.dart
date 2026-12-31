// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/link_preview.dart';
import 'package:resonchat/domain/messaging/timeline.dart';
import 'package:resonchat/media/web_preview.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/state/chat_preferences.dart';
import 'package:resonchat/state/providers.dart';
import 'package:resonchat/state/xmpp/contacts.dart';

typedef LinkRequest = ({
  ChatRef chat,
  ChatMessage message,
  String url,
  bool manual,
});
typedef LinkResult = ({bool manual, LinkPreview? card});

final webPreviewCacheProvider = Provider.autoDispose
    .family<WebPreviewCache, String>((ref, id) {
      ref.watch(accountSessionProvider(id));
      final routes = appNetwork.routeChanges.listen(
        (_) => ref.invalidateSelf(),
      );
      ref.onDispose(routes.cancel);
      ref.watch(blockRevisionProvider);
      ref.watch(automaticLinkPreviewsProvider);
      final cache = WebPreviewCache(WebPreviewFetcher());
      ref.onDispose(cache.close);
      return cache;
    });

final linkPreviewProvider = FutureProvider.autoDispose
    .family<LinkResult?, LinkRequest>((ref, request) async {
      ref.watch(blockRevisionProvider);
      final (:chat, :message, :url, :manual) = request;
      final enabled = ref.watch(automaticLinkPreviewsProvider);
      final session = ref.watch(accountSessionProvider(chat.accountId));
      if (session == null ||
          message.retracted ||
          message.conversationId != chat.conversationId) {
        return null;
      }
      final approval = const LinkPreviewPolicy(previewsEnabled: true).mayFetch(
        context: PreviewContext(
          sender: message.sender,
          undecryptable: message.security.decryptionFailed,
        ),
        url: url,
      );
      if (approval is! PreviewAllowed) return null;
      // Let fast scrolling settle before checking current contact and room
      // permissions. No approved request may survive a change of session.
      if (!manual && enabled) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        if (!ref.mounted) return null;
      }
      final access = await session
          .timeline(chat.conversationId)
          .previewAccess(message, resource: PreviewResource.link);
      if (!ref.mounted || access == PreviewAccess.denied) return null;
      if (!manual && (!enabled || access == PreviewAccess.manual)) {
        return (manual: true, card: null);
      }
      final cache = ref.watch(webPreviewCacheProvider(chat.accountId));
      return (manual: false, card: await cache.load(approval));
    });
