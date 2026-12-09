import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/friendly_error.dart';
import '../domain/ledger_forms.dart';
import 'receipt_photos.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/feedback/feedback.dart';

/// Fix 07 — "+ Income": money received from a customer, registered when it is taken.
///   1. Which job or booking (search; things that still owe money first)
///   2. Advance · Partial · Full payment (full = the whole balance, filled in for you)
///   3. Amount, how it was paid (+ bank / Telebirr reference), when
///   4. Saved → add the bank screenshot / receipt photo
class NewIncomeScreen extends ConsumerStatefulWidget {
  const NewIncomeScreen({super.key, this.now});
  final DateTime? now;

  @override
  ConsumerState<NewIncomeScreen> createState() => _NewIncomeScreenState();
}

class _NewIncomeScreenState extends ConsumerState<NewIncomeScreen> {
  final _form = GlobalKey<FormState>();
  final _search = TextEditingController();
  final _amount = TextEditingController();
  final _ref = TextEditingController();
  final _note = TextEditingController();
  Timer? _debounce;
  List<PaymentTarget>? _targets;
  Object? _targetsError;
  PaymentTarget? _target;
  IncomeType _type = IncomeType.advance;
  String _method = 'CASH';
  late DateTime _receivedAt;
  bool _saving = false;
  String? _targetError;
  SavedEntry? _saved;

  @override
  void initState() {
    super.initState();
    _receivedAt = widget.now ?? DateTime.now();
    _load('');
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final c in [_search, _amount, _ref, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load(String q) async {
    try {
      final r = await ref.read(ledgerFormsRepositoryProvider).paymentTargets(q);
      if (mounted && _search.text == q) setState(() { _targets = r; _targetsError = null; });
    } catch (e) {
      if (mounted) setState(() => _targetsError = e);
    }
  }

  void _choose(PaymentTarget t) => setState(() {
        _target = t;
        _targetError = null;
        // a completed job that still owes money is usually being paid in full
        _type = t.isJob && (t.status == 'COMPLETED' || t.status == 'PENDING_APPROVAL') ? IncomeType.full : (t.paid == Money.zero ? IncomeType.advance : IncomeType.partial);
        if (_type == IncomeType.full) _amount.text = t.outstanding.toApi();
      });

  void _setType(IncomeType t) => setState(() {
        _type = t;
        if (t == IncomeType.full && _target != null) _amount.text = _target!.outstanding.toApi();
      });

  Future<void> _submit() async {
    final ok = _form.currentState!.validate();
    setState(() => _targetError = _target == null ? 'Choose the job or booking' : null);
    if (!ok || _target == null) return;
    setState(() => _saving = true);
    try {
      final saved = await ref.read(ledgerFormsRepositoryProvider).recordIncome(
            target: _target!, type: _type, method: _method, amount: Money.parse(_amount.text.trim()), reference: _ref.text, receivedAt: _receivedAt, note: _note.text);
      if (mounted) setState(() => _saved = saved);
    } catch (e) {
      if (mounted) context.feedback.showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_saved != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Income saved')),
        body: SavedEntriesView(entries: [_saved!], onDone: () => Navigator.of(context).maybePop(true)),
      );
    }
    final t = Theme.of(context).textTheme;
    final brand = context.brand;
    return Scaffold(
      appBar: AppBar(title: const Text('New income')),
      body: Form(
        key: _form,
        child: ListView(key: const Key('income-form'), padding: const EdgeInsets.fromLTRB(16, 8, 16, 24), children: [
          _Section('For which job or booking', child: _target == null ? _picker(t) : _chosen(t, brand)),
          _Section('Payment', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final it in IncomeType.values)
                if (it != IncomeType.full || _target == null || _target!.isJob)
                  ChoiceChip(key: Key('type-${it.name}'), label: Text(it.label()), selected: _type == it, onSelected: (_) => _setType(it)),
            ]),
            const SizedBox(height: 12),
            TextFormField(
              key: const Key('income-amount'),
              controller: _amount,
              readOnly: _type == IncomeType.full,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: InputDecoration(labelText: 'Amount received', suffixText: 'ETB', border: const OutlineInputBorder(),
                  helperText: _type == IncomeType.full ? 'The whole balance — the job will be fully paid' : null),
              validator: (v) {
                final s = (v ?? '').trim();
                if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s) || Money.parse(s) == Money.zero) return 'Enter the amount, e.g. 5000';
                final left = _target?.outstanding;
                if (left != null && (left - Money.parse(s)).isNegative) return 'More than the balance (${left.format()})';
                return null;
              },
            ),
          ])),
          _Section('How it was paid', child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in paymentMethods.entries) ChoiceChip(key: Key('method-${m.key}'), label: Text(m.value), selected: _method == m.key, onSelected: (_) => setState(() => _method = m.key)),
            ]),
            if (_method != 'CASH') ...[
              const SizedBox(height: 12),
              TextFormField(
                key: const Key('income-ref'),
                controller: _ref,
                decoration: const InputDecoration(labelText: 'Transaction / bank reference', border: OutlineInputBorder()),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Needed for bank and mobile payments' : null,
              ),
            ],
            const SizedBox(height: 12),
            InkWell(
              onTap: () async {
                final d = await showDatePicker(context: context, initialDate: _receivedAt, firstDate: DateTime(2020), lastDate: DateTime.now());
                if (d != null) setState(() => _receivedAt = DateTime(d.year, d.month, d.day, _receivedAt.hour, _receivedAt.minute));
              },
              child: InputDecorator(
                decoration: const InputDecoration(labelText: 'Received on', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit_calendar)),
                child: Text('${_receivedAt.year}-${_receivedAt.month.toString().padLeft(2, '0')}-${_receivedAt.day.toString().padLeft(2, '0')}'),
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(controller: _note, maxLines: 2, decoration: const InputDecoration(labelText: 'Note (optional)', border: OutlineInputBorder())),
          ])),
        ]),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Pressable(enabled: !_saving, child: FilledButton.icon(
            key: const Key('save-income'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: brand.income, foregroundColor: brand.onIncome),
            onPressed: _saving ? null : _submit,
            icon: BusyIcon(busy: _saving, icon: const Icon(Icons.south_west)),
            label: const Text('Save income'),
          )),
        ),
      ),
    );
  }

  Widget _picker(TextTheme t) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: const Key('target-search'),
          controller: _search,
          onChanged: (q) {
            _debounce?.cancel();
            _debounce = Timer(const Duration(milliseconds: 300), () => _load(q));
          },
          decoration: InputDecoration(labelText: 'Job number, booking or customer', prefixIcon: const Icon(Icons.search), border: const OutlineInputBorder(), errorText: _targetError),
        ),
        if (_targetsError != null) FriendlyError(_targetsError!, compact: true, onRetry: () => _load(_search.text)),
        if (_targets == null && _targetsError == null) const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
        for (final x in (_targets ?? const <PaymentTarget>[]).take(8))
          ListTile(
            key: Key('target-${x.number}'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 4),
            leading: Icon(x.isJob ? Icons.local_shipping_outlined : Icons.event_note_outlined),
            title: Text('${x.number} · ${x.customer}', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${_status(x.status)} · balance ${x.outstanding.format()}'),
            onTap: () => _choose(x),
          ),
        if (_targets != null && _targets!.isEmpty) Padding(padding: const EdgeInsets.all(8), child: Text('Nothing found', style: t.bodyMedium)),
      ]);

  Widget _chosen(TextTheme t, BrandColors brand) {
    final x = _target!;
    Widget fig(String label, Money v, Color? c) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: t.bodySmall),
            FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text(v.format(), style: t.titleSmall?.copyWith(color: c, fontWeight: FontWeight.w700))),
          ]),
        );
    return Card(
      key: const Key('chosen-target'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 4, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(child: Text('${x.number} · ${x.customer}', style: t.titleMedium)),
            IconButton(tooltip: 'Change', icon: const Icon(Icons.close), onPressed: () => setState(() { _target = null; _amount.clear(); })),
          ]),
          Text(_status(x.status), style: t.bodySmall),
          const SizedBox(height: 8),
          Row(children: [fig('Total', x.total, null), fig('Paid', x.paid, brand.income), fig('Balance', x.outstanding, x.outstanding == Money.zero ? brand.income : brand.expense)]),
        ]),
      ),
    );
  }

  static String _status(String s) => s.replaceAll('_', ' ').toLowerCase();
}

class _Section extends StatelessWidget {
  const _Section(this.title, {required this.child});
  final String title;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700, color: Theme.of(context).colorScheme.primary)),
          const SizedBox(height: 8),
          child,
        ]),
      );
}
