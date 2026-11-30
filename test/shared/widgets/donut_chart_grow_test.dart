import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/utils/motion.dart';
import 'package:ledger/shared/widgets/donut_chart.dart';

/// 扇区生长（V27）的契约：数据变化时扫一次，420ms 后停在精确比例；
/// 被 TickerMode 静音期间不许偷偷走完，恢复可见时要重新长一遍。
double? growOf(WidgetTester tester) {
  final Finder cp = find.descendant(
    of: find.byType(DonutChart),
    matching: find.byType(CustomPaint),
  );
  if (cp.evaluate().isEmpty) return null;
  final CustomPaint paint = tester.widget<CustomPaint>(cp.first);
  // ignore: avoid_dynamic_calls
  final Object? grow = (paint.painter as dynamic).grow;
  return grow is Animation<double> ? grow.value : null;
}

const List<DonutSlice> slices = <DonutSlice>[
  DonutSlice(label: '餐饮', value: 6200, color: Colors.orange, key: 'a'),
  DonutSlice(label: '交通', value: 2800, color: Colors.blue, key: 'b'),
];

/// 【still 只由应用内开关驱动】环图生长属于信息型动效，走
/// reduceInfoMotion —— 系统动画缩放设成 0 不该让它停（那台机器上的
/// 用户从没见过这张图长出来）。所以这里用 ReduceMotionScope 而不是
/// MediaQuery.disableAnimations。
Widget host({required bool visible, bool still = false, double size = 160}) {
  return MaterialApp(
    theme: AppTheme.dark,
    home: ReduceMotionScope(
      overrideValue: still ? true : null,
      child: TickerMode(
        enabled: visible,
        child: Scaffold(
          body: Center(
            child: DonutChart(slices: slices, size: size),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('扇区从 0 长到 1，中途是中间值', (WidgetTester tester) async {
    await tester.pumpWidget(host(visible: true));
    expect(growOf(tester), 0.0, reason: '首帧必须是全空');

    await tester.pump(const Duration(milliseconds: 200));
    final double? mid = growOf(tester);
    expect(mid, isNotNull);
    expect(mid! > 0 && mid < 1, isTrue, reason: '中途应该是比例值，不是 0 也不是 1');

    await tester.pumpAndSettle();
    expect(growOf(tester), 1.0);
  });

  testWidgets('静音期间停住，恢复可见后重新长一遍', (WidgetTester tester) async {
    await tester.pumpWidget(host(visible: true));
    await tester.pump(const Duration(milliseconds: 100));
    final double? beforeHide = growOf(tester);
    expect(beforeHide, isNotNull);

    await tester.pumpWidget(host(visible: false));
    final double? onHide = growOf(tester);
    await tester.pump(const Duration(milliseconds: 800));
    expect(growOf(tester), onHide, reason: '静音期间一帧都不该推进');

    await tester.pumpWidget(host(visible: true));
    await tester.pump(const Duration(milliseconds: 130));
    final double? afterShow = growOf(tester);
    expect(afterShow, isNotNull);
    expect(afterShow! < 0.9, isTrue, reason: '恢复可见要从头长，不能一帧到终点');

    await tester.pumpAndSettle();
    expect(growOf(tester), 1.0);
  });

  testWidgets('应用内选「减少」时不做扫过，直接精确比例', (WidgetTester tester) async {
    await tester.pumpWidget(host(visible: true, still: true));
    expect(growOf(tester), isNull, reason: '静止态不接 grow，painter 按满比例画');
  });

  // 【系统动画缩放设成 0 不影响生长】国产 ROM 省电模式、开发者选项关动画
  // 都会让 disableAnimations 恒为真。那是设备级宣告，不是为这个 App 设的；
  // 环图生长是把「比例」讲清楚的手段，跟着一起消失等于这张图永远静止。
  testWidgets('系统关掉动画时环图照样生长', (WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Scaffold(
            body: Center(child: DonutChart(slices: slices, size: 160)),
          ),
        ),
      ),
    );
    expect(growOf(tester), 0.0, reason: '首帧必须是全空');

    await tester.pump(const Duration(milliseconds: 300));
    final double? mid = growOf(tester);
    expect(mid, isNotNull);
    expect(mid! > 0 && mid < 1, isTrue, reason: '系统开关不该压掉这次生长');

    await tester.pumpAndSettle();
    expect(growOf(tester), 1.0);
  });
}
