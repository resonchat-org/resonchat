// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/l10n/l10n.dart';
import 'package:resonchat/ui_core/layout/two_column_layout.dart';
import 'package:resonchat/ui_core/theme/theme.dart';

class DesktopLicensesPage extends StatefulWidget {
  const DesktopLicensesPage({super.key});

  @override
  State<DesktopLicensesPage> createState() => _DesktopLicensesPageState();
}

class _DesktopLicensesPageState extends State<DesktopLicensesPage> {
  late final _packages = _readPackages();
  _Package? _selected;

  @override
  Widget build(BuildContext context) {
    final labels = MaterialLocalizations.of(context);
    // Leave enough room for a readable document beside the settings list.
    final split = MediaQuery.sizeOf(context).width >= 640;
    final detailOnly = !split && _selected != null;
    return PopScope(
      canPop: !detailOnly,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && detailOnly) setState(() => _selected = null);
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): () =>
              Navigator.maybePop(context),
        },
        child: Focus(
          autofocus: true,
          skipTraversal: true,
          child: Scaffold(
            appBar: AppBar(title: Text(labels.licensesPageTitle)),
            body: FutureBuilder(
              future: _packages,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text(context.l10n.operationFailed));
                }
                final packages = snapshot.data;
                if (packages == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (packages.isEmpty) {
                  return Center(
                    child: Text(labels.licensesPackageDetailText(0)),
                  );
                }
                final active = _selected ?? packages.first;
                if (detailOnly) return _LicenseDocument(active);
                final list = _directory(
                  context,
                  packages,
                  split ? active : null,
                );
                if (!split) return list;
                return TwoColumnLayout(
                  listWidth: 280,
                  list: list,
                  detail: _LicenseDocument(active),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _directory(
    BuildContext context,
    List<_Package> packages,
    _Package? active,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final labels = MaterialLocalizations.of(context);
    return ListView.builder(
      key: const PageStorageKey('license-packages'),
      primary: false,
      padding: const EdgeInsets.all(8),
      itemCount: packages.length,
      itemBuilder: (context, index) {
        final package = packages[index];
        return ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppDimens.menuRadius),
          ),
          selected: package == active,
          selectedTileColor: scheme.secondaryContainer,
          selectedColor: scheme.onSecondaryContainer,
          title: Text(package.name),
          subtitle: Text(
            labels.licensesPackageDetailText(package.entries.length),
          ),
          trailing: active == null ? const Icon(Icons.chevron_right) : null,
          onTap: () => setState(() => _selected = package),
        );
      },
    );
  }
}

class _Package {
  _Package(this.name);

  final String name;
  final entries = <LicenseEntry>[];

  // Only decode opened packages. A null row separates distinct licenses.
  late final paragraphs = <LicenseParagraph?>[
    for (final (index, entry) in entries.indexed) ...[
      if (index != 0) null,
      ...entry.paragraphs,
    ],
  ];
}

Future<List<_Package>> _readPackages() async {
  final packages = <String, _Package>{};
  await for (final entry in LicenseRegistry.licenses) {
    for (final name in entry.packages) {
      packages.putIfAbsent(name, () => _Package(name)).entries.add(entry);
    }
  }
  // Match LicensePage: keep the first registered package above the sorted list.
  final sorted = packages.values.skip(1).toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  return [...packages.values.take(1), ...sorted];
}

class _LicenseDocument extends StatelessWidget {
  const _LicenseDocument(this.package);

  final _Package package;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final paragraphs = package.paragraphs;
    return SelectionArea(
      key: PageStorageKey(package),
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: ListView.builder(
            primary: false,
            padding: const EdgeInsets.all(20),
            itemCount: paragraphs.length + 1,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Text(package.name, style: text.titleLarge);
              }
              final paragraph = paragraphs[index - 1];
              if (paragraph == null) return const Divider(height: 32);
              final centered =
                  paragraph.indent == LicenseParagraph.centeredIndent;
              return Padding(
                padding: EdgeInsetsDirectional.only(
                  top: centered ? 16 : 10,
                  start: centered ? 0 : 16.0 * paragraph.indent.clamp(0, 4),
                ),
                child: Text(
                  paragraph.text,
                  textAlign: centered ? TextAlign.center : TextAlign.start,
                  style: centered ? text.titleSmall : text.bodyMedium,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
