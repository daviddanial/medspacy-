// Fix 18 — one way to confirm, show loading, say "done" and say "failed".
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/api/api_exception.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/core/feedback/feedback.dart';
import 'package:moving_ops/features/completion/domain/completion.dart';
import 'package:moving_ops/features/completion/presentation/confirm_completion_screen.dart';

/// A screen with one button that runs [onTap] with the button's context.
Widget host(void Function(BuildContext) onTap, {Size size = const Size(400, 800)}) => MediaQuery(
      data: MediaQueryData(size: size),
      child: MaterialApp(
        home: Scaffold(body: Builder(builder: (c) => Center(child: TextButton(key: const Key('go'), onPressed: () => onTap(c), child: const Text('Go'))))),
      ),
    );

SnackBar bar(WidgetTester t) => t.widget<SnackBar>(find.byType(SnackBar));

class RejectRepo implements CompletionRepository {
  RejectRepo({this.fail});
  final AppFailure? fail;
  final rejected = <String>[];
  @override
  Future<void> reject(String jobId, String reason) async {
    if (fail != null) throw fail!;
    rejected.add('$jobId:$reason');
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const item = PendingCompletion(jobId: 'j1', jobNumber: 'JOB-000021', customerName: 'Abebe', customerPhone: '0911000000', pinLat: 9.0, pinLng: 38.7, flags: []);

Widget rejectHost(RejectRepo repo) => ProviderScope(
      overrides: [completionRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(child: TextButton(key: const Key('open'), onPressed: () => Navigator.of(c).push(MaterialPageRoute<bool>(builder: (_) => const ConfirmCompletionScreen(item: item))), child: const Text('Open'))),
          ),
        ),
      ),
    );

void main() {
  group('A — messages: success, error, warning, info', () {
    testWidgets('success is green, short and has no close button', (t) async {
      await t.pumpWidget(host((c) => c.feedback.showSuccess('APT-000019 deleted')));
      await t.tap(find.byKey(const Key('go')));
      await t.pump();
      expect(find.byKey(const Key('feedback-success')), findsOneWidget);
      expect(find.text('APT-000019 deleted'), findsOneWidget);
      expect(bar(t).backgroundColor, Tone.success.color);
      expect(bar(t).showCloseIcon, isFalse);
      expect(bar(t).duration, const Duration(seconds: 3));
      expect(t.widget<Icon>(find.byIcon(Tone.success.icon)).semanticLabel, 'Done'); // read before the message
    });

    testWidgets('error is red, stays longer, can be closed and never shows internals', (t) async {
      await t.pumpWidget(host((c) => c.feedback.showError(StateError("Instance of 'FIa': DioException 404"))));
      await t.tap(find.byKey(const Key('go')));
      await t.pump();
      expect(find.byKey(const Key('feedback-error')), findsOneWidget);
      expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
      expect(find.textContaining('Instance of'), findsNothing);
      expect(bar(t).backgroundColor, Tone.error.color);
      expect(bar(t).showCloseIcon, isTrue);
      expect(bar(t).duration, greaterThan(const Duration(seconds: 5)));
    });

    testWidgets('an AppFailure shows its own plain sentence; a String is shown as it is', (t) async {
      await t.pumpWidget(host((c) => c.feedback.showError(const NetworkFailure())));
      await t.tap(find.byKey(const Key('go')));
      await t.pump();
      expect(find.text(const NetworkFailure().message), findsOneWidget);
    });

    testWidgets('the newest message replaces the old one at once (no queue)', (t) async {
      var n = 0;
      await t.pumpWidget(host((c) => n++ == 0 ? c.feedback.showSuccess('Saved') : c.feedback.showError('Could not send')));
      await t.tap(find.byKey(const Key('go')));
      await t.pump();
      await t.tap(find.byKey(const Key('go')));
      await t.pump();
      expect(find.text('Saved'), findsNothing);
      expect(find.text('Could not send'), findsOneWidget);
    });

    testWidgets('on a computer the message is a 480 px card, on a phone it is full width', (t) async {
      t.view.physicalSize = const Size(1400, 900);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => TextButton(key: const Key('go'), onPressed: () => c.feedback.showInfo('Nothing was changed'), child: const Text('Go'))))));
      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
      expect(bar(t).width, 480);

      t.view.physicalSize = const Size(390, 844);
      await t.pumpWidget(MaterialApp(home: Scaffold(body: Builder(builder: (c) => TextButton(key: const Key('go'), onPressed: () => c.feedback.showWarning('Could not open the app'), child: const Text('Go'))))));
      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
      expect(bar(t).width, isNull);
      expect(bar(t).backgroundColor, Tone.warning.color);
    });

    test('white text has at least 4.5:1 contrast on every tone', () {
      double lum(Color c) => c.computeLuminance();
      for (final tone in Tone.values) {
        final ratio = (lum(Colors.white) + 0.05) / (lum(tone.color) + 0.05);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: tone.name);
      }
    });
  });

  group('B — confirmation', () {
    testWidgets('true only when the confirm button is pressed', (t) async {
      final answers = <bool>[];
      await t.pumpWidget(host((c) async => answers.add(await confirmAction(c, title: 'Give APT-1 back?', message: 'It will be offered again.', confirmLabel: 'Give back', cancelLabel: 'Keep it'))));

      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('confirm-dialog')), findsOneWidget);
      expect(find.text('Keep it'), findsOneWidget);
      await t.tap(find.byKey(const Key('confirm-ok')));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('confirm-cancel')));
      await t.pumpAndSettle();

      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
      await t.tapAt(const Offset(5, 5)); // outside the dialog
      await t.pumpAndSettle();

      expect(answers, [true, false, false]);
    });

    testWidgets('a dangerous action has a red button and a red badge; the label names the action', (t) async {
      await t.pumpWidget(host((c) => confirmAction(c, title: 'Delete APT-1?', message: 'This cannot be undone.', confirmLabel: 'Delete', kind: ConfirmKind.danger, confirmKey: const Key('delete-ok'))));
      await t.tap(find.byKey(const Key('go')));
      await t.pumpAndSettle();
      final ctx = t.element(find.byKey(const Key('confirm-dialog')));
      final red = Theme.of(ctx).colorScheme.error;
      final button = t.widget<FilledButton>(find.byKey(const Key('delete-ok')));
      expect(button.style!.backgroundColor!.resolve({}), red);
      expect(t.widget<FeedbackBadge>(find.byType(FeedbackBadge)).color, red);
      expect(find.descendant(of: find.byKey(const Key('delete-ok')), matching: find.text('Delete')), findsOneWidget);
    });

    testWidgets('canConfirm keeps the button off until the input is valid', (t) async {
      await t.pumpWidget(MaterialApp(home: Scaffold(body: ConfirmDialog(title: 'Delete?', body: const Text('Why?'), confirmLabel: 'Delete', canConfirm: false))));
      expect(t.widget<FilledButton>(find.byKey(const Key('confirm-ok'))).onPressed, isNull);
    });
  });

  group('C — loading after a dialog closed (withProgress)', () {
    testWidgets('a fast answer shows no box (no flash)', (t) async {
      await t.pumpWidget(host((c) => withProgress(c, 'Deleting…', () async => 1)));
      await t.tap(find.byKey(const Key('go')));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('progress-dialog')), findsNothing);
    });

    testWidgets('a slow answer shows "Deleting…" until it is done, and the box cannot be closed', (t) async {
      final work = Completer<void>();
      await t.pumpWidget(host((c) => withProgress(c, 'Deleting APT-000019…', () => work.future)));
      await t.tap(find.byKey(const Key('go')));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('progress-dialog')), findsNothing);
      await t.pump(const Duration(milliseconds: 200));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('progress-dialog')), findsOneWidget);
      expect(find.text('Deleting APT-000019…'), findsOneWidget);

      await t.tapAt(const Offset(5, 5)); // the barrier does not close it
      await t.pump();
      expect(find.byKey(const Key('progress-dialog')), findsOneWidget);

      work.complete();
      await t.pumpAndSettle();
      expect(find.byKey(const Key('progress-dialog')), findsNothing);
    });

    testWidgets('a failure closes the box and reaches the caller', (t) async {
      Object? caught;
      final work = Completer<void>();
      await t.pumpWidget(host((c) async {
        try {
          await withProgress(c, 'Sending…', () => work.future);
        } catch (e) {
          caught = e;
        }
      }));
      await t.tap(find.byKey(const Key('go')));
      await t.pump(const Duration(milliseconds: 400));
      await t.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const Key('progress-dialog')), findsOneWidget);
      work.completeError(const NetworkFailure());
      await t.pumpAndSettle();
      expect(find.byKey(const Key('progress-dialog')), findsNothing);
      expect(caught, isA<NetworkFailure>());
    });
  });

  group('D — sending a completion back to the driver', () {
    Future<void> openReject(WidgetTester t) async {
      await t.tap(find.byKey(const Key('open')));
      await t.pumpAndSettle();
      final reject = find.widgetWithText(OutlinedButton, 'Reject');
      await t.scrollUntilVisible(reject, 200, scrollable: find.byType(Scrollable).first);
      await t.tap(reject);
      await t.pumpAndSettle();
    }

    testWidgets('"Reject" stays off until the reason has 5 letters, then it is sent and confirmed', (t) async {
      t.view.physicalSize = const Size(800, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final repo = RejectRepo();
      await t.pumpWidget(rejectHost(repo));
      await openReject(t);
      expect(t.widget<FilledButton>(find.byKey(const Key('reject-ok'))).onPressed, isNull);
      await t.enterText(find.byKey(const Key('reject-reason')), 'No');
      await t.pump();
      expect(t.widget<FilledButton>(find.byKey(const Key('reject-ok'))).onPressed, isNull);
      await t.enterText(find.byKey(const Key('reject-reason')), 'No photo of the boxes');
      await t.pump();
      await t.tap(find.byKey(const Key('reject-ok')));
      await t.pumpAndSettle();
      expect(repo.rejected, ['j1:No photo of the boxes']);
      expect(find.text('JOB-000021 was sent back to the driver'), findsOneWidget);
      expect(find.byKey(const Key('feedback-success')), findsOneWidget);
      expect(find.byType(ConfirmCompletionScreen), findsNothing);
    });

    testWidgets('a failed send is shown in red and the screen stays open', (t) async {
      t.view.physicalSize = const Size(800, 1400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(rejectHost(RejectRepo(fail: const NetworkFailure())));
      await openReject(t);
      await t.enterText(find.byKey(const Key('reject-reason')), 'No photo of the boxes');
      await t.pump();
      await t.tap(find.byKey(const Key('reject-ok')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('feedback-error')), findsOneWidget);
      expect(find.text(const NetworkFailure().message), findsOneWidget);
      expect(find.byType(ConfirmCompletionScreen), findsOneWidget);
    });
  });
}
