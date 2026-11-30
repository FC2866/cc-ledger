import 'package:flutter/foundation.dart';

import '../money.dart';
import 'math_evaluator.dart';

/// 金额输入的「防错」状态机。
///
/// 键盘只负责发信号（append / delete / clear / fold），
/// 字符串怎么长出来全部由这里决定 —— 这样拦截规则能脱离 Widget 单测。
///
/// 规则（对应指令 04 的防错要求）：
/// - 初始 "0"，按数字直接替换，不会出现 "05"
/// - 连续运算符替换前一个，不会出现 "12++5"
/// - 同一操作数只允许一个小数点，小数最多两位
/// - 长度封顶 [maxLength]，防止长按塞爆屏幕
class AmountInputController extends ChangeNotifier {
  AmountInputController({String initial = emptyExpression})
      : _expression = initial.isEmpty ? emptyExpression : initial;

  /// 空态表达式。UI 上显示的 0 就是它。
  static const String emptyExpression = '0';

  /// 表达式最大长度（含运算符）。
  static const int maxLength = 24;

  /// 小数最多两位 —— 分是最小货币单位，第三位没有意义。
  static const int maxDecimals = 2;

  String _expression;

  /// 当前表达式原文，例如 "12+5.5"。
  String get expression => _expression;

  /// 是否含运算符（含则主按键显示 "="）。
  bool get hasOperator => containsOperator(_expression);

  /// 语法是否完整（末尾不是悬空运算符或小数点）。
  bool get isComplete => MathEvaluator.isComplete(_expression);

  /// 实时结果（分）。语法非法时为 null。
  int? get cents => MathEvaluator.tryEvaluateToCents(_expression);

  /// 可以折叠成结果（含运算符、语法完整、非负）。
  bool get canFold {
    if (!hasOperator || !isComplete) return false;
    final value = cents;
    return value != null && value >= 0;
  }

  /// 可以提交（无运算符、语法完整、金额大于 0）。
  bool get canSubmit {
    if (hasOperator || !isComplete) return false;
    final value = cents;
    return value != null && value > 0;
  }

  /// 追加一个字符。非法输入被静默忽略（键盘上按了没反应，但不报错）。
  void append(String input) {
    final next = applyInput(_expression, input);
    if (next == _expression) return;
    _expression = next;
    notifyListeners();
  }

  /// 退格。删空回到 "0"。
  void delete() {
    final next = deleteLast(_expression);
    if (next == _expression) return;
    _expression = next;
    notifyListeners();
  }

  /// 清空。
  void clear() {
    if (_expression == emptyExpression) return;
    _expression = emptyExpression;
    notifyListeners();
  }

  /// 把 "12+5" 折叠成 "17.00"。成功返回 true。
  bool fold() {
    if (!canFold) return false;
    final folded = Money.formatCents(cents!);
    if (folded == _expression) return false;
    _expression = folded;
    notifyListeners();
    return true;
  }

  /// 直接赋值（回填编辑场景用），非法值回退到 "0"。
  void setExpression(String value) {
    final next = value.trim().isEmpty ? emptyExpression : value.trim();
    if (next == _expression) return;
    _expression = next;
    notifyListeners();
  }

  // ------------------------------------------------------------ 纯函数层

  /// 是否含运算符。从下标 1 开始扫，避开前置负号。
  static bool containsOperator(String expression) {
    for (var i = 1; i < expression.length; i++) {
      final ch = expression[i];
      if (ch == '+' || ch == '-') return true;
    }
    return false;
  }

  /// 计算「在 [current] 后面追加 [input]」的结果。非法追加原样返回。
  static String applyInput(String current, String input) {
    final text = current.isEmpty ? emptyExpression : current;
    if (input.isEmpty) return text;

    switch (input[0]) {
      case '+':
      case '-':
        return _applyOperator(text, input[0]);
      case '.':
        return _applyDot(text);
      default:
        return _isDigit(input[0]) ? _applyDigit(text, input[0]) : text;
    }
  }

  /// 退格。
  static String deleteLast(String current) {
    final text = current.isEmpty ? emptyExpression : current;
    if (text == emptyExpression || text.length <= 1) return emptyExpression;
    return text.substring(0, text.length - 1);
  }

  static String _applyOperator(String text, String op) {
    final last = text[text.length - 1];
    // 连续运算符：替换掉最后一个，而不是叠加成 "12+-"
    if (last == '+' || last == '-' || last == '.') {
      return '${text.substring(0, text.length - 1)}$op';
    }
    if (text.length >= maxLength) return text;
    return '$text$op';
  }

  static String _applyDot(String text) {
    final last = text[text.length - 1];
    // "12+" 后按点，补成 "12+0." —— 保证点前一定有数字
    if (last == '+' || last == '-') {
      if (text.length + 2 > maxLength) return text;
      return '${text}0.';
    }
    final operand = _currentOperand(text);
    if (operand.contains('.')) return text; // 多小数点阻断
    if (text.length >= maxLength) return text;
    return '$text.';
  }

  static String _applyDigit(String text, String digit) {
    final last = text[text.length - 1];

    if (text == emptyExpression) return digit; // 初始 0 被替换
    if (last == '+' || last == '-') {
      if (text.length >= maxLength) return text;
      return '$text$digit';
    }

    final operand = _currentOperand(text);
    // 前导 0 抑制："12+0" 再按 5 -> "12+5"
    if (operand == '0') {
      return text.substring(0, text.length - 1) + digit;
    }
    // 小数位封顶
    final dotIndex = operand.indexOf('.');
    if (dotIndex >= 0 && operand.length - dotIndex - 1 >= maxDecimals) {
      return text;
    }
    if (text.length >= maxLength) return text;
    return text + digit;
  }

  /// 最后一个运算符之后的片段。
  static String _currentOperand(String text) {
    for (var i = text.length - 1; i >= 1; i--) {
      final ch = text[i];
      if (ch == '+' || ch == '-') return text.substring(i + 1);
    }
    return text;
  }

  static bool _isDigit(String ch) {
    final code = ch.codeUnitAt(0);
    return code >= 0x30 && code <= 0x39;
  }
}
