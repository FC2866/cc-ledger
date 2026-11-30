import 'package:flutter/foundation.dart';

import '../../analytics/domain/analytics.dart';

/// 首页摘要卡的环比（本月 vs 上月）。
///
/// 【为什么不直接在卡片里算】环比的分母是「上个月的合计」，
/// 而「上月为 0 时该显示什么」是个需要单独想清楚的问题：
/// 0 做分母没有意义，写成「+100%」是编出来的数字。所以判定逻辑
/// 收在这个纯函数里，卡片只负责画 —— 和 [Analytics.rateText] 共用
/// 同一套百分比格式，摘要卡与复盘页不会出现 +12.3% / +12% 两种写法。
@immutable
class SummaryDelta {
  const SummaryDelta(this.rate);

  /// 上月无数据时用这个，不要用 `SummaryDelta(0)` —— 持平与未知是两件事。
  static const SummaryDelta unknown = SummaryDelta(null);

  /// 变化率。null = 上月没有可比数据。
  final double? rate;

  bool get isUnknown => rate == null;

  /// 展示文案：+12.3% / -8.0% / 上月无数据。
  String get text => Analytics.rateText(rate);

  /// 1 涨 / -1 跌 / 0 持平或未知。箭头用它选方向。
  int get direction {
    final double? r = rate;
    if (r == null || r == 0) return 0;
    return r > 0 ? 1 : -1;
  }
}

/// 算两个月份的差。上月为 0 一律返回 [SummaryDelta.unknown]。
SummaryDelta summaryDelta({required int current, required int previous}) {
  if (previous == 0) return SummaryDelta.unknown;
  return SummaryDelta((current - previous) / previous);
}
