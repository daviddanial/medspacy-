import 'package:flutter/material.dart';

import '../calendar/ethiopian_date.dart';

/// Shows ONE canonical instant in both calendars, e.g.
///   ጥቅምት 9, 2019 · 08:30 (ጠዋት 2:30)
///   2026-10-19
class DualDateText extends StatelessWidget {
  const DualDateText(this.instant, {super.key, this.primaryEthiopian = true, this.locale = 'am', this.showTime = true});

  final DateTime instant;
  final bool primaryEthiopian;
  final String locale;
  final bool showTime;

  @override
  Widget build(BuildContext context) {
    final local = addisLocal(instant);
    final et = EthiopianDate.fromInstant(instant);
    final hh = local.hour.toString().padLeft(2, '0');
    final mm = local.minute.toString().padLeft(2, '0');
    final clock = ethiopianClock(local.hour, local.minute);
    final time = showTime ? ' · $hh:$mm (${clock.periodAm} ${clock.hour}:${clock.minute.toString().padLeft(2, '0')})' : '';
    final greg = '${local.year}-${local.month.toString().padLeft(2, '0')}-${local.day.toString().padLeft(2, '0')}';
    final eth = et.format(locale: locale);
    final theme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('${primaryEthiopian ? eth : greg}$time', style: theme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
        Text(primaryEthiopian ? greg : eth, style: theme.bodySmall?.copyWith(color: Colors.black54)),
      ],
    );
  }
}
