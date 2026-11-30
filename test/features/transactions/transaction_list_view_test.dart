import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/transaction_filter.dart';
import 'package:ledger/features/transactions/presentation/providers/filter_providers.dart';
import 'package:ledger/features/transactions/presentation/screens/transaction_list_screen.dart';

/// 流水明细页的交互契约（指令 09）。
///
/// 用真库（sqflite ffi 内存库）而不是假 DAO：左滑删除要验证的不只是
/// 「UI 少了一行」，还有「余额有没有一起回滚」—— 这条只有真事务能证明。
///
/// 注意：默认的 databaseFactoryFfi 把查询丢到独立 isolate，而 testWidgets
/// 跑在 FakeAsync 里，永远等不到那个真实 I/O 回来（还会卡在无限旋转的
/// CircularProgressIndicator 上，pumpAndSettle 直接超时）。这里改用
/// [databaseFactoryFfiNoIsolate]：sqlite 调用在同一个 isolate 内完成，
/// Future 靠 microtask 兑现，pump 几次就能推进到底。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;

  late Database database;
  late TransactionDao txDao;
  late AccountDao accountDao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    accountDao = AccountDao(database: database);

    await accountDao.insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
    await CategoryDao(database: database).insert(
      const CategoryModel(
        id: 'cat-food',
        name: '吃饭',
        type: CategoryType.expense,
      ),
    );
  });

  // 单例内存库：不重置的话下一个用例会撞 UNIQUE constraint failed: accounts.id。
  tearDown(() async {
    await appDb.resetForTest();
  });

  int at(int dayOffset, {int hour = 12}) {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month, now.day + dayOffset, hour)
        .millisecondsSinceEpoch;
  }

  int dayStart(int dayOffset) {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month, now.day + dayOffset)
        .millisecondsSinceEpoch;
  }

  Future<void> seed({
    required String id,
    required int amountCents,
    TransactionType type = TransactionType.expense,
    required int date,
    String? categoryId = 'cat-food',
  }) {
    return txDao.insertTransaction(
      TransactionModel(
        id: id,
        amountCents: amountCents,
        type: type,
        categoryId: type == TransactionType.expense ? categoryId : null,
        accountId: 'acc-a',
        date: date,
        createdAt: date,
        updatedAt: date,
      ),
    );
  }

  /// 推进若干帧，让 microtask（Riverpod 的异步 build、DAO 的 Future）
  /// 全部兑现并重建 UI。
  Future<void> settle(WidgetTester tester, {int frames = 8}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpScreen(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: const MaterialApp(home: TransactionListScreen()),
      ),
    );
    await settle(tester);
  }

  testWidgets('没有流水时显示空态，不显示列表', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.byKey(const ValueKey<String>('txlist-empty')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('txlist-body')), findsNothing);
  });

  testWidgets('按天分组：今天与昨天各一个日期头，笔数正确', (WidgetTester tester) async {
    await seed(id: 't-today-1', amountCents: 2000, date: at(0, hour: 20));
    await seed(id: 't-today-2', amountCents: 3000, date: at(0, hour: 9));
    await seed(id: 't-yesterday', amountCents: 1500, date: at(-1));

    await pumpScreen(tester);

    expect(
      find.byKey(ValueKey<String>('tx-day-header-${dayStart(0)}')),
      findsOneWidget,
    );
    expect(
      find.byKey(ValueKey<String>('tx-day-header-${dayStart(-1)}')),
      findsOneWidget,
    );
    expect(find.text('今天'), findsOneWidget);
    expect(find.text('昨天'), findsOneWidget);
    expect(find.text('2 笔'), findsOneWidget);
    expect(find.text('1 笔'), findsOneWidget);
  });

  testWidgets('日期头显示当日净额，收入减支出', (WidgetTester tester) async {
    await seed(id: 't-out', amountCents: 2050, date: at(0, hour: 20));
    await seed(
      id: 't-in',
      amountCents: 10000,
      type: TransactionType.income,
      date: at(0, hour: 19),
    );

    await pumpScreen(tester);

    final Text net = tester.widget<Text>(
      find.byKey(ValueKey<String>('tx-day-net-${dayStart(0)}')),
    );
    // 100.00 - 20.50 = +79.50。带币符 —— 同屏的行内金额是「-￥20.50」，
    // 分组头只写裸数字会被当成另一个量（V27 / B3）。
    expect(net.data, '+￥79.50');
  });

  // 【V27 / B3】单笔的一天不写净额。
  //
  // 那一天只有一行，日期头右边再写一遍同样的数是冗余；而且以前分组头
  // 不带币符、行内带，读起来像两个不同的金额。
  testWidgets('一天只有一笔时不写净额', (WidgetTester tester) async {
    await seed(id: 't-only', amountCents: 2050, date: at(0, hour: 20));

    await pumpScreen(tester);

    expect(
      find.byKey(ValueKey<String>('tx-day-net-${dayStart(0)}')),
      findsNothing,
    );
    // 日期头本身还在，笔数照写。
    expect(
      find.byKey(ValueKey<String>('tx-day-header-${dayStart(0)}')),
      findsOneWidget,
    );
    expect(find.text('1 笔'), findsOneWidget);
  });

  testWidgets('左滑弹确认框，取消后行与数据都还在', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await pumpScreen(tester);

    await tester.drag(
      find.byKey(const ValueKey<String>('tx-dismiss-t1')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('tx-delete-dialog')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('tx-delete-cancel')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('tx-tile-t1')), findsOneWidget);
    expect(await txDao.getById('t1'), isNotNull);
  });

  testWidgets('确认删除后行消失，账户余额一并回滚', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await pumpScreen(tester);

    // 支出 20 元先扣了余额。
    expect((await accountDao.getById('acc-a'))!.balanceCents, -2000);

    await tester.drag(
      find.byKey(const ValueKey<String>('tx-dismiss-t1')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('tx-delete-ok')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('tx-tile-t1')), findsNothing);
    expect(find.byKey(const ValueKey<String>('txlist-empty')), findsOneWidget);
    expect(await txDao.getById('t1'), isNull);
    expect((await accountDao.getById('acc-a'))!.balanceCents, 0);
  });

  testWidgets('点击一行进入编辑页', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 1234, date: at(0));
    await pumpScreen(tester);

    await tester.tap(find.byKey(const ValueKey<String>('tx-tile-t1')));
    await settle(tester);

    expect(find.text('编辑流水'), findsOneWidget);
  });

  // 【删除可撤销（B2）】删完立刻给 5 秒撤销；撤销就是把原记录写回去，
  // 余额靠 DAO 在同一个事务里重算 —— 所以这里必须验证余额也回来了，
  // 而不只是「列表里又多了一行」。
  testWidgets('删除后点撤销：行与账户余额一起回来', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await pumpScreen(tester);
    expect((await accountDao.getById('acc-a'))!.balanceCents, -2000);

    await tester.drag(
      find.byKey(const ValueKey<String>('tx-dismiss-t1')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('tx-delete-ok')));
    await settle(tester);

    expect(await txDao.getById('t1'), isNull);
    expect(find.text('撤销'), findsOneWidget);

    await tester.tap(find.text('撤销'));
    await settle(tester);

    expect(await txDao.getById('t1'), isNotNull);
    expect((await accountDao.getById('acc-a'))!.balanceCents, -2000);
    expect(find.byKey(const ValueKey<String>('tx-tile-t1')), findsOneWidget);
  });

  // 撤销面板有时限（AppToast.actionDuration = 5 秒）；不给动作时不该冒出按钮，
  // 免得普通提示也长出一个「撤销」。
  testWidgets('删除提示里带的是「撤销」，不是「重试」', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await pumpScreen(tester);

    await tester.drag(
      find.byKey(const ValueKey<String>('tx-dismiss-t1')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('tx-delete-ok')));
    await settle(tester);

    final SnackBar bar = tester.widget<SnackBar>(
      find.byKey(const ValueKey<String>('app-toast')),
    );
    expect(bar.action!.label, '撤销');
    expect(bar.duration, const Duration(seconds: 5));
  });

  // 【筛选空态出口（B4）】筛出 0 条时，原来只写「没有符合条件的流水」，
  // 用户得自己想起来去顶栏关掉筛选。空态直接给一个「清掉筛选」的按钮，
  // 出口就在「什么都没有」这句话旁边。
  testWidgets('筛出 0 条时空态带「清掉筛选」，点了筛选真的清空', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));

    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);

    // 只种了支出，筛成「只看收入」必然 0 条。
    container
        .read(transactionFilterProvider.notifier)
        .setFilter(const TransactionFilter(type: TransactionType.income));

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TransactionListScreen()),
      ),
    );
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('txlist-empty')), findsOneWidget);
    // 文案讲清楚「为什么空」和「接下来能做什么」，两句都要在。
    expect(find.text('没有符合条件的流水'), findsOneWidget);
    expect(find.text('换个条件，或者清掉筛选看看全部'), findsOneWidget);

    final Finder action = find.widgetWithText(FilledButton, '清掉筛选');
    expect(action, findsOneWidget);

    await tester.tap(action);
    await settle(tester);

    expect(
      container.read(transactionFilterProvider).isEmpty,
      isTrue,
      reason: '点了出口就得真的清掉条件，不能只把空态藏起来',
    );
    expect(find.byKey(const ValueKey<String>('tx-tile-t1')), findsOneWidget);
  });

  // 不筛选时空态不给按钮：明细页右下角已经有 FAB，两个按钮会打架。
  testWidgets('未筛选的空态不给按钮，免得和右下角 FAB 打架', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.byKey(const ValueKey<String>('txlist-empty')), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '清掉筛选'), findsNothing);
  });

  // 【V20 今天加重】今天这一组要在一屏五个日期里第一眼认出来。
  // 只加三处强调（左侧主色竖条 / 日期提亮加粗 / 净额提字重），
  // 不加整块底色 —— V13 已经证明色块会把列表切成五张卡片。
  testWidgets('今天那一组有主色竖条，昨天的没有', (WidgetTester tester) async {
    await seed(id: 't-today', amountCents: 2000, date: at(0));
    await seed(id: 't-yesterday', amountCents: 1500, date: at(-1));

    await pumpScreen(tester);

    final Finder todayDot =
        find.byKey(const ValueKey<String>('tx-day-today-dot'));
    expect(todayDot, findsOneWidget);
    // 竖条必须长在今天那个日期头里，不能在昨天那条上。
    expect(
      find.descendant(
        of: find.byKey(ValueKey<String>('tx-day-header-${dayStart(0)}')),
        matching: todayDot,
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(ValueKey<String>('tx-day-header-${dayStart(-1)}')),
        matching: todayDot,
      ),
      findsNothing,
    );
  });

  testWidgets('今天日期文字比昨天重一档、也更亮', (WidgetTester tester) async {
    await seed(id: 't-today', amountCents: 2000, date: at(0));
    await seed(id: 't-yesterday', amountCents: 1500, date: at(-1));

    await pumpScreen(tester);

    // 「今天 / 昨天」是同一棵 Text 树上的两个节点，直接按文案取。
    final TextStyle today = tester.widget<Text>(find.text('今天')).style!;
    final TextStyle yesterday = tester.widget<Text>(find.text('昨天')).style!;
    expect(today.fontWeight, FontWeight.w600);
    expect(
      today.fontWeight!.index,
      greaterThan(yesterday.fontWeight?.index ?? 0),
      reason: '今天要能一眼分出来，字重是唯一不改变行高的手段',
    );
    expect(today.color, isNot(yesterday.color));
  });

  // 【I7】带动作的 SnackBar 在框架里 `persist` 默认为 true：计时器到点只
  // return、不收起，于是「已删除「x」+ 撤销」会一直挂在屏幕底部。这里把
  // 两件事都钉住 —— 参数必须是 false，且 5 秒后真的从树上消失。
  testWidgets('删除提示带动作也要能自动消失：persist 必须为 false', (
    WidgetTester tester,
  ) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await pumpScreen(tester);

    await tester.drag(
      find.byKey(const ValueKey<String>('tx-dismiss-t1')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('tx-delete-ok')));
    await settle(tester);

    final SnackBar bar = tester.widget<SnackBar>(
      find.byKey(const ValueKey<String>('app-toast')),
    );
    expect(bar.action, isNotNull, reason: '这条本来就该带撤销按钮');
    expect(
      bar.persist,
      isFalse,
      reason: 'persist 为 true 时框架到点只 return，提示会一直挂着',
    );

    // 收干净：不留 5 秒的计时器给下一个用例。
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
  });

  testWidgets('删除提示 5 秒后自己消失，不用手动关', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await pumpScreen(tester);

    await tester.drag(
      find.byKey(const ValueKey<String>('tx-dismiss-t1')),
      const Offset(-500, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('tx-delete-ok')));
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('app-toast')),
      findsOneWidget,
      reason: '删完先得有提示',
    );

    // 先把入场动画跑完：框架要等 controller.isCompleted 之后才起那个 5 秒
    // 计时器（scaffold.dart 的 build 里 `isCompleted && _snackBarTimer == null`），
    // 入场没走完就用 pump(4s) 跳时间，计时器是从跳完那一刻才起步的。
    await tester.pumpAndSettle();

    // 4 秒时还在：这是给用户留的撤销窗口。
    await tester.pump(const Duration(seconds: 4));
    expect(find.byKey(const ValueKey<String>('app-toast')), findsOneWidget);

    // 第 5 秒到点起播退场动画，之后必须彻底消失。
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('app-toast')), findsNothing);
  });
}
