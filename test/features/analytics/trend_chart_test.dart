import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/analytics/domain/analytics_chart_style.dart';
import 'package:ledger/features/analytics/presentation/widgets/trend_chart.dart';

/// 趋势图点选（D1）的交互契约。
///
/// 图表是自绘的，没有真实 widget 可以 tap —— 点的是坐标，所以这里
/// 按「第几根柱的中心」算点击位置，验证的是坐标换算对不对，而不是
/// 「有个东西能点」。
void main() {
  const double chartWidth = 360;

  List<MonthPoint> points() => <MonthPoint>[
        for (int i = 0; i < 6; i++)
          MonthPoint(
            year: 2026,
            month: i + 6,
            incomeCents: (i + 1) * 10000,
            expenseCents: (i + 1) * 6000,
            count: 3,
          ),
      ];

  Future<void> pumpChart(
    WidgetTester tester, {
    int? selectedMonth,
    ValueChanged<MonthPoint?>? onMonthTap,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: chartWidth,
              child: TrendChart(
                points: points(),
                selectedMonth: selectedMonth,
                onMonthTap: onMonthTap,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// 第 index 根柱的点击位置（画布局部坐标 → 屏幕坐标）。
  Offset barCenter(WidgetTester tester, int index) {
    final double slot = chartWidth / 6;
    final Offset origin = tester.getTopLeft(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    return origin + Offset(slot * index + slot / 2, 100);
  }

  testWidgets('点一根柱回调那一个月', (WidgetTester tester) async {
    final List<int> picked = <int>[];
    await pumpChart(tester, onMonthTap: (MonthPoint? p) {
      if (p != null) picked.add(p.month);
    });

    await tester.tapAt(barCenter(tester, 3));
    await tester.pump();

    expect(picked, <int>[9]);
  });

  testWidgets('点不同柱拿到不同月份，不会串味', (WidgetTester tester) async {
    final List<int> picked = <int>[];
    await pumpChart(tester, onMonthTap: (MonthPoint? p) {
      if (p != null) picked.add(p.month);
    });

    await tester.tapAt(barCenter(tester, 0));
    await tester.pump();
    await tester.tapAt(barCenter(tester, 5));
    await tester.pump();

    expect(picked, <int>[6, 11]);
  });

  testWidgets('点完浮出数值气泡，再点同一根收起', (WidgetTester tester) async {
    await pumpChart(tester);
    expect(find.byKey(const ValueKey<String>('trend-bubble')), findsNothing);

    await tester.tapAt(barCenter(tester, 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('trend-bubble')), findsOneWidget);
    // 气泡里写的是那个月的真实数字：第 3 个月 300.00 / 180.00。
    expect(find.text('8月'), findsOneWidget);
    expect(find.text('180.00'), findsOneWidget);
    expect(find.text('300.00'), findsOneWidget);

    await tester.tapAt(barCenter(tester, 2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('trend-bubble')), findsNothing);
  });

  testWidgets('再点同一根时回调 null，让外部把月份退回默认', (WidgetTester tester) async {
    // 取消选中必须通知外部：只清画布高亮、下半页还停在那个月，
    // 用户看到的是「我取消了，但下面的对比和排行没变」。
    final List<MonthPoint?> picked = <MonthPoint?>[];
    await pumpChart(tester, onMonthTap: picked.add);

    await tester.tapAt(barCenter(tester, 1));
    await tester.pump();
    await tester.tapAt(barCenter(tester, 1));
    await tester.pump();

    expect(picked.length, 2);
    expect(picked.first?.month, 7);
    expect(picked.last, isNull, reason: '第二次点是取消，回调 null');
  });

  testWidgets('受控：外部给 selectedMonth 时直接高亮那一根', (WidgetTester tester) async {
    await pumpChart(tester, selectedMonth: 10);

    expect(find.byKey(const ValueKey<String>('trend-bubble')), findsOneWidget);
    expect(find.text('10月'), findsOneWidget);
  });

  testWidgets('受控模式下外部月份说了算，点别的柱也不会自己改高亮', (WidgetTester tester) async {
    // 给了 selectedMonth 就是受控：内部那份选中态不参与显示。
    // 这一条钉的是「图上的高亮永远等于 provider 里的月份」，
    // 否则点一下柱、图亮 A 月、下面写 B 月，两边立刻分家。
    final List<MonthPoint?> picked = <MonthPoint?>[];
    await pumpChart(tester, selectedMonth: 9, onMonthTap: picked.add);
    expect(find.text('9月'), findsOneWidget);

    await tester.tapAt(barCenter(tester, 0));
    await tester.pumpAndSettle();

    expect(picked.single?.month, 6, reason: '点第 0 根 = 回调 6 月');
    expect(find.text('9月'), findsOneWidget, reason: '外部没换月，图上就还是 9 月');
  });

  testWidgets('外部换了月份，内部那份选中态让位', (WidgetTester tester) async {
    await pumpChart(tester, selectedMonth: 6);
    expect(find.text('6月'), findsOneWidget);

    await pumpChart(tester, selectedMonth: 11);
    await tester.pumpAndSettle();

    expect(find.text('11月'), findsOneWidget);
    expect(find.text('6月'), findsNothing);
  });

  testWidgets('空数据给空态，不画柱子也不崩', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const Scaffold(
          body: SizedBox(
            width: 360,
            child: TrendChart(points: <MonthPoint>[]),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('还没有足够的数据'), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('trend-chart-canvas')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  // 【入场生长（A3）】柱子从基线长上来，420ms 后必须停 ——
  // 图表是页面里最容易埋无限动画的地方，一旦跑不停，pumpAndSettle 和截图脚本全挂。
  testWidgets('柱子入场生长：中途未到终态，420ms 后收敛', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body:
              SizedBox(width: chartWidth, child: TrendChart(points: points())),
        ),
      ),
    );
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isTrue, reason: '入场动画在跑');

    await tester.pump(const Duration(milliseconds: 120));
    final CustomPaint canvas = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    final double mid = (canvas.painter! as dynamic).progress as double;
    expect(mid, greaterThan(0));
    expect(mid, lessThan(1));

    await tester.pumpAndSettle();
    final CustomPaint done = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    expect((done.painter! as dynamic).progress as double, 1.0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  // 【画法切换（V20 / I3）】两档并存的前提是「两张图读同一份数据」，
  // 所以这里验的不是像素，而是三个约定：切换有回调、点数不足时连线
  // 那档点不动、外部给什么画法就画什么。
  testWidgets('点「线」切到折线，回调把画法交给外部', (WidgetTester tester) async {
    final List<AnalyticsChartStyle> picks = <AnalyticsChartStyle>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: chartWidth,
            child: TrendChart(
              points: points(),
              onStyleChange: picks.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
        find.byKey(const ValueKey<String>('trend-style-bar')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('trend-style-line')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('trend-style-line')));
    await tester.pumpAndSettle();

    expect(picks, <AnalyticsChartStyle>[AnalyticsChartStyle.line]);
    final CustomPaint canvas = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    expect((canvas.painter! as dynamic).style, AnalyticsChartStyle.line);
  });

  testWidgets('只有两个点时连线那档点不动，画法仍是柱', (WidgetTester tester) async {
    final List<AnalyticsChartStyle> picks = <AnalyticsChartStyle>[];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: chartWidth,
            child: TrendChart(
              points: points().take(2).toList(),
              onStyleChange: picks.add,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('trend-style-line')));
    await tester.pumpAndSettle();

    expect(picks, isEmpty, reason: '两点之间连一条线是编出来的趋势');
    final CustomPaint canvas = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    expect((canvas.painter! as dynamic).style, AnalyticsChartStyle.bar);
  });

  testWidgets('外部指定折线时直接按折线画，不用先点一下', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SizedBox(
            width: chartWidth,
            child: TrendChart(
              points: points(),
              style: AnalyticsChartStyle.line,
              onStyleChange: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final CustomPaint canvas = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    expect((canvas.painter! as dynamic).style, AnalyticsChartStyle.line);
    expect(tester.takeException(), isNull);
  });

  // 只是切换高亮不该重放生长：否则每点一根柱，整张图都重新长一遍。
  testWidgets('只换高亮不重放生长', (WidgetTester tester) async {
    await pumpChart(tester, selectedMonth: 6);
    await tester.pumpAndSettle();

    await pumpChart(tester, selectedMonth: 7);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));

    final CustomPaint canvas = tester.widget<CustomPaint>(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    expect((canvas.painter! as dynamic).progress as double, 1.0);
  });

  // 【V24】读数从柱顶浮层挪到画布上方：浮层压在最高的那两根柱上，
  // 图本来要看高度，被挡住的恰好是最想看的。这里钉住位置关系。
  testWidgets('读数行在画布上方，不压在柱子上', (WidgetTester tester) async {
    await pumpChart(tester, selectedMonth: 10);
    await tester.pumpAndSettle();

    final Rect readout =
        tester.getRect(find.byKey(const ValueKey<String>('trend-bubble')));
    final Rect canvas = tester.getRect(
      find.byKey(const ValueKey<String>('trend-chart-canvas')),
    );
    expect(readout.bottom, lessThanOrEqualTo(canvas.top),
        reason: '读数行必须整块在画布之上');
    expect(find.text('10月'), findsOneWidget);
  });
}
