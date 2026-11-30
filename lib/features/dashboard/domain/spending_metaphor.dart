/// 一个金额的「日常参照物」换算结果。
///
/// 为什么要有这个东西：`￥3,842.50` 是一个准确的数字，但它不产生任何
/// 感受 —— 没有人知道自己一个月花三千八是多是少。`大约 154 杯咖啡`
/// 立刻就能被判断。openGym 在统计页写「About 2× a blue whale」是同一个
/// 道理：把量级翻译成身体能想象的东西。
class SpendingMetaphor {
  const SpendingMetaphor({
    required this.quantity,
    required this.unit,
  });

  /// 参照物的数量（已取整）。
  final int quantity;

  /// 量词 + 名词，如 `杯咖啡`。
  final String unit;

  @override
  String toString() => '$quantity $unit';
}

/// 参照物表。按「越小越具体」排序：先用咖啡试，数量太大再换更贵的。
///
/// 单价写死在代码里而不是查表：这些是**修辞**不是数据，真实价格因人
/// 因地而异，只要能表达量级就够了。所以文案里必须带「大约」。
const List<({int cents, String unit})> _references =
    <({int cents, String unit})>[
  (cents: 2500, unit: '杯咖啡'),
  (cents: 3500, unit: '顿午饭'),
  (cents: 6000, unit: '张电影票'),
  (cents: 12000, unit: '次打车'),
  (cents: 30000, unit: '顿火锅'),
  (cents: 9900, unit: '个月的视频会员'),
  (cents: 200000, unit: '个月的房租'),
  (cents: 500000, unit: '趟短途旅行'),
  (cents: 800000, unit: '台笔记本电脑'),
];

/// 数量上下限：少于 2 个说不出量级（「大约 1 杯咖啡」等于没说），
/// 多于 200 个又失去具体感（「大约 900 杯咖啡」已经和数字本身一样抽象）。
const int _minQuantity = 2;
const int _maxQuantity = 200;

/// 把支出金额翻译成一句日常参照。金额太小或为 0 时返回 null ——
/// 这种情况不写比喻，写出来只会显得刻意。
SpendingMetaphor? spendingMetaphor(int expenseCents) {
  if (expenseCents <= 0) return null;
  for (final ({int cents, String unit}) ref in _references) {
    final int quantity = expenseCents ~/ ref.cents;
    if (quantity >= _minQuantity && quantity <= _maxQuantity) {
      return SpendingMetaphor(quantity: quantity, unit: ref.unit);
    }
  }
  // 全都超上限：用最贵的那档兜底，宁可数字大也不返回 null。
  final ({int cents, String unit}) last = _references.last;
  final int quantity = expenseCents ~/ last.cents;
  if (quantity < _minQuantity) return null;
  return SpendingMetaphor(quantity: quantity, unit: last.unit);
}

/// 直接给出可显示的一句话。
///
/// 「大约」不能省：单价是修辞不是数据，写成确数就是在编。
String? spendingMetaphorText(int expenseCents) {
  final SpendingMetaphor? metaphor = spendingMetaphor(expenseCents);
  if (metaphor == null) return null;
  return '本月支出大约 ${metaphor.quantity}${metaphor.unit}';
}
