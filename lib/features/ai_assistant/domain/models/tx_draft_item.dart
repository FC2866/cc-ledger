/// 一张「待确认的记账草稿」。
///
/// 【它为什么不是 TransactionModel】草稿是「还没发生的事」：金额可能没认准、
/// 分类可能没匹配上、用户可能整条划掉。用 TransactionModel 承载就成了「一笔
/// 未校验的账」，一旦某处顺手把它塞进 DAO 就真写进去了。这里刻意做成另一个
/// 类型，从结构上断掉那条捷径 —— 要落库必须先经
/// `AssistantCommitService` 逐条校验再转成 TransactionModel。
library;

import 'parsed_intent.dart';

class TxDraftItem {
  const TxDraftItem({
    required this.draftId,
    required this.amountCents,
    required this.isExpense,
    this.categoryId,
    this.categoryName,
    this.accountId,
    this.accountName,
    this.projectId,
    required this.occurredAtMs,
    this.note = '',
    this.confidence = ConfidenceLevel.medium,
    this.hintMessage,
  });

  /// 单条草稿的稳定 id（UUID）。卡片的 key 与「哪一条被用户改过」都靠它。
  final String draftId;

  /// 金额（分）。**> 0 才允许落库**，等于 0 或负数在这里是非法状态。
  final int amountCents;

  final bool isExpense;

  final String? categoryId;
  final String? categoryName;
  final String? accountId;
  final String? accountName;
  final String? projectId;

  /// 记账时间（毫秒时间戳）。
  final int occurredAtMs;

  final String note;

  final ConfidenceLevel confidence;

  /// 卡片上那行黄色小字：为什么不够确定、需要用户补什么。
  final String? hintMessage;

  /// 能不能直接落库：金额必须为正、分类必须有着落。
  ///
  /// 【为什么分类也算硬条件】没有分类的流水在账本里是一条灰色「未分类」，
  /// 用户过两个月翻账根本想不起这笔是什么。宁可在这里卡一下让他点一个，
  /// 也不要事后靠翻备注去猜。
  bool get isReady =>
      amountCents > 0 && categoryId != null && categoryId!.isNotEmpty;

  /// 缺什么。给卡片底部的说明用，返回 null 表示齐全。
  String? get missingReason {
    if (amountCents <= 0) return '还差金额';
    if (categoryId == null || categoryId!.isEmpty) return '还差分类';
    return null;
  }

  TxDraftItem copyWith({
    int? amountCents,
    bool? isExpense,
    String? categoryId,
    String? categoryName,
    String? accountId,
    String? accountName,
    String? projectId,
    int? occurredAtMs,
    String? note,
    ConfidenceLevel? confidence,
    String? hintMessage,
  }) {
    return TxDraftItem(
      draftId: draftId,
      amountCents: amountCents ?? this.amountCents,
      isExpense: isExpense ?? this.isExpense,
      categoryId: categoryId ?? this.categoryId,
      categoryName: categoryName ?? this.categoryName,
      accountId: accountId ?? this.accountId,
      accountName: accountName ?? this.accountName,
      projectId: projectId ?? this.projectId,
      occurredAtMs: occurredAtMs ?? this.occurredAtMs,
      note: note ?? this.note,
      confidence: confidence ?? this.confidence,
      hintMessage: hintMessage ?? this.hintMessage,
    );
  }
}
