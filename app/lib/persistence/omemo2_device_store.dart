// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Sealed OMEMO2 (PQ) device blob — same wrapping pattern as [OmemoDeviceStore].
// Holds the omemo_pq device state and its sessions. Without this, every
// connect minted a new classical IK and the hybrid fingerprint drifted from
// what peers had pinned.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:omemo_pq/omemo_pq.dart';

/// Device state plus session records, as sealed together.
class Omemo2SealedState {
  Omemo2SealedState(this.device, [Map<(String, int), Uint8List>? sessions])
    : sessions = sessions ?? {};

  final Omemo2DeviceState device;
  final Map<(String, int), Uint8List> sessions;
}

/// Sealed OMEMO2 device snapshot.
class Omemo2DeviceStore {
  Omemo2DeviceStore({
    required this.accountId,
    required this.loadSecret,
    required this.saveSecret,
    required this.deleteSecret,
    FlutterSecureStorage? secureStorage,
  }) : _secure = secureStorage ?? const FlutterSecureStorage();

  final String accountId;
  final Future<List<int>?> Function() loadSecret;
  final Future<void> Function(List<int> bytes) saveSecret;
  final Future<void> Function() deleteSecret;
  final FlutterSecureStorage _secure;

  /// Same epoch policy as [OmemoDeviceStore]: mismatch → discard, no migrate.
  static const _formatVersion = 2;

  late final AesGcm _cipher = AesGcm.with256bits();

  String get _sealingKeyName =>
      'resonchat.omemo2.device.sealing-key.v$_formatVersion.$accountId';

  Future<List<int>> _sealingKey() async {
    final existing = await _secure.read(key: _sealingKeyName);
    if (existing != null) return base64Decode(existing);
    final fresh = _randomBytes(32);
    await _secure.write(key: _sealingKeyName, value: base64Encode(fresh));
    return fresh;
  }

  Future<void> save(Omemo2SealedState state) async {
    final json = jsonEncode({
      'v': _formatVersion,
      'device': state.device.toJson(),
      'sessions': [
        for (final e in state.sessions.entries)
          {'jid': e.key.$1, 'rid': e.key.$2, 'record': base64Encode(e.value)},
      ],
    });
    final sealed = await _cipher.encrypt(
      utf8.encode(json),
      secretKey: SecretKey(await _sealingKey()),
      nonce: _randomBytes(12),
    );
    await saveSecret(sealed.concatenation());
  }

  Future<void> clear() => deleteSecret();

  /// The device state, or null when there is none. A blob that does not
  /// open or parse is discarded.
  Future<Omemo2SealedState?> load() async {
    final packed = await loadSecret();
    if (packed == null || packed.length < 12 + 16 + 1) return null;
    try {
      final opened = await _cipher.decrypt(
        SecretBox.fromConcatenation(
          packed,
          nonceLength: _cipher.nonceLength,
          macLength: _cipher.macAlgorithm.macLength,
        ),
        secretKey: SecretKey(await _sealingKey()),
      );
      final map = jsonDecode(utf8.decode(opened)) as Map<String, dynamic>;
      if (map['v'] != _formatVersion) {
        await deleteSecret();
        return null;
      }
      final device = Omemo2DeviceState.fromJson(
        map['device'] as Map<String, dynamic>,
      );
      final sessions = <(String, int), Uint8List>{};
      for (final s in map['sessions'] as List<dynamic>? ?? const []) {
        final m = s as Map<String, dynamic>;
        sessions[(m['jid'] as String, m['rid'] as int)] = base64Decode(
          m['record'] as String,
        );
      }
      return Omemo2SealedState(device, sessions);
    } catch (_) {
      await deleteSecret();
      return null;
    }
  }
}

List<int> _randomBytes(int n) =>
    Uint8List.fromList(List<int>.generate(n, (_) => _rng.nextInt(256)));

final Random _rng = Random.secure();
