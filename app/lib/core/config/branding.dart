import 'package:flutter/material.dart';

/// Company identity is NOT hardcoded in widgets. Replace the placeholders at build time
/// (or load from /settings once logged in) — the name and logo are left for the owner.
class Branding {
  const Branding({required this.companyName, required this.logoAsset});

  final String companyName;
  final String logoAsset;

  static const placeholder = Branding(
    companyName: String.fromEnvironment('COMPANY_NAME', defaultValue: '{{COMPANY_NAME}}'),
    logoAsset: 'assets/branding/logo.png', // {{COMPANY_LOGO}} — drop the real PNG here (512×512)
  );

  Widget logo({double size = 40}) => Image.asset(
        logoAsset,
        width: size,
        height: size,
        errorBuilder: (_, __, ___) => Icon(Icons.local_shipping_rounded, size: size),
      );
}
