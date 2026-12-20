// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:resonchat/domain/messaging/auto_reply.dart';
import 'package:resonchat/persistence/auto_reply.dart';
import 'package:resonchat/state/providers.dart';

final autoReplyProvider =
    AsyncNotifierProvider.autoDispose<AutoReplyViewModel, AutoReplyConfig>(
      AutoReplyViewModel.new,
    );

class AutoReplyViewModel extends AutoDisposeAsyncNotifier<AutoReplyConfig> {
  bool _disposed = false;
  @override
  Future<AutoReplyConfig> build() {
    _disposed = false;
    ref.onDispose(() => _disposed = true);
    return loadAutoReply(ref.watch(prefsDatabaseProvider));
  }

  Future<void> _save(AutoReplyConfig config) async {
    final prefs = ref.read(prefsDatabaseProvider);
    state = AsyncData(config);
    try {
      await saveAutoReply(config, prefs: prefs);
    } catch (error, stack) {
      if (!_disposed && state.valueOrNull == config) {
        state = AsyncError(error, stack);
      }
    }
  }

  Future<void> enable(bool enabled) =>
      _save(AutoReplyConfig(enabled: enabled, rules: state.requireValue.rules));

  Future<void> edit(String id, AutoReplyRule? replacement) {
    final current = state.requireValue;
    final rules = [...current.rules];
    final index = rules.indexWhere((rule) => rule.id == id);
    if (replacement == null) {
      rules.removeWhere((rule) => rule.id == id);
    } else if (index < 0) {
      rules.add(replacement);
    } else {
      rules[index] = replacement;
    }
    return _save(AutoReplyConfig(enabled: current.enabled, rules: rules));
  }

  Future<void> reorder(int from, int to) {
    final current = state.requireValue;
    final rules = [...current.rules];
    rules.insert(to, rules.removeAt(from));
    return _save(AutoReplyConfig(enabled: current.enabled, rules: rules));
  }
}
