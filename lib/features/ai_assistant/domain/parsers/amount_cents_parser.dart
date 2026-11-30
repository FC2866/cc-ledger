/// 口语金额 → 分（int）解析器。
///
/// 【为什么单独一个文件】金额是从自然语言进入账本的第一道关，也是唯一
/// 一处「错一位就是差一百倍」的地方。把它从意图解析里拆出来，才能对它
/// 单独写穷举测试，而不必在「先造一条消息再断言」的链路里绕。
///
/// 【铁律】全程返回 int 分，中间没有任何 double 参与求值。中文数字走
/// 整数累加，小数走 [Money.tryParseCents] 的「按小数点切两段各自 parseInt」，
/// 单位倍率（千 / 万 / 块 / 角）全部是整数乘法。唯一出现 0.5 的地方是
/// 「半」，直接写成 +50 分。
library;

import '../../../../core/money.dart';
import '../../../../core/utils/math_evaluator.dart';

class AmountCentsParser {
  const AmountCentsParser._();

  /// 中文数字。繁体与财务大写都收 —— 用户从别处粘过来的账单什么都有。
  static const Map<String, int> _digitValues = <String, int>{
    '零': 0,
    '〇': 0,
    '一': 1,
    '壹': 1,
    '二': 2,
    '两': 2,
    '贰': 2,
    '三': 3,
    '叁': 3,
    '四': 4,
    '肆': 4,
    '五': 5,
    '伍': 5,
    '六': 6,
    '陆': 6,
    '七': 7,
    '柒': 7,
    '八': 8,
    '捌': 8,
    '九': 9,
    '玖': 9,
  };

  static const Map<String, int> _unitValues = <String, int>{
    '十': 10,
    '拾': 10,
    '百': 100,
    '佰': 100,
    '千': 1000,
    '仟': 1000,
    '万': 10000,
    '萬': 10000,
    '亿': 100000000,
    '億': 100000000,
  };

  /// 「3 块」「12 元」「1.5k」「2 万」「5 角」。
  static final RegExp _numericUnit = RegExp(
    r'(\d+(?:\.\d+)?)\s*(块钱|塊錢|塊|万|萬|w|W|k|K|千|百|元|块|圆|圓|角|分)',
  );

  /// 中文数字 +（可选）单位。
  static final RegExp _chineseAmount = RegExp(
    r'([零〇一壹二两贰三叁四肆五伍六陆七柒八捌九玖十拾百佰千仟万萬亿億半]{1,12})\s*(块钱|塊錢|塊|元|块|圆|圓|角|分)?',
  );

  /// 任意数字串（含小数）。兜底用。
  static final RegExp _plainNumber = RegExp(r'(\d+(?:\.\d+)?)');

  /// 只含数字、小数点、加减号与空白 —— 说明这整串可能是一个算式。
  static final RegExp _arithmeticOnly = RegExp(r'^[\d\s.+\-]+$');

  /// 从一段自然语言里抠出金额（分）。抠不到返回 null —— **绝不返回 0**。
  ///
  /// 返回 0 是最糟的失败方式：卡片会显示「￥0.00」，用户点了确定，
  /// 账本里就多一笔零元流水，之后谁也说不清它是怎么来的。
  static int? tryParse(String raw) {
    final String text = normalize(raw);
    if (text.isEmpty) return null;

    final List<int?> candidates = <int?>[
      _parseNumericUnit(text),
      _parseChineseAmount(text),
      _parseArithmetic(text),
      _parsePlainAmount(text),
    ];
    for (final int? cents in candidates) {
      if (cents != null && cents > 0) return cents;
    }
    return null;
  }

  /// 规范化：全角数字转半角、去货币符号与千分位逗号。
  static String normalize(String raw) {
    final StringBuffer buffer = StringBuffer();
    for (final int code in raw.runes) {
      // 全角数字 ０-９（U+FF10 - U+FF19）
      if (code >= 0xFF10 && code <= 0xFF19) {
        buffer.writeCharCode(code - 0xFF10 + 0x30);
        continue;
      }
      // 全角小数点与加减号
      if (code == 0xFF0E) {
        buffer.write('.');
        continue;
      }
      if (code == 0xFF0B) {
        buffer.write('+');
        continue;
      }
      if (code == 0xFF0D) {
        buffer.write('-');
        continue;
      }
      buffer.writeCharCode(code);
    }
    return buffer
        .toString()
        .replaceAll('￥', '')
        .replaceAll('¥', '')
        .replaceAll(',', '')
        .replaceAll('，', '');
  }

  /// 「28 块」「1.5k」「3 万」「2 角」。
  static int? _parseNumericUnit(String text) {
    final RegExpMatch? match = _numericUnit.firstMatch(text);
    if (match == null) return null;
    final String numberText = match.group(1) ?? '';
    final String unit = match.group(2) ?? '';
    final int? base = Money.tryParseCents(numberText);
    if (base == null) return null;
    return _applyUnit(base, unit);
  }

  /// 把「元为单位的分数」按单位放大 / 缩小。
  ///
  /// [base] 是「这个数字当元看值多少分」：'1.5' → 150。所以 ×1 万之后
  /// 才是 1500000 分 = 15000 元。
  static int? _applyUnit(int base, String unit) {
    switch (unit) {
      case '块钱':
      case '塊錢':
      case '块':
      case '塊':
      case '元':
      case '圆':
      case '圓':
      case '':
        return base;
      case '万':
      case '萬':
      case 'w':
      case 'W':
        return base * 10000;
      case '千':
      case 'k':
      case 'K':
        return base * 1000;
      case '百':
      case '佰':
        return base * 100;
      case '角':
        // 3 角 = 0.3 元 = 30 分。base(3) = 300 分，除以 10。
        return base ~/ 10;
      case '分':
        return base ~/ 100;
      default:
        return base;
    }
  }

  /// 「一百八」「两千五」「三十五」「一百零五」。
  static int? _parseChineseAmount(String text) {
    final RegExpMatch? match = _chineseAmount.firstMatch(text);
    if (match == null) return null;
    final String digits = match.group(1) ?? '';
    if (digits.isEmpty) return null;
    final int? cents = chineseToCents(digits);
    if (cents == null) return null;
    // 「一百八元」这种带单位的：chineseToCents 给的是元，单位是角/分时再缩。
    final String unit = match.group(2) ?? '';
    // 【为什么单字不算钱】「一共」「一起」「一月份」里的「一」是量词，
    // 不是金额。没有单位又只有一个汉字，一律当没认出 —— 否则「这个月
    // 一共支出多少」会被解析成一笔 1.00 元，用户问一句账就多一笔流水。
    // 「一块钱」有单位，照常认，不受这条影响。
    if (unit.isEmpty && digits.length == 1) return null;
    if (unit == '角') return cents ~/ 10;
    if (unit == '分') return cents ~/ 100;
    return cents;
  }

  /// 中文数字串 → 分。纯整数累加，不含 double。
  ///
  /// 【口语省略规则】「一百八」是 180 不是 108，「两千五」是 2500 不是 2005。
  /// 判别方式是：末尾那个单独的数字前面跟着 ≥100 的单位，它就代表下一档：
  /// 一百八 → 8 × (100 ÷ 10) = 80。
  static int? chineseToCents(String text) {
    int total = 0; // 已结算的大段（万 / 亿）
    int section = 0; // 当前段（个位到千位）
    int digit = -1; // 等待与后面单位相乘的数字
    int lastUnit = 0;
    bool half = false;
    bool anyToken = false;

    for (final String ch in text.split('')) {
      if (ch == '半') {
        half = true;
        anyToken = true;
        continue;
      }
      if (ch == '零' || ch == '〇') {
        // 「一百零五」的「零」是个位占位符：它把 lastUnit 清零，
        // 让后面的 5 按 +5 处理而不是 ×10。
        digit = -1;
        lastUnit = 0;
        anyToken = true;
        continue;
      }
      final int? value = _digitValues[ch];
      if (value != null) {
        digit = value;
        anyToken = true;
        continue;
      }
      final int? unit = _unitValues[ch];
      if (unit == null) return null;
      anyToken = true;
      if (unit >= 10000) {
        final int segment = section + (digit < 0 ? 0 : digit);
        total = (total + (segment == 0 ? 1 : segment)) * unit;
        section = 0;
      } else {
        section += (digit < 0 ? 1 : digit) * unit;
      }
      digit = -1;
      lastUnit = unit;
    }

    if (!anyToken) return null;
    if (digit >= 0) {
      if (lastUnit >= 100) {
        section += digit * (lastUnit ~/ 10);
      } else {
        section += digit;
      }
    }

    // 不经过 Money.fromYuan：那个 getter 走的是 double 乘法再 round。
    // 这里全是整数，直接 ×100 就是精确的分，一分不多一分不少。
    int cents = (total + section) * Money.centsPerYuan;
    if (half) cents += 50;
    return cents > 0 ? cents : null;
  }

  /// 这句话里有没有**真正的**钱记号：¥ / 元 / 块 / 角 / 分 / 万 / k …
  ///
  /// 【为什么要单独判一次】问句里常常夹着别处的数字：「12 月一共花了
  /// 多少」的 12 是月份，「查一下 3 号那笔」的 3 是日期。只要句子里没有
  /// 钱记号，问句里那些裸数字就不该被当成金额 —— 否则用户问一句账，
  /// 账本里就多一笔 12.00 元。
  static bool hasExplicitMoney(String raw) {
    if (raw.contains('￥') || raw.contains('¥')) return true;
    final String text = normalize(raw);
    if (_numericUnit.hasMatch(text)) return true;
    return RegExp(
      r'[零〇一壹二两贰三叁四肆五伍六陆七柒八捌九玖十拾百佰千仟万萬亿億半]{1,12}\s*'
      r'(块钱|塊錢|塊|元|块|圆|圓|角|分)',
    ).hasMatch(text);
  }

  /// 「12+5.5」「30-6」这类算式。
  static int? _parseArithmetic(String text) {
    final String trimmed = text.trim();
    if (trimmed.length < 3) return null;
    if (!_arithmeticOnly.hasMatch(trimmed)) return null;
    if (!trimmed.contains('+') && !trimmed.contains('-')) return null;
    // 开头是负号不算算式（那是「-30」一笔退款）。
    if (trimmed.startsWith('-')) return null;
    return MathEvaluator.tryEvaluateToCents(trimmed);
  }

  /// 兜底：文本里最后一个数字。
  ///
  /// 取最后一个而不是第一个：用户的口语顺序是「记一笔 咖啡 28」，
  /// 金额习惯落在句尾。而日期（「12 月 3 日」）通常在句首。
  static int? _parsePlainAmount(String text) {
    int? cents;
    for (final RegExpMatch match in _plainNumber.allMatches(text)) {
      final String? raw = match.group(1);
      if (raw == null) continue;
      final int? parsed = Money.tryParseCents(raw);
      if (parsed != null && parsed > 0) cents = parsed;
    }
    return cents;
  }
}
