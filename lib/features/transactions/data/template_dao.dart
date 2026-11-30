import 'package:sqflite/sqflite.dart';

import '../../../core/database/app_database.dart';
import 'models/template_model.dart';

/// 快捷模板读写（指令 22）。
class TemplateDao {
  TemplateDao({Database? database}) : _injected = database;

  final Database? _injected;

  Database get _db => _injected ?? AppDatabase.instance.db;

  /// 全部模板。排序规则：手工 sort_order 优先，其次用得多（use_count 高）的。
  ///
  /// 为什么把 use_count 放进排序：模板会越建越多，但真正常用的就那两三个；
  /// 让常用的自然浮到前面，用户就不必滑。
  Future<List<TemplateModel>> getAll() async {
    final rows = await _db.query(
      'templates',
      orderBy: 'sort_order ASC, use_count DESC, created_at ASC',
    );
    return rows.map(TemplateModel.fromMap).toList(growable: false);
  }

  /// 模板总数（家底页用）。
  Future<int> count() async {
    final rows = await _db.rawQuery('SELECT COUNT(*) AS c FROM templates');
    return (rows.first['c'] as num?)?.toInt() ?? 0;
  }

  Future<TemplateModel?> getById(String id) async {
    final rows = await _db.query(
      'templates',
      where: 'id = ?',
      whereArgs: <Object?>[id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return TemplateModel.fromMap(rows.first);
  }

  Future<void> insert(TemplateModel template) async {
    await _db.insert('templates', template.toMap());
  }

  Future<void> update(TemplateModel template) async {
    await _db.update(
      'templates',
      template.toMap(),
      where: 'id = ?',
      whereArgs: <Object?>[template.id],
    );
  }

  Future<void> delete(String id) async {
    await _db.delete('templates', where: 'id = ?', whereArgs: <Object?>[id]);
  }

  /// 用一次就记一次，供排序使用。
  ///
  /// 直接 `use_count = use_count + 1` 而不是先读再写：
  /// 读改写会在并发点按两次时丢掉一次计数。
  Future<void> incrementUseCount(String id) async {
    await _db.rawUpdate(
      'UPDATE templates SET use_count = use_count + 1 WHERE id = ?',
      <Object?>[id],
    );
  }
}
