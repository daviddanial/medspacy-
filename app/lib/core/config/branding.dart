import 'package:flutter/material.dart';

/// Company identity is NOT hardcoded in widgets. Replace the placeholders at build time
/// (or load from /settings once logged in) — the name and logo are left for the owner.
class Branding {
  const Branding({required this.companyName, required this.logoAsset, required this.markAsset});

  final String companyName;
  final String logoAsset;
  final String markAsset;

  static const placeholder = Branding(
    companyName: String.fromEnvironment('COMPANY_NAME', defaultValue: 'Bet Movers & Packers'),
    logoAsset: 'assets/branding/logo.webp',
    markAsset: 'assets/branding/logo_mark.webp',
  );

  Widget logo({double size = 40}) => Image.asset(
        logoAsset,
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Icon(Icons.local_shipping_rounded, size: size),
      );

  Widget mark({double size = 40}) => Image.asset(
        markAsset,
        width: size,
        height: size,
        fit: BoxFit.contain,
        errorBuilder: (_, __, ___) => Icon(Icons.local_shipping_rounded, size: size),
      );
}
