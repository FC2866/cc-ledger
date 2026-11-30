import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/features/dashboard/domain/dashboard_summary.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

TransactionModel _tx({
  required int amountCents,
  required TransactionType type,
  required DateTime date,
  String id = 'tx',
}) {
  return TransactionModel.createFromCents(
    amountCents: amountCents,
    type: type,
    date: date.millisecondsSinceEpoch,
    id: id,
  );
}

void main() {
  group('summarizeMonth', () {
    test('只统计当月，跨月流水被排除', () {
      final DateTime month = DateTime(2026, 11);
      final List<TransactionModel> rows = <TransactionModel>[
        _tx(
            id: 'a',
            amountCents: 10000,
            type: TransactionType.expense,
            date: DateTime(2026, 11, 1)),
        _tx(
            id: 'b',
            amountCents: 50000,
            type: TransactionType.income,
            date: DateTime(2026, 11, 30, 23, 59)),
        _tx(
            id: 'c',
            amountCents: 99999,
            type: TransactionType.expense,
            date: DateTime(2026, 10, 31, 23, 59, 59)),
        _tx(
            id: 'd',
            amountCents: 88888,
            type: TransactionType.income,
            date: DateTime(2026, 12)),
      ];

      final DashboardSummary summary = summarizeMonth(rows, month: month);

      expect(summary.expenseCents, 10000);
      expect(summary.incomeCents, 50000);
      expect(summary.count, 2);
      expect(summary.netCents, 40000);
    });

    test('转账不计入收入/支出，也不计入笔数', () {
      final List<TransactionModel> rows = <TransactionModel>[
        _tx(
            id: 'a',
            amountCents: 30000,
            type: TransactionType.transfer,
            date: DateTime(2026, 11, 5)),
        _tx(
            id: 'b',
            amountCents: 2000,
            type: TransactionType.expense,
            date: DateTime(2026, 11, 6)),
      ];

      final DashboardSummary summary =
          summarizeMonth(rows, month: DateTime(2026, 11));

      expect(summary.incomeCents, 0);
      expect(summary.expenseCents, 2000);
      expect(summary.count, 1);
      expect(summary.netCents, -2000);
    });

    test('空列表返回零值且 isEmpty', () {
      final DashboardSummary summary = summarizeMonth(
        const <TransactionModel>[],
        month: DateTime(2026, 11),
      );
      expect(summary.incomeCents, 0);
      expect(summary.expenseCents, 0);
      expect(summary.count, 0);
      expect(summary.isEmpty, isTrue);
    });

    test('12 月窗口是 [12-01, 次年 01-01)，跨年归一化正确', () {
      final List<TransactionModel> rows = <TransactionModel>[
        _tx(
            id: 'a',
            amountCents: 700,
            type: TransactionType.income,
            date: DateTime(2026, 12, 31, 23, 59)),
        // 次年 1 月 1 日 00:00 已在窗口外（左闭右开）。
        _tx(
            id: 'b',
            amountCents: 900,
            type: TransactionType.income,
            date: DateTime(2027, 1, 1)),
      ];

      final DashboardSummary summary =
          summarizeMonth(rows, month: DateTime(2026, 12));

      expect(summary.incomeCents, 700);
      expect(summary.count, 1);
    });
  });

  group('totalBalanceCents', () {
    test('求和全部账户余额，含负数', () {
      final List<AccountModel> accounts = <AccountModel>[
        const AccountModel(
            id: 'a', name: '微信钱包', balanceCents: 15000, createdAt: 0),
        const AccountModel(
            id: 'b', name: '现金', balanceCents: -3500, createdAt: 0),
      ];
      expect(totalBalanceCents(accounts), 11500);
    });

    test('空账户列表为 0', () {
      expect(totalBalanceCents(const <AccountModel>[]), 0);
    });
  });
}
