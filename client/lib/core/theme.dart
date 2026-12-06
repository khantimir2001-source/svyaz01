import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'palette.dart';

class SvyazTheme {
  static Color get burgundy => Pal.c(0xFFB50945);
  static Color get graphite => Pal.c(0xFF101015);
  static Color get surface => Pal.c(0xFF19191F);

  /// Тема под текущие настройки (Связь / Тёмная / Светлая + свой акцент).
  static ThemeData build() {
    final light = Pal.isLight;
    final brightness = light ? Brightness.light : Brightness.dark;
    final scaffold = Pal.c(0xFF08080C);
    final card = Pal.c(0xFF19191F);

    final scheme = ColorScheme.fromSeed(
      seedColor: Pal.c(0xFFB50945),
      brightness: brightness,
      primary: Pal.c(0xFFE21B62),
      secondary: light ? const Color(0xFF5F5A63) : const Color(0xFFB8AEB5),
      surface: card,
    );

    return ThemeData(
      brightness: brightness,
      scaffoldBackgroundColor: scaffold,
      colorScheme: scheme,
      useMaterial3: true,
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: FadeUpwardsPageTransitionsBuilder(),
          TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: ZoomPageTransitionsBuilder(),
          TargetPlatform.linux: ZoomPageTransitionsBuilder(),
        },
      ),
      splashFactory: InkSparkle.splashFactory,
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: Pal.c(0xFF29232A),
        contentTextStyle: TextStyle(color: Pal.foreground),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: scaffold,
        foregroundColor: Pal.foreground,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        systemOverlayStyle:
            light ? SystemUiOverlayStyle.dark : SystemUiOverlayStyle.light,
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Pal.c(0xFF15141A),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: Pal.c(0xFF30252D)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: Pal.c(0xFFB50945), width: 1.4),
        ),
      ),
      floatingActionButtonTheme: FloatingActionButtonThemeData(
        backgroundColor: Pal.c(0xFFB50945),
        foregroundColor: Colors.white,
      ),
    );
  }

  /// Старое имя, оставлено для совместимости.
  static ThemeData dark() => build();
}
