import 'package:material_ui/material_ui.dart';

import 'app_accent.dart';
import 'app_colors.dart';

/// Shared numeric style helper enforcing tabular figures so prices, P&L,
/// percentages, and R-multiples stay vertically aligned.
TextStyle tabularStyle(TextStyle base) {
  return base.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
}

class AppTheme {
  const AppTheme._();

  static final Map<AppAccent, ThemeData> _lightCache = {};
  static final Map<(AppAccent, bool), ThemeData> _darkCache = {};

  static ThemeData dark([
    AppAccent accent = AppAccent.lime,
    bool amoled = false,
  ]) {
    return _darkCache.putIfAbsent((accent, amoled), () {
      final color = accent.colorFor(Brightness.dark);
      final soft = accent.softFor(Brightness.dark);
      final base = amoled ? AppColors.amoledDark : AppColors.dark;
      final colors = base.copyWith(
        accent: color,
        accentSoft: soft,
        capsuleActiveFill: soft,
        capsuleActiveText: color,
      );
      return _build(
        Brightness.dark,
        colors,
        onAccent: accent.onColorFor(Brightness.dark),
      );
    });
  }

  static ThemeData light([AppAccent accent = AppAccent.lime]) {
    return _lightCache.putIfAbsent(accent, () {
      final color = accent.colorFor(Brightness.light);
      final soft = accent.softFor(Brightness.light);
      final colors = AppColors.light.copyWith(
        accent: color,
        accentSoft: soft,
        capsuleActiveFill: soft,
        capsuleActiveText: color,
      );
      return _build(
        Brightness.light,
        colors,
        onAccent: accent.onColorFor(Brightness.light),
      );
    });
  }

  static ThemeData _build(
    Brightness brightness,
    AppColors c, {
    Color onAccent = Colors.white,
  }) {
    final colorScheme = ColorScheme(
      brightness: brightness,
      primary: c.accent,
      onPrimary: onAccent,
      secondary: c.profit,
      onSecondary: brightness == Brightness.dark ? Colors.black : Colors.white,
      error: c.loss,
      onError: brightness == Brightness.dark ? Colors.black : Colors.white,
      surface: c.surface,
      onSurface: c.textPrimary,
      outline: c.border,
    );

    final baseText = (brightness == Brightness.dark
            ? Typography.material2021().white
            : Typography.material2021().black)
        .apply(fontFamily: 'DM Sans');

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      fontFamily: 'DM Sans',
      splashFactory: InkRipple.splashFactory,
      colorScheme: colorScheme,
      scaffoldBackgroundColor: c.background,
      canvasColor: c.background,
      dividerColor: c.border,
      extensions: [c],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: _FastSlideFadeTransitionsBuilder(),
          TargetPlatform.iOS: _FastSlideFadeTransitionsBuilder(),
          TargetPlatform.linux: _FastSlideFadeTransitionsBuilder(),
          TargetPlatform.macOS: _FastSlideFadeTransitionsBuilder(),
          TargetPlatform.windows: _FastSlideFadeTransitionsBuilder(),
        },
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: c.background,
        foregroundColor: c.textPrimary,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          fontFamily: 'DM Sans',
          fontSize: 22,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          color: c.textPrimary,
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: c.accent,
        foregroundColor: onAccent,
        shape: const StadiumBorder(),
        elevation: 0,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.surface,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return onAccent;
          return c.textMuted;
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return c.accent;
          return c.surfaceElevated;
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.transparent;
          return c.border;
        }),
      ),
      tabBarTheme: TabBarThemeData(
        indicator: BoxDecoration(
          color: c.accentSoft,
          borderRadius: BorderRadius.circular(999),
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerColor: Colors.transparent,
        labelColor: c.accent,
        unselectedLabelColor: c.textSecondary,
      ),
      cardTheme: CardThemeData(
        color: c.surface,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      ),
      textTheme: baseText.copyWith(
        headlineMedium: baseText.headlineMedium?.copyWith(
          color: c.textPrimary,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
        ),
        titleLarge: baseText.titleLarge?.copyWith(
          color: c.textPrimary,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
        titleMedium: baseText.titleMedium?.copyWith(
          color: c.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        bodyMedium: baseText.bodyMedium?.copyWith(color: c.textPrimary),
        bodySmall: baseText.bodySmall?.copyWith(color: c.textMuted),
      ),
      dividerTheme: DividerThemeData(
        color: c.border,
        thickness: 0.8,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: c.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: c.surfaceElevated,
        elevation: 4,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      chipTheme: ChipThemeData(
        side: BorderSide.none,
        shape: const StadiumBorder(),
        elevation: 0,
        pressElevation: 0,
        surfaceTintColor: Colors.transparent,
        color: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) {
            return c.surfaceElevated.withValues(alpha: 0.48);
          }
          if (states.contains(WidgetState.selected)) {
            return c.accentSoft;
          }
          return c.surfaceElevated;
        }),
        checkmarkColor: c.accent,
        labelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: c.textPrimary,
        ),
        secondaryLabelStyle: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
          color: c.accent,
        ),
      ),
      sliderTheme: SliderThemeData(
        trackHeight: 4,
        tickMarkShape: SliderTickMarkShape.noTickMark,
        activeTrackColor: c.accent,
        inactiveTrackColor: c.surfaceElevated,
        thumbColor: c.accent,
        overlayColor: c.accentSoft,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 6,
        backgroundColor: c.surfaceElevated,
        contentTextStyle: TextStyle(
          color: c.textPrimary,
          fontSize: 13.5,
          fontWeight: FontWeight.w500,
        ),
        actionTextColor: brightness == Brightness.dark
            ? c.accent
            : c.textPrimary,
        disabledActionTextColor: brightness == Brightness.dark
            ? c.textMuted
            : c.textSecondary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: c.border),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 44),
          shape: const StadiumBorder(),
          side: BorderSide.none,
          backgroundColor: c.surfaceElevated,
          foregroundColor: c.textPrimary,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 48),
          shape: const StadiumBorder(),
          backgroundColor: c.accent,
          foregroundColor: onAccent,
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(0, 38)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 10),
          ),
          shape: const WidgetStatePropertyAll(StadiumBorder()),
          side: const WidgetStatePropertyAll(BorderSide.none),
          foregroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? c.accent
                : c.textSecondary,
          ),
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? (brightness == Brightness.dark
                      ? const Color(0xFF28333F)
                      : c.accentSoft)
                : c.surfaceElevated,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        helperMaxLines: 3,
        errorMaxLines: 3,
        contentPadding: const EdgeInsets.fromLTRB(16, 15, 16, 14),
        filled: true,
        fillColor: c.surfaceElevated,
        labelStyle: TextStyle(color: c.textMuted, fontSize: 14),
        hintStyle: TextStyle(color: c.textMuted),
        floatingLabelStyle: TextStyle(
          color: c.accent,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
          gapPadding: 6,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
          gapPadding: 6,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide.none,
          gapPadding: 6,
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c.loss.withValues(alpha: 0.7), width: 1),
          gapPadding: 6,
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: c.loss, width: 1.2),
          gapPadding: 6,
        ),
      ),
    );
  }
}

/// Pure opaque GPU slide transition with subtle underlying-page parallax.
/// Avoids [FadeTransition] offscreen `saveLayer` overhead while responding
/// immediately on back navigation via `easeOutCubic.flipped`.
class _FastSlideFadeTransitionsBuilder extends PageTransitionsBuilder {
  const _FastSlideFadeTransitionsBuilder();

  static final _primarySlideTween = Tween<Offset>(
    begin: const Offset(1.0, 0),
    end: Offset.zero,
  );
  static final _secondarySlideTween = Tween<Offset>(
    begin: Offset.zero,
    end: const Offset(-0.18, 0),
  );

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final primaryCurved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeOutCubic.flipped,
    );
    final secondaryCurved = CurvedAnimation(
      parent: secondaryAnimation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeOutCubic.flipped,
    );
    return SlideTransition(
      position: _secondarySlideTween.animate(secondaryCurved),
      child: SlideTransition(
        position: _primarySlideTween.animate(primaryCurved),
        child: RepaintBoundary(child: child),
      ),
    );
  }
}
