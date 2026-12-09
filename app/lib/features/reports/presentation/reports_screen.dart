import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/dual_date_picker.dart';
import '../../booking_calendar/domain/availability.dart' show CalendarMode;
import '../domain/period_report.dart';
import 'breakdown_cards.dart';
import '../../../core/widgets/friendly_error.dart';

/// Remembered for the session: the owner usually looks at the same granularity again.
final reportGranularityProvider = StateProvider<Granularity>((_) => Granularity.month);
final periodReportProvider = FutureProvider.autoDispose.family<PeriodReport, (ReportQuery, String)>((ref, k) {
  ref.keepAlive(); // revisiting a period with the arrows is instant
  return ref.watch(periodReportRepositoryProvider).load(k.$1, locale: k.$2);
});

/// Fix 04 — Reports with a Day / Week / Month / Year filter on the SAME screen.
/// Touch a chip to change the period size; ‹ › (or swipe the header) moves one period; tap a bar
/// in the chart to jump to that day/week/month; tap the title to pick a date.
class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key, this.today, this.calendar = ReportCalendar.gregorian, this.initialKind = ReportKind.income});
  final DateTime? today;
  final ReportCalendar calendar;
  final ReportKind initialKind;

  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  late ReportQuery _q;

  @override
  void initState() {
    super.initState();
    final now = widget.today ?? addisLocal(DateTime.now());
    _q = ReportQuery(granularity: ref.read(reportGranularityProvider), anchor: DateTime.utc(now.year, now.month, now.day), kind: widget.initialKind, calendar: widget.calendar);
  }

  void _set(ReportQuery q) => setState(() => _q = q);
  void _move(int n) => _set(_q.copyWith(anchor: shiftAnchor(_q.anchor, _q.granularity, _q.calendar, n)));

  Future<void> _pickDate() async {
    // Fix 08: a real day calendar (Ethiopian or Gregorian), not only ‹ ›
    final d = await showDualDatePicker(context, initial: _q.anchor, mode: _q.calendar == ReportCalendar.ethiopian ? CalendarMode.ethiopian : CalendarMode.gregorian, today: widget.today);
    if (d != null) _set(_q.copyWith(anchor: DateTime.utc(d.year, d.month, d.day)));
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final report = ref.watch(periodReportProvider((_q, locale)));
    final brand = context.brand;
    final color = _q.kind == ReportKind.income ? brand.income : brand.expense;
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async => ref.invalidate(periodReportProvider((_q, locale))),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            // ---- 1. period size: the filter the owner asked for -------------------------------
            SegmentedButton<Granularity>(
              key: const Key('granularity'),
              showSelectedIcon: false,
              segments: [for (final g in Granularity.values) ButtonSegment(value: g, label: Text(g.label()))],
              selected: {_q.granularity},
              onSelectionChanged: (s) {
                ref.read(reportGranularityProvider.notifier).state = s.first;
                _set(_q.copyWith(granularity: s.first)); // keeps the same date: Week of that date, Day of that date…
              },
            ),
            const SizedBox(height: 8),
            // ---- 2. which period ---------------------------------------------------------------
            GestureDetector(
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -200) _move(1);
                if (v > 200) _move(-1);
              },
              child: Row(children: [
                IconButton(key: const Key('prev-period'), icon: const Icon(Icons.chevron_left), onPressed: () => _move(-1)),
                Expanded(
                  child: InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Flexible(child: Text(report.valueOrNull?.label ?? '…', key: const Key('period-title'), textAlign: TextAlign.center, style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                        const SizedBox(width: 6),
                        const Icon(Icons.calendar_month, key: Key('pick-day'), size: 20),
                      ]),
                    ),
                  ),
                ),
                IconButton(key: const Key('next-period'), icon: const Icon(Icons.chevron_right), onPressed: () => _move(1)),
              ]),
            ),
            const SizedBox(height: 4),
            // ---- 3. income / expense --------------------------------------------------------------
            SegmentedButton<ReportKind>(
              showSelectedIcon: true,
              segments: const [ButtonSegment(value: ReportKind.expense, label: Text('Expense')), ButtonSegment(value: ReportKind.income, label: Text('Income'))],
              selected: {_q.kind},
              onSelectionChanged: (s) => _set(_q.copyWith(kind: s.first)),
            ),
            const SizedBox(height: 12),
            report.when(
              loading: () => const Padding(padding: EdgeInsets.all(48), child: Center(child: CircularProgressIndicator())),
              error: (e, _) => FriendlyError(e, onRetry: () => ref.invalidate(periodReportProvider((_q, locale)))),
              data: (r) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _TotalCard(report: r, kind: _q.kind, granularity: _q.granularity, color: color),
                const SizedBox(height: 12),
                _CategoryCard(report: r, kind: _q.kind, color: color),
                const SizedBox(height: 12),
                _SeriesCard(report: r, granularity: _q.granularity, onSelect: (p) => _set(_q.copyWith(anchor: p.start))),
                // Fix 08: category pie · category › subcategory list · subcategory lines (added below, nothing removed)
                const SizedBox(height: 12),
                BreakdownSection(query: _q),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.report, required this.kind, required this.granularity, required this.color});
  final PeriodReport report;
  final ReportKind kind;
  final Granularity granularity;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final change = report.changePct;
    final up = change != null && !change.startsWith('-');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(kind == ReportKind.income ? 'Income received' : 'Expenses', style: t.titleSmall),
              FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(report.total.format(), style: t.headlineSmall?.copyWith(color: color, fontWeight: FontWeight.w800))),
              Row(key: const Key('change'), children: [
                if (change != null) Icon(up ? Icons.arrow_upward : Icons.arrow_downward, size: 14), // icon, not a ▲ glyph some fonts lack
                Flexible(
                  child: Text(
                    change == null ? 'No data for ${granularity.previousLabel()}' : '${change.replaceFirst('-', '')}% vs ${granularity.previousLabel()} (${report.previousTotal.format()})',
                    style: t.bodySmall,
                  ),
                ),
              ]),
            ]),
          ),
          Chip(label: Text('${report.count} ${report.count == 1 ? 'entry' : 'entries'}')),
        ]),
      ),
    );
  }
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.report, required this.kind, required this.color});
  final PeriodReport report;
  final ReportKind kind;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(kind == ReportKind.income ? 'Income by category' : 'Expenses by category', style: t.titleMedium),
          const SizedBox(height: 8),
          if (report.byCategory.isEmpty) Text('Nothing recorded in this period', style: t.bodySmall),
          for (final c in report.byCategory)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text('${c.label} · ${c.count} ${c.count == 1 ? 'entry' : 'entries'}', overflow: TextOverflow.ellipsis)),
                  Text(c.total.format(), style: const TextStyle(fontWeight: FontWeight.w700)),
                ]),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(value: c.share / 100, minHeight: 8, color: color, backgroundColor: color.withValues(alpha: 0.12)),
                ),
              ]),
            ),
        ]),
      ),
    );
  }
}

/// Bars for the last 14 days / 12 weeks / 12 months / 5 years. Tap a bar to open that period.
class _SeriesCard extends StatelessWidget {
  const _SeriesCard({required this.report, required this.granularity, required this.onSelect});
  final PeriodReport report;
  final Granularity granularity;
  final ValueChanged<SeriesPoint> onSelect;

  @override
  Widget build(BuildContext context) {
    final brand = context.brand;
    final t = Theme.of(context).textTheme;
    double v(Money m) => double.parse(m.toApi()); // drawing only — never used for arithmetic
    final maxV = report.series.fold<double>(0, (a, p) => [a, v(p.income), v(p.expense)].reduce((x, y) => x > y ? x : y));
    final title = switch (granularity) { Granularity.day => 'Last 14 days', Granularity.week => 'Last 12 weeks', Granularity.month => 'Last 12 months', Granularity.year => 'Last 5 years' };
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: t.titleMedium),
          const SizedBox(height: 4),
          Wrap(spacing: 12, children: [
            _Key(color: brand.income, text: 'Income'),
            _Key(color: brand.expense, text: 'Expense'),
            Text('tap a bar to open it', style: t.labelSmall),
          ]),
          const SizedBox(height: 12),
          SizedBox(
            height: 150,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              for (final p in report.series)
                Expanded(
                  child: InkWell(
                    key: Key('bar-${p.key}'),
                    onTap: () => onSelect(p),
                    child: Container(
                      decoration: p.selected ? BoxDecoration(color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(6)) : null,
                      padding: const EdgeInsets.symmetric(horizontal: 1),
                      child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                        Expanded(
                          child: Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.center, children: [
                            Flexible(child: FractionallySizedBox(heightFactor: maxV == 0 ? 0 : (v(p.income) / maxV).clamp(0.0, 1.0), child: Container(color: brand.income))),
                            const SizedBox(width: 1),
                            Flexible(child: FractionallySizedBox(heightFactor: maxV == 0 ? 0 : (v(p.expense) / maxV).clamp(0.0, 1.0), child: Container(color: brand.expense))),
                          ]),
                        ),
                        const SizedBox(height: 4),
                        FittedBox(child: Text(p.short, style: TextStyle(fontSize: 10, fontWeight: p.selected ? FontWeight.w800 : FontWeight.w400))),
                      ]),
                    ),
                  ),
                ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.color, required this.text});
  final Color color;
  final String text;
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 12, height: 12, color: color), const SizedBox(width: 4), Text(text)]);
}
