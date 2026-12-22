// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/logging/dev_log.dart';
import 'package:resonchat/logging/dev_log_prefs.dart';
import 'package:resonchat/platform/save_destination.dart';
import 'package:resonchat/ui_features/expressive.dart';

class DeveloperSection extends StatefulWidget {
  const DeveloperSection({super.key});
  @override
  State<DeveloperSection> createState() => _DeveloperSectionState();
}

class _DeveloperSectionState extends State<DeveloperSection> {
  bool _devLogEnabled = false;
  @override
  void initState() {
    super.initState();
    unawaited(_reloadDevLog());
  }

  Future<void> _reloadDevLog() async {
    final enabled = await loadDevLogEnabled();
    if (!mounted) return;
    setState(() => _devLogEnabled = enabled);
  }

  /// Turning the mode on raises the log level and opens the file; turning it
  /// off closes it. Logging starts here rather than at the next launch so that
  /// reproducing something means "flip it, do the thing".
  Future<void> _setDevLog(bool enabled) async {
    await devLog.setEnabled(enabled);
    if (!mounted) return;
    setState(() => _devLogEnabled = enabled);
  }

  /// Copies the newest log into Downloads. This is the whole point of the
  /// mode on a phone: the file has to be reachable by a file manager or a
  /// share sheet without a cable.
  Future<void> _exportDevLog() async {
    final l10n = context.l10n;
    String? path;
    Object? failure;
    try {
      path = await devLog.exportToDownloads();
    } on SaveCancelled {
      return;
    } catch (e) {
      failure = e;
    }
    if (!mounted) return;
    final message = failure != null
        ? l10n.devLogExportFailed('$failure')
        : path == null
        ? l10n.devLogExportEmpty
        : l10n.savedToPath(path);
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return ExpressiveGroup(
      children: [
        SwitchListTile(
          secondary: const Icon(Icons.bug_report_outlined),
          title: Text(l10n.devLogMode),
          subtitle: Text(l10n.devLogModeSummary),
          value: _devLogEnabled,
          onChanged: (v) => unawaited(_setDevLog(v)),
        ),
        if (_devLogEnabled)
          ListTile(
            leading: const Icon(Icons.save_alt),
            title: Text(l10n.devLogExport),
            subtitle: Text(l10n.devLogExportSummary),
            onTap: () => unawaited(_exportDevLog()),
          ),
      ],
    );
  }
}
