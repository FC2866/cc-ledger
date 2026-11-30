/// 金额换算。
///
/// 全库统一约定（主文档 3.0 未写死，此处定死）：
/// - **数据库只存「分」**：所有金额列都是 INTEGER，单位分。
/// - **UI 只出现「元」**：模型层暴露 double getter，展示时再格式化。
///
/// 为什么不用 REAL：IEEE754 双精度无法精确表示 0.1，几千笔累加后
/// 余额会出现 0.30000000000000004 这类残差，月末总和对不上明细。
class Money {
  const Money._();

  /// 1 元 = 100 分。
  static const int centsPerYuan = 100;

  /// 元 -> 分。四舍五入（.round() 对 double 是「远离零方向取整」）。
  ///
  /// 入参超过两位小数时，按 double 的真实值取整，不做十进制字符串补齐——
  /// 例如 1.005 在 double 里实际是 1.00499999999999989，结果为 100 分。
  static int fromYuan(num yuan) {
    final value = yuan.toDouble();
    if (value.isNaN || value.isInfinite) {
      throw ArgumentError.value(yuan, 'yuan', '金额必须是有限数值');
    }
    return (value * centsPerYuan).round();
  }

  /// 分 -> 元。
  static double toYuan(int cents) => cents / centsPerYuan;

  /// 用户输入的「元」字符串 -> 分。
  ///
  /// 【为什么不用 double】输入框里打的是「1234.56」这种十进制文本，先转
  /// double 再乘 100 会得到 123455.99999999999，四舍五入偶发少一分。这里
  /// 按小数点切两段各自 parseInt，元 * 100 + 分，全程整数。
  ///
  /// 接受：前后空格、开头的 ￥ / ¥、千分位逗号、前导 0、只有一位小数
  /// （`.5` 记作 50 分）。拒绝：空串、纯符号、超过两位小数、含非数字、
  /// 超出 int 范围。负数允许（余额类输入框用得上），由调用方决定收不收。
  static int? tryParseCents(String input) {
    String text = input.trim();
    if (text.isEmpty) return null;
    // 货币符号与千分位是用户在输入法里顺手打出来的，不该因此判错。
    text = text
        .replaceAll('￥', '')
        .replaceAll('¥', '')
        .replaceAll(',', '')
        .replaceAll(' ', '');
    if (text.isEmpty) return null;
    bool negative = false;
    if (text.startsWith('-')) {
      negative = true;
      text = text.substring(1);
    }
    if (text.isEmpty) return null;
    final List<String> parts = text.split('.');
    if (parts.length > 2) return null;
    final String yuanText = parts[0].isEmpty ? '0' : parts[0];
    final String fenText = parts.length == 2 ? parts[1] : '';
    if (fenText.length > 2) return null;
    final int? yuan = int.tryParse(yuanText);
    if (yuan == null || yuan < 0) return null;
    final int? fen =
        fenText.isEmpty ? 0 : int.tryParse(fenText.padRight(2, '0'));
    if (fen == null || fen < 0) return null;
    final int cents = yuan * centsPerYuan + fen;
    return negative ? -cents : cents;
  }

  /// 分 -> 展示字符串，固定两位小数，例如 -1234 -> "-12.34"。
  static String formatCents(int cents, {int decimals = 2}) {
    assert(decimals >= 0 && decimals <= 2, 'decimals 只支持 0/1/2');
    final negative = cents < 0;
    final abs = cents.abs();
    final yuanPart = abs ~/ centsPerYuan;
    final fenPart = abs % centsPerYuan;
    final buffer = StringBuffer();
    if (negative) buffer.write('-');
    buffer.write(yuanPart);
    if (decimals > 0) {
      final frac = fenPart.toString().padLeft(2, '0');
      buffer
        ..write('.')
        ..write(decimals >= 2 ? frac : frac.substring(0, decimals));
    }
    return buffer.toString();
  }
}
