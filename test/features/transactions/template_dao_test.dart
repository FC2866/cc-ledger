import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/template_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/template_dao.dart';

/// 快捷模板（指令 22 一①）的读写契约。
///
/// 模板的价值全在「点一下就填好」，所以这层测的不是 CRUD 本身，
/// 而是三件会影响手感的事：排序（常用的要浮上来）、次数累加、金额 0 的含义。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;
  late TemplateDao dao;
  late String accountId;

  setUp(() async {
    final database = await db.open(path: inMemoryDatabasePath);
    dao = TemplateDao(database: database);
    final List<AccountModel> accounts =
        await AccountDao(database: database).getAll();
    accountId = accounts.first.id;
  });

  tearDown(() async {
    await db.resetForTest();
  });

  group('写入与读回', () {
    test('存一个模板再读回，字段一个不少', () async {
      final TemplateModel template = TemplateModel.create(
        name: '进货',
        type: TransactionType.expense,
        amount: 320,
        accountId: accountId,
        note: '每周补一次货',
        nowMs: 1700000000000,
      );
      await dao.insert(template);

      final TemplateModel? loaded = await dao.getById(template.id);
      expect(loaded, isNotNull);
      expect(loaded!.name, '进货');
      expect(loaded.type, TransactionType.expense);
      expect(loaded.amountCents, 32000);
      expect(loaded.accountId, accountId);
      expect(loaded.note, '每周补一次货');
      expect(loaded.useCount, 0);
      expect(loaded.createdAt, 1700000000000);
    });

    test('金额留空（0）是合法状态：只预填其余字段', () async {
      final TemplateModel template = TemplateModel.create(
        name: '收摊结账',
        type: TransactionType.income,
      );
      await dao.insert(template);

      final TemplateModel loaded = (await dao.getById(template.id))!;
      expect(loaded.amountCents, 0);
      expect(loaded.hasAmount, isFalse);
      expect(loaded.amountText, '0.00');
    });

    test('转账模板同时记住转出与转入账户', () async {
      final List<AccountModel> accounts =
          await AccountDao(database: db.db).getAll();
      final TemplateModel template = TemplateModel.create(
        name: '存钱',
        type: TransactionType.transfer,
        amount: 100,
        accountId: accounts[0].id,
        targetAccountId: accounts[1].id,
      );
      await dao.insert(template);

      final TemplateModel loaded = (await dao.getById(template.id))!;
      expect(loaded.type, TransactionType.transfer);
      expect(loaded.accountId, accounts[0].id);
      expect(loaded.targetAccountId, accounts[1].id);
    });
  });

  group('排序与计数', () {
    test('手工 sort_order 优先，其次用得多，最后按建得早', () async {
      await dao.insert(TemplateModel.create(
          name: 'A', type: TransactionType.expense, sortOrder: 20, nowMs: 100));
      await dao.insert(TemplateModel.create(
          name: 'B', type: TransactionType.expense, sortOrder: 10, nowMs: 200));
      await dao.insert(TemplateModel.create(
          name: 'C', type: TransactionType.expense, sortOrder: 10, nowMs: 300));

      final List<String> names =
          (await dao.getAll()).map((TemplateModel t) => t.name).toList();
      expect(names, <String>['B', 'C', 'A'], reason: 'sort_order 小的在前，同序按建得早');
    });

    test('use_count 高的浮到前面：常用的不用滑', () async {
      final TemplateModel rare = TemplateModel.create(
          name: '搬家', type: TransactionType.expense, sortOrder: 0, nowMs: 100);
      final TemplateModel common = TemplateModel.create(
          name: '早餐', type: TransactionType.expense, sortOrder: 0, nowMs: 200);
      await dao.insert(rare);
      await dao.insert(common);

      await dao.incrementUseCount(common.id);
      await dao.incrementUseCount(common.id);

      final List<String> names =
          (await dao.getAll()).map((TemplateModel t) => t.name).toList();
      expect(names.first, '早餐');
      expect((await dao.getById(common.id))!.useCount, 2);
    });
  });

  group('更新与删除', () {
    test('改名与改金额后读回是新值', () async {
      final TemplateModel template = TemplateModel.create(
          name: '打车', type: TransactionType.expense, amount: 30);
      await dao.insert(template);

      await dao.update(template.copyWith(name: '打车（夜间）', amountCents: 4500));
      final TemplateModel loaded = (await dao.getById(template.id))!;
      expect(loaded.name, '打车（夜间）');
      expect(loaded.amountCents, 4500);
    });

    test('删掉之后读不到，且不影响其它模板', () async {
      final TemplateModel a =
          TemplateModel.create(name: 'A', type: TransactionType.expense);
      final TemplateModel b =
          TemplateModel.create(name: 'B', type: TransactionType.expense);
      await dao.insert(a);
      await dao.insert(b);

      await dao.delete(a.id);
      expect(await dao.getById(a.id), isNull);
      expect((await dao.getAll()).length, 1);
    });
  });

  group('生成流水', () {
    test('模板生成的是一笔人手记的账，不冒充系统调账', () {
      final TemplateModel template = TemplateModel.create(
        name: '进货',
        type: TransactionType.expense,
        amount: 320,
        accountId: 'acc-1',
        note: '补货',
      );
      final TransactionModel tx = template.toTransaction(nowMs: 1700000000000);

      expect(tx.amountCents, 32000);
      expect(tx.type, TransactionType.expense);
      expect(tx.accountId, 'acc-1');
      expect(tx.note, '补货');
      expect(tx.sourceType, TransactionSource.manual,
          reason: '模板只是帮用户填表，来源必须还是手动');
    });

    test('模板没写备注就留空：用户正在表单里，别替他编一句', () {
      // 周期账单是后台自动入账、没人看着，所以那边 note 空要用计划名兜底；
      // 模板走的是「套用 → 用户还在表单上改」，兜底会覆盖用户想写的备注，
      // 所以这里如实透传 null，由 UI 决定显示什么。
      final TemplateModel template = TemplateModel.create(
          name: '摊位费', type: TransactionType.expense, amount: 50);
      expect(template.toTransaction().note, isNull);
    });

    test('模板写了备注就原样带进流水', () {
      final TemplateModel template = TemplateModel.create(
          name: '摊位费', type: TransactionType.expense, amount: 50, note: '夜市摊位');
      expect(template.toTransaction().note, '夜市摊位');
    });
  });
}
