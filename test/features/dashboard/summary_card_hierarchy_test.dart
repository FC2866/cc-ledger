import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/dashboard/domain/dashboard_summary.dart';
import 'package:ledger/features/dashboard/presentation/providers/dashboard_providers.dart';
import 'package:ledger/features/dashboard/presentation/screens/dashboard_screen.dart';

/// 首页摘要卡的主次层级。
///
/// 这张卡以前是三列等宽等字号，数字一多就只剩「哪个字更多哪个更显眼」
/// 这种偶然层级。现在结余独占一行、字号是分项的两倍 —— 这里把这条规则
/// 钉成断言，免得以后有人「顺手」把三列改回去。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> settle(WidgetTester tester, {int frames = 16}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpDashboard(WidgetTester tester, {bool light = false}) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: light ? AppTheme.light : AppTheme.dark,
          home: const DashboardScreen(),
        ),
      ),
    );
    await settle(tester);
  }

  TextStyle styleOf(WidgetTester tester, String key) {
    return tester.widget<Text>(find.byKey(ValueKey<String>(key))).style!;
  }

  testWidgets('结余字号压过分项，且更重', (WidgetTester tester) async {
    await pumpDashboard(tester);

    final TextStyle balance = styleOf(tester, 'summary-balance');
    final TextStyle expense = styleOf(tester, 'summary-expense');
    final TextStyle income = styleOf(tester, 'summary-income');

    expect(balance.fontSize, greaterThan(expense.fontSize!));
    expect(balance.fontSize, greaterThan(income.fontSize!));
    expect(balance.fontWeight!.index, greaterThan(expense.fontWeight!.index));
  });

  testWidgets('两个分项同档：字号字重一致', (WidgetTester tester) async {
    await pumpDashboard(tester);

    final TextStyle expense = styleOf(tester, 'summary-expense');
    final TextStyle income = styleOf(tester, 'summary-income');
    expect(expense.fontSize, income.fontSize);
    expect(expense.fontWeight, income.fontWeight);
  });

  testWidgets('浅色下同一套层级，不会因为换主题就退回等重', (WidgetTester tester) async {
    await pumpDashboard(tester, light: true);

    final TextStyle balance = styleOf(tester, 'summary-balance');
    final TextStyle expense = styleOf(tester, 'summary-expense');
    expect(balance.fontSize, greaterThan(expense.fontSize!));
  });

  testWidgets('320 窄屏主数字不被截断成省略号', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(theme: AppTheme.dark, home: const DashboardScreen()),
      ),
    );
    await settle(tester);

    final Text balance = tester
        .widget<Text>(find.byKey(const ValueKey<String>('summary-balance')));
    expect(balance.maxLines, 1);
    // 溢出会抛异常，能走到这里就说明没溢出。
    expect(tester.takeException(), isNull);
  });

  // 【迷你走势（D5）】它挂在结余那一行的尾部。挂错位置的后果很具体：
  // 一旦塞进 Column 变成第三行，摘要卡会长高一截，320 窄屏直接溢出。
  // 【两层动画分工（M2 改）】摘要卡的数值切换是「外层淡入 + 内层滚数」两层。
  //
  // 最早两处都是 motionBase(200)：外层已淡完，里面还在滚，读起来像「换了个
  // 还在数的新数」。后来改成两处都是 motionRoll —— 但 motionRoll 提到
  // 900ms 之后这条路走不通了：交叉淡入期间新旧两个数叠在同一位置，900ms
  // 意味着两个半透明的数字互相盖着走完整个滚动，肉眼看到的是一团糊的灰字。
  //
  // 所以现在是分工而不是同拍：外壳 200ms 把「换人」交代清楚（位置、透明度），
  // 内层 900ms 在这之后继续把数数上去。两段时间轴各管一件事，不再互相干扰。
  testWidgets('数值切换：外壳快速退场，内层慢慢数上去', (WidgetTester tester) async {
    await pumpDashboard(tester);

    final AnimatedSwitcher switcher = tester.widget<AnimatedSwitcher>(
      find
          .ancestor(
            of: find.byKey(const ValueKey<String>('summary-balance')),
            matching: find.byType(AnimatedSwitcher),
          )
          .first,
    );
    expect(switcher.duration, AppTheme.motionBase,
        reason: '外壳负责换人，必须比滚动短得多，否则两个数叠着糊成一片');
    expect(switcher.duration, lessThan(AppTheme.motionRoll));
  });

  testWidgets('结余行尾挂走势，且不把这一行撑高', (WidgetTester tester) async {
    await pumpDashboard(tester);

    final Finder spark =
        find.byKey(const ValueKey<String>('summary-sparkline'));
    expect(spark, findsOneWidget);

    final Size sparkSize = tester.getSize(spark);
    expect(sparkSize.width, 56);
    expect(sparkSize.height, 18);

    // 同一行：纵向中心对齐到结余数字的中线上。
    final double balanceCenter = tester
        .getCenter(find.byKey(const ValueKey<String>('summary-balance')))
        .dy;
    expect(
      (tester.getCenter(spark).dy - balanceCenter).abs(),
      lessThan(6),
      reason: '走势偏出半个字高就是错位，看着像没对齐的贴图',
    );

    // 点在走势上应该去复盘页，而不是什么都不发生。
    await tester
        .tap(find.byKey(const ValueKey<String>('summary-sparkline-tap')));
    await settle(tester);
    expect(find.text('复盘'), findsWidgets);
  });

  // 【加载态：占位符，不是 0.00】数据没到之前三个数都画 `--`。
  // 早先这里是 `valueOrNull ?? DashboardSummary.empty`，空汇总的金额恰好
  // 是 0，于是首帧一定先显示「0.00」，库查完再跳成真实数字 —— 用户看到的
  // 是一个闪变，读到的却是「这个月没花钱」，两件事都不对。
  //
  // 用一条永不兑现的 Future 把 provider 钉在 loading 态：内存库走 microtask，
  // pumpWidget 自己那一帧就把数据带回来了，loading 分支压根观察不到。
  testWidgets('加载中画占位符，不画 0.00，也不转圈', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final Completer<DashboardSummary> pending = Completer<DashboardSummary>();
    addTearDown(() {
      if (!pending.isCompleted) {
        pending.complete(DashboardSummary.empty);
      }
    });

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
          dashboardSummaryProvider.overrideWith((Ref ref) => pending.future),
        ],
        child: MaterialApp(theme: AppTheme.dark, home: const DashboardScreen()),
      ),
    );
    await settle(tester);

    // 本月支出 / 本月收入两处是占位符。
    //
    // 资产结余不在这里：它读的是账户列表（dashboardBalanceAsyncProvider），
    // 与 summary 是两条独立的查询链。内存库走 microtask，账户列表在首帧就
    // 回来了，这时结余画真值是对的 —— 把它算进「三处占位符」等于要求一个
    // 已经拿到数的区块假装还在加载。
    expect(find.text('--'), findsNWidgets(2));
    // 支出 / 收入不能先画 0：那是「这个月没花钱」，与「还没加载」是两回事。
    // 只查这两处 —— 结余的 0.00 是账户列表真实算出来的（见上）。
    for (final String key in <String>['summary-expense', 'summary-income']) {
      expect(
        find.descendant(
          of: find.byKey(ValueKey<String>(key)),
          matching: find.text('0.00'),
        ),
        findsNothing,
        reason: '「还没加载」不是「这个月没花钱」，先画 0 就是给了一个错误的数',
      );
    }
    expect(
      find.byType(CircularProgressIndicator),
      findsNothing,
      reason: '占位符已经说明了「在加载」，再叠一个转圈是两套语言',
    );

    // 占位符不能把首页撑出可视区：它在首帧出现，溢出的代价比真内容更高。
    expect(tester.takeException(), isNull);

    // 数据到了，占位符退场。
    pending.complete(DashboardSummary.empty);
    await settle(tester);
    expect(
      find.text('--'),
      findsNothing,
      reason: '数据到了占位符就该退场，不能和真数字叠着',
    );
  });
}
