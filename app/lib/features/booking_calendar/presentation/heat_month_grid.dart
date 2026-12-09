import 'package:flutter/material.dart';

import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/theme/app_theme.dart';
import '../domain/availability.dart';

/// Heat colours carry MEANING, so they are fixed (not brand colours) and always come with text
/// (free-slot count, legend, screen-reader label).
abstract final class HeatColors {
  static const free = Color(0xFFE6F4EA); // light green  — nothing booked
  static const freeInk = Color(0xFF1B5E20);
  static const partialLow = Color(0xFFFFF3C4); // amber, few booked
  static const partialHigh = Color(0xFFFFC94D); // amber, almost full
  static const partialInk = Color(0xFF6D4C00);
  static const full = Color(0xFFF4C7C3); // red — every truck booked
  static const fullInk = Color(0xFFB71C1C);
  static const none = Color(0xFFE0E0E0); // no truck available
  static const noneInk = Color(0xFF616161);

  static Color background(DayHeat h) => switch (h.level) {
        DayLevel.free => free,
        DayLevel.partial => Color.lerp(partialLow, partialHigh, h.ratio.clamp(0, 1))!,
        DayLevel.full => full,
        DayLevel.noCapacity => none,
      };

  static Color ink(DayLevel l) => switch (l) { DayLevel.free => freeInk, DayLevel.partial => partialInk, DayLevel.full => fullInk, DayLevel.noCapacity => noneInk };

  /// Bar colour for one half-day: green = trucks free, red = all booked, grey = none available.
  static Color half(int capacity, int free) => capacity == 0 ? noneInk.withValues(alpha: 0.35) : (free == 0 ? fullInk : (free == capacity ? freeInk.withValues(alpha: 0.35) : const Color(0xFFE0A100)));
}

const _weekdaysEn = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _weekdaysAm = ['ሰኞ', 'ማክሰ', 'ረቡዕ', 'ሐሙስ', 'ዓርብ', 'ቅዳሜ', 'እሑድ'];

/// Month heat map: one glance shows which days are free / partly booked / full, and whether the
/// MORNING (top bar) or AFTERNOON (bottom bar) is the busy half.
class HeatMonthGrid extends StatelessWidget {
  const HeatMonthGrid({super.key, required this.month, required this.heat, required this.selected, required this.today, required this.onSelect, this.locale = 'en'});

  final MonthKey month;
  final Map<DateTime, DayHeat> heat;
  final DateTime? selected;
  final DateTime today;
  final ValueChanged<DateTime> onSelect;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final rows = monthGrid(month);
    final names = locale == 'am' ? _weekdaysAm : _weekdaysEn;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Row(children: [for (final n in names) Expanded(child: Center(child: Text(n, style: Theme.of(context).textTheme.labelSmall)))]),
      const SizedBox(height: 4),
      for (final row in rows)
        Row(children: [
          for (final d in row)
            Expanded(
              child: AspectRatio(
                aspectRatio: 0.9,
                child: d == null ? const SizedBox.shrink() : _DayCell(date: d, heat: heat[d], mode: month.mode, selected: d == selected, isToday: d == today, isPast: d.isBefore(today), onTap: () => onSelect(d), locale: locale),
              ),
            ),
        ]),
    ]);
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({required this.date, required this.heat, required this.mode, required this.selected, required this.isToday, required this.isPast, required this.onTap, required this.locale});
  final DateTime date;
  final DayHeat? heat;
  final CalendarMode mode;
  final bool selected, isToday, isPast;
  final VoidCallback onTap;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final h = heat;
    final e = EthiopianDate.fromGregorian(date);
    final primary = mode == CalendarMode.ethiopian ? '${e.day}' : '${date.day}';
    final secondary = mode == CalendarMode.ethiopian ? '${date.day}/${date.month}' : '${e.day}';
    final bg = h == null ? Colors.white : HeatColors.background(h);
    final ink = h == null ? Colors.black54 : HeatColors.ink(h.level);
    final label = h == null
        ? '$primary: loading'
        : '${e.format(locale: 'en')}: ${switch (h.level) { DayLevel.free => 'all trucks free', DayLevel.partial => '${h.free} of ${h.capacity} slots free', DayLevel.full => 'fully booked', DayLevel.noCapacity => 'no truck available' }}'
            '${h.morningFull ? ', morning full' : ''}${h.afternoonFull ? ', afternoon full' : ''}'
            '${h.appointments.total > 0 ? ', ${h.appointments.total} appointments' : ''}${h.appointments.needsTruck > 0 ? ', ${h.appointments.needsTruck} not on a truck' : ''}';
    return Semantics(
      button: true, selected: selected, label: label, excludeSemantics: true, // one clear sentence per day
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: Material(
          color: bg.withValues(alpha: isPast ? 0.45 : 1),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: selected ? BorderSide(color: Theme.of(context).colorScheme.primary, width: 2.5) : (isToday ? BorderSide(color: context.brand.accent, width: 2) : BorderSide.none),
          ),
          child: InkWell(
            key: Key('day-${date.toIso8601String().substring(0, 10)}'),
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(4, 3, 4, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                // Text block scales down on narrow phones / large system font sizes instead of overflowing.
                Expanded(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.topLeft,
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(primary, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14, color: ink)),
                        if (h != null && h.level != DayLevel.noCapacity) ...[
                          const SizedBox(width: 6),
                          Text('${h.free}', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: ink)),
                        ],
                      ]),
                      Row(mainAxisSize: MainAxisSize.min, children: [
                        Text(secondary, style: TextStyle(fontSize: 9, color: ink.withValues(alpha: 0.7))),
                        // Fix 06: appointments of the day; orange = some are not on a truck yet
                        if (h != null && h.appointments.total > 0) ...[
                          const SizedBox(width: 3),
                          _ApptBadge(count: h.appointments.total, warn: h.appointments.needsTruck > 0),
                        ],
                      ]),
                    ]),
                  ),
                ),
                if (h != null) ...[
                  _HalfBar(color: HeatColors.half(h.capacityMorning, h.freeMorning)),
                  const SizedBox(height: 2),
                  _HalfBar(color: HeatColors.half(h.capacityAfternoon, h.freeAfternoon)),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class _ApptBadge extends StatelessWidget {
  const _ApptBadge({required this.count, required this.warn});
  final int count;
  final bool warn;

  @override
  Widget build(BuildContext context) => Container(
        key: const Key('appt-badge'),
        padding: const EdgeInsets.symmetric(horizontal: 3),
        constraints: const BoxConstraints(minWidth: 12, minHeight: 12),
        decoration: BoxDecoration(color: warn ? context.brand.accent : Theme.of(context).colorScheme.primary, borderRadius: BorderRadius.circular(6)),
        alignment: Alignment.center,
        child: Text('$count', style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w800, color: Colors.white)),
      );
}

class _HalfBar extends StatelessWidget {
  const _HalfBar({required this.color});
  final Color color;
  @override
  Widget build(BuildContext context) => Container(height: 4, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2)));
}

/// Legend shown under the month title.
class HeatLegend extends StatelessWidget {
  const HeatLegend({super.key});
  @override
  Widget build(BuildContext context) {
    Widget item(Color c, String t) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 14, height: 14, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3), border: Border.all(color: Colors.black12))),
          const SizedBox(width: 4),
          Text(t, style: Theme.of(context).textTheme.labelSmall),
        ]);
    return Wrap(spacing: 12, runSpacing: 4, children: [
      item(HeatColors.free, 'Free'),
      item(HeatColors.partialHigh, 'Partly booked'),
      item(HeatColors.full, 'Full'),
      item(HeatColors.none, 'No truck'),
      Text('Bars: top = morning · bottom = afternoon · number = free slots', style: Theme.of(context).textTheme.labelSmall),
      Row(mainAxisSize: MainAxisSize.min, children: [
        const _ApptBadge(count: 2, warn: false),
        const SizedBox(width: 4),
        Flexible(child: Text('appointments', style: Theme.of(context).textTheme.labelSmall)),
      ]),
      Row(mainAxisSize: MainAxisSize.min, children: [
        const _ApptBadge(count: 1, warn: true),
        const SizedBox(width: 4),
        Flexible(child: Text('not on a truck yet', style: Theme.of(context).textTheme.labelSmall)),
      ]),
    ]);
  }
}
