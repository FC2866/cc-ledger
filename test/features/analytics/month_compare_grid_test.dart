import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/analytics/presentation/widgets/month_compare_grid.dart';

/// 跨月对比组件（指令 22 四②）的渲染契约。
///
/// 纯展示组件，不碰库，所以这里只喂 [MonthPoint] 列表 ——
/// 聚合逻辑在 Analytics.monthlyTrend 那边已经有用例覆盖了。
void main() {
  Widget wrap(Widget child) => MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: child),
      );

  MonthPoint point({
    required int year,
    required int month,
    int incomeCents = 0,
    int expenseCents = 0,
    int count = 0,
  }) {
    return MonthPoint(
      year: year,
      month: month,
      incomeCents: incomeCents,
      expenseCents: expenseCents,
      count: count,
    );
  }

  testWidgets('没有数据时给空态，而不是一张空白表', (WidgetTester tester) async {
    await tester
        .pumpWidget(wrap(const MonthCompareGrid(points: <MonthPoint>[])));

    expect(
      find.byKey(const ValueKey<String>('analytics-month-compare-empty')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('analytics-month-compare')),
      findsNothing,
    );
  });

  testWidgets('整月都没流水时也给空态：六行「没有流水」比空态更吓人', (WidgetTester tester) async {
    await tester.pumpWidget(
      wrap(
        MonthCompareGrid(
          points: <MonthPoint>[
            point(year: 2026, month: 10),
            point(year: 2026, month: 11),
          ],
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey<String>('analytics-month-compare-empty')),
      findsOneWidget,
    );
  });

  testWidgets('最新一个月排在最上面，行 key 用年月而不是下标', (WidgetTester tester) async {
    await tester.pumpWidget(
      wrap(
        MonthCompareGrid(
          points: <MonthPoint>[
            point(year: 2026, month: 9, expenseCents: 1000, count: 1),
            point(year: 2026, month: 10, expenseCents: 2000, count: 2),
            point(year: 2026, month: 11, expenseCents: 3000, count: 3),
          ],
        ),
      ),
    );

    expect(
      find.byKey(const ValueKey<String>('analytics-month-compare')),
      findsOneWidget,
    );

    final Finder nov =
        find.byKey(const ValueKey<String>('analytics-month-row-202611'));
    final Finder sep =
        find.byKey(const ValueKey<String>('analytics-month-row-202609'));
    expect(nov, findsOneWidget);
    expect(sep, findsOneWidget);
    expect(
      tester.getTopLeft(nov).dy,
      lessThan(tester.getTopLeft(sep).dy),
      reason: '最近的月份要在最上面',
    );
    expect(find.text('26年11月'), findsOneWidget);
    expect(find.text('3 笔'), findsOneWidget);
  });

  testWidgets('空月份写明「没有流水」，不留 ￥0.00 三连', (WidgetTester tester) async {
    await tester.pumpWidget(
      wrap(
        MonthCompareGrid(
          points: <MonthPoint>[
            point(year: 2026, month: 10, incomeCents: 5000, count: 1),
            point(year: 2026, month: 11),
          ],
        ),
      ),
    );

    expect(find.text('没有流水'), findsOneWidget);
    expect(find.text('1 笔'), findsOneWidget);
  });

  testWidgets('三个格子分别是收入、支出、结余，结余为负时写出来', (WidgetTester tester) async {
    await tester.pumpWidget(
      wrap(
        MonthCompareGrid(
          points: <MonthPoint>[
            point(
              year: 2026,
              month: 11,
              incomeCents: 10000,
              expenseCents: 35000,
              count: 4,
            ),
          ],
        ),
      ),
    );

    expect(find.text('收入'), findsOneWidget);
    expect(find.text('支出'), findsOneWidget);
    expect(find.text('结余'), findsOneWidget);
    expect(find.text('￥100.00'), findsOneWidget);
    expect(find.text('￥350.00'), findsOneWidget);
    // 结余 100 - 350 = -250，组件用 MoneyText 的负数写法
    expect(find.text('−￥250.00'), findsOneWidget);
  });
}
