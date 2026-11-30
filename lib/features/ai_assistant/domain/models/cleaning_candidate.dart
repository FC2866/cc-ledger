/// 一条「疑似需要整理」的候选。
///
/// 一期只做扫描与展示，勾选后落到 [CardActionStatus] 的提交链路要到二期。
/// 但模型先立在这里：扫描器与卡片的契约一旦定下来，二期只补动作不补字段。
library;

import 'parsed_intent.dart';

enum CleaningReason {
  /// 同一天、同金额、同方向 —— 大概率是重复录入或导入重复。
  suspectedDuplicate,

  /// 没有分类。
  missingCategory,

  /// 没有备注且金额不小。
  missingNote,
}

/// 一条候选。
class CleaningCandidate {
  const CleaningCandidate({
    required this.transactionId,
    required this.reason,
    required this.occurredAtMs,
    required this.amountCents,
    required this.isExpense,
    this.categoryName,
    this.note = '',
    this.hint,
    this.duplicateOfId,
  });

  final String transactionId;
  final CleaningReason reason;
  final int occurredAtMs;
  final int amountCents;
  final bool isExpense;
  final String? categoryName;
  final String note;

  /// 为什么被挑出来（给用户看的一句话）。
  final String? hint;

  /// 疑似重复时，指向另一笔的 id。
  final String? duplicateOfId;

  /// 默认是否勾选。
  ///
  /// 【只有重复项默认不勾】删除是不可逆的，误删一笔比漏删一笔贵得多；
  /// 而「补分类」这类修正默认勾上更省事。所以判断放在这里，而不是让
  /// 每个调用点各写一遍。
  bool get defaultSelected => reason != CleaningReason.suspectedDuplicate;
}

/// 扫描结果。
class CleaningScanResult {
  const CleaningScanResult({
    required this.candidates,
    required this.scannedCount,
  });

  final List<CleaningCandidate> candidates;

  /// 扫了多少笔（用来写「翻了 328 笔，找出 6 条」）。
  final int scannedCount;

  bool get isEmpty => candidates.isEmpty;

  /// 按原因分组计数，卡片的标题行要用。
  Map<CleaningReason, int> get countByReason {
    final Map<CleaningReason, int> result = <CleaningReason, int>{};
    for (final CleaningCandidate c in candidates) {
      result[c.reason] = (result[c.reason] ?? 0) + 1;
    }
    return result;
  }

  /// 可信度标签：一期这些都只是建议，不存在「高可信自动改」。
  ConfidenceLevel get confidence => ConfidenceLevel.medium;
}
