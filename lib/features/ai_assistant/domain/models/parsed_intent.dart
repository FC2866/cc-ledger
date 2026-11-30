/// 「聊聊」的意图与槽位模型。
///
/// 【为什么要有这一层】意图解析的两条路（本地规则、可选增强模型）产出的
/// 东西必须一模一样，否则下游的卡片与落库逻辑就要分叉成两套。这里把
/// 「用户到底想干什么」收成一个强类型值，解析层只负责填字段，不负责
/// 决定要不要写库 —— 写库永远由用户点确认后另行发起。
library;

/// 这一句话想干什么。
///
/// 刻意只有七种：多一种就会有人往里塞「闲聊」，而这一页的定位是
/// 账本执行器不是陪聊框。认不出来的一律归 [generalHelp]，由本地引导
/// 接住，不外发。
enum AssistantIntentType {
  /// 记一笔支出或收入。
  recordTransaction,

  /// 账户之间搬钱 / 还信用卡。
  recordTransfer,

  /// 查账（带条件的检索与合计）。
  queryTransactions,

  /// 整理账单（疑似重复、未分类、缺备注）。
  cleanTransactions,

  /// 预算剩余与日均节奏。
  budgetPace,

  /// 消费对比 / 分类占比。
  spendingInsight,

  /// 认不出来时的本地引导。
  generalHelp,
}

/// 这个结果是哪条路解析出来的。UI 据此决定要不要标一个「本地」小标签。
enum ParseSource {
  localRule,
  enhancedModel,
}

/// 槽位可信度。
///
/// [high] 金额、方向、核心分类/账户都明确；
/// [medium] 金额对但分类或账户要用户点一下；
/// [low] 关键槽位缺失（多数是金额没认出来），卡片必须让用户补。
enum ConfidenceLevel {
  high,
  medium,
  low,
}

/// 一次解析的完整结果。
///
/// 全部金额字段是 **int 分**，时间字段是 **毫秒时间戳**。这一层不认识
/// double，也不认识 DateTime —— 值对象越纯，越能在测试里逐个字段断言。
class ParsedIntent {
  const ParsedIntent({
    required this.type,
    required this.rawText,
    this.source = ParseSource.localRule,
    this.confidence = ConfidenceLevel.low,
    this.amountCents,
    this.isExpense = true,
    this.categoryId,
    this.categoryName,
    this.accountId,
    this.accountName,
    this.occurredAtMs,
    this.note,
    this.keyword,
    this.startMs,
    this.endMs,
    this.isTransfer = false,
    this.targetAccountId,
    this.targetAccountName,
  });

  final AssistantIntentType type;

  /// 用户原话。卡片上一句「你说的：…」要用它，撤销后回填输入框也要用它。
  final String rawText;

  final ParseSource source;
  final ConfidenceLevel confidence;

  /// 金额（分）。null = 没认出来 —— 绝不用 0 顶替。
  final int? amountCents;

  /// true = 支出，false = 收入。
  final bool isExpense;

  final String? categoryId;
  final String? categoryName;
  final String? accountId;
  final String? accountName;

  /// 记账时间（毫秒）。null = 用「现在」。
  final int? occurredAtMs;

  final String? note;

  /// 查账关键词。与 [startMs] / [endMs] 一起构成检索条件。
  final String? keyword;
  final int? startMs;
  final int? endMs;

  /// 转账相关。
  final bool isTransfer;
  final String? targetAccountId;
  final String? targetAccountName;

  bool get hasAmount => amountCents != null && amountCents! > 0;

  ParsedIntent copyWith({
    AssistantIntentType? type,
    ParseSource? source,
    ConfidenceLevel? confidence,
    int? amountCents,
    bool? isExpense,
    String? categoryId,
    String? categoryName,
    String? accountId,
    String? accountName,
    int? occurredAtMs,
    String? note,
    String? keyword,
    int? startMs,
    int? endMs,
    bool? isTransfer,
    String? targetAccountId,
    String? targetAccountName,
  }) {
    return ParsedIntent(
      type: type ?? this.type,
      rawText: rawText,
      source: source ?? this.source,
      confidence: confidence ?? this.confidence,
      amountCents: amountCents ?? this.amountCents,
      isExpense: isExpense ?? this.isExpense,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      accountId: accountId ?? this.accountId,
      accountName: accountName ?? this.accountName,
      occurredAtMs: occurredAtMs ?? this.occurredAtMs,
      note: note ?? this.note,
      keyword: keyword ?? this.keyword,
      startMs: startMs ?? this.startMs,
      endMs: endMs ?? this.endMs,
      isTransfer: isTransfer ?? this.isTransfer,
      targetAccountId: targetAccountId ?? this.targetAccountId,
      targetAccountName: targetAccountName ?? this.targetAccountName,
    );
  }
}
