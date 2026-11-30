import 'dart:convert';

import '../../../core/money.dart';
import '../../transactions/data/models/transaction_model.dart';

/// 日志文案构建。
///
/// 单独一个类而不是散在各个 DAO 里：同一件事（比如「删了一笔支出」）
/// 在单笔删除和批量删除两处的措辞必须一致，散开写就会出现
/// 「删掉了」和「已删除 1 笔」两种口吻，翻日志的人得猜是不是两回事。
///
/// 本类**不碰数据库**：分类名/账户名由调用方查好后传进来，
/// 这样全部文案分支都能在纯单元测试里穷举。
class OperationLogText {
  const OperationLogText._();

  /// 转账的两个账户名之间用什么连接。
  static const String _arrow = ' → ';

  /// 一句话描述一笔流水的「是什么」，不含动作。
  ///
  /// 例：餐饮 · 微信钱包 · 早餐 豆浆油条
  static String describeTransaction(
    TransactionModel transaction, {
    String? categoryName,
    String? accountName,
    String? targetAccountName,
  }) {
    final List<String> parts = <String>[];
    if (transaction.isTransfer) {
      parts.add('转账');
      final String from = accountName ?? '未知账户';
      final String to = targetAccountName ?? '未知账户';
      parts.add(from + _arrow + to);
    } else {
      if (categoryName != null && categoryName.isNotEmpty) {
        parts.add(categoryName);
      }
      if (accountName != null && accountName.isNotEmpty) {
        parts.add(accountName);
      }
    }
    final String? note = transaction.note;
    if (note != null && note.trim().isNotEmpty) {
      final String trimmed = note.trim();
      parts.add(trimmed.length > 20 ? trimmed.substring(0, 20) + '…' : trimmed);
    }
    return parts.isEmpty ? '未分类流水' : parts.join(' · ');
  }

  /// 单笔新增。
  static String created(TransactionModel transaction, String described) {
    return '记了一笔' +
        _typeWord(transaction) +
        ' ￥' +
        Money.formatCents(transaction.amountCents) +
        ' · ' +
        described;
  }

  /// 单笔修改。金额变了就把前后都写出来，没变只写「改了内容」。
  static String updated(
    TransactionModel before,
    TransactionModel after,
    String described,
  ) {
    if (before.amountCents != after.amountCents || before.type != after.type) {
      return '改了一笔' +
          _typeWord(after) +
          '：￥' +
          Money.formatCents(before.amountCents) +
          ' → ￥' +
          Money.formatCents(after.amountCents) +
          ' · ' +
          described;
    }
    return '改了一笔' +
        _typeWord(after) +
        ' ￥' +
        Money.formatCents(after.amountCents) +
        ' 的内容 · ' +
        described;
  }

  /// 单笔删除。
  static String deleted(TransactionModel transaction, String described) {
    return '删了一笔' +
        _typeWord(transaction) +
        ' ￥' +
        Money.formatCents(transaction.amountCents) +
        ' · ' +
        described;
  }

  /// 批量删除。
  static String batchDeleted(int count, int totalCents) {
    return '批量删了 ' +
        count.toString() +
        ' 笔，合计 ￥' +
        Money.formatCents(totalCents);
  }

  /// 批量修改。what 是「归属」「账户」「分类」这类被改的字段名。
  static String batchUpdated(int count, String what) {
    return '批量改了 ' + count.toString() + ' 笔的' + what;
  }

  /// 手动平账。
  static String reconciled({
    required String accountName,
    required int beforeCents,
    required int afterCents,
  }) {
    return '平账 · ' +
        accountName +
        '：￥' +
        Money.formatCents(beforeCents) +
        ' → ￥' +
        Money.formatCents(afterCents);
  }

  /// 预算变更。scope 是「本月总额度」或某个分类名。
  static String budgetChanged({
    required String month,
    required String scope,
    required int limitCents,
  }) {
    if (limitCents <= 0) {
      return '取消了 ' + month + ' 的' + scope;
    }
    return '设了 ' + month + ' 的' + scope + ' ￥' + Money.formatCents(limitCents);
  }

  /// 快照回滚。
  static String restored(String label, int recordCount) {
    return '回滚到快照「' + label + '」，覆盖 ' + recordCount.toString() + ' 条记录';
  }

  /// CSV 导入。一次导入只写这一条，而不是每笔流水一条。
  ///
  /// 【为什么不逐笔写】导入 500 笔会写下 500 条「记了一笔」，把日志页
  /// 半年份的内容一次冲掉（prune 只留 2000 条）。用户翻日志是想知道
  /// 「什么时候发生了什么」，而「导入 500 笔」就是那件事。
  static String imported({
    required int count,
    required int expenseCents,
    required int incomeCents,
    required int createdCategories,
    required int failed,
  }) {
    final List<String> parts = <String>['导入了 ' + count.toString() + ' 笔'];
    if (expenseCents > 0) {
      parts.add('支出 ￥' + Money.formatCents(expenseCents));
    }
    if (incomeCents > 0) {
      parts.add('收入 ￥' + Money.formatCents(incomeCents));
    }
    if (createdCategories > 0) {
      parts.add('新建 ' + createdCategories.toString() + ' 个分类');
    }
    if (failed > 0) {
      parts.add(failed.toString() + ' 行没进来');
    }
    return parts.join(' · ');
  }

  /// 载入示例账本（V14 / P2-3）。
  ///
  /// 和 [imported] 同款：一次载入只写这一条，而不是每笔流水一条。
  static String sampleLoaded({required int count, required int projectCount}) {
    final List<String> parts = <String>['载入了 ' + count.toString() + ' 笔示例流水'];
    if (projectCount > 0) {
      parts.add(projectCount.toString() + ' 个示例项目');
    }
    return parts.join(' · ');
  }

  /// 移除示例账本。
  static String sampleCleared(int count) {
    return '移除了 ' + count.toString() + ' 笔示例流水';
  }

  /// 账户资料变更。fields 是「名称」「图标」「类型」这类字段名。
  static String accountChanged(String name, List<String> fields) {
    if (fields.isEmpty) return '改了账户「' + name + '」';
    return '改了账户「' + name + '」的' + fields.join('、');
  }

  // ------------------------------------------------- V22 L11：基础维度

  /// 新建分类。
  static String categoryCreated(String name, String typeWord) {
    return '新建了' + typeWord + '分类「' + name + '」';
  }

  /// 改分类。fields 是「名称」「图标」这类字段名。
  static String categoryUpdated(String name, List<String> fields) {
    if (fields.isEmpty) return '改了分类「' + name + '」';
    return '改了分类「' + name + '」的' + fields.join('、');
  }

  /// 归档 / 恢复分类。
  static String categoryArchived(String name, bool archived) {
    return archived ? '归档了分类「' + name + '」' : '恢复了分类「' + name + '」';
  }

  /// 删除分类。
  static String categoryDeleted(String name) {
    return '删除了分类「' + name + '」';
  }

  /// 新建项目。
  static String projectCreated(String name) {
    return '新建了项目「' + name + '」';
  }

  /// 改项目。fields 是「名称」「预算」「目标收益」这类字段名。
  static String projectUpdated(String name, List<String> fields) {
    if (fields.isEmpty) return '改了项目「' + name + '」';
    return '改了项目「' + name + '」的' + fields.join('、');
  }

  /// 归档 / 恢复项目。
  static String projectArchived(String name, bool archived) {
    return archived ? '归档了项目「' + name + '」' : '恢复了项目「' + name + '」';
  }

  /// 项目是否计入全盘汇总。
  static String projectScopeChanged(String name, bool included) {
    return included ? '把项目「' + name + '」计入了全盘汇总' : '把项目「' + name + '」移出了全盘汇总';
  }

  /// 删除项目。
  static String projectDeleted(String name) {
    return '删除了项目「' + name + '」';
  }

  /// 标签改名。from 没有流水挂着时也照写：用户以为改了，日志要能证明没改。
  static String tagRenamed(String from, String to, int count) {
    if (count <= 0) return '改了标签「' + from + '」→「' + to + '」，没有流水挂着它';
    return '把 ' + count.toString() + ' 笔的标签「' + from + '」改成了「' + to + '」';
  }

  /// 摘标签。
  static String tagDeleted(String tag, int count) {
    if (count <= 0) return '删了标签「' + tag + '」，没有流水挂着它';
    return '从 ' + count.toString() + ' 笔上摘掉了标签「' + tag + '」';
  }

  static String _typeWord(TransactionModel transaction) {
    switch (transaction.type) {
      case TransactionType.expense:
        return '支出';
      case TransactionType.income:
        return '收入';
      case TransactionType.transfer:
        return '转账';
    }
  }

  /// detail 字段的 JSON 序列化。null 安全。
  static String? encodeDetail(Map<String, Object?>? detail) {
    if (detail == null || detail.isEmpty) return null;
    return jsonEncode(detail);
  }
}
