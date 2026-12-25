// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later

/// The emoji offered without opening the full palette.
///
/// Curated defaults with emoji presentation by default. U+2764 (`❤`) is not
/// used: without U+FE0F, Linux draws it as a black glyph beside the coloured
/// ones, so the heart slot is 💗 (U+1F497). The full reaction set still follows
/// Gajim (`isReactionEmoji`): flags and multi-code-point sequences are allowed.
const kQuickReactions = <String>['👍', '💗', '😂', '😮', '😢', '🔥', '🙏'];

/// One emoji and the people who chose it, as the UI needs it.
class ReactionGroup {
  const ReactionGroup({
    required this.emoji,
    required this.reactors,
    required this.mine,
  });

  final String emoji;

  /// Bare JIDs, so two devices of one person can be told apart — a user
  /// reacting from their phone and laptop is two reactions, which is what every
  /// other client shows.
  final Set<String> reactors;

  /// True when one of them is us. Decides the chip's tint, and is what makes
  /// tapping it withdraw rather than add.
  final bool mine;

  int get count => reactors.length;

  factory ReactionGroup.fromRow(
    ({String emoji, Set<String> reactors, bool mine}) row,
  ) {
    return ReactionGroup(
      emoji: row.emoji,
      reactors: row.reactors,
      mine: row.mine,
    );
  }
}
