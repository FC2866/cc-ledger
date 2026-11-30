import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import '../../logs/data/models/operation_log_model.dart';
import '../../logs/data/operation_log_dao.dart';
import '../../logs/data/operation_log_text.dart';
import 'models/category_model.dart';

/// 一个分类在某段时间里的用量：几笔、多少钱。
///
/// 【为什么单独一个类而不是两个 Map】笔数和金额要一起读
/// 才有意义（「餐饮 23 笔 ￥1280」）。分开两个 map 会让调用方必须记得
/// 「这两个 map 的 key 集合是同一个」，而它们其实可能因为过滤条件不同
/// 而错位。
class CategoryUsage {
  const CategoryUsage({required this.count, required this.amountCents});

  final int count;
  final int amountCents;

  static const CategoryUsage zero = CategoryUsage(count: 0, amountCents: 0);
}

/// 分类数据访问层。
class CategoryDao {
  CategoryDao({DatabaseExecutor? database}) : _injected = database;

  /// 同 AccountDao：放宽到 DatabaseExecutor 以便在事务内复用。
  final DatabaseExecutor? _injected;

  DatabaseExecutor get _db => _injected ?? AppDatabase.instance.db;

  /// 全部分类，按类型 + sort_order 排序（同类型内顺序稳定）。
  Future<List<CategoryModel>> getAll() async {
    final rows = await _db.query(
      'categories',
      orderBy: 'type ASC, sort_order ASC, name ASC',
    );
    return rows.map(CategoryModel.fromMap).toList(growable: false);
  }

  /// 按收支类型查询。记账页左侧是支出、右侧是收入，各查一次。
  Future<List<CategoryModel>> getByType(CategoryType type) async {
    final rows = await _db.query(
      'categories',
      where: 'type = ?',
      whereArgs: <Object?>[type.value],
      orderBy: 'sort_order ASC, name ASC',
    );
    return rows.map(CategoryModel.fromMap).toList(growable: false);
  }

  /// 分类总数（家底页用）。含归档：家底报的是「库里有多少个分类」。
  Future<int> count() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS c FROM categories');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  /// 按 id 查询，不存在返回 null。
  Future<CategoryModel?> getById(String id) async {
    final rows = await _db.query(
      'categories',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return CategoryModel.fromMap(rows.first);
  }

  /// 新建分类（V22 L11：顺手写一条操作日志）。
  ///
  /// [writeLog] 给批量路径用：导入 CSV 时缺几个分类就补几个，
  /// 一次导入补出五个分类的话，日志里会多出五行「新建了分类」，
  /// 把真正那条「导入了 40 笔」淹掉。批量场景统一传 false，
  /// 由调用方自己写一条汇总。
  Future<int> insert(CategoryModel category,
      {bool writeLog = false, int? nowMs}) {
    return _inTransaction<int>((CategoryDao dao) async {
      final int rows = await dao._db.insert('categories', category.toMap());
      if (writeLog) {
        await OperationLogDao(database: dao._db).write(
          OperationLogModel.create(
            action: OperationAction.create,
            targetType: OperationTarget.category,
            targetId: category.id,
            summary: OperationLogText.categoryCreated(
              category.name,
              category.type == CategoryType.expense ? '支出' : '收入',
            ),
            detail: OperationLogText.encodeDetail(<String, Object?>{
              'name': category.name,
              'type': category.type.value,
              'icon': category.icon,
              'sort_order': category.sortOrder,
            }),
            nowMs: nowMs,
          ),
        );
      }
      return rows;
    });
  }

  /// 改分类（V22 L11）。只把真的变了的字段写进日志。
  Future<int> update(CategoryModel category,
      {bool writeLog = false, int? nowMs}) {
    return _inTransaction<int>((CategoryDao dao) async {
      final CategoryModel? before =
          writeLog ? await dao.getById(category.id) : null;
      final int rows = await dao._db.update(
        'categories',
        category.toMap(),
        where: 'id = ?',
        whereArgs: <Object?>[category.id],
      );
      if (!writeLog || before == null || rows == 0) return rows;

      final List<String> fields = <String>[];
      if (before.name != category.name) fields.add('名称');
      if (before.icon != category.icon) fields.add('图标');
      if (before.type != category.type) fields.add('收支类型');
      if (before.sortOrder != category.sortOrder) fields.add('排序');
      // 归档走 [setArchived]，那里有自己的一句话；这里不重复报。
      if (fields.isEmpty) return rows;

      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.update,
          targetType: OperationTarget.category,
          targetId: category.id,
          summary: OperationLogText.categoryUpdated(before.name, fields),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'fields': fields,
            'before': <String, Object?>{
              'name': before.name,
              'icon': before.icon,
              'type': before.type.value,
            },
            'after': <String, Object?>{
              'name': category.name,
              'icon': category.icon,
              'type': category.type.value,
            },
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 归档 / 恢复（V22 L11）。
  Future<int> setArchived(
    String id,
    bool archived, {
    bool writeLog = false,
    int? nowMs,
  }) {
    return _inTransaction<int>((CategoryDao dao) async {
      final int rows = await dao._db.update(
        'categories',
        <String, Object?>{'is_archived': archived ? 1 : 0},
        where: 'id = ?',
        whereArgs: <Object?>[id],
      );
      if (!writeLog || rows == 0) return rows;
      final CategoryModel? row = await dao.getById(id);
      final String name = row?.name ?? '分类';
      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.update,
          targetType: OperationTarget.category,
          targetId: id,
          summary: OperationLogText.categoryArchived(name, archived),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'name': name,
            'is_archived': archived,
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 某个月里每个分类的「笔数 + 金额」，只统计支出与收入。
  ///
  /// 【为什么是一次 GROUP BY 而不是每格查一次】管理页一屏就有二十多个
  /// 分类，逐格查会打出二十多次往返，首帧必然可见地一格一格跳出来。
  /// 一次聚合回来再按 id 取，界面是同时出现的。
  ///
  /// 转账不参与：它没有分类，也不构成「这个分类花了多少」。
  /// 未分类流水（category_id 为 null）会被 GROUP BY 归成一行 key 为 null，
  /// 调用方按 null 取不到就自然忽略 —— 它们不属于任何一格。
  ///
  /// 返回值：分类 id -> (笔数, 金额合计)。区间左闭右开 [startMs, endMs)。
  Future<Map<String, CategoryUsage>> usageByCategory({
    required int startMs,
    required int endMs,
  }) async {
    final List<Map<String, Object?>> rows = await _db.rawQuery(
      'SELECT category_id AS cid, COUNT(*) AS n, SUM(amount) AS s '
      'FROM transactions '
      "WHERE type IN ('expense', 'income') "
      'AND category_id IS NOT NULL '
      'AND date >= ? AND date < ? '
      'GROUP BY category_id',
      <Object?>[startMs, endMs],
    );
    final Map<String, CategoryUsage> result = <String, CategoryUsage>{};
    for (final Map<String, Object?> row in rows) {
      final String? id = row['cid'] as String?;
      if (id == null) continue;
      result[id] = CategoryUsage(
        count: (row['n'] as num?)?.toInt() ?? 0,
        amountCents: (row['s'] as num?)?.toInt() ?? 0,
      );
    }
    return result;
  }

  /// 删除分类（V22 L11）。被交易引用时外键会拒绝，由调用方决定先迁移还是先禁止。
  ///
  /// 名字在删之前读一次：删掉以后就再也查不到它是「餐饮」还是「交通」，
  /// 日志里只剩一个 uuid 等于没写。
  Future<int> delete(String id, {bool writeLog = false, int? nowMs}) {
    return _inTransaction<int>((CategoryDao dao) async {
      final CategoryModel? before = writeLog ? await dao.getById(id) : null;
      final int rows = await dao._db
          .delete('categories', where: 'id = ?', whereArgs: <Object?>[id]);
      if (!writeLog || rows == 0) return rows;
      await OperationLogDao(database: dao._db).write(
        OperationLogModel.create(
          action: OperationAction.delete,
          targetType: OperationTarget.category,
          targetId: id,
          summary: OperationLogText.categoryDeleted(before?.name ?? '分类'),
          detail: OperationLogText.encodeDetail(<String, Object?>{
            'name': before?.name,
            'type': before?.type.value,
          }),
          nowMs: nowMs,
        ),
      );
      return rows;
    });
  }

  /// 有 [Database] 就开事务，只有 [Transaction] 时直接在其中执行。
  ///
  /// 同 [AccountDao.applyEdit]：写日志与改数据必须同生共死 ——
  /// UPDATE 成功而日志插入抛错时，整笔回滚才对得上账。
  Future<T> _inTransaction<T>(Future<T> Function(CategoryDao dao) body) {
    final DatabaseExecutor executor = _db;
    if (executor is Database) {
      return executor.transaction<T>(
        (Transaction txn) => body(CategoryDao(database: txn)),
      );
    }
    return body(this);
  }
}
