import 'package:flutter/material.dart';

import '../design/kit/design.dart';

/// A paleta da marca. Componentes novos leem os papéis do [ColorScheme] (ver [lumenScheme]); estas
/// constantes existem para os poucos lugares que precisam do valor (ícones da marca, mídia).
abstract final class LumenColors {
  static const ink = Color(0xFF10120F);
  static const surface = Color(0xFF191C18);
  static const raised = Color(0xFF232620);

  /// Um degrau acima de [raised]: campos de texto e blocos dentro de folhas.
  static const highest = Color(0xFF2D312A);
  static const line = Color(0xFF353A31);
  static const paper = Color(0xFFF3F4EE);
  static const muted = Color(0xFFAEB5A5);
  static const acid = Color(0xFFD9FF63);
  static const coral = Color(0xFFFF735F);
  static const cyan = Color(0xFF61D4D0);
  static const amber = Color(0xFFFFC857);

  /// Texto auxiliar. Subiu de #7C8374 (4,4:1 sobre a página) para #8A9182, que passa de 4,5:1
  /// sobre a página, os cartões e as folhas.
  static const faint = Color(0xFF8A9182);

  /// Seleção: o ácido a 16% sobre o cartão. Seleção é tom, nunca o ácido sólido.
  static const selected = Color(0xFF384024);

  /// Chrome sobre mídia (editor, visualizador): cinza-escuro translúcido, texto branco.
  static const mediaChrome = Color(0xCC2C2C2F);
  static const mediaDestructive = Color(0xFFFFB4AB);
}

/// Grade de 8 entre grupos e 4 dentro deles.
abstract final class LumenSpace {
  static const x1 = 4.0;
  static const x2 = 8.0;
  static const x3 = 12.0;
  static const x4 = 16.0;
  static const x5 = 20.0;
  static const x6 = 24.0;
  static const x8 = 32.0;

  /// Margem lateral de toda tela.
  static const gutter = 16.0;

  /// Alvo de toque mínimo de botões, chips e segmentos.
  static const touch = 48.0;
}

/// Três raios, um por classe de elemento.
abstract final class LumenRadius {
  /// Controles retangulares: campos, chips.
  static const sm = Radius.circular(12);

  /// Superfícies: cartões, palco, miniaturas grandes.
  static const md = Radius.circular(16);

  /// Folhas e diálogos.
  static const lg = Radius.circular(28);

  /// Pílulas e indicadores.
  static const pill = Radius.circular(999);

  static const smAll = BorderRadius.all(sm);
  static const mdAll = BorderRadius.all(md);
  static const lgAll = BorderRadius.all(lg);
  static const pillAll = BorderRadius.all(pill);
}

/// Duração das transições comuns. A mola, os gestos e a tela de run são do capítulo 5.
abstract final class LumenMotion {
  static const fast = Duration(milliseconds: 140);
  static const base = Duration(milliseconds: 200);
  static const curve = Curves.easeOutCubic;
}

/// Algarismos de largura fixa: para tudo o que muda no lugar (passo, tempo, porcentagem, bytes).
const tabularFigures = [FontFeature.tabularFigures()];

/// Os papéis de cor da marca, fixos (sem cor dinâmica do papel de parede).
const lumenScheme = ColorScheme(
  brightness: Brightness.dark,
  primary: LumenColors.acid,
  onPrimary: LumenColors.ink,
  primaryContainer: Color(0xFF2E3A12),
  onPrimaryContainer: LumenColors.acid,
  secondary: Color(0xFFC6D1B4),
  onSecondary: LumenColors.ink,
  secondaryContainer: LumenColors.selected,
  onSecondaryContainer: Color(0xFFE6FFA0),
  tertiary: LumenColors.cyan,
  onTertiary: LumenColors.ink,
  tertiaryContainer: Color(0xFF1E3B39),
  onTertiaryContainer: Color(0xFF9DEDEA),
  error: LumenColors.coral,
  onError: LumenColors.ink,
  errorContainer: Color(0xFF4A1F18),
  onErrorContainer: Color(0xFFFFB4A8),
  surface: LumenColors.ink,
  onSurface: LumenColors.paper,
  surfaceDim: Color(0xFF0C0E0B),
  surfaceBright: Color(0xFF363A33),
  surfaceContainerLowest: Color(0xFF0B0D0A),
  surfaceContainerLow: Color(0xFF141613),
  surfaceContainer: LumenColors.surface,
  surfaceContainerHigh: LumenColors.raised,
  surfaceContainerHighest: LumenColors.highest,
  onSurfaceVariant: LumenColors.muted,
  outline: Color(0xFF5C6356),
  outlineVariant: LumenColors.line,
  shadow: Colors.black,
  scrim: Colors.black,
  inverseSurface: LumenColors.paper,
  onInverseSurface: LumenColors.ink,
  inversePrimary: Color(0xFF5A7300),
  surfaceTint: Colors.transparent,
);

/// Papéis de texto do Material 3 na fonte do aparelho. Nada de informação abaixo de 12.
TextTheme _textTheme(TextTheme base) {
  TextStyle style(
    TextStyle? from,
    double size,
    double height,
    FontWeight weight,
    Color color, {
    double spacing = 0,
  }) => (from ?? const TextStyle()).copyWith(
    fontSize: size,
    height: height / size,
    fontWeight: weight,
    letterSpacing: spacing,
    color: color,
  );
  const on = LumenColors.paper;
  const variant = LumenColors.muted;
  return base.copyWith(
    displaySmall: style(
      base.displaySmall,
      32,
      40,
      FontWeight.w600,
      on,
      spacing: -0.5,
    ),
    headlineSmall: style(
      base.headlineSmall,
      24,
      32,
      FontWeight.w600,
      on,
      spacing: -0.2,
    ),
    titleLarge: style(
      base.titleLarge,
      20,
      28,
      FontWeight.w600,
      on,
      spacing: -0.1,
    ),
    titleMedium: style(base.titleMedium, 16, 24, FontWeight.w600, on),
    titleSmall: style(base.titleSmall, 14, 20, FontWeight.w600, on),
    bodyLarge: style(base.bodyLarge, 16, 24, FontWeight.w400, on),
    bodyMedium: style(base.bodyMedium, 14, 20, FontWeight.w400, variant),
    bodySmall: style(base.bodySmall, 12, 16, FontWeight.w400, variant),
    labelLarge: style(
      base.labelLarge,
      14,
      20,
      FontWeight.w600,
      on,
      spacing: 0.1,
    ),
    labelMedium: style(
      base.labelMedium,
      12,
      16,
      FontWeight.w600,
      on,
      spacing: 0.2,
    ),
    labelSmall: style(
      base.labelSmall,
      12,
      16,
      FontWeight.w600,
      variant,
      spacing: 0.6,
    ),
  );
}

/// O tema do app: o kit de Material 3 (medido no mesmo celular de teste) com os papéis da marca.
ThemeData buildLumenTheme() {
  final kit = AppTheme.build(
    brightness: Brightness.dark,
    accent: LumenColors.acid,
    language: DesignLanguage.material,
    dynamicScheme: lumenScheme,
  );
  const scheme = lumenScheme;
  final text = _textTheme(kit.textTheme);
  return kit.copyWith(
    textTheme: text,
    scaffoldBackgroundColor: scheme.surface,
    canvasColor: scheme.surface,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: text.titleLarge,
      iconTheme: IconThemeData(color: scheme.onSurface, size: 24),
    ),
    iconTheme: IconThemeData(color: scheme.onSurface, size: 22),
    dividerTheme: DividerThemeData(
      color: scheme.outlineVariant,
      thickness: 1,
      space: 1,
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: const RoundedRectangleBorder(borderRadius: LumenRadius.mdAll),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, LumenSpace.touch),
        padding: const EdgeInsets.symmetric(horizontal: 22),
        textStyle: text.labelLarge,
        disabledBackgroundColor: scheme.surfaceContainerHighest,
        disabledForegroundColor: LumenColors.faint,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, LumenSpace.touch),
        padding: const EdgeInsets.symmetric(horizontal: 20),
        foregroundColor: scheme.onSurface,
        side: BorderSide(color: scheme.outlineVariant),
        textStyle: text.labelLarge,
        disabledForegroundColor: LumenColors.faint,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(48, LumenSpace.touch),
        foregroundColor: scheme.primary,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: text.labelLarge,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: scheme.onSurface,
        minimumSize: const Size(LumenSpace.touch, LumenSpace.touch),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      hintStyle: text.bodyLarge?.copyWith(color: LumenColors.faint),
      labelStyle: text.bodyMedium,
      floatingLabelStyle: text.labelMedium?.copyWith(color: scheme.primary),
      helperStyle: text.bodySmall,
      errorStyle: text.bodySmall?.copyWith(color: scheme.error),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: const OutlineInputBorder(
        borderRadius: LumenRadius.mdAll,
        borderSide: BorderSide.none,
      ),
      enabledBorder: const OutlineInputBorder(
        borderRadius: LumenRadius.mdAll,
        borderSide: BorderSide.none,
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: LumenRadius.mdAll,
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      disabledBorder: const OutlineInputBorder(
        borderRadius: LumenRadius.mdAll,
        borderSide: BorderSide.none,
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainer,
      selectedColor: scheme.secondaryContainer,
      disabledColor: scheme.surfaceContainerLow,
      side: BorderSide.none,
      labelStyle: text.labelLarge!.copyWith(color: scheme.onSurface),
      secondaryLabelStyle: text.labelLarge!.copyWith(
        color: scheme.onSecondaryContainer,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      shape: const RoundedRectangleBorder(borderRadius: LumenRadius.smAll),
      showCheckmark: false,
      iconTheme: IconThemeData(color: scheme.onSurfaceVariant, size: 18),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(48, 40)),
        tapTargetSize: MaterialTapTargetSize.padded,
        textStyle: WidgetStatePropertyAll(text.labelLarge),
        side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onSecondaryContainer
              : scheme.onSurfaceVariant,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.secondaryContainer
              : Colors.transparent,
        ),
      ),
    ),
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? const Icon(Icons.check_rounded, size: 16)
            : null,
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: scheme.primary,
      inactiveTrackColor: scheme.surfaceContainerHighest,
      thumbColor: scheme.primary,
      overlayColor: scheme.primary.withValues(alpha: 0.12),
      valueIndicatorColor: scheme.primary,
      valueIndicatorTextStyle: text.labelMedium?.copyWith(
        color: scheme.onPrimary,
      ),
      trackHeight: 4,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      // Seleção é tom: o ácido sólido fica só para a ação principal da tela.
      indicatorColor: scheme.secondaryContainer,
      height: 72,
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          size: 24,
          color: states.contains(WidgetState.selected)
              ? scheme.onSecondaryContainer
              : scheme.onSurfaceVariant,
        ),
      ),
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => text.labelMedium!.copyWith(
          color: states.contains(WidgetState.selected)
              ? scheme.onSurface
              : scheme.onSurfaceVariant,
        ),
      ),
    ),
    listTileTheme: ListTileThemeData(
      iconColor: scheme.onSurfaceVariant,
      textColor: scheme.onSurface,
      titleTextStyle: text.titleSmall,
      subtitleTextStyle: text.bodySmall,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      minVerticalPadding: 10,
      shape: const RoundedRectangleBorder(borderRadius: LumenRadius.mdAll),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      modalBackgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      dragHandleColor: scheme.onSurfaceVariant.withValues(alpha: 0.4),
      showDragHandle: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: LumenRadius.lg),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
      shape: const RoundedRectangleBorder(borderRadius: LumenRadius.lgAll),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: scheme.inverseSurface,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
      ),
      textStyle: text.bodySmall?.copyWith(color: scheme.onInverseSurface),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: scheme.inverseSurface,
      contentTextStyle: text.bodyMedium?.copyWith(
        color: scheme.onInverseSurface,
      ),
      actionTextColor: scheme.inversePrimary,
      behavior: SnackBarBehavior.floating,
      insetPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      // ignore: deprecated_member_use
      year2023: false,
      color: scheme.primary,
      linearTrackColor: scheme.surfaceContainerHighest,
      circularTrackColor: Colors.transparent,
    ),
  );
}
