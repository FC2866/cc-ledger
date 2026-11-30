import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 首页环比行（V12 批 2）。
///
/// 三件事必须对：涨跌方向、颜色算好还是坏（支出涨是坏）、
/// 以及上月没有数据时写「上月无数据」而不是 +100%。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late TransactionDao transactions;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    transactions = TransactionDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '现金', balanceCents: 0, createdAt: 1),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpDashboard(WidgetTester tester) async {
    tester.view.physicalSize = const Size(420, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(theme: AppTheme.dark, home: const DashboardScreen()),
      ),
    );
    await settle(tester);
  }

  Future<void> seed({
    required String id,
    required int amountCents,
    required TransactionType type,
    required DateTime when,
  }) async {
    await transactions.insertTransaction(
      TransactionModel.createFromCents(
        id: id,
        amountCents: amountCents,
        type: type,
        accountId: 'acc-a',
        date: when.millisecondsSinceEpoch,
      ),
      writeLog: false,
    );
  }

  Text deltaText(WidgetTester tester, String key) {
    return tester.widget<Text>(find.byKey(ValueKey<String>(key)));
  }

  testWidgets('上月没有数据时写「上月无数据」', (WidgetTester tester) async {
    await seed(
      id: 't1',
      amountCents: 3000,
      type: TransactionType.expense,
      when: DateTime.now(),
    );
    await pumpDashboard(tester);

    expect(deltaText(tester, 'summary-expense-delta').data, '上月无数据');
  });

  testWidgets('支出比上月少：负数百分比，颜色算好', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    await seed(
      id: 't1',
      amountCents: 5000,
      type: TransactionType.expense,
      when: DateTime(now.year, now.month - 1, 15, 12),
    );
    await seed(
      id: 't2',
      amountCents: 4000,
      type: TransactionType.expense,
      when: now,
    );
    await pumpDashboard(tester);

    final Text delta = deltaText(tester, 'summary-expense-delta');
    expect(delta.data, '-20.0%');
    // 支出降了是好事，颜色必须是收入色而不是 error。
    expect(
      delta.style!.color,
      AppTheme.incomeColor(
          Theme.of(tester.element(find.byType(DashboardScreen))).brightness),
    );
  });

  testWidgets('支出比上月多：正数百分比，颜色算坏', (WidgetTester tester) async {
    final DateTime now = DateTime.now();
    await seed(
      id: 't1',
      amountCents: 4000,
      type: TransactionType.expense,
      when: DateTime(now.year, now.month - 1, 15, 12),
    );
    await seed(
      id: 't2',
      amountCents: 5000,
      type: TransactionType.expense,
      when: now,
    );
    await pumpDashboard(tester);

    final Text delta = deltaText(tester, 'summary-expense-delta');
    expect(delta.data, '+25.0%');
    expect(
      delta.style!.color,
      Theme.of(tester.element(find.byType(DashboardScreen))).colorScheme.error,
    );
  });
}
