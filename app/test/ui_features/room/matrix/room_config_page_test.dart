// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_core/overlays/adaptive_picker.dart';
import 'package:resonchat/ui_features/room/matrix/room_config_page.dart';
import 'package:resonchat/ui_features/room/matrix/room_profile_viewmodel.dart';

class _Client extends Fake implements mx.Client {}

class _Room extends mx.Room {
  _Room() : super(id: const mx.RoomId('!test:example.org'), client: _Client());
  bool manage = false;
  bool locked = false;
  int writes = 0;
  @override
  bool get encrypted => locked;
  @override
  mx.JoinRules get joinRules => mx.JoinRules.public;
  @override
  Future<void> enableEncryption({int algorithmIndex = 0}) async {
    writes++;
    locked = true;
  }

  bool space = false;
  @override
  bool get isSpace => space;
  @override
  bool canChangeStateEvent(String action) =>
      manage &&
      [
        mx.EventTypes.Encryption,
        mx.EventTypes.HistoryVisibility,
        mx.EventTypes.GuestAccess,
      ].contains(action);
  mx.GuestAccess? guests;
  @override
  Future<void> setGuestAccess(mx.GuestAccess value) async {
    guests = value;
  }

  mx.HistoryVisibility? history;
  @override
  Future<void> setHistoryVisibility(mx.HistoryVisibility value) async {
    history = value;
  }
}

class _Session extends Fake implements MatrixSession {
  final current = _Room();
  @override
  late final rooms = MatrixRooms(this);
  @override
  mx.Room? room(String id) => current;
  @override
  Stream<void> get roomChanges => const Stream.empty();
}

void main() {
  for (final manage in [true, false]) {
    testWidgets(
      'history and guests follow individual state permissions ($manage)',
      (tester) async {
        final session = _Session();
        final room = session.current..manage = manage;
        await tester.binding.setSurfaceSize(Size(manage ? 760 : 340, 900));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final model = MatrixRoomProfileViewModel(session, room.id);
        Future<void> show() => tester.pumpWidget(
          ProviderScope(
            child: MaterialApp(
              theme: manage ? ThemeData.light() : ThemeData.dark(),
              locale: Locale(manage ? 'en' : 'zh'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context)
                    .copyWith(textScaler: TextScaler.linear(manage ? 1 : 1.5)),
                child: child!,
              ),
              home: MatrixRoomConfigPage(model),
            ),
          ),
        );
        await show();
        await tester.pumpAndSettle();
        final l = tester.element(find.byType(Scaffold)).l10n;
        expect(find.text(l.matrixHistoryShared), findsOneWidget);
        expect(
          tester
              .widget<OptionField<mx.JoinRules>>(
                find.byType(OptionField<mx.JoinRules>),
              )
              .onChanged,
          isNull,
        );
        final history = tester.widget<OptionField<mx.HistoryVisibility>>(
          find.byType(OptionField<mx.HistoryVisibility>),
        );
        expect(history.onChanged != null, manage);
        await tester.tap(find.text(l.matrixGuests));
        await tester.pumpAndSettle();
        expect(room.guests, manage ? mx.GuestAccess.canJoin : null);
        expect(
          find.text(l.matrixEnableEncryption),
          manage ? findsOneWidget : findsNothing,
        );
        expect(history.options, contains(mx.HistoryVisibility.worldReadable));
        if (manage) {
          history.onChanged!(mx.HistoryVisibility.joined);
          await tester.pumpAndSettle();
          expect(room.history, mx.HistoryVisibility.joined);
          history.onChanged!(mx.HistoryVisibility.worldReadable);
          await tester.pumpAndSettle();
          expect(find.text(l.matrixHistoryConfirm), findsOneWidget);
          expect(room.history, mx.HistoryVisibility.joined);
          await tester.tap(find.text(l.cancel));
          await tester.pumpAndSettle();
          expect(room.history, mx.HistoryVisibility.joined);
          await tester.tap(find.text(l.matrixEnableEncryption));
          await tester.pumpAndSettle();
          expect(find.textContaining(l.matrixEncryptionPublic), findsOneWidget);
          expect(
            find.textContaining(l.matrixEncryptionConfirm),
            findsOneWidget,
          );
          await tester.tap(find.text(l.cancel));
          await tester.pumpAndSettle();
          expect(room.writes, 0);
          await tester.tap(find.text(l.matrixEnableEncryption));
          await tester.pumpAndSettle();
          await tester.tap(
            find.widgetWithText(FilledButton, l.matrixEnableEncryption),
          );
          await tester.pumpAndSettle();
          expect(room.writes, 1);
          await expectLater(
            model.setHistory(mx.HistoryVisibility.worldReadable),
            throwsStateError,
          );
          expect(room.history, mx.HistoryVisibility.joined);
          expect(find.text(l.matrixEnableEncryption), findsNothing);
          expect(find.text(l.matrixEncryptionPermanent), findsOneWidget);
          final locked = tester.widget<OptionField<mx.HistoryVisibility>>(
            find.byType(OptionField<mx.HistoryVisibility>),
          );
          expect(
            locked.options,
            isNot(contains(mx.HistoryVisibility.worldReadable)),
          );
        }
        room.space = true;
        await show();
        await tester.pumpAndSettle();
        expect(find.text(l.matrixHistoryVisibility), findsNothing);
        expect(find.text(l.matrixEncryptionPermanent), findsNothing);
      },
    );
  }
}
