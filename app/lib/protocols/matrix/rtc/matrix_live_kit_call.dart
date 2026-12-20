// SPDX-FileCopyrightText: 2019-Present Christian Kußowski
// SPDX-FileCopyrightText: 2019-Present Contributors to FluffyChat
//
// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';
import 'dart:typed_data';

import 'package:matrix/matrix.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/protocols/matrix/rtc/call_keys_event_content.dart';
import 'package:resonchat/protocols/matrix/rtc/matrix_live_kit_call_member.dart';

extension MatrixRtcClientExtension on Client {
  Future<({String endpoint, String jwt})> liveKitCredentials(
    String url,
    String room,
    void Function() check,
  ) async {
    final token = await requestOpenIdToken(userID!, {});
    check();
    final response = await httpClient.post(
      Uri.parse('$url/sfu/get'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'room': room,
        'openid_token': token.toJson(),
        'device_id': deviceID,
      }),
    );
    check();
    if (response.statusCode == 401 || response.statusCode == 403) {
      throw CallEndReason.authentication;
    }
    if (response.statusCode != 200) throw CallEndReason.network;
    final credentials = jsonDecode(response.body) as Map;
    final endpoint = Uri.parse(credentials['url'] as String);
    if (endpoint.scheme != 'wss' || endpoint.host.isEmpty) {
      throw CallEndReason.authentication;
    }
    final jwt = credentials['jwt'];
    if (jwt is! String || jwt.isEmpty) throw CallEndReason.authentication;
    return (endpoint: endpoint.toString(), jwt: jwt);
  }

  Future<List<String>> getLiveKitServiceUrls(void Function() check) async {
    try {
      final response = await request(
        .GET,
        '/_matrix/client/unstable/org.matrix.msc4143/rtc/transports',
      );
      final transports = response.tryGetList<Map<String, Object?>>(
        'transports',
      );
      final urls = [
        for (final transport in transports ?? const <Map<String, Object?>>[])
          if (transport['type'] == 'm.livekit')
            ?transport.tryGet<String>('url'),
      ];
      if (urls.isNotEmpty) return urls;
    } catch (_) {
      // Homeservers without the transports endpoint advertise via well-known.
    }
    check();
    final wellKnown = await getWellknown();
    final rtcFociMap = wellKnown.additionalProperties
        .tryGetMap<String, Object?>(
          'org.matrix.msc4143.rtc_foci',
          TryGet.silent,
        ); // Famedly style
    if (rtcFociMap != null) {
      return [?rtcFociMap.tryGet<String>('livekit_service_url')];
    }

    return wellKnown.additionalProperties
            .tryGetList<Map<String, Object?>>('org.matrix.msc4143.rtc_foci')
            ?.map((foci) => foci.tryGet<String>('livekit_service_url'))
            .whereType<String>()
            .toList() ??
        [];
  }
}

extension MatrixRtcRoomExtension on Room {
  List<MatrixRtcCallMember> getActiveMatrixRtcMembers() {
    final states = this.states[MatrixRtcCallMember.eventType];
    if (states == null) return [];
    final members = <MatrixRtcCallMember>[];
    final now = DateTime.now();
    for (final event in states.values.whereType<Event>()) {
      if (event.content.isEmpty || event.redacted) continue;
      try {
        final member = MatrixRtcCallMember.fromJson(
          event.content,
          senderId: event.senderId,
          originServerTs: event.originServerTs,
        );
        if (member.application != 'm.call' ||
            member.callId.isNotEmpty ||
            member.scope != 'm.room' ||
            (member.deviceId?.isEmpty ?? true) ||
            member.focusActive?.type != 'livekit') {
          continue;
        }
        final expiresAt = member.createdAt!.add(member.expires);
        if (expiresAt.isAfter(now)) members.add(member);
      } catch (_) {
        // Malformed state from one resource must not hide other devices.
      }
    }
    members.sort((a, b) => a.createdAt!.compareTo(b.createdAt!));
    return members;
  }

  String get _ownMatrixRtcMembershipStateKey =>
      '_${client.userID}_${client.deviceID}_m.call';

  Future<EventId> setMatrixRtcMembershipState(
    List<MatrixRtcFocusPreferred> fociPreferred, {
    required MatrixRtcCallIntent intent,
    required DateTime createdAt,
  }) => client.setRoomStateWithKey(
    id,
    MatrixRtcCallMember.eventType,
    _ownMatrixRtcMembershipStateKey,
    MatrixRtcCallMember(
      application: 'm.call',
      callId: '',
      deviceId: client.deviceID,
      expires: DateTime.now().difference(createdAt) + const Duration(hours: 4),
      createdAt: createdAt,
      fociPreferred: fociPreferred,
      focusActive: MatrixRtcFocusActive(
        focusSelection: 'oldest_membership',
        type: 'livekit',
      ),
      callIntent: intent,
      membershipId: '${client.userID}:${client.deviceID}',
      scope: 'm.room',
      senderId: null,
    ).toJson(),
  );

  Future<void> shareMatrixRtcCallKey({
    required Uint8List key,
    required int index,
    required String memberId,
    required List<DeviceKeys> deviceKeys,
  }) async {
    deviceKeys = deviceKeys.where((d) => d.encryptToDevice).toList();
    if (deviceKeys.isEmpty) return;
    await client.sendToDeviceEncrypted(
      deviceKeys,
      CallKeysEventContent.eventType,
      CallKeysEventContent(
        keys: CallKeysEntry(index: index, key: base64Encode(key)),
        member: CallKeysMember(id: memberId, claimedDeviceId: client.deviceID!),
        roomId: id,
        sentTs: DateTime.now().millisecondsSinceEpoch,
        session: CallKeysSession(
          application: 'm.call',
          callId: '',
          scope: 'm.room',
        ),
      ).toJson(),
    );
  }

  Future<void> leaveMatrixRtcCall() async {
    await client.setRoomStateWithKey(
      id,
      MatrixRtcCallMember.eventType,
      _ownMatrixRtcMembershipStateKey,
      {},
    );
  }
}

/// Only send OpenID credentials to a service advertised by our homeserver.
String? selectFocus(Iterable<String> advertised, String? preferred) {
  for (final value in advertised) {
    final uri = Uri.tryParse(value);
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      continue;
    }
    final url = value.replaceAll(RegExp(r'/+$'), '');
    if (preferred == null || preferred.replaceAll(RegExp(r'/+$'), '') == url) {
      return url;
    }
  }
  return null;
}

const rtcDecline = 'org.matrix.msc4310.rtc.decline';
bool isRtcDecline(String type) => type == rtcDecline || type == 'm.rtc.decline';

bool declinesNotification(
  Map<String, dynamic> content,
  String? notificationId,
) {
  final relation = content['m.relates_to'];
  return notificationId != null &&
      relation is Map &&
      relation['rel_type'] == 'm.reference' &&
      relation['event_id'] == notificationId;
}
