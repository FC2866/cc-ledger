import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/domain/transaction_grouper.dart';

/// 日期分组的纯函数契约。
///
/// 这里不碰数据库、不碰 Flutter —— 分组逻辑是这个功能里最容易算错的部分
/// （本地自然日 vs UTC 日、保序、转账不进净额），值得单独钉死。
void main() {
  TransactionModel tx({
    required String id,
    required int amountCents,
    TransactionType type = TransactionType.expense,
    required int date,
    String? categoryId,
  }) {
    return TransactionModel(
      id: id,
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      accountId: 'acc-a',
      date: date,
      createdAt: date,
      updatedAt: date,
    );
  }

  int at(int year, int month, int day, [int hour = 12]) =>
      DateTime(year, month, day, hour).millisecondsSinceEpoch;

  group('groupTransactionsByDay', () {
    test('空列表返回空分组，不抛错', () {
      expect(groupTransactionsByDay(const <TransactionModel>[]), isEmpty);
    });

    test('同一自然日的多笔归到一组，跨日拆开', () {
      final List<TransactionModel> rows = <TransactionModel>[
        tx(id: 't1', amountCents: 1000, date: at(2026, 11, 28, 21)),
        tx(id: 't2', amountCents: 2000, date: at(2026, 11, 28, 8)),
        tx(id: 't3', amountCents: 3000, date: at(2026, 11, 27, 23)),
      ];

      final List<TransactionDayGroup> groups = groupTransactionsByDay(rows);

      expect(groups, hasLength(2));
      expect(
          groups[0].dayStartMs, DateTime(2026, 11, 28).millisecondsSinceEpoch);
      expect(groups[0].count, 2);
      expect(
          groups[1].dayStartMs, DateTime(2026, 11, 27).millisecondsSinceEpoch);
      expect(groups[1].count, 1);
    });

    test('输入顺序即输出顺序，日内不重排', () {
      // DAO 已按 date DESC, created_at DESC 排好，分组只归并不排序。
      final List<TransactionModel> rows = <TransactionModel>[
        tx(id: 'late', amountCents: 100, date: at(2026, 11, 28, 23)),
        tx(id: 'early', amountCents: 200, date: at(2026, 11, 28, 1)),
      ];

      final TransactionDayGroup group = groupTransactionsByDay(rows).single;

      expect(
        group.transactions.map((TransactionModel t) => t.id).toList(),
        <String>['late', 'early'],
      );
    });

    test('23:59 与次日 00:00 落在不同分组（本地自然日边界）', () {
      final DateTime lastMoment = DateTime(2026, 11, 28, 23, 59, 59, 999);
      final DateTime firstMoment = DateTime(2026, 11, 29);

      final List<TransactionDayGroup> groups =
          groupTransactionsByDay(<TransactionModel>[
        tx(id: 'a', amountCents: 100, date: lastMoment.millisecondsSinceEpoch),
        tx(id: 'b', amountCents: 100, date: firstMoment.millisecondsSinceEpoch),
      ]);

      expect(groups, hasLength(2));
    });

    test('分组内交易列表不可变（防止 UI 误改共享数据）', () {
      final TransactionDayGroup group =
          groupTransactionsByDay(<TransactionModel>[
        tx(id: 't1', amountCents: 100, date: at(2026, 11, 28)),
      ]).single;

      expect(
        () => group.transactions.add(
          tx(id: 't2', amountCents: 100, date: at(2026, 11, 28)),
        ),
        throwsUnsupportedError,
      );
    });
  });

  group('TransactionDayGroup 汇总', () {
    test('净额 = 收入 - 支出，转账记 0', () {
      final TransactionDayGroup group =
          groupTransactionsByDay(<TransactionModel>[
        tx(
            id: 'in',
            amountCents: 50000,
            type: TransactionType.income,
            date: at(2026, 11, 28)),
        tx(
            id: 'out',
            amountCents: 20000,
            type: TransactionType.expense,
            date: at(2026, 11, 28)),
        tx(
          id: 'move',
          amountCents: 90000,
          type: TransactionType.transfer,
          date: at(2026, 11, 28),
        ),
      ]).single;

      expect(group.incomeCents, 50000);
      expect(group.expenseCents, 20000);
      expect(group.netCents, 30000);
      expect(group.transferOnly, isFalse);
    });

    test('只有转账时 transferOnly 为真，净额为 0', () {
      final TransactionDayGroup group =
          groupTransactionsByDay(<TransactionModel>[
        tx(
          id: 'move',
          amountCents: 90000,
          type: TransactionType.transfer,
          date: at(2026, 11, 28),
        ),
      ]).single;

      expect(group.transferOnly, isTrue);
      expect(group.netCents, 0);
    });
  });

  group('dayGroupLabel', () {
    final DateTime now = DateTime(2026, 11, 28, 15);

    test('今天 / 昨天用相对词', () {
      expect(
        dayGroupLabel(DateTime(2026, 11, 28).millisecondsSinceEpoch, now: now),
        '今天',
      );
      expect(
        dayGroupLabel(DateTime(2026, 11, 27).millisecondsSinceEpoch, now: now),
        '昨天',
      );
    });

    test('更早的日期用「M月d日 周x」', () {
      // 2026-11-25 是周三。
      expect(
        dayGroupLabel(DateTime(2026, 11, 25).millisecondsSinceEpoch, now: now),
        '11月25日 周三',
      );
    });

    test('跨月与跨年也按自然日算', () {
      expect(
        dayGroupLabel(
          DateTime(2026, 10, 31).millisecondsSinceEpoch,
          now: now,
        ),
        '10月31日 周六',
      );
    });
  });

  group('dayStartOf', () {
    test('任意时刻都落到当天 00:00', () {
      final int ms = DateTime(2026, 11, 28, 23, 30).millisecondsSinceEpoch;
      expect(dayStartOf(ms), DateTime(2026, 11, 28).millisecondsSinceEpoch);
    });
  });
}
