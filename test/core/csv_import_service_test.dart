import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/export/csv_exporter.dart';
import 'package:ledger/core/export/csv_import_service.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfiNoIsolate;

  late AppDatabase appDb;
  late Database database;

  setUp(() async {
    appDb = AppDatabase.instance;
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  String csv(List<String> lines) => lines.join('\r\n');

  String header() => '"日期","时间","类型","金额(元)","分类","账户","转入账户",'
      '"归属","备注","标签","来源"';

  /// 种一个能对上的分类与项目：招商银行/微信钱包是 DDL 种子账户。
  Future<void> seedNames() async {
    await CategoryDao(database: database).insert(
      CategoryModel.create(name: '餐饮', type: CategoryType.expense),
    );
    await ProjectDao(database: database).insert(
      ProjectModel.create(name: '摆摊', initialInvestment: 1000),
    );
  }

  group('预检', () {
    test('名字能对上的行进 ready，金额合计按分累加', () async {
      await seedNames();
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","餐饮","招商银行","","个人日常","午饭","","手动"',
        '"2026-11-30","09:00","收入","8000.00","","招商银行","","摆摊","","","手动"',
      ]));
      expect(plan.issues, isEmpty);
      expect(plan.importable, 2);
      expect(plan.expenseCents, 3500);
      expect(plan.incomeCents, 800000);
      expect(plan.items.first.categoryId, isNotNull);
      expect(plan.items.last.projectId, isNotNull);
    });

    test('账户名对不上就跳过那一行，其余照常', () async {
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","","花呗","","","","",""',
        '"2026-11-29","09:15","支出","20.00","","招商银行","","","","",""',
      ]));
      expect(plan.importable, 1);
      expect(plan.issues.single.record, 2);
      expect(plan.issues.single.message, contains('花呗'));
    });

    test('转账缺转入账户或两头同一个账户都被挡', () async {
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","转账","100.00","","招商银行","","","","",""',
        '"2026-11-29","09:15","转账","100.00","","招商银行","招商银行","","","",""',
      ]));
      expect(plan.importable, 0);
      expect(plan.issues, hasLength(2));
    });

    test('缺的分类默认登记为待建，关掉开关就按未分类走', () async {
      final CsvImportService service = CsvImportService(database: database);
      final String text = csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","夜宵","招商银行","","","","",""',
      ]);
      final CsvImportPlan withCreate = await service.plan(text);
      expect(withCreate.pendingCategories.keys, <String>['夜宵']);
      expect(withCreate.pendingCategories['夜宵'], CategoryType.expense);

      final CsvImportPlan without = await service.plan(
        text,
        createMissingCategories: false,
      );
      expect(without.pendingCategories, isEmpty);
      expect(without.issues.single.message, contains('按未分类导入'));
      expect(without.importable, 1);
    });

    test('同名分类但收支方向相反时按未分类，不会串到收入分类上', () async {
      await CategoryDao(database: database).insert(
        CategoryModel.create(name: '工资', type: CategoryType.income),
      );
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","工资","招商银行","","","","",""',
      ]));
      expect(plan.items.single.categoryId, isNull);
      expect(plan.issues.single.message, contains('对不上'));
    });

    test('库里已有同日同额同备注的一笔时算重复，不进 ready', () async {
      await TransactionDao(database: database).insertTransaction(
        TransactionModel.createFromCents(
          amountCents: 3500,
          type: TransactionType.expense,
          accountId: (await AccountDao(database: database).getAll())
              .firstWhere((AccountModel a) => a.name == '招商银行')
              .id,
          date: DateTime(2026, 11, 29, 8, 15).millisecondsSinceEpoch,
          note: '午饭',
        ),
      );
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","","招商银行","","","午饭","",""',
      ]));
      expect(plan.importable, 0);
      expect(plan.duplicates, 1);
      expect(plan.issues.single.message, contains('完全一样'));
    });
  });

  group('执行', () {
    test('导入后流水、余额、标签、时间都对得上', () async {
      await seedNames();
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","餐饮","招商银行","","个人日常","午饭","出差 / 报销","手动"',
      ]));
      final CsvImportResult result = await service.execute(plan);
      expect(result.imported, 1);
      expect(result.failed, isEmpty);

      final TransactionModel saved =
          (await TransactionDao(database: database).getTransactions()).single;
      expect(saved.amountCents, 3500);
      expect(saved.tags, <String>['出差', '报销']);
      expect(saved.note, '午饭');
      final DateTime at = DateTime.fromMillisecondsSinceEpoch(saved.date);
      expect(at.hour, 8);
      expect(at.minute, 15);

      final AccountModel bank = (await AccountDao(database: database).getAll())
          .firstWhere((AccountModel a) => a.name == '招商银行');
      expect(bank.balanceCents, -3500, reason: '支出要把余额扣掉');
    });

    test('缺的分类在导入时被真的建出来，流水挂在新分类上', () async {
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","夜宵","招商银行","","","","",""',
      ]));
      final CsvImportResult result = await service.execute(plan);
      expect(result.createdCategories, 1);

      final CategoryModel created =
          (await CategoryDao(database: database).getAll())
              .firstWhere((CategoryModel c) => c.name == '夜宵');
      expect(created.type, CategoryType.expense);
      final TransactionModel saved =
          (await TransactionDao(database: database).getTransactions()).single;
      expect(saved.categoryId, created.id);
    });

    test('导出再导入：同一批数据不会翻倍', () async {
      await seedNames();
      final TransactionDao dao = TransactionDao(database: database);
      final AccountModel bank = (await AccountDao(database: database).getAll())
          .firstWhere((AccountModel a) => a.name == '招商银行');
      await dao.insertTransaction(
        TransactionModel.createFromCents(
          amountCents: 3500,
          type: TransactionType.expense,
          accountId: bank.id,
          date: DateTime(2026, 11, 29, 8, 15).millisecondsSinceEpoch,
          note: '午饭',
        ),
      );

      final String text = CsvExporter.build(
        transactions: await dao.getTransactions(),
        accountNames: CsvExporter.accountNameMap(
          await AccountDao(database: database).getAll(),
        ),
        categoryNames: CsvExporter.categoryNameMap(
          await CategoryDao(database: database).getAll(),
        ),
        projectNames: const <String, String>{},
      );
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(text);
      expect(plan.importable, 0);
      expect(plan.duplicates, 1);

      final CsvImportResult result = await service.execute(plan);
      expect(result.imported, 0);
      expect(await dao.count(), 1);
    });

    test('写入失败的行单独记，不影响其他行', () async {
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-11-29","08:15","支出","35.00","","招商银行","","","","",""',
      ]));
      // 计划生成后把账户删掉，模拟「预检之后库变了」。
      await database
          .delete('accounts', where: 'name = ?', whereArgs: <Object?>['招商银行']);
      final CsvImportResult result = await service.execute(plan);
      expect(result.imported, 0);
      expect(result.failed.single.message, contains('写入失败'));
    });
  });

  group('解析层问题原样透传', () {
    test('解析阶段的 issues 不会被服务吞掉', () async {
      final CsvImportService service = CsvImportService(database: database);
      final CsvImportPlan plan = await service.plan(csv(<String>[
        header(),
        '"2026-13-01","08:15","支出","35.00","","招商银行","","","","",""',
      ]));
      expect(plan.importable, 0);
      expect(plan.issues.single.message, contains('日期读不出来'));
      expect(plan.totalRecords, 1);
    });
  });
}
