import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../../../core/calendar/ethiopian_date.dart';
import '../../../core/money/money.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/friendly_error.dart';
import '../domain/ledger_forms.dart';
import 'receipt_photos.dart';
import '../../../core/widgets/action_buttons.dart';
import '../../../core/feedback/feedback.dart';

final ledgerFormOptionsProvider = FutureProvider.autoDispose<FormOptions>((ref) => ref.watch(ledgerFormsRepositoryProvider).options());

enum ExpenseMode { daily, monthly }

/// Fix 07 — "+ Expense" (was "Not found: /ledger/new?kind=expense").
///  * Daily sheet: the owner's numbered list — Labor, Packers, Supervisor, Driver, Competitor, Jordan,
///    Stairs, Conveyor, Additional, Miscellaneous — plus Fuel for the work, with a live Total. One job,
///    one date, all lines saved together. Labor / Packers name the person paid (several people = several rows).
///  * Monthly: tiles with icons — Salary, Paints, Repair, Oil, House rent, Donation, Other … — then the
///    amount form. Salary goes to payroll (tax + pension computed), not to expenses, so P&L counts it once.
///  * After saving: add receipt photos / bank screenshots.
class NewExpenseScreen extends ConsumerStatefulWidget {
  const NewExpenseScreen({super.key, this.initialMode = ExpenseMode.daily, this.today});
  final ExpenseMode initialMode;
  final DateTime? today;

  @override
  ConsumerState<NewExpenseScreen> createState() => _NewExpenseScreenState();
}

class _NewExpenseScreenState extends ConsumerState<NewExpenseScreen> {
  late ExpenseMode _mode = widget.initialMode;
  List<SavedEntry>? _saved;

  @override
  Widget build(BuildContext context) {
    if (_saved != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Expense saved')),
        body: SavedEntriesView(entries: _saved!, onDone: () => Navigator.of(context).maybePop(true), onAnother: () => setState(() => _saved = null)),
      );
    }
    final opts = ref.watch(ledgerFormOptionsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('New expense')),
      body: opts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: FriendlyError(e, onRetry: () => ref.invalidate(ledgerFormOptionsProvider))),
        data: (o) {
          final modes = [if (o.canDaily) ExpenseMode.daily, if (o.canMonthly || o.canSalary) ExpenseMode.monthly];
          if (modes.isEmpty) return const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('You cannot record expenses.')));
          final mode = modes.contains(_mode) ? _mode : modes.first;
          return Column(children: [
            if (modes.length > 1)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<ExpenseMode>(
                    key: const Key('expense-mode'),
                    showSelectedIcon: false,
                    segments: const [ButtonSegment(value: ExpenseMode.daily, label: Text('Daily (job)'), icon: Icon(Icons.today)), ButtonSegment(value: ExpenseMode.monthly, label: Text('Monthly'), icon: Icon(Icons.calendar_month))],
                    selected: {mode},
                    onSelectionChanged: (s) => setState(() => _mode = s.first),
                  ),
                ),
              ),
            Expanded(
              child: mode == ExpenseMode.daily
                  ? DailySheet(options: o, today: widget.today, onSaved: (s) => setState(() => _saved = s))
                  : MonthlyExpenseForm(options: o, today: widget.today, onSaved: (s) => setState(() => _saved = [s])),
            ),
          ]);
        },
      ),
    );
  }
}

// ============================================================================ daily sheet
class DailySheet extends ConsumerStatefulWidget {
  const DailySheet({super.key, required this.options, required this.onSaved, this.today});
  final FormOptions options;
  final ValueChanged<List<SavedEntry>> onSaved;
  final DateTime? today;

  @override
  ConsumerState<DailySheet> createState() => _DailySheetState();
}

class _DailySheetState extends ConsumerState<DailySheet> {
  late DateTime _date;
  String? _jobId, _truckId;
  String _method = 'CASH';
  final _note = TextEditingController();
  late final List<SheetLine> _lines;
  late final List<ExpenseCategory> _more;
  bool _showMore = false, _saving = false;
  String? _problem;

  @override
  void initState() {
    super.initState();
    final n = widget.today ?? addisLocal(DateTime.now());
    _date = DateTime.utc(n.year, n.month, n.day);
    final split = dailySheetLines(widget.options.categories);
    _lines = [for (final c in split.main) SheetLine(category: c)];
    _more = split.more;
    if (widget.options.jobs.length == 1) {
      // only one job today: choose it (and its truck for fuel)
      _jobId = widget.options.jobs.single.id;
      _truckId = widget.options.jobs.single.vehicleId;
    }
  }

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  JobChoice? get _job => widget.options.jobs.where((j) => j.id == _jobId).firstOrNull;
  List<Person> get _people {
    final crew = _job?.crew ?? const <Person>[];
    return [...crew, ...widget.options.workers.where((w) => !crew.any((c) => c.id == w.id))];
  }

  void _pickJob(String? id) => setState(() {
        _jobId = id;
        _truckId = widget.options.jobs.where((j) => j.id == id).firstOrNull?.vehicleId ?? _truckId;
      });

  void _addPersonRow(SheetLine like) => setState(() {
        final i = _lines.lastIndexWhere((l) => l.category.id == like.category.id);
        _lines.insert(i + 1, SheetLine(category: like.category));
      });

  Future<void> _save() async {
    final problem = sheetProblem(_lines, jobId: _jobId, truckId: _truckId, jobRequired: widget.options.jobRequired);
    setState(() => _problem = problem);
    if (problem != null) return;
    setState(() => _saving = true);
    try {
      final saved = await ref.read(ledgerFormsRepositoryProvider).recordDailySheet(date: _date, method: _method, jobId: _jobId, truckId: _truckId, note: _note.text, lines: _lines);
      widget.onSaved(saved);
    } catch (e) {
      if (mounted) setState(() => _problem = FriendlyError.messageOf(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final scheme = Theme.of(context).colorScheme;
    final total = sheetTotal(_lines);
    final o = widget.options;
    final needsTruck = _lines.any((l) => l.filled && l.category.requiresVehicle);
    var n = 0;
    return Column(children: [
      Expanded(
        child: ListView(key: const Key('daily-sheet'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
          // date · job · paid by
          _DateField(date: _date, onPick: (d) => setState(() => _date = d)),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: const Key('sheet-job'),
            initialValue: _jobId,
            isExpanded: true,
            decoration: InputDecoration(labelText: o.jobRequired ? 'Job' : 'Job (needed for most lines)', border: const OutlineInputBorder()),
            items: [for (final j in o.jobs) DropdownMenuItem(value: j.id, child: Text('${j.number} · ${j.customer}', overflow: TextOverflow.ellipsis))],
            onChanged: _pickJob,
          ),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final m in const ['CASH', 'TELEBIRR', 'CBE_BIRR', 'BANK_TRANSFER'])
              ChoiceChip(label: Text(paymentMethods[m]!), selected: _method == m, onSelected: (_) => setState(() => _method = m)),
          ]),
          const SizedBox(height: 16),
          // the numbered sheet
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (var i = 0; i < _lines.length; i++) ...[
                  _SheetRow(
                    key: ValueKey(_lines[i]),
                    line: _lines[i],
                    number: (i > 0 && _lines[i - 1].category.id == _lines[i].category.id) ? null : ++n,
                    people: _people,
                    onChanged: () => setState(() => _problem = null),
                    onAddPerson: () => _addPersonRow(_lines[i]),
                  ),
                ],
                if (_more.isNotEmpty)
                  TextButton.icon(
                    key: const Key('more-lines'),
                    onPressed: () => setState(() => _showMore = !_showMore),
                    icon: Icon(_showMore ? Icons.expand_less : Icons.expand_more),
                    label: Text(_showMore ? 'Fewer lines' : 'More lines (bonuses, damage …)'),
                  ),
                if (_showMore)
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final c in _more.where((c) => !_lines.any((l) => l.category.id == c.id)))
                      ActionChip(avatar: Icon(categoryIcon(c.code), size: 18), label: Text(c.nameEn), onPressed: () => setState(() => _lines.add(SheetLine(category: c)))),
                  ]),
                const Divider(height: 24),
                Row(children: [
                  const SizedBox(width: 36),
                  Expanded(child: Text('Total', style: t.titleMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w800))),
                  Text(total.format(), key: const Key('sheet-total'), style: t.titleMedium?.copyWith(color: scheme.primary, fontWeight: FontWeight.w800)),
                ]),
              ]),
            ),
          ),
          if (needsTruck) ...[
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: const Key('sheet-truck'),
              initialValue: _truckId,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Fuel: which truck', border: OutlineInputBorder()),
              items: [for (final v in o.trucks) DropdownMenuItem(value: v.id, child: Text('${v.registration} · ${v.name}'))],
              onChanged: (v) => setState(() => _truckId = v),
            ),
          ],
          const SizedBox(height: 12),
          TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)', border: OutlineInputBorder())),
          if (_problem != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(_problem!, key: const Key('sheet-problem'), style: t.bodyMedium?.copyWith(color: scheme.error))),
        ]),
      ),
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Pressable(enabled: !_saving, child: FilledButton.icon(
            key: const Key('save-sheet'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: context.brand.expense, foregroundColor: context.brand.onExpense),
            onPressed: _saving ? null : _save,
            icon: BusyIcon(busy: _saving, icon: const Icon(Icons.north_east)),
            label: Text('Save · ${total.format()}'),
          )),
        ),
      ),
    ]);
  }
}

class _SheetRow extends StatefulWidget {
  const _SheetRow({super.key, required this.line, required this.number, required this.people, required this.onChanged, required this.onAddPerson});
  final SheetLine line;
  final int? number; // null = another person on the same line
  final List<Person> people;
  final VoidCallback onChanged, onAddPerson;

  @override
  State<_SheetRow> createState() => _SheetRowState();
}

class _SheetRowState extends State<_SheetRow> {
  late final _c = TextEditingController(text: widget.line.amount);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final l = widget.line;
    final c = l.category;
    final personal = const {'LABOR', 'PACKERS', 'SUPERVISOR', 'DRIVER'}.contains(c.code);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          SizedBox(
            width: 28,
            child: widget.number == null
                ? Icon(Icons.subdirectory_arrow_right, size: 18, color: scheme.outline)
                : CircleAvatar(radius: 13, backgroundColor: scheme.primary, child: Text('${widget.number}', style: TextStyle(color: scheme.onPrimary, fontSize: 12, fontWeight: FontWeight.w700))),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 5,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(c.isFuel ? 'Fuel for the work' : c.nameEn, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w600)),
              if (personal && widget.number != null) Text('payment or bonus', style: t.bodySmall),
            ]),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 4,
            child: TextField(
              key: Key('amount-${c.code}${widget.number == null ? '-extra' : ''}'),
              controller: _c,
              textAlign: TextAlign.end,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: const InputDecoration(isDense: true, hintText: '0', suffixText: 'ETB'),
              onChanged: (v) {
                l.amount = v;
                widget.onChanged();
              },
            ),
          ),
        ]),
        // Labor / Packers (and bonuses) must name who was paid
        if (c.requiresEmployee && l.filled)
          Padding(
            padding: const EdgeInsets.only(left: 36, top: 4),
            child: Row(children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: Key('person-${c.code}${widget.number == null ? '-extra' : ''}'),
                  initialValue: l.employeeId,
                  isExpanded: true,
                  decoration: const InputDecoration(isDense: true, labelText: 'Paid to', border: OutlineInputBorder()),
                  items: [for (final p in widget.people) DropdownMenuItem(value: p.id, child: Text(p.role == null ? p.name : '${p.name} · ${p.role!.toLowerCase()}', overflow: TextOverflow.ellipsis))],
                  onChanged: (v) {
                    setState(() => l.employeeId = v);
                    widget.onChanged();
                  },
                ),
              ),
              IconButton(tooltip: 'Another person', onPressed: widget.onAddPerson, icon: const Icon(Icons.person_add_alt)),
            ]),
          ),
      ]),
    );
  }
}

// ============================================================================ monthly
class MonthlyExpenseForm extends ConsumerStatefulWidget {
  const MonthlyExpenseForm({super.key, required this.options, required this.onSaved, this.today});
  final FormOptions options;
  final ValueChanged<SavedEntry> onSaved;
  final DateTime? today;

  @override
  ConsumerState<MonthlyExpenseForm> createState() => _MonthlyExpenseFormState();
}

const _salary = ExpenseCategory(id: 'salary', code: 'SALARY', nameEn: 'Salary', nameAm: 'ደመወዝ', scope: 'MONTHLY', kind: 'SALARY');

class _MonthlyExpenseFormState extends ConsumerState<MonthlyExpenseForm> {
  ExpenseCategory? _cat;
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController(), _vendor = TextEditingController(), _ref = TextEditingController(), _note = TextEditingController();
  final _litres = TextEditingController(), _price = TextEditingController(), _odo = TextEditingController(), _allow = TextEditingController();
  late DateTime _date;
  String _method = 'CASH';
  String? _truckId;
  Person? _employee;
  late int _year, _month;
  bool _paidNow = true, _saving = false;

  @override
  void initState() {
    super.initState();
    final n = widget.today ?? addisLocal(DateTime.now());
    _date = DateTime.utc(n.year, n.month, n.day);
    _year = n.year;
    _month = n.month;
  }

  @override
  void dispose() {
    for (final c in [_amount, _vendor, _ref, _note, _litres, _price, _odo, _allow]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fuelAmount() {
    final l = double.tryParse(_litres.text), p = double.tryParse(_price.text);
    if (l != null && p != null) _amount.text = (l * p).toStringAsFixed(2); // shown only; the server checks litres × price exactly
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final repo = ref.read(ledgerFormsRepositoryProvider);
    try {
      final c = _cat!;
      final SavedEntry saved;
      if (c.code == 'SALARY') {
        saved = await repo.recordSalary(employee: _employee!, year: _year, month: _month, gross: Money.parse(_amount.text.trim()),
            allowances: _allow.text.trim().isEmpty ? null : Money.parse(_allow.text.trim()), paidNow: _paidNow ? (method: _method, reference: _ref.text.trim()) : null);
      } else {
        saved = await repo.recordMonthlyExpense(
          category: c, amount: Money.parse(_amount.text.trim()), date: _date, method: _method, truckId: _truckId, vendor: _vendor.text, reference: _ref.text, note: _note.text,
          fuel: c.isFuel ? (litres: _litres.text.trim(), pricePerLitre: _price.text.trim(), odometerKm: int.parse(_odo.text.trim())) : null,
        );
      }
      widget.onSaved(saved);
    } catch (e) {
      if (mounted) context.feedback.showError(e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _money(String? v, {bool optional = false}) {
    final s = (v ?? '').trim();
    if (optional && s.isEmpty) return null;
    if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(s) || Money.parse(s) == Money.zero) return 'Enter the amount, e.g. 15000';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.options;
    if (_cat == null) {
      final tiles = [if (o.canSalary) _salary, if (o.canMonthly) ...o.monthly];
      return ListView(key: const Key('monthly-categories'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        Card(
          margin: EdgeInsets.zero,
          child: Column(children: [
            for (var i = 0; i < tiles.length; i++) ...[
              if (i > 0) const Divider(height: 1, indent: 76),
              _CategoryTile(category: tiles[i], onTap: () => setState(() {
                    _cat = tiles[i];
                    _truckId = null;
                  })),
            ],
          ]),
        ),
      ]);
    }
    final c = _cat!;
    final isSalary = c.code == 'SALARY';
    final t = Theme.of(context).textTheme;
    return Column(children: [
      Expanded(
        child: Form(
          key: _form,
          child: ListView(key: const Key('monthly-form'), padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
            Card(margin: EdgeInsets.zero, child: _CategoryTile(category: c, trailing: TextButton(onPressed: () => setState(() => _cat = null), child: const Text('Change')))),
            const SizedBox(height: 16),
            if (isSalary) ...[
              DropdownButtonFormField<Person>(
                key: const Key('salary-employee'),
                initialValue: _employee,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Employee', border: OutlineInputBorder()),
                items: [for (final p in o.salaried) DropdownMenuItem(value: p, child: Text(p.role == null ? p.name : '${p.name} · ${p.role!.toLowerCase()}', overflow: TextOverflow.ellipsis))],
                validator: (v) => v == null ? 'Choose the employee' : null,
                onChanged: (p) => setState(() {
                  _employee = p;
                  if (p?.monthlySalary != null) _amount.text = p!.monthlySalary!.toApi();
                }),
              ),
              const SizedBox(height: 12),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final back in const [1, 0])
                  ChoiceChip(
                    label: Text(_monthName(_shift(back))),
                    selected: (_year, _month) == _shift(back),
                    onSelected: (_) => setState(() {
                      final ym = _shift(back);
                      _year = ym.$1;
                      _month = ym.$2;
                    }),
                  ),
              ]),
              const SizedBox(height: 12),
            ],
            if (c.requiresVehicle) ...[
              DropdownButtonFormField<String>(
                key: const Key('monthly-truck'),
                initialValue: _truckId,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Truck', border: OutlineInputBorder()),
                items: [for (final v in o.trucks) DropdownMenuItem(value: v.id, child: Text('${v.registration} · ${v.name}'))],
                validator: (v) => v == null ? 'Choose the truck' : null,
                onChanged: (v) => setState(() {
                  _truckId = v;
                  final km = o.trucks.where((x) => x.id == v).firstOrNull?.odometerKm;
                  if (km != null && _odo.text.isEmpty) _odo.text = '$km';
                }),
              ),
              const SizedBox(height: 12),
            ],
            if (c.isFuel) ...[
              Row(children: [
                Expanded(child: _num(_litres, 'Litres', onChanged: _fuelAmount)),
                const SizedBox(width: 8),
                Expanded(child: _num(_price, 'Price / litre', suffix: 'ETB', onChanged: _fuelAmount)),
              ]),
              const SizedBox(height: 12),
              TextFormField(controller: _odo, keyboardType: TextInputType.number, inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(labelText: 'Odometer (km)', border: OutlineInputBorder()), validator: (v) => (v ?? '').isEmpty ? 'Enter the odometer' : null),
              const SizedBox(height: 12),
            ],
            TextFormField(
              key: const Key('monthly-amount'),
              controller: _amount,
              readOnly: c.isFuel,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: InputDecoration(labelText: isSalary ? 'Gross salary' : 'Amount', suffixText: 'ETB', border: const OutlineInputBorder(),
                  helperText: isSalary ? 'Income tax and pension are worked out for you' : (c.isFuel ? 'Litres × price' : null)),
              validator: (v) => _money(v),
            ),
            if (isSalary) ...[
              const SizedBox(height: 12),
              _num(_allow, 'Allowances (optional)', suffix: 'ETB', optional: true),
              SwitchListTile(contentPadding: EdgeInsets.zero, value: _paidNow, onChanged: (v) => setState(() => _paidNow = v), title: const Text('Paid now'), subtitle: const Text('Otherwise it is recorded as owed for the month')),
            ],
            if (!isSalary || _paidNow) ...[
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in const ['CASH', 'BANK_TRANSFER', 'TELEBIRR', 'CBE_BIRR'])
                  ChoiceChip(label: Text(paymentMethods[m]!), selected: _method == m, onSelected: (_) => setState(() => _method = m)),
              ]),
            ],
            const SizedBox(height: 12),
            if (!isSalary) ...[
              _DateField(date: _date, onPick: (d) => setState(() => _date = d)),
              const SizedBox(height: 12),
              TextFormField(controller: _vendor, decoration: const InputDecoration(labelText: 'Paid to / shop (optional)', border: OutlineInputBorder())),
              const SizedBox(height: 12),
            ],
            TextFormField(controller: _ref, decoration: InputDecoration(labelText: isSalary ? 'Bank reference (optional)' : 'Receipt number (optional)', border: const OutlineInputBorder())),
            if (!isSalary) ...[
              const SizedBox(height: 12),
              TextFormField(controller: _note, maxLines: 2, decoration: const InputDecoration(labelText: 'Note (optional)', border: OutlineInputBorder())),
            ],
            const SizedBox(height: 8),
            Text('You can add a photo of the receipt after saving.', style: t.bodySmall),
          ]),
        ),
      ),
      SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Pressable(enabled: !_saving, child: FilledButton.icon(
            key: const Key('save-monthly'),
            style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52), backgroundColor: context.brand.expense, foregroundColor: context.brand.onExpense),
            onPressed: _saving ? null : _save,
            icon: BusyIcon(busy: _saving, icon: const Icon(Icons.north_east)),
            label: Text(isSalary ? 'Save salary' : 'Save ${c.nameEn.toLowerCase()}'),
          )),
        ),
      ),
    ]);
  }

  (int, int) _shift(int back) => _monthFrom(widget.today ?? addisLocal(DateTime.now()), back);
  static (int, int) _monthFrom(DateTime d, int back) => d.month - back < 1 ? (d.year - 1, d.month - back + 12) : (d.year, d.month - back);
  static String _monthName((int, int) ym) => '${const ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'][ym.$2 - 1]} ${ym.$1}';

  Widget _num(TextEditingController c, String label, {String? suffix, VoidCallback? onChanged, bool optional = false}) => TextFormField(
        controller: c,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
        decoration: InputDecoration(labelText: label, suffixText: suffix, border: const OutlineInputBorder()),
        onChanged: onChanged == null ? null : (_) => setState(onChanged),
        validator: (v) => _money(v, optional: optional),
      );
}

/// The icon tile from the owner's screenshot, in the app's own colours.
class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.category, this.onTap, this.trailing});
  final ExpenseCategory category;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      key: Key('cat-${category.code}'),
      onTap: onTap,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      leading: Container(
        width: 48,
        height: 48,
        decoration: BoxDecoration(color: scheme.primary.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(12)),
        child: Icon(categoryIcon(category.code), color: scheme.primary, size: 26),
      ),
      title: Text(category.nameEn, style: Theme.of(context).textTheme.titleMedium),
      subtitle: category.code == 'SALARY' ? const Text('Employee, month — tax and pension computed') : null,
      trailing: trailing ?? (onTap == null ? null : const Icon(Icons.chevron_right)),
    );
  }
}

class _DateField extends StatelessWidget {
  const _DateField({required this.date, required this.onPick});
  final DateTime date;
  final ValueChanged<DateTime> onPick;

  @override
  Widget build(BuildContext context) {
    const mo = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final et = EthiopianDate.fromGregorian(date);
    return InkWell(
      key: const Key('expense-date'),
      onTap: () async {
        final d = await showDatePicker(context: context, initialDate: date, firstDate: DateTime.utc(2020), lastDate: DateTime.utc(2100));
        if (d != null) onPick(DateTime.utc(d.year, d.month, d.day));
      },
      child: InputDecorator(
        decoration: const InputDecoration(labelText: 'Date', border: OutlineInputBorder(), suffixIcon: Icon(Icons.edit_calendar)),
        child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: Text('${et.format(locale: 'en')}  ·  ${date.day} ${mo[date.month - 1]} ${date.year}', maxLines: 1)),
      ),
    );
  }
}
