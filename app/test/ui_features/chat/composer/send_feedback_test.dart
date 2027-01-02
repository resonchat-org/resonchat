// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/account/account_hub.dart';
import 'package:resonchat/account/delivery_adapter.dart';
import 'package:resonchat/account/outbox.dart';
import 'package:resonchat/account/session.dart';
import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/messaging_service.dart';
import 'package:resonchat/domain/messaging/outgoing_message.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/persistence/account/account_database.dart';
import 'package:resonchat/protocols/xmpp/messaging.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_features/chat/chat_viewmodel.dart';
import 'package:resonchat/ui_features/chat/composer/chat_composer_panel.dart';
import 'package:resonchat/ui_features/chat/composer/chat_input_bar.dart';

class _Database extends Fake implements AccountDatabase {}

class _Hub extends Fake implements AccountHub {
  final owner = _Session();
  @override
  AccountSession session(String id) => owner;
  @override
  AccountDatabase database(String id) => _Database();
}

class _Session extends Fake implements AccountSession {
  @override
  final _Outbox outbox = _Outbox();
}

class _Outbox extends Fake implements Outbox {
  var submissions = 0;
  late Completer<void> keys;
  @override
  Future<SubmissionResult> submit(
    String id,
    OutgoingContent content,
    AppLocalizations l, {
    ThreadTarget? thread,
    ChatReplyTarget? reply,
    String? privateRecipient,
    SendConfirmation? confirm,
    UploadProgress? progress,
    bool? expectedEncryption,
  }) async {
    submissions++;
    keys = Completer<void>();
    final report = (confirm as ChatTrackConfirm).onKeyLookup!;
    report(() => keys.complete());
    await keys.future;
    report(null);
    return const Cancelled();
  }
}

void main() {
  for (final desktop in [false, true]) {
    testWidgets('composer shows key delays at 3s and 10s, desktop=$desktop', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(desktop ? 960 : 320, 720);
      addTearDown(tester.view.reset);
      final hub = _Hub();
      installAccountHub(hub);
      final outbox = hub.owner.outbox;
      final input = TextEditingController(text: 'draft');
      final focus = FocusNode();
      addTearDown(input.dispose);
      addTearDown(focus.dispose);
      final chat = chatViewModelProvider(
        const ChatRef(accountId: 'a', conversationId: 'bob@example.org').key,
      );
      final locale = Locale(desktop ? 'en' : 'zh');
      final l = lookupAppLocalizations(locale);
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            theme: desktop ? AppThemeTokens.dark() : AppThemeTokens.light(),
            locale: locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Consumer(
                builder: (context, ref, _) {
                  final ui = ref.watch(chat);
                  final vm = ref.read(chat.notifier);
                  return MediaQuery(
                    data: MediaQuery.of(context).copyWith(
                      disableAnimations: desktop,
                      textScaler: const TextScaler.linear(2),
                    ),
                    child: ChatComposerPanel(
                      desktop: desktop,
                      ui: ui,
                      selectionMode: false,
                      onClearRecipient: () {},
                      onCancelKeyLookup: vm.cancelKeyLookup,
                      onJoin: () {},
                      thread: null,
                      reply: null,
                      editor: null,
                      stickersOpen: false,
                      stickers: const SizedBox.shrink(),
                      input: ChatInputBar(
                        desktop: desktop,
                        controller: input,
                        focusNode: focus,
                        sendPhase: ui.sendPhase,
                        onChanged: (_) {},
                        onAttach: (_) {},
                        onVoice: (_) async {},
                        onStickers: () {},
                        attachEnabled: true,
                        stickersOpen: false,
                        onSend: () => vm.sendText(
                          input.text,
                          draft: input.text,
                          l10n: l,
                          confirm: ChatTrackConfirm(
                            confirmPlaintext: ({
                              required contact,
                              required alternative,
                            }) async => false,
                            reviewTrust: (_) async => false,
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      );
      final send = find.byIcon(Icons.send);
      final progress = desktop
          ? find.byIcon(Icons.hourglass_empty)
          : find.byType(CircularProgressIndicator);
      final position = tester.getCenter(send);
      await tester.tap(send);
      await tester.pump();
      expect(tester.getCenter(progress), position);
      await tester.tapAt(position);
      expect(outbox.submissions, 1);
      await tester.pump(const Duration(milliseconds: 2999));
      expect(find.text(l.fetchingEncryptionKeys), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text(l.fetchingEncryptionKeys), findsOneWidget);
      input.text = 'edited while waiting';
      await tester.pump(const Duration(milliseconds: 6999));
      expect(find.text(l.stillFetchingEncryptionKeys), findsNothing);
      await tester.pump(const Duration(milliseconds: 1));
      expect(find.text(l.stillFetchingEncryptionKeys), findsOneWidget);
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      expect(progress, findsNothing);
      expect(find.text(l.cancel), findsNothing);
      expect(input.text, 'edited while waiting');
      expect(send, findsOneWidget);

      // A fast result must not leave either delayed hint armed.
      await tester.tap(send);
      outbox.keys.complete();
      await tester.pump(const Duration(seconds: 11));
      expect(send, findsOneWidget);
      expect(find.text(l.cancel), findsNothing);

      await tester.tap(send);
      await tester.pump();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(outbox.keys.isCompleted, isTrue);
    });
  }
}
