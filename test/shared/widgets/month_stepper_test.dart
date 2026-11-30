import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/month_stepper.dart';

/// 月份步进器（C3）的契约。
///
/// 抽出来是为了让首页与复盘页长得一样、点得一样。这里钉住三件事：
/// 两个箭头比默认 IconButton 窄（默认 48 在 320 窄屏上会把月份挤没）、
/// key 由调用方给（两页的历史 key 不同）、右侧附加位可选。
void main() {
  const ValueKey<String> prev = ValueKey<String>('prev');
  const ValueKey<String> label = ValueKey<String>('label');
  const ValueKey<String> next = ValueKey<String>('next');

  Future<void> pumpStepper(
    WidgetTester tester, {
    String text = '2026 年 12 月',
    VoidCallback? onPrev,
    VoidCallback? onNext,
    Widget? trailing,
  }) {
    return tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: Center(
            child: MonthStepper(
              label: text,
              onPrev: onPrev ?? () {},
              onNext: onNext ?? () {},
              prevKey: prev,
              labelKey: label,
              nextKey: next,
              trailing: trailing,
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('label 原样渲染，套的是 titleSmall', (WidgetTester tester) async {
    await pumpStepper(tester);
    final Text widget = tester.widget<Text>(find.byKey(label));
    expect(widget.data, '2026 年 12 月');
    expect(widget.maxLines, 1);
    // 【不能拿 AppTheme.dark.textTheme.titleSmall 直接比】ThemeData 建好之后
    // 会把 textTheme 与 platform typography 合并一次（debugLabel 会变成
    // '(whiteMountainView titleSmall).apply'），所以静态常量与运行时取到的
    // 是两个不同实例。从 element 上取运行时的 titleSmall 才是同一个东西。
    final TextStyle? expected =
        Theme.of(tester.element(find.byKey(label))).textTheme.titleSmall;
    expect(widget.style?.fontSize, expected?.fontSize);
    expect(widget.style?.fontWeight, expected?.fontWeight);
    expect(widget.style?.debugLabel, contains('titleSmall'));
  });

  testWidgets('两个箭头各自回调一次', (WidgetTester tester) async {
    var prevs = 0;
    var nexts = 0;
    await pumpStepper(
      tester,
      onPrev: () => prevs++,
      onNext: () => nexts++,
    );
    await tester.tap(find.byKey(prev));
    await tester.pump();
    await tester.tap(find.byKey(next));
    await tester.pump();
    expect(prevs, 1);
    expect(nexts, 1);
  });

  testWidgets('箭头比默认窄：40×40、图标 20', (WidgetTester tester) async {
    await pumpStepper(tester);
    for (final Key k in <Key>[prev, next]) {
      final Size size = tester.getSize(find.byKey(k));
      // 实测 40 而不是源码里写的 32：M3 的 IconButton 有 40 的最小触摸区，
      // tightFor(32) 会被这个下限撑回来。40 仍比默认 48 窄，两枚箭头从
      // 96 收到 80 —— 320 窄屏上月份才放得下，这正是要钉住的效果。
      expect(size, const Size(40, 40));
      expect(size.width, lessThan(48), reason: '默认 48 会吃掉 96px');
      final Icon icon = tester.widget<Icon>(
        find.descendant(of: find.byKey(k), matching: find.byType(Icon)),
      );
      expect(icon.size, 20);
    }
  });

  testWidgets('trailing 为 null 时不占位，非空时排在右侧', (WidgetTester tester) async {
    await pumpStepper(tester);
    expect(find.text('本月'), findsNothing);

    await pumpStepper(
      tester,
      trailing: const Padding(
        padding: EdgeInsets.only(left: 8),
        child: Text('本月'),
      ),
    );
    expect(find.text('本月'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('本月')).dx,
      greaterThan(tester.getTopLeft(find.byKey(next)).dx),
      reason: '附加位在下一月箭头右边',
    );
  });
}
