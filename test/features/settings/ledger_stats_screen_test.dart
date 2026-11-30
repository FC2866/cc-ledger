import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/settings/presentation/ledger_stats_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 数据管理（家底）页（V7 二）。
///
/// 这一页没有交互，测的是三件事：
/// 1. 九个数字都报得出来（漏一个就等于「我不知道我有没有」）；
/// 2. 账户/项目在「总数 != 在用数」时把在用数说出来；
/// 3. 数字跟着账本变 —— 加一笔账再回来，笔数要动。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late ProviderContainer container;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 14; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const LedgerStatsScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  String valueOf(WidgetTester tester, String itemKey) =>
      tester.widget<Text>(find.byKey(ValueKey<String>('$itemKey-value'))).data!;

  testWidgets('空账本时九个数字都在，且都是 0', (WidgetTester tester) async {
    await pumpScreen(tester);

    for (final String key in <String>[
      'stats-transactions',
      'stats-accounts',
      'stats-categories',
      'stats-projects',
      'stats-tags',
      'stats-templates',
      'stats-recurring',
      'stats-drafts',
      'stats-snapshots',
    ]) {
      expect(
        find.byKey(ValueKey<String>(key)),
        findsOneWidget,
        reason: '缺 $key 就等于有一项家底看不见',
      );
    }

    // 新建库自带 4 个账户与 15 个分类（DDL 的种子数据），其余是 0。
    expect(valueOf(tester, 'stats-transactions'), '0');
    expect(valueOf(tester, 'stats-accounts'), '4');
    expect(valueOf(tester, 'stats-categories'), '15');
    expect(valueOf(tester, 'stats-tags'), '0');
  });

  testWidgets('交易笔数跟着库走', (WidgetTester tester) async {
    await AccountDao(database: database).insert(
      const AccountModel(
        id: 'acc-a',
        name: '微信钱包',
        balanceCents: 0,
        createdAt: 1,
      ),
    );
    for (int i = 0; i < 3; i++) {
      await TransactionDao(database: database).insertTransaction(
        TransactionModel(
          id: 'tx-$i',
          amountCents: 100 * (i + 1),
          type: TransactionType.expense,
          accountId: 'acc-a',
          tags: i == 0 ? const <String>['进货', '报销'] : const <String>[],
          date: 1,
          createdAt: 1,
          updatedAt: 1,
        ),
      );
    }

    await pumpScreen(tester);

    expect(valueOf(tester, 'stats-transactions'), '3');
    expect(
      valueOf(tester, 'stats-tags'),
      '2',
      reason: '标签数报的是「不同标签几个」，不是「打了标签的几笔」',
    );
  });

  testWidgets('账户与项目在「总数 != 在用」时把在用数补在说明里', (WidgetTester tester) async {
    final AccountDao accountDao = AccountDao(database: database);
    await accountDao.insert(
      const AccountModel(
        id: 'acc-a',
        name: '微信钱包',
        balanceCents: 0,
        createdAt: 1,
      ),
    );
    await accountDao.insert(
      const AccountModel(
        id: 'acc-b',
        name: '旧卡',
        balanceCents: 0,
        isActive: false,
        createdAt: 2,
      ),
    );
    final ProjectDao projectDao = ProjectDao(database: database);
    await projectDao.insert(
      const ProjectModel(
        id: 'proj-a',
        name: '夜市摊',
        initialInvestmentCents: 0,
        createdAt: 3,
      ),
    );
    await projectDao.insert(
      const ProjectModel(
        id: 'proj-b',
        name: '去年的摊',
        initialInvestmentCents: 0,
        status: ProjectStatus.archived,
        createdAt: 4,
      ),
    );

    await pumpScreen(tester);

    // 新建库自带 4 个账户，再加这里的 2 个；其中停用的 1 个不算「在用」。
    expect(valueOf(tester, 'stats-accounts'), '6');
    expect(find.text('在用 5'), findsOneWidget);
    expect(valueOf(tester, 'stats-projects'), '2');
    expect(find.text('进行中 1'), findsOneWidget);
  });

  testWidgets('底部说明写清这些数只算本机', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(
      find.text('这些数字只统计这台手机上的本地数据，不含坚果云上的备份。'),
      findsOneWidget,
    );
  });
}
