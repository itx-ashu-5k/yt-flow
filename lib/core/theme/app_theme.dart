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
        ink: Color(0xFF141414),
        muted: Color(0xFF5F6368),
        softSurface: Color(0xFFECEEF1),
        cardBorder: Color(0xFFDADCE0),
        heroBackground: Color(0xFF9B1B15),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF7D140F),
        accent: Color(0xFFC62828),
        success: Color(0xFF16A34A),
        warning: Color(0xFFD97706),
        danger: Color(0xFFDC2626),
      );

  factory YtFlowColors.dark() => const YtFlowColors(
        ink: Color(0xFFF2F2F2),
        muted: Color(0xFFAAAAAA),
        softSurface: Color(0xFF2B2B2B),
        cardBorder: Color(0xFF343434),
        heroBackground: Color(0xFF8F1B14),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF72140E),
        accent: Color(0xFFE53935),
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

/// NewPipe-inspired Crimson Light and Matte Dark Material 3 themes for YT Flow.
class AppTheme {
  AppTheme._();

  static const Color newPipeRedLight = Color(0xFF9B1B15);
  static const Color newPipeRedDark = Color(0xFF8F1B14);

  static ThemeData light({String? fontFamily = 'Inter'}) {
    final ext = YtFlowColors.light();
    final scheme = ColorScheme.light(
      primary: newPipeRedLight,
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
      fontFamily: fontFamily,
      scaffoldBg: const Color(0xFFFAFAFA),
      cardBg: Colors.white,
      appBarBg: newPipeRedLight,
      navBg: Colors.white,
    );
  }

  static ThemeData dark({String? fontFamily = 'Inter'}) {
    final ext = YtFlowColors.dark();
    final scheme = ColorScheme.dark(
      primary: newPipeRedDark,
      onPrimary: Colors.white,
      secondary: ext.accent,
      onSecondary: Colors.white,
      surface: const Color(0xFF242424),
      onSurface: ext.ink,
      error: ext.danger,
      onError: Colors.white,
      outline: ext.cardBorder,
    );
    return _buildTheme(
      brightness: Brightness.dark,
      scheme: scheme,
      ext: ext,
      fontFamily: fontFamily,
      scaffoldBg: const Color(0xFF1D1D1D),
      cardBg: const Color(0xFF252525),
      appBarBg: newPipeRedDark,
      navBg: const Color(0xFF1D1D1D),
    );
  }

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ColorScheme scheme,
    required YtFlowColors ext,
    required String? fontFamily,
    required Color scaffoldBg,
    required Color cardBg,
    required Color appBarBg,
    required Color navBg,
  }) {
    final isDark = brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      extensions: [ext],
      appBarTheme: AppBarTheme(
        backgroundColor: appBarBg,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: Colors.white,
          letterSpacing: -0.2,
        ),
      ),
      tabBarTheme: const TabBarThemeData(
        labelColor: Colors.white,
        unselectedLabelColor: Color(0xB3FFFFFF),
        indicatorColor: Colors.white,
        dividerColor: Colors.transparent,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: isDark ? const Color(0xFF212121) : Colors.white,
      ),
      cardTheme: CardThemeData(
        color: cardBg,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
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
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: TextStyle(
            fontFamily: fontFamily,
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
            color: isDark ? const Color(0xFF3E3E44) : ext.cardBorder,
            width: 1.1,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
          ),
          textStyle: TextStyle(
            fontFamily: fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: ext.softSurface,
        selectedColor: ext.accent,
        disabledColor: ext.softSurface.withValues(alpha: 0.45),
        checkmarkColor: Colors.white,
        side: const BorderSide(color: Colors.transparent, width: 0),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        labelStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: ext.ink,
        ),
        secondaryLabelStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 13,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          backgroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return ext.accent;
            }
            return ext.softSurface;
          }),
          foregroundColor: WidgetStateProperty.resolveWith((states) {
            if (states.contains(WidgetState.selected)) {
              return Colors.white;
            }
            return ext.muted;
          }),
          side: WidgetStatePropertyAll(
            BorderSide(color: ext.cardBorder, width: 1),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          textStyle: WidgetStatePropertyAll(
            TextStyle(
              fontFamily: fontFamily,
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
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ext.cardBorder),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ext.cardBorder),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: ext.accent, width: 1.5),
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
            fontFamily: fontFamily,
            fontSize: 11.5,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? ext.ink : ext.muted,
          );
        }),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? Colors.white : const Color(0xFF1D1D1D),
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          color: isDark ? const Color(0xFF1D1D1D) : Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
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
