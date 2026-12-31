// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Shared SOCKS5 editor (login + settings). Prefs live in [globalDatabase].

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/domain/calls/calls.dart';
import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/net/app_network.dart';
import 'package:resonchat/net/socks5_config.dart';
import 'package:resonchat/persistence/global/global_database.dart';
import 'package:resonchat/ui_core/feedback/app_notice.dart';
import 'package:resonchat/ui_core/overlays/adaptive_form.dart';
import 'package:resonchat/ui_features/calls/call_settings.dart';

/// Configure SOCKS5, its host and its port.
Future<void> showSocks5ProxySheet(BuildContext context) {
  return showAdaptivePanel<void>(
    context: context,
    size: FormSize.large,
    title: context.l10n.socks5Proxy,
    builder: (_) => const _Socks5ProxySheet(),
  );
}

class _Socks5ProxySheet extends StatefulWidget {
  const _Socks5ProxySheet();

  @override
  State<_Socks5ProxySheet> createState() => _Socks5ProxySheetState();
}

class _Socks5ProxySheetState extends State<_Socks5ProxySheet> {
  bool _hostInvalid = false, _portInvalid = false;
  bool _enabled = appNetwork.config.enabled;
  final _host = TextEditingController(text: appNetwork.config.host);
  final _port = TextEditingController(text: appNetwork.config.port.toString());

  Future<void> _save() async {
    final l10n = context.l10n;
    // Hidden draft fields must never prevent disabling the proxy.
    final previous = appNetwork.config;
    final host = _enabled ? _host.text.trim() : previous.host;
    final parsed = _enabled ? int.tryParse(_port.text.trim()) : previous.port;
    if (host.isEmpty || parsed == null || parsed < 1 || parsed > 65535) {
      setState(() {
        _hostInvalid = host.isEmpty;
        _portInvalid = parsed == null || parsed < 1 || parsed > 65535;
      });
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
    await globalDatabase.preferencesDao.setSocks5Proxy(config);
    appNetwork.config = config;

    if (!mounted) return;
    AppNotice.of(context).success(l10n.socks5ProxyApplied);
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
              title: Text(l10n.enableSocks5Proxy),
              subtitle: Text(l10n.enableSocks5ProxySummary),
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
            ),
            if (_enabled) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _host,
                  onChanged: (_) {
                    if (_hostInvalid) setState(() => _hostInvalid = false);
                  },
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: InputDecoration(
                    labelText: l10n.socks5ProxyHost,
                    errorText: _hostInvalid
                        ? l10n.socks5ProxyInvalidHost
                        : null,
                    errorMaxLines: 3,
                    helperText: l10n.socks5ProxyHostHint,
                    helperMaxLines: 3,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: TextField(
                  controller: _port,
                  onChanged: (_) {
                    if (_portInvalid) setState(() => _portInvalid = false);
                  },
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: l10n.socks5ProxyPort,
                    errorText: _portInvalid
                        ? l10n.socks5ProxyInvalidPort
                        : null,
                    errorMaxLines: 3,
                    helperText: l10n.socks5ProxyPortHint,
                    helperMaxLines: 3,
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
