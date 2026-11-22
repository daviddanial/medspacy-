import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/backend/providers.dart';
import '../../../core/money/money.dart';

class LedgerEntry {
  const LedgerEntry({
    required this.id, required this.kind, required this.date, required this.amount,
    this.type, this.method, this.reference, this.customerName, this.jobNumber,
    this.jobStatus, this.finalized = true, this.categoryName, this.vendor,
    this.description, this.status, this.canReverse = false, this.canVoid = false,
  });
  final String id;
  final String kind; // INCOME | EXPENSE
  final DateTime date;
  final String amount;
  final String? type;
  final String? method;
  final String? reference;
  final String? customerName;
  final String? jobNumber;
  final String? jobStatus;
  final bool finalized;
  final String? categoryName;
  final String? vendor;
  final String? description;
  final String? status;
  final bool canReverse;
  final bool canVoid;

  factory LedgerEntry.fromJson(Map<String, dynamic> j) => LedgerEntry(
        id: j['id'] as String,
        kind: j['kind'] as String,
        date: DateTime.parse(j['date'] as String),
        amount: '${j['amount']}',
        type: j['type'] as String?,
        method: j['method'] as String?,
        reference: j['reference'] as String?,
        customerName: j['customerName'] as String?,
        jobNumber: j['jobNumber'] as String?,
        jobStatus: j['jobStatus'] as String?,
        finalized: (j['finalized'] as bool?) ?? true,
        categoryName: j['categoryName'] as String?,
        vendor: j['vendor'] as String?,
        description: j['description'] as String?,
        status: j['status'] as String?,
        canReverse: (j['canReverse'] as bool?) ?? false,
        canVoid: (j['canVoid'] as bool?) ?? false,
      );
}

class LedgerData {
  const LedgerData({required this.income, required this.expenses, required this.summary, required this.capabilities});
  final List<LedgerEntry> income;
  final List<LedgerEntry> expenses;
  final Map<String, dynamic> summary;
  final Map<String, dynamic> capabilities;

  factory LedgerData.fromJson(Map<String, dynamic> j) => LedgerData(
        income: (j['income'] as List).cast<Map<String, dynamic>>().map(LedgerEntry.fromJson).toList(),
        expenses: (j['expenses'] as List).cast<Map<String, dynamic>>().map(LedgerEntry.fromJson).toList(),
        summary: (j['summary'] as Map).cast<String, dynamic>(),
        capabilities: (j['capabilities'] as Map).cast<String, dynamic>(),
      );
}

final ledgerProvider = FutureProvider.autoDispose<LedgerData>((ref) async {
  final r = await ref.watch(apiClientProvider).dio.get<Map<String, dynamic>>('/ledger');
  return LedgerData.fromJson(r.data!);
});

class LedgerScreen extends ConsumerWidget {
  const LedgerScreen({super.key, this.initialTab = 0});
  final int initialTab;

  Future<void> _logout(WidgetRef ref) async {
    await ref.read(authRepositoryProvider).logout();
    ref.read(sessionProvider.notifier).state = null;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final data = ref.watch(ledgerProvider);
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab.clamp(0, 1),
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Ledger'),
          bottom: const TabBar(tabs: [Tab(text: 'Income'), Tab(text: 'Expense')]),
          actions: [
            PopupMenuButton<String>(
              tooltip: 'Account menu',
              onSelected: (v) { if (v == 'logout') _logout(ref); },
              itemBuilder: (_) => const [PopupMenuItem(value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('Sign out')))],
            ),
          ],
        ),
        body: data.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text('$e'))]),
          data: (d) => Column(children: [
            _SummaryCard(summary: d.summary),
            Expanded(child: TabBarView(children: [
              _EntryList(entries: d.income, isIncome: true),
              _EntryList(entries: d.expenses, isIncome: false),
            ])),
          ]),
        ),
        floatingActionButton: data.maybeWhen(
          data: (d) => Builder(builder: (context) {
            final tab = DefaultTabController.of(context).index;
            final can = tab == 0 ? d.capabilities['canRecordIncome'] == true : d.capabilities['canRecordExpense'] == true;
            if (!can) return const SizedBox.shrink();
            return FloatingActionButton.extended(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => tab == 0 ? const _AddIncomeDialog() : const _AddExpenseDialog(),
              ),
              icon: const Icon(Icons.add),
              label: Text(tab == 0 ? 'Income' : 'Expense'),
              backgroundColor: tab == 0 ? Colors.green.shade700 : Colors.red.shade700,
              foregroundColor: Colors.white,
            );
          }),
          orElse: () => const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary});
  final Map<String, dynamic> summary;
  @override
  Widget build(BuildContext context) {
    final income = Money.parse('${summary['income']}');
    final expense = Money.parse('${summary['expense']}');
    final net = Money.parse('${summary['net']}');
    final locale = Localizations.localeOf(context).languageCode;
    return Card(
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('This month', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: _Metric(label: 'Income', value: income.format(locale: locale), color: Colors.green.shade700)),
            Expanded(child: _Metric(label: 'Expense', value: expense.format(locale: locale), color: Colors.red.shade700)),
            Expanded(child: _Metric(label: 'Net', value: net.format(locale: locale), color: net.isNegative ? Colors.red : Colors.black87)),
          ]),
          const SizedBox(height: 10),
          Text('${summary['incomeCount']} income · ${summary['expenseCount']} expenses', style: Theme.of(context).textTheme.bodySmall),
          if (Money.parse('${summary['advancesUnfinalized']}').value > Money.zero.value)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Advances on unfinalized moves: ${Money.parse('${summary['advancesUnfinalized']}').format(locale: locale)}',
                  style: TextStyle(color: Colors.orange.shade900, fontWeight: FontWeight.w600)),
            ),
        ]),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value, required this.color});
  final String label;
  final String value;
  final Color color;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 2),
        FittedBox(fit: BoxFit.scaleDown, child: Text(value, style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 16))),
      ]);
}

class _EntryList extends ConsumerWidget {
  const _EntryList({required this.entries, required this.isIncome});
  final List<LedgerEntry> entries;
  final bool isIncome;

  Future<void> _reverse(BuildContext context, WidgetRef ref, LedgerEntry e) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Reverse payment'),
        content: TextField(controller: reason, decoration: const InputDecoration(labelText: 'Reason (required)'), maxLines: 2),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, reason.text.trim().length >= 5), child: const Text('Reverse'))],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(apiClientProvider).dio.post<void>('/payments/${e.id}/reverse', data: {'reason': reason.text.trim()});
      ref.invalidate(ledgerProvider);
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payment reversed.')));
    } catch (err) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$err')));
    }
  }

  Future<void> _void(BuildContext context, WidgetRef ref, LedgerEntry e) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Void expense'),
        content: TextField(controller: reason, decoration: const InputDecoration(labelText: 'Reason (required)'), maxLines: 2),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(c, reason.text.trim().length >= 5), child: const Text('Void'))],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(apiClientProvider).dio.post<void>('/expenses/${e.id}/void', data: {'reason': reason.text.trim()});
      ref.invalidate(ledgerProvider);
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Expense voided.')));
    } catch (err) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$err')));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = Localizations.localeOf(context).languageCode;
    if (entries.isEmpty) return ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No entries this month.')))]);
    return RefreshIndicator(
      onRefresh: () => ref.refresh(ledgerProvider.future),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 96),
        itemCount: entries.length,
        separatorBuilder: (_, __) => const Divider(height: 1),
        itemBuilder: (_, i) {
          final e = entries[i];
          final title = isIncome ? (e.customerName ?? 'Customer') : (e.categoryName ?? 'Expense');
          final sub = isIncome
              ? [e.type, e.method, e.jobNumber, if (e.finalized) 'finalized' else 'unfinalized'].where((x) => x != null && '$x'.isNotEmpty).join(' · ')
              : [e.description, e.vendor, e.jobNumber].where((x) => x != null && '$x'.isNotEmpty).join(' · ');
          return ListTile(
            leading: CircleAvatar(
              backgroundColor: (isIncome ? Colors.green : Colors.red).shade50,
              child: Icon(isIncome ? Icons.south_west : Icons.north_east, color: isIncome ? Colors.green.shade800 : Colors.red.shade800),
            ),
            title: Text(title),
            subtitle: Text('${_date(e.date)}${sub.isEmpty ? '' : ' · $sub'}${isIncome && !e.finalized ? '  ⚠' : ''}'),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text(Money.parse(e.amount).format(locale: locale), style: TextStyle(color: isIncome ? Colors.green.shade800 : Colors.red.shade800, fontWeight: FontWeight.bold)),
              if ((isIncome && e.canReverse) || (!isIncome && e.canVoid))
                PopupMenuButton<String>(
                  onSelected: (v) { if (v == 'reverse') _reverse(context, ref, e); if (v == 'void') _void(context, ref, e); },
                  itemBuilder: (_) => [PopupMenuItem(value: isIncome ? 'reverse' : 'void', child: Text(isIncome ? 'Reverse payment' : 'Void expense'))],
                ),
            ]),
          );
        },
      ),
    );
  }

  static String _date(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

class _JobChoice {
  const _JobChoice(this.id, this.label);
  final String id;
  final String label;
}

Future<List<_JobChoice>> _loadJobs(WidgetRef ref) async {
  final r = await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>('/jobs', queryParameters: {'pageSize': 100});
  return (r.data!['items'] as List).cast<Map<String, dynamic>>().map((j) {
    final customer = (j['customer'] as Map?)?.cast<String, dynamic>();
    final outstanding = j['outstanding'];
    return _JobChoice(j['id'] as String, '${j['number']} · ${customer?['fullName'] ?? ''}${outstanding == null ? '' : ' · due ${outstanding}'}');
  }).toList();
}

class _AddIncomeDialog extends ConsumerStatefulWidget {
  const _AddIncomeDialog();
  @override
  ConsumerState<_AddIncomeDialog> createState() => _AddIncomeDialogState();
}

class _AddIncomeDialogState extends ConsumerState<_AddIncomeDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _ref = TextEditingController();
  final _notes = TextEditingController();
  String _type = 'ADVANCE';
  String _method = 'CASH';
  String? _jobId;
  bool _busy = false;
  String? _error;

  @override
  void dispose() { _amount.dispose(); _ref.dispose(); _notes.dispose(); super.dispose(); }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _jobId == null) {
      setState(() => _error = _jobId == null ? 'Select the job this payment belongs to.' : null);
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiClientProvider).dio.post<void>('/payments', data: {
        'jobId': _jobId, 'type': _type, 'method': _method, 'amount': _amount.text.trim(),
        if (_ref.text.trim().isNotEmpty) 'transactionRef': _ref.text.trim(),
        'receivedAt': DateTime.now().toUtc().toIso8601String(),
        if (_notes.text.trim().isNotEmpty) 'notes': _notes.text.trim(),
        'operationId': const Uuid().v4(),
      });
      ref.invalidate(ledgerProvider);
      if (mounted) Navigator.of(context).pop();
    } on AppFailure catch (e) {
      setState(() => _error = e.message);
    } on DioException catch (e) {
      setState(() => _error = mapDioError(e).message);
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add income'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
        FutureBuilder<List<_JobChoice>>(
          future: _loadJobs(ref),
          builder: (c, snap) => DropdownButtonFormField<String>(
            initialValue: _jobId,
            decoration: const InputDecoration(labelText: 'Job / customer'),
            items: (snap.data ?? const <_JobChoice>[]).map((j) => DropdownMenuItem(value: j.id, child: Text(j.label, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: (v) => setState(() => _jobId = v),
            validator: (v) => v == null ? 'Select a job' : null,
          ),
        ),
        TextFormField(controller: _amount, decoration: const InputDecoration(labelText: 'Amount (ETB)'), keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: (v) => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch((v ?? '').trim()) ? null : 'Enter a valid amount'),
        DropdownButtonFormField<String>(initialValue: _type, decoration: const InputDecoration(labelText: 'Payment type'), items: const [DropdownMenuItem(value: 'ADVANCE', child: Text('Advance')), DropdownMenuItem(value: 'PARTIAL', child: Text('Partial')), DropdownMenuItem(value: 'FINAL', child: Text('Final'))], onChanged: (v) => setState(() => _type = v ?? _type)),
        DropdownButtonFormField<String>(initialValue: _method, decoration: const InputDecoration(labelText: 'Method'), items: const [DropdownMenuItem(value: 'CASH', child: Text('Cash')), DropdownMenuItem(value: 'TELEBIRR', child: Text('Telebirr')), DropdownMenuItem(value: 'CBE_BIRR', child: Text('CBE Birr')), DropdownMenuItem(value: 'BANK_TRANSFER', child: Text('Bank transfer')), DropdownMenuItem(value: 'OTHER', child: Text('Other'))], onChanged: (v) => setState(() => _method = v ?? _method)),
        if (_method != 'CASH') TextFormField(controller: _ref, decoration: const InputDecoration(labelText: 'Transaction reference'), validator: (v) => (v ?? '').trim().isEmpty ? 'Required for non-cash' : null),
        TextFormField(controller: _notes, decoration: const InputDecoration(labelText: 'Note (optional)'), maxLines: 2),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ])))),
      actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: _busy ? null : _save, child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'))],
    );
  }
}

class _ExpenseCategory {
  const _ExpenseCategory(this.id, this.name, this.kind);
  final String id;
  final String name;
  final String kind;
}

class _AddExpenseDialog extends ConsumerStatefulWidget {
  const _AddExpenseDialog();
  @override
  ConsumerState<_AddExpenseDialog> createState() => _AddExpenseDialogState();
}

class _AddExpenseDialogState extends ConsumerState<_AddExpenseDialog> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _description = TextEditingController();
  String? _categoryId;
  String _method = 'CASH';
  String? _jobId;
  DateTime _date = DateTime.now();
  bool _busy = false;
  String? _error;

  @override
  void dispose() { _amount.dispose(); _description.dispose(); super.dispose(); }

  Future<List<_ExpenseCategory>> _categories() async {
    final r = await ref.read(apiClientProvider).dio.get<List<dynamic>>('/expenses/categories');
    return r.data!.cast<Map<String, dynamic>>().where((c) =>
        c['isActive'] != false &&
        c['kind'] != 'FUEL' &&
        c['requiresEmployee'] != true &&
        c['requiresVehicle'] != true &&
        c['requiresJob'] != true &&
        c['requiresReceiptAbove'] == null).map((c) => _ExpenseCategory(c['id'] as String, '${c['nameEn']}', '${c['kind']}')).toList();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate() || _categoryId == null) {
      setState(() => _error = _categoryId == null ? 'Select a category.' : null);
      return;
    }
    setState(() { _busy = true; _error = null; });
    try {
      await ref.read(apiClientProvider).dio.post<void>('/expenses', data: {
        'categoryId': _categoryId, 'amount': _amount.text.trim(),
        'expenseDate': '${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
        'paymentMethod': _method,
        if (_jobId != null) 'jobId': _jobId,
        if (_description.text.trim().isNotEmpty) 'description': _description.text.trim(),
        'operationId': const Uuid().v4(),
      });
      ref.invalidate(ledgerProvider);
      if (mounted) Navigator.of(context).pop();
    } on AppFailure catch (e) {
      setState(() => _error = e.message);
    } on DioException catch (e) {
      setState(() => _error = mapDioError(e).message);
    } finally { if (mounted) setState(() => _busy = false); }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Add expense'),
      content: SizedBox(width: 440, child: SingleChildScrollView(child: Form(key: _form, child: Column(mainAxisSize: MainAxisSize.min, children: [
        FutureBuilder<List<_ExpenseCategory>>(
          future: _categories(),
          builder: (c, snap) => DropdownButtonFormField<String>(
            initialValue: _categoryId,
            decoration: const InputDecoration(labelText: 'Category'),
            items: (snap.data ?? const <_ExpenseCategory>[]).map((e) => DropdownMenuItem(value: e.id, child: Text(e.name))).toList(),
            onChanged: (v) => setState(() => _categoryId = v),
            validator: (v) => v == null ? 'Select a category' : null,
          ),
        ),
        TextFormField(controller: _amount, decoration: const InputDecoration(labelText: 'Amount (ETB)'), keyboardType: const TextInputType.numberWithOptions(decimal: true), validator: (v) => RegExp(r'^\d+(\.\d{1,2})?$').hasMatch((v ?? '').trim()) ? null : 'Enter a valid amount'),
        Row(children: [
          Expanded(child: Text('Date: ${_date.year}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}')),
          TextButton.icon(onPressed: _busy ? null : () async {
            final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 1)));
            if (d != null) setState(() => _date = d);
          }, icon: const Icon(Icons.calendar_month), label: const Text('Change')),
        ]),
        DropdownButtonFormField<String>(initialValue: _method, decoration: const InputDecoration(labelText: 'Method'), items: const [DropdownMenuItem(value: 'CASH', child: Text('Cash')), DropdownMenuItem(value: 'TELEBIRR', child: Text('Telebirr')), DropdownMenuItem(value: 'CBE_BIRR', child: Text('CBE Birr')), DropdownMenuItem(value: 'BANK_TRANSFER', child: Text('Bank transfer')), DropdownMenuItem(value: 'OTHER', child: Text('Other'))], onChanged: (v) => setState(() => _method = v ?? _method)),
        FutureBuilder<List<_JobChoice>>(
          future: _loadJobs(ref),
          builder: (c, snap) => DropdownButtonFormField<String>(
            initialValue: _jobId,
            decoration: const InputDecoration(labelText: 'Job (optional)'),
            items: (snap.data ?? const <_JobChoice>[]).map((j) => DropdownMenuItem(value: j.id, child: Text(j.label, overflow: TextOverflow.ellipsis))).toList(),
            onChanged: (v) => setState(() => _jobId = v),
          ),
        ),
        TextFormField(controller: _description, decoration: const InputDecoration(labelText: 'Description (optional)'), maxLines: 2),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
      ])))),
      actions: [TextButton(onPressed: _busy ? null : () => Navigator.pop(context), child: const Text('Cancel')), FilledButton(onPressed: _busy ? null : _save, child: _busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('Save'))],
    );
  }
}
