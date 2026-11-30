import 'package:flutter/material.dart';

/// 全站统一的进度条（第二批 C4）。
///
/// 之前四处进度条各写各的：回本条 8 高、预算条 5 高、目标条 5 高、占比条 6 高，
/// 圆角 4/6 混用，底槽颜色有的取 surfaceContainerHighest 有的没取。同一个应用里
/// 四根条四种长相，用户读不出「它们是一类东西」。
///
/// 这里收成两档高度（细 6 / 粗 10），圆角一律取高度的一半（完全圆头），
/// 底槽固定 surfaceContainerHighest，高亮色由调用方按语义给。
///
/// key 通过 [barKey] 传给内部的 LinearProgressIndicator，而不是挂在
/// LedgerProgressBar 自己身上：现有测试是
/// `tester.widget<LinearProgressIndicator>(find.byKey(...))` 直接读 value，
/// key 落在包装层会让这些断言全部取不到控件。
class LedgerProgressBar extends StatelessWidget {
  const LedgerProgressBar({
    super.key,
    required this.value,
    required this.color,
    this.height = thin,
    this.trackColor,
    this.barKey,
  });

  /// 细条：排行占比、预算、目标。
  static const double thin = 6;

  /// 粗条：回本进度这类页面主指标。
  static const double thick = 10;

  /// 0..1；null 表示不确定进度（转圈动画）。
  final double? value;

  /// 高亮色，由调用方按语义给（回本绿 / 预算橙 / 分类身份色…）。
  final Color color;

  final double height;

  /// 底槽色。默认中性；排行条会传分类色浅底，让每行带身份。
  final Color? trackColor;

  /// 落在内部 LinearProgressIndicator 上的 key。
  final Key? barKey;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: LinearProgressIndicator(
        key: barKey,
        value: value,
        minHeight: height,
        backgroundColor: trackColor ?? scheme.surfaceContainerHighest,
        valueColor: AlwaysStoppedAnimation<Color>(color),
      ),
    );
  }
}
