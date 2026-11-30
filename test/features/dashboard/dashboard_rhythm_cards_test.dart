import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/analytics/domain/category_breakdown.dart';
import 'package:ledger/features/dashboard/domain/dashboard_rhythm.dart';
import 'package:ledger/features/dashboard/presentation/providers/dashboard_providers.dart';
import 'package:ledger/features/dashboard/presentation/screens/dashboard_screen.dart';
import 'package:ledger/features/dashboard/presentation/widgets/streak_card.dart';

/// 首页的节奏卡与构成卡。
///
/// 【V18 收卡】原来这里钉三张（本周横条 / 这个月热条 / 连续记账），
/// 说的都是「我最近记没记」。用户反馈「高度重复」，两张删掉，
/// 空出来的位置换成一张「钱花在哪」的构成卡。
///
/// 所以这里钉的仍然是**行为规则**，不是像素：
/// 1. 没数据时不能画出一个「0 天」的大数字（那是判决不是激励）；
/// 2. 构成卡换窗口后旧的选中态必须失效，不能指着一瓣已经不存在的数据；
/// 3. 首页是一个整页滚动的 ListView，内层列表不能自己再滚。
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
    for (int i = 0; i < frames; i += 1) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Widget wrap(Widget child, {bool light = false}) {
    return ProviderScope(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
      child: MaterialApp(
        theme: light ? AppTheme.light : AppTheme.dark,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );
  }

  group('StreakCard', () {
    testWidgets('一笔流水都没有时整块不出现', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(wrap(const StreakCard()));
      await settle(tester);

      // 「0 天」不是激励，是判决 —— 空账本上不该出现这个数字。
      expect(
          find.byKey(const ValueKey<String>('dashboard-streak')), findsNothing);
    });

    testWidgets('有流水后出现五个里程碑方块', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            databaseProvider.overrideWithValue(database),
            dashboardStreakProvider.overrideWith(
              (Ref ref) async => DashboardStreak(
                days: 4,
                daysWithEntries: <int>{
                  DateTime.now().millisecondsSinceEpoch,
                },
                todayMs: DateTime.now().millisecondsSinceEpoch,
              ),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const Scaffold(
              body: SingleChildScrollView(child: StreakCard()),
            ),
          ),
        ),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('dashboard-streak')),
          findsOneWidget);
      expect(find.text('4'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('streak-days')), findsOneWidget);
      for (int i = 0; i < kStreakMilestones.length; i += 1) {
        expect(find.byKey(ValueKey<String>('streak-milestone-$i')),
            findsOneWidget);
      }
      // 4 天：3 天那格已达成，7 天那格还没到。
      expect(find.text('再记 3 天到 7 天。'), findsOneWidget);
    });
  });

  group('首页构成卡', () {
    testWidgets('两张旧节奏卡不再出现在首页', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const DashboardScreen(),
          ),
        ),
      );
      await settle(tester);

      // 用户说「本周、这个月、连续记账高度重复」—— 删掉的这两块不能再回来。
      expect(find.byKey(const ValueKey<String>('dashboard-week-strip')),
          findsNothing);
      expect(find.byKey(const ValueKey<String>('dashboard-month-heat')),
          findsNothing);
      expect(
          find.byKey(const ValueKey<String>('home-breakdown')), findsOneWidget);
    });

    testWidgets('空账本给出「这段时间还没有支出」而不是空环', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const DashboardScreen(),
          ),
        ),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('home-breakdown-empty')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('home-breakdown-donut')),
          findsNothing);
    });

    testWidgets('周 / 月两档都在，且只有这两档', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const DashboardScreen(),
          ),
        ),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('home-breakdown-scale-week')),
          findsOneWidget);
      expect(find.byKey(const ValueKey<String>('home-breakdown-scale-month')),
          findsOneWidget);
      // 日与年只在复盘页给：首页给四档会让这张卡比上面那张概览还高。
      expect(find.byKey(const ValueKey<String>('home-breakdown-scale-day')),
          findsNothing);
      expect(find.byKey(const ValueKey<String>('home-breakdown-scale-year')),
          findsNothing);
    });

    testWidgets('切到收入后标题与空态文案一起换', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const DashboardScreen(),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('钱花在哪'), findsOneWidget);

      await tester.tap(
          find.byKey(const ValueKey<String>('home-breakdown-type-income')));
      await settle(tester);

      expect(find.text('钱从哪来'), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('home-breakdown-empty')),
          findsOneWidget);
    });
  });

  group('首页滚动结构', () {
    testWidgets('首页是一个整页滚动的 ListView，列表不再是内层滚动', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[databaseProvider.overrideWithValue(database)],
          child: MaterialApp(
            theme: AppTheme.dark,
            home: const DashboardScreen(),
          ),
        ),
      );
      await settle(tester);

      expect(find.byKey(const ValueKey<String>('dashboard-scroll')),
          findsOneWidget);
      // 【V20】首页不再有最近流水一块，整页只剩一个 ListView。
      // 断言「整页只有一个同向滚动体」—— 嵌套同向滚动会抢手势，
      // 这条比检查某个子 key 在不在更能防住以后又塞一个列表回来。
      expect(
        find.byType(ListView),
        findsOneWidget,
        reason: '首页只该有一个滚动体；再嵌一个同向列表就和整页滚动抢手势',
      );
      expect(
          find.byKey(const ValueKey<String>('dashboard-list')), findsNothing);
    });
  });

  group('构成窗口', () {
    test('周尺度在当月时锚在今天，翻到历史月时锚在月末', () {
      final DateTime now = DateTime(2026, 12, 3);
      // 当月：本周就是「到 12 月 3 日为止的这一周」。
      expect(
        breakdownAnchorFor(DateTime(2026, 12),
            scale: BreakdownScale.week, now: now),
        DateTime(2026, 12, 3),
      );
      // 历史月：月初那几天常常是空的，翻过去一点开就是一片空环，
      // 所以锚在月末。
      expect(
        breakdownAnchorFor(DateTime(2026, 9),
            scale: BreakdownScale.week, now: now),
        DateTime(2026, 9, 30),
      );
      // 年尺度取所选月份所在年，与今天无关。
      expect(
        breakdownAnchorFor(DateTime(2024, 5),
            scale: BreakdownScale.year, now: now),
        DateTime(2024),
      );
    });
  });
}
