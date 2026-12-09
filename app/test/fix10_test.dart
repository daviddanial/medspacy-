import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:moving_ops/core/geo/map_tiles.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/authentication/domain/session.dart';
import 'package:moving_ops/features/driver_home/domain/route_plan.dart';
import 'package:moving_ops/features/driver_home/presentation/job_map_screen.dart';
import 'package:moving_ops/features/gps_tracking/presentation/share_live_sheet.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_status.dart';
import 'package:moving_ops/features/moving_jobs/domain/moving_job.dart';

import 'fix08_test.dart' show FakeShares;
import 'fix09_test.dart' show FakeJobs, driverPerms, session;

const pickup = LatLng(8.9955, 38.7895), dest = LatLng(9.0300, 38.7400), here = LatLng(9.0000, 38.7500);
MovingJob job(JobStatus s) => MovingJob(
      id: 'j7', number: 'JOB-000007', customerName: 'Pinned Test', customerPhone: '+251911223344', scheduledStart: DateTime.utc(2026, 11, 23, 6),
      pickup: Place(address: 'Bole, near Edna Mall', lat: pickup.latitude, lng: pickup.longitude, floor: 3),
      destination: Place(address: 'CMC, Woreda 03', lat: dest.latitude, lng: dest.longitude), status: s, crew: const [],
      vehicleId: 'v1', vehicleLabel: 'AA-3-12345 · Isuzu FSR 1',
    );

/// 1×1 transparent PNG for every tile (tests have no internet).
class BlankTiles extends TileProvider {
  static final _png = MemoryImage(base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII='));
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) => _png;
}

class FakeRoutes implements RouteRepository {
  final asked = <List<LatLng>>[];
  @override
  Future<RoadRoute> route(List<LatLng> points) async {
    asked.add(points);
    return RoadRoute(distanceM: 5230, durationS: 611, points: points, exact: true);
  }
}

void main() {
  test('stop 1 until "Arrived at pickup", then stop 2, then none', () {
    expect([JobStatus.confirmed, JobStatus.assigned, JobStatus.teamEnRoute].map(nextStopNumber), [1, 1, 1]);
    expect([JobStatus.arrivedAtPickup, JobStatus.loading, JobStatus.inTransit].map(nextStopNumber), [2, 2, 2]);
    expect([JobStatus.arrivedAtDestination, JobStatus.unloading, JobStatus.completed].map(nextStopNumber), [null, null, null]);
  });
  test('Google Maps directions: to stop 2 through stop 1', () {
    final u = googleDirections(to: dest, via: pickup);
    expect(u.host, 'www.google.com');
    expect(u.queryParameters, {'api': '1', 'destination': '9.03,38.74', 'waypoints': '8.9955,38.7895', 'travelmode': 'driving'});
  });
  test('route summary says "about" when it is only an estimate', () {
    expect(const RoadRoute(distanceM: 5230, durationS: 611, points: [], exact: true).summary(), '5.2 km · 11 min');
    expect(const RoadRoute(distanceM: 800, durationS: 4000, points: [], exact: false).summary(), 'about 800 m · 1 h 7 min');
  });

  group('driver route map', () {
    Widget host(JobStatus s, FakeRoutes routes, List<Uri> opened) => ProviderScope(
          overrides: [
            jobRepositoryProvider.overrideWithValue(FakeJobs([job(s)])),
            routeRepositoryProvider.overrideWithValue(routes),
            mapTileProviderProvider.overrideWithValue(BlankTiles()),
            driverPositionProvider.overrideWith((_) => Stream.value((point: here, heading: 45.0, accuracyM: 8.0))),
            sessionProvider.overrideWith((_) => session(AppRole.driver, driverPerms)),
          ],
          child: MaterialApp(theme: buildTheme(), home: JobMapScreen(job: job(s), launch: (u) async { opened.add(u); return true; })),
        );
    Future<void> settle(WidgetTester t) async {
      for (var i = 0; i < 6; i++) {
        await t.pump(const Duration(milliseconds: 400)); // the truck pulses forever: no pumpAndSettle
      }
    }

    testWidgets('heading to stop 1: route, distance, Navigate passes stop 1 on the way to stop 2, Start job', (t) async {
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
      final routes = FakeRoutes(), opened = <Uri>[];
      await t.pumpWidget(host(JobStatus.confirmed, routes, opened));
      await settle(t);
      expect(find.text('Stop 1 of 2 · Pickup'), findsOneWidget);
      expect(find.text('Bole, near Edna Mall'), findsOneWidget);
      expect(find.text('Floor 3 · no lift'), findsOneWidget);
      expect(find.text('5.2 km · 11 min'), findsOneWidget);
      expect(routes.asked, containsAll([[pickup, dest], [here, pickup]])); // whole trip + the road to stop 1
      expect(find.byKey(const Key('stop-1')), findsWidgets);
      expect(find.byKey(const Key('stop-2')), findsOneWidget);
      expect(find.byKey(const Key('my-truck')), findsOneWidget);
      await t.tap(find.byKey(const Key('navigate')));
      await t.pump();
      expect(opened.single.queryParameters['waypoints'], '8.9955,38.7895');
      expect(find.text('Start job'), findsOneWidget);
    });

    testWidgets('after pickup: heading to stop 2, "Arrived at stop 2"', (t) async {
      t.view.physicalSize = const Size(1080, 2340);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
      await t.pumpWidget(host(JobStatus.inTransit, FakeRoutes(), []));
      await settle(t);
      expect(find.text('Stop 2 of 2 · Destination'), findsOneWidget);
      expect(find.text('Arrived at stop 2'), findsOneWidget);
    });
  });

  testWidgets('share sheet: "Open map" shows the live page in the app', (t) async {
    final opened = <Uri>[];
    await t.pumpWidget(ProviderScope(
      overrides: [liveShareRepositoryProvider.overrideWithValue(FakeShares())],
      child: MaterialApp(theme: buildTheme(), home: Scaffold(body: ShareLiveSheet(vehicleId: 'v1', title: 'AA-3-12345', launch: (u) async { opened.add(u); return true; }))),
    ));
    await t.tap(find.byKey(const Key('create-share')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('share-open')));
    await t.pumpAndSettle();
    expect(opened.single.path, startsWith('/t/'));
  });
}
