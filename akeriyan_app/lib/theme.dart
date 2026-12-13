import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ELDER WAND design system — "Glyph" Nothing-OS aesthetic.
///   • true-black (dark) / warm-white (light) canvas
///   • monochrome greys + ONE electric violet accent for anything alive
///   • hairline borders, tight geometry, the NDot dot-matrix display font
///
/// Two ways to read colours:
///   1. Legacy static tokens (`Ak.bg0`, `Ak.textHi`…) — always the DARK values,
///      used by screens not yet migrated. They keep the whole app coherent.
///   2. Theme-aware tokens via `context.ak.*` — resolve to light OR dark from the
///      active [ThemeMode]. New / redesigned screens use these.
class Ak {
  // ---- Dot-matrix display font (registered in pubspec as "NDot") ----
  static const String dot = 'NDot';

  // ================= Legacy static tokens (DARK) =================
  static const purple = Color(0xFFA88BFF); // the one accent — electric violet
  static const purpleSoft = Color(0xFFC9B8FF);
  static const purpleDeep = Color(0xFF6E5AA8);
  static const silver = Color(0xFF8A8A92);
  static const glowOrange = Color(0xFFA88BFF);

  static const bg0 = Color(0xFF000000); // true black
  static const bg1 = Color(0xFF0A0A0C);
  static const bg2 = Color(0xFF141418); // surface

  static const gold = purple; // primary accent
  static const amber = purpleSoft;
  static const orange = purpleDeep;
  static const cyan = silver; // secondary
  static const violet = Color(0xFFB9A7FF);
  static const pink = Color(0xFFC9B8FF);
  static const green = Color(0xFF7DE0B4); // live / connected

  static const textHi = Color(0xFFFAFAFA);
  static const textMid = Color(0xFF9A9AA2);
  static const textLo = Color(0xFF55555C);

  // Market semantics (trading screens) — conventional green-up / red-down.
  static const up = Color(0xFF2ED47A);
  static const down = Color(0xFFF0454B);

  static const glassFill = Color(0x0AFFFFFF); // ~4% white
  static const glassLine = Color(0x14FFFFFF); // ~8% white
  static const glassFillStrong = Color(0x1AFFFFFF);

  // ---- Gradients ----
  static const bgGradient = LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [bg1, bg0],
  );

  static const goldGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [purpleSoft, purpleDeep],
  );

  static const cyanGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFF1C1C22), Color(0xFF121216)],
  );

  static const _bentoFill = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0x0FFFFFFF), Color(0x05FFFFFF)],
  );

  static BoxDecoration glass(
          {double radius = 18, Color? tint, bool glow = false}) =>
      BoxDecoration(
        gradient: tint == null ? _bentoFill : null,
        color: tint,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: glow ? const Color(0x66A88BFF) : glassLine),
        boxShadow: glow
            ? [
                const BoxShadow(
                    color: Color(0x33A88BFF), blurRadius: 34, spreadRadius: -6),
              ]
            : const [
                BoxShadow(
                    color: Color(0x40000000), blurRadius: 16, offset: Offset(0, 6)),
              ],
      );

  static BoxDecoration bento({double radius = 18, bool glow = false}) =>
      glass(radius: radius, glow: glow);

  static List<BoxShadow> glowShadow(Color c, {double blur = 40, double spread = 0}) =>
      [BoxShadow(color: c, blurRadius: blur, spreadRadius: spread)];

  static List<BoxShadow> glow(Color c, {double blur = 40, double spread = 0}) =>
      [BoxShadow(color: c, blurRadius: blur, spreadRadius: spread)];

  static Widget ambientGlow() => IgnorePointer(
        child: Stack(
          children: [
            Positioned(
                top: -130,
                right: -90,
                child: _glowBlob(const Color(0x22A88BFF), 340)),
            Positioned(
                bottom: -150,
                left: -110,
                child: _glowBlob(const Color(0x148B6BFF), 360)),
          ],
        ),
      );

  static Widget _glowBlob(Color color, double size) => Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      );

  static TextStyle display({
    double size = 20,
    Color color = textHi,
    double spacing = 2,
    FontWeight weight = FontWeight.w400,
  }) =>
      TextStyle(
        fontFamily: dot,
        fontSize: size,
        color: color,
        letterSpacing: spacing,
        fontWeight: weight,
        height: 1.1,
      );

  // ================= Theme-aware ThemeData (light + dark) =================
  static ThemeData _build(AkColors c, Brightness b) {
    final scheme = (b == Brightness.dark
            ? const ColorScheme.dark()
            : const ColorScheme.light())
        .copyWith(
      primary: c.accent,
      secondary: c.textMid,
      surface: c.surface,
      error: c.down,
      brightness: b,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      scaffoldBackgroundColor: c.bg,
      fontFamily: 'Roboto',
      extensions: [c],
      appBarTheme: AppBarTheme(
        backgroundColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        foregroundColor: c.textHi,
        titleTextStyle: TextStyle(
            fontFamily: dot, color: c.textHi, fontSize: 22, letterSpacing: 3),
        iconTheme: IconThemeData(color: c.textHi),
      ),
      iconTheme: IconThemeData(color: c.textHi),
      chipTheme: ChipThemeData(
        backgroundColor: c.glassFill,
        side: BorderSide(color: c.line),
        labelStyle: TextStyle(color: c.textHi, fontSize: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      textTheme: TextTheme(
        bodyMedium: TextStyle(color: c.textHi),
        bodySmall: TextStyle(color: c.textLo),
      ),
    );
  }

  static ThemeData dark() => _build(AkColors.dark, Brightness.dark);
  static ThemeData light() => _build(AkColors.light, Brightness.light);

  /// Legacy entry (dark) for callers not yet passing themeMode.
  static ThemeData theme() => dark();
}

/// Theme-aware colour set. Read via `context.ak` in redesigned screens.
@immutable
class AkColors extends ThemeExtension<AkColors> {
  final Color bg, bg1, surface, surfaceAlt, line, lineStrong;
  final Color textHi, textMid, textLo;
  final Color accent, accentSoft, glassFill;
  final Color up, down;
  final bool isDark;

  const AkColors({
    required this.bg,
    required this.bg1,
    required this.surface,
    required this.surfaceAlt,
    required this.line,
    required this.lineStrong,
    required this.textHi,
    required this.textMid,
    required this.textLo,
    required this.accent,
    required this.accentSoft,
    required this.glassFill,
    required this.up,
    required this.down,
    required this.isDark,
  });

  static const dark = AkColors(
    bg: Color(0xFF000000),
    bg1: Color(0xFF0A0A0C),
    surface: Color(0xFF141418),
    surfaceAlt: Color(0xFF1C1C22),
    line: Color(0x14FFFFFF),
    lineStrong: Color(0x24FFFFFF),
    textHi: Color(0xFFFAFAFA),
    textMid: Color(0xFF9A9AA2),
    textLo: Color(0xFF55555C),
    accent: Color(0xFFA88BFF),
    accentSoft: Color(0xFFC9B8FF),
    glassFill: Color(0x0AFFFFFF),
    up: Color(0xFF2ED47A),
    down: Color(0xFFF0454B),
    isDark: true,
  );

  static const light = AkColors(
    bg: Color(0xFFF6F6F4),
    bg1: Color(0xFFFFFFFF),
    surface: Color(0xFFFFFFFF),
    surfaceAlt: Color(0xFFEDEDEA),
    line: Color(0x14000000),
    lineStrong: Color(0x22000000),
    textHi: Color(0xFF111114),
    textMid: Color(0xFF55555C),
    textLo: Color(0xFF9A9AA2),
    accent: Color(0xFF6D4AE0),
    accentSoft: Color(0xFF8B6BFF),
    glassFill: Color(0x05000000),
    up: Color(0xFF12A150),
    down: Color(0xFFD63B41),
    isDark: false,
  );

  /// A framed surface card (hairline border) in the current theme.
  BoxDecoration card({double radius = 18, bool glow = false}) => BoxDecoration(
        color: surface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: glow ? accent.withValues(alpha: 0.4) : line),
        boxShadow: glow
            ? [BoxShadow(color: accent.withValues(alpha: 0.18), blurRadius: 30, spreadRadius: -6)]
            : null,
      );

  TextStyle display({double size = 20, Color? color, double spacing = 2, FontWeight weight = FontWeight.w400}) =>
      TextStyle(
        fontFamily: Ak.dot,
        fontSize: size,
        color: color ?? textHi,
        letterSpacing: spacing,
        fontWeight: weight,
        height: 1.1,
      );

  @override
  AkColors copyWith({
    Color? bg, Color? bg1, Color? surface, Color? surfaceAlt, Color? line,
    Color? lineStrong, Color? textHi, Color? textMid, Color? textLo,
    Color? accent, Color? accentSoft, Color? glassFill, Color? up, Color? down,
    bool? isDark,
  }) =>
      AkColors(
        bg: bg ?? this.bg,
        bg1: bg1 ?? this.bg1,
        surface: surface ?? this.surface,
        surfaceAlt: surfaceAlt ?? this.surfaceAlt,
        line: line ?? this.line,
        lineStrong: lineStrong ?? this.lineStrong,
        textHi: textHi ?? this.textHi,
        textMid: textMid ?? this.textMid,
        textLo: textLo ?? this.textLo,
        accent: accent ?? this.accent,
        accentSoft: accentSoft ?? this.accentSoft,
        glassFill: glassFill ?? this.glassFill,
        up: up ?? this.up,
        down: down ?? this.down,
        isDark: isDark ?? this.isDark,
      );

  @override
  AkColors lerp(ThemeExtension<AkColors>? other, double t) {
    if (other is! AkColors) return this;
    return t < 0.5 ? this : other;
  }
}

extension AkContext on BuildContext {
  AkColors get ak =>
      Theme.of(this).extension<AkColors>() ?? AkColors.dark;
}

/// Persisted app-wide theme mode (system / light / dark) + a 3-way cycle.
class AkTheme {
  static final ValueNotifier<ThemeMode> mode =
      ValueNotifier<ThemeMode>(ThemeMode.system);

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    switch (p.getString('theme_mode')) {
      case 'light':
        mode.value = ThemeMode.light;
        break;
      case 'dark':
        mode.value = ThemeMode.dark;
        break;
      default:
        mode.value = ThemeMode.system;
    }
  }

  static Future<void> set(ThemeMode m) async {
    mode.value = m;
    final p = await SharedPreferences.getInstance();
    await p.setString(
        'theme_mode',
        m == ThemeMode.light
            ? 'light'
            : m == ThemeMode.dark
                ? 'dark'
                : 'system');
  }

  /// system → light → dark → system …
  static void cycle() {
    set(mode.value == ThemeMode.system
        ? ThemeMode.light
        : mode.value == ThemeMode.light
            ? ThemeMode.dark
            : ThemeMode.system);
  }

  static IconData icon() => mode.value == ThemeMode.light
      ? Icons.light_mode
      : mode.value == ThemeMode.dark
          ? Icons.dark_mode
          : Icons.brightness_auto;

  static String label() => mode.value == ThemeMode.light
      ? 'Light'
      : mode.value == ThemeMode.dark
          ? 'Dark'
          : 'System';
}
