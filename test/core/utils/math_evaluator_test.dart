import 'package:flutter_test/flutter_test.dart';
import 'package:ledger/core/money.dart';
import 'package:ledger/core/utils/math_evaluator.dart';

void main() {
  group('MathEvaluator.evaluateToCents 基础求值', () {
    test('单个整数', () {
      expect(MathEvaluator.evaluateToCents('12'), 1200);
      expect(MathEvaluator.evaluateToCents('0'), 0);
      expect(MathEvaluator.evaluateToCents('99999999'), 9999999900);
    });

    test('单个小数', () {
      expect(MathEvaluator.evaluateToCents('5.5'), 550);
      expect(MathEvaluator.evaluateToCents('0.01'), 1);
      expect(MathEvaluator.evaluateToCents('0.1'), 10);
      expect(MathEvaluator.evaluateToCents('.5'), 50);
      expect(MathEvaluator.evaluateToCents('12.'), 1200);
    });

    test('指令 04 的验收样例：12.5 + 3.5 -> 1600 分', () {
      expect(MathEvaluator.evaluateToCents('12.5+3.5'), 1600);
      expect(MathEvaluator.evaluate('12.5+3.5'), 16.0);
    });

    test('连加连减，从左到右顺序求值（无优先级）', () {
      expect(MathEvaluator.evaluateToCents('12+5.5-3'), 1450);
      expect(MathEvaluator.evaluateToCents('100-50-30'), 2000);
      expect(MathEvaluator.evaluateToCents('1+2+3+4+5'), 1500);
      expect(MathEvaluator.evaluateToCents('0.1+0.2'), 30);
    });

    test('忽略所有空白字符', () {
      expect(MathEvaluator.evaluateToCents(' 12 + 5.5 - 3 '), 1450);
      expect(MathEvaluator.evaluateToCents('1 2'), 1200);
      expect(MathEvaluator.evaluateToCents('\t12\n+\t8'), 2000);
    });

    test('0.1 连加 10 次不产生浮点残差', () {
      // double 累加会得到 0.9999999999999999，整数分累加必须精确到 100。
      expect(
          MathEvaluator.evaluateToCents(
              '0.1+0.1+0.1+0.1+0.1+0.1+0.1+0.1+0.1+0.1'),
          100);
    });

    test('长表达式 100 笔不丢精度', () {
      final expression = List<String>.filled(100, '99999999').join('+');
      expect(
        MathEvaluator.evaluateToCents(expression),
        99999999 * Money.centsPerYuan * 100,
      );
    });
  });

  group('MathEvaluator.evaluateToCents 非法输入', () {
    test('空表达式', () {
      expect(
        () => MathEvaluator.evaluateToCents(''),
        throwsA(isA<InvalidAmountException>()),
      );
      expect(
        () => MathEvaluator.evaluateToCents('   '),
        throwsA(isA<InvalidAmountException>()),
      );
    });

    test('连续运算符', () {
      for (final bad in <String>['12++5', '12+-5', '12--5', '12-+5']) {
        expect(
          () => MathEvaluator.evaluateToCents(bad),
          throwsA(isA<InvalidAmountException>()),
          reason: bad,
        );
      }
    });

    test('运算符结尾', () {
      for (final bad in <String>['12+', '12-', '12+5-']) {
        expect(
          () => MathEvaluator.evaluateToCents(bad),
          throwsA(isA<InvalidAmountException>()),
          reason: bad,
        );
      }
    });

    test('单个数字内多个小数点', () {
      for (final bad in <String>['1.2.3', '1..2', '12.5.5+1']) {
        expect(
          () => MathEvaluator.evaluateToCents(bad),
          throwsA(isA<InvalidAmountException>()),
          reason: bad,
        );
      }
    });

    test('只输入一个小数点', () {
      expect(
        () => MathEvaluator.evaluateToCents('.'),
        throwsA(isA<InvalidAmountException>()),
      );
    });

    test('非法字符（字母、中文、乘除号）', () {
      for (final bad in <String>['12a', 'abc', '12*3', '12/3', '12元']) {
        expect(
          () => MathEvaluator.evaluateToCents(bad),
          throwsA(isA<InvalidAmountException>()),
          reason: bad,
        );
      }
    });

    test('结果为负数被拒绝', () {
      expect(
        () => MathEvaluator.evaluateToCents('5-12'),
        throwsA(
          isA<InvalidAmountException>().having(
            (InvalidAmountException e) => e.message,
            'message',
            contains('负'),
          ),
        ),
      );
      expect(
        () => MathEvaluator.evaluateToCents('-5'),
        throwsA(isA<InvalidAmountException>()),
      );
    });

    test('异常里带上原始表达式，便于日志定位', () {
      try {
        MathEvaluator.evaluateToCents('12++5');
        fail('应当抛异常');
      } on InvalidAmountException catch (e) {
        expect(e.expression, '12++5');
        expect(e.toString(), contains('12++5'));
      }
    });
  });

  group('MathEvaluator.tryEvaluateToCents 宽松求值', () {
    test('末尾悬空运算符被忽略', () {
      expect(MathEvaluator.tryEvaluateToCents('12+'), 1200);
      expect(MathEvaluator.tryEvaluateToCents('12+5-'), 1700);
      expect(MathEvaluator.tryEvaluateToCents('12.'), 1200);
    });

    test('负数不报错，原样返回（业务判断交给调用方）', () {
      expect(MathEvaluator.tryEvaluateToCents('5-12'), -700);
      expect(MathEvaluator.tryEvaluateToCents('-5'), -500);
    });

    test('真正的语法错误返回 null', () {
      expect(MathEvaluator.tryEvaluateToCents(''), isNull);
      expect(MathEvaluator.tryEvaluateToCents('12++5'), isNull);
      expect(MathEvaluator.tryEvaluateToCents('1.2.3'), isNull);
      expect(MathEvaluator.tryEvaluateToCents('+'), isNull);
      expect(MathEvaluator.tryEvaluateToCents('abc'), isNull);
    });

    test('宽松求值与严格求值在合法输入上结果一致', () {
      for (final expression in <String>[
        '12',
        '12.5+3.5',
        '12+5.5-3',
        '0.1+0.2'
      ]) {
        expect(
          MathEvaluator.tryEvaluateToCents(expression),
          MathEvaluator.evaluateToCents(expression),
          reason: expression,
        );
      }
    });
  });

  group('MathEvaluator.isComplete', () {
    test('完整表达式', () {
      expect(MathEvaluator.isComplete('12'), isTrue);
      expect(MathEvaluator.isComplete('12+5'), isTrue);
      expect(MathEvaluator.isComplete('12.5'), isTrue);
    });

    test('悬空运算符与小数点', () {
      expect(MathEvaluator.isComplete('12+'), isFalse);
      expect(MathEvaluator.isComplete('12-'), isFalse);
      expect(MathEvaluator.isComplete('12.'), isFalse);
    });

    test('空表达式', () {
      expect(MathEvaluator.isComplete(''), isFalse);
      expect(MathEvaluator.isComplete('  '), isFalse);
    });
  });

  group('分/元换算与 Money 保持一致', () {
    test('evaluate 返回元', () {
      expect(MathEvaluator.evaluate('12.5+3.5'), 16);
      expect(MathEvaluator.evaluate('0.01'), 0.01);
    });

    test('往返：分 -> 元 -> 分 不漂移', () {
      for (final cents in <int>[0, 1, 99, 100, 12345, 99999999]) {
        final expression = Money.formatCents(cents);
        expect(MathEvaluator.evaluateToCents(expression), cents,
            reason: expression);
      }
    });
  });
}
