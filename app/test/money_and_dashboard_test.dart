import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/features/dashboard/presentation/widgets/dashboard_card.dart';
import 'package:moving_ops/features/moving_jobs/domain/job_status.dart';

void main() {
  test('money is exact and formatted', () {
    final a = Money.parse('0.10') + Money.parse('0.20');
    expect(a.toApi(), '0.30');
    expect(Money.parse('1234567.5').format(), '1,234,567.50 ETB');
    expect(Money.parse('-2500').format(locale: 'am'), '-2,500.00 ብር');
  });

  test('field flow mirrors the server', () {
    var s = JobStatus.assigned;
    final seen = <JobStatus>[];
    while (s.nextFieldStep != null) {
      s = s.nextFieldStep!;
      seen.add(s);
    }
    expect(seen.last, JobStatus.completed);
    expect(JobStatus.fromApi('ARRIVED_AT_DESTINATION').toApi(), 'ARRIVED_AT_DESTINATION');
  });

  testWidgets('dashboard card shows headline and is tappable', (tester) async {
    var tapped = false;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: DashboardCard(title: 'Profit & Loss', icon: Icons.trending_up, color: Colors.red.shade50, headline: '2,620.25 ETB', lines: const [('Revenue', '32,000.50 ETB')], onTap: () => tapped = true),
      ),
    ));
    expect(find.text('2,620.25 ETB'), findsOneWidget);
    expect(find.text('Revenue'), findsOneWidget);
    await tester.tap(find.byType(DashboardCard));
    expect(tapped, isTrue);
  });
}
