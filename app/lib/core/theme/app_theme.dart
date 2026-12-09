import 'dart:math' as math;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

/// Colours that carry MEANING. They are identical for every company and never come from the brand
/// (white-label rule 5): completed today/yesterday/earlier and GPS signal state.
abstract final class AppColors {
  static const completedToday = Color(0xFFD32F2F); // RED
  static const completedYesterday = Color(0xFFF9A825); // YELLOW
  static const completedEarlier = Color(0xFF2E7D32); // GREEN

  static const signalLive = Color(0xFF2E7D32);
  static const signalStale = Color(0xFF9E9E9E);
  static const signalOffline = Color(0xFF616161);
}

/// Fix 02 — the company's own colours (from its logo / social media). Five slots cover every
/// screen. Values come from the server brand profile (`palette`), with build-time defaults from
/// `--dart-define` (see `brands/<company>/brand.env`). No company colour is written in a widget.
class BrandPalette {
  const BrandPalette({required this.primary, required this.accent, required this.positive, required this.negative, required this.paper});

  /// Main identity colour: titles, icons, filled buttons, tab indicator.     (Bet: logo navy)
  final Color primary;
  /// Call-to-action / highlight colour: "New booking", attention chips.     (Bet: window orange)
  final Color accent;
  /// Good things: income, completed, profit.                                 (Bet: truck green)
  final Color positive;
  /// Money going out: expense, loss.                                         (Bet: figure red)
  final Color negative;
  /// Warm background behind the logo: app bar, page tint.                   (Bet: paper cream)
  final Color paper;

  static Color _hex(String s, Color fallback) {
    final m = RegExp(r'^#?([0-9A-Fa-f]{6})$').firstMatch(s.trim());
    return m == null ? fallback : Color(0xFF000000 | int.parse(m.group(1)!, radix: 16));
  }

  /// Neutral placeholder (no company chosen yet).
  static const neutral = BrandPalette(primary: Color(0xFF1E6FB8), accent: Color(0xFFF9A825), positive: Color(0xFF2E7D32), negative: Color(0xFFC62828), paper: Color(0xFFDCEBFA));

  /// Build-time defaults: --dart-define=BRAND_PRIMARY=#26405A ... (one APK per company).
  static BrandPalette fromEnvironment() => BrandPalette(
        primary: _hex(const String.fromEnvironment('BRAND_PRIMARY'), neutral.primary),
        accent: _hex(const String.fromEnvironment('BRAND_ACCENT'), neutral.accent),
        positive: _hex(const String.fromEnvironment('BRAND_POSITIVE'), neutral.positive),
        negative: _hex(const String.fromEnvironment('BRAND_NEGATIVE'), neutral.negative),
        paper: _hex(const String.fromEnvironment('BRAND_PAPER'), neutral.paper),
      );

  /// Runtime override from GET /public/brand → `palette` (owner can change colours without a new APK).
  BrandPalette mergeJson(Map<String, dynamic>? j) => j == null
      ? this
      : BrandPalette(
          primary: _hex('${j['primary'] ?? ''}', primary),
          accent: _hex('${j['accent'] ?? ''}', accent),
          positive: _hex('${j['positive'] ?? ''}', positive),
          negative: _hex('${j['negative'] ?? ''}', negative),
          paper: _hex('${j['paper'] ?? ''}', paper),
        );
}

double _channel(double c) => c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

/// WCAG relative luminance and contrast ratio.
double luminance(Color c) => 0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);
double contrast(Color a, Color b) {
  final la = luminance(a), lb = luminance(b);
  return ((la > lb ? la : lb) + 0.05) / ((la > lb ? lb : la) + 0.05);
}

/// White or near-black text, whichever is more readable on [bg].
Color readableOn(Color bg) => contrast(bg, Colors.white) >= contrast(bg, const Color(0xFF1A1A1A)) ? Colors.white : const Color(0xFF1A1A1A);

/// Darkens [c] until it reaches [target] contrast on [bg] (brand colours used as TEXT stay legible).
Color legibleOn(Color c, Color bg, {double target = 4.5}) {
  var out = c;
  for (var i = 0; i < 20 && contrast(out, bg) < target; i++) {
    out = Color.lerp(out, Colors.black, 0.08)!;
  }
  return out;
}

/// Brand-derived tokens available to every widget: `Theme.of(context).extension<BrandColors>()!`.
@immutable
class BrandColors extends ThemeExtension<BrandColors> {
  const BrandColors({
    required this.income, required this.onIncome, required this.expense, required this.onExpense,
    required this.cardBookings, required this.cardCompleted, required this.cardDaily, required this.cardMonthly, required this.cardProfit,
    required this.accent, required this.onAccent,
  });

  factory BrandColors.from(BrandPalette p, {Color surface = Colors.white}) {
    Color tint(Color c, double amount) => Color.lerp(surface, c, amount)!;
    return BrandColors(
      income: legibleOn(p.positive, surface), onIncome: readableOn(p.positive),
      expense: legibleOn(p.negative, surface), onExpense: readableOn(p.negative),
      // Dashboard cards: soft tints of the brand colours (same order/meaning as the wireframe).
      cardBookings: tint(p.primary, 0.10),
      cardCompleted: tint(p.positive, 0.12),
      cardDaily: tint(p.accent, 0.12),
      cardMonthly: tint(p.paper, 0.85),
      cardProfit: tint(p.negative, 0.10),
      accent: p.accent, onAccent: readableOn(p.accent),
    );
  }

  final Color income, onIncome, expense, onExpense;
  final Color cardBookings, cardCompleted, cardDaily, cardMonthly, cardProfit;
  final Color accent, onAccent;

  @override
  BrandColors copyWith() => this;

  @override
  BrandColors lerp(ThemeExtension<BrandColors>? other, double t) {
    if (other is! BrandColors) return this;
    Color l(Color a, Color b) => Color.lerp(a, b, t)!;
    return BrandColors(
      income: l(income, other.income), onIncome: l(onIncome, other.onIncome), expense: l(expense, other.expense), onExpense: l(onExpense, other.onExpense),
      cardBookings: l(cardBookings, other.cardBookings), cardCompleted: l(cardCompleted, other.cardCompleted), cardDaily: l(cardDaily, other.cardDaily),
      cardMonthly: l(cardMonthly, other.cardMonthly), cardProfit: l(cardProfit, other.cardProfit), accent: l(accent, other.accent), onAccent: l(onAccent, other.onAccent),
    );
  }
}

final _neutralBrandColors = BrandColors.from(BrandPalette.neutral);

extension BrandColorsX on BuildContext {
  /// Never null: screens shown outside the branded theme (dialogs in tests, previews) fall back to neutral.
  BrandColors get brand => Theme.of(this).extension<BrandColors>() ?? _neutralBrandColors;
}

ThemeData buildTheme([BrandPalette p = BrandPalette.neutral]) {
  final page = Color.lerp(p.paper, Colors.white, 0.65)!; // warm off-white page
  final scheme = ColorScheme.fromSeed(seedColor: p.primary, primary: p.primary, onPrimary: readableOn(p.primary), secondary: p.accent, onSecondary: readableOn(p.accent),
      tertiary: p.positive, error: p.negative, surface: Colors.white);
  final titleColor = legibleOn(p.primary, p.paper);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: page,
    // Fix 12: the web app uses the bundled Noto Sans (otherwise the browser downloads Roboto from
    // Google's font servers: slow or blocked on some Ethiopian networks). Phones keep their system font.
    fontFamily: kIsWeb ? 'NotoSans' : null,
    fontFamilyFallback: const ['NotoSansEthiopic'], // Amharic glyphs on every device
    extensions: [BrandColors.from(p)],
    appBarTheme: AppBarTheme(backgroundColor: p.paper, foregroundColor: titleColor, centerTitle: false, surfaceTintColor: Colors.transparent),
    tabBarTheme: TabBarThemeData(labelColor: titleColor, unselectedLabelColor: titleColor.withValues(alpha: 0.6), indicatorColor: p.accent, dividerColor: p.primary.withValues(alpha: 0.12)),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: p.paper, indicatorColor: Colors.white),
    // Default FABs (e.g. "New booking") use the brand accent; the ledger FAB overrides with income/expense.
    floatingActionButtonTheme: FloatingActionButtonThemeData(backgroundColor: p.accent, foregroundColor: readableOn(p.accent)),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? Color.lerp(Colors.white, p.primary, 0.14) : Colors.white),
        foregroundColor: WidgetStateProperty.resolveWith((s) => legibleOn(p.primary, Colors.white)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(backgroundColor: p.primary, foregroundColor: readableOn(p.primary))),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: Color.lerp(p.paper, p.primary, 0.12)!)),
      margin: EdgeInsets.zero,
    ),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.5),
      titleMedium: TextStyle(fontWeight: FontWeight.w600),
    ),
  );
}
