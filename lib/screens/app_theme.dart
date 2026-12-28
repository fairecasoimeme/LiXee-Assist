import 'package:flutter/material.dart';

import '../tv/tv_theme.dart';

/// Couleurs du mode normal, en clair ou en sombre selon le téléphone.
///
/// Le sombre reprend la palette du kiosque et de la TV ([TvColors]) : passer
/// de l'un à l'autre ne change pas d'ambiance.
class AppColors {
  final bool dark;

  const AppColors({required this.dark});

  /// Bleu LiXee des fonds pleins (boutons), avec du blanc par-dessus.
  static const brand = Color(0xFF1B75BC);

  /// Bleu des icônes, des libellés et des cadres : éclairci en sombre, où
  /// [brand] manque de contraste.
  Color get accent => dark ? TvColors.focus : brand;

  Color get background => dark ? TvColors.background : const Color(0xFFF5F7FA);
  Color get card => dark ? TvColors.panel : Colors.white;
  Color get text => dark ? TvColors.text : Colors.black87;
  Color get muted => dark ? TvColors.muted : Colors.grey;

  /// Attente d'une page de la box : son propre fond, pour ne pas éblouir
  /// avant qu'elle s'affiche.
  Color get page => dark ? TvColors.background : Colors.white;

  /// Le gris Material de nuance [shade] en clair, son équivalent en sombre :
  /// fonds et cadres sous 500, textes au-delà.
  Color grey(int shade) {
    if (!dark) return Colors.grey[shade]!;
    if (shade <= 300) return TvColors.panelHigh;
    if (shade >= 700) return TvColors.text;
    return TvColors.muted;
  }

  /// Encadré coloré (information, avertissement, erreur) : fond, bord, texte.
  Color softFill(MaterialColor c) =>
      dark ? c.withValues(alpha: 0.14) : c.shade50;
  Color softBorder(MaterialColor c) =>
      dark ? c.withValues(alpha: 0.45) : c.shade200;
  Color softText(MaterialColor c, int shade) => dark ? c.shade200 : c[shade]!;

  /// Le logo, dont les lettres noires disparaîtraient sur un fond sombre.
  String get logo => dark ? 'assets/logo_dark.png' : 'assets/logo.png';
}

extension AppColorsOf on BuildContext {
  AppColors get colors =>
      AppColors(dark: Theme.of(this).brightness == Brightness.dark);
}

/// Zone sûre d'un écran dont l'en-tête monte sous la barre d'état.
///
/// Un `SafeArea` complet autour du `Scaffold` laissait cette bande vide :
/// noire, avec des icônes sombres illisibles. L'en-tête la remplit et choisit
/// la couleur des icônes ; les autres bords prennent le fond de l'écran.
class AppSafeArea extends StatelessWidget {
  final Widget child;

  const AppSafeArea({super.key, required this.child});

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.background,
    child: SafeArea(top: false, child: child),
  );
}

/// Thème clair du mode normal.
ThemeData lightAppTheme() => _withFocusStyles(
  ThemeData(primarySwatch: Colors.blue),
  AppColors.brand,
);

/// Thème sombre du mode normal.
ThemeData darkAppTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: AppColors.brand,
    brightness: Brightness.dark,
  ).copyWith(
    primary: TvColors.focus,
    surface: TvColors.background,
    onSurface: TvColors.text,
    onSurfaceVariant: TvColors.muted,
  );
  return _withFocusStyles(
    ThemeData(
      colorScheme: scheme,
      scaffoldBackgroundColor: TvColors.background,
      appBarTheme: const AppBarTheme(
        backgroundColor: TvColors.panel,
        surfaceTintColor: Colors.transparent,
      ),
      cardTheme: const CardThemeData(color: TvColors.panel),
      dialogTheme: const DialogThemeData(backgroundColor: TvColors.panel),
      popupMenuTheme: const PopupMenuThemeData(color: TvColors.panelHigh),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: TvColors.panel,
      ),
    ),
    TvColors.focus,
  );
}

/// Style de focus des boutons, visible à la télécommande d'une TV.
ThemeData _withFocusStyles(ThemeData base, Color accent) {
  WidgetStateProperty<Color?> overlay(double opacity) =>
      WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.focused)
                ? accent.withValues(alpha: opacity)
                : null,
      );
  return base.copyWith(
    focusColor: accent.withValues(alpha: 0.2),
    hoverColor: accent.withValues(alpha: 0.1),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        overlayColor: overlay(0.25),
        side: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.focused)
                  ? BorderSide(color: accent, width: 2)
                  : null,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: ButtonStyle(overlayColor: overlay(0.15)),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: ButtonStyle(
        overlayColor: overlay(0.15),
        side: WidgetStateProperty.resolveWith(
          (states) => BorderSide(
            color: accent,
            width: states.contains(WidgetState.focused) ? 2 : 1,
          ),
        ),
      ),
    ),
  );
}
