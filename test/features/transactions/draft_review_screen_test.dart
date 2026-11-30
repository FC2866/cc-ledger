import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_draft_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';
import 'package:ledger/features/transactions/presentation/screens/draft_review_screen.dart';

/// 待确认草稿页（指令 23 二②）的交互契约。
///
/// 这一页最关键的一句话是「确认之前不会动账本里的钱」，所以测的是：
/// 草稿在页面上能勾选、确认要过弹窗、确认后钱才进账本、忽略只删草稿。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late RecurringDraftDao draftDao;
  late RecurringPlanDao planDao;
  late TransactionDao txDao;
  late String accountId;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    draftDao = RecurringDraftDao(database: database);
    planDao = RecurringPlanDao(database: database);
    txDao = TransactionDao(database: database);
    final List<AccountModel> accounts =
        await AccountDao(database: database).getAll();
    accountId = accounts.first.id;
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap() => ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child:
            MaterialApp(theme: AppTheme.dark, home: const DraftReviewScreen()),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// 草稿的 plan_id 是真外键（PRAGMA foreign_keys = ON），
  /// 所以必须先落一条周期计划，再铺草稿。
  Future<RecurringPlanModel> mkPlan({
    String name = '房租',
    double amount = 3500,
    TransactionType type = TransactionType.expense,
  }) async {
    final RecurringPlanModel plan = RecurringPlanModel.create(
      name: name,
      type: type,
      amount: amount,
      accountId: accountId,
      frequency: RecurrenceFrequency.monthly,
      dayOfMonth: 1,
      nowMs: DateTime(2026, 11, 29).millisecondsSinceEpoch,
    );
    await planDao.insert(plan);
    return plan;
  }

  Future<RecurringDraftModel> mkDraft({
    required RecurringPlanModel plan,
    int? dueAt,
  }) async {
    return draftDao.insert(
      RecurringDraftModel.fromPlan(
        plan,
        dueAt: dueAt ?? DateTime(2026, 11, 1).millisecondsSinceEpoch,
      ),
    );
  }

  testWidgets('没有草稿时给空态，并说明确认前不动账本', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('draft-empty')), findsOneWidget);
    // C5 把空态文案统一成「一句为什么 + 一句怎么办」，
    // 这里跟着改：断言语义（确认前不动账本）而不是整句原文。
    expect(find.textContaining('不动账本'), findsOneWidget);
  });

  testWidgets('草稿列出来，金额带方向号', (WidgetTester tester) async {
    final RecurringPlanModel plan = await mkPlan();
    await mkDraft(plan: plan);

    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('draft-list')), findsOneWidget);
    expect(find.text('房租'), findsOneWidget);
    expect(find.text('−￥3500.00'), findsOneWidget);
    // 副标题是「11 月 1 日 · 已过期 N 天」，N 随真实日期变，
    // 所以只断日期部分（到期状态另有 _dueLabel 的纯文本逻辑）。
    expect(find.textContaining('11 月 1 日'), findsOneWidget);
  });

  testWidgets('全选后点确认要先过弹窗，取消就一笔都不记', (WidgetTester tester) async {
    final RecurringPlanModel plan = await mkPlan();
    await mkDraft(plan: plan);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('draft-select-all')));
    await settle(tester);
    await tester
        .tap(find.byKey(const ValueKey<String>('draft-confirm-button')));
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('draft-confirm-dialog')),
      findsOneWidget,
    );
    // 合计金额走 Money.formatCents（纯整数运算）。这里钉住文案本身：
    // 早先用 (total / 100).toStringAsFixed(2) 转 double，大额会丢位。
    expect(find.textContaining('合计 ￥3500.00'), findsOneWidget);
    await tester
        .tap(find.byKey(const ValueKey<String>('draft-confirm-cancel')));
    await settle(tester);

    expect(await txDao.count(), 0, reason: '取消等于什么都没发生');
    expect(await draftDao.countPending(), 1);
  });

  testWidgets('确认后钱才进账本，草稿清空', (WidgetTester tester) async {
    final RecurringPlanModel plan = await mkPlan();
    await mkDraft(plan: plan);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('draft-select-all')));
    await settle(tester);
    await tester
        .tap(find.byKey(const ValueKey<String>('draft-confirm-button')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('draft-confirm-ok')));
    await settle(tester);

    final List<TransactionModel> rows = await txDao.getTransactions();
    expect(rows.length, 1);
    expect(rows.single.amountCents, 350000);
    // 日期落在到期日而不是今天：3 号确认的 1 号房租不该算进下个月。
    expect(
      rows.single.date,
      DateTime(2026, 11, 1).millisecondsSinceEpoch,
    );
    expect(await draftDao.countPending(), 0);
    // 计划到期日推进到下一期。
    final RecurringPlanModel? after = await planDao.getById(plan.id);
    expect(after!.nextDueAt, greaterThan(plan.nextDueAt));
  });

  testWidgets('忽略只删草稿，不记账', (WidgetTester tester) async {
    final RecurringPlanModel plan = await mkPlan();
    await mkDraft(plan: plan);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('draft-select-all')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('draft-ignore-button')));
    await settle(tester);

    expect(await txDao.count(), 0);
    expect(await draftDao.countPending(), 0);
    expect(find.byKey(const ValueKey<String>('draft-empty')), findsOneWidget);
  });

  /// V5 一②：这一页也能回周期页。
  ///
  /// 草稿清空之后人往往想去改规则（「这期房租怎么没到期」），
  /// 没有回程入口就得退回首页再开抽屉，多三步。
  testWidgets('右上角能回周期账单页', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester
        .tap(find.byKey(const ValueKey<String>('draft-open-recurring')));
    await settle(tester);

    expect(find.text('周期账单'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('recurring-add')), findsOneWidget);
  });
}
