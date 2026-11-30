import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/recurring_draft_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';
import 'package:ledger/features/transactions/presentation/providers/draft_providers.dart';

/// 草稿 provider 的业务规则（指令 23 二②）。
///
/// 这一层负责的是「什么时候铺草稿、确认时先做什么后做什么」，
/// 页面上看不出来的顺序问题都在这里：先记账再推进到期日，
/// 反过来的话记账失败会白吃掉一期账单。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late ProviderContainer container;
  late RecurringDraftDao draftDao;
  late RecurringPlanDao planDao;
  late TransactionDao txDao;
  late String accountId;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    draftDao = RecurringDraftDao(database: database);
    planDao = RecurringPlanDao(database: database);
    txDao = TransactionDao(database: database);
    accountId = (await AccountDao(database: database).getAll()).first.id;
    container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await appDb.resetForTest();
  });

  Future<RecurringPlanModel> mkPlan({
    String name = '房租',
    double amount = 3500,
    int? nowMs,
  }) async {
    final RecurringPlanModel plan = RecurringPlanModel.create(
      name: name,
      type: TransactionType.expense,
      amount: amount,
      accountId: accountId,
      frequency: RecurrenceFrequency.monthly,
      dayOfMonth: 1,
      nowMs: nowMs ?? DateTime(2026, 11, 1).millisecondsSinceEpoch,
    );
    await planDao.insert(plan);
    return plan;
  }

  test('到期计划铺成草稿，重复调用不会越铺越多', () async {
    await mkPlan();
    final RecurringDraftNotifier notifier = container.read(
      recurringDraftListProvider.notifier,
    );

    final int first = await notifier.syncDuePlans(
      nowMs: DateTime(2026, 11, 2).millisecondsSinceEpoch,
    );
    final int second = await notifier.syncDuePlans(
      nowMs: DateTime(2026, 11, 3).millisecondsSinceEpoch,
    );

    expect(first, 1);
    expect(second, 0, reason: '同计划同 due_at 已经有草稿就该跳过');
    expect(await draftDao.countPending(), 1);
  });

  test('没有到期计划时返回 0，不建任何草稿', () async {
    await mkPlan(nowMs: DateTime(2026, 12, 20).millisecondsSinceEpoch);

    final int created = await container
        .read(recurringDraftListProvider.notifier)
        .syncDuePlans(nowMs: DateTime(2026, 11, 5).millisecondsSinceEpoch);

    expect(created, 0);
    expect(await draftDao.countPending(), 0);
  });

  test('确认草稿：记账 + 推进到期日 + 删草稿', () async {
    final RecurringPlanModel plan = await mkPlan();
    final int now = DateTime(2026, 11, 2).millisecondsSinceEpoch;
    final RecurringDraftNotifier notifier = container.read(
      recurringDraftListProvider.notifier,
    );
    await notifier.syncDuePlans(nowMs: now);
    final RecurringDraftModel draft = (await draftDao.getAll()).single;

    await notifier.confirm(draft, nowMs: now);

    final List<TransactionModel> rows = await txDao.getTransactions();
    expect(rows.length, 1);
    expect(rows.single.amountCents, 350000);
    expect(rows.single.date, plan.nextDueAt, reason: '日期落在到期日而不是确认日');
    expect(await draftDao.countPending(), 0);
    expect((await planDao.getById(plan.id))!.nextDueAt,
        greaterThan(plan.nextDueAt));
  });

  test('计划已被删掉的孤儿草稿：照样记账，不报错', () async {
    final RecurringPlanModel plan = await mkPlan();
    final int now = DateTime(2026, 11, 2).millisecondsSinceEpoch;
    final RecurringDraftNotifier notifier = container.read(
      recurringDraftListProvider.notifier,
    );
    await notifier.syncDuePlans(nowMs: now);
    final RecurringDraftModel draft = (await draftDao.getAll()).single;
    await planDao.delete(plan.id);

    await notifier.confirm(draft, nowMs: now);

    expect(await txDao.count(), 1);
    expect(await draftDao.countPending(), 0);
  });

  test('批量确认返回成功条数，全部落库', () async {
    await mkPlan(name: '房租', amount: 3500);
    await mkPlan(name: '宽带', amount: 99);
    final int now = DateTime(2026, 11, 2).millisecondsSinceEpoch;
    final RecurringDraftNotifier notifier = container.read(
      recurringDraftListProvider.notifier,
    );
    await notifier.syncDuePlans(nowMs: now);
    final List<RecurringDraftModel> drafts = await draftDao.getAll();

    final int done = await notifier.confirmMany(drafts, nowMs: now);

    expect(done, 2);
    expect(await txDao.count(), 2);
    expect(await draftDao.countPending(), 0);
  });

  test('批量忽略只删草稿，账本一分不动', () async {
    await mkPlan();
    final int now = DateTime(2026, 11, 2).millisecondsSinceEpoch;
    final RecurringDraftNotifier notifier = container.read(
      recurringDraftListProvider.notifier,
    );
    await notifier.syncDuePlans(nowMs: now);
    final List<RecurringDraftModel> drafts = await draftDao.getAll();

    final int removed = await notifier.ignoreMany(drafts);

    expect(removed, 1);
    expect(await txDao.count(), 0);
    expect(await draftDao.countPending(), 0);
  });

  test('待确认条数只数 pending', () async {
    await mkPlan();
    final int now = DateTime(2026, 11, 2).millisecondsSinceEpoch;
    await container
        .read(recurringDraftListProvider.notifier)
        .syncDuePlans(nowMs: now);
    final RecurringDraftModel draft = (await draftDao.getAll()).single;
    await draftDao.update(draft.copyWith(status: DraftStatus.ignored));

    expect(await container.read(pendingDraftCountProvider.future), 0);
  });
}
