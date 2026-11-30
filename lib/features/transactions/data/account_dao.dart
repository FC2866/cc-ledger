import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../../core/money.dart';
import '../../logs/data/models/operation_log_model.dart';
import '../../logs/data/operation_log_dao.dart';
import '../../logs/data/operation_log_text.dart';
import '../domain/account_subtype.dart';
import 'models/account_model.dart';
import 'models/transaction_model.dart';

/// 平账结果。
///
/// [transaction] 为 null 表示差额为 0、什么都没写 —— 调用方据此决定
/// 是弹「已对齐」还是弹「已生成调整流水」。
class ReconcileResult {
  const ReconcileResult({
    required this.beforeCents,
    required this.afterCents,
    required this.transaction,
  });

  /// 平账前的系统余额。
  final int beforeCents;

  /// 平账后的系统余额（= 用户输入的真实余额）。
  final int afterCents;

  /// 本次生成的调整流水；差额为 0 时为 null。
  final TransactionModel? transaction;

  int get deltaCents => afterCents - beforeCents;

  bool get changed => transaction != null;
}

/// 一次账户编辑的结果。
///
/// [changedFields] 是「这次真正变了的字段名」（中文，直接可读），
/// 空列表表示用户点开对话框什么都没改 —— 那种情况不该写日志，
/// 也不该白跑一次 UPDATE。
class AccountEditOutcome {
  const AccountEditOutcome({
    required this.changedFields,
    required this.updated,
  });

  /// 变了的字段名，顺序与弹窗里的阅读顺序一致。
  final List<String> changedFields;

  /// 被 UPDATE 影响的行数（没改动时是 0）。
  final int updated;

  bool get changed => changedFields.isNotEmpty;

  static const AccountEditOutcome unchanged = AccountEditOutcome(
    changedFields: <String>[],
    updated: 0,
  );
}

/// 账户数据访问层。
///
/// 余额变更只提供两个原子方法，**不允许**「先查出来、在 Dart 里加减、再整体写回」——
/// 那种写法在并发写入时会丢更新，而且多一步往返。SQL 层直接算。
///
/// 唯一的例外是 [reconcileBalance]：它确实要写绝对值，但必须在同一个事务里
/// 同时留下一条调整流水，否则余额会凭空变动、事后查不出原因。
class AccountDao {
  AccountDao({DatabaseExecutor? database}) : _injected = database;

  /// 用 DatabaseExecutor 而不是 Database：sqflite 的 Transaction 只实现
  /// DatabaseExecutor，放宽后同一个 DAO 既能用普通连接，也能在事务里复用。
  final DatabaseExecutor? _injected;

  DatabaseExecutor get _db => _injected ?? AppDatabase.instance.db;

  /// 查询全部账户，启用在前、按创建时间排序。
  Future<List<AccountModel>> getAll() async {
    final rows = await _db.query(
      'accounts',
      orderBy: 'is_active DESC, created_at ASC',
    );
    return rows.map(AccountModel.fromMap).toList(growable: false);
  }

  /// 只查启用账户（记账页的账户选择器用这个）。
  Future<List<AccountModel>> getActive() async {
    final rows = await _db.query(
      'accounts',
      where: 'is_active = ?',
      whereArgs: <Object?>[1],
      orderBy: 'created_at ASC',
    );
    return rows.map(AccountModel.fromMap).toList(growable: false);
  }

  /// 账户总数（家底页用）。
  ///
  /// 只数行数、不查明细：家底页要的是「我有几个账户」，
  /// 把整表读回来再 length 会让这一页的加载依赖账户字段的全部解析。
  Future<int> count() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS c FROM accounts');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  /// 按 id 查询，不存在返回 null。
  Future<AccountModel?> getById(String id) async {
    final rows = await _db.query(
      'accounts',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return AccountModel.fromMap(rows.first);
  }

  /// 新增账户，返回受影响行数（正常为 1）。
  Future<int> insert(AccountModel account) =>
      _db.insert('accounts', account.toMap());

  /// 增量更新余额。[deltaCents] 为正加、为负减，单位分。
  ///
  /// 用 SQL 的 balance = balance + ? 而不是读改写，避免并发丢更新。
  Future<int> updateBalanceDelta(String accountId, int deltaCents) {
    return _db.rawUpdate(
      'UPDATE accounts SET balance = balance + ? WHERE id = ?',
      <Object?>[deltaCents, accountId],
    );
  }

  /// 绝对值更新余额。
  ///
  /// **只允许 [reconcileBalance] 内部调用**：单独用它改余额会留下
  /// 「钱变了但没有流水」的账，事后完全查不出这几十块去哪了。
  Future<int> updateBalanceAbsolute(String accountId, int balanceCents) {
    return _db.update(
      'accounts',
      <String, Object?>{'balance': balanceCents},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  /// 改账户名称与图标。余额不在这里改。
  Future<int> updateProfile(
    String accountId, {
    required String name,
    String? icon,
  }) {
    return _db.update(
      'accounts',
      <String, Object?>{'name': name, 'icon': icon},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  /// 改账户性质（资产 / 负债·信用，指令 22 三①）。
  ///
  /// 与 [updateProfile] 分开而不是塞进同一个方法：改名是高频小操作，
  /// 改性质会让净值口径整体翻转，混在一个签名里容易在改名时被顺手带错。
  Future<int> setKind(String accountId, AccountKind kind) {
    return _db.update(
      'accounts',
      <String, Object?>{'kind': kind.value},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  /// 改账户子类型（现金 / 储蓄卡 / 信用卡 / 电子钱包 / 投资）。
  ///
  /// 与 [setKind] 分开的理由同上：改子类型不动净值，改性质动净值，
  /// 两者的风险等级差一个数量级，不该共用一个入口。
  Future<int> setSubtype(String accountId, AccountSubtype subtype) {
    return _db.update(
      'accounts',
      <String, Object?>{'subtype': subtype.value},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  /// 改信用额度。0 表示不设。
  ///
  /// 负数额度抛 ArgumentError：额度是「上限」，负数没有语义，
  /// 而 SQLite 不会替我们拦下来（列是 INTEGER 且没有 CHECK）。
  Future<int> setCreditLimit(String accountId, int limitCents) {
    if (limitCents < 0) {
      throw ArgumentError.value(limitCents, 'limitCents', '信用额度不能为负');
    }
    return _db.update(
      'accounts',
      <String, Object?>{'credit_limit_cents': limitCents},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  /// 改信用卡账单周期。两个参数都是「每月几号」，0 表示不设。
  ///
  /// 【为什么要在这里夹住 1~28】新装库的 accounts 表带
  /// CHECK(bill_day BETWEEN 0 AND 28)，但 v7 → v8 的迁移只能是
  /// ADD COLUMN + DEFAULT，写不进 CHECK（SQLite 不支持给已有列补约束）。
  /// 于是老库升级上来的表比新库宽松 —— 入库前的校验必须落在代码里，
  /// 否则同一个数值在老机上能存、在新机上会抛，最难查的那种不一致。
  ///
  /// 29~31 一律拒绝而不是「悄悄改成 28」：用户选 31 号，说明他以为
  /// 每个月都有 31 号；改成一个他没选的数字，比报错更让人困惑。
  Future<int> setBillingCycle(
    String accountId, {
    required int billDay,
    required int dueDay,
  }) {
    if (billDay < 0 || billDay > 28) {
      throw ArgumentError.value(billDay, 'billDay', '账单日只能是 1~28，0 表示不设');
    }
    if (dueDay < 0 || dueDay > 28) {
      throw ArgumentError.value(dueDay, 'dueDay', '还款日只能是 1~28，0 表示不设');
    }
    return _db.update(
      'accounts',
      <String, Object?>{'bill_day': billDay, 'due_day': dueDay},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  /// 一次提交编辑对话框里的全部账户属性，并把这次改动写成一条账户日志。
  ///
  /// 【为什么不像 [updateProfile] / [setKind] 那样逐列写】
  /// 用户按一次「保存」，语义上是**一件事**。逐列 UPDATE 会让中途失败留下
  /// 半个账户（名字改了、类型没改），日志也只能记成「改了名字」这种残缺版本。
  /// 这里用一条 UPDATE 落全部列，再用一条 INSERT 落日志，都包在一个事务里：
  /// 要么账户和日志一起变，要么一起不变。
  ///
  /// 传 null 表示这一项不参与本次编辑 —— 与 provider 层 updateAccount 的
  /// 旧契约一致，调用方不必先读一遍账户。
  Future<AccountEditOutcome> applyEdit({
    required String accountId,
    required String name,
    String? icon,
    AccountKind? kind,
    AccountSubtype? subtype,
    int? creditLimitCents,
    int? billDay,
    int? dueDay,
    bool? isActive,
    int? nowMs,
  }) async {
    if (billDay != null && (billDay < 0 || billDay > 28)) {
      throw ArgumentError.value(billDay, 'billDay', '账单日只能是 1~28，0 表示不设');
    }
    if (dueDay != null && (dueDay < 0 || dueDay > 28)) {
      throw ArgumentError.value(dueDay, 'dueDay', '还款日只能是 1~28，0 表示不设');
    }
    if (creditLimitCents != null && creditLimitCents < 0) {
      throw ArgumentError.value(
        creditLimitCents,
        'creditLimitCents',
        '信用额度不能为负',
      );
    }

    final DatabaseExecutor executor = _db;
    if (executor is Database) {
      return executor.transaction<AccountEditOutcome>((Transaction txn) {
        return _applyEdit(
          AccountDao(database: txn),
          accountId: accountId,
          name: name,
          icon: icon,
          kind: kind,
          subtype: subtype,
          creditLimitCents: creditLimitCents,
          billDay: billDay,
          dueDay: dueDay,
          isActive: isActive,
          nowMs: nowMs,
        );
      });
    }
    return _applyEdit(
      this,
      accountId: accountId,
      name: name,
      icon: icon,
      kind: kind,
      subtype: subtype,
      creditLimitCents: creditLimitCents,
      billDay: billDay,
      dueDay: dueDay,
      isActive: isActive,
      nowMs: nowMs,
    );
  }

  Future<AccountEditOutcome> _applyEdit(
    AccountDao dao, {
    required String accountId,
    required String name,
    String? icon,
    AccountKind? kind,
    AccountSubtype? subtype,
    int? creditLimitCents,
    int? billDay,
    int? dueDay,
    bool? isActive,
    int? nowMs,
  }) async {
    final AccountModel? before = await dao.getById(accountId);
    if (before == null) {
      throw StateError('账户不存在或已被删除：$accountId');
    }

    // 只把「真的变了」的字段记进日志：用户改完名字点保存，
    // 日志里出现「改了账户的图标」会让人怀疑自己手滑了。
    final List<String> fields = <String>[];
    if (name != before.name) fields.add('名称');
    if (icon != null && icon != before.icon) fields.add('图标');
    if (kind != null && kind != before.kind) fields.add('性质');
    if (subtype != null && subtype != before.subtype) fields.add('类型');
    if (creditLimitCents != null &&
        creditLimitCents != before.creditLimitCents) {
      fields.add('信用额度');
    }
    if (billDay != null && billDay != before.billDay) fields.add('账单日');
    if (dueDay != null && dueDay != before.dueDay) fields.add('还款日');
    if (isActive != null && isActive != before.isActive) fields.add('启用状态');

    if (fields.isEmpty) {
      return AccountEditOutcome.unchanged;
    }

    // 解析出最终值：没传的项保持原值，这样一条 UPDATE 就能落全部列。
    final String nextName = name;
    final String? nextIcon = icon ?? before.icon;
    final AccountKind nextKind = kind ?? before.kind;
    final AccountSubtype nextSubtype = subtype ?? before.subtype;
    final int nextCredit = creditLimitCents ?? before.creditLimitCents;
    final int nextBill = billDay ?? before.billDay;
    final int nextDue = dueDay ?? before.dueDay;
    final bool nextActive = isActive ?? before.isActive;

    final int updated = await dao._db.update(
      'accounts',
      <String, Object?>{
        'name': nextName,
        'icon': nextIcon,
        'kind': nextKind.value,
        'subtype': nextSubtype.value,
        'credit_limit_cents': nextCredit,
        'bill_day': nextBill,
        'due_day': nextDue,
        'is_active': nextActive ? 1 : 0,
      },
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );

    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    // 日志在最后写：UPDATE 抛错时整笔回滚，日志不该留下。
    await OperationLogDao(database: dao._db).write(
      OperationLogModel.create(
        action: OperationAction.accountEdit,
        targetType: OperationTarget.account,
        targetId: accountId,
        summary: OperationLogText.accountChanged(before.name, fields),
        // detail 不是只放字段名：把改前改后的值都带上，
        // 「改了信用额度」和「信用额度 20,000 → 30,000」是两回事。
        detail: OperationLogText.encodeDetail(<String, Object?>{
          'fields': fields,
          'before': <String, Object?>{
            'name': before.name,
            'icon': before.icon,
            'kind': before.kind.value,
            'subtype': before.subtype.value,
            'credit_limit_cents': before.creditLimitCents,
            'bill_day': before.billDay,
            'due_day': before.dueDay,
            'is_active': before.isActive,
          },
          'after': <String, Object?>{
            'name': nextName,
            'icon': nextIcon,
            'kind': nextKind.value,
            'subtype': nextSubtype.value,
            'credit_limit_cents': nextCredit,
            'bill_day': nextBill,
            'due_day': nextDue,
            'is_active': nextActive,
          },
        }),
        nowMs: now,
      ),
    );

    return AccountEditOutcome(changedFields: fields, updated: updated);
  }

  /// 启用/停用账户。
  Future<int> setActive(String accountId, bool active) {
    return _db.update(
      'accounts',
      <String, Object?>{'is_active': active ? 1 : 0},
      where: 'id = ?',
      whereArgs: <Object?>[accountId],
    );
  }

  /// 删除账户。外键约束会拦住仍被交易引用的账户。
  Future<int> delete(String accountId) {
    return _db
        .delete('accounts', where: 'id = ?', whereArgs: <Object?>[accountId]);
  }

  /// 该账户是否被任何流水引用（作为转出方或转入方）。
  ///
  /// 转账的另一条腿只在 target_account_id 里，漏掉它会让「已经转过钱出去的
  /// 账户」被判定为可删，删完历史转账就成了断头账。
  Future<bool> canDeleteAccount(String accountId) async {
    final rows = await _db.rawQuery(
      'SELECT COUNT(*) AS c FROM transactions '
      'WHERE account_id = ? OR target_account_id = ?',
      <Object?>[accountId, accountId],
    );
    final int count = (rows.first['c'] as num?)?.toInt() ?? 0;
    return count == 0;
  }

  /// 安全删除：无流水引用才物理删除。
  ///
  /// 有历史就抛 [StateError] 而不是静默降级为停用 —— 用户点的是「删除」，
  /// 悄悄改成停用会让他以为账户没了，下次记账却还在选择器里看到它。
  Future<bool> deleteIfUnused(String accountId) async {
    if (!await canDeleteAccount(accountId)) {
      throw StateError('这个账户还有交易记录，删掉会让历史流水失去归属；请改用「停用」');
    }
    final int affected = await delete(accountId);
    return affected > 0;
  }

  /// 手动平账：把系统余额对齐到用户输入的真实余额，并按差额补一笔系统流水。
  ///
  /// 三个动作在同一个事务里完成：
  /// 1. 读当前余额，算 [delta]；
  /// 2. delta != 0 时写一条 [TransactionSource.systemAdjustment] 流水
  ///    （delta > 0 记收入、delta < 0 记支出，金额取绝对值）；
  /// 3. 把余额写成用户输入的真实值。
  ///
  /// 为什么写绝对值而不是「余额 + delta」：用户输入的就是真实余额，
  /// 直接用它对账不会因为前面的浮点/并发误差而偏移。而 delta 只用来
  /// 生成那条解释性的流水，两者在同一个事务里所以不会打架。
  ///
  /// delta == 0 时什么都不写（包括余额），避免无意义的写操作和空流水。
  Future<ReconcileResult> reconcileBalance({
    required String accountId,
    required int actualBalanceCents,
    String? categoryId,
    int? nowMs,
  }) async {
    final DatabaseExecutor executor = _db;
    // 已经在事务里（调用方传进来的是 Transaction）时不能再开事务，
    // 直接在外层事务内执行，原子性由外层保证。
    if (executor is Database) {
      return executor.transaction<ReconcileResult>((Transaction txn) {
        return _reconcile(
          AccountDao(database: txn),
          accountId: accountId,
          actualBalanceCents: actualBalanceCents,
          categoryId: categoryId,
          nowMs: nowMs,
        );
      });
    }
    return _reconcile(
      this,
      accountId: accountId,
      actualBalanceCents: actualBalanceCents,
      categoryId: categoryId,
      nowMs: nowMs,
    );
  }

  Future<ReconcileResult> _reconcile(
    AccountDao dao, {
    required String accountId,
    required int actualBalanceCents,
    String? categoryId,
    int? nowMs,
  }) async {
    final AccountModel? account = await dao.getById(accountId);
    if (account == null) {
      throw StateError('账户不存在或已被删除：$accountId');
    }

    final int before = account.balanceCents;
    final int delta = actualBalanceCents - before;
    if (delta == 0) {
      return ReconcileResult(
        beforeCents: before,
        afterCents: actualBalanceCents,
        transaction: null,
      );
    }

    final int now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final TransactionModel adjustment = TransactionModel.createFromCents(
      amountCents: delta.abs(),
      // 差额为正说明系统少记了钱（现实中多出来了）→ 收入；为负 → 支出。
      type: delta > 0 ? TransactionType.income : TransactionType.expense,
      categoryId: categoryId,
      accountId: accountId,
      date: now,
      note: '手动平账：调整前 ￥${Money.formatCents(before)}，'
          '调整后 ￥${Money.formatCents(actualBalanceCents)}',
      sourceType: TransactionSource.systemAdjustment,
      nowMs: now,
    );

    // 直接写流水行，**不**走 TransactionDao.insertTransaction ——
    // 那个方法会再按 type 加减一次余额，和下面写绝对值叠加就成了双倍。
    await dao._db.insert('transactions', adjustment.toMap());

    final int affected =
        await dao.updateBalanceAbsolute(accountId, actualBalanceCents);
    if (affected != 1) {
      throw StateError('账户不存在或已被删除：$accountId（平账失败，调整流水已回滚）');
    }

    // 日志在最后写：前面抛错时整笔回滚，日志不该留下。
    await OperationLogDao(database: dao._db).write(
      OperationLogModel.create(
        action: OperationAction.reconcile,
        targetType: OperationTarget.account,
        targetId: accountId,
        summary: OperationLogText.reconciled(
          accountName: account.name,
          beforeCents: before,
          afterCents: actualBalanceCents,
        ),
        detail: OperationLogText.encodeDetail(<String, Object?>{
          'before_cents': before,
          'after_cents': actualBalanceCents,
          'delta_cents': delta,
          'transaction_id': adjustment.id,
        }),
        amountCents: delta.abs(),
        nowMs: now,
      ),
    );

    return ReconcileResult(
      beforeCents: before,
      afterCents: actualBalanceCents,
      transaction: adjustment,
    );
  }
}
