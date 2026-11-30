/// 趋势图的画法。
///
/// 【为什么放在 domain 而不是跟着 TrendChart 走】provider 要存它、复盘页要
/// 读它 —— 让 provider 去 import 一个 presentation/widgets 下的文件，
/// 依赖方向就反了（域层反过来依赖界面层）。挪到这里，界面和 provider
/// 都只依赖域层。
enum AnalyticsChartStyle {
  bar('bar', '柱', '柱状图'),
  line('line', '线', '折线图');

  const AnalyticsChartStyle(this.value, this.label, this.semanticLabel);

  /// 给 ValueKey 与持久化用的稳定字符串。
  final String value;

  /// 胶囊上的字。
  final String label;

  /// 无障碍朗读用的完整名称（「柱」「线」单独念出来没有意义）。
  final String semanticLabel;

  static AnalyticsChartStyle fromValue(String? raw) {
    for (final AnalyticsChartStyle style in AnalyticsChartStyle.values) {
      if (style.value == raw) return style;
    }
    return AnalyticsChartStyle.bar;
  }
}
