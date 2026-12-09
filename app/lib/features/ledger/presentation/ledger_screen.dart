import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/backend/providers.dart';
import '../domain/ledger.dart';
import '../../../core/widgets/friendly_error.dart';
import 'receipt_photos.dart';
import '../../../core/motion/motion.dart';

typedef LedgerMonthKey = ({int year, int month});

final ledgerMonthProvider = FutureProvider.autoDispose.family<LedgerMonth, LedgerMonthKey>((ref, k) => ref.watch(ledgerRepositoryProvider).month(k.year, k.month));
final ledgerEntriesProvider = FutureProvider.autoDispose.family<List<LedgerEntry>, (LedgerKind, int, int, ExpenseScope)>(
    (ref, k) => ref.watch(ledgerRepositoryProvider).entries(k.$1, k.$2, k.$3, scope: k.$4 == ExpenseScope.all ? null : k.$4.name));

/// Fix 02 — Ledger with Income / Expense tabs.
///
/// THE RULE: the TabController is the ONLY source of truth for "which tab am I on". The floating
/// button's label, colour AND action are all derived from the same value at the same moment:
/// `controller.animation.value.round()` — it follows taps AND swipes (including half-way drags),
/// so the button can never say "Income" while the Expense list is visible, or the reverse.
///
/// Opening: `/ledger?tab=expense` opens on Expense (e.g. from the "Daily expenses" card);
/// without `tab`, the last tab used in this session is restored.
class LedgerScreen extends ConsumerStatefulWidget {
  const LedgerScreen({super.key, this.initialKind, this.onAdd, this.now, this.initialScope = ExpenseScope.all});

  final LedgerKind? initialKind;
  /// Opens the add form for [kind]. Default: push `/ledger/new?kind=…`. Injected in tests.
  final Future<void> Function(BuildContext context, LedgerKind kind)? onAdd;
  final DateTime? now;
  /// Fix 07: Expense tab filter — /expenses/daily and /expenses/monthly open it pre-set.
  final ExpenseScope initialScope;

  @override
  ConsumerState<LedgerScreen> createState() => _LedgerScreenState();
}

class _LedgerScreenState extends ConsumerState<LedgerScreen> with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late ExpenseScope _scope = widget.initialScope;

  @override
  void initState() {
    super.initState();
    final LedgerKind start = widget.initialKind ?? ref.read(lastLedgerKindProvider);
    _tabs = TabController(length: LedgerKind.values.length, vsync: this, initialIndex: start.index);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) ref.read(lastLedgerKindProvider.notifier).state = LedgerKind.values[_tabs.index];
    });
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  /// The tab the user is LOOKING at (rounds the page position while swiping).
  LedgerKind get _visible => LedgerKind.values[_tabs.animation!.value.round().clamp(0, LedgerKind.values.length - 1)];

  Future<void> _add(LedgerKind kind) async {
    final monthly = _scope == ExpenseScope.monthly || _scope == ExpenseScope.salary;
    final open = widget.onAdd ?? (ctx, k) => ctx.push('/ledger/new?kind=${k.name}${k == LedgerKind.expense && monthly ? '&scope=monthly' : ''}');
    await open(context, kind);
    if (!mounted) return;
    // Refresh numbers; the TabController is untouched, so the user stays on the same tab.
    final now = widget.now ?? DateTime.now();
    ref.invalidate(ledgerMonthProvider((year: now.year, month: now.month)));
    ref.invalidate(ledgerEntriesProvider);
  }

  @override
  Widget build(BuildContext context) {
    final now = widget.now ?? DateTime.now();
    final brand = context.brand;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Ledger'),
        bottom: TabBar(controller: _tabs, tabs: const [Tab(text: 'Income'), Tab(text: 'Expense')]),
      ),
      body: Column(children: [
        _MonthSummary(monthKey: (year: now.year, month: now.month)),
        Expanded(
          child: TabBarView(controller: _tabs, children: [
            for (final k in LedgerKind.values)
              _EntryList(kind: k, year: now.year, month: now.month, scope: k == LedgerKind.expense ? _scope : ExpenseScope.all, onScope: (s) => setState(() => _scope = s)),
          ]),
        ),
      ]),
      floatingActionButton: AnimatedBuilder(
        animation: _tabs.animation!,
        builder: (context, _) {
          final kind = _visible; // read ONCE, used for label, colour and action
          final income = kind == LedgerKind.income;
          return FloatingActionButton.extended(
            key: const Key('ledger-fab'),
            heroTag: 'ledger-fab',
            backgroundColor: income ? brand.income : brand.expense,
            foregroundColor: income ? brand.onIncome : brand.onExpense,
            icon: const Icon(Icons.add),
            label: Text(income ? 'Income' : 'Expense'),
            onPressed: () => _add(kind),
          );
        },
      ),
    );
  }
}

class _MonthSummary extends ConsumerWidget {
  const _MonthSummary({required this.monthKey});
  final LedgerMonthKey monthKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final m = ref.watch(ledgerMonthProvider(monthKey));
    final brand = context.brand;
    final t = Theme.of(context).textTheme;
    Widget figure(String label, String value, Color color) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.bodySmall),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(value, style: t.titleMedium?.copyWith(color: color, fontWeight: FontWeight.w700))),
          ]),
        );
    String plural(int n, String one, String many) => '$n ${n == 1 ? one : many}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: m.when(
            loading: () => const SizedBox(height: 64, child: Center(child: CircularProgressIndicator())),
            error: (e, _) => FriendlyError(e, compact: true, onRetry: () => ref.invalidate(ledgerMonthProvider(monthKey))),
            data: (d) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('This month · cash', style: t.titleMedium),
              const SizedBox(height: 8),
              Row(children: [
                figure('Cash in', d.cashIn.format(), brand.income),
                figure('Cash out', d.cashOut.format(), brand.expense),
                figure('Net cash', d.net.format(), d.net.isNegative ? brand.expense : brand.income),
              ]),
              const SizedBox(height: 8),
              Text('${plural(d.incomeCount, 'payment', 'payments')} · ${plural(d.expenseCount, 'expense', 'expenses')} · profit: see Reports · P&L', style: t.bodySmall),
            ]),
          ),
        ),
      ),
    );
  }
}

class _EntryList extends ConsumerWidget {
  const _EntryList({required this.kind, required this.year, required this.month, required this.scope, required this.onScope});
  final LedgerKind kind;
  final int year, month;
  final ExpenseScope scope;
  final ValueChanged<ExpenseScope> onScope;

  /// Fix 07: details + receipt photos of one row.
  Future<void> _open(BuildContext context, WidgetRef ref, LedgerEntry e) async {
    if (e.ownerType == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(e.title, style: Theme.of(c).textTheme.titleLarge),
            Text('${e.amount.format()} · ${[if (e.jobNumber != null) e.jobNumber!, if (e.method != null) e.method!, if (e.note != null) e.note!].join(' · ')}', style: Theme.of(c).textTheme.bodyMedium),
            const SizedBox(height: 16),
            ReceiptPhotos(ownerType: e.ownerType!, ownerId: e.id),
          ]),
        ),
      ),
    );
    if (context.mounted) ref.invalidate(ledgerEntriesProvider); // refresh the photo counts
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (kind, year, month, scope);
    final entries = ref.watch(ledgerEntriesProvider(key));
    final brand = context.brand;
    final color = kind == LedgerKind.income ? brand.income : brand.expense;
    return entries.when(
      loading: () => const SingleChildScrollView(physics: NeverScrollableScrollPhysics(), child: SkeletonList()),
      error: (e, _) => Center(child: FriendlyError(e, onRetry: () => ref.invalidate(ledgerEntriesProvider(key)))),
      data: (list) => Column(children: [
        if (kind == LedgerKind.expense)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Row(children: [
              for (final s in ExpenseScope.values)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(key: Key('scope-${s.name}'), label: Text(switch (s) { ExpenseScope.all => 'All', ExpenseScope.daily => 'Daily', ExpenseScope.monthly => 'Monthly', ExpenseScope.salary => 'Salary' }),
                      selected: scope == s, onSelected: (_) => onScope(s)),
                ),
            ]),
          ),
        Expanded(child: list.isEmpty
          ? Center(child: Text(kind == LedgerKind.income ? 'No income this month' : 'No expenses this month'))
          : ListView.separated(
              key: PageStorageKey('ledger-${kind.name}'),
              padding: const EdgeInsets.only(bottom: 96),
              itemCount: list.length,
              separatorBuilder: (_, __) => const Divider(height: 1, indent: 72),
              itemBuilder: (_, i) {
                final e = list[i];
                final d = '${e.date.year}-${e.date.month.toString().padLeft(2, '0')}-${e.date.day.toString().padLeft(2, '0')}';
                return ListTile(
                  onTap: () => _open(context, ref, e),
                  leading: CircleAvatar(backgroundColor: color.withValues(alpha: 0.12), child: Icon(kind == LedgerKind.income ? Icons.south_west : Icons.north_east, color: color)),
                  title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text([d, if (e.jobNumber != null) e.jobNumber!, if (e.type != null) e.type!, if (e.method != null) e.method!, if (e.note != null) e.note!].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Text(e.amount.format(), style: TextStyle(color: color, fontWeight: FontWeight.w700)),
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      if (e.receipts > 0) ...[Icon(Icons.attach_file, size: 13, color: brand.income), Text('${e.receipts}', style: const TextStyle(fontSize: 11)), const SizedBox(width: 6)],
                      if (e.finalized) const Text('final', style: TextStyle(fontSize: 11, color: Colors.black54)),
                    ]),
                  ]),
                );
              },
            )),
      ]),
    );
  }
}
