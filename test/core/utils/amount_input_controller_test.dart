import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/core/utils/amount_input_controller.dart';

/// 依次敲入一串按键，返回最终表达式。
String typeAll(AmountInputController c, String keys) {
  for (final ch in keys.split('')) {
    c.append(ch);
  }
  return c.expression;
}

void main() {
  group('初始状态', () {
    test('默认表达式是 0，结果 0 分，不可提交', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      expect(c.expression, '0');
      expect(c.cents, 0);
      expect(c.hasOperator, isFalse);
      expect(c.canSubmit, isFalse);
      expect(c.canFold, isFalse);
    });

    test('初始为 0 时按数字直接替换', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      c.append('5');
      expect(c.expression, '5');
      expect(c.cents, 500);
      expect(c.canSubmit, isTrue);
    });
  });

  group('数字输入', () {
    test('连续数字拼接', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      expect(typeAll(c, '123'), '123');
    });

    test('操作数前导 0 被抑制', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '0');
      expect(c.expression, '0');
      c.append('5');
      expect(c.expression, '5');

      c.clear();
      typeAll(c, '12+0');
      expect(c.expression, '12+0');
      c.append('7');
      expect(c.expression, '12+7');
    });

    test('小数点：同一操作数只能一个', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '1.2.3');
      expect(c.expression, '1.23');
    });

    test('小数点后最多两位', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '1.234');
      expect(c.expression, '1.23');
    });

    test('运算符后按小数点自动补 0', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '12+.');
      expect(c.expression, '12+0.');
      c.append('5');
      expect(c.expression, '12+0.5');
      expect(c.cents, 1250);
    });

    test('第二个操作数可以有自己的小数点', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '1.5+2.25');
      expect(c.expression, '1.5+2.25');
      expect(c.cents, 375);
    });

    test('长度封顶', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      for (var i = 0; i < 60; i++) {
        c.append('9');
      }
      expect(c.expression.length, AmountInputController.maxLength);
    });
  });

  group('运算符输入', () {
    test('连续运算符替换前一个', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '12+');
      expect(c.expression, '12+');
      c.append('+');
      expect(c.expression, '12+');
      c.append('-');
      expect(c.expression, '12-');
      c.append('5');
      expect(c.expression, '12-5');
      expect(c.cents, 700);
    });

    test('小数点后按运算符把点替换掉', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '12.');
      expect(c.expression, '12.');
      c.append('+');
      expect(c.expression, '12+');
    });

    test('hasOperator 忽略前置负号', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      c.setExpression('-5');
      expect(c.hasOperator, isFalse);
      c.setExpression('5-3');
      expect(c.hasOperator, isTrue);
    });
  });

  group('退格与清空', () {
    test('退格逐字删除，删空回到 0', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '12+5');
      c.delete();
      expect(c.expression, '12+');
      c.delete();
      expect(c.expression, '12');
      c.delete();
      expect(c.expression, '1');
      c.delete();
      expect(c.expression, '0');
      c.delete();
      expect(c.expression, '0');
    });

    test('清空直接回到 0', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '12+5');
      c.clear();
      expect(c.expression, '0');
      expect(c.cents, 0);
    });

    test('无变化时不触发通知', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      var notified = 0;
      c.addListener(() => notified++);
      c.delete(); // 已经是 0
      c.clear(); // 已经是 0
      expect(notified, 0);
      c.append('1');
      expect(notified, 1);
    });
  });

  group('求值与折叠', () {
    test('含运算符时 hasOperator 为真，canFold 需要语法完整', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '12+');
      expect(c.hasOperator, isTrue);
      expect(c.isComplete, isFalse);
      expect(c.canFold, isFalse);

      c.append('5');
      expect(c.isComplete, isTrue);
      expect(c.canFold, isTrue);
      expect(c.cents, 1700);
    });

    test('折叠把表达式变成金额文本', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '12+5.5');
      expect(c.fold(), isTrue);
      expect(c.expression, '17.50');
      expect(c.hasOperator, isFalse);
      expect(c.canSubmit, isTrue);
      expect(c.cents, 1750);
    });

    test('负数结果不允许折叠', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      typeAll(c, '5-12');
      expect(c.cents, -700);
      expect(c.canFold, isFalse);
      expect(c.fold(), isFalse);
      expect(c.expression, '5-12');
    });

    test('无运算符时 canSubmit 需要金额大于 0', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      expect(c.canSubmit, isFalse); // "0"
      c.setExpression('0.00');
      expect(c.canSubmit, isFalse);
      c.setExpression('0.01');
      expect(c.canSubmit, isTrue);
    });

    test('setExpression 直接赋值并回退空串', () {
      final c = AmountInputController();
      addTearDown(c.dispose);
      c.setExpression('25.80');
      expect(c.expression, '25.80');
      c.setExpression('   ');
      expect(c.expression, '0');
    });
  });

  group('纯函数层（不依赖实例）', () {
    test('applyInput 对非法输入原样返回', () {
      expect(AmountInputController.applyInput('1.2', '.'), '1.2');
      expect(AmountInputController.applyInput('1.23', '4'), '1.23');
      expect(AmountInputController.applyInput('12', 'a'), '12');
      expect(AmountInputController.applyInput('12', '*'), '12');
    });

    test('deleteLast 边界', () {
      expect(AmountInputController.deleteLast(''), '0');
      expect(AmountInputController.deleteLast('0'), '0');
      expect(AmountInputController.deleteLast('7'), '0');
      expect(AmountInputController.deleteLast('12'), '1');
    });

    test('containsOperator', () {
      expect(AmountInputController.containsOperator('12'), isFalse);
      expect(AmountInputController.containsOperator('12+5'), isTrue);
      expect(AmountInputController.containsOperator('12-5'), isTrue);
      expect(AmountInputController.containsOperator('-12'), isFalse);
    });
  });
}
