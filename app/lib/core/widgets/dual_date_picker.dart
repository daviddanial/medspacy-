import 'package:flutter/material.dart';

import '../../features/booking_calendar/domain/availability.dart' show CalendarMode, MonthKey, monthGrid;
import '../calendar/ethiopian_date.dart';

/// Fix 08 — a real calendar for choosing a day in Reports and P&L, in the Ethiopian calendar
/// (default) or Gregorian, with the other calendar's date shown small in every cell.
Future<DateTime?> showDualDatePicker(BuildContext context, {required DateTime initial, CalendarMode mode = CalendarMode.ethiopian, DateTime? today}) =>
    showDialog<DateTime>(context: context, builder: (_) => DualDatePicker(initial: initial, mode: mode, today: today));

class DualDatePicker extends StatefulWidget {
  const DualDatePicker({super.key, required this.initial, this.mode = CalendarMode.ethiopian, this.today});
  final DateTime initial; // UTC midnight holder
  final CalendarMode mode;
  final DateTime? today;

  @override
  State<DualDatePicker> createState() => _DualDatePickerState();
}

class _DualDatePickerState extends State<DualDatePicker> {
  late MonthKey _month = MonthKey.containing(widget.initial, widget.mode);
  late DateTime _picked = widget.initial;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final now = widget.today ?? addisLocal(DateTime.now());
    final today = DateTime.utc(now.year, now.month, now.day);
    final et = _month.mode == CalendarMode.ethiopian;
    const names = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            IconButton(key: const Key('dp-prev'), icon: const Icon(Icons.chevron_left), onPressed: () => setState(() => _month = _month.previous())),
            Expanded(child: Text(_month.title('en'), key: const Key('dp-title'), textAlign: TextAlign.center, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            IconButton(key: const Key('dp-next'), icon: const Icon(Icons.chevron_right), onPressed: () => setState(() => _month = _month.next())),
          ]),
          Center(
            child: SegmentedButton<CalendarMode>(
              key: const Key('dp-mode'),
              showSelectedIcon: false,
              segments: const [ButtonSegment(value: CalendarMode.ethiopian, label: Text('Ethiopian')), ButtonSegment(value: CalendarMode.gregorian, label: Text('Gregorian'))],
              selected: {_month.mode},
              onSelectionChanged: (s) => setState(() => _month = MonthKey.containing(_picked, s.first)),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [for (final n in names) Expanded(child: Center(child: Text(n, style: t.labelSmall)))]),
          for (final week in monthGrid(_month))
            Row(children: [
              for (final d in week)
                Expanded(
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: d == null
                        ? const SizedBox.shrink()
                        : Padding(
                            padding: const EdgeInsets.all(2),
                            child: Material(
                              color: d == _picked ? scheme.primary : (d == today ? scheme.primary.withValues(alpha: 0.10) : Colors.transparent),
                              borderRadius: BorderRadius.circular(8),
                              child: InkWell(
                                key: Key('dp-${d.toIso8601String().substring(0, 10)}'),
                                borderRadius: BorderRadius.circular(8),
                                onTap: () => setState(() => _picked = d),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Padding(
                                    padding: const EdgeInsets.all(2),
                                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                                      Text('${et ? EthiopianDate.fromGregorian(d).day : d.day}', style: TextStyle(fontWeight: FontWeight.w700, color: d == _picked ? scheme.onPrimary : null)),
                                      Text(et ? '${d.day}/${d.month}' : '${EthiopianDate.fromGregorian(d).day}', style: TextStyle(fontSize: 9, color: d == _picked ? scheme.onPrimary : Colors.black54)),
                                    ]),
                                  ),
                                ),
                              ),
                            ),
                          ),
                  ),
                ),
            ]),
          const SizedBox(height: 4),
          Text('${EthiopianDate.fromGregorian(_picked).format(locale: 'en')}  ·  ${_picked.day}/${_picked.month}/${_picked.year}', textAlign: TextAlign.center, style: t.bodyMedium),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(onPressed: () => setState(() { _picked = today; _month = MonthKey.containing(today, _month.mode); }), child: const Text('Today')),
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(key: const Key('dp-ok'), onPressed: () => Navigator.pop(context, _picked), child: const Text('OK')),
          ]),
        ]),
      ),
    );
  }
}
