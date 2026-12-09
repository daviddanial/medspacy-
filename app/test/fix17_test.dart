// Fix 17 — motion and buttons: gentle effects that switch off with "reduce motion", buttons that
// press in and show progress, and slide-to-confirm for the driver's Accept / Start / Send.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/gps/location_tracking_service.dart';
import 'package:moving_ops/core/motion/motion.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/core/widgets/action_buttons.dart';
import 'package:moving_ops/features/authentication/domain/session.dart';
import 'package:moving_ops/features/driver_home/presentation/driver_home_screen.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_status.dart';
import 'package:moving_ops/features/moving_jobs/domain/moving_job.dart';
import 'package:moving_ops/l10n/app_localizations.dart';

import 'fix09_test.dart' show FakeAuth, FakeJobs, NoTasks, driverPerms, job, session;
import 'fix13_test.dart' show FakeOffers;
import 'slide_helper.dart';

class MockTracking extends Mock implements LocationTrackingService {}

/// Records the steps a driver sends.
class StepJobs extends FakeJobs {
  StepJobs(super.jobs);
  final steps = <(String, JobStatus)>[];
  @override
  Future<MovingJob> updateStatus(MovingJob job, JobStatus to, {double? lat, double? lng, String? note}) async {
    steps.add((job.number, to));
    return job;
  }
}

Widget _host(Widget child, {bool reduce = false, bool screenReader = false}) => MaterialApp(
      theme: buildTheme(),
      home: Builder(
        builder: (c) => MediaQuery(
          data: MediaQuery.of(c).copyWith(disableAnimations: reduce, accessibleNavigation: screenReader),
          child: Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: child))),
        ),
      ),
    );

void main() {
  group('motion', () {
    testWidgets('Appear fades up once; with "reduce motion" nothing moves', (t) async {
      await t.pumpWidget(_host(const Appear(child: Text('hello'))));
      expect(find.byType(Animate), findsOneWidget);
      await t.pumpAndSettle();
      expect(find.text('hello'), findsOneWidget);

      await t.pumpWidget(_host(const Appear(child: Text('calm')), reduce: true));
      expect(find.byType(Animate), findsNothing);
      expect(find.text('calm'), findsOneWidget);
    });

    testWidgets('skeletons shimmer while loading, and stand still with "reduce motion"', (t) async {
      await t.pumpWidget(_host(const SizedBox(width: 400, child: SkeletonList(rows: 2))));
      await t.pump(const Duration(milliseconds: 300));
      expect(find.byType(Animate), findsWidgets);
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      await t.pumpWidget(_host(const SizedBox(width: 400, child: SkeletonList(rows: 2)), reduce: true));
      expect(find.byType(Animate), findsNothing);
    });

    testWidgets('a short skeleton card (a row of chips) does not overflow', (t) async {
      await t.pumpWidget(_host(const SizedBox(width: 360, child: SkeletonCard(height: 48))));
      await t.pump(const Duration(milliseconds: 200));
      expect(t.takeException(), isNull);
    });
  });

  group('buttons', () {
    testWidgets('Pressable presses in under the finger; the tap still reaches the button', (t) async {
      var taps = 0;
      await t.pumpWidget(_host(Pressable(child: FilledButton(key: const Key('b'), onPressed: () => taps++, child: const Text('Save')))));
      final g = await t.startGesture(t.getCenter(find.byKey(const Key('b'))));
      await t.pumpAndSettle();
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, lessThan(1));
      await g.up();
      await t.pumpAndSettle();
      expect(t.widget<AnimatedScale>(find.byType(AnimatedScale)).scale, 1);
      expect(taps, 1);
    });

    testWidgets('BusyIcon: icon → spinner while saving → check when done', (t) async {
      Widget icon(bool busy, {bool done = false}) => _host(BusyIcon(busy: busy, done: done, icon: const Icon(Icons.south_west)));
      await t.pumpWidget(icon(false));
      expect(find.byIcon(Icons.south_west), findsOneWidget);
      await t.pumpWidget(icon(true));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      await t.pumpWidget(icon(false, done: true));
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    });

  });

  group('slide to confirm', () {
    testWidgets('a tap only nudges; a full slide confirms once and shows a check', (t) async {
      var calls = 0;
      await t.pumpWidget(_host(SizedBox(
        width: 340,
        child: SlideToConfirm(key: const Key('s'), label: 'Accept', onConfirm: () async {
          calls++;
          return true;
        }),
      )));
      await t.tap(find.byKey(const Key('s')));
      await t.pumpAndSettle();
      expect(calls, 0);
      await slideToConfirm(t, find.byKey(const Key('s')), settle: false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(calls, 1);
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);
      await t.pump(const Duration(seconds: 2)); // slides back
      await t.pumpAndSettle();
    });

    testWidgets('a failure shows a cross and slides back, ready to try again', (t) async {
      var calls = 0;
      await t.pumpWidget(_host(SizedBox(
        width: 340,
        child: SlideToConfirm(key: const Key('s'), label: 'Accept', onConfirm: () async {
          calls++;
          return false;
        }),
      )));
      await slideToConfirm(t, find.byKey(const Key('s')), settle: false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      await slideToConfirm(t, find.byKey(const Key('s')));
      expect(calls, 2);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
    });

    testWidgets('disabled: sliding does nothing', (t) async {
      var calls = 0;
      await t.pumpWidget(_host(SizedBox(width: 340, child: SlideToConfirm(key: const Key('s'), label: 'Send', enabled: false, onConfirm: () async => ++calls > 0))));
      await slideToConfirm(t, find.byKey(const Key('s')));
      expect(calls, 0);
    });

    testWidgets('screen reader on: a normal button that reads "Accept" and confirms on double-tap', (t) async {
      final h = t.ensureSemantics();
      var calls = 0;
      await t.pumpWidget(_host(SizedBox(width: 340, child: SlideToConfirm(key: const Key('s'), label: 'Accept', onConfirm: () async => ++calls > 0)), screenReader: true));
      expect(find.descendant(of: find.byKey(const Key('s')), matching: find.byType(FilledButton)), findsOneWidget);
      await t.tap(find.byKey(const Key('s')));
      await t.pumpAndSettle();
      expect(calls, 1);
      h.dispose();
    });

    testWidgets('the slider itself reads "Slide to accept, button" and the double-tap action confirms', (t) async {
      final h = t.ensureSemantics();
      var calls = 0;
      await t.pumpWidget(_host(SizedBox(width: 340, child: SlideToConfirm(key: const Key('s'), label: 'Accept', onConfirm: () async => ++calls > 0))));
      final node = t.getSemantics(find.byKey(const Key('s')));
      expect(node.label, 'Slide to accept');
      expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      t.semantics.tap(find.semantics.byLabel('Slide to accept'));
      await t.pump();
      await t.pump(const Duration(milliseconds: 400));
      expect(calls, 1);
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      h.dispose();
    });
  });

  group('driver: Start job is a slide', () {
    testWidgets('slide → the location notice; Cancel → nothing sent and the slider goes back', (t) async {
      t.view.physicalSize = const Size(1080, 3400);
      t.view.devicePixelRatio = 2.7;
      addTearDown(t.view.reset);
      final jobs = StepJobs([job('JOB-000007', JobStatus.confirmed), job('JOB-000008', JobStatus.loading)]);
      await t.pumpWidget(ProviderScope(
        overrides: [
          jobRepositoryProvider.overrideWithValue(jobs),
          authRepositoryProvider.overrideWithValue(FakeAuth()),
          pendingSyncCountProvider.overrideWith((_) => Stream.value(0)),
          taskLogRepositoryProvider.overrideWithValue(NoTasks()),
          driverOfferRepositoryProvider.overrideWithValue(FakeOffers([])),
          locationTrackingProvider.overrideWithValue(MockTracking()),
          sessionProvider.overrideWith((_) => session(AppRole.driver, driverPerms)),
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
      expect(find.byType(SlideToConfirm), findsOneWidget); // Start job only; the next steps stay buttons
      expect(t.widget(find.byKey(const Key('next-JOB-000008'))), isA<FilledButton>());

      await t.tap(find.byKey(const Key('next-JOB-000007'))); // a tap does not start a job
      await t.pumpAndSettle();
      expect(find.byKey(const Key('share-ok')), findsNothing);

      await slideToConfirm(t, find.byKey(const Key('next-JOB-000007')), settle: false);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500)); // the knob spins while the notice is open
      expect(find.byKey(const Key('share-ok')), findsOneWidget); // the notice, as before
      await t.tap(find.text('Cancel'));
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(jobs.steps, isEmpty);
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget); // back at the start

      // the next ordinary step is still one tap, with a spinner while it is sent
      await t.tap(find.byKey(const Key('next-JOB-000008')));
      await t.pumpAndSettle();
      expect(jobs.steps, [('JOB-000008', JobStatus.loading.nextFieldStep!)]);
    });
  });

}
