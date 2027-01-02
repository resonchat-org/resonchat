// Copyright (C) 2026 ResonChat contributors.
// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Design tokens following the Telegram-Android look.
//
// Layout and interaction conventions are translated from Telegram for
// Android (GPL-2.0-or-later); the colour values below are our own
// sampling.

import 'package:material_ui/material_ui.dart';

import 'package:resonchat/ui_core/layout/app_layout.dart';
import 'package:resonchat/ui_core/theme/motion.dart';

/// Colour emoji families, most specific platform first.
///
/// On Linux, boot calls `ensureSystemColorEmojiFont` to FontLoader-register
/// the system `NotoColorEmoji.ttf` under this first name when
/// `fonts-noto-color-emoji` is installed — otherwise Flutter/fontconfig often
/// picks Symbola or Noto Sans Symbols (monochrome / missing glyphs). Gajim
/// avoids that via Pango's emoji family switch; we cannot. Apple / Segoe /
/// Android names cover the other platforms without loading a file.
const List<String> kColorEmojiFallback = <String>[
  'Noto Color Emoji',
  'Apple Color Emoji',
  'Segoe UI Emoji',
  'Android Emoji',
];

/// A style for strings that are only emoji.
///
/// The emoji families are the primary, not merely a fallback, because there is
/// no text in the string that should win over them.
///
/// Do not add [kColorEmojiFallback] to mixed text (message bodies, timestamps,
/// composers). Noto Color Emoji also covers ASCII digits, and its digits are
/// over one em wide, so using it as a fallback makes every number look spaced
/// out. Emoji-only widgets call this helper instead.
TextStyle emojiTextStyle({double fontSize = 22, Color? color}) {
  return TextStyle(
    fontSize: fontSize,
    color: color,
    fontFamily: kColorEmojiFallback.first,
    fontFamilyFallback: kColorEmojiFallback,
  );
}

/// [base] with color-emoji families selected for emoji glyphs only.
TextStyle colorEmojiRunStyle(TextStyle base) => base.copyWith(
  fontFamily: kColorEmojiFallback.first,
  fontFamilyFallback: kColorEmojiFallback,
);

bool _isColorEmojiCluster(String cluster) {
  for (final cp in cluster.runes) {
    if ((cp >= 0x1F000 && cp <= 0x1FAFF) || // pictographs, flags, symbols
        (cp >= 0x1F1E6 && cp <= 0x1F1FF) || // regional indicators
        (cp >= 0x2600 && cp <= 0x27BF) || // misc symbols / dingbats
        (cp >= 0x2300 && cp <= 0x23FF) || // technical
        (cp >= 0x2194 && cp <= 0x21AA) || // arrows used as emoji
        cp == 0x2B50 ||
        cp == 0x2B55 ||
        cp == 0x3030 ||
        cp == 0x303D ||
        cp == 0x3297 ||
        cp == 0x3299 ||
        cp == 0x00A9 ||
        cp == 0x00AE ||
        cp == 0x203C ||
        cp == 0x2049 ||
        cp == 0x2122 ||
        cp == 0x2139 ||
        cp == 0x20E3 ||
        cp == 0xFE0F) {
      return true;
    }
  }
  return false;
}

/// Splits [text] into runs so only emoji grapheme clusters ask for the color
/// emoji families. Putting those families on mixed text would pull ASCII
/// digits from Noto Color Emoji, whose digit advances are over one em.
List<InlineSpan> colorEmojiSpans(String text, {TextStyle? style}) {
  if (text.isEmpty) return const <InlineSpan>[];
  final base = style ?? const TextStyle();
  final emojiStyle = colorEmojiRunStyle(base);
  final spans = <InlineSpan>[];
  final buffer = StringBuffer();
  bool? emojiRun;
  void flush() {
    if (buffer.isEmpty) return;
    spans.add(
      TextSpan(
        text: buffer.toString(),
        style: emojiRun == true ? emojiStyle : base,
      ),
    );
    buffer.clear();
  }

  for (final cluster in text.characters) {
    final isEmoji = _isColorEmojiCluster(cluster);
    if (emojiRun != null && emojiRun != isEmoji) {
      flush();
    }
    emojiRun = isEmoji;
    buffer.write(cluster);
  }
  flush();
  return spans;
}

/// A [TextSpan] whose emoji grapheme clusters use color-emoji families.
TextSpan colorEmojiSpan(String text, {TextStyle? style}) {
  final base = style ?? const TextStyle();
  final spans = colorEmojiSpans(text, style: base);
  if (spans.length == 1) return spans.single as TextSpan;
  return TextSpan(style: base, children: spans);
}

/// Text with color emoji runs, keeping [style] for everything else.
class ColoredEmojiText extends StatelessWidget {
  const ColoredEmojiText(
    this.text, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.semanticsLabel,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      colorEmojiSpan(text, style: style),
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
      semanticsLabel: semanticsLabel,
    );
  }
}

/// Supplies shared color roles to widgets through [ThemeExtension].
@immutable
class AppColors extends ThemeExtension<AppColors> {
  const AppColors({
    required this.barBackground,
    required this.pageBackground,
    required this.peerBubble,
    required this.ownBubble,
    required this.ownBubbleFrom,
    required this.textPrimary,
    required this.textSecondary,
    required this.accent,
    required this.unreadBadge,
    required this.online,
    required this.dateSeparator,
    required this.dateSeparatorText,
    required this.danger,
  });

  /// Light theme. Values sampled from Telegram for Android's
  /// `ThemeColors.java` `defaultColors` map (`key_chat_inBubble`
  /// #ffffff, `key_chat_outBubble` #efffde, `key_chat_inTimeText`
  /// #a1aab3, `key_chat_outTimeText` #70b15c, `key_chat_messagePanelHint`
  /// #a4acb3, `key_chat_messagePanelSend` #62b0eb).
  const AppColors.light()
    : barBackground = const Color(0xFF517DA2),
      pageBackground = const Color(0xFFFFFFFF),
      peerBubble = const Color(0xFFFFFFFF),
      ownBubble = const Color(0xFFEFFDE0),
      ownBubbleFrom = const Color(0xFFE2F7D1),
      textPrimary = const Color(0xFF000000),
      textSecondary = const Color(0xFFA1AAB3),
      accent = const Color(0xFF3D9BD4),
      unreadBadge = const Color(0xFF4FAE4E),
      online = const Color(0xFF4FAE4E),
      dateSeparator = const Color(0x19000000),
      dateSeparatorText = const Color(0xFF6D7F8F),
      danger = const Color(0xFFE53935);

  /// Dark theme. Telegram derives these at runtime from the accent colour
  /// (`Theme.java` applies `changeColorAccent` against `isDarkTheme`)
  /// rather than shipping a static dark table, so these are our
  /// hand-tuned equivalents sampled from the night theme's rendered
  /// output, not copies of a literal table.
  const AppColors.dark()
    : barBackground = const Color(0xFF242F3D),
      pageBackground = const Color(0xFF17212B),
      peerBubble = const Color(0xFF182533),
      ownBubble = const Color(0xFF2B5278),
      ownBubbleFrom = const Color(0xFF38536F),
      textPrimary = const Color(0xFFFFFFFF),
      textSecondary = const Color(0xFF6D7F8F),
      accent = const Color(0xFF5EB5F7),
      unreadBadge = const Color(0xFF4FAE4E),
      online = const Color(0xFF4FAE4E),
      dateSeparator = const Color(0x66000000),
      dateSeparatorText = const Color(0xFF8A9BA8),
      danger = const Color(0xFFEF5350);

  final Color barBackground;
  final Color pageBackground;
  final Color peerBubble;
  final Color ownBubble;
  final Color ownBubbleFrom;
  final Color textPrimary;
  final Color textSecondary;
  final Color accent;
  final Color unreadBadge;
  final Color online;
  final Color dateSeparator;
  final Color dateSeparatorText;
  final Color danger;

  @override
  AppColors copyWith({
    Color? barBackground,
    Color? pageBackground,
    Color? peerBubble,
    Color? ownBubble,
    Color? ownBubbleFrom,
    Color? textPrimary,
    Color? textSecondary,
    Color? accent,
    Color? unreadBadge,
    Color? online,
    Color? dateSeparator,
    Color? dateSeparatorText,
    Color? danger,
  }) {
    return AppColors(
      barBackground: barBackground ?? this.barBackground,
      pageBackground: pageBackground ?? this.pageBackground,
      peerBubble: peerBubble ?? this.peerBubble,
      ownBubble: ownBubble ?? this.ownBubble,
      ownBubbleFrom: ownBubbleFrom ?? this.ownBubbleFrom,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      accent: accent ?? this.accent,
      unreadBadge: unreadBadge ?? this.unreadBadge,
      online: online ?? this.online,
      dateSeparator: dateSeparator ?? this.dateSeparator,
      dateSeparatorText: dateSeparatorText ?? this.dateSeparatorText,
      danger: danger ?? this.danger,
    );
  }

  @override
  AppColors lerp(ThemeExtension<AppColors>? other, double t) {
    if (other is! AppColors) return this;
    return AppColors(
      barBackground: Color.lerp(barBackground, other.barBackground, t)!,
      pageBackground: Color.lerp(pageBackground, other.pageBackground, t)!,
      peerBubble: Color.lerp(peerBubble, other.peerBubble, t)!,
      ownBubble: Color.lerp(ownBubble, other.ownBubble, t)!,
      ownBubbleFrom: Color.lerp(ownBubbleFrom, other.ownBubbleFrom, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      unreadBadge: Color.lerp(unreadBadge, other.unreadBadge, t)!,
      online: Color.lerp(online, other.online, t)!,
      dateSeparator: Color.lerp(dateSeparator, other.dateSeparator, t)!,
      dateSeparatorText: Color.lerp(
        dateSeparatorText,
        other.dateSeparatorText,
        t,
      )!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

/// Status colors on the active scheme's inverse surface.
abstract final class NoticeColors {
  static const info = (light: Color(0xFFACD4FF), dark: Color(0xFF155291));
  static const success = (light: Color(0xFF82E4A7), dark: Color(0xFF146438));
  static const warning = (light: Color(0xFFFFD278), dark: Color(0xFF855000));
  static const error = (light: Color(0xFFFF9C97), dark: Color(0xFFA32A26));
}

/// Shared layout and type sizes (bubbles, avatars, list rows, text roles).
class AppDimens {
  const AppDimens._();

  static const double bubbleRadius = 18;
  static const double bubblePaddingH = 10;
  static const double bubblePaddingV = 7;

  /// Shared radius for form controls (inputs, small chips, ink wells).
  static const double controlRadius = 14;
  static const double inputRadius = 20;
  static const double cardRadius = 24;
  static const double dialogRadius = 28;
  static const double menuRadius = 12;
  static const double chatGlassRadius = 22;
  static const double actionMenuWidth = 216;
  static const double actionMenuRowHeight = 48;

  static const double messageFontSize = 16;
  static const double chatTitleFontSize = 16;
  static const double chatSubtitleFontSize = 14;
  static const double timeFontSize = 11;
  static const double sectionHeaderFontSize = 13;
  static const double helperFontSize = 13;
  static const double captionFontSize = 12;

  static const double avatarChats = 44;
  static const double avatarChat = 40;

  /// Inline XEP-0449 sticker box in a chat bubble.
  static const double stickerInlineSide = 152;
  static const double stickerRadius = 12;

  static const workspaceInsets = EdgeInsets.fromLTRB(0, 8, 8, 8);
  static const double bannerTopGap = 6;
  static const double chatsRowHeight = 64;

  /// Shared by the conversation, its member pane and window-wide notices.
  static double chatToolbarHeight(BuildContext context) =>
      twoLineHeight(context, AppLayout.isDesktop ? 52 : 60);

  /// Scale the two text lines together, keeping padding and touch targets stable.
  static double twoLineHeight(BuildContext context, double base) {
    const lines = 40.0;
    final delta = MediaQuery.textScalerOf(context).scale(lines) - lines;
    return base + delta.clamp(-4.0, double.infinity);
  }

  static const double chatsHorizontalPadding = 16;
  static const double chatsAvatarGap = 10;
  static const double chatsTitleGap = 2;

  static const double searchRadius = 24;
  static const EdgeInsets listTilePadding = EdgeInsets.symmetric(
    horizontal: 16,
    vertical: 4,
  );
}

/// Repeated text roles. Prefer these over one-off `TextStyle(fontSize: …)`.
///
/// Only clear, duplicated roles live here — leave one-offs inline.
@immutable
class AppTextStyles extends ThemeExtension<AppTextStyles> {
  const AppTextStyles({
    required this.sectionHeader,
    required this.helper,
    required this.caption,
    required this.time,
  });

  factory AppTextStyles.fromColors(AppColors tg) {
    return AppTextStyles(
      sectionHeader: TextStyle(
        color: tg.textSecondary,
        fontSize: AppDimens.sectionHeaderFontSize,
        fontWeight: FontWeight.w600,
      ),
      helper: TextStyle(
        color: tg.textSecondary,
        fontSize: AppDimens.helperFontSize,
      ),
      caption: TextStyle(
        color: tg.textSecondary,
        fontSize: AppDimens.captionFontSize,
      ),
      time: TextStyle(
        color: tg.textSecondary,
        fontSize: AppDimens.timeFontSize,
      ),
    );
  }

  /// Settings / profile section titles.
  final TextStyle sectionHeader;

  /// Sheet summaries, empty-state hints, secondary body copy.
  final TextStyle helper;

  /// Fingerprint labels and other quiet meta.
  final TextStyle caption;

  /// Message timestamps.
  final TextStyle time;

  @override
  AppTextStyles copyWith({
    TextStyle? sectionHeader,
    TextStyle? helper,
    TextStyle? caption,
    TextStyle? time,
  }) {
    return AppTextStyles(
      sectionHeader: sectionHeader ?? this.sectionHeader,
      helper: helper ?? this.helper,
      caption: caption ?? this.caption,
      time: time ?? this.time,
    );
  }

  @override
  AppTextStyles lerp(ThemeExtension<AppTextStyles>? other, double t) {
    if (other is! AppTextStyles) return this;
    return AppTextStyles(
      sectionHeader: TextStyle.lerp(sectionHeader, other.sectionHeader, t)!,
      helper: TextStyle.lerp(helper, other.helper, t)!,
      caption: TextStyle.lerp(caption, other.caption, t)!,
      time: TextStyle.lerp(time, other.time, t)!,
    );
  }
}

/// Convenience accessors: `context.appColors.accent`, `context.appText.helper`.
///
/// Falls back to the light palette when the host theme has no
/// [AppColors] extension, so widgets stay usable in isolation (tests,
/// bare MaterialApp) instead of throwing.
extension AppThemeContext on BuildContext {
  AppColors get appColors =>
      Theme.of(this).extension<AppColors>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? const AppColors.dark()
          : const AppColors.light());

  AppTextStyles get appText =>
      Theme.of(this).extension<AppTextStyles>() ??
      AppTextStyles.fromColors(appColors);
}

/// Text roles for the actual painted message surface, after all tint layers.
class BubbleColors {
  BubbleColors._(this._scheme, this.background, this._mine);

  // A timeline repeats the same few surfaces. Reuse the computed luminances
  // only for the lifetime of the active scheme, not across theme changes.
  static final _cache = Expando<Map<(Color, bool), BubbleColors>>();

  static BubbleColors _on(ColorScheme scheme, Color background, bool mine) {
    final palette = _cache[scheme] ??= {};
    return palette[(background, mine)] ??= BubbleColors._(
      scheme,
      background,
      mine,
    );
  }

  factory BubbleColors.message(
    ColorScheme scheme, {
    required bool mine,
    required bool mentionsMe,
  }) {
    final base = mine ? scheme.primaryContainer : scheme.surfaceContainerHigh;
    final background = mentionsMe && !mine
        ? Color.alphaBlend(scheme.primary.withValues(alpha: 0.14), base)
        : base;
    return _on(scheme, background, mine);
  }

  final ColorScheme _scheme;
  final bool _mine;
  final Color background;
  late final double _surface = background.computeLuminance() + 0.05;

  late final Color bubbleBody = _readable(
    _mine ? _scheme.onPrimaryContainer : _scheme.onSurface,
  );
  late final Color bubbleLink = _readable(_scheme.primary);
  late final Color bubbleMeta = _readable(_scheme.onSurfaceVariant);
  // Keep timestamps, receipts and encryption labels neutral on both
  // tinted bubbles and opaque media captions.
  late final Color bubbleStamp = _readable(
    _surface >= 4.5 * 0.05 ? const Color(0xFF686868) : const Color(0xFFAAAAAA),
  );
  late final Color bubbleError = _readable(_scheme.error);

  Color senderLabel(Color? tint) => tint == null ? bubbleLink : _readable(tint);

  TextStyle linkStyle(TextStyle base) => base.copyWith(
    color: bubbleLink,
    decoration: TextDecoration.underline,
    decorationColor: bubbleLink,
  );

  // The metadata paints this opaque surface over wallpaper and row highlights.
  BubbleColors get unframed =>
      _on(_scheme, _scheme.surface.withValues(alpha: 1), false);
  late final BubbleColors quote = _on(
    _scheme,
    Color.alphaBlend(_scheme.onSurface.withValues(alpha: 0.07), background),
    false,
  );

  Color _readable(Color role) {
    final ink = role.a == 1 ? role : Color.alphaBlend(role, background);
    bool passes(Color color) {
      final value = color.computeLuminance() + 0.05;
      return value >= _surface * 4.5 || _surface >= value * 4.5;
    }

    if (passes(ink)) return ink;
    // Preserve hue where possible. At least one endpoint always meets 4.5:1.
    final endpoint = _surface >= 4.5 * 0.05 ? Colors.black : Colors.white;
    for (final amount in const [0.2, 0.4, 0.6, 0.8]) {
      final adjusted = Color.lerp(ink, endpoint, amount)!;
      if (passes(adjusted)) return adjusted;
    }
    return endpoint;
  }
}

class AppThemeTokens {
  const AppThemeTokens._();

  static ThemeData light([AppColors? tg]) {
    return lightOrDark(tg ?? const AppColors.light(), Brightness.light);
  }

  static ThemeData dark([AppColors? tg]) {
    return lightOrDark(tg ?? const AppColors.dark(), Brightness.dark);
  }

  /// Fixed-accent Material 3 Expressive theme (seeded [ColorScheme]).
  static ThemeData lightOrDark(AppColors tg, Brightness brightness) {
    return _theme(
      _monetScheme(
        ColorScheme.fromSeed(
          seedColor: tg.accent,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
        ),
      ),
    );
  }

  /// Fallback when Material You is selected but the platform has no palette.
  static ThemeData fromSeed(Color seed, Brightness brightness) {
    return _theme(
      _monetScheme(
        ColorScheme.fromSeed(
          seedColor: seed,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.vibrant,
        ),
      ),
    );
  }

  /// Monet-style surface tinting. Seed-derived schemes start nearly gray;
  /// Android dynamic color gets its tint from the wallpaper, so seeded and
  /// desktop-accent themes apply the same visible hue wash here.
  static ColorScheme _monetScheme(ColorScheme scheme) {
    final dark = scheme.brightness == Brightness.dark;
    // Use the stronger primary role as the wash pigment: primaryContainer is
    // almost white in light Monet schemes, so washing with it flattened every
    // surface into the same pale tint. Primary keeps the tint visible while
    // the stepped alphas preserve a clear rail/list/canvas/field hierarchy.
    final tint = scheme.primary;
    Color wash(double alpha) =>
        Color.alphaBlend(tint.withValues(alpha: alpha), scheme.surface);
    final surface = wash(dark ? 0.07 : 0.03);
    return scheme.copyWith(
      surface: surface,
      surfaceDim: wash(dark ? 0.03 : 0.20),
      surfaceBright: wash(dark ? 0.27 : 0.005),
      surfaceContainerLowest: wash(dark ? 0.025 : 0.012),
      surfaceContainerLow: wash(dark ? 0.14 : 0.09),
      surfaceContainer: wash(dark ? 0.19 : 0.14),
      surfaceContainerHigh: wash(dark ? 0.24 : 0.20),
      surfaceContainerHighest: wash(dark ? 0.29 : 0.26),
      surfaceTint: scheme.primary,
    );
  }

  /// Material You / Monet: drive every chrome role from the platform scheme,
  /// with the same visible Monet surface tint on every platform.
  static ThemeData fromMaterialYou(ColorScheme scheme) =>
      _theme(_monetScheme(scheme));

  static ThemeData _theme(ColorScheme scheme) {
    return _base(
      tg: _colorsForScheme(scheme),
      brightness: scheme.brightness,
      scheme: scheme,
      onBar: scheme.onPrimary,
    );
  }

  static AppColors _colorsForScheme(ColorScheme scheme) {
    final base = scheme.brightness == Brightness.dark
        ? const AppColors.dark()
        : const AppColors.light();
    return base.copyWith(
      barBackground: scheme.primary,
      accent: scheme.primary,
      pageBackground: scheme.surface,
      peerBubble: scheme.secondaryContainer,
      ownBubble: scheme.tertiaryContainer,
      ownBubbleFrom: Color.lerp(
        scheme.tertiaryContainer,
        scheme.tertiary,
        0.12,
      )!,
      textPrimary: scheme.onSurface,
      textSecondary: scheme.onSurfaceVariant,
      unreadBadge: scheme.primary,
      danger: scheme.error,
      dateSeparator: scheme.outlineVariant.withValues(alpha: 0.55),
      dateSeparatorText: scheme.onSurfaceVariant,
    );
  }

  static ThemeData _base({
    required AppColors tg,
    required Brightness brightness,
    required ColorScheme scheme,
    required Color onBar,
  }) {
    final text = AppTextStyles.fromColors(tg);
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppDimens.controlRadius),
    );
    final cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppDimens.cardRadius),
    );
    final dialogShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppDimens.dialogRadius),
    );
    final menuShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppDimens.menuRadius),
    );
    const pillShape = StadiumBorder();
    const sheetShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(AppDimens.dialogRadius),
      ),
    );
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(AppDimens.inputRadius),
      borderSide: BorderSide.none,
    );
    final labelStyle = TextStyle(
      color: scheme.onSurfaceVariant,
      fontSize: 12.5,
      fontWeight: FontWeight.w500,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      brightness: brightness,
      scaffoldBackgroundColor: scheme.surface,
      canvasColor: scheme.surface,
      // MD3 Expressive tonal top bar: surface-backed, bold title, no tint.
      appBarTheme: AppBarTheme(
        backgroundColor: scheme.surface,
        foregroundColor: scheme.onSurface,
        iconTheme: IconThemeData(color: scheme.onSurface),
        actionsIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        toolbarHeight: 52,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.2,
        ),
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: AppPageTransitionsBuilder(),
          TargetPlatform.iOS: AppPageTransitionsBuilder(),
          TargetPlatform.linux: InstantPageTransitionsBuilder(),
          TargetPlatform.macOS: InstantPageTransitionsBuilder(),
          TargetPlatform.windows: InstantPageTransitionsBuilder(),
          TargetPlatform.fuchsia: AppPageTransitionsBuilder(),
        },
      ),
      cardTheme: CardThemeData(
        color: scheme.surfaceBright,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: cardShape,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        prefixIconColor: scheme.onSurfaceVariant,
        suffixIconColor: scheme.onSurfaceVariant,
        labelStyle: labelStyle,
        floatingLabelStyle: WidgetStateTextStyle.resolveWith(
          (states) => labelStyle.copyWith(
            color: states.contains(WidgetState.error)
                ? scheme.error
                : states.contains(WidgetState.focused)
                ? scheme.primary
                : scheme.onSurfaceVariant,
          ),
        ),
        hintStyle: labelStyle.copyWith(fontWeight: FontWeight.w400),
        helperStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 12.5,
          height: 1.3,
        ),
        errorStyle: TextStyle(color: scheme.error, fontSize: 12.5, height: 1.3),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 16,
        ),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: scheme.primary, width: 1.8),
        ),
        errorBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: scheme.error, width: 1.3),
        ),
        focusedErrorBorder: inputBorder.copyWith(
          borderSide: BorderSide(color: scheme.error, width: 1.8),
        ),
        disabledBorder: inputBorder,
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        textColor: scheme.onSurface,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 16,
          fontWeight: FontWeight.w500,
          height: 1.25,
        ),
        subtitleTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 13.5,
          height: 1.35,
        ),
        leadingAndTrailingTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 13,
        ),
        shape: controlShape,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 3,
        shape: dialogShape,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 24,
          fontWeight: FontWeight.w600,
          height: 1.25,
        ),
        contentTextStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 15,
          height: 1.45,
        ),
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        modalBackgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        elevation: 2,
        modalElevation: 2,
        shape: sheetShape,
        clipBehavior: Clip.antiAlias,
        dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
        modalBarrierColor: scheme.scrim.withValues(alpha: 0.42),
        showDragHandle: true,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: scheme.surfaceBright,
        surfaceTintColor: Colors.transparent,
        elevation: 3,
        shape: menuShape,
        textStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
      ),
      menuTheme: MenuThemeData(
        style: MenuStyle(
          backgroundColor: WidgetStatePropertyAll(scheme.surfaceBright),
          surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
          elevation: const WidgetStatePropertyAll(3),
          shape: WidgetStatePropertyAll(menuShape),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.secondaryContainer,
        elevation: 0,
        height: 72,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            color: states.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 12,
            fontWeight: states.contains(WidgetState.selected)
                ? FontWeight.w600
                : FontWeight.w500,
            color: states.contains(WidgetState.selected)
                ? scheme.onSurface
                : scheme.onSurfaceVariant,
          ),
        ),
      ),
      navigationRailTheme: NavigationRailThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        indicatorColor: scheme.secondaryContainer,
        selectedIconTheme: IconThemeData(color: scheme.onSecondaryContainer),
        unselectedIconTheme: IconThemeData(color: scheme.onSurfaceVariant),
        selectedLabelTextStyle: TextStyle(
          color: scheme.onSurface,
          fontWeight: FontWeight.w600,
        ),
        unselectedLabelTextStyle: TextStyle(color: scheme.onSurfaceVariant),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          shape: const WidgetStatePropertyAll(pillShape),
          minimumSize: const WidgetStatePropertyAll(Size(0, 44)),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.secondaryContainer
                : scheme.surfaceContainerHigh,
          ),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? scheme.onSecondaryContainer
                : scheme.onSurfaceVariant,
          ),
          side: const WidgetStatePropertyAll(BorderSide.none),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.outline,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
        trackOutlineColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.transparent
              : scheme.outlineVariant,
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(4)),
        ),
        side: BorderSide(color: scheme.outline, width: 1.5),
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(scheme.onPrimary),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.outline,
        ),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        inactiveTrackColor: scheme.surfaceContainerHighest,
        thumbColor: scheme.primary,
        overlayColor: scheme.primary.withValues(alpha: 0.12),
        trackHeight: 4,
        trackShape: const RoundedRectSliderTrackShape(),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
      ),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(AppDimens.controlRadius),
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
        waitDuration: const Duration(milliseconds: 350),
      ),
      scrollbarTheme: ScrollbarThemeData(
        thickness: const WidgetStatePropertyAll(6),
        radius: const Radius.circular(3),
        thumbColor: WidgetStatePropertyAll(
          scheme.onSurfaceVariant.withValues(alpha: 0.45),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.28),
        thickness: 0.6,
      ),
      // ExpansionTile otherwise paints a line above and below the open tile.
      expansionTileTheme: ExpansionTileThemeData(
        shape: controlShape,
        collapsedShape: controlShape,
        backgroundColor: scheme.surfaceContainer,
        collapsedBackgroundColor: Colors.transparent,
        iconColor: scheme.primary,
        textColor: scheme.onSurface,
      ),
      tabBarTheme: const TabBarThemeData(
        dividerColor: Colors.transparent,
        dividerHeight: 0,
      ),
      chipTheme: ChipThemeData(
        showCheckmark: false,
        backgroundColor: scheme.surfaceContainerHigh,
        selectedColor: scheme.secondaryContainer,
        secondarySelectedColor: scheme.secondaryContainer,
        disabledColor: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        side: BorderSide.none,
        shape: pillShape,
        labelStyle: TextStyle(
          color: scheme.onSurfaceVariant,
          fontSize: 13,
          fontWeight: FontWeight.w500,
        ),
        secondaryLabelStyle: TextStyle(
          color: scheme.onSecondaryContainer,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          elevation: 0,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: pillShape,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: scheme.surfaceContainerHigh,
          foregroundColor: scheme.primary,
          elevation: 0,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: pillShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          shape: pillShape,
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 40),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          shape: pillShape,
        ),
      ),
      textSelectionTheme: TextSelectionThemeData(
        selectionColor: scheme.onSurface.withValues(alpha: 0.24),
        selectionHandleColor: scheme.secondary,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        strokeCap: StrokeCap.round,
        color: scheme.primary,
        refreshBackgroundColor: scheme.primaryContainer,
      ),
      extensions: <ThemeExtension<dynamic>>[tg, text],
    );
  }
}

/// Shows the selected encryption mode, or an open lock for plaintext.
///
/// Colours follow the ambient [IconTheme] (AppBar `onBar`) so the chip stays
/// readable on the tinted action bar — using [AppColors.accent] here used to
/// paint the same colour as the bar and vanish into it.
class EncBadge extends StatelessWidget {
  const EncBadge({
    super.key,
    required this.label,
    required this.icon,
    required this.locked,
    this.compact = false,
    this.onTap,
  });

  final String label;
  final IconData icon;
  final bool locked;
  final bool compact;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onBar =
        IconTheme.of(context).color ??
        theme.appBarTheme.foregroundColor ??
        theme.colorScheme.onSurface;
    final color = locked ? onBar : onBar.withValues(alpha: 0.72);
    final modeIcon = Icon(
      icon,
      size: compact || label.isEmpty ? 20 : 14,
      color: color,
    );
    if (compact) {
      return IconButton(icon: modeIcon, tooltip: label, onPressed: onTap);
    }
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppDimens.controlRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            modeIcon,
            const SizedBox(width: 4),
            Text(
              label,
              style: context.appText.sectionHeader.copyWith(color: color),
            ),
          ],
        ),
      ),
    );
  }
}
