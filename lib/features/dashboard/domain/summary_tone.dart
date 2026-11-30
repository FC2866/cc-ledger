/// 概览卡底色的「情绪档」（V22 / L17）。
///
/// 【为什么要分档】改之前首页那张卡和账户卡、项目卡用同一个
/// `panelDecoration(topSheen: true)` —— 一屏最重的一块和普通列表卡长得
/// 一样只是高一点，读者得先读字才知道「现在要紧吗」。颜色是比字号更快
/// 的一层信号：一眼看过去，卡是绿的还是橙的，比「￥-1,240.00」先到。
///
/// 【为什么不给每张卡都配色】配色一旦到处都是就不再有信息量。只有这张卡
/// 回答「我现在手头紧不紧」，它值得一层色。其余卡片保持中性。
///
/// 【为什么是四档而不是连续插值】连续渐变会让「这个月比上个月红一点」变
/// 成一个真问题，而它并不重要 —— 用户要的是「没事 / 注意 / 见底」三个
/// 判断。四档（neutral 只在数据没到时出现）足够表达，也足够好测。
enum SummaryTone {
  /// 数据还没到。不表态，用中性底 —— 先画橙再跳绿，读者会以为刚出事。
  neutral,

  /// 手上还有钱，且这个月花的远少于余额。
  positive,

  /// 余额还是正的，但已经薄到「再花一个月就归零」。
  tight,

  /// 余额为负（信用卡欠款超过现金）。
  negative,
}

/// 判定依据：余额 + 本月支出。
///
/// 【为什么用「余额 / 本月支出」而不是「余额 / 月均支出」】月均要么得翻
/// 半年流水（多两次 IO），要么得自己缓存一份，而它回答的问题其实更远：
/// 用户此刻问的是「照这个月这么花，我还能撑几天」。本月支出就在手上，
/// 且它天然随季节变化 —— 过年那个月支出高，判据自动变敏感，这是对的。
///
/// 阈值 1.5 倍：余额不足本月支出的 1.5 倍就算「薄」。取 1 会让月末那几天
/// 天天跳红；取 3 又太钝 —— 余额只够花一个月的人不会觉得自己还行。
SummaryTone summaryToneOf({
  required int? balanceCents,
  required int expenseCents,
}) {
  if (balanceCents == null) return SummaryTone.neutral;
  if (balanceCents < 0) return SummaryTone.negative;
  // 支出为 0 时不判「薄」：没花过钱的月份，余额再小也说明不了什么，
  // 而「本月支出 0」本身通常意味着这个月才刚开始。
  if (expenseCents <= 0) return SummaryTone.positive;
  if (balanceCents * 2 < expenseCents * 3) return SummaryTone.tight;
  return SummaryTone.positive;
}
