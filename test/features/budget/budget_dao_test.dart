import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/budget/data/budget_dao.dart';
import 'package:ledger/features/budget/data/models/budget_models.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// BudgetDao 单测。
///
/// 重点不在「能写进去」，而在四个容易出错的口径：
/// 1. setMonthLimit 反复调用要保留 created_at；
/// 2. setCategoryBudget 第二次写要复用同一行（不是插新行）；
/// 3. spentCents 只算支出、只算本区间、personal 视角排除副业；
/// 4. spentByCategory 只回挂了分类的支出。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late BudgetDao dao;
  late TransactionDao txDao;
  late Database db;

  setUp(() async {
    db = await appDb.open(path: inMemoryDatabasePath);
    dao = BudgetDao(database: db);
    txDao = TransactionDao(database: db);
    await AccountDao(database: db).insert(const AccountModel(
      id: 'acc-a',
      name: '微信钱包',
      balanceCents: 0,
      createdAt: 1,
    ));
    await AccountDao(database: db).insert(const AccountModel(
      id: 'acc-b',
      name: '支付宝',
      balanceCents: 0,
      createdAt: 1,
    ));
    // 种子账户与分类的 id 是 uuid，测试里没法预知；自己插两条固定 id 的。
    final CategoryDao catDao = CategoryDao(database: db);
    await catDao.insert(const CategoryModel(
      id: 'c-food',
      name: '餐饮',
      type: CategoryType.expense,
      icon: 'restaurant',
      sortOrder: 10,
    ));
    await catDao.insert(const CategoryModel(
      id: 'c-car',
      name: '交通',
      type: CategoryType.expense,
      icon: 'commute',
      sortOrder: 20,
    ));
    await ProjectDao(database: db).insert(const ProjectModel(
      id: 'proj-a',
      name: '夜市摊',
      initialInvestmentCents: 0,
      createdAt: 1,
    ));
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  /// 2026-11-15 12:00 的时间戳，落在 2026-11 这个月内。
  final int inMonth = DateTime(2026, 11, 15, 12).millisecondsSinceEpoch;

  Future<void> seedTx({
    required String id,
    int amountCents = 1000,
    TransactionType type = TransactionType.expense,
    String? categoryId,
    String? projectId,
    int? dateMs,
  }) async {
    await txDao.insertTransaction(TransactionModel(
      id: id,
      amountCents: amountCents,
      type: type,
      accountId: 'acc-a',
      targetAccountId: type == TransactionType.transfer ? 'acc-b' : null,
      categoryId: categoryId,
      projectId: projectId,
      date: dateMs ?? inMonth,
      createdAt: 1,
      updatedAt: 1,
    ));
  }

  group('月度总预算', () {
    test('没设过返回 null，设过能读回来', () async {
      expect(await dao.getMonth('2026-11'), isNull);

      await dao.setMonthLimit(month: '2026-11', limitCents: 300000, nowMs: 100);
      final BudgetMonthModel? row = await dao.getMonth('2026-11');
      expect(row, isNotNull);
      expect(row!.limitCents, 300000);
      expect(row.createdAt, 100);
      expect(row.isSet, isTrue);
    });

    test('改金额保留 created_at，只刷 updated_at', () async {
      await dao.setMonthLimit(month: '2026-11', limitCents: 300000, nowMs: 100);
      await dao.setMonthLimit(month: '2026-11', limitCents: 500000, nowMs: 999);

      final BudgetMonthModel row = (await dao.getMonth('2026-11'))!;
      expect(row.limitCents, 500000);
      expect(row.createdAt, 100, reason: '第一次设的月份是历史信息，不该被覆盖');
      expect(row.updatedAt, 999);

      final List<Map<String, Object?>> all = await db.query('budget_months');
      expect(all, hasLength(1), reason: 'upsert 不该留下第二行');
    });

    test('负数额度直接抛 ArgumentError', () async {
      expect(
        () => dao.setMonthLimit(month: '2026-11', limitCents: -1),
        throwsArgumentError,
      );
    });

    test('设成 0 算「没设」', () async {
      await dao.setMonthLimit(month: '2026-11', limitCents: 0);
      final BudgetMonthModel row = (await dao.getMonth('2026-11'))!;
      expect(row.isSet, isFalse);
    });
  });

  group('分类预算', () {
    test('写入后能读回来，按金额从大到小排', () async {
      await dao.setCategoryBudget(
          month: '2026-11', categoryId: 'c-food', limitCents: 100000);
      await dao.setCategoryBudget(
          month: '2026-11', categoryId: 'c-car', limitCents: 300000);

      final List<CategoryBudgetModel> rows =
          await dao.getCategoryBudgets('2026-11');
      expect(rows, hasLength(2));
      expect(rows.first.categoryId, 'c-car');
      expect(rows.last.categoryId, 'c-food');
    });

    test('同一分类写第二次是改这一行，不是插新行', () async {
      await dao.setCategoryBudget(
          month: '2026-11',
          categoryId: 'c-food',
          limitCents: 100000,
          nowMs: 10);
      final CategoryBudgetModel first =
          (await dao.getCategoryBudgets('2026-11')).single;

      await dao.setCategoryBudget(
          month: '2026-11',
          categoryId: 'c-food',
          limitCents: 150000,
          nowMs: 20);
      final List<CategoryBudgetModel> rows =
          await dao.getCategoryBudgets('2026-11');

      expect(rows, hasLength(1));
      expect(rows.single.id, first.id, reason: '还是同一份预算，只是数字变了');
      expect(rows.single.createdAt, 10);
      expect(rows.single.limitCents, 150000);
    });

    test('不同月份互不影响', () async {
      await dao.setCategoryBudget(
          month: '2026-11', categoryId: 'c-food', limitCents: 100000);
      await dao.setCategoryBudget(
          month: '2026-12', categoryId: 'c-food', limitCents: 200000);

      expect(
          (await dao.getCategoryBudgets('2026-11')).single.limitCents, 100000);
      expect(
          (await dao.getCategoryBudgets('2026-12')).single.limitCents, 200000);
    });

    test('删除只删指定月份的那一条', () async {
      await dao.setCategoryBudget(
          month: '2026-11', categoryId: 'c-food', limitCents: 100000);
      await dao.setCategoryBudget(
          month: '2026-12', categoryId: 'c-food', limitCents: 200000);

      final int removed = await dao.deleteCategoryBudget(
          month: '2026-11', categoryId: 'c-food');
      expect(removed, 1);
      expect(await dao.getCategoryBudgets('2026-11'), isEmpty);
      expect(await dao.getCategoryBudgets('2026-12'), hasLength(1));
    });

    test('删不存在的返回 0', () async {
      expect(
          await dao.deleteCategoryBudget(month: '2026-11', categoryId: 'nope'),
          0);
    });
  });

  group('已花金额口径', () {
    test('只算支出，收入和转账不进预算', () async {
      await seedTx(id: 't1', amountCents: 3000);
      await seedTx(id: 't2', amountCents: 5000, type: TransactionType.income);
      await seedTx(id: 't3', amountCents: 9000, type: TransactionType.transfer);

      expect(await dao.spentCents(month: '2026-11'), 3000);
    });

    test('只算这个月，跨月那笔不算进来', () async {
      await seedTx(id: 't1', amountCents: 3000);
      await seedTx(
        id: 't2',
        amountCents: 7000,
        dateMs: DateTime(2026, 12, 1).millisecondsSinceEpoch,
      );
      await seedTx(
        id: 't3',
        amountCents: 11000,
        dateMs: DateTime(2026, 10, 31, 23, 59).millisecondsSinceEpoch,
      );

      expect(await dao.spentCents(month: '2026-11'), 3000);
    });

    test('12 月不跨年算错：11 月 30 日 23:59 在 11 月，12 月 1 日 00:00 不在', () async {
      await seedTx(
        id: 't1',
        amountCents: 100,
        dateMs: DateTime(2026, 11, 30, 23, 59).millisecondsSinceEpoch,
      );
      await seedTx(
        id: 't2',
        amountCents: 200,
        dateMs: DateTime(2026, 12, 1).millisecondsSinceEpoch,
      );

      expect(await dao.spentCents(month: '2026-11'), 100);
      expect(await dao.spentCents(month: '2026-12'), 200);
    });

    test('personal 视角排除副业，all 视角都算', () async {
      await seedTx(id: 't1', amountCents: 3000);
      await seedTx(id: 't2', amountCents: 5000, projectId: 'proj-a');

      expect(await dao.spentCents(month: '2026-11'), 8000);
      expect(
        await dao.spentCents(month: '2026-11', scope: LedgerScope.personal),
        3000,
      );
      expect(
        await dao.spentCents(
          month: '2026-11',
          scope: LedgerScope.project,
          projectId: 'proj-a',
        ),
        5000,
      );
    });

    test('project 视角没给 projectId 直接抛错', () async {
      expect(
        () => dao.spentCents(month: '2026-11', scope: LedgerScope.project),
        throwsArgumentError,
      );
    });

    test('一笔都没有时返回 0 而不是 null', () async {
      expect(await dao.spentCents(month: '2026-11'), 0);
    });

    test('分类已花只回挂了分类的支出', () async {
      await seedTx(id: 't1', amountCents: 3000, categoryId: 'c-food');
      await seedTx(id: 't2', amountCents: 2000, categoryId: 'c-food');
      await seedTx(id: 't3', amountCents: 1000, categoryId: 'c-car');
      await seedTx(id: 't4', amountCents: 500, categoryId: null);
      await seedTx(
          id: 't5',
          amountCents: 400,
          categoryId: 'c-food',
          type: TransactionType.income);

      final Map<String, int> byCat =
          await dao.spentByCategory(month: '2026-11');
      expect(byCat, <String, int>{'c-food': 5000, 'c-car': 1000});
      expect(byCat.containsKey(''), isFalse, reason: '未分类不进这张表');
    });
  });
}
