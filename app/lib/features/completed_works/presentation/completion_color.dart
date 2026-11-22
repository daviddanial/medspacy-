import 'package:flutter/material.dart';

import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/theme/app_theme.dart';

enum CompletionBucket { today, yesterday, earlier }

/// Bucket by the ACTUAL completion instant, evaluated as an Addis Ababa calendar day.
CompletionBucket completionBucket(DateTime completedAt, DateTime now) {
  DateTime day(DateTime i) {
    final l = addisLocal(i);
    return DateTime.utc(l.year, l.month, l.day);
  }

  final diff = day(now).difference(day(completedAt)).inDays;
  if (diff <= 0) return CompletionBucket.today;
  if (diff == 1) return CompletionBucket.yesterday;
  return CompletionBucket.earlier;
}

extension CompletionBucketStyle on CompletionBucket {
  Color get color => switch (this) {
        CompletionBucket.today => AppColors.completedToday,
        CompletionBucket.yesterday => AppColors.completedYesterday,
        CompletionBucket.earlier => AppColors.completedEarlier,
      };

  /// Colour is never the only signal (accessibility): always render this label too.
  String label(String locale) => switch (this) {
        CompletionBucket.today => locale == 'am' ? 'ዛሬ' : 'Today',
        CompletionBucket.yesterday => locale == 'am' ? 'ትናንት' : 'Yesterday',
        CompletionBucket.earlier => locale == 'am' ? 'ቀደም ብሎ' : 'Earlier',
      };
}

class CompletionChip extends StatelessWidget {
  const CompletionChip({super.key, required this.bucket, this.locale = 'en'});
  final CompletionBucket bucket;
  final String locale;

  @override
  Widget build(BuildContext context) => Semantics(
        label: 'Completed ${bucket.label('en')}',
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(color: bucket.color, borderRadius: BorderRadius.circular(20)),
          child: Text(bucket.label(locale), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 12)),
        ),
      );
}
