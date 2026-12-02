import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// The two visual languages of the app.
///
/// Apple platforms get Liquid Glass: translucent, blurred chrome that floats
/// over content, grouped lists and Cupertino controls. Android gets Material 3:
/// tonal surfaces, dynamic color and Material components. Settings can force
/// either one on any platform.
enum DesignLanguage { glass, material }

/// User preference stored in settings: `auto` follows the platform.
enum DesignPreference { auto, glass, material }

DesignPreference designPreferenceFromName(String? name) {
  return DesignPreference.values.firstWhere(
    (value) => value.name == name,
    orElse: () => DesignPreference.auto,
  );
}

DesignLanguage resolveDesignLanguage(
  DesignPreference preference, {
  TargetPlatform? platform,
}) {
  switch (preference) {
    case DesignPreference.glass:
      return DesignLanguage.glass;
    case DesignPreference.material:
      return DesignLanguage.material;
    case DesignPreference.auto:
      final target = platform ?? defaultTargetPlatform;
      return target == TargetPlatform.iOS || target == TargetPlatform.macOS
          ? DesignLanguage.glass
          : DesignLanguage.material;
  }
}

/// Design tokens that the stock [ThemeData] has no slot for.
///
/// Every screen reads chrome colors, radii and the glass recipe from here
/// instead of hard-coding per-screen values, so both languages stay
/// consistent and a theme change reaches the whole app.
@immutable
class AppDesign extends ThemeExtension<AppDesign> {
  const AppDesign({
    required this.language,
    required this.brightness,
    required this.accent,
    required this.onAccent,
    required this.canvas,
    required this.groupedSurface,
    required this.label,
    required this.secondaryLabel,
    required this.separator,
    required this.glassTint,
    required this.glassRimLight,
    required this.glassRimDark,
    required this.glassShadow,
    required this.blurEnabled,
    required this.destructive,
  });

  final DesignLanguage language;
  final Brightness brightness;

  /// Tint color of the app: the user's accent or the wallpaper's primary.
  final Color accent;
  final Color onAccent;

  /// Page background.
  final Color canvas;

  /// Background of grouped lists and cards that sit on [canvas].
  final Color groupedSurface;

  final Color label;
  final Color secondaryLabel;
  final Color separator;

  /// Glass recipe for chrome that floats over app content.
  final Color glassTint;
  final Color glassRimLight;
  final Color glassRimDark;
  final Color glassShadow;

  /// Live backdrop blur. Off where blur is expensive (non-Metal GPUs) and in
  /// performance mode: glass then trades the blur for a denser tint, which
  /// keeps every frame cheap while preserving the look.
  final bool blurEnabled;

  final Color destructive;

  bool get isGlass => language == DesignLanguage.glass;
  bool get isMaterial => language == DesignLanguage.material;
  bool get isDark => brightness == Brightness.dark;

  /// Corner radius of document cards and grouped sections.
  double get cardRadius => isGlass ? 22 : 16;

  /// Corner radius of modal sheets.
  double get sheetRadius => isGlass ? 34 : 28;

  /// Blur strength of glass chrome.
  double get blurSigma => 18;

  static AppDesign of(BuildContext context) {
    return Theme.of(context).extension<AppDesign>() ??
        AppDesign.fallback(Theme.of(context));
  }

  /// Used by widgets rendered outside the app theme (tests, overlays).
  factory AppDesign.fallback(ThemeData theme) {
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    return AppDesign(
      language: DesignLanguage.material,
      brightness: theme.brightness,
      accent: scheme.primary,
      onAccent: scheme.onPrimary,
      canvas: theme.scaffoldBackgroundColor,
      groupedSurface: scheme.surfaceContainerLow,
      label: scheme.onSurface,
      secondaryLabel: scheme.onSurfaceVariant,
      separator: scheme.outlineVariant,
      glassTint: dark ? const Color(0x24FFFFFF) : const Color(0x9EFFFFFF),
      glassRimLight: const Color(0x99FFFFFF),
      glassRimDark: const Color(0x1AFFFFFF),
      glassShadow: const Color(0x22000000),
      blurEnabled: true,
      destructive: scheme.error,
    );
  }

  @override
  AppDesign copyWith({
    DesignLanguage? language,
    Brightness? brightness,
    Color? accent,
    Color? onAccent,
    Color? canvas,
    Color? groupedSurface,
    Color? label,
    Color? secondaryLabel,
    Color? separator,
    Color? glassTint,
    Color? glassRimLight,
    Color? glassRimDark,
    Color? glassShadow,
    bool? blurEnabled,
    Color? destructive,
  }) {
    return AppDesign(
      language: language ?? this.language,
      brightness: brightness ?? this.brightness,
      accent: accent ?? this.accent,
      onAccent: onAccent ?? this.onAccent,
      canvas: canvas ?? this.canvas,
      groupedSurface: groupedSurface ?? this.groupedSurface,
      label: label ?? this.label,
      secondaryLabel: secondaryLabel ?? this.secondaryLabel,
      separator: separator ?? this.separator,
      glassTint: glassTint ?? this.glassTint,
      glassRimLight: glassRimLight ?? this.glassRimLight,
      glassRimDark: glassRimDark ?? this.glassRimDark,
      glassShadow: glassShadow ?? this.glassShadow,
      blurEnabled: blurEnabled ?? this.blurEnabled,
      destructive: destructive ?? this.destructive,
    );
  }

  @override
  AppDesign lerp(covariant AppDesign? other, double t) {
    if (other == null) return this;
    return AppDesign(
      language: t < 0.5 ? language : other.language,
      brightness: t < 0.5 ? brightness : other.brightness,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      canvas: Color.lerp(canvas, other.canvas, t)!,
      groupedSurface: Color.lerp(groupedSurface, other.groupedSurface, t)!,
      label: Color.lerp(label, other.label, t)!,
      secondaryLabel: Color.lerp(secondaryLabel, other.secondaryLabel, t)!,
      separator: Color.lerp(separator, other.separator, t)!,
      glassTint: Color.lerp(glassTint, other.glassTint, t)!,
      glassRimLight: Color.lerp(glassRimLight, other.glassRimLight, t)!,
      glassRimDark: Color.lerp(glassRimDark, other.glassRimDark, t)!,
      glassShadow: Color.lerp(glassShadow, other.glassShadow, t)!,
      blurEnabled: t < 0.5 ? blurEnabled : other.blurEnabled,
      destructive: Color.lerp(destructive, other.destructive, t)!,
    );
  }
}

extension AppDesignContext on BuildContext {
  AppDesign get design => AppDesign.of(this);
}
