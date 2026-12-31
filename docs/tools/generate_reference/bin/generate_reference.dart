// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

// Keep the public guide focused on entry points, not every class in the app.
const modules = [
  'AccountHub',
  'Outbox',
  'MessageSchedule',
  'ChatRef',
  'CallController',
  'AppWiring',
  'GlobalDatabase',
  'AccountDatabase',
  'MigrationInput',
  'AppNetwork',
  'MatrixAccountSecurity',
  'PqOmemoManager',
  'AppColors',
  'ChatViewModel',
];
const contracts = [
  'Protocol',
  'AccountSession',
  'ContactService',
  'ConversationService',
  'MessagingService',
  'Timeline',
  'CallService',
];

class Entry {
  Entry(this.path, this.node);
  final String path;
  final ClassDeclaration node;
  String get name => node.namePart.typeName.lexeme;
  String get link =>
      '[`$name`](https://github.com/resonchat-org/resonchat/blob/main/app/lib/$path)';

  String get summary {
    final comment = node.documentationComment;
    if (comment == null) {
      throw StateError('Missing documentation for $name in $path');
    }
    return comment.tokens
        .map((line) => line.lexeme.replaceFirst(RegExp(r'^/// ?'), ''))
        .takeWhile((line) => line.isNotEmpty)
        .join(' ')
        .replaceAllMapped(RegExp(r'\[(\w+)\]'), (m) => '`${m[1]}`')
        .replaceAll('|', r'\|');
  }

  Iterable<String> get parents sync* {
    if (node.extendsClause case final clause?) {
      yield clause.superclass.name.lexeme;
    }
    for (final type in node.implementsClause?.interfaces ?? <NamedType>[]) {
      yield type.name.lexeme;
    }
  }
}

void main(List<String> args) {
  final root = Platform.script.resolve('../../../../');
  final lib = Directory.fromUri(root.resolve('app/lib/'));
  final entries = <Entry>[];
  for (final file
      in lib.listSync(recursive: true, followLinks: false).whereType<File>()) {
    final path = file.uri.path.substring(lib.uri.path.length);
    if (!path.endsWith('.dart') ||
        path.endsWith('.g.dart') ||
        path.contains('/generated/') ||
        path.endsWith('.freezed.dart')) {
      continue;
    }
    final unit = parseString(content: file.readAsStringSync(), path: path).unit;
    for (final node in unit.declarations.whereType<ClassDeclaration>()) {
      entries.add(Entry(path, node));
    }
  }
  Entry find(String name) => entries.singleWhere(
    (entry) => entry.name == name,
    orElse: () => throw StateError('Missing declaration for $name'),
  );

  // Follow abstract intermediates such as AccountCalls. Require an unambiguous
  // implementation in each adapter instead of guessing from a class prefix.
  String adapter(String contract, String protocol) {
    final types = {contract};
    for (var previous = 0; previous != types.length;) {
      previous = types.length;
      for (final e in entries) {
        if (e.node.abstractKeyword != null && e.parents.any(types.contains)) {
          types.add(e.name);
        }
      }
    }
    return entries
        .singleWhere(
          (e) =>
              e.path.startsWith('protocols/$protocol/') &&
              e.node.abstractKeyword == null &&
              e.parents.any(types.contains),
          orElse: () =>
              throw StateError('Missing $protocol implementation of $contract'),
        )
        .link;
  }

  final page = StringBuffer('''---
title: Code reference
description: Find the Dart classes responsible for each part of ResonChat and compare XMPP and Matrix implementations.
sidebar:
  order: 10
editUrl: false
---

Generated from Dart declarations and their documentation comments. Select a class to open its source on GitHub.

## Module entry points

| Module | Class | Responsibility |
| --- | --- | --- |
''');
  entries.sort((a, b) => a.path.compareTo(b.path));
  for (final name in modules) {
    final variants = entries.where((e) => e.name == name);
    if (variants.isEmpty) throw StateError('Missing module entry for $name');
    for (final entry in variants) {
      final module = entry.path.split('/').first;
      final label = variants.length == 1 ? module : entry.path;
      page.writeln('| `$label` | ${entry.link} | ${entry.summary} |');
    }
  }
  page.writeln();
  page.writeln('''
## Service contracts

| Contract | XMPP | Matrix |
| --- | --- | --- |''');
  for (final entry in contracts.map(find)) {
    page.writeln(
      '| ${entry.link} | ${adapter(entry.name, 'xmpp')} | ${adapter(entry.name, 'matrix')} |',
    );
  }
  page.writeln();
  for (final entry in contracts.map(find)) {
    page.writeln('- **${entry.name}** — ${entry.summary}');
  }
  final output = File.fromUri(
    root.resolve('docs/src/content/docs/reference/code.mdx'),
  );
  if (args.contains('--check')) {
    if (!output.existsSync() || output.readAsStringSync() != page.toString()) {
      stderr.writeln('Code reference is stale. Run pnpm reference in docs/.');
      exitCode = 1;
    }
  } else {
    output.writeAsStringSync(page.toString());
  }
}
