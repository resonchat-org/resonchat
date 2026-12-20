// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:matrix/matrix_api_lite.dart' as mx;

import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/protocols/matrix/config.dart';

/// A cancelled prompt ends the attempt without submitting another stage.
abstract interface class RegistrationPrompts {
  Future<String?> token();
  Future<String?> email();
  Future<bool> confirmEmail(String address);
  Future<bool> acceptTerms(Map<String, Object?> policies);
  Future<bool> browser(Uri url);
}

enum RegistrationFailure {
  discovery,
  passwordUnsupported,
  insecure,
  disabled,
  taken,
  username,
  weakPassword,
  limited,
  verification,
  email,
  unreachable,
  failed,
}

const _dummy = 'm.login.dummy';
const _terms = 'm.login.terms';
const _email = 'm.login.email.identity';
const _tokens = {
  'm.login.registration_token',
  'org.matrix.msc3231.login.registration_token',
};
const _timeout = Duration(seconds: 30);

/// Use the least demanding available flow. The server remains authoritative
/// about completed stages, including those completed in the browser.
String _nextStage(mx.MatrixException challenge) {
  final completed = challenge.completedAuthenticationFlows.toSet();
  final choices = <List<String>>[];
  for (final flow
      in challenge.authenticationFlows ?? <mx.AuthenticationFlow>[]) {
    if (!flow.stages.toSet().containsAll(completed)) continue;
    final pending = flow.stages.where((s) => !completed.contains(s)).toList();
    if (pending.isNotEmpty) choices.add(pending);
  }
  if (choices.isEmpty) throw RegistrationFailure.verification;
  // Prefer native prompts, then minimize the number of steps.
  bool needsBrowser(String stage) =>
      stage != _dummy &&
      stage != _terms &&
      stage != _email &&
      !_tokens.contains(stage);
  choices.sort((a, b) {
    final byBrowser = a
        .where(needsBrowser)
        .length
        .compareTo(b.where(needsBrowser).length);
    if (byBrowser != 0) return byBrowser;
    return a
        .where((s) => s != _dummy)
        .length
        .compareTo(b.where((s) => s != _dummy).length);
  });
  return choices.first.first;
}

Future<Uri> _discover(mx.MatrixApi api) async {
  Uri server;
  try {
    server = (await api.getWellknown().timeout(_timeout)).mHomeserver.baseUrl;
  } catch (_) {
    // A domain may serve the client API itself without publishing discovery.
    return api.homeserver!;
  }
  if (server.scheme != 'https' ||
      MatrixConfig.parseServer(server.toString()) == null) {
    throw RegistrationFailure.insecure;
  }
  return server;
}

RegistrationFailure _failure(mx.MatrixException error) =>
    switch (error.errcode) {
      'M_USER_IN_USE' || 'M_EXCLUSIVE' => RegistrationFailure.taken,
      'M_INVALID_USERNAME' => RegistrationFailure.username,
      'M_WEAK_PASSWORD' => RegistrationFailure.weakPassword,
      'M_LIMIT_EXCEEDED' => RegistrationFailure.limited,
      'M_FORBIDDEN' || 'M_UNRECOGNIZED' => RegistrationFailure.disabled,
      'M_THREEPID_IN_USE' || 'M_THREEPID_DENIED' => RegistrationFailure.email,
      'M_UNAUTHORIZED' ||
      'M_CAPTCHA_INVALID' ||
      'M_THREEPID_AUTH_FAILED' => RegistrationFailure.verification,
      _ => RegistrationFailure.failed,
    };

/// Register without creating an extra device. The ordinary password login
/// then initializes the encrypted device inside the account's own database.
Future<MatrixConfig?> registerMatrixAccount(
  MatrixConfig config,
  RegistrationPrompts prompts, {
  http.Client? client,
}) async {
  if (config.password == null || config.password!.isEmpty) {
    throw RegistrationFailure.weakPassword;
  }
  var discovered = false;
  final network = client ?? appNetwork.createHttpClient();
  final api = mx.MatrixApi(homeserver: config.server, httpClient: network);
  try {
    final server = config.serverOverride ?? await _discover(api);
    api.homeserver = server.path.endsWith('/')
        ? server
        : server.replace(path: '${server.path}/');
    // A delegated-only server cannot complete our password sign-in.
    final flows = await api.getLoginFlows().timeout(_timeout);
    if (flows == null ||
        !flows.any((f) => f.type == mx.AuthenticationTypes.password)) {
      throw RegistrationFailure.passwordUnsupported;
    }
    discovered = true;
    final user = mx.UserId(config.userId);
    mx.AuthenticationData? auth;
    String? session;
    final attempted = <String>{};
    while (true) {
      try {
        final result = await api
            .register(
              username: user.localpart,
              password: config.password,
              inhibitLogin: true,
              auth: auth,
            )
            .timeout(_timeout);
        if (!MatrixConfig.validUserId(result.userId)) {
          throw RegistrationFailure.failed;
        }
        return MatrixConfig(
          result.userId,
          serverOverride: server,
          password: config.password,
        );
      } on mx.MatrixException catch (e) {
        if (!e.requireAdditionalAuthentication) rethrow;
        final id = e.session;
        if (id == null || id.isEmpty || (session != null && id != session)) {
          throw RegistrationFailure.verification;
        }
        session = id;
        final stage = _nextStage(e);
        if (!attempted.add(stage) || attempted.length > 12) {
          throw RegistrationFailure.verification;
        }
        auth = await _completeStage(
          api,
          prompts,
          id,
          stage,
          e.authenticationParams?[stage],
        );
        if (auth == null) return null;
      }
    }
  } on mx.MatrixException catch (e) {
    throw _failure(e);
  } on http.ClientException {
    throw RegistrationFailure.unreachable;
  } on TimeoutException {
    throw RegistrationFailure.unreachable;
  } on RegistrationFailure {
    rethrow;
  } catch (_) {
    throw discovered
        ? RegistrationFailure.failed
        : RegistrationFailure.discovery;
  } finally {
    if (client == null) network.close();
  }
}

Future<mx.AuthenticationData?> _completeStage(
  mx.MatrixApi api,
  RegistrationPrompts prompts,
  String session,
  String stage,
  Object? params,
) async {
  final fields = <String, Object?>{};
  if (_tokens.contains(stage)) {
    final token = await prompts.token();
    if (token == null) return null;
    fields['token'] = token;
  } else if (stage == _email) {
    final email = await prompts.email();
    if (email == null) return null;
    final random = Random.secure();
    final secret = List.generate(
      32,
      (_) => random.nextInt(36).toRadixString(36),
    ).join();
    final response = await api
        .requestTokenToRegisterEmail(secret, email, 1)
        .timeout(_timeout);
    if (!await prompts.confirmEmail(email)) return null;
    fields['threepid_creds'] = {'sid': response.sid, 'client_secret': secret};
  } else if ((stage, params) case (
    _terms,
    {'policies': final Map<String, Object?> policies},
  )) {
    if (policies.isEmpty || !await prompts.acceptTerms(policies)) return null;
  } else if (stage != _dummy) {
    // The fallback page completes this stage against the same UIA session.
    if (!RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(stage) ||
        stage.startsWith('.')) {
      throw RegistrationFailure.verification;
    }
    final url = api.homeserver!
        .resolve('_matrix/client/v3/auth/$stage/fallback/web')
        .replace(queryParameters: {'session': session});
    if (!await prompts.browser(url)) return null;
    return mx.AuthenticationData(session: session);
  }
  return mx.AuthenticationData(
    session: session,
    type: stage,
    additionalFields: fields,
  );
}
