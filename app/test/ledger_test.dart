import 'package:flutter_test/flutter_test.dart';
import 'package:moving_ops/features/ledger/presentation/ledger_screen.dart';

void main() {
  test('ledger DTO keeps income, expenses and unfinalized advances', () {
    final d = LedgerData.fromJson({
      'summary': {'income': '1000.00', 'expense': '250.00', 'net': '750.00', 'incomeCount': 1, 'expenseCount': 1, 'advancesUnfinalized': '1000.00'},
      'capabilities': {'canRecordIncome': true, 'canRecordExpense': true},
      'income': [
        {'id': 'p1', 'kind': 'INCOME', 'date': '2026-11-22T09:00:00.000Z', 'amount': '1000.00', 'type': 'ADVANCE', 'method': 'CASH', 'customerName': 'Test Customer', 'jobNumber': 'JOB-000001', 'finalized': false, 'canReverse': true},
      ],
      'expenses': [
        {'id': 'e1', 'kind': 'EXPENSE', 'date': '2026-11-22T00:00:00.000Z', 'amount': '250.00', 'categoryName': 'Miscellaneous', 'canVoid': true},
      ],
    });
    expect(d.income.single.finalized, isFalse);
    expect(d.income.single.canReverse, isTrue);
    expect(d.expenses.single.categoryName, 'Miscellaneous');
    expect(d.summary['advancesUnfinalized'], '1000.00');
  });
}
