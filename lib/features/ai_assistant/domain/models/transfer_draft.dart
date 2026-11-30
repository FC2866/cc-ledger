/// 转账草稿：源账户 → 目标账户，中间一个金额。
///
/// 【为什么单独一个类型而不是复用 TxDraftItem】转账在账本里是一笔
/// type=transfer 的流水，但它的两个账户地位不对称（源减、目标加），
/// 而且「还信用卡」这种场景用户根本不会说「转出」，可能只说「还了花呗 800」。
/// 把源/目标拆成两个独立槽位，解析层才能分开填、卡片才能分开改。
library;

import 'parsed_intent.dart';

class TransferDraft {
  const TransferDraft({
    required this.draftId,
    required this.amountCents,
    this.fromAccountId,
    this.fromAccountName,
    this.toAccountId,
    this.toAccountName,
    required this.occurredAtMs,
    this.note = '',
    this.confidence = ConfidenceLevel.medium,
    this.hintMessage,
  });

  final String draftId;

  /// 金额（分）。> 0 才可落库。
  final int amountCents;

  final String? fromAccountId;
  final String? fromAccountName;
  final String? toAccountId;
  final String? toAccountName;

  final int occurredAtMs;

  final String note;

  final ConfidenceLevel confidence;
  final String? hintMessage;

  bool get isReady =>
      amountCents > 0 &&
      fromAccountId != null &&
      fromAccountId!.isNotEmpty &&
      toAccountId != null &&
      toAccountId!.isNotEmpty &&
      fromAccountId != toAccountId;

  String? get missingReason {
    if (amountCents <= 0) return '还差金额';
    if (fromAccountId == null || fromAccountId!.isEmpty) return '还差转出账户';
    if (toAccountId == null || toAccountId!.isEmpty) return '还差转入账户';
    if (fromAccountId == toAccountId) return '转出和转入是同一个账户';
    return null;
  }

  TransferDraft copyWith({
    int? amountCents,
    String? fromAccountId,
    String? fromAccountName,
    String? toAccountId,
    String? toAccountName,
    int? occurredAtMs,
    String? note,
    ConfidenceLevel? confidence,
    String? hintMessage,
  }) {
    return TransferDraft(
      draftId: draftId,
      amountCents: amountCents ?? this.amountCents,
      fromAccountId: fromAccountId ?? this.fromAccountId,
      fromAccountName: fromAccountName ?? this.fromAccountName,
      toAccountId: toAccountId ?? this.toAccountId,
      toAccountName: toAccountName ?? this.toAccountName,
      occurredAtMs: occurredAtMs ?? this.occurredAtMs,
      note: note ?? this.note,
      confidence: confidence ?? this.confidence,
      hintMessage: hintMessage ?? this.hintMessage,
    );
  }
}
