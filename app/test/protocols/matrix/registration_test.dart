// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

import 'package:resonchat/protocols/matrix/config.dart';
import 'package:resonchat/protocols/matrix/registration.dart';

class _Prompts implements RegistrationPrompts {
  String? invite = 'abc';
  @override
  Future<String?> token() async => invite;
  @override
  Future<String?> email() async => 'alice@example.org';
  @override
  Future<bool> confirmEmail(String address) async =>
      address == 'alice@example.org';
  @override
  Future<bool> acceptTerms(Map<String, Object?> policies) async =>
      policies.containsKey('privacy');
  @override
  Future<bool> browser(Uri url) async {
    expect(
      url.toString(),
      'https://hs.example/_matrix/client/v3/auth/m.login.recaptcha/fallback/web?session=one',
    );
    return true;
  }
}

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);
http.Response _login() => _json({
  'flows': [
    {'type': 'm.login.password'},
  ],
});
http.Response _challenge(List<String> stages, List<String> done) => _json({
  'session': 'one',
  'flows': [
    {'stages': stages},
  ],
  'completed': done,
  'params': {
    'm.login.terms': {
      'policies': {'privacy': {}},
    },
  },
}, 401);

void main() {
  final config = MatrixConfig.login('@alice:example.org', 'password');
  test('registration keeps a single UIA session across delegated discovery, terms, email and browser verification', () async {
    const stages = [
      'm.login.terms',
      'm.login.email.identity',
      'm.login.recaptcha',
      'm.login.dummy',
    ];
    final done = <String>[];
    String? secret;
    final client = MockClient((request) async {
      final url = request.url;
      if (url.path == '/.well-known/matrix/client') {
        expect(url.host, 'example.org');
        return _json({
          'm.homeserver': {'base_url': 'https://hs.example'},
        });
      }
      expect(url.host, 'hs.example');
      if (url.path.endsWith('/login')) return _login();
      final body = jsonDecode(request.body) as Map;
      if (url.path.endsWith('/email/requestToken')) {
        expect(body['email'], 'alice@example.org');
        secret = body['client_secret'] as String;
        return _json({'sid': 'mail'});
      }
      expect(url.path, '/_matrix/client/v3/register');
      expect(body['inhibit_login'], true);
      expect(body['username'], 'alice');
      if (body['auth'] == null) return _challenge(stages, done);
      final auth = body['auth'] as Map;
      expect(auth['session'], 'one');
      final stage = stages[done.length];
      if (stage == 'm.login.recaptcha') {
        expect(auth.containsKey('type'), false);
      } else {
        expect(auth['type'], stage);
      }
      if (stage == 'm.login.email.identity') {
        expect(secret, isNotEmpty);
        expect(auth['threepid_creds'], {
          'client_secret': secret,
          'sid': 'mail',
        });
      }
      done.add(stage);
      return done.length == stages.length
          ? _json({'user_id': '@alice:example.org'})
          : _challenge(stages, done);
    });
    final result = await registerMatrixAccount(
      config,
      _Prompts(),
      client: client,
    );
    expect(result?.server.host, 'hs.example');
    expect(result?.userId, config.userId);
    expect(done, stages);
  });

  test('custom host skips discovery and cancellation stops before token submission', () async {
    final custom = MatrixConfig.login(
      config.userId,
      'password',
      host: 'hs.example',
    );
    var calls = 0;
    final client = MockClient((request) async {
      expect(request.url.host, 'hs.example');
      if (request.url.path.endsWith('/login')) return _login();
      calls++;
      final body = jsonDecode(request.body);
      if (body['auth'] == null) {
        return _challenge(['m.login.registration_token'], []);
      }
      expect(body['auth']['token'], 'abc');
      return _json({'errcode': 'M_USER_IN_USE'}, 400);
    });
    expect(
      await registerMatrixAccount(
        custom,
        _Prompts()..invite = null,
        client: client,
      ),
      isNull,
    );
    expect(calls, 1);
    await expectLater(
      registerMatrixAccount(custom, _Prompts(), client: client),
      throwsA(RegistrationFailure.taken),
    );
  });

  test('insecure discovery cannot receive a registration password', () async {
    final client = MockClient((request) async {
      expect(request.method, 'GET');
      return _json({
        'm.homeserver': {'base_url': 'http://hs.example'},
      });
    });
    await expectLater(
      registerMatrixAccount(config, _Prompts(), client: client),
      throwsA(RegistrationFailure.insecure),
    );
  });
}
