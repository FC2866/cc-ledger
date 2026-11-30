/// 会话里的一条消息。
///
/// 【为什么卡片状态挂在消息上而不是卡片自己的 State 里】历史消息会滚动出屏
/// 再滚回来，列表复用会重建 Widget；如果「已入账」这个状态存在 State 里，
/// 滚一圈回来卡片就复活成可再点一次的样子 —— 那一按就是重复记账。
/// 状态必须住在消息对象里，跟着数据走。
library;

import 'cleaning_candidate.dart';
import 'insight_card_data.dart';
import 'parsed_intent.dart';
import 'transfer_draft.dart';
import 'tx_draft_item.dart';

/// 卡片的动作状态机。
///
/// pending → submitting → committed / (回 pending)
/// committed → undone（撤销成功）
/// 任何态 → dismissed（用户划掉）
enum CardActionStatus {
  pending,
  submitting,
  committed,
  undone,
  dismissed,
}

/// 卡片要显示什么。
enum AssistantCardKind {
  /// 分流确认卡：一张卡里 N 条记账草稿。
  txDraft,

  /// 转账流向卡。
  transfer,

  /// 查账结果卡。
  queryResult,

  /// 整理账单：逐条勾选的清洗卡（二期）。
  cleaning,

  /// 预算水位卡（二期）。
  budgetPace,

  /// 分类占比微图卡（二期）。
  share,

  /// 环比对比微图卡（二期）。
  compare,
}

/// 一条消息。
class AssistantMessage {
  const AssistantMessage({
    required this.id,
    required this.isUser,
    required this.text,
    required this.createdAtMs,
    this.cardKind,
    this.drafts = const <TxDraftItem>[],
    this.transfer,
    this.query,
    this.cleaning,
    this.budgetPace,
    this.share,
    this.compare,
    this.cleaningSelection = const <String>{},
    this.categoryFixes = const <String, String>{},
    this.cardStatus = CardActionStatus.pending,
    this.cardNote,
    this.committedIds = const <String>[],
    this.source = ParseSource.localRule,
  });

  final String id;

  /// true = 用户说的，false = 助手说的。
  final bool isUser;

  /// 正文。用户消息就是原话；助手消息是那句引导 / 说明。
  final String text;

  final int createdAtMs;

  final AssistantCardKind? cardKind;

  /// 记账草稿（多点记账，一张卡里可以有多条）。
  final List<TxDraftItem> drafts;

  final TransferDraft? transfer;

  /// 查账结果。
  final QuerySummary? query;

  /// 整理候选。
  final CleaningScanResult? cleaning;

  /// 预算水位。
  final BudgetPaceData? budgetPace;

  /// 分类占比。
  final ShareCardData? share;

  /// 环比对比。
  final CompareCardData? compare;

  /// 清洗卡里被勾中的流水 id。
  ///
  /// 【为什么勾选状态也在消息里】和卡片状态同一个理由：列表复用会重建
  /// Widget，勾选一旦放 State 就会在滚动后集体丢失，用户以为选好了点确定，
  /// 结果一条都没改。
  final Set<String> cleaningSelection;

  /// 清洗卡里给某条流水补的分类（transactionId → categoryId）。
  final Map<String, String> categoryFixes;

  /// 卡片当前处于哪一个动作态。
  final CardActionStatus cardStatus;

  /// 卡片底部的一行状态说明（「已入账 3 笔」「已撤销」）。
  final String? cardNote;

  /// 已落库的流水 id —— 撤销时按这个逐个删。
  final List<String> committedIds;

  final ParseSource source;

  bool get hasCard => cardKind != null;

  /// 这张卡还能不能点「确认」。已提交 / 已撤销 / 已关闭都不能。
  bool get isActionable => cardStatus == CardActionStatus.pending;

  AssistantMessage copyWith({
    String? text,
    List<TxDraftItem>? drafts,
    TransferDraft? transfer,
    QuerySummary? query,
    CleaningScanResult? cleaning,
    BudgetPaceData? budgetPace,
    ShareCardData? share,
    CompareCardData? compare,
    Set<String>? cleaningSelection,
    Map<String, String>? categoryFixes,
    CardActionStatus? cardStatus,
    String? cardNote,
    List<String>? committedIds,
  }) {
    return AssistantMessage(
      id: id,
      isUser: isUser,
      text: text ?? this.text,
      createdAtMs: createdAtMs,
      cardKind: cardKind,
      drafts: drafts ?? this.drafts,
      transfer: transfer ?? this.transfer,
      query: query ?? this.query,
      cleaning: cleaning ?? this.cleaning,
      budgetPace: budgetPace ?? this.budgetPace,
      share: share ?? this.share,
      compare: compare ?? this.compare,
      cleaningSelection: cleaningSelection ?? this.cleaningSelection,
      categoryFixes: categoryFixes ?? this.categoryFixes,
      cardStatus: cardStatus ?? this.cardStatus,
      cardNote: cardNote ?? this.cardNote,
      committedIds: committedIds ?? this.committedIds,
      source: source,
    );
  }
}

/// 查账 / 统计结果。
///
/// 全部金额是 int 分，全部笔数是 int。UI 只负责排版，不做任何再计算 ——
/// 页面上出现的每个数字都必须能在这里找到来源，否则就是两套口径。
class QuerySummary {
  const QuerySummary({
    required this.title,
    required this.count,
    required this.expenseCents,
    required this.incomeCents,
    this.topCategories = const <QueryTopCategory>[],
    this.sample = const <QuerySampleRow>[],
    this.rangeLabel,
  });

  /// 一句话说清「查的是什么」：'本月餐饮' / '10 月全部支出'。
  final String title;

  final int count;
  final int expenseCents;
  final int incomeCents;

  /// 前几类占额（最多 3 条）。
  final List<QueryTopCategory> topCategories;

  /// 前几笔明细摘要（最多 5 条）。
  final List<QuerySampleRow> sample;

  /// 时间范围的人话（'2026年11月' / '10月1日 - 10月31日'），可空。
  final String? rangeLabel;

  int get netCents => incomeCents - expenseCents;
}

class QueryTopCategory {
  const QueryTopCategory({
    required this.name,
    required this.cents,
    required this.count,
    this.icon,
  });

  final String name;
  final int cents;
  final int count;
  final String? icon;
}

class QuerySampleRow {
  const QuerySampleRow({
    required this.id,
    required this.title,
    required this.cents,
    required this.isExpense,
    required this.occurredAtMs,
  });

  final String id;
  final String title;
  final int cents;
  final bool isExpense;
  final int occurredAtMs;
}
