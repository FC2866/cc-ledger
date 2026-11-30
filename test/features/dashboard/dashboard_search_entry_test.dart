import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/dashboard/presentation/screens/dashboard_screen.dart';

/// 首页顶栏的搜索入口（V7 一）。
///
/// 只守两条线：
/// 1. 搜索在顶栏右侧、和头像分居两端 —— 它不是第二个「更多」入口，
///    而是查账的第一动作；
/// 2. 点它进的是独立搜索页，返回后搜索词不残留（下次进来是空的）。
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

  Future<void> pumpDashboard(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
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

  testWidgets('顶栏右侧有搜索，和左侧头像分居两端', (WidgetTester tester) async {
    await pumpDashboard(tester);

    expect(
      find.byKey(const ValueKey<String>('dashboard-search')),
      findsOneWidget,
    );

    final double avatarX = tester
        .getCenter(find.byKey(const ValueKey<String>('dashboard-avatar')))
        .dx;
    final double searchX = tester
        .getCenter(find.byKey(const ValueKey<String>('dashboard-search')))
        .dx;
    expect(
      searchX,
      greaterThan(avatarX),
      reason: '搜索在右侧 actions 里，头像在左侧 leading 里',
    );
    // 390 的屏上搜索按钮该落在右半边，而不是挤在标题旁边。
    expect(searchX, greaterThan(390 / 2));
  });

  testWidgets('点搜索进搜索页，返回后搜索词不残留', (WidgetTester tester) async {
    await pumpDashboard(tester);

    await tester.tap(find.byKey(const ValueKey<String>('dashboard-search')));
    await settle(tester);
    expect(find.byKey(const ValueKey<String>('search-screen')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('search-hint')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey<String>('search-field')),
      '进货',
    );
    await settle(tester);

    // 返回首页，再进来一次：搜索词是一次性的，不该跨会话留着。
    await tester.pageBack();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('dashboard-search')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('search-hint')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('search-clear')), findsNothing);
  });
}
