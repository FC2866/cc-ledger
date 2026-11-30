import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/budget/data/models/budget_models.dart';
import 'package:ledger/features/logs/data/models/operation_log_model.dart';
import 'package:ledger/features/logs/data/operation_log_dao.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/settings/data/sample_ledger.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 示例账本的三条底线（V14 / P2-3）。
///
/// 1. 载两次不会变 66 笔 —— 示例是演示，不是能刷出来的数据。
/// 2. 移除只删示例，用户自己记的一笔不动，账户余额要跟着冲回去。
/// 3. 用户改过的预算额度不能被示例覆盖，也不能被移除带走。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  // 固定一个时间点：示例流水按「最近三个月」铺开，跟着时钟走就没法断言。
  final int now = DateTime(2026, 5, 20, 12).millisecondsSinceEpoch;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  /// 账户余额合计：示例数据把余额改过，移除之后必须回到原样。
  Future<int> totalBalance() async {
    final List<AccountModel> accounts =
        await AccountDao(database: database).getAll();
    return accounts.fold<int>(
      0,
      (int sum, AccountModel a) => sum + a.balanceCents,
    );
  }

  Future<BudgetMonthModel?> budgetOf(String month) async {
    final List<Map<String, Object?>> rows = await database.query(
      'budget_months',
      where: 'month = ?',
      whereArgs: <Object?>[month],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return BudgetMonthModel(
      month: rows.first['month']! as String,
      limitCents: rows.first['limit_cents']! as int,
      createdAt: rows.first['created_at']! as int,
      updatedAt: rows.first['updated_at']! as int,
    );
  }

  test('载入 33 笔：最近三个月各 10 笔 + 本月 3 笔项目流水', () async {
    final SampleLedgerResult result =
        await SampleLedger.load(database: database, nowMs: now);

    expect(result.alreadyLoaded, isFalse);
    expect(result.transactions, 33);
    expect(result.projects, 2);
    expect(await SampleLedger.count(database: database), 33);

    // 每一笔都挂账户：没有账户的流水不会影响余额，移除时会留下
    // 「钱花了但账没了」的错觉。
    final TransactionDao transactions = TransactionDao(database: database);
    final List<String> ids =
        await transactions.getIdsBySource(TransactionSource.sample);
    expect(ids.length, 33);
    for (final String id in ids) {
      final TransactionModel? tx = await transactions.getById(id);
      expect(tx, isNotNull);
      expect(tx!.accountId, isNotNull);
      expect(tx.sourceType, TransactionSource.sample);
    }
  });

  test('载第二次不重复插，直接回上次的规模', () async {
    await SampleLedger.load(database: database, nowMs: now);
    final SampleLedgerResult again =
        await SampleLedger.load(database: database, nowMs: now);

    expect(again.alreadyLoaded, isTrue);
    expect(again.transactions, 33);
    expect(await SampleLedger.count(database: database), 33);
  });

  test('一个账户都没有时明确报错，而不是写一堆无主流水', () async {
    await database.delete('accounts');

    await expectLater(
      SampleLedger.load(database: database, nowMs: now),
      throwsA(isA<StateError>()),
    );
    expect(await SampleLedger.count(database: database), 0);
  });

  test('移除示例：只删示例流水，账户余额回到载入前', () async {
    final int before = await totalBalance();
    expect(before, 0, reason: '种子账户都是 0 起手');

    await SampleLedger.load(database: database, nowMs: now);
    final int during = await totalBalance();
    expect(during, isNot(before), reason: '33 笔流水必须真的动过余额');

    final int removed = await SampleLedger.clear(
      database: database,
      nowMs: now,
    );
    expect(removed, 33);
    expect(await SampleLedger.count(database: database), 0);
    expect(
      await totalBalance(),
      before,
      reason: '绕过 deleteTransactions 直接删行会把这个差值永久留在账户上',
    );
  });

  test('用户自己记的账不会被移除带走', () async {
    await SampleLedger.load(database: database, nowMs: now);

    final List<AccountModel> accounts =
        await AccountDao(database: database).getAll();
    await TransactionDao(database: database).insertTransaction(
      TransactionModel.createFromCents(
        amountCents: 1234,
        type: TransactionType.expense,
        accountId: accounts.first.id,
        date: now,
        note: '自己记的',
        nowMs: now,
      ),
    );

    await SampleLedger.clear(database: database, nowMs: now);

    final List<String> sampleIds = await TransactionDao(database: database)
        .getIdsBySource(TransactionSource.sample);
    expect(sampleIds, isEmpty);
    // 手动那一笔还在，且仍然是 manual。
    final List<String> manualIds = await TransactionDao(database: database)
        .getIdsBySource(TransactionSource.manual);
    expect(manualIds.length, 1);
  });

  test('载入写一条汇总日志，移除也写一条', () async {
    await SampleLedger.load(database: database, nowMs: now);
    final OperationLogDao logs = OperationLogDao(database: database);

    final List<OperationLogModel> afterLoad = await logs.list();
    expect(afterLoad.length, 1, reason: '33 笔逐条写日志会把日志页冲掉');
    expect(afterLoad.first.action, OperationAction.sampleLoad);
    expect(afterLoad.first.summary, contains('33'));

    await SampleLedger.clear(database: database, nowMs: now);
    final List<OperationLogModel> afterClear = await logs.list();
    expect(afterClear.length, 2);
    expect(afterClear.first.action, OperationAction.sampleClear);
    expect(afterClear.first.summary, contains('33'));
  });

  test('两个示例项目跟着载入，也跟着移除', () async {
    await SampleLedger.load(database: database, nowMs: now);
    final ProjectDao projects = ProjectDao(database: database);

    expect(await projects.getById(SampleLedger.projectAId), isNotNull);
    expect(await projects.getById(SampleLedger.projectBId), isNotNull);

    await SampleLedger.clear(database: database, nowMs: now);
    expect(await projects.getById(SampleLedger.projectAId), isNull);
    expect(await projects.getById(SampleLedger.projectBId), isNull);
  });

  test('本月预算载入时补上，移除时撤掉', () async {
    await SampleLedger.load(database: database, nowMs: now);
    final BudgetMonthModel? loaded = await budgetOf('2026-05');
    expect(loaded, isNotNull);
    expect(loaded!.limitCents, SampleLedger.sampleBudgetCents);

    await SampleLedger.clear(database: database, nowMs: now);
    expect(await budgetOf('2026-05'), isNull);
  });

  test('用户自己设过的预算：不覆盖，也不带走', () async {
    const int mine = 888800;
    await database.insert('budget_months', <String, Object?>{
      'month': '2026-05',
      'limit_cents': mine,
      'created_at': now,
      'updated_at': now,
    });

    await SampleLedger.load(database: database, nowMs: now);
    expect((await budgetOf('2026-05'))!.limitCents, mine);

    await SampleLedger.clear(database: database, nowMs: now);
    expect(
      (await budgetOf('2026-05'))!.limitCents,
      mine,
      reason: '移除示例不该把用户真实的月度额度一起删掉',
    );
  });

  test('示例只占最近三个月，不往更早的月份里塞', () async {
    await SampleLedger.load(database: database, nowMs: now);
    final List<String> ids = await TransactionDao(database: database)
        .getIdsBySource(TransactionSource.sample);

    final Set<String> months = <String>{};
    for (final String id in ids) {
      final TransactionModel tx =
          (await TransactionDao(database: database).getById(id))!;
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(tx.date);
      months.add(BudgetMonthModel.monthKeyOf(at));
    }
    expect(months, <String>{'2026-03', '2026-04', '2026-05'});
  });
}
