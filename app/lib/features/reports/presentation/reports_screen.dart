import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/backend/providers.dart';
import '../../../core/money/money.dart';

class ReportGroup {
  const ReportGroup({required this.key, required this.label, required this.amount, required this.count});
  final String key, label, amount;
  final int count;
  factory ReportGroup.fromJson(Map<String, dynamic> j) => ReportGroup(key: '${j['key']}', label: '${j['label']}', amount: '${j['amount']}', count: (j['count'] as num?)?.toInt() ?? 0);
}

class ReportSide {
  const ReportSide({required this.total, required this.count, required this.groups});
  final String total;
  final int count;
  final List<ReportGroup> groups;
  factory ReportSide.fromJson(Map<String, dynamic> j) => ReportSide(
        total: '${j['total']}', count: (j['count'] as num?)?.toInt() ?? 0,
        groups: ((j['groups'] as List?) ?? const []).cast<Map<String, dynamic>>().map(ReportGroup.fromJson).toList(),
      );
}

class TrendPoint {
  const TrendPoint({required this.label, required this.income, required this.expense});
  final String label, income, expense;
  factory TrendPoint.fromJson(Map<String, dynamic> j) => TrendPoint(label: '${j['label']}', income: '${j['income']}', expense: '${j['expense']}');
}

class AdvanceRow {
  const AdvanceRow({required this.name, required this.phone, required this.amount, required this.unfinalizedAmount, required this.finalizedAmount, required this.count, required this.unfinalizedCount, required this.jobs, required this.days});
  final String name;
  final String? phone, amount, unfinalizedAmount, finalizedAmount;
  final int count, unfinalizedCount, days;
  final List<String> jobs;
  factory AdvanceRow.fromJson(Map<String, dynamic> j) => AdvanceRow(
        name: '${j['customerName']}', phone: j['phone'] as String?,
        amount: '${j['amount']}', unfinalizedAmount: '${j['unfinalizedAmount']}', finalizedAmount: '${j['finalizedAmount']}',
        count: (j['count'] as num?)?.toInt() ?? 0, unfinalizedCount: (j['unfinalizedCount'] as num?)?.toInt() ?? 0,
        jobs: ((j['jobs'] as List?) ?? const []).cast<String>(), days: (j['daysOutstanding'] as num?)?.toInt() ?? 0,
      );
}

class FinanceReport {
  const FinanceReport({required this.income, required this.expense, required this.trend, required this.advances, required this.advanceTotal, required this.advanceCustomers});
  final ReportSide income, expense;
  final List<TrendPoint> trend;
  final List<AdvanceRow> advances;
  final String advanceTotal;
  final int advanceCustomers;
  factory FinanceReport.fromJson(Map<String, dynamic> j) {
    final a = (j['advances'] as Map).cast<String, dynamic>();
    return FinanceReport(
      income: ReportSide.fromJson((j['income'] as Map).cast<String, dynamic>()),
      expense: ReportSide.fromJson((j['expense'] as Map).cast<String, dynamic>()),
      trend: ((j['trend'] as List?) ?? const []).cast<Map<String, dynamic>>().map(TrendPoint.fromJson).toList(),
      advances: ((a['rows'] as List?) ?? const []).cast<Map<String, dynamic>>().map(AdvanceRow.fromJson).toList(),
      advanceTotal: '${a['total']}', advanceCustomers: (a['customers'] as num?)?.toInt() ?? 0,
    );
  }
}

final financeReportProvider = FutureProvider.autoDispose.family<FinanceReport, String>((ref, key) async {
  final parts = key.split('|');
  final month = parts[0], groupBy = parts[1];
  final r = await ref.watch(apiClientProvider).dio.get<Map<String, dynamic>>('/reports/finance', queryParameters: {'month': month, 'groupBy': groupBy});
  return FinanceReport.fromJson(r.data!);
});

class ReportsScreen extends ConsumerStatefulWidget {
  const ReportsScreen({super.key});
  @override
  ConsumerState<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends ConsumerState<ReportsScreen> {
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month, 1);
  String _groupBy = 'category';
  bool _showIncome = false;
  bool _unfinalizedOnly = true;

  String get _monthKey => '${_month.year}-${_month.month.toString().padLeft(2, '0')}';
  String get _providerKey => '$_monthKey|$_groupBy';

  Future<void> _logout() async {
    await ref.read(authRepositoryProvider).logout();
    ref.read(sessionProvider.notifier).state = null;
  }

  void _shiftMonth(int delta) => setState(() => _month = DateTime(_month.year, _month.month + delta, 1));

  @override
  Widget build(BuildContext context) {
    final locale = Localizations.localeOf(context).languageCode;
    final async = ref.watch(financeReportProvider(_providerKey));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Reports'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Account menu',
            onSelected: (v) {
              if (v == 'ledger') context.push('/ledger');
              if (v == 'logout') _logout();
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'ledger', child: ListTile(leading: Icon(Icons.menu_book), title: Text('Ledger'))),
              PopupMenuItem(value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('Sign out'))),
            ],
          ),
        ],
      ),
      body: async.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text('$e'))]),
        data: (r) => RefreshIndicator(
          onRefresh: () => ref.refresh(financeReportProvider(_providerKey).future),
          child: ListView(padding: const EdgeInsets.fromLTRB(14, 8, 14, 96), children: [
            _monthBar(locale),
            const SizedBox(height: 10),
            _controls(),
            const SizedBox(height: 12),
            _summary(r, locale),
            const SizedBox(height: 14),
            _donutCard(r, locale),
            const SizedBox(height: 14),
            _trendCard(r, locale),
            const SizedBox(height: 14),
            _advancesCard(r, locale),
          ]),
        ),
      ),
    );
  }

  Widget _monthBar(String locale) => Row(children: [
        IconButton(onPressed: () => _shiftMonth(-1), icon: const Icon(Icons.chevron_left)),
        Expanded(child: Center(child: Text(_monthLabel(), style: Theme.of(context).textTheme.titleMedium))),
        IconButton(onPressed: () => _shiftMonth(1), icon: const Icon(Icons.chevron_right)),
      ]);

  String _monthLabel() {
    const names = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    return '${names[_month.month - 1]} ${_month.year}';
  }

  Widget _controls() => Row(children: [
        Expanded(
          child: SegmentedButton<bool>(
            segments: const [ButtonSegment(value: false, label: Text('Expense')), ButtonSegment(value: true, label: Text('Income'))],
            selected: {_showIncome},
            onSelectionChanged: (v) => setState(() => _showIncome = v.first),
          ),
        ),
        const SizedBox(width: 8),
        PopupMenuButton<String>(
          initialValue: _groupBy,
          tooltip: 'Group by',
          onSelected: (v) => setState(() => _groupBy = v),
          itemBuilder: (_) => const [PopupMenuItem(value: 'category', child: Text('By category')), PopupMenuItem(value: 'subcategory', child: Text('By subcategory'))],
          child: Chip(label: Text(_groupBy == 'category' ? 'Category' : 'Subcategory'), avatar: const Icon(Icons.tune, size: 16)),
        ),
      ]);

  Widget _summary(FinanceReport r, String locale) {
    final side = _showIncome ? r.income : r.expense;
    final color = _showIncome ? Colors.green.shade800 : Colors.red.shade800;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_showIncome ? 'Income received' : 'Expenses', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 4),
            Text(Money.parse(side.total).format(locale: locale), style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: color)),
          ])),
          Chip(label: Text('${side.count} entries')),
        ]),
      ),
    );
  }

  Widget _donutCard(FinanceReport r, String locale) {
    final side = _showIncome ? r.income : r.expense;
    if (side.groups.isEmpty) return const Card(child: Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No entries for this month.'))));
    final colors = _palette(side.groups.length);
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(_showIncome ? 'Income by ${_groupBy == 'category' ? 'category' : 'payment type'}' : 'Expenses by ${_groupBy == 'category' ? 'category' : 'group'}', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 8),
      Row(children: [
        SizedBox(width: 150, height: 150, child: Stack(alignment: Alignment.center, children: [
          CustomPaint(size: const Size.square(150), painter: _DonutPainter(groups: side.groups, colors: colors)),
          Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Total', style: Theme.of(context).textTheme.bodySmall),
            FittedBox(child: Text(Money.parse(side.total).format(locale: locale), style: const TextStyle(fontWeight: FontWeight.bold))),
          ]),
        ])),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          for (var i = 0; i < side.groups.length && i < 6; i++)
            Padding(padding: const EdgeInsets.symmetric(vertical: 2), child: Row(children: [
              Container(width: 10, height: 10, color: colors[i]), const SizedBox(width: 6),
              Expanded(child: Text(side.groups[i].label, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall)),
              Text('${_pct(side.groups[i].amount, side.total)}%', style: Theme.of(context).textTheme.bodySmall),
            ])),
        ])),
      ]),
      const Divider(height: 24),
      for (final g in side.groups)
        Padding(padding: const EdgeInsets.symmetric(vertical: 3), child: Row(children: [
          Expanded(child: Text('${g.label}  ·  ${g.count} entries')),
          Text(Money.parse(g.amount).format(locale: locale), style: const TextStyle(fontWeight: FontWeight.w600)),
        ])),
    ])));
  }

  Widget _trendCard(FinanceReport r, String locale) {
    final maxV = r.trend.fold<double>(1, (m, t) => math.max(m, math.max(_d(t.income), _d(t.expense))));
    return Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Last 12 months', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      Row(children: [
        _legend(Colors.green.shade700, 'Income'), const SizedBox(width: 12), _legend(Colors.red.shade700, 'Expense'),
      ]),
      const SizedBox(height: 10),
      SizedBox(height: 150, child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        for (var i = 0; i < r.trend.length; i++)
          Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.end, mainAxisAlignment: MainAxisAlignment.center, children: [
              Container(width: 6, height: math.max(2, 110 * _d(r.trend[i].income) / maxV), color: Colors.green.shade600),
              const SizedBox(width: 2),
              Container(width: 6, height: math.max(2, 110 * _d(r.trend[i].expense) / maxV), color: Colors.red.shade600),
            ]),
            const SizedBox(height: 4),
            Text(i % 3 == 0 ? r.trend[i].label.split(' ').first : '', style: const TextStyle(fontSize: 9)),
          ]))),
      ])),
      const SizedBox(height: 6),
      Text('Exact totals are shown in the ledger; bars are scaled to the highest month.', style: Theme.of(context).textTheme.bodySmall),
    ])));
  }

  Widget _legend(Color c, String label) => Row(mainAxisSize: MainAxisSize.min, children: [Container(width: 10, height: 10, color: c), const SizedBox(width: 4), Text(label, style: const TextStyle(fontSize: 12))]);

  Widget _advancesCard(FinanceReport r, String locale) {
    final rows = r.advances.where((x) => !_unfinalizedOnly || Money.parse(x.unfinalizedAmount).value > Money.zero.value).toList();
    final total = _unfinalizedOnly ? r.advanceTotal : rows.fold(Money.zero, (s, x) => s + Money.parse(x.amount)).toApi();
    return Card(
      color: Colors.orange.shade50,
      child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.warning_amber, color: Colors.orange),
          const SizedBox(width: 8),
          Expanded(child: Text('Advances on unfinalized moves', style: Theme.of(context).textTheme.titleMedium)),
          Chip(label: Text('${r.advanceCustomers} customers')),
        ]),
        const SizedBox(height: 4),
        Text('Total awaiting finalization: ${Money.parse(r.advanceTotal).format(locale: locale)}', style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Row(children: [
          ChoiceChip(label: const Text('Unfinalized'), selected: _unfinalizedOnly, onSelected: (_) => setState(() => _unfinalizedOnly = true)),
          const SizedBox(width: 8),
          ChoiceChip(label: const Text('All advances'), selected: !_unfinalizedOnly, onSelected: (_) => setState(() => _unfinalizedOnly = false)),
        ]),
        const SizedBox(height: 6),
        if (rows.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('None — every advance is on a finalized move.'))
        else for (final a in rows)
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(a.name),
            subtitle: Text([if (a.phone != null) a.phone!, if (a.jobs.isNotEmpty) a.jobs.join(', '), '${a.days} days outstanding'].join(' · ')),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(Money.parse(_unfinalizedOnly ? a.unfinalizedAmount! : a.amount!).format(locale: locale), style: const TextStyle(fontWeight: FontWeight.bold)),
              if (!_unfinalizedOnly && Money.parse(a.unfinalizedAmount!).value > Money.zero.value) Text('${Money.parse(a.unfinalizedAmount!).format(locale: locale)} open', style: const TextStyle(fontSize: 11, color: Colors.orange)),
            ]),
          ),
        if (rows.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Filtered total: ${Money.parse(total).format(locale: locale)}', style: Theme.of(context).textTheme.bodySmall)),
      ])),
    );
  }

  static double _d(String s) => Money.parse(s).value.toDouble();
  static int _pct(String amount, String total) {
    final t = _d(total);
    return t == 0 ? 0 : ((_d(amount) / t) * 100).round();
  }

  static List<Color> _palette(int n) {
    const base = [Color(0xFF1B5E20), Color(0xFF2E7D32), Color(0xFF66BB6A), Color(0xFFA5D6A7), Color(0xFFEF6C00), Color(0xFFF9A825), Color(0xFF6A1B9A), Color(0xFF3949AB), Color(0xFF00838F), Color(0xFF5D4037)];
    return List.generate(n, (i) => base[i % base.length]);
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter({required this.groups, required this.colors});
  final List<ReportGroup> groups;
  final List<Color> colors;
  @override
  void paint(Canvas canvas, Size size) {
    final total = groups.fold<double>(0, (s, g) => s + Money.parse(g.amount).value.toDouble());
    if (total <= 0) return;
    final rect = Offset.zero & size;
    final paint = Paint()..style = PaintingStyle.stroke..strokeWidth = 24;
    var start = -math.pi / 2;
    for (var i = 0; i < groups.length; i++) {
      final sweep = (Money.parse(groups[i].amount).value.toDouble() / total) * 2 * math.pi;
      paint.color = colors[i];
      canvas.drawArc(rect.deflate(14), start, sweep, false, paint);
      start += sweep;
    }
  }
  @override
  bool shouldRepaint(covariant _DonutPainter old) => old.groups != groups;
}
