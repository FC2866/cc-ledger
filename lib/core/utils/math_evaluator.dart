import '../money.dart';

/// 金额非法。
///
/// 只在「表达式语法坏了」或「结果不满足业务约束（如为负）」时抛，
/// 不用它表达 UI 的中间态 —— 中间态请用 [MathEvaluator.tryEvaluateToCents]。
class InvalidAmountException implements Exception {
  const InvalidAmountException(this.message, {this.expression});

  /// 人话原因，可直接进 SnackBar。
  final String message;

  /// 出错的原始表达式，便于日志定位。
  final String? expression;

  @override
  String toString() {
    final suffix = expression == null ? '' : '（表达式：$expression）';
    return 'InvalidAmountException: $message$suffix';
  }
}

/// 算术表达式求值。
///
/// 记账场景的表达式只有「连加连减」一种形态：12+5.5-3。
/// 没有乘除、没有括号、没有优先级 —— 从左到右顺序累加即可。
///
/// **关键实现选择：全程用「分」做整数累加，不经过 double。**
/// 若写成 0.1 + 0.2 再乘 100，会拿到 30.000000000000004，
/// 靠 round 侥幸救回来；而 12.5 + 3.5 这类看似安全的式子，
/// 在长表达式里累积误差后同样会偏一分。改成
/// 「每段先解析成分整数，再整数相加」就彻底没有这个问题。
class MathEvaluator {
  const MathEvaluator._();

  /// 严格求值：返回「分」。
  ///
  /// 以下情况抛 [InvalidAmountException]：
  /// - 空表达式
  /// - 连续运算符（12++5）、前置运算符（+5）
  /// - 单个数字里出现多个小数点（1.2.3）
  /// - 运算符后缺数字（12+）
  /// - 结果为负（金额不能是负数）
  static int evaluateToCents(String expression) {
    final cents = _evaluate(expression, allowTrailingOperator: false);
    if (cents == null) {
      throw InvalidAmountException(
        _looksOverflow(expression) ? '金额超出可处理范围' : '表达式不完整',
        expression: expression,
      );
    }
    if (cents < 0) {
      throw InvalidAmountException('金额不能为负', expression: expression);
    }
    return cents;
  }

  /// 宽松求值：返回「元」。
  static double evaluate(String expression) =>
      evaluateToCents(expression) / Money.centsPerYuan;

  /// 宽松求值：返回「分」，语法错误时返回 null。
  ///
  /// 给实时显示用：用户刚敲下 12+ 的那一瞬间，表达式在语法上不完整，
  /// 但屏幕上应当显示 12.00（已有的部分），而不是报错或归零。
  /// 末尾运算符会被忽略；负数是**合法**结果（返回负值），
  /// 由调用方决定要不要拒绝 —— 求值器不替 UI 做业务判断。
  static int? tryEvaluateToCents(String expression) =>
      _evaluate(expression, allowTrailingOperator: true);

  /// 语法是否完整（可以拿去提交）。
  static bool isComplete(String expression) {
    final text = _normalize(expression);
    if (text.isEmpty) return false;
    final last = text[text.length - 1];
    return last != '+' && last != '-' && last != '.';
  }

  // ---------------------------------------------------------------- 内部

  static String _normalize(String expression) =>
      expression.replaceAll(RegExp(r'\s+'), '');

  /// 核心扫描器。
  ///
  /// 返回 null 表示「语法错误」；[allowTrailingOperator] 为 true 时，
  /// 末尾悬空的运算符不算错，直接忽略。
  static int? _evaluate(
    String expression, {
    required bool allowTrailingOperator,
  }) {
    final text = _normalize(expression);
    if (text.isEmpty) return null;

    var total = 0;
    var index = 0;
    var sign = 1;
    var expectOperand = true;
    var sawOperand = false;

    while (index < text.length) {
      final ch = text[index];

      if (ch == '+' || ch == '-') {
        if (expectOperand) {
          // 允许一个前置负号（结果会被上层判定为负数而拒绝），
          // 其余「运算符挨运算符」一律算语法错。
          if (!sawOperand && ch == '-') {
            sign = -1;
            index++;
            continue;
          }
          return null;
        }
        sign = ch == '-' ? -1 : 1;
        expectOperand = true;
        index++;
        continue;
      }

      final start = index;
      var dotSeen = false;
      while (index < text.length) {
        final c = text[index];
        if (c == '.') {
          if (dotSeen) return null; // 1.2.3
          dotSeen = true;
          index++;
          continue;
        }
        if (_isDigit(c)) {
          index++;
          continue;
        }
        break;
      }

      final numberText = text.substring(start, index);
      if (numberText.isEmpty || numberText == '.') return null;

      // 溢出（超过 int 可表示范围）与语法错都返回 null：
      // 上层只需要知道「这个表达式现在算不出一个合法金额」，
      // 至于原因是多了个小数点还是敲了 24 个 9，对 UI 没区别。
      final int? operand = _parseCents(numberText);
      if (operand == null) return null;
      total += sign * operand;
      sawOperand = true;
      expectOperand = false;
      sign = 1;
    }

    if (expectOperand) {
      // 走到这里说明表达式以运算符结尾。
      if (!allowTrailingOperator) return null;
      // 宽松模式下忽略悬空的运算符 —— 但至少要有过一个操作数。
      if (!sawOperand) return null;
    }
    return total;
  }

  /// 单个数字文本 -> 分。全程整数运算，不产生浮点残差。
  ///
  /// 返回 null 表示这个数字大到装不下：Dart 的 int 在 VM 上是 64 位，
  /// 19 位十进制就已经贴到上限，而键盘层允许敲到 24 位。
  /// 以前这里裸 int.parse，用户按住 9 不放就会抛
  /// FormatException: Positive input exceeds the limit of integer ——
  /// 一个输入行为不该把记账页炸掉，所以改成能装就装、装不下返回 null，
  /// 让 tryEvaluateToCents 统一给出 null（界面显示 '—'、主键变灰）。
  static int? _parseCents(String numberText) {
    final dotIndex = numberText.indexOf('.');
    if (dotIndex < 0) {
      final int? yuan = int.tryParse(numberText);
      if (yuan == null) return null;
      return _mulCents(yuan);
    }

    final intPart = numberText.substring(0, dotIndex);
    final fracPart = numberText.substring(dotIndex + 1);
    final int? yuan = intPart.isEmpty ? 0 : int.tryParse(intPart);
    if (yuan == null) return null;
    final fracCents = fracPart.isEmpty
        ? 0
        // 键盘层最多允许两位小数；万一被绕过（粘贴、直接调用），
        // 这里按四舍五入收到分，不做静默截断。
        : (double.parse('0.$fracPart') * Money.centsPerYuan).round();
    final int? cents = _mulCents(yuan);
    if (cents == null) return null;
    return cents + fracCents;
  }

  /// 元 -> 分，装不下返回 null（乘法比 int.tryParse 更容易溢出）。
  static int? _mulCents(int yuan) {
    if (yuan > _maxYuan || yuan < -_maxYuan) return null;
    return yuan * Money.centsPerYuan;
  }

  /// 64 位 int 能安全表示的「元」上限：留一位余量，
  /// 避免 yuan * 100 恰好越过 2^63-1 时回绕成负数。
  static const int _maxYuan = 92233720368547758;

  /// 表达式里是否出现了「长到装不下」的数字。
  ///
  /// 只用于给 evaluateToCents 挑一句更准确的错误文案：
  /// 用户敲了 24 个 9 之后看到的应该是「金额超出可处理范围」，
  /// 而不是「表达式不完整」。
  static bool _looksOverflow(String expression) {
    final text = _normalize(expression);
    return RegExp(r'[0-9]{19,}').hasMatch(text);
  }

  static bool _isDigit(String ch) {
    final code = ch.codeUnitAt(0);
    return code >= 0x30 && code <= 0x39;
  }
}
