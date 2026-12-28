// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;
import 'package:moxxmpp/moxxmpp.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/l10n/room_errors.dart';

void main() {
  for (final lang in ['zh', 'en']) {
    final l = lookupAppLocalizations(Locale(lang));
    String join(Object e) => describeRoomJoinError(l, e);

    test('$lang preserves MUC refusals and server details', () {
      expect(
        join(MUCUnspecificError('registration-required')),
        l.roomMembersOnly,
      );
      expect(join(JoinForbiddenError()), l.joinForbidden);
      expect(join(BannedFromRoomError()), l.bannedFromRoom);
      expect(
        describeRoomError(l, MUCRequestException('forbidden'), l.kickFailed),
        l.roomPermissionDenied,
      );
      expect(
        join(NicknameTakenError('Try\n\u202Eanother')),
        '${l.nicknameTaken}\n${l.serverExplanation("Try another")}',
      );
      expect(join(RoomNotJoinedError()), l.notConnectedTryAgain);
    });

    test(
      '$lang distinguishes Matrix permissions, versions and unknown codes',
      () {
        mx.MatrixException failure(String code) =>
            mx.MatrixException.fromJson({'errcode': code});
        expect(
          join(failure('M_INCOMPATIBLE_ROOM_VERSION')),
          l.roomVersionUnsupported,
        );
        expect(join(failure('M_FORBIDDEN')), l.roomPermissionDenied);
        expect(join(failure('M_CUSTOM')), contains('M_CUSTOM'));
        final error = mx.MatrixException.fromJson({
          'errcode': 'M_FORBIDDEN',
          'error': 'Invite expired',
        });
        expect(
          describeRoomError(l, error, l.inviteFailed),
          '${l.roomPermissionDenied}\n${l.serverExplanation("Invite expired")}',
        );
      },
    );

    test('$lang never exposes arbitrary exception text', () {
      expect(join(Exception('secret')), l.roomJoinFailed);
      expect(join(TimeoutException('secret')), l.requestTimedOut);
      expect(
        join(
          mx.MatrixException.fromJson({'errcode': 'M_\nsecret', 'error': 32}),
        ),
        l.roomJoinFailed,
      );
      expect(join(MUCUnspecificError(null, 'a' * 300)), endsWith('…'));
    });
  }
}
