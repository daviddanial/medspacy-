import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/features/completed_works/presentation/completion_color.dart';

void main() {
  final now = DateTime.utc(2026, 11, 18, 10); // 13:00 Addis, Nov 18

  test('today => RED (00:30 Addis is still today even though UTC says yesterday)', () {
    final b = completionBucket(DateTime.utc(2026, 11, 17, 21, 30), now);
    expect(b, CompletionBucket.today);
    expect(b.color, AppColors.completedToday);
  });

  test('yesterday => YELLOW', () {
    final b = completionBucket(DateTime.utc(2026, 11, 17, 20, 59), now);
    expect(b, CompletionBucket.yesterday);
    expect(b.color, AppColors.completedYesterday);
  });

  test('older => GREEN', () {
    expect(completionBucket(DateTime.utc(2026, 11, 1), now), CompletionBucket.earlier);
    expect(CompletionBucket.earlier.color, AppColors.completedEarlier);
  });

  test('labels exist for accessibility', () {
    expect(CompletionBucket.today.label('am'), 'ዛሬ');
    expect(CompletionBucket.yesterday.label('en'), 'Yesterday');
  });
}
