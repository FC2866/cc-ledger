import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/projects/presentation/providers/project_providers.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/providers/account_providers.dart';
import 'package:ledger/features/transactions/presentation/providers/transaction_providers.dart';

/// 表现层 Provider 的联动契约。
///
/// 三件必须成立的事：
/// 1. 切视角 → 流水列表**自动**重查（不需要 UI 手动调用刷新）；
/// 2. 记一笔 → 流水列表与账户余额**同时**更新，且金额相扣；
/// 3. 项目盈亏 → 数据源正确，且在写入后自动重算。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final appDb = AppDatabase.instance;

  late ProviderContainer container;
  late TransactionDao txDao;
  late AccountDao accountDao;
  late ProjectDao projectDao;

  Future<void> boot() async {
    final database = await appDb.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    accountDao = AccountDao(database: database);
    projectDao = ProjectDao(database: database);

    container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);

    for (final account in <AccountModel>[
      const AccountModel(
          id: 'acc-a', name: '账户A', balanceCents: 0, createdAt: 1),
      const AccountModel(
          id: 'acc-b', name: '账户B', balanceCents: 0, createdAt: 2),
    ]) {
      await accountDao.insert(account);
    }
    for (final id in <String>['proj-a', 'proj-b']) {
      await projectDao.insert(ProjectModel(
        id: id,
        name: '项目$id',
        initialInvestmentCents: 100000,
        createdAt: 3,
      ));
    }
  }

  /// 直接经 DAO 造数据（绕过 Notifier，用于铺场景）。
  Future<void> seedTx({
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

  tearDown(() async {
    await appDb.resetForTest();
  });

  group('transactionListNotifierProvider：视角切换自动重查', () {
    test('默认 personal 视角：只返回 project_id IS NULL 的流水', () async {
      await boot();
      await seedTx(id: 'p1', amountCents: 2000, type: TransactionType.expense);
      await seedTx(
          id: 'a1',
          amountCents: 3000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final list = await container.read(transactionListNotifierProvider.future);

      expect(list.map((t) => t.id), <String>['p1']);
    });

    test('切到 all 视角后自动重查，拿到全盘流水', () async {
      await boot();
      await seedTx(id: 'p1', amountCents: 2000, type: TransactionType.expense);
      await seedTx(
          id: 'a1',
          amountCents: 3000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      expect(
          (await container.read(transactionListNotifierProvider.future)).length,
          1);

      container
          .read(activeLedgerScopeProvider.notifier)
          .setScope(LedgerScope.all);

      final list = await container.read(transactionListNotifierProvider.future);
      expect(list.map((t) => t.id).toSet(), <String>{'p1', 'a1'});
    });

    test('selectProject 后自动重查，只拿到该项目的流水', () async {
      await boot();
      await seedTx(id: 'p1', amountCents: 2000, type: TransactionType.expense);
      await seedTx(
          id: 'a1',
          amountCents: 3000,
          type: TransactionType.expense,
          projectId: 'proj-a');
      await seedTx(
          id: 'b1',
          amountCents: 4000,
          type: TransactionType.expense,
          projectId: 'proj-b');

      await container.read(transactionListNotifierProvider.future);

      container
          .read(activeLedgerScopeProvider.notifier)
          .selectProject('proj-a');

      final list = await container.read(transactionListNotifierProvider.future);
      expect(list.map((t) => t.id), <String>['a1']);
    });

    test('切回 personal 后旧项目的流水不会残留', () async {
      await boot();
      await seedTx(id: 'p1', amountCents: 2000, type: TransactionType.expense);
      await seedTx(
          id: 'a1',
          amountCents: 3000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final notifier = container.read(activeLedgerScopeProvider.notifier);
      notifier.selectProject('proj-a');
      expect(
          (await container.read(transactionListNotifierProvider.future))
              .single
              .id,
          'a1');

      notifier.reset();
      final list = await container.read(transactionListNotifierProvider.future);
      expect(list.map((t) => t.id), <String>['p1']);
    });

    test('列表按 date DESC 排序（最新在上）', () async {
      await boot();
      await seedTx(
          id: 'old',
          amountCents: 100,
          type: TransactionType.expense,
          date: 1000);
      await seedTx(
          id: 'new',
          amountCents: 200,
          type: TransactionType.expense,
          date: 9000);

      final list = await container.read(transactionListNotifierProvider.future);

      expect(list.map((t) => t.id).toList(), <String>['new', 'old']);
    });

    test('视角变化会触发 Provider 失效（listen 能观察到重建）', () async {
      await boot();
      await container.read(transactionListNotifierProvider.future);

      var rebuilds = 0;
      container.listen(
        transactionListNotifierProvider,
        (_, __) => rebuilds++,
        fireImmediately: false,
      );

      container
          .read(activeLedgerScopeProvider.notifier)
          .setScope(LedgerScope.all);
      await container.read(transactionListNotifierProvider.future);

      expect(rebuilds, greaterThan(0), reason: '视角切换必须让流水列表重建');
    });
  });

  group('addTransaction：流水与余额联动', () {
    test('新增支出后，流水列表出现该笔且账户余额扣减', () async {
      await boot();
      await container.read(transactionListNotifierProvider.future);
      await container.read(accountListNotifierProvider.future);

      await container
          .read(transactionListNotifierProvider.notifier)
          .addTransaction(
            TransactionModel.createFromCents(
              id: 'tx-new',
              amountCents: 3000,
              type: TransactionType.expense,
              accountId: 'acc-a',
              date: 5000,
            ),
          );

      final list = await container.read(transactionListNotifierProvider.future);
      expect(list.map((t) => t.id), contains('tx-new'));

      final accounts = await container.read(accountListNotifierProvider.future);
      expect(accounts.firstWhere((a) => a.id == 'acc-a').balanceCents, -3000);
    });

    test('新增收入后余额增加', () async {
      await boot();
      await container.read(accountListNotifierProvider.future);

      await container
          .read(transactionListNotifierProvider.notifier)
          .addTransaction(
            TransactionModel.createFromCents(
              id: 'tx-in',
              amountCents: 500000,
              type: TransactionType.income,
              accountId: 'acc-b',
            ),
          );

      final accounts = await container.read(accountListNotifierProvider.future);
      expect(accounts.firstWhere((a) => a.id == 'acc-b').balanceCents, 500000);
    });

    test('转账：两个账户一减一加，总额守恒，且不计入项目收支', () async {
      await boot();
      await container.read(accountListNotifierProvider.future);

      await container
          .read(transactionListNotifierProvider.notifier)
          .addTransaction(
            TransactionModel.createFromCents(
              id: 'tx-tr',
              amountCents: 12345,
              type: TransactionType.transfer,
              accountId: 'acc-a',
              targetAccountId: 'acc-b',
              projectId: 'proj-a',
            ),
          );

      final accounts = await container.read(accountListNotifierProvider.future);
      final a = accounts.firstWhere((x) => x.id == 'acc-a').balanceCents;
      final b = accounts.firstWhere((x) => x.id == 'acc-b').balanceCents;
      expect(a, -12345);
      expect(b, 12345);
      expect(a + b, 0);
    });

    test('连续记账两次，余额累加正确（不是覆盖）', () async {
      await boot();
      final notifier = container.read(transactionListNotifierProvider.notifier);

      await notifier.addTransaction(TransactionModel.createFromCents(
        id: 'tx-1',
        amountCents: 1000,
        type: TransactionType.expense,
        accountId: 'acc-a',
      ));
      await notifier.addTransaction(TransactionModel.createFromCents(
        id: 'tx-2',
        amountCents: 2500,
        type: TransactionType.expense,
        accountId: 'acc-a',
      ));

      final accounts = await container.read(accountListNotifierProvider.future);
      expect(accounts.firstWhere((a) => a.id == 'acc-a').balanceCents, -3500);
    });

    test('新增项目流水后，切到 all 视角能看到，personal 视角看不到', () async {
      await boot();
      await container
          .read(transactionListNotifierProvider.notifier)
          .addTransaction(
            TransactionModel.createFromCents(
              id: 'tx-proj',
              amountCents: 8000,
              type: TransactionType.expense,
              accountId: 'acc-a',
              projectId: 'proj-a',
            ),
          );

      expect(
        (await container.read(transactionListNotifierProvider.future)).isEmpty,
        isTrue,
        reason: 'personal 视角不应看到项目流水',
      );

      container
          .read(activeLedgerScopeProvider.notifier)
          .setScope(LedgerScope.all);
      final all = await container.read(transactionListNotifierProvider.future);
      expect(all.map((t) => t.id), contains('tx-proj'));
    });

    test('记账失败（账户不存在）时抛出，且列表与余额都不变', () async {
      await boot();
      await container.read(transactionListNotifierProvider.future);
      await container.read(accountListNotifierProvider.future);

      await expectLater(
        container.read(transactionListNotifierProvider.notifier).addTransaction(
              TransactionModel.createFromCents(
                id: 'tx-bad',
                amountCents: 1000,
                type: TransactionType.expense,
                accountId: 'acc-not-exist',
              ),
            ),
        throwsA(anything),
      );

      final list = await container.read(transactionListNotifierProvider.future);
      expect(list.map((t) => t.id), isNot(contains('tx-bad')));

      final accounts = await container.read(accountListNotifierProvider.future);
      expect(accounts.firstWhere((a) => a.id == 'acc-a').balanceCents, 0);
    });
  });

  group('deleteTransaction：删除后余额复原', () {
    test('删除支出后，流水消失且余额回到 0', () async {
      await boot();
      final notifier = container.read(transactionListNotifierProvider.notifier);

      await notifier.addTransaction(TransactionModel.createFromCents(
        id: 'tx-del',
        amountCents: 4000,
        type: TransactionType.expense,
        accountId: 'acc-a',
      ));

      expect(
        (await container.read(accountListNotifierProvider.future))
            .firstWhere((a) => a.id == 'acc-a')
            .balanceCents,
        -4000,
      );

      await notifier.deleteTransaction('tx-del');

      expect((await container.read(transactionListNotifierProvider.future)),
          isEmpty);
      expect(
        (await container.read(accountListNotifierProvider.future))
            .firstWhere((a) => a.id == 'acc-a')
            .balanceCents,
        0,
      );
    });

    test('删除不存在的 id 不抛错（幂等）', () async {
      await boot();
      await container.read(transactionListNotifierProvider.future);

      await container
          .read(transactionListNotifierProvider.notifier)
          .deleteTransaction('tx-ghost');

      expect((await container.read(transactionListNotifierProvider.future)),
          isEmpty);
    });
  });

  group('projectListNotifierProvider', () {
    test('只返回 active 项目，归档的不在其中', () async {
      await boot();
      await projectDao.archive('proj-b');

      final projects = await container.read(projectListNotifierProvider.future);

      expect(projects.map((p) => p.id), <String>['proj-a']);
    });

    test('addProject 后新项目出现在列表里', () async {
      await boot();
      await container.read(projectListNotifierProvider.future);

      await container.read(projectListNotifierProvider.notifier).addProject(
            ProjectModel.create(
              id: 'proj-new',
              name: '新项目',
              initialInvestment: 500,
              nowMs: 9000,
            ),
          );

      final projects = await container.read(projectListNotifierProvider.future);
      expect(projects.map((p) => p.id), contains('proj-new'));
    });

    test('archiveProject 后项目从 active 列表消失', () async {
      await boot();
      await container.read(projectListNotifierProvider.future);

      await container
          .read(projectListNotifierProvider.notifier)
          .archiveProject('proj-a');

      final projects = await container.read(projectListNotifierProvider.future);
      expect(projects.map((p) => p.id), isNot(contains('proj-a')));
    });
  });

  group('projectMetricsFamily', () {
    test('按项目 id 计算盈亏指标', () async {
      await boot();
      await seedTx(
          id: 'a-in',
          amountCents: 30000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await seedTx(
          id: 'a-out',
          amountCents: 5000,
          type: TransactionType.expense,
          projectId: 'proj-a');

      final metrics =
          await container.read(projectMetricsFamily('proj-a').future);

      expect(metrics.projectId, 'proj-a');
      expect(metrics.incomeCents, 30000);
      expect(metrics.expenseCents, 5000);
      expect(metrics.netCents, 25000);
      expect(metrics.initialInvestmentCents, 100000);
      expect(metrics.isBreakEven, isFalse);
      expect(metrics.remainingToBreakEvenCents, 75000);
    });

    test('Family 之间互不干扰：两个项目各自的指标', () async {
      await boot();
      await seedTx(
          id: 'a-in',
          amountCents: 30000,
          type: TransactionType.income,
          projectId: 'proj-a');
      await seedTx(
          id: 'b-out',
          amountCents: 20000,
          type: TransactionType.expense,
          projectId: 'proj-b');

      final a = await container.read(projectMetricsFamily('proj-a').future);
      final b = await container.read(projectMetricsFamily('proj-b').future);

      expect(a.incomeCents, 30000);
      expect(a.expenseCents, 0);
      expect(b.incomeCents, 0);
      expect(b.expenseCents, 20000);
    });

    test('转账不计入项目盈亏', () async {
      await boot();
      await seedTx(
        id: 'a-tr',
        amountCents: 50000,
        type: TransactionType.transfer,
        projectId: 'proj-a',
        accountId: 'acc-a',
        targetAccountId: 'acc-b',
      );

      final metrics =
          await container.read(projectMetricsFamily('proj-a').future);

      expect(metrics.incomeCents, 0);
      expect(metrics.expenseCents, 0);
      expect(metrics.netCents, 0);
    });

    test('记账后指标自动重算（watch ledgerRevisionProvider）', () async {
      await boot();
      final first = await container.read(projectMetricsFamily('proj-a').future);
      expect(first.incomeCents, 0);

      container
          .read(activeLedgerScopeProvider.notifier)
          .selectProject('proj-a');
      await container
          .read(transactionListNotifierProvider.notifier)
          .addTransaction(
            TransactionModel.createFromCents(
              id: 'tx-m',
              amountCents: 7000,
              type: TransactionType.income,
              accountId: 'acc-a',
              projectId: 'proj-a',
            ),
          );

      final after = await container.read(projectMetricsFamily('proj-a').future);
      expect(after.incomeCents, 7000);
      expect(after.netCents, 7000);
    });

    test('项目不存在时进入 error 状态并抛出 StateError', () async {
      await boot();

      await expectLater(
        container.read(projectMetricsFamily('proj-missing').future),
        throwsA(isA<StateError>()),
      );
    });

    test('归档项目的指标仍然可查（历史账目可追溯）', () async {
      await boot();
      await projectDao.archive('proj-b');
      await seedTx(
          id: 'b-in',
          amountCents: 9000,
          type: TransactionType.income,
          projectId: 'proj-b');

      final metrics =
          await container.read(projectMetricsFamily('proj-b').future);

      expect(metrics.incomeCents, 9000);
    });
  });
}
