import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/analytics/presentation/widgets/month_heatmap.dart';

/// 月度热力图（D4）的契约。
///
/// 三件事最容易错，都在这里钉住：
/// 1. 档位阈值相对「当月有花钱的那些天的平均值」，不是固定金额；
/// 2. 未来的格子不给点击、也不上色（否则「今天之后」看起来像花过钱）；
/// 3. 翻月要清掉选中 —— 留着会让标题写「3 日」而格子已经换了一张脸。
void main() {
  List<DaySpendPoint> pointsFor(int year, int month,
      {int? spendOn, int cents = 12000, int count = 3}) {
    final int days = DateTime(year, month + 1, 0).day;
    return <DaySpendPoint>[
      for (var d = 1; d <= days; d++)
        DaySpendPoint(
          day: d,
          expenseCents: d == spendOn ? cents : 0,
          count: d == spendOn ? count : 0,
        ),
    ];
  }

  Future<void> pumpHeatmap(
    WidgetTester tester, {
    int year = 2026,
    int month = 11,
    int? spendOn,
    List<DaySpendPoint>? points,
    DateTime? today,
  }) {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: MonthHeatmap(
            year: year,
            month: month,
            points: points ?? pointsFor(year, month, spendOn: spendOn),
            today: today ?? DateTime(year, month, 28),
          ),
        ),
      ),
    );
  }

  group('tierOf 阈值', () {
    test('没花钱、或平均值算不出来时是最浅档', () {
      expect(MonthHeatmap.tierOf(0, 1000), 0);
      expect(MonthHeatmap.tierOf(-1, 1000), 0);
      expect(MonthHeatmap.tierOf(500, 0), 0);
    });

    test('四档按平均值的倍数切分', () {
      const int avg = 1000;
      expect(MonthHeatmap.tierOf(400, avg), 1, reason: '不到一半');
      expect(MonthHeatmap.tierOf(1000, avg), 2, reason: '正好平均');
      expect(MonthHeatmap.tierOf(1500, avg), 3, reason: '平均到两倍之间');
      expect(MonthHeatmap.tierOf(2000, avg), 3, reason: '两倍仍是第三档');
      expect(MonthHeatmap.tierOf(2001, avg), 4, reason: '超过两倍');
    });
  });

  testWidgets('当月每天都有一个可点的格子', (WidgetTester tester) async {
    await pumpHeatmap(tester, today: DateTime(2026, 11, 30));
    expect(find.byKey(const ValueKey<String>('month-heatmap')), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('heatmap-cell-1')), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('heatmap-cell-30')), findsOneWidget);
    // 11 月只有 30 天，第 31 格不该存在。
    expect(find.byKey(const ValueKey<String>('heatmap-cell-31')), findsNothing);
  });

  testWidgets('点一格报当天的金额与笔数，再点收起', (WidgetTester tester) async {
    await pumpHeatmap(
      tester,
      spendOn: 5,
      today: DateTime(2026, 11, 30),
    );
    expect(find.text('点一格看当天花了多少'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('heatmap-cell-5')));
    await tester.pump();
    expect(find.text('5 日'), findsOneWidget);
    expect(find.text('￥120.00'), findsOneWidget);
    expect(find.text('3 笔'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey<String>('heatmap-cell-5')));
    await tester.pump();
    expect(find.text('点一格看当天花了多少'), findsOneWidget);
  });

  testWidgets('没花钱的那天点开写「没有支出」', (WidgetTester tester) async {
    await pumpHeatmap(tester, spendOn: 5, today: DateTime(2026, 11, 30));
    await tester.tap(find.byKey(const ValueKey<String>('heatmap-cell-6')));
    await tester.pump();
    expect(find.text('6 日'), findsOneWidget);
    expect(find.text('没有支出'), findsOneWidget);
  });

  testWidgets('今天之后的格子点不动', (WidgetTester tester) async {
    await pumpHeatmap(
      tester,
      spendOn: 5,
      today: DateTime(2026, 11, 10),
    );
    expect(find.byKey(const ValueKey<String>('heatmap-cell-20')), findsNothing,
        reason: '未来日子连点击层都不该有');
    expect(
        find.byKey(const ValueKey<String>('heatmap-cell-10')), findsOneWidget);
  });

  testWidgets('翻月清掉选中，标题回到提示语', (WidgetTester tester) async {
    await pumpHeatmap(tester, spendOn: 5, today: DateTime(2026, 11, 30));
    await tester.tap(find.byKey(const ValueKey<String>('heatmap-cell-5')));
    await tester.pump();
    expect(find.text('5 日'), findsOneWidget);

    await pumpHeatmap(
      tester,
      month: 12,
      spendOn: 5,
      today: DateTime(2026, 12, 30),
    );
    expect(find.text('5 日'), findsNothing);
    expect(find.text('点一格看当天有多少'), findsNothing);
    expect(find.text('点一格看当天花了多少'), findsOneWidget);
  });

  testWidgets('没有点数据时整块不占位', (WidgetTester tester) async {
    await pumpHeatmap(
      tester,
      points: const <DaySpendPoint>[],
      today: DateTime(2026, 11, 30),
    );
    expect(find.byKey(const ValueKey<String>('month-heatmap')), findsNothing);
  });
}
