// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared SOCKS5 editor (login + settings). Prefs live in [appPrefs].

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/net/socks5_config.dart';
import 'package:resonchat/persistence/prefs_database.dart';
import 'package:resonchat/ui_features/calls/call_settings.dart';

/// Bottom sheet: enable SOCKS5 + host + port.
Future<void> showSocks5ProxySheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: const _Socks5ProxySheet(),
    ),
  );
}

class _Socks5ProxySheet extends StatefulWidget {
  const _Socks5ProxySheet();

  @override
  State<_Socks5ProxySheet> createState() => _Socks5ProxySheetState();
}

class _Socks5ProxySheetState extends State<_Socks5ProxySheet> {
  bool _enabled = appNetwork.config.enabled;
  final _host = TextEditingController(text: appNetwork.config.host);
  final _port = TextEditingController(text: appNetwork.config.port.toString());

  Future<void> _save() async {
    final l10n = context.l10n;
    final host = _host.text.trim();
    if (host.isEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.socks5ProxyInvalidHost)));
      return;
    }
    final parsed = int.tryParse(_port.text.trim());
    if (parsed == null || parsed < 1 || parsed > 65535) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(l10n.socks5ProxyInvalidPort)));
      return;
    }

    final config = Socks5ProxyConfig(
      enabled: _enabled,
      host: host,
      port: parsed,
    );
    if (!await confirmCallPolicy(
      context,
      proxy: config.enabled,
      enabled: calls.enabled,
    )) {
      return;
    }
    await appPrefs.setSocks5Proxy(config);
    appNetwork.config = config;

    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(l10n.socks5ProxyApplied)));
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _host.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SwitchListTile(
              secondary: const Icon(Icons.vpn_key_outlined),
              title: Text(l10n.socks5Proxy),
              subtitle: Text(l10n.socks5ProxySummary),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            if (_enabled) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _host,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(labelText: l10n.socks5ProxyHost),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _port,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l10n.socks5ProxyPort,
                    helperText: l10n.socks5ProxyPortHint,
                  ),
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: FilledButton(
                onPressed: () => unawaited(_save()),
                child: Text(l10n.save),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
