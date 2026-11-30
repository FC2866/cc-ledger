import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/backup/backup_data_engine.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/database/ddl.dart';
import 'package:ledger/features/budget/data/budget_dao.dart';
import 'package:ledger/features/budget/data/models/budget_models.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_draft_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/template_model.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/data/template_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/account_subtype.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';
import 'package:ledger/features/transactions/domain/net_worth.dart';

/// V10-①：备份导出 / 导入往返一致性。
///
/// 每条用例都对应一种真实会发生的丢数据，不是「测一下函数能跑」：
/// 1. 负债账户导出再导回来不能变成资产 —— 净值会凭空多出两倍欠款；
/// 2. 归档状态、项目预算与回本口径不能丢 —— 丢的是用户做过的整理；
/// 3. 两张预算表必须跟着包走 —— 不然换机后预算整片消失，而且不报错；
/// 4. 四表时代的旧包必须还能导入 —— 缺的表补空、缺的列走 DDL 默认。
///
/// 数据库用 NoIsolate 工厂：这些用例都是真实 I/O，独立 isolate 里的
/// 连接在 tearDown 里关不干净，会串到下一条用例。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late BackupDataEngine engine;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    engine = BackupDataEngine(database: database);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  /// 造一份「什么都有」的库：负债账户 + 归档分类 + 项目三个金额列 +
  /// 预算两张表 + 一笔挂满外键的支出。往返测试的基准数据。
  Future<void> seedFullLedger() async {
    final AccountDao accounts = AccountDao(database: database);
    final CategoryDao categories = CategoryDao(database: database);
    final ProjectDao projects = ProjectDao(database: database);
    final TransactionDao transactions = TransactionDao(database: database);
    final BudgetDao budgets = BudgetDao(database: database);

    await accounts.insert(
      AccountModel.create(
        name: '招商信用卡',
        balance: 1200,
        kind: AccountKind.liability,
        subtype: AccountSubtype.credit,
        creditLimitCents: 2000000,
      ),
    );
    await accounts.insert(
      AccountModel.create(
        name: '储蓄卡',
        balance: 5000,
        kind: AccountKind.asset,
        subtype: AccountSubtype.debit,
      ),
    );

    final CategoryModel food =
        CategoryModel.create(name: '餐饮', type: CategoryType.expense);
    await categories.insert(food);
    // 归档一个分类：这是用户做过的整理，恢复后必须还躺着。
    final CategoryModel taxi = CategoryModel.create(
      name: '交通',
      type: CategoryType.expense,
      isArchived: true,
    );
    await categories.insert(taxi);

    await projects.insert(
      ProjectModel.create(
        name: '摆摊',
        initialInvestment: 3000,
        budget: 500,
        profitTarget: 8000,
        breakEvenBasis: BreakEvenBasis.cumulative,
        includeInGlobal: true,
      ),
    );

    await budgets.setMonthLimit(month: '2026-11', limitCents: 300000);
    await budgets.setCategoryBudget(
      month: '2026-11',
      categoryId: food.id,
      limitCents: 120000,
    );

    final AccountModel card = (await accounts.getAll())
        .firstWhere((AccountModel a) => a.name == '招商信用卡');
    await transactions.insertTransaction(
      TransactionModel.create(
        amount: 35,
        type: TransactionType.expense,
        categoryId: food.id,
        accountId: card.id,
      ),
    );
  }

  /// 造三张「配置类」表的数据：一个快捷模板、一个每月房租计划、
  /// 一期由计划生成的待确认草稿。三者的外键互相关联（草稿 → 计划），
  /// 正是格式 v2 要解决的问题。
  Future<void> seedConfigTables() async {
    final AccountDao accounts = AccountDao(database: database);
    final CategoryDao categories = CategoryDao(database: database);
    final AccountModel card = (await accounts.getAll())
        .firstWhere((AccountModel a) => a.name == '招商信用卡');
    final CategoryModel food = (await categories.getAll())
        .firstWhere((CategoryModel c) => c.name == '餐饮');

    await TemplateDao(database: database).insert(
      TemplateModel.create(
        name: '进货',
        type: TransactionType.expense,
        amount: 320,
        categoryId: food.id,
        accountId: card.id,
        note: '市集摆摊',
        sortOrder: 3,
        nowMs: 1700000000000,
        id: 'tpl-1',
      ),
    );

    final RecurringPlanModel plan = RecurringPlanModel.create(
      name: '房租',
      type: TransactionType.expense,
      amount: 3500,
      categoryId: food.id,
      accountId: card.id,
      frequency: RecurrenceFrequency.monthly,
      dayOfMonth: 15,
      nowMs: 1700000000000,
      id: 'plan-1',
    );
    await RecurringPlanDao(database: database).insert(plan);
    await RecurringDraftDao(database: database).insert(
      RecurringDraftModel.fromPlan(plan, nowMs: 1700000000000, id: 'draft-1'),
    );
  }

  group('负债账户不会静默翻成资产', () {
    test('kind / subtype / credit_limit_cents 都进包', () async {
      await seedFullLedger();
      final ExportPayload payload = await engine.exportToJson();
      final Map<String, Object?> root = payload.toMap();
      final List<Map<String, Object?>> rows = ((root['data']!
              as Map<String, Object?>)['accounts']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final Map<String, Object?> card =
          rows.firstWhere((Map<String, Object?> r) => r['name'] == '招商信用卡');
      expect(card['kind'], 'liability',
          reason: '白名单漏 kind 时这里是 null，导入后账户变成资产');
      expect(card['subtype'], 'credit');
      expect(card['credit_limit_cents'], 2000000);
    });

    test('往返后净值一分不差', () async {
      await seedFullLedger();
      final AccountDao accounts = AccountDao(database: database);
      final NetWorth before = NetWorth.fromAccounts(await accounts.getAll());

      await engine.importFromJson((await engine.exportToJson()).json);

      final NetWorth after = NetWorth.fromAccounts(await accounts.getAll());
      expect(after.totalCents, before.totalCents);
      expect(after.liabilityCents, before.liabilityCents);
      expect(after.assetCents, before.assetCents);
      final AccountModel card = (await accounts.getAll())
          .firstWhere((AccountModel a) => a.name == '招商信用卡');
      expect(before.liabilityCents, card.balanceCents,
          reason: '负债账户的余额要全额进负债侧，而不是被当成资产');
      expect(before.liabilityCents, greaterThan(0));
    });
  });

  group('归档与项目口径不丢', () {
    test('分类归档位往返后仍是 1', () async {
      await seedFullLedger();
      await engine.importFromJson((await engine.exportToJson()).json);
      final List<CategoryModel> back =
          await CategoryDao(database: database).getAll();
      final CategoryModel taxi =
          back.firstWhere((CategoryModel c) => c.name == '交通');
      expect(taxi.isArchived, isTrue, reason: '白名单漏 is_archived 时归档分类会全部复活');
    });

    test('项目预算 / 利润目标 / 回本口径 / 计入总览 全部还原', () async {
      await seedFullLedger();
      await engine.importFromJson((await engine.exportToJson()).json);
      final ProjectModel back =
          (await ProjectDao(database: database).getAll()).single;
      expect(back.initialInvestmentCents, 300000);
      expect(back.budgetCents, 50000);
      expect(back.profitTargetCents, 800000);
      expect(back.breakEvenBasis, BreakEvenBasis.cumulative,
          reason: '白名单漏 break_even_basis 时回落到 fixed，进度条凭空变样');
      expect(back.includeInGlobal, isTrue);
    });

    test('流水上的外键与标签一字不差', () async {
      await seedFullLedger();
      final TransactionDao dao = TransactionDao(database: database);
      final TransactionModel before = (await dao.getTransactions()).single;
      await engine.importFromJson((await engine.exportToJson()).json);
      final TransactionModel after = (await dao.getTransactions()).single;
      expect(after.id, before.id);
      expect(after.amountCents, before.amountCents);
      expect(after.categoryId, before.categoryId);
      expect(after.accountId, before.accountId);
      expect(after.type, before.type);
      expect(after.tags, before.tags);
    });
  });

  group('两张预算表跟着包走', () {
    test('导出包里带 budget_months 与 category_budgets', () async {
      await seedFullLedger();
      final Map<String, Object?> root = (await engine.exportToJson()).toMap();
      final Map<String, Object?> data = root['data']! as Map<String, Object?>;
      expect((data['budget_months']! as List<Object?>).length, 1);
      expect((data['category_budgets']! as List<Object?>).length, 1);
      final List<Object?> tables =
          (root['header']! as Map<String, Object?>)['tables']! as List<Object?>;
      expect(
          tables, containsAll(<String>['budget_months', 'category_budgets']));
    });

    test('清空后导入，月度额度与分类额度都还在', () async {
      await seedFullLedger();
      final String json = (await engine.exportToJson()).json;
      await database.delete('category_budgets');
      await database.delete('budget_months');
      expect(await database.query('budget_months'), isEmpty);

      final ImportSummary summary = await engine.importFromJson(json);
      expect(summary.budgetMonths, 1);
      expect(summary.categoryBudgets, 1);
      expect(
          summary.total,
          summary.accounts +
              summary.categories +
              summary.projects +
              summary.budgetMonths +
              summary.categoryBudgets +
              summary.transactions);
      final BudgetDao budgets = BudgetDao(database: database);
      expect((await budgets.getMonth('2026-11'))?.limitCents, 300000);
      final List<CategoryBudgetModel> byCategory =
          await budgets.getCategoryBudgets('2026-11');
      final CategoryModel food =
          (await CategoryDao(database: database).getAll())
              .firstWhere((CategoryModel c) => c.name == '餐饮');
      expect(byCategory.single.categoryId, food.id);
      expect(byCategory.single.limitCents, 120000);
    });

    test('record_count 覆盖六张表', () async {
      await seedFullLedger();
      final ExportPayload payload = await engine.exportToJson();
      final int rows = await database
          .rawQuery(
            'SELECT (SELECT COUNT(*) FROM accounts) + '
            '(SELECT COUNT(*) FROM categories) + '
            '(SELECT COUNT(*) FROM projects) + '
            '(SELECT COUNT(*) FROM budget_months) + '
            '(SELECT COUNT(*) FROM category_budgets) + '
            '(SELECT COUNT(*) FROM transactions) AS n',
          )
          .then((List<Map<String, Object?>> r) => r.first['n']! as int);
      expect(payload.recordCount, rows);
      expect(payload.recordCount, greaterThan(4));
    });
  });

  group('格式 v2：模板、周期计划、草稿跟着包走', () {
    test('三张表都进包，且外键顺序能直接插回去', () async {
      await seedFullLedger();
      await seedConfigTables();

      final Map<String, Object?> root = (await engine.exportToJson()).toMap();
      final Map<String, Object?> data = root['data']! as Map<String, Object?>;
      expect((data['templates']! as List<Object?>).length, 1);
      expect((data['recurring_plans']! as List<Object?>).length, 1);
      expect((data['recurring_drafts']! as List<Object?>).length, 1);

      // 先把包留住再清空 —— 清空之后再导出，导出来的是空包。
      final String json = (await engine.exportToJson()).json;
      await database.delete('recurring_drafts');
      await database.delete('recurring_plans');
      await database.delete('templates');
      expect(await database.query('templates'), isEmpty);

      // 只要 tableOrder 的外键顺序错了，这一句就会抛
      // FOREIGN KEY constraint failed。
      final ImportSummary summary = await engine.importFromJson(json);
      expect(summary.templates, 1);
      expect(summary.recurringPlans, 1);
      expect(summary.recurringDrafts, 1);
      expect(summary.sourceFormatVersion, BackupDataEngine.formatVersion);
      expect(summary.isLegacy, isFalse);
    });

    test('模板的 use_count / sort_order 与计划的到期日一字不差', () async {
      await seedFullLedger();
      await seedConfigTables();
      // 先把模板用两次，让 use_count 不是默认 0：这个字段决定模板在
      // 「最近常用」里的排序，丢了等于把用户最顺手的那个沉下去。
      await TemplateDao(database: database).incrementUseCount('tpl-1');
      await TemplateDao(database: database).incrementUseCount('tpl-1');

      final String json = (await engine.exportToJson()).json;
      await database.delete('recurring_drafts');
      await database.delete('recurring_plans');
      await database.delete('templates');
      await engine.importFromJson(json);

      final TemplateModel template =
          (await TemplateDao(database: database).getAll()).single;
      expect(template.name, '进货');
      expect(template.amountCents, 32000);
      expect(template.useCount, 2);
      expect(template.sortOrder, 3);
      expect(template.note, '市集摆摊');

      final RecurringPlanModel plan =
          (await RecurringPlanDao(database: database).getAll()).single;
      expect(plan.name, '房租');
      expect(plan.frequency, RecurrenceFrequency.monthly);
      expect(plan.dayOfMonth, 15);
      expect(plan.nextDueAt, greaterThan(0));
      expect(plan.isEnabled, isTrue);

      final RecurringDraftModel draft =
          (await RecurringDraftDao(database: database).getAll()).single;
      expect(draft.planId, 'plan-1', reason: 'plan_id 丢了草稿就成了孤儿，确认时找不到来源计划');
      expect(draft.dueAt, plan.nextDueAt);
      expect(draft.status, DraftStatus.pending);
    });

    test('record_count 覆盖九张表', () async {
      await seedFullLedger();
      await seedConfigTables();
      final ExportPayload payload = await engine.exportToJson();
      final int rows = await database
          .rawQuery(
            'SELECT (SELECT COUNT(*) FROM accounts) + '
            '(SELECT COUNT(*) FROM categories) + '
            '(SELECT COUNT(*) FROM projects) + '
            '(SELECT COUNT(*) FROM templates) + '
            '(SELECT COUNT(*) FROM recurring_plans) + '
            '(SELECT COUNT(*) FROM budget_months) + '
            '(SELECT COUNT(*) FROM category_budgets) + '
            '(SELECT COUNT(*) FROM recurring_drafts) + '
            '(SELECT COUNT(*) FROM transactions) AS n',
          )
          .then((List<Map<String, Object?>> r) => r.first['n']! as int);
      expect(payload.recordCount, rows);
    });
  });

  group('旧包（四表时代）安全降级', () {
    /// 造一份「V9 之前」的备份：只有四张表，账户行里没有 v7 两列。
    Future<String> legacyPayload() async {
      await seedFullLedger();
      final Map<String, Object?> root =
          (await engine.exportToJson(pretty: false)).toMap();
      final Map<String, Object?> data = (root['data']! as Map<String, Object?>);
      data.remove('budget_months');
      data.remove('category_budgets');
      // v1 的包也没有这三张：模板、周期计划、待确认草稿是格式 v2 才进包的。
      data.remove('templates');
      data.remove('recurring_plans');
      data.remove('recurring_drafts');
      final List<Map<String, Object?>> accounts =
          (data['accounts']! as List<Object?>).cast<Map<String, Object?>>();
      for (final Map<String, Object?> row in accounts) {
        row.remove('subtype');
        row.remove('credit_limit_cents');
      }
      final int count = data.values
          .map((Object? v) => (v! as List<Object?>).length)
          .fold<int>(0, (int a, int b) => a + b);
      (root['header']! as Map<String, Object?>)['record_count'] = count;
      (root['header']! as Map<String, Object?>)['schema_version'] = 6;
      (root['header']! as Map<String, Object?>)['format_version'] =
          BackupDataEngine.minReadableFormatVersion;
      (root['header']! as Map<String, Object?>)['tables'] = const <String>[
        'accounts',
        'categories',
        'projects',
        'transactions'
      ];
      return jsonEncode(root);
    }

    test('缺两张预算表不报错，四张表的账照常导入', () async {
      final String legacy = await legacyPayload();
      final ImportSummary summary = await engine.importFromJson(legacy);
      expect(summary.accounts, 6, reason: '4 个种子账户 + 2 个自建');
      expect(summary.budgetMonths, 0);
      expect(summary.categoryBudgets, 0);
      expect(summary.transactions, 1);
    });

    test('缺 subtype / credit_limit_cents 的账户走 DDL 默认值', () async {
      final String legacy = await legacyPayload();
      await engine.importFromJson(legacy);
      final AccountModel card = (await AccountDao(database: database).getAll())
          .firstWhere((AccountModel a) => a.name == '招商信用卡');
      expect(card.subtype, AccountSubtype.cash,
          reason: '缺列时落 cash：中性值，不会假装是信用卡或储蓄卡');
      expect(card.creditLimitCents, 0);
      expect(card.kind, AccountKind.liability,
          reason: 'kind 是 v3 的列，旧包里本来就有，不能跟着一起丢');
    });

    test('旧包导入后 inspect 报告 0 张预算表', () async {
      final String legacy = await legacyPayload();
      final ImportSummary peek = await engine.inspect(legacy);
      expect(peek.budgetMonths, 0);
      expect(peek.categoryBudgets, 0);
      expect(peek.total, 6 + 17 + 1 + 1);
    });

    test('record_count 只按包里出现的表求和，旧包不被误判为截断', () async {
      final String legacy = await legacyPayload();
      // 旧包 header 的 record_count 只数了四张表；若按九张表校验就会
      // 被判成「少了好几条，文件可能被截断」。这里验证它照样能导入。
      final ImportSummary summary = await engine.importFromJson(legacy);
      expect(summary.total, 6 + 17 + 1 + 1);
    });

    test('旧包被认成 legacy，三张配置表计数为 0', () async {
      final String legacy = await legacyPayload();
      final ImportSummary summary = await engine.importFromJson(legacy);
      expect(summary.isLegacy, isTrue,
          reason: 'v1 包必须先被认出来，界面才有机会说「模板与周期账单没进包」');
      expect(summary.sourceFormatVersion, 1);
      expect(summary.templates, 0);
      expect(summary.recurringPlans, 0);
      expect(summary.recurringDrafts, 0);
    });

    test('旧包导入后，三张配置表在库里是空表而不是残留', () async {
      final String legacy = await legacyPayload();
      await engine.importFromJson(legacy);
      expect(await database.query('templates'), isEmpty);
      expect(await database.query('recurring_plans'), isEmpty);
      expect(await database.query('recurring_drafts'), isEmpty);
    });
  });

  group('格式版本兼容', () {
    test('来自更新格式的包被拒收，提示先升级', () async {
      await seedFullLedger();
      final Map<String, Object?> root =
          (await engine.exportToJson(pretty: false)).toMap();
      (root['header']! as Map<String, Object?>)['format_version'] =
          BackupDataEngine.formatVersion + 1;
      await expectLater(
        () => engine.importFromJson(jsonEncode(root)),
        throwsA(
          isA<BackupFormatException>().having(
            (BackupFormatException e) => e.message,
            'message',
            contains('升级'),
          ),
        ),
      );
    });

    test('比最低可读版本还旧的包被拒收', () async {
      await seedFullLedger();
      final Map<String, Object?> root =
          (await engine.exportToJson(pretty: false)).toMap();
      (root['header']! as Map<String, Object?>)['format_version'] =
          BackupDataEngine.minReadableFormatVersion - 1;
      await expectLater(
        () => engine.importFromJson(jsonEncode(root)),
        throwsA(
          isA<BackupFormatException>().having(
            (BackupFormatException e) => e.message,
            'message',
            contains('太旧'),
          ),
        ),
      );
    });
  });

  group('往返自检能抓住白名单漏列', () {
    test('正常库自检通过，issues 为空', () async {
      await seedFullLedger();
      final BackupRoundTripReport report = await engine.verifyRoundTrip();
      expect(report.ok, isTrue, reason: report.issues.join(' / '));
      expect(report.records, greaterThan(0));
    });

    test('库里多出一列不在白名单时，自检报出来', () async {
      await seedFullLedger();
      // 模拟「新版本加了列但忘了补白名单」：直接在库里加一列。
      await database.execute(
        "ALTER TABLE accounts ADD COLUMN nickname TEXT DEFAULT ''",
      );
      final BackupRoundTripReport report = await engine.verifyRoundTrip();
      expect(report.ok, isFalse);
      expect(report.issues.join(' '), contains('nickname'));
    });
  });

  group('导入失败要整包回滚', () {
    test('包里主键重复时抛 BackupFormatException 且库不动', () async {
      await seedFullLedger();
      final Map<String, Object?> root =
          (await engine.exportToJson(pretty: false)).toMap();
      final Map<String, Object?> data = root['data']! as Map<String, Object?>;
      final List<Object?> accounts = data['accounts']! as List<Object?>;
      accounts.add(accounts.first);
      (root['header']! as Map<String, Object?>)['record_count'] = data.values
          .map((Object? v) => (v! as List<Object?>).length)
          .fold<int>(0, (int a, int b) => a + b);
      final int before = Sqflite.firstIntValue(await database.rawQuery(
        'SELECT COUNT(*) FROM accounts',
      ))!;

      await expectLater(
        () => engine.importFromJson(jsonEncode(root)),
        throwsA(isA<BackupFormatException>()),
      );
      final int after = Sqflite.firstIntValue(await database.rawQuery(
        'SELECT COUNT(*) FROM accounts',
      ))!;
      expect(after, before, reason: '失败必须整包回滚，不能留下导了一半的库');
    });

    test('来自更高 schema 版本的包被拒收', () async {
      await seedFullLedger();
      final Map<String, Object?> root =
          (await engine.exportToJson(pretty: false)).toMap();
      (root['header']! as Map<String, Object?>)['schema_version'] =
          kDatabaseVersion + 1;
      await expectLater(
        () => engine.importFromJson(jsonEncode(root)),
        throwsA(isA<BackupFormatException>()),
      );
    });
  });
}
