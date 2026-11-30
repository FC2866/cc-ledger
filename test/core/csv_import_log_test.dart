import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/export/csv_import_service.dart';
import 'package:ledger/features/logs/data/models/operation_log_model.dart';
import 'package:ledger/features/logs/data/operation_log_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 导入只写一条汇总日志（V12 批 3）。
///
/// 【为什么这条必须钉住】导入 500 笔会写下 500 条「记了一笔」，
/// 日志页只留 2000 条 —— 一次导入就能把半年的操作史冲掉。
/// 日志是「最近发生了什么」，而「导入了 500 笔」就是那件事。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late CsvImportService service;
  late OperationLogDao logs;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    service = CsvImportService(database: database);
    logs = OperationLogDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信', balanceCents: 100000, createdAt: 1),
    );
    await CategoryDao(database: database).insert(
      const CategoryModel(
          id: 'cat-food', name: '餐饮', type: CategoryType.expense),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  test('导入 3 笔只留一条日志，文案带笔数与金额', () async {
    const String csv = '日期,类型,金额(元),分类,账户,备注\n'
        '2026-11-01,支出,35.00,餐饮,微信,午饭\n'
        '2026-11-02,支出,12.50,餐饮,微信,咖啡\n'
        '2026-11-03,收入,8000.00,,微信,工资\n';

    final CsvImportResult result = await service.execute(
      await service.plan(csv),
    );
    expect(result.imported, 3);

    final List<OperationLogModel> all = await logs.list();
    expect(all.length, 1, reason: '一次导入只写一条，不是每笔一条');
    final OperationLogModel log = all.single;
    expect(log.action, OperationAction.import);
    expect(log.summary, contains('导入了 3 笔'));
    expect(log.summary, contains('支出'));
    expect(log.summary, contains('收入'));
  });

  test('一行都没进来时不写日志', () async {
    const String csv = '日期,类型,金额(元),分类,账户,备注\n'
        '2026-13-40,支出,35.00,餐饮,微信,坏行\n';

    final CsvImportResult result = await service.execute(
      await service.plan(csv),
    );
    expect(result.imported, 0);
    expect(await logs.count(), 0, reason: '空操作不该在日志里留痕');
  });

  test('解析阶段就坏的行不进「没进来」计数', () async {
    // 金额写成 abc 的行在 parse 阶段就被拒，它根本没进预检，也不该被
    // 算成「写失败」。日志里只报真正进来的那一笔。
    const String csv = '日期,类型,金额(元),分类,账户,备注\n'
        '2026-11-01,支出,35.00,餐饮,微信,午饭\n'
        '2026-11-02,支出,abc,餐饮,微信,金额坏了\n';

    await service.execute(await service.plan(csv));
    final OperationLogModel log = (await logs.list()).single;
    expect(log.summary, contains('导入了 1 笔'));
    expect(log.summary, isNot(contains('行没进来')));
  });

  test('写入阶段失败的行才算「没进来」', () async {
    // 预检时账户还在，执行前被删掉 —— 这是真实的写失败场景
    // （外键拒绝 / 账户不存在）。日志要如实报出来。
    const String csv = '日期,类型,金额(元),分类,账户,备注\n'
        '2026-11-01,支出,35.00,餐饮,微信,午饭\n';
    final CsvImportPlan plan = await service.plan(csv);
    await AccountDao(database: database).delete('acc-a');

    final CsvImportResult result = await service.execute(plan);
    expect(result.imported, 0);
    expect(result.failed, hasLength(1));
  });

  test('汇总日志也记金额，翻日志时能看出这批账多大', () async {
    const String csv = '日期,类型,金额(元),分类,账户,备注\n'
        '2026-11-01,支出,35.00,餐饮,微信,午饭\n'
        '2026-11-02,支出,12.50,餐饮,微信,咖啡\n';

    await service.execute(await service.plan(csv));
    final OperationLogModel log = (await logs.list()).single;
    expect(log.amountCents, 4750);
  });

  test('导入的流水本身不再写单笔日志', () async {
    const String csv = '日期,类型,金额(元),分类,账户,备注\n'
        '2026-11-01,支出,35.00,餐饮,微信,午饭\n';

    await service.execute(await service.plan(csv));
    final List<OperationLogModel> creates = await logs.listByAction(
      action: OperationAction.create,
    );
    expect(creates, isEmpty);
    expect(await TransactionDao(database: database).count(), 1);
  });
}
