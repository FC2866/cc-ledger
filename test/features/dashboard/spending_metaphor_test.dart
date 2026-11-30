import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/features/dashboard/domain/spending_metaphor.dart';

/// 数字比喻的换算规则。
///
/// 关键约束是「数量必须落在 2..200」：少于 2 个说不出量级，多于 200 个
/// 又和原始数字一样抽象。所以同一个金额可能换到不同参照物，
/// 这里钉的是**选档顺序**和**边界**。
void main() {
  test('0 和负数不给比喻', () {
    expect(spendingMetaphor(0), isNull);
    expect(spendingMetaphor(-100), isNull);
    expect(spendingMetaphorText(0), isNull);
  });

  test('太小给不出 2 个单位时返回 null', () {
    // 24 元 ÷ 25 元（咖啡）= 0，低于下限。
    expect(spendingMetaphor(2400), isNull);
  });

  test('小额用咖啡，文案带「大约」', () {
    final SpendingMetaphor? m = spendingMetaphor(10000);
    expect(m, isNotNull);
    expect(m!.unit, '杯咖啡');
    expect(m.quantity, 4);
    expect(spendingMetaphorText(10000), contains('大约'));
    expect(spendingMetaphorText(10000), contains('4杯咖啡'));
  });

  test('数量超过 200 时换更贵的参照物', () {
    // 10 万元 ÷ 25 元 = 4000 杯咖啡，超过上限，必须换档。
    final SpendingMetaphor? m = spendingMetaphor(10000000);
    expect(m, isNotNull);
    expect(m!.quantity, lessThanOrEqualTo(200));
    expect(m.unit, isNot('杯咖啡'));
  });

  test('极端大额仍给出量级，不会返回 null', () {
    // 一千万已经超出所有参照物的 200 倍，此时宁可用最大的那档，
    // 也不能什么都不写 —— 用户看的是「这个月花得离谱」这件事。
    final SpendingMetaphor? m = spendingMetaphor(1000000000);
    expect(m, isNotNull);
    expect(m!.quantity, greaterThan(200));
  });

  test('换算结果永远是正整数', () {
    for (int cents = 5000; cents <= 5000000; cents += 7919) {
      final SpendingMetaphor? m = spendingMetaphor(cents);
      if (m == null) continue;
      expect(m.quantity, greaterThan(0));
      expect(m.unit, isNotEmpty);
    }
  });
}
