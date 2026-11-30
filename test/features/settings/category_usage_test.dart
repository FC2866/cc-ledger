import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 分类用量聚合（V12 批 2）。
///
/// 管理页每格下面写「23 笔 · 18%」。这个数字必须一次 GROUP BY 拿到，
/// 而且口径要和分类页一致：只算支出与收入、不算转账、不算未分类。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late CategoryDao categories;
  late TransactionDao transactions;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    categories = CategoryDao(database: database);
    transactions = TransactionDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '现金', balanceCents: 0, createdAt: 1),
    );
    await categories.insert(
      const CategoryModel(
          id: 'cat-food', name: '餐饮', type: CategoryType.expense),
    );
    await categories.insert(
      const CategoryModel(
          id: 'cat-taxi', name: '交通', type: CategoryType.expense),
    );
    await categories.insert(
      const CategoryModel(id: 'cat-pay', name: '工资', type: CategoryType.income),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> seed({
    required String id,
    required int amountCents,
    required TransactionType type,
    String? categoryId,
    required int dateMs,
  }) async {
    await transactions.insertTransaction(
      TransactionModel.createFromCents(
        id: id,
        amountCents: amountCents,
        type: type,
        categoryId: categoryId,
        accountId: 'acc-a',
        date: dateMs,
      ),
      writeLog: false,
    );
  }

  final int startMs = DateTime(2026, 11).millisecondsSinceEpoch;
  final int endMs = DateTime(2026, 12).millisecondsSinceEpoch;

  test('按分类汇总笔数与金额', () async {
    await seed(
      id: 't1',
      amountCents: 3000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      dateMs: DateTime(2026, 11, 3).millisecondsSinceEpoch,
    );
    await seed(
      id: 't2',
      amountCents: 2000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      dateMs: DateTime(2026, 11, 9).millisecondsSinceEpoch,
    );
    await seed(
      id: 't3',
      amountCents: 1000,
      type: TransactionType.expense,
      categoryId: 'cat-taxi',
      dateMs: DateTime(2026, 11, 10).millisecondsSinceEpoch,
    );

    final Map<String, CategoryUsage> usage = await categories.usageByCategory(
      startMs: startMs,
      endMs: endMs,
    );

    expect(usage['cat-food']!.count, 2);
    expect(usage['cat-food']!.amountCents, 5000);
    expect(usage['cat-taxi']!.count, 1);
    expect(usage['cat-taxi']!.amountCents, 1000);
  });

  test('收入分类也算用量', () async {
    await seed(
      id: 't1',
      amountCents: 800000,
      type: TransactionType.income,
      categoryId: 'cat-pay',
      dateMs: DateTime(2026, 11, 5).millisecondsSinceEpoch,
    );

    final Map<String, CategoryUsage> usage = await categories.usageByCategory(
      startMs: startMs,
      endMs: endMs,
    );
    expect(usage['cat-pay']!.amountCents, 800000);
  });

  test('区间外的流水不算', () async {
    await seed(
      id: 't1',
      amountCents: 3000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      dateMs: DateTime(2026, 10, 31, 23, 59).millisecondsSinceEpoch,
    );
    await seed(
      id: 't2',
      amountCents: 4000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      dateMs: DateTime(2026, 12, 1).millisecondsSinceEpoch,
    );

    final Map<String, CategoryUsage> usage = await categories.usageByCategory(
      startMs: startMs,
      endMs: endMs,
    );
    expect(usage, isEmpty, reason: '区间是左闭右开，10 月 31 日与 12 月 1 日都在外面');
  });

  test('转账不参与（它没有分类也不构成分类支出）', () async {
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-b', name: '银行卡', balanceCents: 0, createdAt: 1),
    );
    await transactions.insertTransaction(
      TransactionModel.createFromCents(
        id: 'tr1',
        amountCents: 5000,
        type: TransactionType.transfer,
        accountId: 'acc-a',
        targetAccountId: 'acc-b',
        date: DateTime(2026, 11, 7).millisecondsSinceEpoch,
      ),
      writeLog: false,
    );

    final Map<String, CategoryUsage> usage = await categories.usageByCategory(
      startMs: startMs,
      endMs: endMs,
    );
    expect(usage, isEmpty);
  });

  test('未分类流水不进任何一格', () async {
    await seed(
      id: 't1',
      amountCents: 3000,
      type: TransactionType.expense,
      dateMs: DateTime(2026, 11, 3).millisecondsSinceEpoch,
    );

    final Map<String, CategoryUsage> usage = await categories.usageByCategory(
      startMs: startMs,
      endMs: endMs,
    );
    expect(usage, isEmpty, reason: 'null 分类不属于任何一格，否则占比加起来会不到 100');
  });
}
