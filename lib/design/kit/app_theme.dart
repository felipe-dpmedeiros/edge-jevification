import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_design.dart';
import 'motion.dart';

class AppTheme {
  /// Builds the theme for one brightness.
  ///
  /// [dynamicScheme] is the wallpaper scheme on Android 12+ when the user
  /// picked the dynamic accent. [platformOverride] is set when the user
  /// forced a design language that differs from the platform's, so adaptive
  /// widgets (dialogs, switches, scroll physics) follow the chosen language.
  static ThemeData build({
    required Brightness brightness,
    required Color accent,
    required DesignLanguage language,
    ColorScheme? dynamicScheme,
    bool reduceTransparency = false,
    TargetPlatform? platformOverride,
  }) {
    return language == DesignLanguage.glass
        ? _glassTheme(brightness, accent, reduceTransparency, platformOverride)
        : _materialTheme(
            brightness,
            accent,
            dynamicScheme,
            reduceTransparency,
            platformOverride,
          );
  }

  /// Backdrop blur runs on every frame that moves. On Metal it costs a few
  /// milliseconds; on Android's GPU path it doubled raster time in profiling
  /// (measured on a mid-range Android phone), so elsewhere glass keeps its
  /// tint, rim and
  /// shadow without the live blur.
  static bool get _blurIsCheap =>
      defaultTargetPlatform == TargetPlatform.iOS ||
      defaultTargetPlatform == TargetPlatform.macOS;

  /// Builds the GPU pipeline of the Material ripple ([InkSparkle], a
  /// fragment shader) before the first tap.
  ///
  /// Impeller compiles a shader's pipeline the first time it draws. On the
  /// mid-range Android phone (Vulkan) that took 17 ms on the raster thread,
  /// so the first tap of every session dropped frames.
  /// Drawing the shader once offscreen at startup, while the raster thread
  /// is idle, moves that cost out of the way.
  static Future<void> warmUpInkSparkle() async {
    if (kIsWeb) return;
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'shaders/ink_sparkle.frag',
      );
      final shader = program.fragmentShader();
      final recorder = ui.PictureRecorder();
      Canvas(
        recorder,
      ).drawRect(const Rect.fromLTWH(0, 0, 8, 8), Paint()..shader = shader);
      final picture = recorder.endRecording();
      final image = await picture.toImage(8, 8);
      image.dispose();
      picture.dispose();
      shader.dispose();
    } catch (error) {
      // Only a warm-up: the first ripple compiles the pipeline itself.
      debugPrint('Ink sparkle warm-up failed: $error');
    }
  }

  static const _transitions = PageTransitionsTheme(
    builders: {
      // Android 16 drives back navigation through the system predictive back
      // gesture; this builder previews the previous page while the gesture
      // is in progress.
      TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
      TargetPlatform.iOS: AppPageTransitionsBuilder(),
      TargetPlatform.macOS: AppPageTransitionsBuilder(),
    },
  );

  // ── Material 3 (Android) ───────────────────────────────────────

  static ThemeData _materialTheme(
    Brightness brightness,
    Color accent,
    ColorScheme? dynamicScheme,
    bool reduceTransparency,
    TargetPlatform? platform,
  ) {
    final isDark = brightness == Brightness.dark;
    // A chosen accent is a brand color: `fidelity` keeps its chroma in the
    // tonal palette, and primary stays the exact color the user picked.
    final scheme =
        dynamicScheme ??
        ColorScheme.fromSeed(
          seedColor: accent,
          brightness: brightness,
          dynamicSchemeVariant: DynamicSchemeVariant.fidelity,
        ).copyWith(
          primary: accent,
          onPrimary:
              ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
              ? Colors.white
              : Colors.black,
        );

    final design = AppDesign(
      language: DesignLanguage.material,
      brightness: brightness,
      accent: scheme.primary,
      onAccent: scheme.onPrimary,
      canvas: scheme.surface,
      groupedSurface: isDark
          ? scheme.surfaceContainer
          : scheme.surfaceContainerLowest,
      label: scheme.onSurface,
      secondaryLabel: scheme.onSurfaceVariant,
      separator: scheme.outlineVariant,
      glassTint: scheme.surfaceContainerHigh.withValues(alpha: 0.82),
      glassRimLight: Colors.white.withValues(alpha: isDark ? 0.2 : 0.7),
      glassRimDark: Colors.white.withValues(alpha: 0.06),
      glassShadow: scheme.shadow.withValues(alpha: 0.18),
      blurEnabled: !reduceTransparency && _blurIsCheap,
      destructive: scheme.error,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      platform: platform,
      // Android 16 settings sit on a slightly tinted canvas so the grouped
      // tiles read as surfaces.
      scaffoldBackgroundColor: isDark
          ? scheme.surface
          : scheme.surfaceContainer,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      extensions: [design],
      pageTransitionsTheme: _transitions,
      splashFactory: InkSparkle.splashFactory,
    );

    return base.copyWith(
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: base.scaffoldBackgroundColor,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 3,
      ),
      cardTheme: CardThemeData(
        color: isDark ? scheme.surfaceContainer : scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: scheme.primaryContainer,
        foregroundColor: scheme.onPrimaryContainer,
        elevation: 3,
        extendedTextStyle: const TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: 15,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 48),
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 48),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 44),
          textStyle: const TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerHighest,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 2),
        ),
      ),
      listTileTheme: ListTileThemeData(
        iconColor: scheme.onSurfaceVariant,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLow,
        modalBackgroundColor: scheme.surfaceContainerLow,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: scheme.primary,
        thumbColor: scheme.primary,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        // Opts into the 2024 Material 3 indicators (rounded, with a gap).
        // ignore: deprecated_member_use
        year2023: false,
        color: scheme.primary,
      ),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 1),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: scheme.inverseSurface,
          borderRadius: BorderRadius.circular(8),
        ),
        textStyle: TextStyle(color: scheme.onInverseSurface, fontSize: 12),
      ),
    );
  }

  // ── Liquid Glass (Apple) ───────────────────────────────────────

  static ThemeData _glassTheme(
    Brightness brightness,
    Color accent,
    bool reduceTransparency,
    TargetPlatform? platform,
  ) {
    final isDark = brightness == Brightness.dark;
    // iOS system colors: grouped background, secondary grouped background,
    // label, secondary label and separator.
    final canvas = isDark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
    final grouped = isDark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
    final label = isDark ? Colors.white : Colors.black;
    final secondaryLabel = isDark
        ? const Color(0x99EBEBF5)
        : const Color(0x993C3C43);
    final separator = isDark
        ? const Color(0xA6545458)
        : const Color(0x4A3C3C43);
    final destructive = isDark
        ? const Color(0xFFFF453A)
        : const Color(0xFFFF3B30);
    final onAccent =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.dark
        ? Colors.white
        : Colors.black;

    final design = AppDesign(
      language: DesignLanguage.glass,
      brightness: brightness,
      accent: accent,
      onAccent: onAccent,
      canvas: canvas,
      groupedSurface: grouped,
      label: label,
      secondaryLabel: secondaryLabel,
      separator: separator,
      glassTint: isDark ? const Color(0x2EFFFFFF) : const Color(0x94FFFFFF),
      glassRimLight: isDark ? const Color(0x61FFFFFF) : const Color(0xF2FFFFFF),
      glassRimDark: isDark ? const Color(0x0FFFFFFF) : const Color(0x14000000),
      glassShadow: isDark ? const Color(0x80000000) : const Color(0x1F000000),
      blurEnabled: !reduceTransparency && _blurIsCheap,
      destructive: destructive,
    );

    final seeded = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
    );
    final scheme = seeded.copyWith(
      primary: accent,
      onPrimary: onAccent,
      surface: grouped,
      onSurface: label,
      onSurfaceVariant: secondaryLabel,
      surfaceContainerLowest: grouped,
      surfaceContainerLow: grouped,
      surfaceContainer: grouped,
      surfaceContainerHigh: isDark
          ? const Color(0xFF2C2C2E)
          : const Color(0xFFF2F2F7),
      surfaceContainerHighest: isDark
          ? const Color(0xFF3A3A3C)
          : const Color(0xFFE5E5EA),
      outlineVariant: separator,
      error: destructive,
    );
    final fill = isDark ? const Color(0x3D767680) : const Color(0x1F767680);
    final rounded = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      platform: platform,
      scaffoldBackgroundColor: canvas,
      canvasColor: canvas,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: MaterialTapTargetSize.padded,
      splashFactory: NoSplash.splashFactory,
      highlightColor: label.withValues(alpha: 0.06),
      extensions: [design],
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: AppPageTransitionsBuilder(),
          TargetPlatform.iOS: AppPageTransitionsBuilder(),
          TargetPlatform.macOS: AppPageTransitionsBuilder(),
        },
      ),
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: brightness,
        primaryColor: accent,
        primaryContrastingColor: onAccent,
        scaffoldBackgroundColor: canvas,
        barBackgroundColor: design.glassTint,
      ),
    );

    return base.copyWith(
      textTheme: base.textTheme.apply(bodyColor: label, displayColor: label),
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        foregroundColor: label,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
      ),
      cardTheme: CardThemeData(
        color: grouped,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: accent,
        foregroundColor: onAccent,
        elevation: 0,
        shape: const StadiumBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: accent,
          foregroundColor: onAccent,
          minimumSize: const Size(64, 50),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: accent,
          minimumSize: const Size(64, 50),
          shape: const StadiumBorder(),
          side: BorderSide(color: separator),
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: accent,
          minimumSize: const Size(44, 44),
          shape: rounded,
          textStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          foregroundColor: accent,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: fill,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 12,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide.none,
        ),
      ),
      listTileTheme: ListTileThemeData(iconColor: accent, shape: rounded),
      dividerTheme: DividerThemeData(
        color: separator,
        space: 0.5,
        thickness: 0.5,
      ),
      snackBarTheme: const SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: grouped,
        modalBackgroundColor: grouped,
        surfaceTintColor: Colors.transparent,
        showDragHandle: true,
        dragHandleColor: label.withValues(alpha: 0.18),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(34)),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: grouped,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: accent,
        inactiveTrackColor: fill,
        thumbColor: Colors.white,
        overlayColor: accent.withValues(alpha: 0.12),
        trackHeight: 4,
        thumbShape: const RoundSliderThumbShape(
          enabledThumbRadius: 13,
          elevation: 3,
        ),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
      tooltipTheme: TooltipThemeData(
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF3A3A3C) : const Color(0xFF1C1C1E),
          borderRadius: BorderRadius.circular(10),
        ),
        textStyle: const TextStyle(color: Colors.white, fontSize: 12),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: accent.withValues(alpha: 0.3),
        selectionHandleColor: accent,
      ),
    );
  }
}
