import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../../core/widgets/dual_date_picker.dart';
import '../../booking_calendar/domain/availability.dart' show CalendarMode;
import '../domain/period_report.dart';
import '../domain/profit_loss.dart';
import 'breakdown_cards.dart';
import '../../../core/motion/motion.dart';

/// Remembered for the session, like the Reports filter.
final pnlGranularityProvider = StateProvider<Granularity>((_) => Granularity.month);
final profitLossProvider = FutureProvider.autoDispose.family<ProfitLoss, (PnlQuery, String)>((ref, k) {
  ref.keepAlive(); // ‹ › back to a period you already saw is instant
  return ref.watch(profitLossRepositoryProvider).load(k.$1, locale: k.$2);
});

/// Fix 05 — the DETAILED Profit & Loss statement the owner knew from v1.5 (net result card +
/// income lines + expense lines + policy note), now with the Day / Week / Month / Year filter
/// on top. ‹ › or a swipe moves one period, tapping the title picks a date, tapping a bar in the
/// trend jumps to that period.
class ProfitLossScreen extends ConsumerStatefulWidget {
  const ProfitLossScreen({super.key, this.today, this.calendar = ReportCalendar.gregorian});
  final DateTime? today;
  final ReportCalendar calendar;

  @override
  ConsumerState<ProfitLossScreen> createState() => _ProfitLossScreenState();
}

class _ProfitLossScreenState extends ConsumerState<ProfitLossScreen> {
  late PnlQuery _q;
  ReportKind _breakdownKind = ReportKind.expense;

  @override
  void initState() {
    super.initState();
    final now = widget.today ?? addisLocal(DateTime.now());
    _q = PnlQuery(granularity: ref.read(pnlGranularityProvider), anchor: DateTime.utc(now.year, now.month, now.day), calendar: widget.calendar);
  }

  void _set(PnlQuery q) => setState(() => _q = q);
  void _move(int n) => _set(_q.copyWith(anchor: shiftAnchor(_q.anchor, _q.granularity, _q.calendar, n)));

  Future<void> _pickDate() async {
    final d = await showDualDatePicker(context, initial: _q.anchor, mode: _q.calendar == ReportCalendar.ethiopian ? CalendarMode.ethiopian : CalendarMode.gregorian, today: widget.today);
    if (d != null) _set(_q.copyWith(anchor: DateTime.utc(d.year, d.month, d.day)));
  }

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final pnl = ref.watch(profitLossProvider((_q, locale)));
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Profit & Loss')),
      body: SafeArea(
        top: false,
        child: RefreshIndicator(
          onRefresh: () async => ref.invalidate(profitLossProvider((_q, locale))),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
            // ---- the date filter (new in Fix 05) -------------------------------------------------
            SegmentedButton<Granularity>(
              key: const Key('pnl-granularity'),
              showSelectedIcon: false,
              segments: [for (final g in Granularity.values) ButtonSegment(value: g, label: Text(g.label()))],
              selected: {_q.granularity},
              onSelectionChanged: (s) {
                ref.read(pnlGranularityProvider.notifier).state = s.first;
                _set(_q.copyWith(granularity: s.first));
              },
            ),
            const SizedBox(height: 8),
            GestureDetector(
              onHorizontalDragEnd: (d) {
                final v = d.primaryVelocity ?? 0;
                if (v < -200) _move(1);
                if (v > 200) _move(-1);
              },
              child: Row(children: [
                IconButton(key: const Key('pnl-prev'), tooltip: 'Previous', icon: const Icon(Icons.chevron_left), onPressed: () => _move(-1)),
                Expanded(
                  child: InkWell(
                    onTap: _pickDate,
                    borderRadius: BorderRadius.circular(8),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Flexible(
                          child: Text(pnl.valueOrNull?.label ?? '…', key: const Key('pnl-title'), textAlign: TextAlign.center, maxLines: 2,
                              style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.calendar_today, size: 16),
                      ]),
                    ),
                  ),
                ),
                IconButton(key: const Key('pnl-next'), tooltip: 'Next', icon: const Icon(Icons.chevron_right), onPressed: () => _move(1)),
              ]),
            ),
            const SizedBox(height: 8),
            pnl.when(
              loading: () => const Column(children: [SkeletonCard(), SkeletonCard(height: 220), SkeletonCard(height: 160)]),
              error: (e, _) => FriendlyError(e, onRetry: () => ref.invalidate(profitLossProvider((_q, locale)))),
              data: (p) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                _NetCard(pnl: p, granularity: _q.granularity, locale: locale),
                const SizedBox(height: 12),
                _StatementCard(pnl: p, locale: locale),
                const SizedBox(height: 12),
                if (p.series.length > 1) ...[
                  _TrendCard(pnl: p, onSelect: (b) => _set(_q.copyWith(anchor: b.start))),
                  const SizedBox(height: 12),
                ],
                Text(p.policy, style: t.bodySmall?.copyWith(color: Colors.black54)),
                // Fix 09: "which categories?" — the same breakdown as Reports, right here under the P&L
                const SizedBox(height: 20),
                Text('Where it came from and where it went', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                Text('By category and subcategory, as recorded in this period (salaries as paid, monthly costs on their date — so the totals can differ from the statement above).',
                    style: t.bodySmall?.copyWith(color: Colors.black54)),
                const SizedBox(height: 8),
                SegmentedButton<ReportKind>(
                  key: const Key('pnl-breakdown-kind'),
                  segments: const [ButtonSegment(value: ReportKind.expense, label: Text('Expenses')), ButtonSegment(value: ReportKind.income, label: Text('Income'))],
                  selected: {_breakdownKind},
                  onSelectionChanged: (s) => setState(() => _breakdownKind = s.first),
                ),
                const SizedBox(height: 12),
                BreakdownSection(query: ReportQuery(granularity: _q.granularity, anchor: _q.anchor, kind: _breakdownKind, calendar: _q.calendar)),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// Big net result: profit (green) or loss (red), margin and change vs the previous period.
class _NetCard extends StatelessWidget {
  const _NetCard({required this.pnl, required this.granularity, required this.locale});
  final ProfitLoss pnl;
  final Granularity granularity;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final s = pnl.statement;
    final brand = context.brand;
    final color = s.isLoss ? brand.expense : brand.income;
    final t = Theme.of(context).textTheme;
    final change = pnl.netChangePct;
    return Card(
      key: const Key('pnl-net-card'),
      color: brand.cardProfit,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          // Wraps (chip under the title) on narrow phones / large text instead of overflowing.
          Wrap(spacing: 8, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(s.isLoss ? Icons.trending_down : Icons.trending_up, color: color),
              const SizedBox(width: 8),
              Text(s.isLoss ? 'Net loss' : 'Net profit', style: t.titleSmall),
            ]),
            if (s.marginPct != null)
              Chip(visualDensity: VisualDensity.compact, label: Text('Margin ${s.marginPct}%')),
          ]),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(s.netProfit.format(locale: locale), key: const Key('pnl-net'), style: t.headlineMedium?.copyWith(color: color, fontWeight: FontWeight.w800)),
          ),
          const SizedBox(height: 4),
          Row(children: [
            if (change != null) Icon(change.startsWith('-') ? Icons.arrow_downward : Icons.arrow_upward, size: 14),
            Expanded(
              child: Text(
                change == null
                    ? '${pnl.previousLabel}: ${pnl.previousNet.format(locale: locale)}'
                    : '${change.replaceFirst('-', '')}% vs ${granularity.previousLabel()} (${pnl.previousNet.format(locale: locale)})',
                key: const Key('pnl-change'),
                style: t.bodySmall,
              ),
            ),
          ]),
        ]),
      ),
    );
  }
}

/// The detailed lines, in the same order as the v1.5 monthly statement.
class _StatementCard extends StatelessWidget {
  const _StatementCard({required this.pnl, required this.locale});
  final ProfitLoss pnl;
  final String locale;

  @override
  Widget build(BuildContext context) {
    final s = pnl.statement;
    final brand = context.brand;
    final t = Theme.of(context).textTheme;
    final star = pnl.monthlyCostsSpread ? ' *' : '';
    Widget head(String text, Color c) => Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: Text(text, style: t.labelLarge?.copyWith(color: c, fontWeight: FontWeight.w700, letterSpacing: .4)),
        );
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          head('INCOME', brand.income),
          _Line('Revenue (completed jobs)', s.recognisedRevenue, locale, bold: true),
          _Line('Cash received', s.cashReceived, locale, muted: true, hint: 'Payments in this period — not added to revenue'),
          _Line('Still to collect', s.outstanding, locale, muted: true, hint: 'Unpaid on jobs completed in this period'),
          const Divider(height: 20),
          head('EXPENSES', brand.expense),
          _Line('Daily expenses', s.dailyExpenses, locale),
          _Line('Monthly expenses$star', s.monthlyExpenses, locale),
          _Line('Salaries$star', s.salaries, locale),
          _Line('Total expenses', s.totalExpenses, locale, bold: true),
          const Divider(height: 20),
          _Line(s.isLoss ? 'Net loss' : 'Net profit', s.netProfit, locale, bold: true, color: s.isLoss ? brand.expense : brand.income),
          if (pnl.monthlyCostsSpread)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('* Rent, other monthly costs and salaries are spread evenly over the days of their month, so the days of a month always add up to the month.',
                  key: const Key('pnl-spread-note'), style: t.bodySmall?.copyWith(color: Colors.black54)),
            ),
        ]),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line(this.label, this.amount, this.locale, {this.bold = false, this.muted = false, this.color, this.hint});
  final String label;
  final Money amount;
  final String locale;
  final bool bold, muted;
  final Color? color;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final style = t.bodyMedium?.copyWith(fontWeight: bold ? FontWeight.w700 : FontWeight.w400, color: color ?? (muted ? Colors.black54 : null));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          flex: 3,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: style),
            if (hint != null) Text(hint!, style: t.bodySmall?.copyWith(color: Colors.black45)),
          ]),
        ),
        const SizedBox(width: 12),
        // the amount never wraps; it shrinks a little when the system text is very large
        Flexible(flex: 2, child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Text(amount.format(locale: locale), style: style))),
      ]),
    );
  }
}

/// Net result of the last N periods; profit bars up, loss bars down. Tap a bar to open it.
class _TrendCard extends StatelessWidget {
  const _TrendCard({required this.pnl, required this.onSelect});
  final ProfitLoss pnl;
  final ValueChanged<PnlBar> onSelect;

  @override
  Widget build(BuildContext context) {
    final brand = context.brand;
    final t = Theme.of(context).textTheme;
    double v(Money m) => double.parse(m.toApi()); // display only — never used for sums
    final maxAbs = pnl.series.map((b) => v(b.net).abs()).fold<double>(0, (a, b) => a > b ? a : b);
    const half = 56.0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Net result trend', style: t.titleSmall),
          const SizedBox(height: 8),
          SizedBox(
            height: half * 2 + 4 + 18,
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              for (final b in pnl.series)
                Expanded(
                  child: Semantics(
                    button: true,
                    label: '${b.label}: ${b.net.format()}',
                    excludeSemantics: true,
                    child: InkWell(
                      onTap: () => onSelect(b),
                      child: Column(children: [
                        SizedBox(
                          height: half,
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: !b.net.isNegative ? _bar(maxAbs == 0 ? 0 : v(b.net) / maxAbs * half, brand.income, b.selected) : null,
                          ),
                        ),
                        Container(height: 1, color: Colors.black26),
                        SizedBox(
                          height: half - 1,
                          child: Align(
                            alignment: Alignment.topCenter,
                            child: b.net.isNegative ? _bar(maxAbs == 0 ? 0 : v(b.net).abs() / maxAbs * half, brand.expense, b.selected) : null,
                          ),
                        ),
                        const SizedBox(height: 4),
                        // fixed 18 px label slot: large system text scales down inside it
                        SizedBox(height: 18, child: FittedBox(child: Text(b.short, style: t.labelSmall?.copyWith(fontWeight: b.selected ? FontWeight.w800 : FontWeight.w400)))),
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

  Widget _bar(double h, Color c, bool selected) => FractionallySizedBox(
        widthFactor: .6,
        child: Container(
          height: h < 2 ? 2 : h,
          decoration: BoxDecoration(color: selected ? c : c.withValues(alpha: .45), borderRadius: BorderRadius.circular(3)),
        ),
      );
}
