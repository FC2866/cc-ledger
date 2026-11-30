/// 四个固定用途的 AI 分析任务（V32）。
///
/// 【为什么是枚举而不是自由 prompt】「聊天不调用 key」是硬约束。自由问答的
/// 输入空间无限，你永远不知道下一次会问出什么；这四个任务的输入是有限且
/// 已知的，每一个都能穷举测试、每一个的上行数据都能逐字段审。
///
/// 【为什么要 label 和 hint】label 是按钮上的字（要短），hint 是按钮旁边
/// 那行小字（说清楚这次会发什么出去）。用户点之前就该知道要发什么。
enum AiTask {
  /// 常驻聊聊页顶部。把本月的结构说成人话。
  analyzeBill(
    id: 'analyzeBill',
    label: '分析账单',
    hint: '只发本月的分类小计与总额',
  ),

  /// 聊聊页快捷区。哪几笔该合并、哪几笔该补分类。
  findIssues(
    id: 'findIssues',
    label: '找问题',
    hint: '只发疑似重复与缺分类的条数',
  ),

  /// 分析卡底部「再往下」。
  saveTips(
    id: 'saveTips',
    label: '怎么省',
    hint: '只发分类小计与上月同期',
  ),

  /// 复盘页 · 总览段。
  trend(
    id: 'trend',
    label: '看趋势',
    hint: '只发近六个月总额',
  );

  const AiTask({required this.id, required this.label, required this.hint});

  /// 稳定 id，用来拼测试 key（ai-action-<id>）。
  final String id;
  final String label;
  final String hint;
}
