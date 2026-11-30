import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';
import 'package:ledger/features/transactions/presentation/providers/recurring_due_sync.dart';
import 'package:ledger/features/transactions/presentation/widgets/recurring_due_banner.dart';

/// 首页周期账单提醒条（V14 / P1-1 + P1-3）。
///
/// 三条线：
/// 1. 文案要说人话 —— 「房租 ￥1800.00 今天到期」而不是「1 笔周期账单今天到期」；
/// 2. 关掉只关今天，明天照样提醒；
/// 3. 关掉给撤销，手滑的代价不该是忘交房租。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late InMemorySecureKeyValueStore store;
  late RecurringPlanDao planDao;

  /// 钉死「现在」：2026-11-29 12:00。
  final int nowMs = DateTime(2026, 11, 29, 12).millisecondsSinceEpoch;

  /// 提醒条存的键用的是**真实时钟**的今天（用户按 × 的那一刻），
  /// 不是 nowMs —— 关掉的是「现实中的今天」。测试要能自己拼出来。
  String keyFor(DateTime day) {
    String two(int v) => v.toString().padLeft(2, '0');
    return 'banner.recurring.dismissed.' +
        day.year.toString() +
        '-' +
        two(day.month) +
        '-' +
        two(day.day);
  }

  String todayKey() => keyFor(DateTime.now());

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    store = InMemorySecureKeyValueStore();
    planDao = RecurringPlanDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> seedPlan({
    required String id,
    required String name,
    required int dayOfMonth,
    int amountCents = 180000,
  }) async {
    await planDao.insert(
      RecurringPlanModel(
        id: id,
        name: name,
        type: TransactionType.expense,
        amountCents: amountCents,
        accountId: 'acc-a',
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: dayOfMonth,
        nextDueAt: DateTime(2026, 11, dayOfMonth).millisecondsSinceEpoch,
        isEnabled: true,
        createdAt: 1,
      ),
    );
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpBanner(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
          nowMsProvider.overrideWithValue(() => nowMs),
          secureKeyValueStoreProvider.overrideWithValue(store),
          // 不跑真实同步：这一页要验的是「到期了怎么说」，而不是铺草稿。
          // 一铺草稿，pending > 0，横幅就切到「有 N 笔待确认」那套文案了。
          recurringDueSyncProvider.overrideWith((Ref ref) => _NoopSync(ref)),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Column(children: <Widget>[RecurringDueBanner()]),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets('没有到期也没有草稿时整条不渲染', (WidgetTester tester) async {
    await pumpBanner(tester);

    expect(
      find.byKey(const ValueKey<String>('dashboard-recurring-banner')),
      findsNothing,
    );
  });

  testWidgets('一条到期时标题写清「谁 + 多少钱 + 今天到期」', (WidgetTester tester) async {
    await seedPlan(id: 'p-rent', name: '房租', dayOfMonth: 29);
    await pumpBanner(tester);

    final Finder banner =
        find.byKey(const ValueKey<String>('dashboard-recurring-banner'));
    expect(banner, findsOneWidget);

    // 改之前是「1 笔周期账单今天到期」，用户看到的第一反应是「哪一笔？
    // 多少钱？」—— 名字和金额本来就在手上。
    // Money.formatCents 只出数字，货币符号由各处自己加 —— 横幅里没有 ￥。
    expect(find.text('房租 1800.00 今天到期'), findsOneWidget);
    expect(find.text('点一下看看要不要记这一笔'), findsOneWidget);
  });

  testWidgets('多条到期时只报第一笔 + 「等 N 笔」', (WidgetTester tester) async {
    await seedPlan(id: 'p-rent', name: '房租', dayOfMonth: 29);
    await seedPlan(id: 'p-net', name: '宽带', dayOfMonth: 29, amountCents: 9900);
    await pumpBanner(tester);

    expect(find.textContaining('等 2 笔今天到期'), findsOneWidget);
    expect(find.text('点一下一起看这几笔'), findsOneWidget);
  });

  testWidgets('点 × 之后横幅消失，且今天这个 key 落盘', (WidgetTester tester) async {
    await seedPlan(id: 'p-rent', name: '房租', dayOfMonth: 29);
    await pumpBanner(tester);

    await tester.tap(
      find.byKey(
        const ValueKey<String>('dashboard-recurring-banner-dismiss'),
      ),
    );
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('dashboard-recurring-banner')),
      findsNothing,
    );
    // 存的是日期而不是 bool：明天这个 key 对不上，横幅自己回来。
    expect(store.snapshot[todayKey()], '1');
  });

  testWidgets('关掉之后给撤销，撤销了横幅回来', (WidgetTester tester) async {
    await seedPlan(id: 'p-rent', name: '房租', dayOfMonth: 29);
    await pumpBanner(tester);

    await tester.tap(
      find.byKey(
        const ValueKey<String>('dashboard-recurring-banner-dismiss'),
      ),
    );
    await settle(tester);

    expect(find.text('今天不再提醒周期账单'), findsOneWidget);
    await tester.tap(find.text('撤销'));
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('dashboard-recurring-banner')),
      findsOneWidget,
      reason: '关掉一个今天到期的提醒，手滑的代价是忘交房租 —— 必须能撤',
    );
    expect(store.snapshot.containsKey(todayKey()), isFalse);
  });

  testWidgets('今天已经关过时一进来就不显示', (WidgetTester tester) async {
    await seedPlan(id: 'p-rent', name: '房租', dayOfMonth: 29);
    store = InMemorySecureKeyValueStore(<String, String>{todayKey(): '1'});

    await pumpBanner(tester);

    expect(
      find.byKey(const ValueKey<String>('dashboard-recurring-banner')),
      findsNothing,
    );
  });

  testWidgets('昨天关过不影响今天 —— 跨天自动失效', (WidgetTester tester) async {
    await seedPlan(id: 'p-rent', name: '房租', dayOfMonth: 29);
    // 昨天的 key：同一个前缀，日期不同。
    final DateTime yesterday = DateTime.now().subtract(const Duration(days: 1));
    store = InMemorySecureKeyValueStore(<String, String>{
      keyFor(yesterday): '1',
    });

    await pumpBanner(tester);

    expect(
      find.byKey(const ValueKey<String>('dashboard-recurring-banner')),
      findsOneWidget,
      reason: '一次手滑不该让用户永远收不到周期账单提醒',
    );
  });
}

/// 不铺草稿的同步器：横幅的「到期文案」分支只在没有草稿时走。
class _NoopSync extends RecurringDueSync {
  _NoopSync(super.ref);

  @override
  Future<int> maybeSync({bool force = false}) async => 0;
}
