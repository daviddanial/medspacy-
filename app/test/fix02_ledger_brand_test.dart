import 'package:decimal/decimal.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/core/money/money.dart';
import 'package:moving_ops/core/theme/app_theme.dart';
import 'package:moving_ops/core/backend/providers.dart';
import 'package:moving_ops/features/ledger/domain/ledger.dart';
import 'package:moving_ops/features/ledger/presentation/ledger_screen.dart';

/// Bet Movers & Packers palette (sampled from the logo) — same values as brands/bet/brand.env.
const bet = BrandPalette(primary: Color(0xFF26405A), accent: Color(0xFFEB5529), positive: Color(0xFF236A5B), negative: Color(0xFFD03A2A), paper: Color(0xFFF0E7DD));

class FakeLedger implements LedgerRepository {
  @override
  Future<LedgerMonth> month(int y, int m) async => LedgerMonth(cashIn: Money.parse('1000'), cashOut: Money.parse('1250'), incomeCount: 1, expenseCount: 1);
  @override
  Future<List<LedgerEntry>> entries(LedgerKind k, int y, int m, {String? scope}) async => k == LedgerKind.income
      ? [LedgerEntry(id: 'i1', kind: k, title: 'Flow Test Two', date: DateTime(2026, 11, 22), amount: Money(Decimal.parse('1000')), jobNumber: 'JOB-000003', type: 'ADVANCE', method: 'CASH', finalized: true)]
      : [LedgerEntry(id: 'e1', kind: k, title: 'Miscellaneous', date: DateTime(2026, 11, 22), amount: Money(Decimal.parse('1250')), note: 'Ledger smoke test')];
}

Widget host({LedgerKind? initial, List<LedgerKind>? added, ProviderContainer? container}) {
  final child = MaterialApp(
    theme: buildTheme(bet),
    home: LedgerScreen(initialKind: initial, now: DateTime(2026, 11, 22), onAdd: (_, k) async => added?.add(k)),
  );
  return container == null
      ? ProviderScope(overrides: [ledgerRepositoryProvider.overrideWithValue(FakeLedger())], child: child)
      : UncontrolledProviderScope(container: container, child: child);
}

Finder fabText(String s) => find.descendant(of: find.byKey(const Key('ledger-fab')), matching: find.text(s));

void main() {
  group('ledger tab ↔ floating button stay in sync', () {
    testWidgets('opens on Income by default with an Income button', (t) async {
      await t.pumpWidget(host());
      await t.pumpAndSettle();
      expect(fabText('Income'), findsOneWidget);
      expect(find.text('Flow Test Two'), findsOneWidget);
    });

    testWidgets('tapping the Expense tab switches the button to Expense, and it adds an expense', (t) async {
      final added = <LedgerKind>[];
      await t.pumpWidget(host(added: added));
      await t.pumpAndSettle();
      await t.tap(find.text('Expense'));
      await t.pumpAndSettle();
      expect(fabText('Expense'), findsOneWidget);
      await t.tap(find.byKey(const Key('ledger-fab')));
      await t.pumpAndSettle();
      expect(added, [LedgerKind.expense]);
    });

    testWidgets('SWIPING to Expense also switches the button (the reported bug)', (t) async {
      final added = <LedgerKind>[];
      await t.pumpWidget(host(added: added));
      await t.pumpAndSettle();
      await t.fling(find.byType(TabBarView), const Offset(-500, 0), 1500);
      await t.pumpAndSettle();
      expect(find.text('Miscellaneous'), findsOneWidget); // expense list visible
      expect(fabText('Expense'), findsOneWidget);
      await t.tap(find.byKey(const Key('ledger-fab')));
      await t.pumpAndSettle();
      expect(added, [LedgerKind.expense]);
      // and back again
      await t.fling(find.byType(TabBarView), const Offset(500, 0), 1500);
      await t.pumpAndSettle();
      expect(fabText('Income'), findsOneWidget);
    });

    testWidgets('a half-way drag shows the button of the page that is mostly visible', (t) async {
      await t.pumpWidget(host());
      await t.pumpAndSettle();
      final g = await t.startGesture(t.getCenter(find.byType(TabBarView)));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(const Offset(-50, 0)); // finger moves 500 px left, past the middle, still down
        await t.pump(const Duration(milliseconds: 16));
      }
      expect(fabText('Expense'), findsOneWidget);
      await g.up();
      await t.pumpAndSettle();
      expect(fabText('Expense'), findsOneWidget);
    });

    testWidgets('opened from the expense card (?tab=expense) starts on Expense', (t) async {
      await t.pumpWidget(host(initial: LedgerKind.expense));
      await t.pumpAndSettle();
      expect(fabText('Expense'), findsOneWidget);
      expect(find.text('Miscellaneous'), findsOneWidget);
    });

    testWidgets('returning from the add form keeps the tab; reopening restores the last tab', (t) async {
      final container = ProviderContainer(overrides: [ledgerRepositoryProvider.overrideWithValue(FakeLedger())]);
      addTearDown(container.dispose);
      await t.pumpWidget(host(container: container, added: []));
      await t.pumpAndSettle();
      await t.tap(find.text('Expense'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('ledger-fab'))); // add form returns, data refreshes
      await t.pumpAndSettle();
      expect(fabText('Expense'), findsOneWidget);
      // leave and come back without an explicit tab
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(host(container: container));
      await t.pumpAndSettle();
      expect(fabText('Expense'), findsOneWidget);
    });

    testWidgets('summary is labelled as CASH (an advance is not profit) with correct plurals', (t) async {
      await t.pumpWidget(host());
      await t.pumpAndSettle();
      expect(find.text('Cash in'), findsOneWidget);
      expect(find.text('-250.00 ETB'), findsOneWidget);
      expect(find.textContaining('1 payment · 1 expense ·'), findsOneWidget);
    });
  });

  group('brand palette (Bet Movers & Packers)', () {
    test('text on brand colours is readable (WCAG ≥ 4.5 for body text)', () {
      final b = BrandColors.from(bet);
      expect(contrast(b.onIncome, bet.positive), greaterThanOrEqualTo(4.5));
      expect(contrast(b.onExpense, bet.negative), greaterThanOrEqualTo(4.5));
      expect(contrast(readableOn(bet.primary), bet.primary), greaterThanOrEqualTo(4.5));
      expect(contrast(b.income, Colors.white), greaterThanOrEqualTo(4.5));
      expect(contrast(b.expense, Colors.white), greaterThanOrEqualTo(4.5));
      expect(contrast(legibleOn(bet.primary, bet.paper), bet.paper), greaterThanOrEqualTo(4.5)); // navy title on cream app bar
    });

    test('orange accent gets the text colour that reads best', () {
      final on = readableOn(bet.accent);
      expect(contrast(on, bet.accent), greaterThanOrEqualTo(3.0)); // large text / button label
    });

    test('status colours are NOT brand-controlled', () {
      final t = buildTheme(bet);
      expect(t.extension<BrandColors>(), isNotNull);
      expect(AppColors.completedToday, const Color(0xFFD32F2F));
      expect(AppColors.completedEarlier, const Color(0xFF2E7D32));
    });

    test('server palette overrides build-time defaults; bad values are ignored', () {
      final p = BrandPalette.neutral.mergeJson({'primary': '#26405A', 'accent': 'orange', 'paper': '#F0E7DD'});
      expect(p.primary, bet.primary);
      expect(p.accent, BrandPalette.neutral.accent);
      expect(p.paper, bet.paper);
    });
  });
}
