import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_draft_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';
import 'package:ledger/features/transactions/presentation/screens/recurring_plan_screen.dart';

/// 周期账单页（指令 22 一②）的交互契约。
///
/// 用真库 + 钉死的时钟：这一页所有文案都跟「今天几号」有关，
/// 不钉时钟的测试会在月底红、月初绿，比不测还糟。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    // 默认 ffi 把查询丢到独立 isolate，testWidgets 在 FakeAsync 里等不到。
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late RecurringPlanDao planDao;
  late TransactionDao txDao;

  /// 钉死「现在」：2026-11-29 12:00。
  final int nowMs = DateTime(2026, 11, 29, 12).millisecondsSinceEpoch;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    planDao = RecurringPlanDao(database: database);
    txDao = TransactionDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap() => ProviderScope(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
          nowMsProvider.overrideWithValue(() => nowMs),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const RecurringPlanScreen(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> seedPlan({
    required String id,
    required String name,
    required int dayOfMonth,
    int amountCents = 180000,
    bool enabled = true,
  }) async {
    final RecurringPlanModel plan = RecurringPlanModel(
      id: id,
      name: name,
      type: TransactionType.expense,
      amountCents: amountCents,
      accountId: 'acc-a',
      frequency: RecurrenceFrequency.monthly,
      dayOfMonth: dayOfMonth,
      nextDueAt: DateTime(2026, 11, dayOfMonth).millisecondsSinceEpoch,
      isEnabled: enabled,
      createdAt: 1,
    );
    await planDao.insert(plan);
  }

  testWidgets('一条计划都没有时给空态，而不是一片空白', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(
        find.byKey(const ValueKey<String>('recurring-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('recurring-body')), findsNothing);
  });

  testWidgets('今天到期的单独成组排在前面，副标题写明频率与金额', (WidgetTester tester) async {
    await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);
    await seedPlan(
        id: 'p-later', name: '会员费', dayOfMonth: 30, amountCents: 1500);

    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(find.text('已到期（1）'), findsOneWidget);
    expect(find.text('全部计划（1）'), findsOneWidget);

    final Text subtitle = tester.widget<Text>(
      find.byKey(const ValueKey<String>('recurring-subtitle-p-due')),
    );
    expect(subtitle.data, contains('每月 29 日'));
    expect(subtitle.data, contains('1800.00'));
    expect(subtitle.data, contains('今天到期'));
  });

  testWidgets('点「记这一笔」真的落一笔账，并把到期日推到下个月', (WidgetTester tester) async {
    await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('recurring-run-p-due')));
    await settle(tester);

    final List<TransactionModel> rows = await txDao.queryTransactions();
    expect(rows.length, 1);
    expect(rows.single.amountCents, 180000);
    expect(rows.single.note, '房租', reason: '计划名兜底成备注，事后翻账认得出');

    final RecurringPlanModel after = (await planDao.getById('p-due'))!;
    expect(after.nextDueAt, DateTime(2026, 12, 29).millisecondsSinceEpoch);
    expect(after.lastRunAt, nowMs);
    expect(after.isDueAt(nowMs), isFalse, reason: '推走后当天不再提醒');
  });

  testWidgets('点「跳过」只推进日期，不记账', (WidgetTester tester) async {
    await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester
        .tap(find.byKey(const ValueKey<String>('recurring-skip-p-due')));
    await settle(tester);

    expect(await txDao.queryTransactions(), isEmpty, reason: '跳过就是跳过');
    expect((await planDao.getById('p-due'))!.nextDueAt,
        DateTime(2026, 12, 29).millisecondsSinceEpoch);
  });

  testWidgets('关掉开关后计划停用，不再出现在到期组', (WidgetTester tester) async {
    await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);

    await tester.pumpWidget(wrap());
    await settle(tester);
    expect(find.text('已到期（1）'), findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey<String>('recurring-switch-p-due')));
    await settle(tester);

    expect((await planDao.getById('p-due'))!.isEnabled, isFalse);
    expect(find.text('已到期（1）'), findsNothing);
    expect(find.text('全部计划（1）'), findsOneWidget);
  });

  testWidgets('删除要先确认，确认后才真的没了', (WidgetTester tester) async {
    await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);

    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester
        .tap(find.byKey(const ValueKey<String>('recurring-delete-p-due')));
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('recurring-delete-dialog')),
        findsOneWidget);

    await tester
        .tap(find.byKey(const ValueKey<String>('recurring-delete-cancel')));
    await settle(tester);
    expect(await planDao.getById('p-due'), isNotNull, reason: '取消不该删');

    await tester
        .tap(find.byKey(const ValueKey<String>('recurring-delete-p-due')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('recurring-delete-ok')));
    await settle(tester);
    expect(await planDao.getById('p-due'), isNull);
    expect(
        find.byKey(const ValueKey<String>('recurring-empty')), findsOneWidget);
  });

  /// V5 一②：周期页与草稿页互相看得见。
  ///
  /// 入口不随数据消失（没有草稿时图标也留着）—— 入口位置会跳动的话，
  /// 用户学不会「它在右上角」，而这两页之间的来回恰恰是高频动作。
  group('和待确认草稿互通', () {
    /// group 体在 setUp 之前就跑完了，这里不能提前拿 database。
    RecurringDraftDao draftDao() => RecurringDraftDao(database: database);

    Future<void> seedDraft(String planId) async {
      final RecurringPlanModel plan = (await planDao.getById(planId))!;
      await draftDao().insert(
        RecurringDraftModel.fromPlan(plan, dueAt: plan.nextDueAt),
      );
    }

    testWidgets('没有草稿时右上角入口也在，只是不挂角标', (WidgetTester tester) async {
      await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);

      await tester.pumpWidget(wrap());
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('recurring-open-drafts')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('recurring-draft-badge')),
          findsNothing);
    });

    testWidgets('有草稿时挂出笔数角标', (WidgetTester tester) async {
      await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);
      await seedDraft('p-due');

      await tester.pumpWidget(wrap());
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('recurring-draft-badge')),
          findsOneWidget);
      final Text badge = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const ValueKey<String>('recurring-draft-badge')),
          matching: find.byType(Text),
        ),
      );
      expect(badge.data, '1');
    });

    testWidgets('点入口直接进草稿页', (WidgetTester tester) async {
      await seedPlan(id: 'p-due', name: '房租', dayOfMonth: 29);
      await seedDraft('p-due');

      await tester.pumpWidget(wrap());
      await settle(tester);

      await tester
          .tap(find.byKey(const ValueKey<String>('recurring-open-drafts')));
      await settle(tester);

      expect(find.text('待确认草稿'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('draft-open-recurring')),
          findsOneWidget);
    });
  });
}
