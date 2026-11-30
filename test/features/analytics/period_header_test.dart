import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/analytics/domain/analytics_span.dart';
import 'package:ledger/features/analytics/presentation/widgets/period_header.dart';

/// 复盘页左上角时间口径条的契约（V19）。
///
/// 这一条最容易被"顺手优化"改坏：把「点标签回现在」放回去、
/// 或者把上一月/下一月写死成可点，用户就会在一片空月份里翻。
///
/// 【V22 / L16】「回到现在」从「按需出现」改成「常驻 + 当前周期置灰」，
/// 断言随之改成「一直在、但当前周期点不动」。
void main() {
  late List<AnalyticsSpan> spans;
  late int picks;
  late int prevs;
  late int nexts;
  late int resets;

  Widget wrap({
    AnalyticsSpan span = AnalyticsSpan.month,
    DateTime? month,
    bool prevEnabled = true,
    bool nextEnabled = true,
    bool atCurrent = true,
  }) {
    spans = <AnalyticsSpan>[];
    picks = 0;
    prevs = 0;
    nexts = 0;
    resets = 0;
    return MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 360,
            child: PeriodHeader(
              span: span,
              month: month ?? DateTime(2026, 12),
              prevEnabled: prevEnabled,
              nextEnabled: nextEnabled,
              atCurrent: atCurrent,
              onSpanChange: (AnalyticsSpan next) => spans.add(next),
              onPick: () => picks++,
              onPrev: () => prevs++,
              onNext: () => nexts++,
              onReset: () => resets++,
              prevKey: const ValueKey<String>('t-prev'),
              labelKey: const ValueKey<String>('t-label'),
              nextKey: const ValueKey<String>('t-next'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('月口径的标签写年月，年口径只写年', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    expect(
      tester.widget<Text>(find.byKey(const ValueKey<String>('t-label'))).data,
      '2026 年 12 月',
    );

    await tester.pumpWidget(wrap(span: AnalyticsSpan.year));
    expect(
      tester.widget<Text>(find.byKey(const ValueKey<String>('t-label'))).data,
      '2026 年',
    );
  });

  testWidgets('点「年」只把口径交上去，不自己改月', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await tester.tap(
      find.byKey(const ValueKey<String>('analytics-span-year')),
    );
    await tester.pump();

    expect(spans, <AnalyticsSpan>[AnalyticsSpan.year]);
    // 标签仍按月口径显示 —— 这一层是被动的，改状态是外面的事。
    expect(
      tester.widget<Text>(find.byKey(const ValueKey<String>('t-label'))).data,
      '2026 年 12 月',
    );
  });

  testWidgets('点中间的年月是挑时间，不是回现在', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await tester.tap(find.byKey(const ValueKey<String>('t-label')));
    await tester.pump();
    expect(picks, 1);
    expect(resets, 0);

    // 末尾那颗下箭头做同一件事 —— 文字看起来不像按钮，得有个提示。
    await tester.tap(
      find.byKey(const ValueKey<String>('analytics-period-pick')),
    );
    await tester.pump();
    expect(picks, 2);
  });

  testWidgets('箭头按 enabled 开关：关掉就点不动', (WidgetTester tester) async {
    await tester.pumpWidget(wrap(prevEnabled: false, nextEnabled: false));
    await tester.tap(find.byKey(const ValueKey<String>('t-prev')));
    await tester.tap(find.byKey(const ValueKey<String>('t-next')));
    await tester.pump();
    expect(prevs, 0);
    expect(nexts, 0);

    await tester.pumpWidget(wrap());
    await tester.tap(find.byKey(const ValueKey<String>('t-prev')));
    await tester.tap(find.byKey(const ValueKey<String>('t-next')));
    await tester.pump();
    expect(prevs, 1);
    expect(nexts, 1);
  });

  testWidgets('「回到现在」常驻，当前周期置灰点不动', (WidgetTester tester) async {
    // 当前周期：按钮在，但是禁用的 ——
    // 它不能消失，否则同行控件每次翻走都会左右跳一格。
    await tester.pumpWidget(wrap(atCurrent: true));
    final Finder reset =
        find.byKey(const ValueKey<String>('analytics-reset-period'));
    expect(reset, findsOneWidget);
    expect(tester.widget<IconButton>(reset).onPressed, isNull);
    await tester.tap(reset);
    await tester.pump();
    expect(resets, 0);

    // 翻走了之后同一颗按钮活了。
    await tester.pumpWidget(
      wrap(month: DateTime(2026, 3), atCurrent: false, nextEnabled: true),
    );
    expect(tester.widget<IconButton>(reset).onPressed, isNotNull);
    await tester.tap(reset);
    await tester.pump();
    expect(resets, 1);
  });
}
