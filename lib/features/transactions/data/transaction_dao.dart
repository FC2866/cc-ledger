import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../logs/data/models/operation_log_model.dart';
import '../../logs/data/operation_log_dao.dart';
import '../../logs/data/operation_log_text.dart';
import '../domain/transaction_filter.dart';
import 'account_dao.dart';
import 'models/transaction_model.dart';

/// 账本视角。对应主文档 4.2 的三种查询模式。
enum LedgerScope {
  /// 模式 A：只看个人日常（project_id IS NULL）。
  personal,

  /// 模式 B：全盘汇总，不过滤项目。
  all,

  /// 模式 C：只看某个专项项目。
  project,
}

/// 交易数据访问层。
///
/// 核心不变量：**账户余额永远由交易驱动**。所以新增/删除交易的余额变更
/// 必须和交易行本身在同一个事务里完成，否则中途失败会留下「钱扣了但没记账」
/// 或「记了账但钱没动」的脏数据。
class TransactionDao {
  TransactionDao({Database? database}) : _injected = database;

  final Database? _injected;

  Database get _db => _injected ?? AppDatabase.instance.db;

  /// 新增交易，并在同一事务内同步账户余额。
  ///
  /// 余额影响规则：
  /// - expense：accountId 余额 -amount
  /// - income：accountId 余额 +amount
  /// - transfer：accountId -amount，targetAccountId +amount
  ///
  /// 任何一步受影响行数不是 1（账户不存在），抛 StateError 触发整体回滚——
  /// 交易行不会被写进去。
  /// [writeLog] 为 false 时不写单笔日志，由调用方在整批结束后写一条汇总。
  /// 批量导入 500 笔时逐笔写会把日志页整个冲掉（见 OperationLogText.imported）。
  Future<TransactionModel> insertTransaction(
    TransactionModel transaction, {
    bool writeLog = true,
  }) async {
    _validate(transaction);

    await _db.transaction((txn) async {
      final accounts = AccountDao(database: txn);

      await txn.insert('transactions', transaction.toMap());

      await _applyBalance(accounts, transaction);
      // 日志与流水在同一个事务里：流水回滚了日志也不该留下，
      // 否则用户翻日志会看到一条「记了一笔 ￥35」但账上什么都没有。
      if (writeLog) {
        await _writeLog(
          txn,
          action: OperationAction.create,
          transaction: transaction,
        );
      }
    });

    return transaction;
  }

  /// 批量导入后写一条汇总日志。
  ///
  /// 单独一个方法而不是让调用方自己拼 OperationLogModel：日志表的字段
  /// 与文案格式是这一层的知识，泄漏到导入服务里以后加字段要改两处。
  Future<void> writeImportLog({
    required int count,
    required int expenseCents,
    required int incomeCents,
    required int createdCategories,
    required int failed,
  }) async {
    if (count <= 0) return;
    await OperationLogDao(database: _db).write(
      OperationLogModel.create(
        action: OperationAction.import,
        targetType: OperationTarget.transaction,
        summary: OperationLogText.imported(
          count: count,
          expenseCents: expenseCents,
          incomeCents: incomeCents,
          createdCategories: createdCategories,
          failed: failed,
        ),
        amountCents: expenseCents + incomeCents,
        detail: OperationLogText.encodeDetail(<String, Object?>{
          'imported': count,
          'expense_cents': expenseCents,
          'income_cents': incomeCents,
          'created_categories': createdCategories,
          'failed': failed,
        }),
      ),
    );
  }

  /// 删除交易，并在同一事务内把余额改回去。
  Future<void> deleteTransaction(String id) async {
    await _db.transaction((txn) async {
      final rows = await txn.query(
        'transactions',
        where: 'id = ?',
        whereArgs: <Object?>[id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final transaction = TransactionModel.fromMap(rows.first);
      final accounts = AccountDao(database: txn);

      await txn
          .delete('transactions', where: 'id = ?', whereArgs: <Object?>[id]);

      await _applyBalance(accounts, transaction, reverse: true);
      await _writeLog(
        txn,
        action: OperationAction.delete,
        transaction: transaction,
      );
    });
  }

  /// 更新交易：同一事务内「冲正旧值 → 写新行 → 应用新值」。
  ///
  /// 为什么不是「先删再插」：删插会产生两条不同的历史（created_at 变、
  /// 中间态可见），而编辑只是同一笔账改了内容。所以保留 id 与 created_at，
  /// 只动 updated_at 和业务字段。
  ///
  /// 冲正与应用必须在同一个事务里：中途失败会让余额永久错位。
  Future<TransactionModel> updateTransaction(
      TransactionModel transaction) async {
    _validate(transaction);

    await _db.transaction((txn) async {
      final rows = await txn.query(
        'transactions',
        where: 'id = ?',
        whereArgs: <Object?>[transaction.id],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw StateError('交易不存在或已被删除：${transaction.id}');
      }
      final TransactionModel old = TransactionModel.fromMap(rows.first);
      final accounts = AccountDao(database: txn);

      // 1. 把旧值对余额的影响原路退回。
      await _applyBalance(accounts, old, reverse: true);
      // 2. 整行覆盖（保留 created_at，因为 transaction 对象由旧行派生）。
      await txn.update(
        'transactions',
        transaction.toMap(),
        where: 'id = ?',
        whereArgs: <Object?>[transaction.id],
      );
      // 3. 应用新值。
      await _applyBalance(accounts, transaction);
      // 日志记在最后：前面任何一步抛错都会让整笔回滚，日志也跟着没了。
      await _writeLog(
        txn,
        action: OperationAction.update,
        transaction: transaction,
        before: old,
      );
    });

    return transaction;
  }

  /// 按视角查交易。
  ///
  /// [scope] 决定 SQL 的 WHERE 骨架：
  /// - personal -> `project_id IS NULL`
  /// - all      -> `1 = 1`（保留这个恒真条件，让后续拼接 where 时不必判空）
  /// - project  -> `project_id = ?`，此时 [projectId] 必填
  Future<List<TransactionModel>> getTransactions({
    LedgerScope scope = LedgerScope.all,
    String? projectId,
    int? startDate,
    int? endDate,
    TransactionType? type,
    int? limit,
  }) async {
    final where = StringBuffer();
    final args = <Object?>[];

    switch (scope) {
      case LedgerScope.personal:
        where.write('project_id IS NULL');
      case LedgerScope.all:
        where.write('1 = 1');
      case LedgerScope.project:
        if (projectId == null || projectId.isEmpty) {
          throw ArgumentError.notNull('projectId');
        }
        where.write('project_id = ?');
        args.add(projectId);
    }

    if (startDate != null) {
      where.write(' AND date >= ?');
      args.add(startDate);
    }
    if (endDate != null) {
      where.write(' AND date <= ?');
      args.add(endDate);
    }
    if (type != null) {
      where.write(' AND type = ?');
      args.add(type.value);
    }

    final rows = await _db.query(
      'transactions',
      where: where.toString(),
      whereArgs: args,
      orderBy: 'date DESC, created_at DESC',
      limit: limit,
    );
    return rows.map(TransactionModel.fromMap).toList(growable: false);
  }

  /// 查某项目的全部交易（ProjectCalculator 的输入源，等价于模式 C 不带时间过滤）。
  Future<List<TransactionModel>> getByProject(String projectId) {
    return getTransactions(scope: LedgerScope.project, projectId: projectId);
  }

  /// 按来源类型取 id 列表（V14 / P2-3 示例账本用）。
  ///
  /// 只取 id：移除示例账本时要走 [deleteTransactions] 让余额冲回去，
  /// 它只需要 id，把整行读出来再丢掉是白读 14 个字段。
  Future<List<String>> getIdsBySource(TransactionSource source) async {
    final rows = await _db.query(
      'transactions',
      columns: <String>['id'],
      where: 'source_type = ?',
      whereArgs: <Object?>[source.value],
      orderBy: 'date ASC',
    );
    return rows.map((Map<String, Object?> r) => r['id']! as String).toList();
  }

  /// 按来源类型统计条数。设置页用它在「示例账本」行显示「已载入 N 笔」。
  Future<int> countBySource(TransactionSource source) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS n FROM transactions WHERE source_type = ?',
      <Object?>[source.value],
    );
    return (rows.first['n'] as int?) ?? 0;
  }

  Future<TransactionModel?> getById(String id) async {
    final rows = await _db.query(
      'transactions',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return TransactionModel.fromMap(rows.first);
  }

  /// 统计条数（分页与空状态判断用）。
  Future<int> count(
      {LedgerScope scope = LedgerScope.all, String? projectId}) async {
    final where = switch (scope) {
      LedgerScope.personal => 'project_id IS NULL',
      LedgerScope.all => '1 = 1',
      LedgerScope.project => 'project_id = ?',
    };
    final args =
        scope == LedgerScope.project ? <Object?>[projectId] : <Object?>[];
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM transactions WHERE $where',
      args,
    );
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  /// 按多维筛选条件查流水（指令 22）。
  ///
  /// 与 [getTransactions] 的分工：[getTransactions] 服务于「视角 + 时间 + 类型」
  /// 这类固定骨架，调用点多、签名必须稳定；筛选页的条件是用户随手勾的，
  /// 会长出新的维度，所以走一个独立的参数对象，加字段不破坏既有调用。
  ///
  /// [scope] 与 [filter.projectIds] / [filter.onlyPersonal] 会**叠加**：
  /// 项目视角下再勾「只看个人日常」，结果必然为空 —— 这是正确的，
  /// 不该在这里偷偷忽略一半条件，否则用户看到条数对不上会以为筛错了。
  Future<List<TransactionModel>> queryTransactions({
    LedgerScope scope = LedgerScope.all,
    String? projectId,
    TransactionFilter filter = const TransactionFilter(),
    int? limit,
  }) async {
    final where = StringBuffer();
    final args = <Object?>[];

    switch (scope) {
      case LedgerScope.personal:
        where.write('project_id IS NULL');
      case LedgerScope.all:
        where.write('1 = 1');
      case LedgerScope.project:
        if (projectId == null || projectId.isEmpty) {
          throw ArgumentError.notNull('projectId');
        }
        where.write('project_id = ?');
        args.add(projectId);
    }

    if (filter.startDate != null) {
      where.write(' AND date >= ?');
      args.add(filter.startDate);
    }
    if (filter.endDate != null) {
      where.write(' AND date <= ?');
      args.add(filter.endDate);
    }
    if (filter.type != null) {
      where.write(' AND type = ?');
      args.add(filter.type!.value);
    }
    if (filter.onlyPersonal) {
      where.write(' AND project_id IS NULL');
    } else if (filter.projectIds.isNotEmpty) {
      where.write(' AND project_id IN (');
      where.write(_placeholders(filter.projectIds.length));
      where.write(')');
      args.addAll(filter.projectIds);
    }
    if (filter.categoryIds.isNotEmpty) {
      where.write(' AND category_id IN (');
      where.write(_placeholders(filter.categoryIds.length));
      where.write(')');
      args.addAll(filter.categoryIds);
    }
    if (filter.accountIds.isNotEmpty) {
      // 转账有两个账户字段，命中任意一侧都算「这个账户的账」。
      where.write(' AND (account_id IN (');
      where.write(_placeholders(filter.accountIds.length));
      where.write(') OR target_account_id IN (');
      where.write(_placeholders(filter.accountIds.length));
      where.write('))');
      args.addAll(filter.accountIds);
      args.addAll(filter.accountIds);
    }
    if (filter.tagIds.isNotEmpty) {
      // 标签在库里是 JSON 数组字符串（`["早餐","公司"]`），没有独立的表，
      // 所以只能 LIKE。两端各带一个双引号是必须的：不带的话「早餐」会命中
      // 「早餐店」，用户点「早餐」跳过去却看见一笔早餐店，会怀疑筛选坏了。
      // 命中任一标签即算 —— 和 categoryIds / accountIds 的多选语义一致。
      where.write(' AND (');
      var first = true;
      for (final String tag in filter.tagIds) {
        if (!first) where.write(' OR ');
        first = false;
        where.write("tags LIKE ? ESCAPE '\\'");
        args.add('%"' + _escapeLike(tag) + '"%');
      }
      where.write(')');
    }
    if (filter.ids.isNotEmpty) {
      // 【按 id 定位（V22 L8）】导入完立刻「只看刚进来的这几笔」用的。
      // 不走 IN 的上限优化：这种筛选一次通常就是几十笔（一次导入的量），
      // SQLite 的变量上限是 999，真超了会直接报错而不是悄悄截断 ——
      // 报错好过显示「12 笔」实际只筛出 9 笔。
      where.write(' AND id IN (');
      where.write(_placeholders(filter.ids.length));
      where.write(')');
      args.addAll(filter.ids);
    }
    if (filter.minAmountCents != null) {
      where.write(' AND amount >= ?');
      args.add(filter.minAmountCents);
    }
    if (filter.maxAmountCents != null) {
      where.write(' AND amount <= ?');
      args.add(filter.maxAmountCents);
    }
    final String? keyword = filter.trimmedKeyword;
    if (keyword != null) {
      // ESCAPE 是必须的：备注里写「省了 50%」时 % 是字面量，不是通配符。
      where.write(" AND (note LIKE ? ESCAPE '\\'"
          " OR raw_input LIKE ? ESCAPE '\\'"
          " OR tags LIKE ? ESCAPE '\\')");
      final String pattern = '%' + _escapeLike(keyword) + '%';
      args.add(pattern);
      args.add(pattern);
      args.add(pattern);
    }

    final rows = await _db.query(
      'transactions',
      where: where.toString(),
      whereArgs: args,
      orderBy: 'date DESC, created_at DESC',
      limit: limit,
    );
    return rows.map(TransactionModel.fromMap).toList(growable: false);
  }

  /// 统计每个标签挂了多少笔（标签管理页与记账页的标签建议用）。
  ///
  /// 【为什么在 Dart 里聚合而不是 SQL】tags 在库里是一列 JSON 数组字符串，
  /// SQLite 没有 json_each 之外的分组能力，而 json1 扩展在 sqflite 上
  /// 不保证编译进去。标签总数是几十个量级、流水是几千条量级，把
  /// `tags` 一列捞回来在内存里数比赌扩展可用稳。
  ///
  /// 只查 tags 一列：不查 `*` 是为了让这一趟查询走覆盖索引
  /// （idx_transactions_project 之类的二级索引里没有 tags，但少搬
  /// 十几列文本的差别在几千行上仍然明显）。
  Future<Map<String, int>> queryTagCounts({
    LedgerScope scope = LedgerScope.all,
    String? projectId,
  }) async {
    final where = switch (scope) {
      LedgerScope.personal => 'project_id IS NULL',
      LedgerScope.all => '1 = 1',
      LedgerScope.project => 'project_id = ?',
    };
    final args =
        scope == LedgerScope.project ? <Object?>[projectId] : <Object?>[];
    final rows = await _db.query(
      'transactions',
      columns: <String>['tags'],
      where: where,
      whereArgs: args,
    );
    final counts = <String, int>{};
    for (final row in rows) {
      for (final tag in TransactionModel.decodeTags(row['tags'] as String?)) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    return counts;
  }

  /// 把一个标签改名成另一个，返回受影响的流水笔数（指令 V7 三）。
  ///
  /// 【为什么整表读回来改，而不是 SQL REPLACE】见
  /// [TransactionModel.encodeTags] 的注释：tags 是 JSON 数组字符串，
  /// 字符串替换会把带逗号的标签拆成两个。这里逐行解码 → 去重 → 编码。
  ///
  /// 【为什么在事务里】改名改的是几十上百行，中途失败会留下一半新名
  /// 一半旧名的账 —— 用户看到的是一份「标签名分裂」的数据，且没有
  /// 任何入口能把它拼回去。整批一个事务，要么全改要么全不改。
  ///
  /// [to] 已经存在时把两组合并（去重），不会出现同名标签并存。
  Future<int> renameTag(
    String from,
    String to, {
    bool writeLog = false,
    int? nowMs,
  }) async {
    final String source = from.trim();
    final String target = to.trim();
    if (source.isEmpty || target.isEmpty || source == target) return 0;

    return _db.transaction<int>((Transaction txn) async {
      final rows = await txn.query(
        'transactions',
        columns: <String>['id', 'tags'],
      );
      int changed = 0;
      for (final row in rows) {
        final List<String> tags =
            TransactionModel.decodeTags(row['tags'] as String?);
        if (!tags.contains(source)) continue;
        final merged = <String>[];
        for (final tag in tags) {
          final String next = tag == source ? target : tag;
          if (!merged.contains(next)) merged.add(next);
        }
        await txn.update(
          'transactions',
          <String, Object?>{'tags': TransactionModel.encodeTags(merged)},
          where: 'id = ?',
          whereArgs: <Object?>[row['id']],
        );
        changed++;
      }
      // V22 L11：改名也是账本结构变更，日志里要留一条。
      // 在同一个事务里写：改名回滚了、日志不该活着。
      if (writeLog)
        await OperationLogDao(database: txn).write(
          OperationLogModel.create(
            action: OperationAction.update,
            targetType: OperationTarget.tag,
            summary: OperationLogText.tagRenamed(source, target, changed),
            detail: OperationLogText.encodeDetail(<String, Object?>{
              'from': source,
              'to': target,
              'count': changed,
            }),
            nowMs: nowMs,
          ),
        );
      return changed;
    });
  }

  /// 从所有流水里摘掉一个标签，返回受影响的笔数。
  ///
  /// 摘标签不改金额、不改账户余额，所以不需要碰 _applyBalance：
  /// 标签是纯描述字段，它不参与任何汇总计算。
  Future<int> deleteTag(
    String tag, {
    bool writeLog = false,
    int? nowMs,
  }) async {
    final String target = tag.trim();
    if (target.isEmpty) return 0;

    return _db.transaction<int>((Transaction txn) async {
      final rows = await txn.query(
        'transactions',
        columns: <String>['id', 'tags'],
      );
      int changed = 0;
      for (final row in rows) {
        final List<String> tags =
            TransactionModel.decodeTags(row['tags'] as String?);
        if (!tags.contains(target)) continue;
        final kept = tags.where((String t) => t != target).toList();
        await txn.update(
          'transactions',
          <String, Object?>{'tags': TransactionModel.encodeTags(kept)},
          where: 'id = ?',
          whereArgs: <Object?>[row['id']],
        );
        changed++;
      }
      // V22 L11：摘标签不改钱，但它改的是账本结构，日志要留痕。
      if (writeLog)
        await OperationLogDao(database: txn).write(
          OperationLogModel.create(
            action: OperationAction.update,
            targetType: OperationTarget.tag,
            summary: OperationLogText.tagDeleted(target, changed),
            detail: OperationLogText.encodeDetail(<String, Object?>{
              'tag': target,
              'count': changed,
            }),
            nowMs: nowMs,
          ),
        );
      return changed;
    });
  }

  /// 批量删除（指令 22）。
  ///
  /// **整批一个事务**：逐条调 [deleteTransaction] 会产生 N 个事务，
  /// 第 k 条失败时前 k-1 条已经提交，账户余额停在半截状态，
  /// 而用户只看到一句「删除失败」。
  ///
  /// 返回实际删掉的笔数；不存在的 id 会被跳过而不报错（并发删除很常见）。
  /// [logAction] / [logSummary] 让调用方换掉那条汇总日志（示例账本移除时
  /// 写的是「移除了 N 笔示例流水」，而不是笼统的「批量删除了 N 笔」）。
  Future<int> deleteTransactions(
    Iterable<String> ids, {
    OperationAction logAction = OperationAction.batchDelete,
    String? logSummary,
  }) async {
    final List<String> targets = ids.toList(growable: false);
    if (targets.isEmpty) return 0;

    var removed = 0;
    var removedCents = 0;
    await _db.transaction((txn) async {
      final accounts = AccountDao(database: txn);
      for (final String id in targets) {
        final rows = await txn.query(
          'transactions',
          where: 'id = ?',
          whereArgs: <Object?>[id],
          limit: 1,
        );
        if (rows.isEmpty) continue;
        final TransactionModel old = TransactionModel.fromMap(rows.first);
        await txn
            .delete('transactions', where: 'id = ?', whereArgs: <Object?>[id]);
        await _applyBalance(accounts, old, reverse: true);
        removed++;
        removedCents += old.amountCents;
      }
      // 一条汇总日志而不是 N 条：批量删 20 笔，日志页不该被 20 行同样的
      // 「删了一笔」刷屏 —— 用户要的是「我删了一批，多少笔、多少钱」。
      if (removed > 0) {
        await OperationLogDao(database: txn).write(
          OperationLogModel.create(
            action: logAction,
            targetType: OperationTarget.transaction,
            summary: logSummary ??
                OperationLogText.batchDeleted(removed, removedCents),
            detail: OperationLogText.encodeDetail(<String, Object?>{
              'ids': targets,
              'count': removed,
              'total_cents': removedCents,
            }),
            amountCents: removedCents,
          ),
        );
      }
    });
    return removed;
  }

  /// 批量改写部分字段（指令 22）：归属 / 账户 / 分类。
  ///
  /// 三条改写规则，都在事务内逐笔「冲正旧值 → 写新行 → 应用新值」：
  /// 1. **改归属**：不动钱，只改 project_id。
  /// 2. **改账户**：先把旧账户的钱退回去，再记到新账户上。
  /// 3. **改分类**：不动钱，只改 category_id；转账没有分类，跳过。
  ///
  /// [newProjectId] 的三态用 [clearProject] 区分：
  /// `newProjectId == null && clearProject == true` 表示「改成个人日常」。
  /// 这是 TransactionModel.copyWith 做不到的（它把 null 当「不改」）。
  Future<int> batchUpdate({
    required Iterable<String> ids,
    String? newProjectId,
    bool clearProject = false,
    String? newAccountId,
    String? newCategoryId,
    int? nowMs,
  }) async {
    final List<String> targets = ids.toList(growable: false);
    if (targets.isEmpty) return 0;
    if (newProjectId == null &&
        !clearProject &&
        newAccountId == null &&
        newCategoryId == null) {
      return 0;
    }

    final int stamp = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    var changed = 0;

    await _db.transaction((txn) async {
      final accounts = AccountDao(database: txn);
      for (final String id in targets) {
        final rows = await txn.query(
          'transactions',
          where: 'id = ?',
          whereArgs: <Object?>[id],
          limit: 1,
        );
        if (rows.isEmpty) continue;
        final TransactionModel old = TransactionModel.fromMap(rows.first);

        // 直接构造新对象而不是 copyWith：copyWith 无法把可空字段显式置 null。
        final TransactionModel updated = TransactionModel(
          id: old.id,
          amountCents: old.amountCents,
          type: old.type,
          categoryId:
              newCategoryId != null && old.type != TransactionType.transfer
                  ? newCategoryId
                  : old.categoryId,
          accountId: newAccountId ?? old.accountId,
          targetAccountId: old.targetAccountId,
          projectId: clearProject ? null : (newProjectId ?? old.projectId),
          date: old.date,
          note: old.note,
          sourceType: old.sourceType,
          rawInput: old.rawInput,
          tags: old.tags,
          createdAt: old.createdAt,
          updatedAt: stamp,
        );
        // 比「内容」而不是比整张 map：updatedAt 每次都会变，
        // 直接比整张 map 会让「转账改分类」这种什么都没发生的行也算改动，
        // 批量操作于是报出一个比用户实际看到的多一位的数字。
        final Map<String, Object?> before = old.toMap()..remove('updated_at');
        final Map<String, Object?> after = updated.toMap()
          ..remove('updated_at');
        if (after.toString() == before.toString()) continue;
        _validate(updated);

        await _applyBalance(accounts, old, reverse: true);
        await txn.update(
          'transactions',
          updated.toMap(),
          where: 'id = ?',
          whereArgs: <Object?>[old.id],
        );
        await _applyBalance(accounts, updated);
        changed++;
      }
      if (changed > 0) {
        // 一次批量可能同时改了归属和账户，文案只报第一个非空的那项：
        // 「批量改了 12 笔的归属、账户」这种并列句读起来像没改完。
        final String what =
            newAccountId != null ? '账户' : (newCategoryId != null ? '分类' : '归属');
        await OperationLogDao(database: txn).write(
          OperationLogModel.create(
            action: OperationAction.batchUpdate,
            targetType: OperationTarget.transaction,
            summary: OperationLogText.batchUpdated(changed, what),
            detail: OperationLogText.encodeDetail(<String, Object?>{
              'ids': targets,
              'count': changed,
              'field': what,
              'new_project_id': newProjectId,
              'clear_project': clearProject,
              'new_account_id': newAccountId,
              'new_category_id': newCategoryId,
            }),
          ),
        );
      }
    });
    return changed;
  }

  /// 写一条操作日志。**必须在业务事务里调用**（传进来的 txn）。
  ///
  /// 分类名/账户名现查现拼：日志存的是渲染好的中文，不存 id ——
  /// 分类被删之后，日志里那句「餐饮」仍然要读得通。
  /// 查不到就退回 null，文案那边会省略这一段而不是显示「未知分类」。
  Future<void> _writeLog(
    Transaction txn, {
    required OperationAction action,
    required TransactionModel transaction,
    TransactionModel? before,
  }) async {
    final String? categoryName =
        await _lookupName(txn, 'categories', transaction.categoryId);
    final String? accountName =
        await _lookupName(txn, 'accounts', transaction.accountId);
    final String? targetName =
        await _lookupName(txn, 'accounts', transaction.targetAccountId);

    final String described = OperationLogText.describeTransaction(
      transaction,
      categoryName: categoryName,
      accountName: accountName,
      targetAccountName: targetName,
    );

    final String summary;
    switch (action) {
      case OperationAction.create:
        summary = OperationLogText.created(transaction, described);
      case OperationAction.update:
        summary = OperationLogText.updated(
          before ?? transaction,
          transaction,
          described,
        );
      case OperationAction.delete:
        summary = OperationLogText.deleted(transaction, described);
      // 批量与其它动作走各自的汇总路径，不会从这里进来。
      case OperationAction.batchUpdate:
      case OperationAction.batchDelete:
      case OperationAction.reconcile:
      case OperationAction.budgetSet:
      case OperationAction.restore:
      case OperationAction.accountEdit:
      case OperationAction.import:
      case OperationAction.sampleLoad:
      case OperationAction.sampleClear:
        summary = OperationLogText.created(transaction, described);
    }

    await OperationLogDao(database: txn).write(
      OperationLogModel.create(
        action: action,
        targetType: OperationTarget.transaction,
        targetId: transaction.id,
        summary: summary,
        detail: OperationLogText.encodeDetail(<String, Object?>{
          'type': transaction.type.value,
          'amount_cents': transaction.amountCents,
          'category_id': transaction.categoryId,
          'account_id': transaction.accountId,
          'project_id': transaction.projectId,
          if (before != null) 'before_amount_cents': before.amountCents,
          if (before != null) 'before_category_id': before.categoryId,
          if (before != null) 'before_account_id': before.accountId,
        }),
        amountCents: transaction.amountCents,
      ),
    );
  }

  /// 按 id 查一个名字（分类 / 账户）。查不到返回 null。
  Future<String?> _lookupName(
    Transaction txn,
    String table,
    String? id,
  ) async {
    if (id == null || id.isEmpty) return null;
    final rows = await txn.query(
      table,
      columns: <String>['name'],
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['name'] as String?;
  }

  static String _placeholders(int count) =>
      List<String>.filled(count, '?').join(', ');

  /// 转义 LIKE 的通配符，让用户输入的 % 和 _ 当字面量。
  static String _escapeLike(String raw) => raw
      .replaceAll('\\', '\\\\')
      .replaceAll('%', '\\%')
      .replaceAll('_', '\\_');

  /// 按交易方向应用余额影响；[reverse] 为 true 时反向冲正。
  ///
  /// 余额规则只有这一份实现：新增、删除、编辑三处都调它，
  /// 避免「删除时忘了把转账的另一条腿退回去」这类只在转账上炸的 bug。
  Future<void> _applyBalance(
    AccountDao accounts,
    TransactionModel transaction, {
    bool reverse = false,
  }) async {
    final int sign = reverse ? -1 : 1;
    switch (transaction.type) {
      case TransactionType.expense:
        await _applyDelta(
          accounts,
          accountId: transaction.accountId!,
          deltaCents: -transaction.amountCents * sign,
        );
      case TransactionType.income:
        await _applyDelta(
          accounts,
          accountId: transaction.accountId!,
          deltaCents: transaction.amountCents * sign,
        );
      case TransactionType.transfer:
        await _applyDelta(
          accounts,
          accountId: transaction.accountId!,
          deltaCents: -transaction.amountCents * sign,
        );
        await _applyDelta(
          accounts,
          accountId: transaction.targetAccountId!,
          deltaCents: transaction.amountCents * sign,
        );
    }
  }

  /// 执行一次余额增量；受影响行数不为 1 说明账户不存在，抛错触发回滚。
  Future<void> _applyDelta(
    AccountDao accounts, {
    required String accountId,
    required int deltaCents,
  }) async {
    final affected = await accounts.updateBalanceDelta(accountId, deltaCents);
    if (affected != 1) {
      throw StateError('账户不存在或已被删除：$accountId（余额变更失败，交易已回滚）');
    }
  }

  /// 写库前的结构校验。这些约束 DDL 里表达不了，只能在入口拦住。
  void _validate(TransactionModel transaction) {
    if (transaction.amountCents <= 0) {
      throw ArgumentError.value(
        transaction.amountCents,
        'amountCents',
        '金额必须为正数（方向由 type 决定）',
      );
    }
    switch (transaction.type) {
      case TransactionType.expense:
      case TransactionType.income:
        if (transaction.accountId == null) {
          throw ArgumentError.notNull('accountId（非转账交易必须指定账户）');
        }
      case TransactionType.transfer:
        if (transaction.accountId == null ||
            transaction.targetAccountId == null) {
          throw ArgumentError.notNull(
              'accountId / targetAccountId（转账必须指定转出与转入账户）');
        }
        if (transaction.accountId == transaction.targetAccountId) {
          throw ArgumentError.value(
            transaction.targetAccountId,
            'targetAccountId',
            '转出与转入不能是同一个账户',
          );
        }
    }
  }
}
