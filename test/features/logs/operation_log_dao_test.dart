import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/budget/data/budget_dao.dart';
import 'package:ledger/features/logs/data/models/operation_log_model.dart';
import 'package:ledger/features/logs/data/operation_log_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 操作日志（V9 二）。
///
/// 这层有两个必须守住的契约：
/// 1. **写日志必须走调用方的事务**。日志落在事务外的话，业务回滚了
///    日志还在，用户会看到「已删除 ￥35.00」但东西没删；
/// 2. **业务写路径自动留痕**，不靠界面记得去调。所以这里重点测的是
///    「记一笔账之后 operation_logs 里有没有一行」，而不是 DAO 本身。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database db;
  late OperationLogDao logDao;
  late TransactionDao txDao;

  setUp(() async {
    db = await appDb.open(path: inMemoryDatabasePath);
    logDao = OperationLogDao(database: db);
    txDao = TransactionDao(database: db);
    await AccountDao(database: db).insert(const AccountModel(
      id: 'acc-a',
      name: '微信钱包',
      balanceCents: 100000,
      createdAt: 1,
    ));
    await AccountDao(database: db).insert(const AccountModel(
      id: 'acc-b',
      name: '招商银行',
      balanceCents: 0,
      createdAt: 1,
    ));
    final CategoryDao catDao = CategoryDao(database: db);
    await catDao.insert(const CategoryModel(
      id: 'c-food',
      name: '餐饮',
      type: CategoryType.expense,
      icon: 'restaurant',
      sortOrder: 10,
    ));
    await catDao.insert(const CategoryModel(
      id: 'c-salary',
      name: '工资',
      type: CategoryType.income,
      icon: 'payments',
      sortOrder: 20,
    ));
  });

  tearDown(() async {
    await db.close();
  });

  TransactionModel expense({
    String id = 'tx-1',
    int amountCents = 3500,
    String note = '早餐 豆浆油条',
    String? accountId = 'acc-a',
    String? categoryId = 'c-food',
    String? projectId,
    TransactionType type = TransactionType.expense,
    String? targetAccountId,
  }) {
    return TransactionModel(
      id: id,
      amountCents: amountCents,
      type: type,
      categoryId: categoryId,
      accountId: accountId,
      targetAccountId: targetAccountId,
      projectId: projectId,
      note: note,
      date: DateTime(2026, 11, 15).millisecondsSinceEpoch,
      createdAt: 1,
      updatedAt: 1,
    );
  }

  group('DAO 契约', () {
    test('写进去能读回来，新的在前', () async {
      await logDao.write(OperationLogModel.create(
        action: OperationAction.create,
        targetType: OperationTarget.transaction,
        targetId: 'tx-1',
        summary: '记了一笔支出 ￥35.00 · 餐饮',
        amountCents: 3500,
        nowMs: 1000,
      ));
      await logDao.write(OperationLogModel.create(
        action: OperationAction.delete,
        targetType: OperationTarget.transaction,
        targetId: 'tx-2',
        summary: '删了一笔支出 ￥12.00',
        amountCents: 1200,
        nowMs: 2000,
      ));

      final List<OperationLogModel> logs = await logDao.list();
      expect(logs, hasLength(2));
      expect(logs.first.summary, '删了一笔支出 ￥12.00');
      expect(logs.first.createdAt, 2000);
      expect(logs.first.action, OperationAction.delete);
      expect(logs.first.targetType, OperationTarget.transaction);
      expect(logs[1].createdAt, 1000);
    });

    test('list 按 limit 截断', () async {
      for (int i = 0; i < 5; i++) {
        await logDao.write(OperationLogModel.create(
          action: OperationAction.update,
          targetType: OperationTarget.transaction,
          summary: '改了一笔 ' + i.toString(),
          nowMs: 1000 + i,
        ));
      }
      expect(await logDao.list(limit: 2), hasLength(2));
      expect(await logDao.count(), 5);
    });

    test('listByAction 只回该动作，null 等于不筛', () async {
      await logDao.write(OperationLogModel.create(
        action: OperationAction.create,
        targetType: OperationTarget.transaction,
        summary: 'a',
        nowMs: 1,
      ));
      await logDao.write(OperationLogModel.create(
        action: OperationAction.budgetSet,
        targetType: OperationTarget.budget,
        summary: 'b',
        nowMs: 2,
      ));

      final List<OperationLogModel> budgets =
          await logDao.listByAction(action: OperationAction.budgetSet);
      expect(budgets, hasLength(1));
      expect(budgets.single.summary, 'b');
      expect(await logDao.listByAction(), hasLength(2));
    });

    test('prune 只留最近 keep 条，返回删掉的行数', () async {
      for (int i = 0; i < 6; i++) {
        await logDao.write(OperationLogModel.create(
          action: OperationAction.update,
          targetType: OperationTarget.transaction,
          summary: 'log ' + i.toString(),
          nowMs: 1000 + i,
        ));
      }
      // cutoff 取第 keep 条（created_at 1004）的时间，删掉严格更早的 4 条，正好剩 2 条。
      expect(await logDao.prune(keep: 2), 4);
      final List<OperationLogModel> rest = await logDao.list();
      expect(rest, hasLength(2));
      expect(rest.first.createdAt, 1005);
      expect(rest[1].createdAt, 1004);
      // 不够 keep 时不动。
      expect(await logDao.prune(keep: 100), 0);
    });

    test('clear 清空日志但不动账目', () async {
      await txDao.insertTransaction(expense());
      expect(await logDao.count(), greaterThan(0));
      await logDao.clear();
      expect(await logDao.count(), 0);
      // 流水还在，账户余额也还在。
      expect(await txDao.getById('tx-1'), isNotNull);
      final AccountModel acc =
          (await AccountDao(database: db).getAll()).firstWhere(
        (AccountModel a) => a.id == 'acc-a',
      );
      expect(acc.balanceCents, 100000 - 3500);
    });

    test('日志跟着调用方的事务回滚：业务失败时不留痕', () async {
      // 直接复现「日志落在事务外」的后果：事务里写一条再抛异常。
      await expectLater(
        db.transaction((Transaction txn) async {
          await OperationLogDao(database: txn).write(OperationLogModel.create(
            action: OperationAction.create,
            targetType: OperationTarget.transaction,
            summary: '不该留下的日志',
            nowMs: 1,
          ));
          throw StateError('模拟业务失败');
        }),
        throwsA(isA<StateError>()),
      );
      expect(await logDao.count(), 0);
    });
  });

  group('业务写路径自动留痕', () {
    test('记一笔支出：写一条新增日志，摘要里有金额和分类', () async {
      await txDao.insertTransaction(expense());
      final List<OperationLogModel> logs = await logDao.list();
      expect(logs, hasLength(1));
      final OperationLogModel log = logs.single;
      expect(log.action, OperationAction.create);
      expect(log.targetType, OperationTarget.transaction);
      expect(log.targetId, 'tx-1');
      expect(log.amountCents, 3500);
      expect(log.summary, contains('￥35.00'));
      expect(log.summary, contains('餐饮'));
      expect(log.detail, contains('"amount_cents":3500'));
    });

    test('改金额：日志写新旧两个数', () async {
      await txDao.insertTransaction(expense());
      await txDao.updateTransaction(expense(amountCents: 5000));
      final OperationLogModel log = (await logDao.list()).first;
      expect(log.action, OperationAction.update);
      expect(log.summary, contains('￥35.00'));
      expect(log.summary, contains('￥50.00'));
      expect(log.amountCents, 5000);
    });

    test('删一笔：写一条删除日志', () async {
      await txDao.insertTransaction(expense());
      await txDao.deleteTransaction('tx-1');
      final OperationLogModel log = (await logDao.list()).first;
      expect(log.action, OperationAction.delete);
      expect(log.targetId, 'tx-1');
      expect(log.summary, contains('￥35.00'));
    });

    test('批量删：只写一条汇总，不写 N 条', () async {
      await txDao.insertTransaction(expense(id: 'tx-1', amountCents: 1000));
      await txDao.insertTransaction(expense(id: 'tx-2', amountCents: 2000));
      await txDao.insertTransaction(expense(id: 'tx-3', amountCents: 3000));
      await logDao.clear();

      final int removed =
          await txDao.deleteTransactions(<String>['tx-1', 'tx-2', 'tx-3']);
      expect(removed, 3);
      final List<OperationLogModel> logs = await logDao.list();
      expect(logs, hasLength(1));
      expect(logs.single.action, OperationAction.batchDelete);
      expect(logs.single.targetId, isNull);
      expect(logs.single.summary, contains('3'));
      expect(logs.single.summary, contains('￥60.00'));
      expect(logs.single.detail, contains('tx-1'));
    });

    test('批量改：写一条汇总，说明改的是哪一维', () async {
      await txDao.insertTransaction(expense(id: 'tx-1'));
      await txDao.insertTransaction(expense(id: 'tx-2'));
      await logDao.clear();

      final int changed = await txDao.batchUpdate(
        ids: <String>['tx-1', 'tx-2'],
        newCategoryId: 'c-salary',
      );
      expect(changed, 2);
      final List<OperationLogModel> logs = await logDao.list();
      expect(logs, hasLength(1));
      expect(logs.single.action, OperationAction.batchUpdate);
      expect(logs.single.summary, contains('分类'));
      expect(logs.single.detail, contains('"count":2'));
    });

    test('预算变更：写一条预算日志，金额是额度', () async {
      final BudgetDao budgetDao = BudgetDao(database: db);
      await budgetDao.setMonthLimit(
        month: '2026-11',
        limitCents: 300000,
        nowMs: 1,
      );
      final OperationLogModel log = (await logDao.list()).single;
      expect(log.action, OperationAction.budgetSet);
      expect(log.targetType, OperationTarget.budget);
      expect(log.summary, contains('2026-11'));
      expect(log.summary, contains('￥3000.00'));
      expect(log.amountCents, 300000);
    });

    test('取消预算：摘要说「取消了」而不是「设了 0 元」', () async {
      final BudgetDao budgetDao = BudgetDao(database: db);
      await budgetDao.setMonthLimit(
          month: '2026-11', limitCents: 300000, nowMs: 1);
      await budgetDao.setMonthLimit(month: '2026-11', limitCents: 0, nowMs: 2);
      final OperationLogModel log = (await logDao.list()).first;
      expect(log.summary, contains('取消'));
      expect(log.detail, contains('"previous_cents":300000'));
    });

    test('平账：写一条 reconcile 日志，金额是差额绝对值', () async {
      final ReconcileResult result =
          await AccountDao(database: db).reconcileBalance(
        accountId: 'acc-a',
        actualBalanceCents: 90000,
        categoryId: 'c-food',
        nowMs: 1,
      );
      expect(result.transaction, isNotNull);
      final OperationLogModel log = (await logDao.list()).single;
      expect(log.action, OperationAction.reconcile);
      expect(log.targetType, OperationTarget.account);
      expect(log.targetId, 'acc-a');
      expect(log.amountCents, 10000);
      expect(log.summary, contains('￥1000.00'));
      expect(log.summary, contains('￥900.00'));
    });

    test('平账没差额时不写日志也不写流水', () async {
      final ReconcileResult result =
          await AccountDao(database: db).reconcileBalance(
        accountId: 'acc-a',
        actualBalanceCents: 100000,
        categoryId: 'c-food',
        nowMs: 1,
      );
      expect(result.transaction, isNull);
      expect(await logDao.count(), 0);
    });
  });
}
