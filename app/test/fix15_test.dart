// Fix 15 — placing only the pin fills the address by itself (no typing, no search needed).
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/api/api_exception.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/locations/domain/picked_location.dart';
import 'package:moving_ops/features/locations/presentation/location_picker_screen.dart';

class PinGeo implements GeoRepository {
  PinGeo({this.label = 'Edna Mall, Cameroon Street, Bole, Addis Ababa, 1000, Ethiopia'});
  String? label; // null = no address known at the pin
  bool fail = false;
  final asked = <(double, double)>[];
  @override
  Future<GeoSearchResult?> reverse(double lat, double lng) async {
    asked.add((lat, lng));
    if (fail) throw const ServerFailure('Too many requests');
    return label == null ? null : GeoSearchResult(label: label!, lat: lat, lng: lng);
  }
  @override
  Future<List<GeoSearchResult>> search(String query, {double? nearLat, double? nearLng}) async =>
      [const GeoSearchResult(label: 'Bole Medhanialem, Bole, Addis Ababa, Ethiopia', lat: 8.995, lng: 38.79)];
  @override
  Future<GeoSearchResult> resolve(String text, {double? nearLat, double? nearLng}) async => const GeoSearchResult(label: 'From the map link', lat: 8.9955, lng: 38.7895);
}

PickedLocation? picked;

Widget host(PinGeo g, {PickedLocation? initial}) => ProviderScope(
      overrides: [geoRepositoryProvider.overrideWithValue(g)],
      child: MaterialApp(theme: buildTheme(), home: Builder(builder: (c) => Scaffold(body: Center(child: FilledButton(
        onPressed: () async => picked = await Navigator.of(c).push<PickedLocation>(MaterialPageRoute(builder: (_) => LocationPickerScreen(title: 'Pickup', initial: initial))),
        child: const Text('open'),
      ))))),
    );

Future<void> open(WidgetTester t, PinGeo g, {PickedLocation? initial}) async {
  t.view.physicalSize = const Size(1080, 2376);
  t.view.devicePixelRatio = 2.7;
  addTearDown(t.view.reset);
  picked = null;
  await t.pumpWidget(host(g, initial: initial));
  await t.tap(find.text('open'));
  await t.pumpAndSettle();
}

Future<void> dragMap(WidgetTester t) async {
  await t.drag(find.byType(FlutterMap), const Offset(-60, 40));
  await t.pump();
}

String addressText(WidgetTester t) => t.widget<TextField>(find.byKey(const Key('map-address'))).controller!.text;

void main() {
  test('short address: drops country and postcode, keeps three parts', () {
    expect(shortAddress('Edna Mall, Cameroon Street, Bole, Addis Ababa, 1000, Ethiopia'), 'Edna Mall, Cameroon Street, Bole');
    expect(shortAddress('Bole, Bole, Addis Ababa, Ethiopia'), 'Bole, Addis Ababa');
    expect(shortAddress('Ethiopia'), isNull);
    expect(shortAddress(null), isNull);
    expect(pinAddress(8.995704, 38.789601), 'Pin 8.99570, 38.78960');
  });

  testWidgets('move the map → about a second later the address is filled from the pin', (t) async {
    final g = PinGeo();
    await open(t, g);
    await dragMap(t);
    expect(addressText(t), isEmpty); // not while the map is still moving
    await t.pump(const Duration(milliseconds: 1000));
    await t.pump();
    expect(g.asked, hasLength(1));
    expect(addressText(t), 'Edna Mall, Cameroon Street, Bole');
    expect(find.text('Address filled from the pin — you can edit it'), findsOneWidget);
    // Confirm with nothing typed
    await t.tap(find.text('Confirm location'));
    await t.pumpAndSettle();
    expect(picked?.addressText, 'Edna Mall, Cameroon Street, Bole');
    expect(picked?.source, PinSource.mapPin);
  });

  testWidgets('what the user typed is never overwritten; moving the pin asks to check it', (t) async {
    final g = PinGeo();
    await open(t, g);
    await t.enterText(find.byKey(const Key('map-address')), 'Behind Edna Mall, blue gate');
    await dragMap(t);
    await t.pump(const Duration(seconds: 2));
    expect(g.asked, isEmpty);
    expect(addressText(t), 'Behind Edna Mall, blue gate');
    expect(find.text('The pin moved — check that the address still matches'), findsOneWidget);
    // clearing the box lets the pin fill it again
    await t.enterText(find.byKey(const Key('map-address')), '');
    await dragMap(t);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(addressText(t), 'Edna Mall, Cameroon Street, Bole');
  });

  testWidgets('no address known there → the pin itself is used, and Confirm works', (t) async {
    final g = PinGeo(label: null);
    await open(t, g);
    await dragMap(t);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(addressText(t), startsWith('Pin '));
    expect(find.textContaining('No street address is known here'), findsOneWidget);
    await t.tap(find.text('Confirm location'));
    await t.pumpAndSettle();
    expect(picked?.addressText, startsWith('Pin '));
  });

  testWidgets('lookup fails (no internet / limit) → the pin is used, nothing is blocked', (t) async {
    final g = PinGeo()..fail = true;
    await open(t, g);
    await dragMap(t);
    await t.pump(const Duration(seconds: 1));
    await t.pump();
    expect(addressText(t), startsWith('Pin '));
    expect(find.textContaining('could not be looked up'), findsOneWidget);
  });

  testWidgets('Confirm right after dropping the pin (lookup not back yet) still works', (t) async {
    await open(t, PinGeo());
    await dragMap(t);
    await t.tap(find.text('Confirm location'));
    await t.pumpAndSettle();
    expect(picked?.addressText, startsWith('Pin '));
  });

  testWidgets('pasted coordinates and "my location" also fill the address at once', (t) async {
    final g = PinGeo(label: 'Kazanchis, Kirkos, Addis Ababa, Ethiopia');
    await open(t, g);
    await t.enterText(find.byKey(const Key('map-search')), '9.0129, 38.7660');
    await t.pump();
    await t.pump();
    expect(g.asked.single.$1, closeTo(9.0129, 1e-6));
    expect(addressText(t), 'Kazanchis, Kirkos, Addis Ababa');
  });

  testWidgets('a search result names the address (no extra lookup)', (t) async {
    final g = PinGeo();
    await open(t, g);
    await t.enterText(find.byKey(const Key('map-search')), 'Bole Medhanialem');
    await t.pump(const Duration(milliseconds: 700));
    await t.pump();
    await t.tap(find.textContaining('Bole Medhanialem, Bole'));
    await t.pump();
    expect(addressText(t), 'Bole Medhanialem, Bole, Addis Ababa');
    expect(g.asked, isEmpty);
  });

  testWidgets('opening a saved place keeps its address', (t) async {
    final g = PinGeo();
    await open(t, g, initial: const PickedLocation(addressText: 'KAS Tower', lat: 8.9957, lng: 38.7896, source: PinSource.mapPin));
    expect(addressText(t), 'KAS Tower');
    await dragMap(t);
    await t.pump(const Duration(seconds: 2));
    expect(addressText(t), 'KAS Tower');
    expect(g.asked, isEmpty);
  });
}
