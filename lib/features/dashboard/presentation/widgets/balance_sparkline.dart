import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';

/// 资产结余旁的迷你走势（D5）。
///
/// **为什么是 56×18 的线而不是一张图**：摘要卡的主角是那个数字。
/// 走势在这里只回答一个问题 ——「这个月是不是反常」——
/// 所以它必须是余光能看到、但抢不走注意力的东西。
/// 想看细节的人点一下就去复盘页，那里有正经的图表。
///
/// 刻意不画坐标、不画网格、不填充：任何一条辅助线都会让这块
/// 56px 的区域看起来像「一张缩小的图表」，而不是「一个提示」。
class BalanceSparkline extends StatelessWidget {
  const BalanceSparkline({
    super.key,
    required this.values,
    this.width = 56,
    this.height = 18,
    this.onTap,
  });

  /// 从旧到新的净额（分）。少于两个点画平线 —— 一个点连不成走势。
  final List<int> values;

  final double width;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // 走势线的颜色跟「最近一个月是正是负」走：
    // 一条永远蓝色的线在这里不表达任何东西，而结余是正是负是用户第一关心的。
    final int last = values.isEmpty ? 0 : values.last;
    final Color line =
        last < 0 ? scheme.error : AppTheme.incomeColor(theme.brightness);

    final Widget chart = SizedBox(
      width: width,
      height: height,
      child: CustomPaint(
        key: const ValueKey<String>('summary-sparkline'),
        painter: _SparklinePainter(
          values: values,
          color: line.withValues(alpha: 0.85),
          dotColor: line,
        ),
      ),
    );

    if (onTap == null) return chart;

    // 点击区比线本身宽一圈：18px 高的线横向手指容易按偏。
    //
    // 【垂直内边距只给 3】走势和 28px 的结余数字同处一行，行高由两者高的那个决定。
    // 给到 8 会让这行从 28 变成 34，摘要卡整体高 6px，320×480 的首页直接溢出
    // （profile_drawer_test 的窄屏用例就是这么炸的）。
    // 3 + 18 + 3 = 24 < 28，行高仍由数字决定，走势只是贴着它。
    // 【指路箭头（V14 / P1-2）】这条线一直可点，但长得和旁边的数字一样安静，
    // 没有任何「这里能进去」的暗示。加一个 12px 的淡箭头，代价是 12 像素宽，
    // 收益是用户知道「点一下能看正经图表」—— 复盘页那五段才有完整解释。
    //
    // 颜色用 onSurfaceVariant α0.5：它是指示不是内容，压过数字就本末倒置了。
    return InkWell(
      key: const ValueKey<String>('summary-sparkline-tap'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            chart,
            Icon(
              Icons.chevron_right_rounded,
              size: 12,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter({
    required this.values,
    required this.color,
    required this.dotColor,
  });

  final List<int> values;
  final Color color;
  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;

    final Paint line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (values.length < 2) {
      // 只有一个点（或一个都没有）：画一条居中的短横线。
      // 空着会让人以为组件坏了，画成「从 0 到 0 的走势」又是撒谎。
      final double y = size.height / 2;
      canvas.drawLine(
        Offset(1, y),
        Offset(size.width - 1, y),
        line..color = color.withValues(alpha: 0.35),
      );
      return;
    }

    int min = values.first;
    int max = values.first;
    for (final int v in values) {
      if (v < min) min = v;
      if (v > max) max = v;
    }
    // 全平的时候 max == min，除以 0 会得到 NaN 并把整条线画没。
    // 抬成 1 分的跨度，线就落在中间那条直线上。
    final int span = max - min == 0 ? 1 : max - min;
    // 上下各留 2px：末点的圆点是 3px 半径，贴边会被裁掉一半。
    const double inset = 2;
    final double usable = size.height - inset * 2;
    final double step = (size.width - 2) / (values.length - 1);

    final Path path = Path();
    Offset lastPoint = Offset.zero;
    for (var i = 0; i < values.length; i++) {
      final double x = 1 + step * i;
      final double y = inset + usable * (1 - (values[i] - min) / span);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
      lastPoint = Offset(x, y);
    }
    canvas.drawPath(path, line);

    // 末点加一个实心圆：它标记「这是当前这个月」，
    // 也让一条 6 段的折线有个收尾，不至于看着像被截断。
    canvas.drawCircle(lastPoint, 2, Paint()..color = dotColor);
  }

  @override
  bool shouldRepaint(_SparklinePainter old) {
    if (old.color != color || old.dotColor != dotColor) return true;
    if (old.values.length != values.length) return true;
    for (var i = 0; i < values.length; i++) {
      if (old.values[i] != values[i]) return true;
    }
    return false;
  }
}
