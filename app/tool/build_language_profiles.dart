// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

// Run from app/ with Dart, unzip and brotli. Supply the unmodified wheel from
// https://pypi.org/project/lingua-language-detector/1.4.2/#files as data only.
// No Python package is installed or executed. First verify its SHA-256:
// f43ce6e7b8b9ec083907c34fc1bf5d5bacee7fb3191afa90efb3b321e5a85953

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:resonchat/translate/language_profile.dart';

const _directory = 'assets/language_profiles';

Future<List<int>> _extract(String wheel, String name) async {
  final result = await Process.run('unzip', [
    '-p',
    wheel,
    name,
  ], stdoutEncoding: null);
  if (result.exitCode != 0) throw StateError(result.stderr.toString());
  return result.stdout as List<int>;
}

Future<Map<String, double>> _frequencies(
  String wheel,
  String code,
  String n,
) async {
  final data = await _extract(wheel, 'lingua/language-models/$code/$n.json.br');
  final decoder = await Process.start('brotli', ['-dc']);
  final text = decoder.stdout.transform(utf8.decoder).join();
  decoder.stdin.add(data);
  await decoder.stdin.close();
  if (await decoder.exitCode != 0) throw StateError('Invalid $code $n');
  final model = jsonDecode(await text) as Map<String, dynamic>;
  final counts = model['ngrams'] as Map<String, dynamic>;
  final result = <String, double>{};
  for (final entry in counts.entries) {
    final parts = entry.key.split('/');
    final probability = int.parse(parts.first) / int.parse(parts.last);
    for (final gram in (entry.value as String).split(' ')) {
      result[gram] = probability;
    }
  }
  return result;
}

// Lingua stores P(a) and P(b|a). The unpaired counts on each side of a
// letter give the frequencies of word-initial and word-final letters.
Future<Map<int, double>> _pairs(String wheel, String language) async {
  final code = language == 'fil' ? 'tl' : language;
  final singles = await _frequencies(wheel, code, 'unigrams');
  final pairs = await _frequencies(wheel, code, 'bigrams');
  final starts = Map.of(singles);
  final ends = Map.of(singles);
  final result = <int, double>{};
  void add(int left, int right, double probability) {
    if (probability < 0.000005) return;
    final id = pairId(left, right);
    if (result.containsKey(id)) throw StateError('Pair collision: $code $id');
    result[id] = probability;
  }

  for (final entry in pairs.entries) {
    final a = entry.key[0];
    final b = entry.key[1];
    final p = (singles[a] ?? 0) * entry.value;
    starts[b] = (starts[b] ?? 0) - p;
    ends[a] = (ends[a] ?? 0) - p;
    add(a.codeUnitAt(0), b.codeUnitAt(0), p);
  }
  for (final letter in singles.keys) {
    add(0, letter.codeUnitAt(0), starts[letter]!);
    add(letter.codeUnitAt(0), 0, ends[letter]!);
  }
  return result;
}

// Compare each language to the equal-weight mixture of its script peers.
// Rank by contribution to symmetric KL divergence, then pack by pair ID.
ByteData _pack(Map<int, double> local, Map<int, double> sum, int peers) {
  final features = <({int id, int weight, double rank})>[];
  for (final entry in sum.entries) {
    final p = local[entry.key] ?? 0;
    final q = (entry.value - p) / peers;
    final bits = log((q + 0.00005) / (p + 0.00005)) / ln2;
    final weight = (16 * bits).round().clamp(-64, 64);
    features.add((id: entry.key, weight: weight, rank: (q - p) * bits));
  }
  features.sort(
    (a, b) =>
        b.rank != a.rank ? b.rank.compareTo(a.rank) : a.id.compareTo(b.id),
  );
  final data = ByteData(LanguageProfile.size);
  final selected = features.sublist(0, data.lengthInBytes ~/ 4)
    ..sort((a, b) => a.id.compareTo(b.id));
  for (final (i, f) in selected.indexed) {
    data.setUint32(4 * i, (f.id << 8) | (f.weight & 255));
  }
  return data;
}

Future<void> main(List<String> args) async {
  final wheel = args.single;
  if (!wheel.endsWith('/lingua_language_detector-1.4.2-py3-none-any.whl') &&
      wheel != 'lingua_language_detector-1.4.2-py3-none-any.whl') {
    throw ArgumentError('Expected the Lingua 1.4.2 wheel');
  }
  await Directory(_directory).create(recursive: true);
  for (final group in profileGroups.values) {
    final profiles = <String, Map<int, double>>{};
    final sum = <int, double>{};
    for (final language in group.split(' ')) {
      final pairs = profiles[language] = await _pairs(wheel, language);
      for (final entry in pairs.entries) {
        sum[entry.key] = (sum[entry.key] ?? 0) + entry.value;
      }
    }
    for (final entry in profiles.entries) {
      final packed = _pack(entry.value, sum, profiles.length - 1);
      await File('$_directory/${entry.key}.bin')
          .writeAsBytes(packed.buffer.asUint8List());
    }
  }
  final license = await _extract(
    wheel,
    'lingua_language_detector-1.4.2.dist-info/LICENSE.txt',
  );
  await File('$_directory/NOTICE.txt').writeAsString(
    'Derived from Lingua 1.4.2 by Peter M. Stahl (Apache-2.0).\n'
    'https://pypi.org/project/lingua-language-detector/1.4.2/\n'
    'Training source: Leipzig Corpora Collection, https://wortschatz.uni-leipzig.de/\n'
    'ResonChat: converted unigram and bigram statistics to quantized,\n'
    'contrastive language profiles. See tool/build_language_profiles.dart.\n\n'
    '${utf8.decode(license)}',
  );
}
