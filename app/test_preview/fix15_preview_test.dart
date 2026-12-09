// Fix 15 previews (real fonts, Bet palette).
//   flutter test test_preview/fix15_preview_test.dart --update-goldens
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:moving_ops/features/locations/presentation/location_picker_screen.dart';
import '../test/fix15_test.dart' show PinGeo;
import 'package:moving_ops/l10n/app_localizations.dart';

const bet = BrandPalette(primary: Color(0xFF26405A), accent: Color(0xFFEB5529), positive: Color(0xFF236A5B), negative: Color(0xFFD03A2A), paper: Color(0xFFF0E7DD));

Future<void> _font(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final p in paths) {
    if (File(p).existsSync()) loader.addFont(Future.value(ByteData.sublistView(File(p).readAsBytesSync())));
  }
  await loader.load();
}

Widget _app(Widget home, List<Override> overrides) {
  final theme = buildTheme(bet);
  return ProviderScope(
    overrides: overrides,
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'NotoSans'), primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'NotoSans')),
      locale: const Locale('en'),
      supportedLocales: const [Locale('en'), Locale('am')],
      localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      home: home,
    ),
  );
}

void main() {
  setUpAll(() async {
    await _font('NotoSans', ['assets/fonts/NotoSans-Regular.ttf', 'assets/fonts/NotoSans-Bold.ttf']);
    await _font('NotoSansEthiopic', ['assets/fonts/NotoSansEthiopic-Regular.ttf', 'assets/fonts/NotoSansEthiopic-Bold.ttf']);
    final root = Platform.environment['FLUTTER_ROOT'] ?? '';
    await _font('MaterialIcons', ['$root/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
  });

  testWidgets('pin only: the address is filled from the pin', (t) async {
    t.view.physicalSize = const Size(400 * 2.6, 860 * 2.6);
    t.view.devicePixelRatio = 2.6;
    addTearDown(t.view.reset);
    await t.pumpWidget(_app(const LocationPickerScreen(title: 'Pickup'), [geoRepositoryProvider.overrideWithValue(PinGeo())]));
    await t.pump();
    await t.drag(find.byType(FlutterMap), const Offset(-60, 40));
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400)); // the label floats up
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('goldens/fix15_pin_address.png'));
  });
}
