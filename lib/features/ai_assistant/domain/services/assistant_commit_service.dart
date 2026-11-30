/// 落库与撤销。
///
/// 【为什么单独成类】卡片点「确定」到真写库之间只允许有一次入口，
/// 这样「防重复提交」才有地方落锁：controller 拿到 committed 结果就把
/// 卡状态切成 committed，同一个 draftId 再点也进不来。如果这段逻辑
/// 散在 Widget 里，列表回滚复用后又会冒出一个可点的按钮 —— 用户点两次，
/// 账上就多一笔，这种 bug 在记账 App 里是致命的。
library;

import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/data/transaction_dao.dart';
import '../models/cleaning_candidate.dart';
import '../models/transfer_draft.dart';
import '../models/tx_draft_item.dart';

/// 整理卡应用结果。
class CleaningApplyResult {
  const CleaningApplyResult({
    this.changedIds = const <String>{},
    this.removedIds = const <String>{},
    this.failedIds = const <String>{},
    this.error,
  });

  /// 补了分类的流水 id。
  final Set<String> changedIds;

  /// 删掉的重复项 id。
  final Set<String> removedIds;

  final Set<String> failedIds;
  final String? error;

  bool get isEmpty =>
      changedIds.isEmpty && removedIds.isEmpty && failedIds.isEmpty;

  int get doneCount => changedIds.length + removedIds.length;
}

/// 一次落库的结果：写成了哪些 id、失败的原因。
class CommitResult {
  const CommitResult({
    required this.committedIds,
    this.failedDraftIds = const <String>{},
    this.error,
  });

  final List<String> committedIds;
  final Set<String> failedDraftIds;
  final String? error;

  bool get hasError => error != null;
  bool get isPartial => committedIds.isNotEmpty && failedDraftIds.isNotEmpty;
}

class AssistantCommitService {
  AssistantCommitService({required TransactionDao transactions})
      : _transactions = transactions;

  final TransactionDao _transactions;

  /// 逐笔落库。
  ///
  /// 【为什么逐笔而不是整批事务】DAO 的 insertTransaction 每笔自带
  /// transaction + 余额更新，是一笔原子动作。把 5 笔包成一个大事务看似
  /// 更「一致」，但那样一笔失败就全回滚，用户 5 条里 4 条都对、只有一条
  /// 分类被归档了，却得全部重来。逐笔失败只跳过那一笔，其余照落，
  /// 再把失败的原因回填到卡片上 —— 记账这种场景，能记的先进去更重要。
  Future<CommitResult> commitDrafts(List<TxDraftItem> drafts) async {
    final List<String> ids = <String>[];
    final Set<String> failed = <String>{};
    String? firstError;
    for (final TxDraftItem draft in drafts) {
      if (!draft.isReady) {
        failed.add(draft.draftId);
        firstError ??= '有一笔信息不全，没能记账';
        continue;
      }
      try {
        final TransactionModel saved = await _transactions.insertTransaction(
          TransactionModel.createFromCents(
            amountCents: draft.amountCents,
            type: draft.isExpense
                ? TransactionType.expense
                : TransactionType.income,
            categoryId: draft.categoryId,
            accountId: draft.accountId,
            projectId: draft.projectId,
            date: draft.occurredAtMs,
            note: draft.note.isEmpty ? null : draft.note,
            sourceType: TransactionSource.aiVoice,
          ),
        );
        ids.add(saved.id);
      } catch (error) {
        failed.add(draft.draftId);
        firstError ??= '记账失败：' + error.toString();
      }
    }
    return CommitResult(
      committedIds: ids,
      failedDraftIds: failed,
      error: firstError,
    );
  }

  /// 转账落库：一笔 transfer 同时扣源账户、加目标账户。
  ///
  /// 金额恒正，方向由 type + targetAccountId 表达；_applyBalance 靠
  /// 这两个字段判断该从哪扣、往哪加，所以 targetAccountId 为空会被
  /// DAO 的 _validate 直接挡掉。
  Future<CommitResult> commitTransfer(TransferDraft draft) async {
    if (!draft.isReady) {
      return CommitResult(
        committedIds: const <String>[],
        failedDraftIds: <String>{draft.draftId},
        error: draft.missingReason ?? '转账信息不全',
      );
    }
    try {
      final TransactionModel saved = await _transactions.insertTransaction(
        TransactionModel.createFromCents(
          amountCents: draft.amountCents,
          type: TransactionType.transfer,
          accountId: draft.fromAccountId,
          targetAccountId: draft.toAccountId,
          date: draft.occurredAtMs,
          note: draft.note.isEmpty ? null : draft.note,
          sourceType: TransactionSource.aiVoice,
        ),
      );
      return CommitResult(committedIds: <String>[saved.id]);
    } catch (error) {
      return CommitResult(
        committedIds: const <String>[],
        failedDraftIds: <String>{draft.draftId},
        error: '转账失败：' + error.toString(),
      );
    }
  }

  /// 撤销：删掉刚才写进去的那几笔。
  ///
  /// deleteTransaction 会冲正余额并写操作日志，所以撤销之后账户余额
  /// 是干净的，不需要额外补偿。
  Future<int> undo(List<String> committedIds) async {
    int done = 0;
    for (final String id in committedIds) {
      try {
        await _transactions.deleteTransaction(id);
        done++;
      } catch (_) {
        // 单笔失败不阻断其余，用户可以再从流水页手动删。
      }
    }
    return done;
  }

  /// 整理卡「应用选中项」。
  ///
  /// 【为什么按 reason 分流】三类候选的动作完全不同：
  /// - 缺分类 / 缺备注 → 改这一行（补分类走 updateTransaction，备注为空
  ///   就不动，因为机器人替用户编备注等于伪造）；
  /// - 疑似重复 → 删掉这条（deleteTransaction 自带余额冲正与操作日志，
  ///   不需要额外补偿）。
  ///
  /// 【为什么逐条而不是批量】和 commitDrafts 同一个理由：批量里一条失败
  /// 就全回滚，用户得重新勾一遍。逐条失败只跳过那一条，把失败的 id 回填。
  ///
  /// 【分类从哪来】categoryFix 由卡片里用户选，没有就不改分类 —— 这条路径
  /// 绝不「猜一个最像的分类」，补错的分类比未分类更难被发现。
  Future<CleaningApplyResult> applyCleaning(
    List<CleaningCandidate> picked, {
    required Map<String, String> categoryFix,
  }) async {
    final Set<String> changed = <String>{};
    final Set<String> removed = <String>{};
    final Set<String> failed = <String>{};
    String? firstError;

    for (final CleaningCandidate c in picked) {
      try {
        if (c.reason == CleaningReason.suspectedDuplicate) {
          await _transactions.deleteTransaction(c.transactionId);
          removed.add(c.transactionId);
          continue;
        }
        final TransactionModel? original =
            await _transactions.getById(c.transactionId);
        if (original == null) {
          failed.add(c.transactionId);
          continue;
        }
        final String? fix = categoryFix[c.transactionId];
        if (fix == null || fix.isEmpty) {
          // 没选分类的那条什么都不改 —— 缺备注这一类本来就没有「补」的
          // 自动动作，备注是只有用户自己知道的事。
          failed.add(c.transactionId);
          firstError ??= '有几条没选分类，先选一下';
          continue;
        }
        await _transactions.updateTransaction(
          original.copyWith(categoryId: fix),
        );
        changed.add(c.transactionId);
      } catch (error) {
        failed.add(c.transactionId);
        firstError ??= '整理失败：' + error.toString();
      }
    }

    return CleaningApplyResult(
      changedIds: changed,
      removedIds: removed,
      failedIds: failed,
      error: firstError,
    );
  }

  /// 给清洗卡用：把一条流水的分类补上。
  ///
  /// 【为什么不走 updateTransaction】那要先把整行读出来、改、再写回，
  /// 而这里只需要改分类一个字段。但 DAO 没有 patch 接口，所以读原行
  /// 再 copyWith 是最小改动路径 —— 注意必须保留原 date 与 createdAt，
  /// 否则这笔账在流水里的位置会跳到最前面。
  Future<bool> setCategoryOf({
    required String transactionId,
    required String categoryId,
    required TransactionModel original,
  }) async {
    try {
      await _transactions.updateTransaction(
        original.copyWith(categoryId: categoryId),
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
