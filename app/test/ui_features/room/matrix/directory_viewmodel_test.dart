// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' as mx;

import 'package:resonchat/protocols/matrix/rooms.dart';
import 'package:resonchat/protocols/matrix/session.dart';
import 'package:resonchat/ui_features/room/matrix/directory_viewmodel.dart';

class _Session extends Fake implements MatrixSession {
  @override
  final _Client client = _Client();
  @override
  late final rooms = MatrixRooms(this);
}

class _Client extends Fake implements mx.Client {
  final requests = <(String?, String?)>[];
  bool fail = false;

  @override
  Future<mx.QueryPublicRoomsResponse> queryPublicRooms({
    String? server,
    mx.PublicRoomQueryFilter? filter,
    bool? includeAllNetworks,
    int? limit,
    String? since,
    String? thirdPartyInstanceId,
  }) async {
    requests.add((filter?.genericSearchTerm, since));
    if (fail) throw StateError('offline');
    return mx.QueryPublicRoomsResponse(
      chunk: [
        mx.PublishedRoomsChunk(
          guestCanJoin: false,
          numJoinedMembers: 1,
          roomId: mx.RoomId(since ?? 'first'),
          worldReadable: false,
        ),
      ],
      nextBatch: 'second',
    );
  }
}

void main() {
  test(
    'directory retries keep the cursor only for the current query',
    () async {
      final session = _Session();
      final container = ProviderContainer.test();
      final provider = matrixDirectoryProvider(session);
      final subscription = container.listen(provider, (_, _) {});
      final model = container.read(provider.notifier);
      await container.pump();
      expect(subscription.read().page?.rooms.single.roomId, 'first');
      session.client.fail = true;
      await model.load();
      expect(subscription.read().failed, isTrue);
      expect(subscription.read().page?.rooms.single.roomId, 'first');
      session.client.fail = false;
      await model.load();
      expect(session.client.requests.last, (null, 'second'));
      expect(subscription.read().page?.rooms.length, 2);
      expect(subscription.read().page?.next, isNull);
      session.client.fail = true;
      await model.load(search: '  new  ');
      expect(subscription.read().page, isNull);
      session.client.fail = false;
      await model.load();
      expect(session.client.requests.last, ('new', null));
      expect(subscription.read().failed, isFalse);
      expect(subscription.read().page?.rooms.length, 1);
    },
  );
}
