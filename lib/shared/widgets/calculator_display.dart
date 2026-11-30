import 'package:flutter/material.dart';

import '../../core/money.dart';

/// 金额显示屏。
///
/// 上下两行：上面小字是「我刚敲了什么」（表达式原文），
/// 下面大字是「这等于多少钱」（实时求值结果）。
/// 记账时人眼睛盯着的是下面那行，所以它必须够大、够稳（等宽数字）。
class CalculatorDisplay extends StatelessWidget {
  const CalculatorDisplay({
    super.key,
    required this.expression,
    this.cents,
    this.errorText,
    this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 12),
    this.compact = false,
  });

  /// 表达式原文，例如 "12+5.5"。
  final String expression;

  /// 实时结果（分）。null 表示当前语法无法求值。
  final int? cents;

  /// 红色提示，例如「金额不能为负」。
  final String? errorText;

  final EdgeInsetsGeometry padding;

  /// 折叠态：只占一条的高度。
  ///
  /// 缩的是字号和内边距，不是把内容裁掉 —— 折叠时用户仍要一眼看清
  /// 「现在是多少钱」，所以主数字保留（30px 仍远大于正文）。
  ///
  /// 表达式行在折叠态直接不画：折叠时表达式恒为初始值（空态就是 ${AmountDisplayText.zero}），
  /// 在金额上方顶一行同样大的「0」只是噪声；一旦有算式，外层会自动展开键盘，
  /// 那时表达式行自然回来。
  final bool compact;

  /// 把 "12+5.5-3" 排版成 "12 + 5.5 - 3"。
  ///
  /// 只在运算符两侧加空格，不动数字本身 —— 单纯为可读性服务。
  static String formatExpression(String expression) {
    if (expression.isEmpty) return AmountDisplayText.zero;
    final buffer = StringBuffer();
    for (var i = 0; i < expression.length; i++) {
      final ch = expression[i];
      final isOperator = (ch == '+' || ch == '-') && i > 0;
      if (isOperator) {
        buffer
          ..write(' ')
          ..write(ch)
          ..write(' ');
      } else {
        buffer.write(ch);
      }
    }
    // 末尾运算符会带出一个尾随空格（"12 + "），显示时裁掉。
    return buffer.toString().trimRight();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final negative = cents != null && cents! < 0;
    final amountColor = negative ? scheme.error : scheme.onSurface;

    final text = cents == null ? '—' : Money.formatCents(cents!);
    final dot = text.indexOf('.');
    final whole = dot < 0 ? text : text.substring(0, dot);
    final fraction = dot < 0 ? '' : text.substring(dot);

    return Padding(
      padding: compact ? const EdgeInsets.fromLTRB(20, 10, 6, 10) : padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (!compact) ...<Widget>[
            Text(
              formatExpression(expression),
              key: const ValueKey<String>('display-expression'),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 6),
          ],
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.only(right: 4),
                  child: Text(
                    '￥',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: amountColor.withValues(alpha: 0.55),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                // 整数部分可能长到十几位（表达式封顶 24 位），44px 字号下
                // 远超屏宽。单独再套一层 FittedBox：让整数自己先等比缩，
                // 而不是把外层 Row 撑破（320 宽屏上实测溢出 46px）。
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(
                      whole,
                      key: const ValueKey<String>('display-amount-whole'),
                      maxLines: 1,
                      style: theme.textTheme.displaySmall?.copyWith(
                        fontSize: compact ? 30 : 44,
                        height: 1.05,
                        color: amountColor,
                        fontWeight: FontWeight.w600,
                        letterSpacing: -0.6,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ),
                ),

                Text(
                  fraction,
                  key: const ValueKey<String>('display-amount-fraction'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontSize: compact ? 18 : 26,
                    height: 1.05,
                    color: amountColor.withValues(alpha: 0.7),
                    fontWeight: FontWeight.w600,
                    fontFeatures: const <FontFeature>[
                      FontFeature.tabularFigures(),
                    ],
                  ),
                ),
              ],
            ),
          ),
          if (errorText != null && errorText!.isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              errorText!,
              key: const ValueKey<String>('display-error'),
              textAlign: TextAlign.right,
              // 校验文案最长是「转入账户不能与转出账户相同」，320 宽的屏上
              // 正好卡在临界点：给两行余量，再多就省略，别让键盘被顶出去。
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.error),
            ),
          ],
        ],
      ),
    );
  }
}

/// 显示屏用到的常量文本，抽出来便于测试断言。
class AmountDisplayText {
  const AmountDisplayText._();

  /// 空态展示的 0。
  static const String zero = '0';
}
