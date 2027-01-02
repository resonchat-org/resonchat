// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:resonchat/domain/account/account.dart';

class XmppConfig implements AccountConfig {
  const XmppConfig(this.jid, this.password, this.host);

  final String jid;
  @override
  final String password;
  final String? host;

  static String normalize(String jid) =>
      jid.trim().split('/').first.toLowerCase();

  @override
  ProtocolId get protocol => ProtocolId.xmpp;
  @override
  String get userId => normalize(jid);
  @override
  String get defaultLabel => userId.split('@').first;

  @override
  Map<String, dynamic> toJson() => {
    'jid': jid,
    'password': password,
    if (host?.isNotEmpty == true) 'host': host,
  };

  factory XmppConfig.fromJson(Map<String, dynamic> json) => XmppConfig(
    json['jid'] as String,
    json['password'] as String,
    json['host'] as String?,
  );
}
