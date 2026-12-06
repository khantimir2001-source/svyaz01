import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Темы приложения.
/// svyaz — родная бордово-чёрная; dark — нейтральная тёмная; light — светлая.
enum SvyazThemeMode { svyaz, dark, light }

extension SvyazThemeModeX on SvyazThemeMode {
  String get title {
    switch (this) {
      case SvyazThemeMode.svyaz:
        return 'Связь';
      case SvyazThemeMode.dark:
        return 'Тёмная';
      case SvyazThemeMode.light:
        return 'Светлая';
    }
  }
}

/// Палитра. Весь интерфейс исторически нарисован под тему «Связь», поэтому
/// каждый цвет в коде оборачивается в [Pal.c]: для «Связи» он возвращается как
/// есть, а для остальных тем и для своего акцента пересчитывается:
/// акцентные (розово-бордовые) цвета перекрашиваются в выбранный акцент,
/// тёмные поверхности становятся нейтральными или светлыми,
/// светлые «текстовые» цвета тёмнеют на светлой теме.
class Pal {
  Pal._();

  static SvyazThemeMode mode = SvyazThemeMode.svyaz;
  static Color? custom;

  static const Color _neutralAccent = Color(0xFF3E7BFA);
  static final Map<int, Color> _cache = <int, Color>{};

  static void configure(SvyazThemeMode newMode, Color? newAccent) {
    mode = newMode;
    custom = newAccent;
    _cache.clear();
  }

  static bool get isLight => mode == SvyazThemeMode.light;

  /// Акцент, по которому пересчитываются цвета. null: родной бордовый «Связи».
  static Color? get _effective =>
      custom ?? (mode == SvyazThemeMode.svyaz ? null : _neutralAccent);

  /// Текущий основной акцент (для индикаторов и превью).
  static Color get accent => c(0xFFE21B62);

  static bool _onAccent = false;

  /// Внутри [build] текст рисуется белым: нужно для «своих» сообщений,
  /// у которых фон залит акцентом (даже на светлой теме).
  static T onAccentScope<T>(T Function() build) {
    final previous = _onAccent;
    _onAccent = true;
    try {
      return build();
    } finally {
      _onAccent = previous;
    }
  }

  /// Заливка «своих» сообщений: выбранный акцент.
  static Color get mineFill => c(0xFFA00045);

  /// Кромка «своих» сообщений (чуть ярче заливки).
  static Color get mineEdge => c(0xFFD0005B);

  /// Цвет текста и иконок на фоне темы.
  static Color get foreground =>
      (isLight && !_onAccent) ? const Color(0xFF17171C) : Colors.white;

  /// Цвет текста с прозрачностью (замена Colors.white70 и подобных).
  static Color fg(double opacity) => foreground.withOpacity(opacity);

  static Color c(int argb) => _cache[argb] ??= _map(argb);

  static Color _map(int argb) {
    final eff = _effective;
    if (mode == SvyazThemeMode.svyaz && eff == null) return Color(argb);
    // Чистые чёрные тени и скримы не трогаем.
    if ((argb & 0x00FFFFFF) == 0) return Color(argb);

    final hsl = HSLColor.fromColor(Color(argb));
    final h = hsl.hue;
    final s = hsl.saturation;
    final l = hsl.lightness;
    var alpha = ((argb >> 24) & 0xFF) / 255.0;
    final e = eff == null ? null : HSLColor.fromColor(eff);
    final light = isLight;

    final pinkHue = h >= 300 || h <= 20;
    final isAccent = pinkHue && s >= 0.38 && l >= 0.27 && l <= 0.75;
    final isSurface = !isAccent && l < 0.27;
    final isLightText = light ? l > 0.62 : l > 0.75;

    var nh = h;
    var ns = s;
    var nl = l;

    if (isAccent) {
      if (e != null) {
        nh = e.hue;
        ns = (e.saturation * (s / 0.91)).clamp(0.0, 1.0).toDouble();
        nl = (e.lightness + (l - 0.44)).clamp(0.12, 0.85).toDouble();
      }
      // На светлом фоне светлые оттенки акцента нечитаемы: ограничиваем.
      if (light) nl = nl.clamp(0.22, 0.58).toDouble();
      // Неоновое свечение на светлой теме делаем мягче.
      if (light && alpha < 0.6) alpha *= 0.6;
    } else if (isSurface) {
      if (mode != SvyazThemeMode.svyaz) {
        ns = s * 0.15;
      } else if (e != null && pinkHue && s >= 0.12) {
        nh = e.hue;
        ns = (s * (e.saturation / 0.91)).clamp(0.0, 1.0).toDouble();
      }
      if (light) {
        nl = l < 0.12 ? 0.95 + 0.4 * l : 0.93 - (l - 0.12) * 0.9;
      }
    } else if (isLightText) {
      if (light) nl = 1.0 - l;
      if (e != null && pinkHue && s >= 0.3) {
        nh = e.hue;
        ns = (s * (e.saturation / 0.91)).clamp(0.0, 1.0).toDouble();
      }
    }

    return HSLColor.fromAHSL(
      alpha.clamp(0.0, 1.0).toDouble(),
      nh,
      ns.clamp(0.0, 1.0).toDouble(),
      nl.clamp(0.0, 1.0).toDouble(),
    ).toColor();
  }
}

/// Хранит и применяет выбранную тему. Значения лежат в защищённом хранилище.
class SvyazThemeController extends ChangeNotifier {
  SvyazThemeController._();
  static final SvyazThemeController instance = SvyazThemeController._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage();
  static const String _modeKey = 'theme_mode';
  static const String _accentKey = 'theme_accent';

  SvyazThemeMode get mode => Pal.mode;
  Color? get customAccent => Pal.custom;

  Future<void> load() async {
    var mode = SvyazThemeMode.svyaz;
    Color? accent;
    try {
      final savedMode = await _storage.read(key: _modeKey);
      final savedAccent = await _storage.read(key: _accentKey);
      for (final m in SvyazThemeMode.values) {
        if (m.name == savedMode) mode = m;
      }
      final value = savedAccent == null ? null : int.tryParse(savedAccent);
      if (value != null) accent = Color(value);
    } catch (_) {}
    Pal.configure(mode, accent);
  }

  Future<void> _save() async {
    try {
      await _storage.write(key: _modeKey, value: Pal.mode.name);
      final accent = Pal.custom;
      if (accent == null) {
        await _storage.delete(key: _accentKey);
      } else {
        await _storage.write(
          key: _accentKey,
          value: _argb(accent).toString(),
        );
      }
    } catch (_) {}
  }

  static int _argb(Color c) {
    int to8(double v) => (v * 255.0).round().clamp(0, 255);
    return (to8(c.a) << 24) | (to8(c.r) << 16) | (to8(c.g) << 8) | to8(c.b);
  }

  static String hexOf(Color c) {
    final v = _argb(c) & 0x00FFFFFF;
    return '#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}';
  }

  Future<void> setMode(SvyazThemeMode mode) async {
    Pal.configure(mode, Pal.custom);
    notifyListeners();
    await _save();
  }

  Future<void> setAccent(Color? accent) async {
    Pal.configure(Pal.mode, accent);
    notifyListeners();
    await _save();
  }

  Future<void> reset() async {
    Pal.configure(SvyazThemeMode.svyaz, null);
    notifyListeners();
    await _save();
  }

  /// Разбирает hex: #RGB, #RRGGBB, #AARRGGBB (с #, 0x или без).
  static Color? parseHex(String raw) {
    var t = raw.trim().toLowerCase();
    if (t.startsWith('#')) t = t.substring(1);
    if (t.startsWith('0x')) t = t.substring(2);
    if (!RegExp(r'^[0-9a-f]+$').hasMatch(t)) return null;
    if (t.length == 3) {
      t = t.split('').map((ch) => '$ch$ch').join();
    }
    if (t.length == 6) t = 'ff$t';
    if (t.length != 8) return null;
    final v = int.tryParse(t, radix: 16);
    return v == null ? null : Color(v);
  }
}
