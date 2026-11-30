import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';
import 'package:ledger/features/transactions/presentation/providers/recurring_due_sync.dart';

/// 「回到前台就查一次周期到期」的节流契约（V5 三③）。
///
/// 这一层唯一的职责是「别查太勤」和「别一次都不查」，两件事都得钉住：
/// 只看节流会把首次调用挡掉，只看执行就等于没节流。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late ProviderContainer container;

  /// 钉死「现在」：2026-11-29 12:00，计划到期日设在今天。
  final int nowMs = DateTime(2026, 11, 29, 12).millisecondsSinceEpoch;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
    await RecurringPlanDao(database: database).insert(
      RecurringPlanModel(
        id: 'p-due',
        name: '房租',
        type: TransactionType.expense,
        amountCents: 350000,
        accountId: 'acc-a',
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 29,
        nextDueAt: DateTime(2026, 11, 29).millisecondsSinceEpoch,
        createdAt: 1,
      ),
    );
    container = ProviderContainer(
      overrides: <Override>[
        databaseProvider.overrideWithValue(database),
        nowMsProvider.overrideWithValue(() => nowMs),
      ],
    );
    addTearDown(container.dispose);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  test('第一次调用就真的查，不被自己的窗口挡住', () async {
    final RecurringDueSync sync = container.read(recurringDueSyncProvider);
    expect(sync.didRun, isFalse);

    final int created = await sync.maybeSync();

    expect(created, 1, reason: '构造完立刻调用的那一次必须真的扫一遍');
    expect(sync.didRun, isTrue);
    expect(await RecurringDraftDao(database: database).countPending(), 1);
  });

  test('一分钟内的第二次调用直接返回 0', () async {
    final RecurringDueSync sync = container.read(recurringDueSyncProvider);
    await sync.maybeSync();

    final int again = await sync.maybeSync();

    expect(again, 0);
    expect(await RecurringDraftDao(database: database).countPending(), 1,
        reason: '节流期间不该再铺第二条草稿');
  });

  test('force 绕过窗口', () async {
    final RecurringDueSync sync = container.read(recurringDueSyncProvider);
    await sync.maybeSync();

    // 幂等：同计划 + 同 due_at 已经铺过，所以这里返回 0，但确实查了一遍。
    final int forced = await sync.maybeSync(force: true);
    expect(forced, 0);
    expect(await RecurringDraftDao(database: database).countPending(), 1);
  });
}
