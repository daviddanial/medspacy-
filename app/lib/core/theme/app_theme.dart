import 'package:flutter/material.dart';

/// Wireframe palette: white background, light-blue navigation, pastel dashboard cards.
abstract final class AppColors {
  static const primary = Color(0xFF1E6FB8);
  static const navLightBlue = Color(0xFFDCEBFA);
  static const cardBookings = Color(0xFFE3F0FD); // light blue
  static const cardCompleted = Color(0xFFE5F5E7); // light green
  static const cardDaily = Color(0xFFFFF8D9); // light yellow
  static const cardMonthly = Color(0xFFEFE6FA); // light purple
  static const cardProfit = Color(0xFFFDE7E7); // light red

  // Completed-works colour code (always paired with a text label for accessibility).
  static const completedToday = Color(0xFFD32F2F); // RED
  static const completedYesterday = Color(0xFFF9A825); // YELLOW
  static const completedEarlier = Color(0xFF2E7D32); // GREEN

  static const signalLive = Color(0xFF2E7D32);
  static const signalStale = Color(0xFF9E9E9E);
  static const signalOffline = Color(0xFF616161);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: AppColors.primary, surface: Colors.white);
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: Colors.white,
    fontFamilyFallback: const ['NotoSansEthiopic'], // Amharic glyphs on every device
    appBarTheme: const AppBarTheme(backgroundColor: AppColors.navLightBlue, foregroundColor: Color(0xFF0D2B45), centerTitle: false),
    navigationBarTheme: const NavigationBarThemeData(backgroundColor: AppColors.navLightBlue, indicatorColor: Colors.white),
    cardTheme: CardThemeData(
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: const BorderSide(color: Color(0x14000000))),
      margin: EdgeInsets.zero,
    ),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(fontWeight: FontWeight.w700, letterSpacing: -0.5),
      titleMedium: TextStyle(fontWeight: FontWeight.w600),
    ),
  );
}
