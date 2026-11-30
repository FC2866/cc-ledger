import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/core/money.dart';

/// Money.tryParseCents 单测。
///
/// 这个函数是预算输入框的唯一入口：用户打进来的字符串要么变成一个
/// 整数分，要么被判非法（按钮置灰）。一旦它悄悄接受了一个 double，
/// 后面所有按分算的地方全部失真，所以这里把边界全钉一遍。
void main() {
  group('能解析的写法', () {
    test('整数元', () {
      expect(Money.tryParseCents('3000'), 3000 * 100);
      expect(Money.tryParseCents('0'), 0);
      expect(Money.tryParseCents('1'), 100);
    });

    test('两位小数', () {
      expect(Money.tryParseCents('12.34'), 12 * 100 + 34);
      expect(Money.tryParseCents('0.05'), 5);
      expect(Money.tryParseCents('0.5'), 50, reason: '一位小数按角算');
    });

    test('货币符号、千分位、空格都能容忍', () {
      expect(Money.tryParseCents('¥ 1,200.00'), 1200 * 100);
      expect(Money.tryParseCents('￥3000'), 3000 * 100);
      expect(Money.tryParseCents('  88  '), 88 * 100);
    });

    test('.5 这种省略整数位的写法', () {
      expect(Money.tryParseCents('.5'), 50);
    });

    test('负数', () {
      expect(Money.tryParseCents('-12.34'), -(12 * 100 + 34));
      expect(Money.tryParseCents('-0.01'), -1);
    });
  });

  group('判非法的写法', () {
    test('空串与纯空白', () {
      expect(Money.tryParseCents(''), isNull);
      expect(Money.tryParseCents('   '), isNull);
      expect(Money.tryParseCents('¥'), isNull);
    });

    test('超过两位小数直接拒', () {
      expect(Money.tryParseCents('1.234'), isNull);
      expect(Money.tryParseCents('0.001'), isNull);
    });

    test('两个小数点', () {
      expect(Money.tryParseCents('1.2.3'), isNull);
    });

    test('非数字', () {
      expect(Money.tryParseCents('abc'), isNull);
      expect(Money.tryParseCents('12a'), isNull);
      expect(Money.tryParseCents('1e3'), isNull);
    });

    test('只有负号', () {
      expect(Money.tryParseCents('-'), isNull);
    });

    test('小数位里带符号', () {
      expect(Money.tryParseCents('1.-2'), isNull);
    });
  });

  group('和 formatCents 对得上', () {
    test('解析再格式化回到同一个字符串', () {
      for (final String raw in <String>['0.00', '12.34', '3000.00', '999.99']) {
        final int? cents = Money.tryParseCents(raw);
        expect(cents, isNotNull, reason: raw);
        expect(Money.formatCents(cents!), raw, reason: raw);
      }
    });

    test('大额不丢精度', () {
      final int? big = Money.tryParseCents('99999999.99');
      expect(big, 99999999 * 100 + 99);
      expect(Money.formatCents(big!), '99999999.99');
    });
  });
}
