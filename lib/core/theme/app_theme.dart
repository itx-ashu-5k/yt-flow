import 'package:material_ui/material_ui.dart';

import '../../models/app_settings.dart';

/// Semantic theme palette for YT Flow supporting BOTH Black & White (Default)
/// and NewPipe Red styles across Light & Dark modes.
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
  final Color accentForeground;
  final Color headerBg;
  final Color headerFg;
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
    required this.accentForeground,
    required this.headerBg,
    required this.headerFg,
    required this.success,
    required this.warning,
    required this.danger,
  });

  factory YtFlowColors.blackWhiteLight() => const YtFlowColors(
        ink: Color(0xFF0F0F0F),
        muted: Color(0xFF606060),
        softSurface: Color(0xFFF0F1F3),
        cardBorder: Color(0xFFE0E2E6),
        heroBackground: Color(0xFF111111),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF27272A),
        accent: Color(0xFF111111),
        accentForeground: Color(0xFFFFFFFF),
        headerBg: Color(0xFFFFFFFF),
        headerFg: Color(0xFF0F0F0F),
        success: Color(0xFF16A34A),
        warning: Color(0xFFD97706),
        danger: Color(0xFFDC2626),
      );

  factory YtFlowColors.blackWhiteDark() => const YtFlowColors(
        ink: Color(0xFFF4F4F5),
        muted: Color(0xFFA1A1AA),
        softSurface: Color(0xFF232327),
        cardBorder: Color(0xFF2E2E33),
        heroBackground: Color(0xFF18181B),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF2E2E33),
        accent: Color(0xFFF4F4F5),
        accentForeground: Color(0xFF0F0F0F),
        headerBg: Color(0xFF141416),
        headerFg: Color(0xFFF4F4F5),
        success: Color(0xFF22C55E),
        warning: Color(0xFFF59E0B),
        danger: Color(0xFFEF4444),
      );

  factory YtFlowColors.newPipeRedLight() => const YtFlowColors(
        ink: Color(0xFF141414),
        muted: Color(0xFF5F6368),
        softSurface: Color(0xFFECEEF1),
        cardBorder: Color(0xFFDADCE0),
        heroBackground: Color(0xFF9B1B15),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF7D140F),
        accent: Color(0xFFC62828),
        accentForeground: Color(0xFFFFFFFF),
        headerBg: Color(0xFF9B1B15),
        headerFg: Color(0xFFFFFFFF),
        success: Color(0xFF16A34A),
        warning: Color(0xFFD97706),
        danger: Color(0xFFDC2626),
      );

  factory YtFlowColors.newPipeRedDark() => const YtFlowColors(
        ink: Color(0xFFF2F2F2),
        muted: Color(0xFFAAAAAA),
        softSurface: Color(0xFF2B2B2B),
        cardBorder: Color(0xFF343434),
        heroBackground: Color(0xFF8F1B14),
        heroForeground: Color(0xFFFFFFFF),
        heroBorder: Color(0xFF72140E),
        accent: Color(0xFFE53935),
        accentForeground: Color(0xFFFFFFFF),
        headerBg: Color(0xFF8F1B14),
        headerFg: Color(0xFFFFFFFF),
        success: Color(0xFF22C55E),
        warning: Color(0xFFF59E0B),
        danger: Color(0xFFEF4444),
      );

  factory YtFlowColors.light() => YtFlowColors.blackWhiteLight();
  factory YtFlowColors.dark() => YtFlowColors.blackWhiteDark();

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
    Color? accentForeground,
    Color? headerBg,
    Color? headerFg,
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
      accentForeground: accentForeground ?? this.accentForeground,
      headerBg: headerBg ?? this.headerBg,
      headerFg: headerFg ?? this.headerFg,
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
      accentForeground:
          Color.lerp(accentForeground, other.accentForeground, t)!,
      headerBg: Color.lerp(headerBg, other.headerBg, t)!,
      headerFg: Color.lerp(headerFg, other.headerFg, t)!,
      success: Color.lerp(success, other.success, t)!,
      warning: Color.lerp(warning, other.warning, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
    );
  }
}

extension YtFlowThemeX on BuildContext {
  YtFlowColors get ytColors => Theme.of(this).extension<YtFlowColors>()!;
}

/// Adaptive Light and Dark Material 3 themes supporting Black & White (Default)
/// and NewPipe Red styles.
class AppTheme {
  AppTheme._();

  static ThemeData light({
    AppThemeStyle style = AppThemeStyle.blackWhite,
    String? fontFamily = 'Inter',
  }) {
    final isRed = style == AppThemeStyle.newPipeRed;
    final ext = isRed
        ? YtFlowColors.newPipeRedLight()
        : YtFlowColors.blackWhiteLight();
    final scheme = ColorScheme.light(
      primary: ext.accent,
      onPrimary: ext.accentForeground,
      secondary: ext.accent,
      onSecondary: ext.accentForeground,
      surface: Colors.white,
      onSurface: ext.ink,
      error: ext.danger,
      onError: Colors.white,
      outline: ext.cardBorder,
    );
    return _buildTheme(
      brightness: Brightness.light,
      style: style,
      scheme: scheme,
      ext: ext,
      fontFamily: fontFamily,
      scaffoldBg: isRed ? const Color(0xFFFAFAFA) : const Color(0xFFF8F9FA),
      cardBg: Colors.white,
      navBg: Colors.white,
    );
  }

  static ThemeData dark({
    AppThemeStyle style = AppThemeStyle.blackWhite,
    String? fontFamily = 'Inter',
  }) {
    final isRed = style == AppThemeStyle.newPipeRed;
    final ext = isRed
        ? YtFlowColors.newPipeRedDark()
        : YtFlowColors.blackWhiteDark();
    final scheme = ColorScheme.dark(
      primary: ext.accent,
      onPrimary: ext.accentForeground,
      secondary: ext.accent,
      onSecondary: ext.accentForeground,
      surface: isRed ? const Color(0xFF242424) : const Color(0xFF161619),
      onSurface: ext.ink,
      error: ext.danger,
      onError: Colors.white,
      outline: ext.cardBorder,
    );
    return _buildTheme(
      brightness: Brightness.dark,
      style: style,
      scheme: scheme,
      ext: ext,
      fontFamily: fontFamily,
      scaffoldBg: isRed ? const Color(0xFF1D1D1D) : const Color(0xFF0E0E10),
      cardBg: isRed ? const Color(0xFF252525) : const Color(0xFF17171A),
      navBg: isRed ? const Color(0xFF1D1D1D) : const Color(0xFF121215),
    );
  }

  static ThemeData _buildTheme({
    required Brightness brightness,
    required AppThemeStyle style,
    required ColorScheme scheme,
    required YtFlowColors ext,
    required String? fontFamily,
    required Color scaffoldBg,
    required Color cardBg,
    required Color navBg,
  }) {
    final isDark = brightness == Brightness.dark;
    final isBwLight = !isDark && style == AppThemeStyle.blackWhite;

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: fontFamily,
      colorScheme: scheme,
      scaffoldBackgroundColor: scaffoldBg,
      extensions: [ext],
      appBarTheme: AppBarTheme(
        backgroundColor: ext.headerBg,
        foregroundColor: ext.headerFg,
        iconTheme: IconThemeData(color: ext.headerFg),
        actionsIconTheme: IconThemeData(color: ext.headerFg),
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: fontFamily,
          fontSize: 19,
          fontWeight: FontWeight.w700,
          color: ext.headerFg,
          letterSpacing: -0.2,
        ),
      ),
      tabBarTheme: TabBarThemeData(
        labelColor: ext.headerFg,
        unselectedLabelColor: ext.headerFg.withValues(alpha: 0.62),
        indicatorColor: isBwLight ? ext.ink : Colors.white,
        dividerColor: isBwLight ? ext.cardBorder : Colors.transparent,
      ),
      drawerTheme: DrawerThemeData(
        backgroundColor: isDark ? const Color(0xFF18181B) : Colors.white,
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
          foregroundColor: ext.accentForeground,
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
        checkmarkColor: ext.accentForeground,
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
          color: ext.accentForeground,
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
              return ext.accentForeground;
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
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: isDark ? Colors.white : const Color(0xFF141414),
        contentTextStyle: TextStyle(
          fontFamily: fontFamily,
          color: isDark ? const Color(0xFF141414) : Colors.white,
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
