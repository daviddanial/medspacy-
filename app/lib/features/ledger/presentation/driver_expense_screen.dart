import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/friendly_error.dart';
import '../domain/ledger_forms.dart';
import 'new_expense_screen.dart' show ledgerFormOptionsProvider;
import 'receipt_photos.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/feedback/feedback.dart';

final myExpensesProvider = FutureProvider.autoDispose<List<MyExpense>>((ref) => ref.watch(ledgerFormsRepositoryProvider).myExpenses());

/// Fix 09 — the DRIVER records what his truck costs: **Fuel** (for today's work), **Engine oil**,
/// **Repair**. Only for the truck he drives (the server checks), always sent for approval, then a
/// photo of the receipt. Below: "My expenses" with Waiting / Approved / Rejected.
class DriverExpenseScreen extends ConsumerStatefulWidget {
  const DriverExpenseScreen({super.key, this.today});
  final DateTime? today;
  @override
  ConsumerState<DriverExpenseScreen> createState() => _DriverExpenseScreenState();
}

class _DriverExpenseScreenState extends ConsumerState<DriverExpenseScreen> {
  ExpenseCategory? _cat;
  String? _truck;
  String _method = 'CASH';
  final _amount = TextEditingController(), _litres = TextEditingController(), _odo = TextEditingController(), _note = TextEditingController();
  final _form = GlobalKey<FormState>();
  bool _saving = false;
  SavedEntry? _saved;

  @override
  void dispose() {
    for (final c in [_amount, _litres, _odo, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  static String label(ExpenseCategory c) => switch (c.code) { 'FUEL_DAILY' => 'Fuel', 'ENGINE_OIL' => 'Engine oil', 'VEHICLE_REPAIR' => 'Repair', _ => c.nameEn };

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final n = widget.today ?? addisLocal(DateTime.now());
    final extra = [
      if (_litres.text.trim().isNotEmpty) '${_litres.text.trim()} L',
      if (_odo.text.trim().isNotEmpty) 'odometer ${_odo.text.trim()} km',
      if (_note.text.trim().isNotEmpty) _note.text.trim(),
    ].join(' · ');
    try {
      final s = await ref.read(ledgerFormsRepositoryProvider).recordMonthlyExpense(
            category: _cat!, amount: Money.parse(_amount.text.trim()), date: DateTime.utc(n.year, n.month, n.day), method: _method, truckId: _truck, note: extra);
      ref.invalidate(myExpensesProvider);
      if (mounted) setState(() => _saved = s);
    } catch (e) {
      if (mounted) context.feedback.showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _reset() => setState(() {
        _saved = null;
        _cat = null;
        for (final c in [_amount, _litres, _odo, _note]) {
          c.clear();
        }
      });

  @override
  Widget build(BuildContext context) {
    if (_saved != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Sent for approval')),
        body: SavedEntriesView(entries: [_saved!], onDone: () => Navigator.of(context).maybePop(), onAnother: _reset),
      );
    }
    final opts = ref.watch(ledgerFormOptionsProvider);
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Truck expense')),
      body: opts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: FriendlyError(e, onRetry: () => ref.invalidate(ledgerFormOptionsProvider))),
        data: (o) {
          final cats = o.categories.where((c) => const ['FUEL_DAILY', 'ENGINE_OIL', 'VEHICLE_REPAIR'].contains(c.code)).toList()
            ..sort((a, b) => const ['FUEL_DAILY', 'ENGINE_OIL', 'VEHICLE_REPAIR'].indexOf(a.code).compareTo(const ['FUEL_DAILY', 'ENGINE_OIL', 'VEHICLE_REPAIR'].indexOf(b.code)));
          if (o.trucks.isEmpty) {
            return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('No truck is linked to you today. Ask the office to put you on a job with a truck.', textAlign: TextAlign.center)));
          }
          _truck ??= o.trucks.first.id;
          return Form(
            key: _form,
            child: ListView(key: const Key('driver-expense'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
              Text('What did you pay for?', style: t.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: scheme.primary)),
              const SizedBox(height: 8),
              Row(children: [
                for (final c in cats)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Material(
                        color: _cat?.id == c.id ? scheme.primary : scheme.primary.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                        child: InkWell(
                          key: Key('drv-${c.code}'),
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => setState(() => _cat = c),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            child: Column(children: [
                              Icon(categoryIcon(c.code), size: 30, color: _cat?.id == c.id ? scheme.onPrimary : scheme.primary),
                              const SizedBox(height: 6),
                              FittedBox(child: Text(label(c), style: t.titleSmall?.copyWith(color: _cat?.id == c.id ? scheme.onPrimary : null))),
                            ]),
                          ),
                        ),
                      ),
                    ),
                  ),
              ]),
              if (_cat != null) ...[
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: _truck,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Truck', border: OutlineInputBorder()),
                  items: [for (final v in o.trucks) DropdownMenuItem(value: v.id, child: Text('${v.registration} · ${v.name}'))],
                  onChanged: (v) => setState(() => _truck = v),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  key: const Key('drv-amount'),
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
                  decoration: const InputDecoration(labelText: 'Amount paid', suffixText: 'ETB', border: OutlineInputBorder()),
                  validator: (v) => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch((v ?? '').trim()) && Money.parse(v!.trim()) != Money.zero ? null : 'Enter the amount, e.g. 2500',
                ),
                if (_cat!.isFuel) ...[
                  const SizedBox(height: 12),
                  Row(children: [
                    Expanded(child: TextFormField(controller: _litres, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Litres (optional)', border: OutlineInputBorder()))),
                    const SizedBox(width: 8),
                    Expanded(child: TextFormField(controller: _odo, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Odometer (km)', border: OutlineInputBorder()))),
                  ]),
                ],
                const SizedBox(height: 12),
                TextFormField(controller: _note, decoration: InputDecoration(labelText: _cat!.code == 'VEHICLE_REPAIR' ? 'What was repaired' : 'Note (optional)', border: const OutlineInputBorder()),
                    validator: (v) => _cat!.code == 'VEHICLE_REPAIR' && (v ?? '').trim().length < 3 ? 'Write what was repaired' : null),
                const SizedBox(height: 12),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  for (final m in const ['CASH', 'TELEBIRR', 'CBE_BIRR']) ChoiceChip(label: Text(paymentMethods[m]!), selected: _method == m, onSelected: (_) => setState(() => _method = m)),
                ]),
                const SizedBox(height: 16),
                Pressable(enabled: !_saving, child: FilledButton.icon(
                  key: const Key('drv-save'),
                  style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: context.brand.expense, foregroundColor: context.brand.onExpense),
                  onPressed: _saving ? null : _save,
                  icon: BusyIcon(busy: _saving, icon: const Icon(Icons.send)),
                  label: Text('Send ${label(_cat!).toLowerCase()} for approval'),
                )),
                Padding(padding: const EdgeInsets.only(top: 6), child: Text('After sending, add a photo of the receipt.', style: t.bodySmall)),
              ],
              const SizedBox(height: 24),
              Text('My expenses', style: t.titleMedium),
              const SizedBox(height: 4),
              const _MyExpensesList(),
            ]),
          );
        },
      ),
    );
  }
}

class _MyExpensesList extends ConsumerWidget {
  const _MyExpensesList();
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mine = ref.watch(myExpensesProvider);
    final brand = context.brand;
    return mine.when(
      loading: () => const LinearProgressIndicator(),
      error: (e, _) => FriendlyError(e, compact: true, onRetry: () => ref.invalidate(myExpensesProvider)),
      data: (list) => list.isEmpty
          ? const Padding(padding: EdgeInsets.all(8), child: Text('Nothing yet'))
          : Column(children: [
              for (final e in list.take(20))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(categoryIcon(e.categoryCode)),
                  title: Text('${e.category} · ${e.amount.format()}'),
                  subtitle: Text([ '${e.date.day}/${e.date.month}', if (e.vehicle != null) e.vehicle!, if (e.receipts > 0) '${e.receipts} receipt${e.receipts == 1 ? '' : 's'}', if (e.rejectionReason != null) e.rejectionReason! ].join(' · ')),
                  trailing: Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(switch (e.status) { 'APPROVED' => 'Approved', 'REJECTED' => 'Rejected', 'VOIDED' => 'Cancelled', _ => 'Waiting' }),
                    backgroundColor: switch (e.status) { 'APPROVED' => brand.income.withValues(alpha: .15), 'REJECTED' => brand.expense.withValues(alpha: .15), _ => null },
                  ),
                  onTap: () => showModalBottomSheet<void>(
                    context: context,
                    showDragHandle: true,
                    builder: (_) => SafeArea(child: Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), child: ReceiptPhotos(ownerType: 'EXPENSE', ownerId: e.id))),
                  ),
                ),
            ]),
    );
  }
}
