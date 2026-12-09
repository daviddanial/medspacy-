// Fix 11 — one phone, driver then admin: the truck stays live after the driver logs out; queued
// items are sent only by the user who saved them; the dashboard says why a job has no GPS.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/gps/location_tracking_service.dart';
import 'package:moving_ops/core/gps/tracking_store.dart';
import 'package:moving_ops/core/offline/outbox.dart';
import 'package:moving_ops/core/offline/sync_service.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/authentication/domain/session.dart';
import 'package:moving_ops/features/dashboard/domain/dashboard_summary.dart';
import 'package:moving_ops/features/dashboard/presentation/dashboard_screen.dart';
import 'package:moving_ops/features/driver_home/presentation/driver_home_screen.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_status.dart';
import 'package:moving_ops/l10n/app_localizations.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fix09_test.dart' show FakeAuth, FakeJobs, NoTasks, driverPerms, job, session;

const driver = (id: 'u-driver', name: 'Driver Demo');
const admin = (id: 'u-admin', name: 'Admin');

/// A fresh outbox database for each test (a real SQLite file in a temp folder).
Future<Outbox> memOutbox() async {
  sqfliteFfiInit();
  final dir = await Directory.systemTemp.createTemp('outbox');
  addTearDown(() => dir.delete(recursive: true));
  return Outbox.open(factory: databaseFactoryFfiNoIsolate, path: '${dir.path}/outbox.db');
}

class FakeTransport implements SyncTransport {
  final pushed = <List<OutboxOp>>[];
  final gps = <(String, String)>[]; // (operationId, token)
  String gpsAnswer = 'APPLIED';
  @override
  Future<List<({String operationId, String status, String? message})>> push(List<OutboxOp> ops) async {
    pushed.add(ops);
    return [for (final o in ops) (operationId: o.id, status: 'APPLIED', message: null)];
  }

  @override
  Future<String> pushGps(OutboxOp op, String uploadToken) async {
    gps.add((op.id, uploadToken));
    return gpsAnswer;
  }
}

/// Tracking without the GPS plugin: records stop() calls.
class FakeTracking extends LocationTrackingService {
  FakeTracking(super.outbox, super.store);
  int stops = 0;
  @override
  Future<void> stop() async => stops++;
}

void main() {
  group('outbox: each item belongs to the user who saved it', () {
    test('the admin never sends the driver\'s job step; the driver does', () async {
      final o = await memOutbox();
      o.owner = driver;
      await o.enqueue('JOB_STATUS', {'toStatus': 'ARRIVED_AT_PICKUP'}, jobId: 'j7');
      await o.enqueue('GPS_BATCH', {'points': []}, sessionId: 's1', viaToken: true);
      o.owner = admin;
      expect(await o.pendingFor(admin.id), isEmpty);
      final mine = await o.pendingFor(driver.id);
      expect(mine.map((x) => x.type), ['JOB_STATUS']);
      expect(mine.single.toSyncJson()['userId'], driver.id); // the server refuses it under another login too
      expect((await o.pendingGps()).single.sessionId, 's1');
    });

    test('an outbox from the previous app version is upgraded; its old rows go with the next login, as before', () async {
      sqfliteFfiInit();
      final dir = await Directory.systemTemp.createTemp('outbox');
      final path = '${dir.path}/outbox.db';
      final v1 = await databaseFactoryFfiNoIsolate.openDatabase(path, options: OpenDatabaseOptions(version: 1, onCreate: (db, _) async {
        await db.execute("CREATE TABLE outbox (id TEXT PRIMARY KEY, type TEXT NOT NULL, job_id TEXT, session_id TEXT, payload TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'pending', attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT, created_at TEXT NOT NULL)");
        await db.insert('outbox', {'id': 'old-1', 'type': 'EXPENSE', 'payload': '{}', 'created_at': '2026-11-23T10:00:00Z'});
      }));
      await v1.close();
      final o = await Outbox.open(factory: databaseFactoryFfiNoIsolate, path: path);
      expect((await o.pendingFor(admin.id)).single.id, 'old-1');
      await dir.delete(recursive: true);
    });
  });

  group('sync', () {
    test('logged out: the truck location is still sent, with the GPS session token; nothing else', () async {
      final o = await memOutbox();
      o.owner = driver;
      await o.enqueue('EXPENSE', {'amount': '2500'});
      await o.enqueue('GPS_BATCH', {'points': [{}]}, sessionId: 's1', viaToken: true);
      o.owner = null; // the driver logged out
      final tr = FakeTransport();
      await SyncService(o, tr, tokenFor: (sid) async => sid == 's1' ? 'tok-s1' : null).flush();
      expect(tr.gps.single.$2, 'tok-s1');
      expect(tr.pushed, isEmpty);
      expect(await o.pendingGps(), isEmpty);
      expect((await o.pending()).single.type, 'EXPENSE'); // waits for the driver
      o.owner = admin; // the admin logs in on the same phone
      await SyncService(o, tr).flush();
      expect(tr.pushed, isEmpty); // still not sent as the admin
      o.owner = driver;
      await SyncService(o, tr).flush();
      expect(tr.pushed.single.single.type, 'EXPENSE');
    });

    test('the server says sharing ended (job finished elsewhere) → points dropped, sharing stops on the phone', () async {
      final o = await memOutbox();
      await o.enqueue('GPS_BATCH', {'points': [{}]}, sessionId: 's1', viaToken: true);
      await o.enqueue('GPS_BATCH', {'points': [{}]}, sessionId: 's1', viaToken: true);
      final tr = FakeTransport()..gpsAnswer = 'ENDED';
      final ended = <String>[];
      await SyncService(o, tr, tokenFor: (_) async => 'tok', onSharingEnded: (s) async => ended.add(s)).flush();
      expect(ended, ['s1']);
      expect(tr.gps, hasLength(1)); // the second batch is not even tried
      expect(await o.pending(), isEmpty);
    });
  });

  group('driver phone', () {
    late FakeAuth auth;
    late FakeTracking tracking;
    Future<void> pump(WidgetTester t, {ActiveTracking? sharing}) async {
      t.view.physicalSize = const Size(1080, 4000);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
      auth = FakeAuth();
      tracking = FakeTracking(await t.runAsync(memOutbox) as Outbox, MemoryTrackingStore());
      await t.pumpWidget(ProviderScope(
        overrides: [
          jobRepositoryProvider.overrideWithValue(FakeJobs([job('JOB-000007', JobStatus.arrivedAtPickup)])),
          authRepositoryProvider.overrideWithValue(auth),
          pendingSyncCountProvider.overrideWith((_) => Stream.value(0)),
          taskLogRepositoryProvider.overrideWithValue(NoTasks()),
          sessionProvider.overrideWith((_) => session(AppRole.driver, driverPerms)),
          locationTrackingProvider.overrideWithValue(tracking),
          activeTrackingProvider.overrideWith((_) => Stream.value(sharing)),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          locale: const Locale('en'),
          supportedLocales: const [Locale('en'), Locale('am')],
          localizationsDelegates: const [AppLocalizations.delegate, GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
          home: const DriverHomeScreen(),
        ),
      ));
      await t.pumpAndSettle();
    }

    const shared = (sessionId: 's1', jobId: 'id-JOB-000007', jobNumber: 'JOB-000007', running: true);

    testWidgets('a started job that is NOT shared says so and offers "Share location"', (t) async {
      await pump(t);
      expect(find.byKey(const Key('sharing-off-JOB-000007')), findsOneWidget);
      expect(find.byKey(const Key('share-location-JOB-000007')), findsOneWidget);
    });

    testWidgets('shared → "Location shared with the office"', (t) async {
      await pump(t, sharing: shared);
      expect(find.byKey(const Key('sharing-on-JOB-000007')), findsOneWidget);
      expect(find.byKey(const Key('sharing-off-JOB-000007')), findsNothing);
    });

    testWidgets('log out keeps sharing by default (the office still sees the truck)', (t) async {
      await pump(t, sharing: shared);
      await t.tap(find.byKey(const Key('account-menu')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('logout')));
      await t.pumpAndSettle();
      expect(find.text('Keep sharing the truck location until JOB-000007 is finished'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-logout')));
      await t.pumpAndSettle();
      expect(tracking.stops, 0);
      expect(auth.logouts, 1);
    });

    testWidgets('…or the driver turns it off when logging out', (t) async {
      await pump(t, sharing: shared);
      await t.tap(find.byKey(const Key('account-menu')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('logout')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('keep-sharing')));
      await t.pumpAndSettle();
      expect(find.textContaining('Running without GPS'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-logout')));
      await t.pumpAndSettle();
      expect(tracking.stops, 1);
      expect(auth.logouts, 1);
    });
  });

  testWidgets('dashboard: "Running without GPS" explains each job', (t) async {
    t.view.physicalSize = const Size(1080, 2400);
    t.view.devicePixelRatio = 2.7;
    addTearDown(t.view.reset);
    const jobs = [
      GpsProblem(jobId: 'a', number: 'JOB-000007', customer: 'Pinned Test', reason: 'STOPPED', stopReason: 'DRIVER_STOPPED', driver: 'Driver Demo', vehicle: 'AA-3-12345 · Isuzu FSR 1'),
      GpsProblem(jobId: 'b', number: 'JOB-000009', customer: 'Hana', reason: 'NO_TRUCK', driver: 'Kebede'),
      GpsProblem(jobId: 'c', number: 'JOB-000010', customer: 'Sara', reason: 'NO_RECENT_POSITION', minutesSincePosition: 25, driver: 'Abel', vehicle: 'AA-3-777 · FSR 2'),
    ];
    await t.pumpWidget(MaterialApp(theme: buildTheme(), home: Builder(builder: (c) => Scaffold(body: Center(child: TextButton(onPressed: () => showGpsProblems(c, jobs), child: const Text('open')))))));
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    expect(find.text('Running without GPS (3)'), findsOneWidget);
    expect(find.textContaining('The driver turned sharing off'), findsOneWidget);
    expect(find.textContaining('No truck is chosen'), findsOneWidget);
    expect(find.textContaining('Last position 25 min ago'), findsOneWidget);
    expect(find.text('Driver Demo · AA-3-12345 · Isuzu FSR 1'), findsOneWidget);
  });
}
