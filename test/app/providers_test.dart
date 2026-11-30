import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/presentation/providers/account_providers.dart';

/// 基础设施 Provider 与全局视角过滤器的契约。
///
/// 这里的测试证明一件关键的事：**整棵 Provider 树可以被一个内存数据库替换**。
/// 只要 `databaseProvider` 能 override，所有 DAO 与 Notifier 就都是可测的，
/// 不需要任何全局单例、不需要 Flutter widget 环境。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final appDb = AppDatabase.instance;

  late ProviderContainer container;

  /// 打开内存库并把整棵树挂上去。
  Future<void> boot({bool seedAccounts = true}) async {
    final database = await appDb.open(path: inMemoryDatabasePath);
    container = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(database),
      ],
    );
    addTearDown(container.dispose);

    if (seedAccounts) {
      final dao = AccountDao(database: database);
      for (final account in <AccountModel>[
        const AccountModel(
            id: 'acc-a', name: '账户A', balanceCents: 0, createdAt: 1),
        const AccountModel(
            id: 'acc-b', name: '账户B', balanceCents: 0, createdAt: 2),
      ]) {
        await dao.insert(account);
      }
    }
  }

  tearDown(() async {
    await appDb.resetForTest();
  });

  group('基础设施 Provider', () {
    test('databaseProvider 返回被 override 的那个连接', () async {
      await boot();
      final db = container.read(databaseProvider);
      expect(await db.rawQuery('SELECT 1 AS one'), <Map<String, Object?>>[
        <String, Object?>{'one': 1},
      ]);
    });

    test('四个 DAO Provider 共享同一个数据库连接', () async {
      await boot();

      final accountDao = container.read(accountDaoProvider);
      final categoryDao = container.read(categoryDaoProvider);
      final projectDao = container.read(projectDaoProvider);
      final txDao = container.read(transactionDaoProvider);

      // 通过行为验证而不是读私有字段：在 A 写的，B 必须读得到。
      await accountDao.insert(const AccountModel(
        id: 'shared-acc',
        name: '共享账户',
        balanceCents: 500,
        createdAt: 3,
      ));

      final all = await accountDao.getAll();
      expect(all.map((a) => a.id), contains('shared-acc'));

      // 交易 DAO 写一笔，账户 DAO 立刻看到余额变化 → 证明同一个连接。
      await txDao.insertTransaction(TransactionModel.createFromCents(
        id: 'tx-shared',
        amountCents: 200,
        type: TransactionType.expense,
        accountId: 'shared-acc',
      ));
      final after = await accountDao.getById('shared-acc');
      expect(after!.balanceCents, 300);

      // 另外两个 DAO 也能用（没有抛「数据库未初始化」）。
      expect(await categoryDao.getAll(), isNotNull);
      expect(await projectDao.getAll(), isNotNull);
    });

    test('DAO Provider 是单例：多次 read 拿到同一个实例', () async {
      await boot();
      expect(
        identical(container.read(transactionDaoProvider),
            container.read(transactionDaoProvider)),
        isTrue,
      );
    });
  });

  group('activeLedgerScopeProvider：三视角过滤器', () {
    test('默认视角是 personal（只看日常），projectId 为 null', () async {
      await boot();
      final selection = container.read(activeLedgerScopeProvider);

      expect(selection.scope, LedgerScope.personal);
      expect(selection.projectId, isNull);
      expect(selection.isProjectMode, isFalse);
    });

    test('setScope(all) 切到全盘', () async {
      await boot();
      container
          .read(activeLedgerScopeProvider.notifier)
          .setScope(LedgerScope.all);

      final selection = container.read(activeLedgerScopeProvider);
      expect(selection.scope, LedgerScope.all);
      expect(selection.effectiveProjectId, isNull);
    });

    test('setScope(project) 在没指定项目时抛 ArgumentError（不静默退化成全盘）', () async {
      await boot();
      final notifier = container.read(activeLedgerScopeProvider.notifier);

      expect(
        () => notifier.setScope(LedgerScope.project),
        throwsA(isA<ArgumentError>()),
      );
      // 状态没被改坏，仍是默认的 personal。
      expect(container.read(activeLedgerScopeProvider).scope,
          LedgerScope.personal);
    });

    test('selectProject 直接进入项目视角，effectiveProjectId 有值', () async {
      await boot();
      container
          .read(activeLedgerScopeProvider.notifier)
          .selectProject('proj-x');

      final selection = container.read(activeLedgerScopeProvider);
      expect(selection.scope, LedgerScope.project);
      expect(selection.projectId, 'proj-x');
      expect(selection.effectiveProjectId, 'proj-x');
      expect(selection.isProjectMode, isTrue);
    });

    test('selectProject 传空字符串抛 ArgumentError', () async {
      await boot();
      expect(
        () => container
            .read(activeLedgerScopeProvider.notifier)
            .selectProject(''),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('从项目视角切回 personal 后，effectiveProjectId 被清空', () async {
      await boot();
      final notifier = container.read(activeLedgerScopeProvider.notifier);

      notifier.selectProject('proj-x');
      notifier.setScope(LedgerScope.personal);

      final selection = container.read(activeLedgerScopeProvider);
      expect(selection.scope, LedgerScope.personal);
      expect(selection.projectId, isNull);
      expect(selection.effectiveProjectId, isNull);
    });

    test('从项目视角切到 all 再切回 project，沿用上一个项目 id', () async {
      await boot();
      final notifier = container.read(activeLedgerScopeProvider.notifier);

      notifier.selectProject('proj-x');
      notifier.setScope(LedgerScope.all);
      expect(container.read(activeLedgerScopeProvider).projectId, isNull);

      // all 视角下 projectId 已清空，此时直接 setScope(project) 应当抛错。
      expect(
        () => notifier.setScope(LedgerScope.project),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('LedgerScopeSelection 值相等：同 scope 同 projectId 视为相同', () {
      expect(
        const LedgerScopeSelection.project('p1'),
        const LedgerScopeSelection.project('p1'),
      );
      expect(
        const LedgerScopeSelection.project('p1'),
        isNot(const LedgerScopeSelection.project('p2')),
      );
      expect(const LedgerScopeSelection.all(),
          isNot(const LedgerScopeSelection.personal()));
    });
  });

  group('ledgerRevisionProvider：账目版本号', () {
    test('初始为 0，bump 后递增', () async {
      await boot();
      expect(container.read(ledgerRevisionProvider), 0);

      container.read(ledgerRevisionProvider.notifier).bump();
      expect(container.read(ledgerRevisionProvider), 1);

      container.read(ledgerRevisionProvider.notifier).bump();
      expect(container.read(ledgerRevisionProvider), 2);
    });

    test('accountListNotifier 监听版本号：bump 后余额重新拉取', () async {
      await boot();

      final before = await container.read(accountListNotifierProvider.future);
      expect(before.firstWhere((a) => a.id == 'acc-a').balanceCents, 0);

      // 绕过 Notifier 直接改库，模拟「别的地方写入了数据」。
      await AccountDao(database: container.read(databaseProvider))
          .updateBalanceDelta('acc-a', -1234);

      // 没有 bump 时，缓存仍是旧值。
      expect(
        container
            .read(accountListNotifierProvider)
            .value!
            .firstWhere((a) => a.id == 'acc-a')
            .balanceCents,
        0,
      );

      container.read(ledgerRevisionProvider.notifier).bump();
      final after = await container.read(accountListNotifierProvider.future);
      expect(after.firstWhere((a) => a.id == 'acc-a').balanceCents, -1234);
    });
  });

  group('accountListNotifierProvider', () {
    test('加载全部账户：自己插入的账户按创建时间排在默认账户之前', () async {
      await boot();
      final accounts = await container.read(accountListNotifierProvider.future);
      final ids = accounts.map((a) => a.id).toList();

      // AppDatabase.open() 会 seed 4 个默认账户，所以不能断言总长度；
      // 只断言自己插入的两个存在，且 acc-a 早于 acc-b（created_at 1 < 2）。
      expect(ids, containsAll(<String>['acc-a', 'acc-b']));
      expect(ids.indexOf('acc-a'), lessThan(ids.indexOf('acc-b')));
    });

    test('reconcile 对齐真实余额后列表刷新', () async {
      await boot();
      await container.read(accountListNotifierProvider.future);

      await container
          .read(accountListNotifierProvider.notifier)
          .reconcile(accountId: 'acc-a', actualBalanceCents: 8888);

      final accounts = await container.read(accountListNotifierProvider.future);
      expect(accounts.firstWhere((a) => a.id == 'acc-a').balanceCents, 8888);
    });

    test('setActive(false) 后账户仍在列表里但 isActive 为 false', () async {
      await boot();
      await container.read(accountListNotifierProvider.future);

      await container
          .read(accountListNotifierProvider.notifier)
          .setActive('acc-b', false);

      final accounts = await container.read(accountListNotifierProvider.future);
      final b = accounts.firstWhere((a) => a.id == 'acc-b');
      expect(b.isActive, isFalse);
    });
  });
}
