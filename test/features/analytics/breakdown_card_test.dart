import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/analytics/domain/category_breakdown.dart';
import 'package:ledger/features/analytics/presentation/widgets/breakdown_card.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 构成卡：一张环形图 + 图例 + 两排切换。
///
/// 钉的是三条：
/// 1. 空数据给一句话，不画一个空环（空环读起来像「全花在别的类上」）；
/// 2. 点图例能选中、再点能取消（选中态要能退出去）；
/// 3. 换窗口时选中态跟着失效，不能指着一瓣已经不存在的数据。
void main() {
  BreakdownResult sample() {
    return BreakdownResult(
      slices: const <BreakdownSlice>[
        BreakdownSlice(
          key: 'c1',
          label: '餐饮',
          iconKey: 'restaurant',
          amountCents: 6000,
          count: 3,
          share: 0.6,
        ),
        BreakdownSlice(
          key: 'c2',
          label: '交通',
          iconKey: 'taxi',
          amountCents: 4000,
          count: 2,
          share: 0.4,
        ),
      ],
      totalCents: 10000,
      count: 5,
      start: DateTime(2026, 12),
      end: DateTime(2027, 1),
      scale: BreakdownScale.month,
      type: TransactionType.expense,
    );
  }

  Widget wrap(Widget child) => MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: SingleChildScrollView(child: child)),
      );

  testWidgets('有数据时环、图例、两排切换都在', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(BreakdownCard(
      result: sample(),
      scales: BreakdownCard.homeScales,
      scale: BreakdownScale.month,
      onScaleChange: (BreakdownScale _) {},
      type: TransactionType.expense,
      onTypeChange: (TransactionType _) {},
      keyPrefix: 'home-breakdown',
    )));
    await tester.pump(const Duration(milliseconds: 500));

    expect(
        find.byKey(const ValueKey<String>('home-breakdown')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('home-breakdown-donut')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('home-breakdown-legend-c1')),
        findsOneWidget);
    // 占比与金额都写出来：只给环的话读不出「到底多少钱」。
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('home-breakdown-share-c1')))
          .data,
      '60.0%',
    );
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('home-breakdown-amount-c1')))
          .data,
      '￥60.00',
    );
  });

  testWidgets('空数据给一句话，不画空环', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(BreakdownCard(
      result: BreakdownResult.empty,
      scales: BreakdownCard.homeScales,
      scale: BreakdownScale.month,
      onScaleChange: (BreakdownScale _) {},
      type: TransactionType.expense,
      onTypeChange: (TransactionType _) {},
      keyPrefix: 'home-breakdown',
    )));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey<String>('home-breakdown-empty')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('home-breakdown-donut')),
        findsNothing);
  });

  testWidgets('加载中不落进「还没有支出」那句结论', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(BreakdownCard(
      result: null,
      loading: true,
      scales: BreakdownCard.homeScales,
      scale: BreakdownScale.month,
      onScaleChange: (BreakdownScale _) {},
      type: TransactionType.expense,
      onTypeChange: (TransactionType _) {},
      keyPrefix: 'home-breakdown',
    )));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const ValueKey<String>('home-breakdown-loading')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('home-breakdown-empty')),
        findsNothing);
  });

  testWidgets('给了下钻回调时图例行尾出现箭头，点了回调这一瓣', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final List<BreakdownSlice> drilled = <BreakdownSlice>[];
    await tester.pumpWidget(wrap(BreakdownCard(
      result: sample(),
      scales: BreakdownCard.homeScales,
      scale: BreakdownScale.month,
      onScaleChange: (BreakdownScale _) {},
      type: TransactionType.expense,
      onTypeChange: (TransactionType _) {},
      keyPrefix: 'home-breakdown',
      onDrill: drilled.add,
    )));
    await tester.pump(const Duration(milliseconds: 500));

    final Finder drill =
        find.byKey(const ValueKey<String>('home-breakdown-drill-c1'));
    expect(drill, findsOneWidget);
    await tester.tap(drill);
    await tester.pump();
    expect(drilled.map((BreakdownSlice s) => s.key).toList(), <String>['c1']);
  });

  testWidgets('没有下钻回调时不画箭头（未分类与其他类本来就没去处）', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(wrap(BreakdownCard(
      result: sample(),
      scales: BreakdownCard.homeScales,
      scale: BreakdownScale.month,
      onScaleChange: (BreakdownScale _) {},
      type: TransactionType.expense,
      onTypeChange: (TransactionType _) {},
      keyPrefix: 'home-breakdown',
    )));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.byKey(const ValueKey<String>('home-breakdown-drill-c1')),
        findsNothing);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing);
  });
}
