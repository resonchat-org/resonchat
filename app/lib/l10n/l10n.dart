// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:flutter/widgets.dart';

import 'package:intl/intl.dart';

import 'package:resonchat/l10n/generated/app_localizations.dart';

export 'package:resonchat/l10n/generated/app_localizations.dart';

extension AppLocalizationsX on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

extension ListFormatting on AppLocalizations {
  String joinLabels(Iterable<String> labels) =>
      labels.join(localeName.startsWith('zh') ? '、' : ', ');
}

extension ChatDateFormatting on AppLocalizations {
  String chatDayLabel(DateTime timestamp, {bool preview = false}) {
    final date = timestamp.toLocal();
    final now = DateTime.now();
    final day = DateTime(date.year, date.month, date.day);
    if (day == DateTime(now.year, now.month, now.day)) {
      if (!preview) return today;
      final hour = date.hour.toString().padLeft(2, '0');
      final minute = date.minute.toString().padLeft(2, '0');
      return '$hour:$minute';
    }
    if (day == DateTime(now.year, now.month, now.day - 1)) return yesterday;
    return preview ? chatListDate(date) : chatDate(date);
  }

  String chatDate(DateTime date) => DateFormat.yMMMMd(localeName).format(date);

  String chatListDate(DateTime date) =>
      DateFormat.MMMd(localeName).format(date);
}
