import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/shared/widgets/money_text.dart';

/// MoneyText 的格式契约。
///
/// 这个组件存在的唯一理由是「同一屏上的金额必须长得一样」，所以这里守的是
/// 三件最容易各写各的事：符号位置、正负号字形、等宽数字。
void main() {
  Future<void> pumpText(WidgetTester tester, Widget child,
      {bool light = false}) {
    return tester.pumpWidget(
      MaterialApp(
        theme: light ? AppTheme.light : AppTheme.dark,
        home: Scaffold(body: Center(child: child)),
      ),
    );
  }

  Text readText(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey<String>('m')));

  group('符号位置', () {
    testWidgets('none：正数只有 ￥，负数补一个负号', (WidgetTester tester) async {
      await pumpText(
          tester, const MoneyText(1234, textKey: ValueKey<String>('m')));
      expect(readText(tester).data, '￥12.34');

      await pumpText(
          tester, const MoneyText(-1234, textKey: ValueKey<String>('m')));
      // 2026-12 统一：负号用 U+2212 且写在 ￥ 之前。早先是 ￥-12.34（ASCII 连字符在 ￥ 后面），
      // 与同一屏上 -￥200.00 的方向相反，读起来要点两下眼才确认是负数。
      expect(readText(tester).data, '−￥12.34');
    });

    testWidgets('always：符号在 ￥ 之前，负号用 U+2212', (WidgetTester tester) async {
      await pumpText(
        tester,
        const MoneyText(1234,
            sign: MoneySign.always, textKey: ValueKey<String>('m')),
      );
      expect(readText(tester).data, '+￥12.34');

      await pumpText(
        tester,
        const MoneyText(-1234,
            sign: MoneySign.always, textKey: ValueKey<String>('m')),
      );
      // U+2212 而不是 '-'：等宽数字下两者宽度不同，减号更宽、和数字间距更匀。
      expect(readText(tester).data, '−￥12.34');
      expect(readText(tester).data!.codeUnitAt(0), 0x2212);
    });

    testWidgets('negativeOnly：只有负数带符号', (WidgetTester tester) async {
      await pumpText(
        tester,
        const MoneyText(1234,
            sign: MoneySign.negativeOnly, textKey: ValueKey<String>('m')),
      );
      expect(readText(tester).data, '￥12.34');

      await pumpText(
        tester,
        const MoneyText(-1234,
            sign: MoneySign.negativeOnly, textKey: ValueKey<String>('m')),
      );
      expect(readText(tester).data, '−￥12.34');
    });

    testWidgets('symbol: false 时只剩数字，符号仍按 sign 走', (WidgetTester tester) async {
      await pumpText(
        tester,
        const MoneyText(7950,
            symbol: false,
            sign: MoneySign.always,
            textKey: ValueKey<String>('m')),
      );
      // 流水明细的日净额就是这么用的：日期头一行太窄，再塞 ￥ 会挤掉日期。
      expect(readText(tester).data, '+79.50');
    });
  });

  group('颜色', () {
    // 深浅两档必须分成两个用例、各自 pumpWidget 一次：同一个 tester 里第二次
    // pump 一棵结构完全相同的 const 组件树时，Element 会认为 widget 没变而跳过
    // 重建，读回来的还是上一套主题的颜色 —— 那是测试的假象，不是组件的 bug。
    testWidgets('income 深色取亮一档的绿', (WidgetTester tester) async {
      await pumpText(
        tester,
        const MoneyText(100,
            tone: MoneyTone.income, textKey: ValueKey<String>('m')),
      );
      expect(
          readText(tester).style!.color, AppTheme.incomeColor(Brightness.dark));
    });

    testWidgets('income 浅色取压暗一档的绿', (WidgetTester tester) async {
      await pumpText(
        tester,
        const MoneyText(100,
            tone: MoneyTone.income, textKey: ValueKey<String>('m')),
        light: true,
      );
      expect(readText(tester).style!.color,
          AppTheme.incomeColor(Brightness.light));
      // #1F9D55 在白底上只有 3.9:1，小字不达标 —— 浅色档必须比深色档更深。
      expect(
        AppTheme.incomeColor(Brightness.light).computeLuminance(),
        lessThan(AppTheme.incomeColor(Brightness.dark).computeLuminance()),
      );
    });

    testWidgets('auto：负数红、正数中性', (WidgetTester tester) async {
      await pumpText(
        tester,
        const MoneyText(-100,
            tone: MoneyTone.auto, textKey: ValueKey<String>('m')),
      );
      expect(readText(tester).style!.color, AppTheme.dark.colorScheme.error);

      await pumpText(
        tester,
        const MoneyText(100,
            tone: MoneyTone.auto, textKey: ValueKey<String>('m')),
      );
      expect(
          readText(tester).style!.color, AppTheme.dark.colorScheme.onSurface);
    });

    testWidgets('color 压过 tone', (WidgetTester tester) async {
      await pumpText(
        tester,
        const MoneyText(100,
            tone: MoneyTone.income,
            color: Color(0xFF123456),
            textKey: ValueKey<String>('m')),
      );
      expect(readText(tester).style!.color, const Color(0xFF123456));
    });
  });

  group('排版', () {
    testWidgets('强制等宽数字', (WidgetTester tester) async {
      await pumpText(
          tester, const MoneyText(1234, textKey: ValueKey<String>('m')));
      final List<FontFeature>? features = readText(tester).style!.fontFeatures;
      expect(features, isNotNull);
      expect(features!.contains(const FontFeature.tabularFigures()), isTrue);
    });

    testWidgets('fitted 时套 FittedBox，否则直接给 Text', (WidgetTester tester) async {
      await pumpText(
          tester, const MoneyText(1234, textKey: ValueKey<String>('m')));
      expect(find.byType(FittedBox), findsOneWidget);

      await pumpText(
        tester,
        const MoneyText(1234, fitted: false, textKey: ValueKey<String>('m')),
      );
      expect(find.byType(FittedBox), findsNothing);
    });
  });
}
