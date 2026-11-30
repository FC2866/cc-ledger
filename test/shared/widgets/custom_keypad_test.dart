import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/core/utils/amount_input_controller.dart';
import 'package:ledger/shared/widgets/calculator_display.dart';
import 'package:ledger/shared/widgets/custom_keypad.dart';

/// 把 AmountPad 挂起来，返回 controller。
Future<AmountInputController> pumpPad(
  WidgetTester tester, {
  String? errorText,
}) async {
  final controller = AmountInputController();
  addTearDown(controller.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: AmountPad(
          controller: controller,
          errorText: errorText,
        ),
      ),
    ),
  );
  return controller;
}

/// 按标签点一下键盘上的键（走稳定 Key，避开显示屏上的同名字形）。
Future<void> tapKey(WidgetTester tester, String label) async {
  final id = switch (label) {
    '.' => 'dot',
    'C' => 'clear',
    '⌫' => 'backspace',
    '=' => 'primary',
    _ => label,
  };
  await tester.tap(find.byKey(ValueKey<String>('keypad-$id')));
  await tester.pump();
}

/// 主按键当前显示的文案（固定是 '='，只做折叠不做保存）。
String primaryLabel(WidgetTester tester) {
  final finder = find.byKey(const ValueKey<String>('keypad-primary'));
  final texts = tester.widgetList<Text>(
      find.descendant(of: finder, matching: find.byType(Text)));
  return texts.first.data ?? '';
}

/// 屏幕上的大字金额（整数部分）。
String amountWhole(WidgetTester tester) {
  final finder = find.byKey(const ValueKey<String>('display-amount-whole'));
  return tester.widget<Text>(finder).data ?? '';
}

/// 屏幕上的小数部分。
String amountFraction(WidgetTester tester) {
  final finder = find.byKey(const ValueKey<String>('display-amount-fraction'));
  return tester.widget<Text>(finder).data ?? '';
}

/// 屏幕上的表达式小字。
String expressionText(WidgetTester tester) {
  final finder = find.byKey(const ValueKey<String>('display-expression'));
  return tester.widget<Text>(finder).data ?? '';
}

void main() {
  group('CalculatorDisplay 渲染', () {
    testWidgets('空态显示 0.00', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CalculatorDisplay(expression: '0', cents: 0),
          ),
        ),
      );
      expect(amountWhole(tester), '0');
      expect(amountFraction(tester), '.00');
      expect(expressionText(tester), '0');
    });

    testWidgets('整数与小数分开渲染', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CalculatorDisplay(expression: '24.5', cents: 2450),
          ),
        ),
      );
      expect(amountWhole(tester), '24');
      expect(amountFraction(tester), '.50');
    });

    testWidgets('表达式按运算符加空格排版', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CalculatorDisplay(expression: '12+18-5.5', cents: 2450),
          ),
        ),
      );
      expect(expressionText(tester), '12 + 18 - 5.5');
    });

    testWidgets('无法求值时显示占位符', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CalculatorDisplay(expression: '12++5', cents: null),
          ),
        ),
      );
      expect(amountWhole(tester), '—');
    });

    testWidgets('负数用错误色，并显示错误文案', (WidgetTester tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: CalculatorDisplay(
              expression: '5-12',
              cents: -700,
              errorText: '金额不能为负',
            ),
          ),
        ),
      );
      expect(amountWhole(tester), '-7');
      expect(find.text('金额不能为负'), findsOneWidget);
    });

    test('formatExpression 纯函数', () {
      expect(CalculatorDisplay.formatExpression('12'), '12');
      expect(CalculatorDisplay.formatExpression('12+5'), '12 + 5');
      expect(CalculatorDisplay.formatExpression('12-5.5+1'), '12 - 5.5 + 1');
      expect(CalculatorDisplay.formatExpression(''), AmountDisplayText.zero);
    });
  });

  group('CustomKeypad 按键布局', () {
    testWidgets('16 个键都在，主按键是「=」', (WidgetTester tester) async {
      await pumpPad(tester);
      // 数字键与显示屏上的字形重名（"0"），一律用 Key 定位。
      for (final digit in <String>[
        '0',
        '1',
        '2',
        '3',
        '4',
        '5',
        '6',
        '7',
        '8',
        '9'
      ]) {
        expect(
          find.byKey(ValueKey<String>('keypad-$digit')),
          findsOneWidget,
          reason: digit,
        );
      }
      expect(find.byKey(const ValueKey<String>('keypad-dot')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('keypad-+')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('keypad--')), findsOneWidget);
      expect(
          find.byKey(const ValueKey<String>('keypad-clear')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('keypad-backspace')),
          findsOneWidget);
      // 主键不再承担保存：它只是表达式折叠键，没有运算符时就置灰。
      expect(primaryLabel(tester), '=');
    });

    testWidgets('底行从左到右是 - 0 . =：0 挨着小数点，负号在最左', (
      WidgetTester tester,
    ) async {
      await pumpPad(tester);

      // 底行的排列顺序不是审美问题：右手拇指扫过去时，
      // 「0」和「.」必须相邻（敲 0.5 是两个连续动作），
      // 负号最左（它是低频键，不该占住拇指热区）。
      final double minusX =
          tester.getTopLeft(find.byKey(const ValueKey<String>('keypad--'))).dx;
      final double zeroX =
          tester.getTopLeft(find.byKey(const ValueKey<String>('keypad-0'))).dx;
      final double dotX = tester
          .getTopLeft(find.byKey(const ValueKey<String>('keypad-dot')))
          .dx;
      final double primaryX = tester
          .getTopLeft(find.byKey(const ValueKey<String>('keypad-primary')))
          .dx;

      expect(minusX, lessThan(zeroX), reason: '负号必须在 0 左边');
      expect(zeroX, lessThan(dotX), reason: '0 必须紧挨小数点左侧');
      expect(dotX, lessThan(primaryX), reason: '小数点必须在等于号左侧');

      // 四个键必须落在同一行：任何两个的 y 都不能差出一行高度。
      final double minusY =
          tester.getTopLeft(find.byKey(const ValueKey<String>('keypad--'))).dy;
      for (final String id in <String>['0', 'dot', 'primary']) {
        expect(
          tester.getTopLeft(find.byKey(ValueKey<String>('keypad-$id'))).dy,
          minusY,
          reason: '$id 与负号不在同一行',
        );
      }
    });

    testWidgets('点击数字与运算符，屏幕文本联动更新', (WidgetTester tester) async {
      await pumpPad(tester);

      await tapKey(tester, '1');
      await tapKey(tester, '2');
      expect(expressionText(tester), '12');
      expect(amountWhole(tester), '12');

      await tapKey(tester, '+');
      expect(expressionText(tester), '12 +');

      await tapKey(tester, '5');
      expect(expressionText(tester), '12 + 5');
      expect(amountWhole(tester), '17');

      await tapKey(tester, '-');
      await tapKey(tester, '2');
      expect(expressionText(tester), '12 + 5 - 2');
      expect(amountWhole(tester), '15');
    });

    testWidgets('连续点运算符只保留最后一个', (WidgetTester tester) async {
      await pumpPad(tester);
      await tapKey(tester, '1');
      await tapKey(tester, '2');
      await tapKey(tester, '+');
      await tapKey(tester, '+');
      await tapKey(tester, '+');
      expect(expressionText(tester), '12 +');
      await tapKey(tester, '3');
      expect(amountWhole(tester), '15');
    });

    testWidgets('多小数点被阻断', (WidgetTester tester) async {
      await pumpPad(tester);
      await tapKey(tester, '1');
      await tapKey(tester, '.');
      await tapKey(tester, '2');
      await tapKey(tester, '.');
      await tapKey(tester, '3');
      expect(expressionText(tester), '1.23');
    });

    testWidgets('退格与清空', (WidgetTester tester) async {
      await pumpPad(tester);
      await tapKey(tester, '1');
      await tapKey(tester, '2');
      await tapKey(tester, '3');

      await tapKey(tester, '⌫');
      expect(expressionText(tester), '12');

      await tapKey(tester, 'C');
      expect(expressionText(tester), '0');
      expect(amountWhole(tester), '0');
    });
  });

  group('CustomKeypad 主按键只有折叠语义', () {
    testWidgets('没有运算符时等于号置灰，点了什么都不发生', (WidgetTester tester) async {
      final controller = await pumpPad(tester);
      await tapKey(tester, '1');
      await tapKey(tester, '2');
      expect(primaryLabel(tester), '=');

      // 无运算符 → canFold 为 false → 键置灰，点下去表达式原封不动。
      await tapKey(tester, '=');
      expect(controller.expression, '12');
    });

    testWidgets('有运算符时点等于号折叠成结果', (WidgetTester tester) async {
      final controller = await pumpPad(tester);
      await tapKey(tester, '1');
      await tapKey(tester, '2');
      await tapKey(tester, '+');
      await tapKey(tester, '5');
      expect(primaryLabel(tester), '=');

      await tapKey(tester, '=');
      expect(controller.expression, '17.00');
      expect(expressionText(tester), '17.00');
      // 折叠完表达式里没有运算符了，键回到置灰态但文案仍是 '='。
      expect(primaryLabel(tester), '=');
    });

    testWidgets('悬空运算符时等于号不可点', (WidgetTester tester) async {
      final controller = await pumpPad(tester);
      await tapKey(tester, '1');
      await tapKey(tester, '2');
      await tapKey(tester, '+');

      await tapKey(tester, '=');
      expect(controller.expression, '12+'); // 没被折叠
      expect(primaryLabel(tester), '=');
    });

    testWidgets('负数结果时等于号不可点', (WidgetTester tester) async {
      final controller = await pumpPad(tester);
      await tapKey(tester, '5');
      await tapKey(tester, '-');
      await tapKey(tester, '1');
      await tapKey(tester, '2');

      await tapKey(tester, '=');
      expect(controller.expression, '5-12');
    });
  });

  group('CustomKeypad 不再承担保存', () {
    testWidgets('敲完金额后键盘上没有会落库的键，金额留在 controller 上', (
      WidgetTester tester,
    ) async {
      final controller = AmountInputController();
      addTearDown(controller.dispose);
      int foldCalls = 0;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AmountPad(
              controller: controller,
              onFold: () => foldCalls++,
            ),
          ),
        ),
      );

      await tapKey(tester, '2');
      await tapKey(tester, '4');
      await tapKey(tester, '.');
      await tapKey(tester, '5');
      // 这一下以前会把账记掉，现在只可能是「无运算符 → 置灰 → 无反应」。
      await tapKey(tester, '=');

      expect(foldCalls, 0);
      expect(controller.expression, '24.5');
      // 提交动作改由页面底部按钮读这个值，所以它必须是干净的元单位整数。
      expect(controller.cents, 2450);
    });

    testWidgets('表达式折叠后的结果同样落在 controller 上', (WidgetTester tester) async {
      final controller = AmountInputController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AmountPad(controller: controller))),
      );

      await tapKey(tester, '1');
      await tapKey(tester, '2');
      await tapKey(tester, '+');
      await tapKey(tester, '5');
      await tapKey(tester, '.');
      await tapKey(tester, '5');
      await tapKey(tester, '-');
      await tapKey(tester, '3');
      await tapKey(tester, '=');

      expect(controller.cents, 1450);
      expect(controller.expression, '14.50');
    });
  });

  group('AmountPad 回调与错误提示', () {
    testWidgets('onChanged 随输入触发', (WidgetTester tester) async {
      final values = <int?>[];
      final controller = AmountInputController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AmountPad(
              controller: controller,
              onChanged: values.add,
            ),
          ),
        ),
      );

      await tapKey(tester, '8');
      await tapKey(tester, '0');
      expect(values, containsAllInOrder(<int?>[800, 8000]));
    });

    testWidgets('外部注入的 controller 被复用，不被销毁', (WidgetTester tester) async {
      final controller = AmountInputController(initial: '25.8');
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: AmountPad(controller: controller))),
      );
      expect(amountWhole(tester), '25');
      expect(amountFraction(tester), '.80');

      await tapKey(tester, '5');
      expect(controller.expression, '25.85');

      // 卸载后 controller 仍可用（外部持有，不该被 dispose）
      await tester.pumpWidget(const SizedBox.shrink());
      expect(() => controller.append('1'), returnsNormally);
    });

    testWidgets('errorText 透传到显示屏', (WidgetTester tester) async {
      await pumpPad(tester, errorText: '金额不能为负');
      expect(find.text('金额不能为负'), findsOneWidget);
    });
  });
}
