import 'package:material_ui/material_ui.dart';

/// Semantic Black & White monochrome palette for YT Flow.
@immutable
class YtFlowColors extends ThemeExtension<YtFlowColors> {
  final Color ink;
  final Color muted;
  final Color softSurface;
  final Color cardBorder;
  final Color heroBackground;
  final Color heroForeground;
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
    required this.success,
    required this.warning,
    required this.danger,
  });

  factory YtFlowColors.light() => const YtFlowColors(
        ink: Color(0xFF09090B),
        muted: Color(0xFF64646D),
        softSurface: Color(0xFFF3F3F5),
        cardBorder: Color(0xFFE4E4E7),
        heroBackground: Color(0xFF09090B),
        heroForeground: Color(0xFFFFFFFF),
        success: Color(0xFF16A34A),
        warning: Color(0xFFD97706),
        danger: Color(0xFFDC2626),
      );

  factory YtFlowColors.dark() => const YtFlowColors(
        ink: Color(0xFFFAFAFA),
        muted: Color(0xFFA1A1AA),
        softSurface: Color(0xFF18181B),
        cardBorder: Color(0xFF27272A),
        heroBackground: Color(0xFF18181C),
        heroForeground: Color(0xFFFFFFFF),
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
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

extension YtFlowThemeX on BuildContext {
  YtFlowColors get ytColors => Theme.of(this).extension<YtFlowColors>()!;
}

/// Minimalist Black & White Light/Dark Material 3 themes for YT Flow.
class AppTheme {
  AppTheme._();

  static ThemeData light() {
    final ext = YtFlowColors.light();
    final scheme = ColorScheme.light(
      primary: const Color(0xFF09090B),
      onPrimary: Colors.white,
      secondary: const Color(0xFF27272A),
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
      scaffoldBg: const Color(0xFFFAFAFC),
      cardBg: Colors.white,
    );
  }

  static ThemeData dark() {
    final ext = YtFlowColors.dark();
    final scheme = ColorScheme.dark(
      primary: Colors.white,
      onPrimary: const Color(0xFF09090B),
      secondary: const Color(0xFFE4E4E7),
      onSecondary: const Color(0xFF09090B),
      surface: const Color(0xFF131317),
      onSurface: ext.ink,
      error: ext.danger,
      onError: Colors.white,
      outline: ext.cardBorder,
    );
    return _buildTheme(
      brightness: Brightness.dark,
      scheme: scheme,
      ext: ext,
      scaffoldBg: const Color(0xFF09090B),
      cardBg: const Color(0xFF131317),
    );
  }

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ColorScheme scheme,
    required YtFlowColors ext,
    required Color scaffoldBg,
    required Color cardBg,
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
          borderRadius: BorderRadius.circular(18),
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
          backgroundColor: isDark ? Colors.white : const Color(0xFF09090B),
          foregroundColor: isDark ? const Color(0xFF09090B) : Colors.white,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: ext.ink,
          minimumSize: const Size(0, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: BorderSide(color: ext.cardBorder, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(
            fontFamily: 'Inter',
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: ext.softSurface,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: ext.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: ext.cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: ext.ink, width: 1.6),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: cardBg,
        elevation: 0,
        height: 70,
        indicatorColor: isDark
            ? Colors.white.withValues(alpha: 0.14)
            : const Color(0xFF09090B).withValues(alpha: 0.10),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(
            color: selected ? ext.ink : ext.muted,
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
        backgroundColor: isDark ? Colors.white : const Color(0xFF09090B),
        contentTextStyle: TextStyle(
          fontFamily: 'Inter',
          color: isDark ? const Color(0xFF09090B) : Colors.white,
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
