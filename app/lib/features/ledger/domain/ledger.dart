import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money/money.dart';

enum LedgerKind { income, expense }

LedgerKind? ledgerKindFromQuery(String? q) => switch (q) { 'income' => LedgerKind.income, 'expense' => LedgerKind.expense, _ => null };

class LedgerEntry {
  const LedgerEntry({required this.id, required this.kind, required this.title, required this.date, required this.amount, this.jobNumber, this.method, this.type, this.note, this.finalized = false,
      this.ownerType, this.scope, this.categoryCode, this.receipts = 0});
  final String id;
  final LedgerKind kind;
  final String title; // customer (income) or category (expense)
  final DateTime date; // Addis-local calendar date
  final Money amount;
  final String? jobNumber, method, type, note; // type: ADVANCE / PARTIAL / FINAL for income
  final bool finalized; // approved => immutable: only "Reverse" is offered, never edit/delete
  // Fix 07
  final String? ownerType; // PAYMENT | EXPENSE | SALARY_PAYMENT — receipt photos attach to it
  final String? scope; // DAILY | MONTHLY | SALARY (expenses)
  final String? categoryCode;
  final int receipts; // photos attached
}

/// Fix 07 — the Expense tab filter (dashboard "Daily expenses" / "Monthly expenses" open it pre-set).
enum ExpenseScope { all, daily, monthly, salary }

ExpenseScope expenseScopeFromQuery(String? q) => switch (q) { 'daily' => ExpenseScope.daily, 'monthly' => ExpenseScope.monthly, 'salary' => ExpenseScope.salary, _ => ExpenseScope.all };

/// CASH basis: money that came in / went out this month. It is NOT profit — an advance is cash in
/// but not revenue (MASTER_PROMPT §7). The P&L report is the place for profit.
class LedgerMonth {
  const LedgerMonth({required this.cashIn, required this.cashOut, required this.incomeCount, required this.expenseCount});
  final Money cashIn, cashOut;
  final int incomeCount, expenseCount;
  Money get net => cashIn - cashOut;
}

abstract interface class LedgerRepository {
  Future<LedgerMonth> month(int year, int month);
  /// [scope] = 'daily' | 'monthly' (monthly includes salaries) | 'salary'; null = everything.
  Future<List<LedgerEntry>> entries(LedgerKind kind, int year, int month, {String? scope});
}

// Fix 05: `ledgerRepositoryProvider` now lives in core/backend/providers.dart with the other
// repositories (REST by default) — it no longer throws "override ledgerRepositoryProvider".

/// Last tab the user looked at (kept for the session) — used when the ledger is opened without an explicit tab.
final lastLedgerKindProvider = StateProvider<LedgerKind>((_) => LedgerKind.income);
