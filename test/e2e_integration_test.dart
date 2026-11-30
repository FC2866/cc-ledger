import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/backup/backup_data_engine.dart';
import 'package:ledger/core/backup/backup_orchestrator.dart';
import 'package:ledger/core/backup/backup_providers.dart';
import 'package:ledger/core/crypto/aes_security_helper.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/database/seed_data.dart';
import 'package:ledger/core/money.dart';
import 'package:ledger/features/dashboard/domain/dashboard_summary.dart';
import 'package:ledger/features/dashboard/presentation/providers/dashboard_providers.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/domain/project_calculator.dart';
import 'package:ledger/features/projects/presentation/providers/project_providers.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/providers/account_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/category_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/transaction_providers.dart';

/// 全链路 E2E 集成终测（指令 19）。
///
/// ## 这个文件为什么一个 Mock 都没有
///
/// 单元测试允许替身，因为它回答的是「一个函数在给定输入下返回什么」；
/// E2E 回答的是「这一整套东西接起来还能不能跑」。一旦在 E2E 里塞进假数据库
/// 或假 DAO，被换掉的恰好是真正会出问题的那一层：
///
/// - 假 DAO 不会暴露 SQL 写错、外键顺序错、事务没提交；
/// - 假数据库不会暴露 INTEGER 金额列被写成 REAL、PRAGMA foreign_keys 没开；
/// - 假 Provider 不会暴露「写完库没人 bump 版本号，界面停在旧数字」。
///
/// 所以这里全走真货：真的 sqflite（内存库，仍是同一条 SQLite 引擎）、
/// 真的建表 + 种子数据、真的 Riverpod 容器、真的 BackupDataEngine。
/// 唯一没有触碰的是 WebDAV 网络层 —— 那需要真实坚果云账号，本机不可达；
/// 但它依赖的那段加密编码逻辑仍然调用生产代码 [encodeBackupForTest]。
///
/// ## 五段链路
///
/// A 开荒初始化 → B 多模式记账 → C 看板与项目核算 → D 手动平账 → E 灾备还原。
/// 最后 group F 把五段串成一条真实用户路径：从空 App 一路走到
/// 「删库还原后一分不差」。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final AppDatabase appDb = AppDatabase.instance;

  late ProviderContainer container;

  /// 开荒：打开一个全新内存库（建表 + 灌种子），并把 Provider 树挂上去。
  ///
  /// 用 [inMemoryDatabasePath] 而不是临时文件：每次 open 都是一张干净的库，
  /// 用例之间不互相污染，也不需要 tearDown 删文件。
  Future<void> boot() async {
    final Database database = await appDb.open(path: inMemoryDatabasePath);
    container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);

    // 预热账户列表。dashboardBalanceProvider 是同步 Provider，读的是
    // accountListNotifierProvider 的**当前**值；这个 AsyncNotifier 第一次
    // 被读之前还没有值，同步读会拿到 0 —— 那是「还没加载」，不是「资产为零」。
    // 真实界面启动时同样会先 await 一次列表再渲染看板，这里把同样的前置做掉。
    await container.read(accountListNotifierProvider.future);
  }

  tearDown(() async {
    await appDb.resetForTest();
  });

  // ─────────────────── 查询辅助（全走真实 Provider） ───────────────────

  Future<List<AccountModel>> accounts() =>
      container.read(accountListNotifierProvider.future);

  Future<List<CategoryModel>> categories() =>
      container.read(categoryListNotifierProvider.future);

  Future<AccountModel> accountNamed(String name) async {
    final List<AccountModel> all = await accounts();
    return all.firstWhere(
      (AccountModel a) => a.name == name,
      orElse: () => throw StateError(
          '找不到账户：$name（实际：${all.map((AccountModel a) => a.name).toList()}）'),
    );
  }

  Future<CategoryModel> categoryNamed(String name, CategoryType type) async {
    final List<CategoryModel> all = await categories();
    return all.firstWhere(
      (CategoryModel c) => c.name == name && c.type == type,
      orElse: () => throw StateError('找不到分类：$name/${type.value}'),
    );
  }

  /// 记一笔：走真实 Notifier，因此「落库 + 余额增减 + 版本号 bump」全都真实发生。
  Future<TransactionModel> record({
    required int amountCents,
    required TransactionType type,
    required String accountId,
    String? targetAccountId,
    String? categoryId,
    String? projectId,
    String? note,
    TransactionSource sourceType = TransactionSource.manual,
    String? id,
    int? nowMs,
  }) {
    final TransactionModel draft = TransactionModel.createFromCents(
      amountCents: amountCents,
      type: type,
      accountId: accountId,
      targetAccountId: targetAccountId,
      categoryId: categoryId,
      projectId: projectId,
      note: note,
      sourceType: sourceType,
      id: id,
      nowMs: nowMs,
    );
    return container
        .read(transactionListNotifierProvider.notifier)
        .addTransaction(draft);
  }

  Future<ProjectModel> createProject({
    required String name,
    required int initialInvestmentCents,
    String? id,
  }) async {
    final ProjectModel project = ProjectModel(
      id: id ?? 'proj-${name.hashCode}',
      name: name,
      initialInvestmentCents: initialInvestmentCents,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await container
        .read(projectListNotifierProvider.notifier)
        .addProject(project);
    return project;
  }

  Future<ProjectMetrics> metricsOf(String projectId) =>
      container.read(projectMetricsFamily(projectId).future);

  Future<DashboardSummary> monthlySummary() =>
      container.read(dashboardSummaryProvider.future);

  Future<int> txCount(ProviderContainer c) =>
      c.read(transactionDaoProvider).count();

  /// 读「总资产」前必须先等账户列表这一轮重算落地。
  ///
  /// [dashboardBalanceProvider] 是同步 Provider，读的是 AsyncNotifier 的
  /// **当前**值。记账成功会 bump 版本号，账户列表随即进入重建，但重建是
  /// 异步的 —— 在它完成之前同步读到的还是上一轮的旧数字。真实界面不会
  /// 撞上这个问题（Widget 用 watch，重算完自然重建），测试里如果直接
  /// 同步读，就会把「还没算完」误判成「金额不对」。
  Future<int> totalOf(ProviderContainer c) async {
    await c.read(accountListNotifierProvider.future);
    return c.read(dashboardBalanceProvider);
  }

  // ═══════════════════════════ A 开荒初始化 ═══════════════════════════

  group('A 开荒初始化', () {
    test('首次打开就落库 4 个默认账户，余额全为 0 且启用', () async {
      await boot();

      final List<AccountModel> all = await accounts();

      expect(all.length, seedAccounts.length, reason: '默认账户数量必须与 seed_data 一致');
      expect(all.length, 4);
      expect(
        all.map((AccountModel a) => a.name).toSet(),
        <String>{'微信钱包', '支付宝', '招商银行', '现金'},
      );
      for (final AccountModel account in all) {
        expect(account.balanceCents, 0,
            reason: '${account.name} 初始余额必须是 0，不能凭空有钱');
        expect(account.isActive, isTrue);
        expect(account.id, isNotEmpty, reason: '种子 id 是 uuid，不能为空');
      }

      // 新装 App 的「总资产」必须是 0，不是 null 也不是 NaN。
      expect(await totalOf(container), 0);
    });

    test('首次打开就落库 15 个默认分类（支出 11 / 收入 4）', () async {
      await boot();

      final List<CategoryModel> all = await categories();

      expect(all.length, seedCategories.length);
      expect(all.length, 15);
      expect(
          all.where((CategoryModel c) => c.type == CategoryType.expense).length,
          11);
      expect(
          all.where((CategoryModel c) => c.type == CategoryType.income).length,
          4);

      final Set<String> expenseNames = all
          .where((CategoryModel c) => c.type == CategoryType.expense)
          .map((CategoryModel c) => c.name)
          .toSet();
      expect(
        expenseNames,
        <String>{
          '餐饮',
          '交通',
          '购物',
          '居住',
          '娱乐',
          '医疗',
          '通讯',
          '其他支出',
          '进货/材料',
          '摊位费',
          '运输/包装'
        },
      );

      final Set<String> incomeNames = all
          .where((CategoryModel c) => c.type == CategoryType.income)
          .map((CategoryModel c) => c.name)
          .toSet();
      expect(incomeNames, <String>{'工资', '兼职收入', '销售收入', '其他收入'});
    });

    test('开荒后没有任何流水、没有项目、当月汇总为空', () async {
      await boot();

      expect(await txCount(container), 0);
      expect(await container.read(projectDaoProvider).getAll(), isEmpty);

      final DashboardSummary summary = await monthlySummary();
      expect(summary.isEmpty, isTrue);
      expect(summary.incomeCents, 0);
      expect(summary.expenseCents, 0);
      expect(summary.netCents, 0);
    });
  });

  // ═══════════════════════════ B 多模式记账 ═══════════════════════════

  group('B 多模式记账', () {
    test('支出 ￥50.00 餐饮：落库 1 笔，微信钱包 -50', () async {
      await boot();
      final AccountModel wechat = await accountNamed('微信钱包');
      final CategoryModel food =
          await categoryNamed('餐饮', CategoryType.expense);

      await record(
        amountCents: Money.fromYuan(50),
        type: TransactionType.expense,
        accountId: wechat.id,
        categoryId: food.id,
        note: '午饭',
      );

      final List<TransactionModel> rows =
          await container.read(transactionDaoProvider).getTransactions();
      expect(rows.length, 1);
      expect(rows.single.amountCents, 5000);
      expect(rows.single.type, TransactionType.expense);
      expect(rows.single.categoryId, food.id);
      expect(rows.single.sourceType, TransactionSource.manual);

      expect((await accountNamed('微信钱包')).balanceCents, -5000);
      expect((await accountNamed('招商银行')).balanceCents, 0);
    });

    test('收入 ￥10,000.00 工资：招商银行 +10000', () async {
      await boot();
      final AccountModel bank = await accountNamed('招商银行');
      final CategoryModel salary =
          await categoryNamed('工资', CategoryType.income);

      await record(
        amountCents: Money.fromYuan(10000),
        type: TransactionType.income,
        accountId: bank.id,
        categoryId: salary.id,
        note: '十月工资',
      );

      expect((await accountNamed('招商银行')).balanceCents, 1000000);
      final List<TransactionModel> rows =
          await container.read(transactionDaoProvider).getTransactions();
      expect(rows.single.type, TransactionType.income);
      expect(rows.single.amountCents, 1000000);
    });

    test('转账 ￥2,000.00 招商银行→微信钱包：两腿都动，总额不变', () async {
      await boot();
      final AccountModel bank = await accountNamed('招商银行');
      final AccountModel wechat = await accountNamed('微信钱包');

      await record(
        amountCents: Money.fromYuan(10000),
        type: TransactionType.income,
        accountId: bank.id,
      );

      await record(
        amountCents: Money.fromYuan(2000),
        type: TransactionType.transfer,
        accountId: bank.id,
        targetAccountId: wechat.id,
        note: '转到微信',
      );

      expect((await accountNamed('招商银行')).balanceCents, 800000);
      expect((await accountNamed('微信钱包')).balanceCents, 200000);

      // 转账只是搬钱：资产合计不变。
      expect(await totalOf(container), 1000000);

      final List<TransactionModel> rows =
          await container.read(transactionDaoProvider).getTransactions();
      final TransactionModel transfer = rows.firstWhere(
          (TransactionModel t) => t.type == TransactionType.transfer);
      expect(transfer.accountId, bank.id);
      expect(transfer.targetAccountId, wechat.id);
      expect(transfer.categoryId, isNull, reason: '转账不该挂分类，否则月度收支会虚高');
    });

    test('项目「摆摊副业」支出 ￥300.00 + 收入 ￥800.00：都带 project_id', () async {
      await boot();
      final AccountModel wechat = await accountNamed('微信钱包');
      final CategoryModel material =
          await categoryNamed('进货/材料', CategoryType.expense);
      final CategoryModel sales =
          await categoryNamed('销售收入', CategoryType.income);

      final ProjectModel project = await createProject(
        name: '摆摊副业',
        initialInvestmentCents: Money.fromYuan(600),
        id: 'proj-stall',
      );

      await record(
        amountCents: Money.fromYuan(300),
        type: TransactionType.expense,
        accountId: wechat.id,
        categoryId: material.id,
        projectId: project.id,
        note: '进货',
      );
      await record(
        amountCents: Money.fromYuan(800),
        type: TransactionType.income,
        accountId: wechat.id,
        categoryId: sales.id,
        projectId: project.id,
        note: '出摊收入',
      );

      final List<TransactionModel> projectRows =
          await container.read(transactionDaoProvider).getByProject(project.id);
      expect(projectRows.length, 2);
      expect(
        projectRows.every((TransactionModel t) => t.projectId == project.id),
        isTrue,
      );

      // 项目流水在「个人日常」视角里必须不可见。
      final List<TransactionModel> personalRows = await container
          .read(transactionDaoProvider)
          .getTransactions(scope: LedgerScope.personal);
      expect(personalRows, isEmpty);
    });

    test('记账后账户列表与流水列表自动刷新（不需要手动 invalidate）', () async {
      await boot();
      final AccountModel cash = await accountNamed('现金');

      final AccountModel before =
          (await accounts()).firstWhere((AccountModel a) => a.id == cash.id);
      expect(before.balanceCents, 0);

      await record(
        amountCents: Money.fromYuan(88),
        type: TransactionType.expense,
        accountId: cash.id,
      );

      // 这里没有 invalidate 任何 provider —— 全靠 Notifier 里的 bump()。
      expect((await accountNamed('现金')).balanceCents, -8800);
      expect(await container.read(transactionListNotifierProvider.future),
          hasLength(1));
    });
  });

  // ═══════════════════════ C 看板与项目核算 ═══════════════════════

  /// 铺一条完整记账场景（B 段全部内容），供 C / D / E 复用。
  Future<void> seedFullScenario() async {
    final AccountModel wechat = await accountNamed('微信钱包');
    final AccountModel bank = await accountNamed('招商银行');
    final CategoryModel food = await categoryNamed('餐饮', CategoryType.expense);
    final CategoryModel salary = await categoryNamed('工资', CategoryType.income);
    final CategoryModel material =
        await categoryNamed('进货/材料', CategoryType.expense);
    final CategoryModel sales =
        await categoryNamed('销售收入', CategoryType.income);

    await createProject(
      name: '摆摊副业',
      initialInvestmentCents: Money.fromYuan(600),
      id: 'proj-stall',
    );

    await record(
      amountCents: Money.fromYuan(50),
      type: TransactionType.expense,
      accountId: wechat.id,
      categoryId: food.id,
      note: '午饭',
    );
    await record(
      amountCents: Money.fromYuan(10000),
      type: TransactionType.income,
      accountId: bank.id,
      categoryId: salary.id,
      note: '工资',
    );
    await record(
      amountCents: Money.fromYuan(2000),
      type: TransactionType.transfer,
      accountId: bank.id,
      targetAccountId: wechat.id,
      note: '转到微信',
    );
    await record(
      amountCents: Money.fromYuan(300),
      type: TransactionType.expense,
      accountId: wechat.id,
      categoryId: material.id,
      projectId: 'proj-stall',
      note: '进货',
    );
    await record(
      amountCents: Money.fromYuan(800),
      type: TransactionType.income,
      accountId: wechat.id,
      categoryId: sales.id,
      projectId: 'proj-stall',
      note: '出摊收入',
    );
  }

  group('C 看板与项目核算', () {
    test('总资产 = 全部账户余额之和（含项目里的钱）', () async {
      await boot();
      await seedFullScenario();

      // 微信 0 -50 +2000 -300 +800 = 2450 → 245000 分
      // 招商 10000 -2000 = 8000 → 800000 分
      expect((await accountNamed('微信钱包')).balanceCents, 245000);
      expect((await accountNamed('招商银行')).balanceCents, 800000);
      expect((await accountNamed('支付宝')).balanceCents, 0);
      expect((await accountNamed('现金')).balanceCents, 0);

      expect(await totalOf(container), 1045000);
      expect(
        await totalOf(container),
        totalBalanceCents(await accounts()),
        reason: '看板口径必须与 domain 纯函数一致',
      );
    });

    test('个人视角当月净收益：转账不计、项目流水不计', () async {
      await boot();
      await seedFullScenario();

      final DashboardSummary personal = await monthlySummary();
      expect(personal.incomeCents, 1000000, reason: '只有工资是个人视角的收入');
      expect(personal.expenseCents, 5000, reason: '只有午饭是个人视角的支出');
      expect(personal.count, 2, reason: '转账与项目流水都不计入笔数');
      expect(personal.netCents, 995000);
    });

    test('全盘视角当月净收益：项目收支一并计入', () async {
      await boot();
      await seedFullScenario();

      container
          .read(activeLedgerScopeProvider.notifier)
          .setScope(LedgerScope.all);
      final DashboardSummary all = await monthlySummary();

      expect(all.incomeCents, 1000000 + 80000);
      expect(all.expenseCents, 5000 + 30000);
      expect(all.count, 4);
      expect(all.netCents, 1080000 - 35000);
      expect(all.netCents, 1045000);
    });

    test('ProjectMetrics：净收益、未回本缺口、进度条、roi 口径', () async {
      await boot();
      await seedFullScenario();

      final ProjectMetrics metrics = await metricsOf('proj-stall');
      expect(metrics.incomeCents, 80000, reason: 'I = 累计收入');
      expect(metrics.expenseCents, 30000, reason: 'E = 累计支出');
      expect(metrics.netCents, 50000, reason: 'N = I - E');
      expect(metrics.initialInvestmentCents, 60000);

      expect(metrics.breakEvenGapCents, 10000, reason: 'B = 初始投入 - N');
      expect(metrics.remainingToBreakEvenCents, 10000);
      expect(metrics.surplusCents, 0);
      expect(metrics.isBreakEven, isFalse);
      expect(metrics.progress, closeTo(50000 / 60000, 1e-9));
      expect(metrics.roi, 0.0, reason: '未回本时 ROI 无意义，返回 0 而不是负数百分比');

      // 看板批量口径必须与单项目口径一致（两条代码路径不能各算各的）。
      final Map<String, ProjectMetrics> all =
          await container.read(projectMetricsAllProvider.future);
      expect(all['proj-stall']!.netCents, metrics.netCents);
      expect(all['proj-stall']!.progress, metrics.progress);
    });

    test('再赚 ￥150.00 即回本：进度条封顶 1.0，超出部分进 surplus', () async {
      await boot();
      await seedFullScenario();

      final AccountModel wechat = await accountNamed('微信钱包');
      await record(
        amountCents: Money.fromYuan(150),
        type: TransactionType.income,
        accountId: wechat.id,
        projectId: 'proj-stall',
        note: '再卖一批',
      );

      final ProjectMetrics metrics = await metricsOf('proj-stall');
      expect(metrics.netCents, 65000);
      expect(metrics.isBreakEven, isTrue);
      expect(metrics.progress, 1.0, reason: '进度条不能超过 100%');
      expect(metrics.breakEvenGapCents, -5000);
      expect(metrics.remainingToBreakEvenCents, 0);
      expect(metrics.surplusCents, 5000);
      expect(metrics.roi, closeTo((65000 - 60000) / 60000, 1e-9));
    });
  });

  // ═══════════════════════════ D 手动平账 ═══════════════════════════

  group('D 手动平账', () {
    test('招商银行从 8000 对到 7500：生成 system_adjustment 支出流水并写绝对值', () async {
      await boot();
      final AccountModel bank = await accountNamed('招商银行');
      final AccountModel wechat = await accountNamed('微信钱包');
      await record(
        amountCents: Money.fromYuan(10000),
        type: TransactionType.income,
        accountId: bank.id,
      );
      await record(
        amountCents: Money.fromYuan(2000),
        type: TransactionType.transfer,
        accountId: bank.id,
        targetAccountId: wechat.id,
      );
      expect((await accountNamed('招商银行')).balanceCents, 800000);

      final int before = await txCount(container);
      final ReconcileResult result = await container
          .read(accountListNotifierProvider.notifier)
          .reconcile(
              accountId: bank.id, actualBalanceCents: Money.fromYuan(7500));

      expect(result.beforeCents, 800000);
      expect(result.afterCents, 750000);
      expect(result.deltaCents, -50000);
      expect(result.changed, isTrue);

      final TransactionModel adjustment = result.transaction!;
      expect(adjustment.type, TransactionType.expense, reason: '钱变少了记支出');
      expect(adjustment.amountCents, 50000, reason: '金额取绝对值');
      expect(adjustment.accountId, bank.id);
      expect(adjustment.sourceType, TransactionSource.systemAdjustment);
      expect(adjustment.note, contains('手动平账'));
      expect(adjustment.note, contains('8000.00'));
      expect(adjustment.note, contains('7500.00'));

      // 余额写的是绝对值，且**没有**被 insertTransaction 再加减一次。
      expect((await accountNamed('招商银行')).balanceCents, 750000);
      expect(await txCount(container), before + 1);
    });

    test('余额已经对齐时平账：不写任何流水、不改任何余额', () async {
      await boot();
      final AccountModel cash = await accountNamed('现金');
      await record(
        amountCents: Money.fromYuan(120),
        type: TransactionType.income,
        accountId: cash.id,
      );
      final int before = await txCount(container);
      final int balanceBefore = (await accountNamed('现金')).balanceCents;

      final ReconcileResult result = await container
          .read(accountListNotifierProvider.notifier)
          .reconcile(accountId: cash.id, actualBalanceCents: balanceBefore);

      expect(result.changed, isFalse);
      expect(result.transaction, isNull);
      expect(result.deltaCents, 0);
      expect(await txCount(container), before);
      expect((await accountNamed('现金')).balanceCents, balanceBefore);
    });

    test('平账后总资产与看板同步刷新，且调整流水计入当月支出', () async {
      await boot();
      final AccountModel bank = await accountNamed('招商银行');
      await record(
        amountCents: Money.fromYuan(10000),
        type: TransactionType.income,
        accountId: bank.id,
      );
      final int totalBefore = await totalOf(container);

      await container.read(accountListNotifierProvider.notifier).reconcile(
          accountId: bank.id, actualBalanceCents: Money.fromYuan(9800));

      expect(await totalOf(container), totalBefore - 20000);
      final DashboardSummary summary = await monthlySummary();
      expect(summary.expenseCents, 20000, reason: '平账缺口按支出计入当月');
      expect(summary.incomeCents, 1000000);
      expect(summary.netCents, 980000);
    });
  });

  // ═══════════════════════ E 灾备导出与还原 ═══════════════════════

  group('E 灾备导出与还原', () {
    test('导出 JSON：头部七键固定，四表齐全，记录数自洽', () async {
      await boot();
      await createProject(
        name: '摆摊副业',
        initialInvestmentCents: Money.fromYuan(600),
        id: 'proj-stall',
      );
      final AccountModel cash = await accountNamed('现金');
      await record(
        amountCents: Money.fromYuan(66),
        type: TransactionType.expense,
        accountId: cash.id,
      );

      final BackupDataEngine engine = container.read(backupEngineProvider);
      final ExportPayload payload = await engine.exportToJson();

      expect(payload.recordCount, 4 + 15 + 1 + 1);

      final Map<String, Object?> root = payload.toMap();
      final Map<String, Object?> header =
          root['header']! as Map<String, Object?>;
      expect(header.keys.toSet(), <String>{
        'format',
        'format_version',
        'schema_version',
        'app_version',
        'export_timestamp',
        'record_count',
        'tables',
      });
      expect(header['format'], BackupDataEngine.formatTag);
      expect(header['format_version'], BackupDataEngine.formatVersion);
      expect(header['record_count'], payload.recordCount);
      expect(header['tables'], BackupDataEngine.tableOrder);

      final Map<String, Object?> data = root['data']! as Map<String, Object?>;
      expect(data.keys.toSet(), BackupDataEngine.tableOrder.toSet());
      expect((data['accounts']! as List<Object?>).length, 4);
      expect((data['categories']! as List<Object?>).length, 15);
      expect((data['projects']! as List<Object?>).length, 1);
      expect((data['transactions']! as List<Object?>).length, 1);
    });

    test('清库还原后：账户余额、流水数、项目指标 100% 吻合', () async {
      await boot();
      await seedFullScenario();

      final AccountModel bank = await accountNamed('招商银行');
      await container.read(accountListNotifierProvider.notifier).reconcile(
          accountId: bank.id, actualBalanceCents: Money.fromYuan(7500));

      // ── 记录还原前的完整快照 ──
      final BackupDataEngine engine = container.read(backupEngineProvider);
      final ExportPayload payload = await engine.exportToJson();

      final Map<String, int> balancesBefore = <String, int>{
        for (final AccountModel a in await accounts()) a.name: a.balanceCents,
      };
      final int txCountBefore = await txCount(container);
      final ProjectMetrics metricsBefore = await metricsOf('proj-stall');
      final int totalBefore = await totalOf(container);
      final DashboardSummary summaryBefore = await monthlySummary();
      expect(txCountBefore, 6, reason: '5 笔业务 + 1 笔平账');

      // ── 强清库：关连接 + 重开一个全新内存库（等价于卸载重装） ──
      await appDb.close();
      final Database fresh = await appDb.open(path: inMemoryDatabasePath);
      final ProviderContainer restored = ProviderContainer(
        overrides: <Override>[databaseProvider.overrideWithValue(fresh)],
      );
      addTearDown(restored.dispose);

      // 新库只有种子数据，业务数据确实没了 —— 否则后面的还原是假验证。
      expect(await txCount(restored), 0);
      final List<AccountModel> freshAccounts =
          await restored.read(accountListNotifierProvider.future);
      expect(freshAccounts.length, 4);
      expect(
        freshAccounts.every((AccountModel a) => a.balanceCents == 0),
        isTrue,
      );
      expect(await restored.read(projectDaoProvider).getAll(), isEmpty);

      // ── 还原 ──
      final ImportSummary summary =
          await restored.read(backupControllerProvider).import(payload.json);
      expect(summary.cleared, isTrue);
      expect(summary.accounts, 4);
      expect(summary.categories, 15);
      expect(summary.projects, 1);
      expect(summary.transactions, 6);
      expect(summary.total, payload.recordCount);

      // ── 逐项对账：一分不差 ──
      final List<AccountModel> accountsAfter =
          await restored.read(accountListNotifierProvider.future);
      expect(
        <String, int>{
          for (final AccountModel a in accountsAfter) a.name: a.balanceCents,
        },
        balancesBefore,
      );
      expect(await txCount(restored), txCountBefore);
      expect(await totalOf(restored), totalBefore);
      expect(totalBefore, 245000 + 750000);

      final DashboardSummary summaryAfter =
          await restored.read(dashboardSummaryProvider.future);
      expect(summaryAfter.incomeCents, summaryBefore.incomeCents);
      expect(summaryAfter.expenseCents, summaryBefore.expenseCents);
      expect(summaryAfter.count, summaryBefore.count);
      expect(summaryAfter.netCents, summaryBefore.netCents);

      final ProjectMetrics metricsAfter =
          await restored.read(projectMetricsFamily('proj-stall').future);
      expect(metricsAfter.incomeCents, metricsBefore.incomeCents);
      expect(metricsAfter.expenseCents, metricsBefore.expenseCents);
      expect(metricsAfter.netCents, metricsBefore.netCents);
      expect(metricsAfter.progress, metricsBefore.progress);
      expect(metricsAfter.isBreakEven, metricsBefore.isBreakEven);

      // 平账流水也必须原样回来（source_type 不能退化成 manual）。
      final List<TransactionModel> txAfter =
          await restored.read(transactionDaoProvider).getTransactions();
      expect(
        txAfter
            .where((TransactionModel t) =>
                t.sourceType == TransactionSource.systemAdjustment)
            .length,
        1,
      );
      expect(
        txAfter
            .where((TransactionModel t) => t.type == TransactionType.transfer)
            .length,
        1,
      );
    });

    test('加密备份：AES 往返后仍是同一份 JSON（还原前必须先解密）', () async {
      await boot();
      final AccountModel cash = await accountNamed('现金');
      await record(
        amountCents: Money.fromYuan(9),
        type: TransactionType.expense,
        accountId: cash.id,
      );

      final ExportPayload payload =
          await container.read(backupEngineProvider).exportToJson();
      const String password = 'e2e-password-2026';

      // 走生产代码里 WebDAV 上传用的同一段编码逻辑，不是测试自己另写一份。
      final List<int> encrypted = encodeBackupForTest(payload.json, password);
      // 长度必须按 **UTF-8 字节数** 算，不能按 String.length：
      // 备份 JSON 里全是中文账户名，一个汉字 UTF-8 占 3 字节、
      // String.length 只记 1 —— 用后者算出来的期望值会小一大截。
      final int plainBytes = utf8.encode(payload.json).length;
      expect(plainBytes, greaterThan(payload.json.length),
          reason: '中文必须真的占多字节，否则这条用例失去意义');
      expect(
        encrypted.length,
        AesSecurityHelper.headerLengthV2 +
            ((plainBytes ~/ 16) + 1) * 16 +
            AesSecurityHelper.tagLength,
      );

      final List<int> decrypted =
          AesSecurityHelper.decryptBytes(encrypted, password);
      // 必须按 UTF-8 解码：String.fromCharCodes 会把每个字节当一个码元，
      // 中文账户名会变成「å¾®ä¿¡é±å」。
      expect(utf8.decode(decrypted), payload.json);

      // 错口令必须被 HMAC 拦下，而不是解出一堆乱码再写进库。
      expect(
        () => AesSecurityHelper.decryptBytes(encrypted, 'wrong-password'),
        throwsA(isA<InvalidPasswordException>()),
      );
    });

    test('备份损坏（记录数被改）时拒收，不会写坏现有库', () async {
      await boot();
      final AccountModel cash = await accountNamed('现金');
      await record(
        amountCents: Money.fromYuan(5),
        type: TransactionType.expense,
        accountId: cash.id,
      );
      final BackupDataEngine engine = container.read(backupEngineProvider);
      final ExportPayload payload = await engine.exportToJson();

      final String tampered = payload.json.replaceFirst(
        '"record_count": 20',
        '"record_count": 21',
      );
      expect(tampered, isNot(payload.json), reason: '替换必须真的生效，否则这条用例是空转');

      await expectLater(
        engine.importFromJson(tampered),
        throwsA(isA<BackupFormatException>()),
      );
      // 现有数据没被 clearExisting 抹掉：事务整体回滚。
      expect(await txCount(container), 1);
      expect((await accountNamed('现金')).balanceCents, -500);
    });
  });

  // ═══════════════════════════ F 全链路串联 ═══════════════════════════

  group('F 全链路串联', () {
    test('开荒 → 记账 → 看板 → 平账 → 导出 → 清库 → 还原，全盘吻合', () async {
      // A 开荒
      await boot();
      expect((await accounts()).length, 4);
      expect((await categories()).length, 15);
      expect(await totalOf(container), 0);

      // B 记账
      final AccountModel wechat = await accountNamed('微信钱包');
      final AccountModel bank = await accountNamed('招商银行');
      final CategoryModel food =
          await categoryNamed('餐饮', CategoryType.expense);
      final CategoryModel salary =
          await categoryNamed('工资', CategoryType.income);
      final CategoryModel material =
          await categoryNamed('进货/材料', CategoryType.expense);
      final CategoryModel sales =
          await categoryNamed('销售收入', CategoryType.income);
      await createProject(
        name: '摆摊副业',
        initialInvestmentCents: Money.fromYuan(600),
        id: 'proj-stall',
      );
      await record(
        amountCents: Money.fromYuan(50),
        type: TransactionType.expense,
        accountId: wechat.id,
        categoryId: food.id,
      );
      await record(
        amountCents: Money.fromYuan(10000),
        type: TransactionType.income,
        accountId: bank.id,
        categoryId: salary.id,
      );
      await record(
        amountCents: Money.fromYuan(2000),
        type: TransactionType.transfer,
        accountId: bank.id,
        targetAccountId: wechat.id,
      );
      await record(
        amountCents: Money.fromYuan(300),
        type: TransactionType.expense,
        accountId: wechat.id,
        categoryId: material.id,
        projectId: 'proj-stall',
      );
      await record(
        amountCents: Money.fromYuan(800),
        type: TransactionType.income,
        accountId: wechat.id,
        categoryId: sales.id,
        projectId: 'proj-stall',
      );

      // C 看板
      expect(await totalOf(container), 1045000);
      final ProjectMetrics metrics = await metricsOf('proj-stall');
      expect(metrics.netCents, 50000);
      expect(metrics.progress, closeTo(5 / 6, 1e-9));

      // D 平账
      final ReconcileResult reconciled = await container
          .read(accountListNotifierProvider.notifier)
          .reconcile(
              accountId: bank.id, actualBalanceCents: Money.fromYuan(7500));
      expect(reconciled.changed, isTrue);
      expect(reconciled.deltaCents, -50000);
      expect(await totalOf(container), 995000);

      // E 导出 → 清库 → 还原
      final BackupDataEngine engine = container.read(backupEngineProvider);
      final ExportPayload payload = await engine.exportToJson();
      expect(payload.recordCount, 4 + 15 + 1 + 6);

      await appDb.close();
      final Database fresh = await appDb.open(path: inMemoryDatabasePath);
      final ProviderContainer restored = ProviderContainer(
        overrides: <Override>[databaseProvider.overrideWithValue(fresh)],
      );
      addTearDown(restored.dispose);
      expect(await txCount(restored), 0);

      await restored.read(backupControllerProvider).import(payload.json);

      expect(
        <String, int>{
          for (final AccountModel a
              in await restored.read(accountListNotifierProvider.future))
            a.name: a.balanceCents,
        },
        <String, int>{'微信钱包': 245000, '支付宝': 0, '招商银行': 750000, '现金': 0},
      );
      expect(await totalOf(restored), 995000);
      expect(await txCount(restored), 6);

      final ProjectMetrics restoredMetrics =
          await restored.read(projectMetricsFamily('proj-stall').future);
      expect(restoredMetrics.netCents, 50000);
      expect(restoredMetrics.progress, closeTo(5 / 6, 1e-9));
      expect(restoredMetrics.isBreakEven, isFalse);

      final DashboardSummary restoredSummary =
          await restored.read(dashboardSummaryProvider.future);
      expect(restoredSummary.incomeCents, 1000000);
      expect(restoredSummary.expenseCents, 5000 + 50000);
      expect(restoredSummary.netCents, 945000);
    });
  });
}
