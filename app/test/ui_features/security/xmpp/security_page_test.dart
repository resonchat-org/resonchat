// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/services.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/conversation/chat_ref.dart';
import 'package:resonchat/domain/messaging/security.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint.dart';
import 'package:resonchat/protocols/xmpp/encryption/fingerprint_rows.dart';
import 'package:resonchat/protocols/xmpp/encryption/key_fetch.dart';
import 'package:resonchat/protocols/xmpp/encryption/send_review.dart';
import 'package:resonchat/protocols/xmpp/encryption/track.dart';
import 'package:resonchat/state/xmpp/encryption.dart';
import 'package:resonchat/ui_core/theme/theme.dart';
import 'package:resonchat/ui_core/widgets/expressive.dart';
import 'package:resonchat/ui_core/windows/desktop_windows.dart';
import 'package:resonchat/ui_features/security/xmpp/security_page.dart';
import 'package:resonchat/ui_features/security/xmpp/security_viewmodel.dart';

class _Security extends SecurityViewModel {
  _Security(super.chatKey);

  @override
  SecurityUiState build() => const SecurityUiState(peerLoading: false);
}

class _GroupSecurity extends SecurityViewModel {
  _GroupSecurity(super.chatKey);

  @override
  SecurityUiState build() => SecurityUiState(
    isGroup: true,
    peerLoading: false,
    legacyFingerprint: 'aa' * 32,
    hybridFingerprint: 'bb' * 64,
    groupMembers: [
      for (var i = 0; i < 24; i++)
        '${i.isEven ? 'long' * 24 : 'a'}$i@example.org',
    ],
  );
}

class _Devices extends SecurityViewModel {
  _Devices(super.chatKey);
  static String fingerprint(int i) =>
      i.toRadixString(16).padLeft(i.isEven ? 64 : 128, '0');
  @override
  SecurityUiState build() => SecurityUiState(
    peerLoading: false,
    peerRows: [
      for (var i = 0; i < 200; i++)
        PeerFingerprintRow(
          peerJid: 'bob@example.org',
          deviceId: i + 1,
          fingerprint: fingerprint(i),
          omemo2: i.isOdd,
          active: i % 3 != 2,
          trust: FingerprintTrust.untrusted,
        ),
    ],
  );
}

class _Review extends SecurityViewModel {
  _Review(super.chatKey);
  @override
  SecurityUiState build() => SecurityUiState(
    peerLoading: false,
    peerRows: [
      for (var i = 0; i < 3; i++)
        PeerFingerprintRow(
          peerJid: 'bob@example.org',
          deviceId: i + 1,
          fingerprint: _Devices.fingerprint(i),
          omemo2: i != 0,
          active: true,
          trust: i == 2 ? FingerprintTrust.undecided : FingerprintTrust.blind,
        ),
    ],
  );
}

Future<({AppLocalizations l, Future<bool?> result})> _openReview(
  WidgetTester tester,
  SendReview request, {
  SendReview? refreshed,
}) async {
  final key = const ChatRef(
    accountId: 'account',
    conversationId: 'bob@example.org',
  ).key;
  final navigator = GlobalKey<NavigatorState>();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sendReviewProvider((key, request)).overrideWith(() => _Review(key)),
        if (refreshed != null)
          sendReviewProvider((key, refreshed)).overrideWith(() => _Review(key)),
      ],
      child: MaterialApp(
        navigatorKey: navigator,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const SizedBox(),
      ),
    ),
  );
  final result = navigator.currentState!.push<bool>(
    MaterialPageRoute<bool>(
      builder: (_) => SendReviewTask(chatJid: key, request: request),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  return (l: tester.element(find.byType(SendReviewTask)).l10n, result: result);
}

void main() {
  for (final mode in ['back', 'close', 'escape']) {
    final desktop = mode != 'back';
    testWidgets('closing a pending review discards late approval ($mode)', (
      tester,
    ) async {
      final loading = Completer<SendReview?>();
      final request = SendReview(
        track: Track.omemo,
        members: const [],
        group: false,
        pending: loading.future,
      );
      final Future<bool?> result;
      if (desktop) {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const DesktopWindows(child: SizedBox.expand()),
          ),
        );
        result = tester
            .state<DesktopWindowsState>(find.byType(DesktopWindows))
            .showTaskForResult<bool>(
              DesktopTask.security,
              (_) => SendReviewTask(chatJid: 'chat', request: request),
            );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        if (mode == 'escape') {
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        } else {
          await tester.tap(find.byIcon(Icons.close));
        }
      } else {
        result = (await _openReview(tester, request)).result;
        await tester.binding.handlePopRoute();
      }
      loading.complete(null);
      await tester.pumpAndSettle();
      expect(await result, isNot(isTrue));
      expect(find.byType(SendReviewTask), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'device security issues stay with the affected fingerprint and cannot authorize sending',
    (tester) async {
      const peer = 'bob@example.org';
      const request = SendReview(
        track: Track.pqOmemo,
        members: [peer],
        group: false,
        available: {peer: <int>{}},
        keyless: {peer},
        issues: {(jid: peer, device: 2): KeyIssue.security},
      );
      final (:l, :result) = await _openReview(tester, request);
      await tester.pumpAndSettle();
      final list = find.byType(Scrollable).first;
      final affected = find.descendant(
        of: list,
        matching: find.text(formatFingerprint(_Devices.fingerprint(1))),
      );
      expect(affected, findsOneWidget);
      expect(
        find.text(l.trustDeviceFingerprint(2, l.pqOmemoName)),
        findsOneWidget,
      );
      expect(find.byType(Switch), findsNothing);
      expect(find.text(l.keyRemember), findsNothing);
      expect(find.byTooltip(l.keyRetry), findsNothing);
      expect(
        find.descendant(
          of: find
              .ancestor(of: affected, matching: find.byType(ExpressiveCard))
              .first,
          matching: find.text(l.keySecurity),
        ),
        findsOneWidget,
      );
      expect(
        tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
        isNull,
      );
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    },
  );

  testWidgets(
    'group review associates unavailable devices with their owner and keeps trust controls on healthy devices',
    (tester) async {
      const peer = 'bob@example.org';
      const request = SendReview(
        track: Track.pqOmemo,
        members: [peer],
        group: true,
        available: {
          peer: {2},
        },
        issues: {(jid: peer, device: 3): KeyIssue.security},
      );
      final (:l, :result) = await _openReview(tester, request);
      await tester.pumpAndSettle();
      expect(find.text(l.keySecurity), findsOneWidget);
      expect(find.byType(Switch), findsOneWidget);
      expect(find.byTooltip(l.distrustOmemoKey), findsNothing);
      expect(find.byTooltip(l.removeDevice), findsNothing);
      expect(find.text(l.keyRemember), findsNothing);
      final confirm = find.widgetWithText(FilledButton, l.keyContinue);
      expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirm).onPressed, isNull);
      await tester.tap(find.text(peer));
      await tester.pumpAndSettle();
      expect(find.text(l.keySecurity), findsNothing);
      await tester.tap(find.text(l.cancel));
      await tester.pumpAndSettle();
      expect(await result, isFalse);
    },
  );

  testWidgets(
    'a slow lookup with no review completes without a second dialog',
    (tester) async {
      final pending = Completer<SendReview?>();
      final (:result, l: _) = await _openReview(
        tester,
        SendReview(
          track: Track.pqOmemo,
          members: const [],
          group: false,
          pending: pending.future,
        ),
      );
      pending.complete(null);
      await tester.pumpAndSettle();
      expect(find.byType(SendReviewTask), findsNothing);
      expect(await result, isTrue);
    },
  );

  for (final track in [Track.omemo, Track.pqOmemo]) {
    const peer = 'bob@example.org';
    SendReview temporary(Future<SendReview?> Function(String?) refresh) =>
        SendReview(
          track: track,
          members: const [peer],
          group: false,
          issues: const {(jid: peer, device: 4): KeyIssue.temporary},
          available: {
            peer: {track == Track.omemo ? 1 : 2},
          },
          refresh: refresh,
        );

    for (final retry in [false, true]) {
      testWidgets(
        '$track ${retry ? 'refresh' : 'pending'} error only allows cancellation',
        (tester) async {
          final lookup = Completer<SendReview?>();
          final retries = <String?>[];
          final request = retry
              ? temporary((only) {
                  retries.add(only);
                  return lookup.future;
                })
              : SendReview(
                  track: track,
                  members: const [],
                  group: false,
                  pending: lookup.future,
                );
          final (:l, :result) = await _openReview(tester, request);
          if (retry) {
            await tester.pumpAndSettle();
            await tester.tap(find.widgetWithText(TextButton, l.keyRetry));
            await tester.pump();
          }
          expect(find.text(l.fetchingKeys), findsOneWidget);
          lookup.completeError(StateError('Review interrupted'));
          await tester.pumpAndSettle();
          expect(find.text(l.operationFailed), findsOneWidget);
          expect(find.text(l.keyTemporary), findsNothing);
          expect(find.text(l.fetchingKeys), findsNothing);
          expect(find.text(l.keyRetry), findsNothing);
          expect(find.byTooltip(l.keyRetry), findsNothing);
          expect(find.byType(FilledButton), findsNothing);
          expect(retries, [if (retry) null]);
          await tester.tap(find.text(l.cancel));
          await tester.pumpAndSettle();
          expect(await result, isFalse);
        },
      );
    }

    for (final only in [peer, null]) {
      testWidgets('$track temporary key issue can retry ${only ?? 'all'}', (
        tester,
      ) async {
        final retries = <String?>[];
        final refreshed = SendReview(
          track: track,
          members: const [peer],
          group: false,
          available: {
            peer: {track == Track.omemo ? 1 : 2},
          },
        );
        final (:l, :result) = await _openReview(
          tester,
          temporary((jid) async {
            retries.add(jid);
            return refreshed;
          }),
          refreshed: refreshed,
        );
        await tester.pumpAndSettle();
        final list = find.byType(Scrollable);
        expect(
          find.descendant(of: list, matching: find.text(l.keyTemporary)),
          findsOneWidget,
        );
        expect(find.text(l.operationFailed), findsNothing);
        expect(find.text(l.keyNoFingerprint), findsOneWidget);
        expect(retries, isEmpty);
        await tester.tap(
          only == null
              ? find.widgetWithText(TextButton, l.keyRetry)
              : find.descendant(of: list, matching: find.byTooltip(l.keyRetry)),
        );
        await tester.pumpAndSettle();
        expect(retries, [only]);
        expect(find.byType(SendReviewTask), findsOneWidget);
        expect(find.text(l.keyTemporary), findsNothing);
        await tester.tap(find.text(l.keyContinue));
        await tester.pumpAndSettle();
        expect(find.byType(SendReviewTask), findsNothing);
        expect(await result, isTrue);
      });
    }
  }

  for (final narrow in [true, false]) {
    testWidgets(
      'slow review keeps one task and offers a single reminder choice (narrow=$narrow)',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = narrow
            ? const Size(320, 620)
            : const Size(920, 720);
        addTearDown(tester.view.reset);
        const peer = 'bob@example.org';
        final key = const ChatRef(
          accountId: 'account',
          conversationId: peer,
        ).key;
        final pending = Completer<SendReview?>();
        final request = SendReview(
          track: Track.pqOmemo,
          members: const [],
          group: false,
          pending: pending.future,
        );
        final issue = SendReview(
          track: Track.pqOmemo,
          members: const [peer],
          group: false,
          issues: const {(jid: peer, device: 4): KeyIssue.temporary},
          available: const {
            peer: {2},
          },
          refresh: (_) async => null,
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              sendReviewProvider((key, issue)).overrideWith(() => _Review(key)),
            ],
            child: MaterialApp(
              theme: narrow ? AppThemeTokens.dark() : AppThemeTokens.light(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: MediaQuery(
                data: MediaQueryData(
                  size: tester.view.physicalSize,
                  textScaler: TextScaler.linear(narrow ? 1.35 : 1),
                ),
                child: SendReviewTask(chatJid: key, request: request),
              ),
            ),
          ),
        );
        await tester.pump();
        final l = tester.element(find.byType(SendReviewTask)).l10n;
        expect(find.text(l.fetchingKeys), findsOneWidget);
        pending.complete(issue);
        await tester.pumpAndSettle();
        expect(find.text(l.keyRemember), findsOneWidget);
        expect(
          tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isFalse,
        );
        await tester.tap(find.text(l.keyRemember));
        await tester.pumpAndSettle();
        expect(
          tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
          isTrue,
        );
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, l.keyContinue),
              )
              .onPressed,
          isNotNull,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
  testWidgets(
    'review shows only the pinned track and requires an explicit device decision',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(340, 820);
      addTearDown(tester.view.reset);
      final key = const ChatRef(
        accountId: 'account',
        conversationId: 'bob@example.org',
      ).key;
      const review = SendReview(
        track: Track.pqOmemo,
        members: ['bob@example.org'],
        added: {'bob@example.org'},
        group: false,
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sendReviewProvider((key, review)).overrideWith(() => _Review(key)),
            chatTrackProvider.overrideWith((_, _) async => Track.omemo),
          ],
          child: MaterialApp(
            theme: AppThemeTokens.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(340, 820),
                textScaler: TextScaler.linear(1.3),
              ),
              child: SecurityPage(chatJid: key, review: review),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text(formatFingerprint(_Devices.fingerprint(0))),
        findsNothing,
      );
      final l = tester.element(find.byType(SecurityPage)).l10n;
      expect(
        find.descendant(
          of: find.byType(Scrollable),
          matching: find.widgetWithText(StatusLabel, l.newEncryptionRecipient),
        ),
        findsOneWidget,
      );
      expect(find.text('bob@example.org'), findsWidgets);

      expect(find.byTooltip(l.fingerprintTrustBlindSummary), findsWidgets);
      final done = find.widgetWithText(FilledButton, l.keyContinue);
      expect(tester.widget<FilledButton>(done).onPressed, isNull);
      final reject = find.descendant(
        of: find.byType(Scrollable),
        matching: find.byTooltip('Distrust device'),
      );
      await tester.scrollUntilVisible(
        reject,
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text(l.fingerprintTrustUndecided), findsWidgets);
      await tester.pumpAndSettle();
      await tester.tap(reject);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(done).onPressed, isNotNull);
    },
  );

  testWidgets(
    'one peer with many devices builds only visible rows and layout samples',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(760, 580);
      addTearDown(tester.view.reset);
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final key = const ChatRef(
        accountId: 'account',
        conversationId: 'bob@example.org',
      ).key;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            securityViewModelProvider(key).overrideWith(() => _Devices(key)),
            chatTrackProvider.overrideWith((_, _) async => Track.omemo),
          ],
          child: MaterialApp(
            theme: AppThemeTokens.light(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: SecurityPage(chatJid: key),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final position = tester
          .state<ScrollableState>(find.byType(Scrollable).first)
          .position;
      final switches = find.byType(Switch, skipOffstage: false);
      final l = tester.element(find.byType(SecurityPage)).l10n;
      expect(
        find.descendant(
          of: find.byType(Scrollable),
          matching: find.widgetWithText(
            StatusLabel,
            l.omemoFingerprintInactive,
          ),
        ),
        findsWidgets,
      );
      final last = find.text(
        formatFingerprint(_Devices.fingerprint(199)),
        skipOffstage: false,
      );
      expect(last, findsNothing);
      expect(switches.evaluate().length, lessThan(30));
      final wide = position.maxScrollExtent;
      await tester.tap(find.byType(Switch).hitTestable().first);
      await tester.pumpAndSettle();
      expect(position.maxScrollExtent, closeTo(wide, .01));
      tester.view.physicalSize = const Size(340, 580);
      await tester.pumpAndSettle();
      final narrow = position.maxScrollExtent;
      expect(narrow, greaterThan(wide));
      for (final fraction in [.5, 1.0, 0.0]) {
        position.jumpTo(narrow * fraction);
        await tester.pumpAndSettle();
        expect(position.maxScrollExtent, closeTo(narrow, .01));
        expect(last, fraction == 1.0 ? findsOneWidget : findsNothing);
        expect(switches.evaluate().length, lessThan(30));
      }
      expect(
        tester.widget<Switch>(find.byType(Switch).hitTestable().first).value,
        isTrue,
      );
    },
  );

  testWidgets('scrolling mixed fingerprint cards keeps the extent stable', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(460, 600);
    addTearDown(tester.view.reset);
    final key = const ChatRef(
      accountId: 'account',
      conversationId: 'room@example.org',
    ).key;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          securityViewModelProvider(key)
              .overrideWith(() => _GroupSecurity(key)),
          chatTrackProvider.overrideWith((_, _) async => Track.omemo),
        ],
        child: MaterialApp(
          theme: AppThemeTokens.dark(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: SecurityPage(chatJid: key),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    expect(find.text('a23@example.org', skipOffstage: false), findsNothing);
    final extent = scroll.maxScrollExtent;
    expect(extent, greaterThan(0));
    for (final fraction in [.2, .5, .8, 1.0, .0]) {
      scroll.jumpTo(extent * fraction);
      await tester.pumpAndSettle();
      expect(scroll.maxScrollExtent, closeTo(extent, .01));
      if (fraction == 1) expect(find.text('a23@example.org'), findsOneWidget);
    }
  });

  for (final desktop in [true, false]) {
    testWidgets(
      'encryption details use one surface in a task, desktop=$desktop',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(desktop ? 1200 : 360, 800);
        addTearDown(tester.view.reset);
        final key = const ChatRef(
          accountId: 'account',
          conversationId: 'bob@example.org',
        ).key;
        final page = SecurityPage(chatJid: key);
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              securityViewModelProvider(key).overrideWith(() => _Security(key)),
              chatTrackProvider.overrideWith((_, _) async => Track.omemo),
            ],
            child: MaterialApp(
              theme: desktop ? AppThemeTokens.light() : AppThemeTokens.dark(),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: desktop
                  ? const DesktopWindows(child: SizedBox.expand())
                  : page,
            ),
          ),
        );
        if (desktop) {
          tester
              .state<DesktopWindowsState>(find.byType(DesktopWindows))
              .showTask(DesktopTask.security, (_) => page);
        }
        await tester.pumpAndSettle();
        final context = tester.element(find.byType(SecurityPage));
        final l = context.l10n;
        expect(find.text(l.trustKeysErrorTitle), findsOneWidget);
        final inner = find.descendant(
          of: find.byType(ExpressiveCard),
          matching: find.byWidgetPredicate(
            (w) => w is Material && w.borderRadius != null,
          ),
        );
        expect(inner, desktop ? findsNothing : findsOneWidget);
        if (desktop) {
          final surface = find
              .ancestor(
                of: find.text(l.trustKeysErrorTitle),
                matching: find.byType(Material),
              )
              .first;
          expect(
            tester.widget<Material>(surface).color,
            Theme.of(context).colorScheme.surfaceBright,
          );
          await tester.tap(find.text(l.cancel));
          await tester.pumpAndSettle();
          expect(find.byType(SecurityPage), findsNothing);
        }
      },
    );
  }
}
