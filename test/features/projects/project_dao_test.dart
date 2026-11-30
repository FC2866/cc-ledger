import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// ProjectDao 的聚合契约。
///
/// 这两条 SQL 是项目页所有数字的唯一来源，写错了不会报错、只会算错账，
/// 所以重点覆盖三件事：
/// 1. `SUM(CASE WHEN ...)` 是否把 transfer 排除干净（转账是搬钱，不是经营收支）；
/// 2. `aggregate` 是否只算指定项目（不串项目）；
/// 3. `aggregateAll` 是否等价于对每个项目逐个 `aggregate`（避免 N+1 的同时不引入偏差）。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;

  late TransactionDao txDao;
  late AccountDao accountDao;
  late ProjectDao projectDao;

  setUp(() async {
    final database = await db.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    accountDao = AccountDao(database: database);
    projectDao = ProjectDao(database: database);

    for (final account in <AccountModel>[
      const AccountModel(
          id: 'acc-a', name: '账户A', balanceCents: 0, createdAt: 1),
      const AccountModel(
          id: 'acc-b', name: '账户B', balanceCents: 0, createdAt: 2),
    ]) {
      await accountDao.insert(account);
    }

    for (final id in <String>[
      'proj-a',
      'proj-b',
      'proj-empty',
      'proj-archived'
    ]) {
      await projectDao.insert(ProjectModel(
        id: id,
        name: id,
        initialInvestmentCents: 0,
        createdAt: 3,
      ));
    }
    await projectDao.archive('proj-archived');
  });

  tearDown(() async {
    await db.resetForTest();
  });

  /// 记一笔并落库（走 TransactionDao，余额联动也在，但我们只关心聚合）。
  Future<void> addTx({
    required String id,
    required int amountCents,
    required TransactionType type,
    String? projectId,
    String accountId = 'acc-a',
    String? targetAccountId,
    int date = 1000,
  }) async {
    await txDao.insertTransaction(TransactionModel.createFromCents(
      id: id,
      amountCents: amountCents,
      type: type,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      date: date,
    ));
  }

  group('aggregate：单项目累计收支', () {
    test('收入与支出分别累加，净收益 = 收入 - 支出', () async {
      await addTx(
          id: 't1',
          amountCents: 50000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await addTx(
          id: 't2',
          amountCents: 30000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await addTx(
          id: 't3',
          amountCents: 20000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final agg = await projectDao.aggregate('proj-a');

      expect(agg.incomeCents, 80000);
      expect(agg.expenseCents, 20000);
      expect(agg.netCents, 60000);
    });

    test('转账不计入收支（SUM(CASE WHEN) 的 else 0 分支）', () async {
      await addTx(
          id: 't1',
          amountCents: 10000,
          type: TransactionType.income,
          projectId: 'proj-a');
      // 项目内的转账：金额 99999，如果 CASE WHEN 写漏了 else 0 或误写成
      // `type != 'expense'`，这两个数字会污染收入/支出。
      await addTx(
        id: 't2',
        amountCents: 99999,
        type: TransactionType.transfer,
        projectId: 'proj-a',
        accountId: 'acc-a',
        targetAccountId: 'acc-b',
      );

      final agg = await projectDao.aggregate('proj-a');

      expect(agg.incomeCents, 10000);
      expect(agg.expenseCents, 0);
      expect(agg.netCents, 10000);
    });

    test('只有转账的项目：收入支出双零，不返回 null', () async {
      await addTx(
        id: 't1',
        amountCents: 5000,
        type: TransactionType.transfer,
        projectId: 'proj-a',
        accountId: 'acc-a',
        targetAccountId: 'acc-b',
      );

      final agg = await projectDao.aggregate('proj-a');

      expect(agg.incomeCents, 0);
      expect(agg.expenseCents, 0);
      expect(agg.netCents, 0);
    });

    test('没有任何流水的项目返回 0/0（COALESCE 生效，不是 null）', () async {
      final agg = await projectDao.aggregate('proj-empty');

      expect(agg.incomeCents, 0);
      expect(agg.expenseCents, 0);
      expect(agg.netCents, 0);
    });

    test('不存在的项目 id 同样返回 0/0，不抛错', () async {
      final agg = await projectDao.aggregate('proj-never-existed');

      expect(agg.incomeCents, 0);
      expect(agg.expenseCents, 0);
    });

    test('只算指定项目，不串到别的项目', () async {
      await addTx(
          id: 'a1',
          amountCents: 10000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await addTx(
          id: 'b1',
          amountCents: 70000,
          type: TransactionType.income,
          projectId: 'proj-b');
      await addTx(
          id: 'b2',
          amountCents: 40000,
          type: TransactionType.expense,
          projectId: 'proj-b');

      final aggA = await projectDao.aggregate('proj-a');
      final aggB = await projectDao.aggregate('proj-b');

      expect(aggA.incomeCents, 10000);
      expect(aggA.expenseCents, 0);
      expect(aggB.incomeCents, 70000);
      expect(aggB.expenseCents, 40000);
    });

    test('个人日常流水（project_id IS NULL）不计入任何项目', () async {
      await addTx(id: 'p1', amountCents: 88888, type: TransactionType.expense);
      await addTx(
          id: 'a1',
          amountCents: 1000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final agg = await projectDao.aggregate('proj-a');

      expect(agg.expenseCents, 1000);
    });

    test('净收益为负：支出大于收入', () async {
      await addTx(
          id: 't1',
          amountCents: 5000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await addTx(
          id: 't2',
          amountCents: 8000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final agg = await projectDao.aggregate('proj-a');

      expect(agg.incomeCents, 5000);
      expect(agg.expenseCents, 8000);
      expect(agg.netCents, -3000);
    });

    test('大额累加不丢精度（分是整数，SUM 走 int64）', () async {
      // 单笔 99999999 分 = 999999.99 元，累加 100 笔。
      for (var i = 0; i < 100; i++) {
        await addTx(
          id: 'big-$i',
          amountCents: 99999999,
          type: TransactionType.income,
          projectId: 'proj-a',
          date: 1000 + i,
        );
      }

      final agg = await projectDao.aggregate('proj-a');

      expect(agg.incomeCents, 9999999900);
    });

    test('归档项目的历史流水仍然可聚合（账目可追溯）', () async {
      await addTx(
          id: 't1',
          amountCents: 12345,
          type: TransactionType.income,
          projectId: 'proj-archived');

      final agg = await projectDao.aggregate('proj-archived');

      expect(agg.incomeCents, 12345);
    });
  });

  group('aggregateAll：批量聚合', () {
    test('一次查完多个项目，结果与逐个 aggregate 完全一致', () async {
      await addTx(
          id: 'a1',
          amountCents: 50000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await addTx(
          id: 'a2',
          amountCents: 12000,
          type: TransactionType.expense,
          projectId: 'proj-a');
      await addTx(
          id: 'b1',
          amountCents: 30000,
          type: TransactionType.income,
          projectId: 'proj-b');
      await addTx(
          id: 'b2',
          amountCents: 45000,
          type: TransactionType.expense,
          projectId: 'proj-b');
      await addTx(
        id: 'b3',
        amountCents: 5000,
        type: TransactionType.transfer,
        projectId: 'proj-b',
        accountId: 'acc-a',
        targetAccountId: 'acc-b',
      );

      final all = await projectDao.aggregateAll();

      for (final id in <String>['proj-a', 'proj-b']) {
        final single = await projectDao.aggregate(id);
        expect(all[id]!.incomeCents, single.incomeCents,
            reason: '$id 收入应与单查一致');
        expect(all[id]!.expenseCents, single.expenseCents,
            reason: '$id 支出应与单查一致');
        expect(all[id]!.netCents, single.netCents, reason: '$id 净收益应与单查一致');
      }

      expect(all['proj-a']!.incomeCents, 50000);
      expect(all['proj-a']!.expenseCents, 12000);
      expect(all['proj-b']!.incomeCents, 30000);
      expect(all['proj-b']!.expenseCents, 45000);
    });

    test('个人日常流水（project_id IS NULL）不进入结果 map', () async {
      await addTx(id: 'p1', amountCents: 10000, type: TransactionType.expense);
      await addTx(
          id: 'a1',
          amountCents: 2000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final all = await projectDao.aggregateAll();

      expect(all.keys, <String>['proj-a']);
      expect(all['proj-a']!.expenseCents, 2000);
    });

    test('没有任何项目流水时返回空 map（不是 null）', () async {
      await addTx(id: 'p1', amountCents: 10000, type: TransactionType.expense);

      final all = await projectDao.aggregateAll();

      expect(all, isEmpty);
    });

    test('无流水的项目不出现在 map 里（GROUP BY 只产出有行的组）', () async {
      await addTx(
          id: 'a1',
          amountCents: 1000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final all = await projectDao.aggregateAll();

      expect(all.containsKey('proj-a'), isTrue);
      expect(all.containsKey('proj-empty'), isFalse);
      expect(all.containsKey('proj-b'), isFalse);
    });

    test('归档项目与进行中项目一起出现在结果里', () async {
      await addTx(
          id: 'a1',
          amountCents: 1000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await addTx(
          id: 'z1',
          amountCents: 7000,
          type: TransactionType.income,
          projectId: 'proj-archived');

      final all = await projectDao.aggregateAll();

      expect(all['proj-a']!.incomeCents, 1000);
      expect(all['proj-archived']!.incomeCents, 7000);
    });

    test('只含转账的项目也会出现在 map 里，收支双零', () async {
      await addTx(
        id: 't1',
        amountCents: 3000,
        type: TransactionType.transfer,
        projectId: 'proj-b',
        accountId: 'acc-a',
        targetAccountId: 'acc-b',
      );

      final all = await projectDao.aggregateAll();

      expect(all.containsKey('proj-b'), isTrue);
      expect(all['proj-b']!.incomeCents, 0);
      expect(all['proj-b']!.expenseCents, 0);
    });
  });

  group('ProjectAggregate 值语义', () {
    test('empty 构造器给出双零', () {
      const agg = ProjectAggregate.empty();
      expect(agg.incomeCents, 0);
      expect(agg.expenseCents, 0);
      expect(agg.netCents, 0);
    });

    test('netCents 允许为负', () {
      const agg = ProjectAggregate(incomeCents: 100, expenseCents: 900);
      expect(agg.netCents, -800);
    });
  });
}
