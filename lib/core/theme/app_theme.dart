import 'package:material_ui/material_ui.dart';

/// Semantic YouTube-inspired Light & True Dark palette for YT Flow.
@immutable
class YtFlowColors extends ThemeExtension<YtFlowColors> {
  final Color ink;
  final Color muted;
  final Color softSurface;
  final Color cardBorder;
  final Color heroBackground;
  final Color heroForeground;
  final Color heroBorder;
  final Color accent;
  final Color success;
  final Color warning;
  final Color danger;

  const YtFlowColors({
    required this.ink,
    required this.muted,
    required this.softSurface,
    required this.cardBorder,
    required this.heroBackground,
    required this.heroForeground,
    required this.heroBorder,
    required this.accent,
    required this.success,
    required this.warning,
    required this.danger,
  });

  factory YtFlowColors.light() => const YtFlowColors(
        ink: Color(0xFF0F0F0F),
        muted: Color(0xFF606060),
        softSurface: Color(0xFFF2F2F2),
        cardBorder: Color(0xFFE4E4E7),
        heroBackground: Color(0xFF0F0F0F),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF1F1F23),
        accent: Color(0xFFFF0033),
        success: Color(0xFF16A34A),
        warning: Color(0xFFD97706),
        danger: Color(0xFFDC2626),
      );

  factory YtFlowColors.dark() => const YtFlowColors(
        ink: Color(0xFFF1F1F1),
        muted: Color(0xFFAAAAAA),
        softSurface: Color(0xFF272727),
        cardBorder: Color(0xFF2B2B2B),
        heroBackground: Color(0xFF181818),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF333333),
        accent: Color(0xFFFF0033),
        success: Color(0xFF22C55E),
        warning: Color(0xFFF59E0B),
        danger: Color(0xFFEF4444),
      );

  @override
  YtFlowColors copyWith({
    Color? ink,
    Color? muted,
    Color? softSurface,
    Color? cardBorder,
    Color? heroBackground,
    Color? heroForeground,
    Color? heroBorder,
    Color? accent,
    Color? success,
    Color? warning,
    Color? danger,
  }) {
    return YtFlowColors(
      ink: ink ?? this.ink,
      muted: muted ?? this.muted,
      softSurface: softSurface ?? this.softSurface,
      cardBorder: cardBorder ?? this.cardBorder,
      heroBackground: heroBackground ?? this.heroBackground,
      heroForeground: heroForeground ?? this.heroForeground,
      heroBorder: heroBorder ?? this.heroBorder,
      accent: accent ?? this.accent,
      success: success ?? this.success,
      warning: warning ?? this.warning,
      danger: danger ?? this.danger,
    );
  }

  @override
  YtFlowColors lerp(covariant YtFlowColors? other, double t) {
    if (other is! YtFlowColors) return this;
    return YtFlowColors(
      ink: Color.lerp(ink, other.ink, t)!,
      muted: Color.lerp(muted, other.muted, t)!,
      softSurface: Color.lerp(softSurface, other.softSurface, t)!,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
      heroBackground: Color.lerp(heroBackground, other.heroBackground, t)!,
      heroForeground: Color.lerp(heroForeground, other.heroForeground, t)!,
      heroBorder: Color.lerp(heroBorder, other.heroBorder, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

extension YtFlowThemeX on BuildContext {
  YtFlowColors get ytColors => Theme.of(this).extension<YtFlowColors>()!;
}

/// YouTube-inspired Clean Light and True Dark Material 3 themes for YT Flow.
class AppTheme {
  AppTheme._();

  static ThemeData light() {
    final ext = YtFlowColors.light();
    final scheme = ColorScheme.light(
      primary: const Color(0xFF0F0F0F),
      onPrimary: Colors.white,
      secondary: ext.accent,
      onSecondary: Colors.white,
      surface: Colors.white,
      onSurface: ext.ink,
      error: ext.danger,
      onError: Colors.white,
      outline: ext.cardBorder,
    );
    return _buildTheme(
      brightness: Brightness.light,
      scheme: scheme,
      ext: ext,
      scaffoldBg: Colors.white,
      cardBg: Colors.white,
      navBg: Colors.white,
    );
  }

  static ThemeData dark() {
    final ext = YtFlowColors.dark();
    final scheme = ColorScheme.dark(
      primary: Colors.white,
      onPrimary: const Color(0xFF0F0F0F),
      secondary: ext.accent,
      onSecondary: Colors.white,
      surface: const Color(0xFF181818),
      onSurface: ext.ink,
      error: ext.danger,
      onError: Colors.white,
      outline: ext.cardBorder,
    );
    return _buildTheme(
      brightness: Brightness.dark,
      scheme: scheme,
      ext: ext,
      scaffoldBg: const Color(0xFF0F0F0F),
      cardBg: const Color(0xFF161616),
      navBg: const Color(0xFF0F0F0F),
    );
  }

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ColorScheme scheme,
    required YtFlowColors ext,
    required Color scaffoldBg,
    required Color cardBg,
    required Color navBg,
  }) {
    final isDark = brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'Inter',
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      extensions: [ext],
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: ext.ink,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: ext.ink,
          letterSpacing: -0.4,
        ),
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: ext.cardBorder, width: 1),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: ext.cardBorder,
        thickness: 1,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: ext.accent,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: isDark ? ext.softSurface : Colors.transparent,
          foregroundColor: ext.ink,
          minimumSize: const Size(0, 46),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          side: BorderSide(
            color: isDark ? const Color(0xFF3A3A44) : ext.cardBorder,
            width: 1.1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: ext.softSurface,
        selectedColor: isDark ? const Color(0xFFF1F1F1) : const Color(0xFF0F0F0F),
        disabledColor: ext.softSurface.withValues(alpha: 0.45),
        checkmarkColor: isDark ? const Color(0xFF0F0F0F) : Colors.white,
        side: const BorderSide(color: Colors.transparent, width: 0),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        labelStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: ext.ink,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: 'Inter',
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: isDark ? const Color(0xFF0F0F0F) : Colors.white,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return isDark ? Colors.white : const Color(0xFF0F0F0F);
            }
            return ext.softSurface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return isDark ? const Color(0xFF0F0F0F) : Colors.white;
            }
            return ext.muted;
          }),
          side: WidgetStatePropertyAll(
            BorderSide(color: ext.cardBorder, width: 1),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontFamily: 'Inter',
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: ext.softSurface,
        hintStyle: TextStyle(color: ext.muted, fontSize: 14),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(26),
          borderSide: BorderSide(color: ext.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(26),
          borderSide: BorderSide(color: ext.cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(26),
          borderSide: BorderSide(color: ext.ink, width: 1.5),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: navBg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 66,
        indicatorColor: isDark
            ? Colors.white.withValues(alpha: 0.14)
            : ext.accent.withValues(alpha: 0.10),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? (isDark ? Colors.white : ext.accent) : ext.muted,
            size: 23,
          );
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontFamily: 'Inter',
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? ext.ink : ext.muted,
          );
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? Colors.white : const Color(0xFF0F0F0F),
        contentTextStyle: TextStyle(
          fontFamily: 'Inter',
          color: isDark ? const Color(0xFF0F0F0F) : Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: cardBg,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
    );
  }
}
