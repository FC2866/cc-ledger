import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/settings/presentation/ledger_settings_screen.dart';

/// 账本设置页（V5 一①）。
///
/// 这一页存在的意义是「把一年动一次的东西从一天看三次的地方挪走」，
/// 所以断言两件事：四类结构入口都还找得到（搬家不能弄丢），
/// 以及它们确实只在第二层出现（第一层不再挤着）。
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

  Future<void> settle(WidgetTester tester, {int frames = 8}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  // V16：顶栏从 56 高的 AppBar 换成 74 高的大标题（34 号字需要这个高度），
  // 「整理」组落在首屏之外就不再被 ListView 建出来。要断言「整页顺序」的
  // 用例把视口拉高，而不是去滚动 —— 滚过之后上面的行会被回收，位置断言失效。
  Future<void> pumpScreen(WidgetTester tester, {double height = 844}) async {
    tester.view.physicalSize = Size(390, height);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: const MaterialApp(home: LedgerSettingsScreen()),
      ),
    );
    await settle(tester);
  }

  testWidgets('四类结构入口都在，且按「动的频率」从上到下排', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);

    expect(
      find.byKey(const ValueKey<String>('ledger-settings-screen')),
      findsOneWidget,
    );
    expect(find.text('账本设置'), findsOneWidget);

    final List<String> keys = <String>[
      'drawer-categories',
      'drawer-accounts',
      'drawer-projects',
      'drawer-recurring',
    ];
    for (final String key in keys) {
      expect(
        find.byKey(ValueKey<String>(key)),
        findsOneWidget,
        reason: '搬家不该让入口消失：' + key,
      );
    }

    // 分类最常改 → 账户 → 项目 → 周期规则垫底。
    final double categoriesY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-categories')))
        .dy;
    final double accountsY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-accounts')))
        .dy;
    final double projectsY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-projects')))
        .dy;
    final double recurringY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-recurring')))
        .dy;
    expect(categoriesY, lessThan(accountsY));
    expect(accountsY, lessThan(projectsY));
    expect(projectsY, lessThan(recurringY));
  });

  testWidgets('两组各有标题，且结构组提前警告会影响历史流水', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester);

    expect(find.text('结构'), findsOneWidget);
    expect(find.text('周期'), findsOneWidget);
    expect(
      find.textContaining('会影响所有历史流水'),
      findsOneWidget,
      reason: '改分类名会改到过去每一笔的显示，这句话得在动手之前出现',
    );
  });

  testWidgets('「整理」组里标签与数据管理两个入口都在，且排在结构之后', (
    WidgetTester tester,
  ) async {
    await pumpScreen(tester, height: 1100);

    expect(find.text('整理'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('drawer-tags')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('drawer-stats')),
      findsOneWidget,
    );

    // 「整理」是收尾动作：先有结构、再有周期，最后才是回头整理。
    final double recurringY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-recurring')))
        .dy;
    final double tagsY =
        tester.getTopLeft(find.byKey(const ValueKey<String>('drawer-tags'))).dy;
    final double statsY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-stats')))
        .dy;
    expect(recurringY, lessThan(tagsY));
    expect(tagsY, lessThan(statsY));
  });

  testWidgets('「计划」组里挂着预算入口，排在周期之前', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.text('计划'), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('drawer-budget')),
      findsOneWidget,
    );

    // 预算是「这个月打算怎么花」，周期规则是「到点自动记账」——
    // 先想清楚花多少，再让机器替你做重复的事。
    final double projectsY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-projects')))
        .dy;
    final double budgetY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-budget')))
        .dy;
    final double recurringY = tester
        .getTopLeft(find.byKey(const ValueKey<String>('drawer-recurring')))
        .dy;
    expect(projectsY, lessThan(budgetY));
    expect(budgetY, lessThan(recurringY));
  });

  testWidgets('点预算进得去预算页', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byKey(const ValueKey<String>('drawer-budget')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('budget-settings-screen')),
      findsOneWidget,
    );
  });

  testWidgets('点数据管理进得去家底页', (WidgetTester tester) async {
    await pumpScreen(tester, height: 1100);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('drawer-stats')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('drawer-stats')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('ledger-stats-screen')),
      findsOneWidget,
    );
  });

  testWidgets('点标签管理进得去标签页', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.ensureVisible(
      find.byKey(const ValueKey<String>('drawer-tags')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('drawer-tags')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('tag-manage-screen')),
      findsOneWidget,
    );
  });

  testWidgets('点分类管理进得去分类页', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.tap(find.byKey(const ValueKey<String>('drawer-categories')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('category-manage-screen')),
      findsOneWidget,
    );
  });
}
