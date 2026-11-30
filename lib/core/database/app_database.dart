import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'ddl.dart';
import 'seed_data.dart';

/// SQLite 数据库单例。
///
/// 设计要点（均已对照主文档 3.0 / 4.0 落地）：
/// 1. **单例 + 可注入路径**：生产环境用 getDatabasesPath()，测试注入 inMemoryDatabasePath。
/// 2. **外键强制开启**：SQLite 默认 foreign_keys = OFF，不显式打开则所有 REFERENCES 形同虚设。
/// 3. **版本化迁移**：openDatabase(version:) + onUpgrade，DDL 变更必须同步 migrationStatements。
/// 4. **首次创建才写种子数据**：onCreate 内执行，迁移时不重复插入。
/// 5. **打开后自检金额列类型**：金额从 REAL 改成 INTEGER 是不报错、只算错账的变更，
///    旧库必须在启动时被拦下，而不是等用户发现账对不上。
class AppDatabase {
  AppDatabase._();

  static final AppDatabase instance = AppDatabase._();

  static const String _tag = 'AppDatabase';

  Database? _db;
  String? _path;

  /// 已打开的数据库实例。未初始化时抛 StateError，避免静默返回 null 导致调用方到处判空。
  Database get db {
    final database = _db;
    if (database == null) {
      throw StateError(
          'AppDatabase 尚未初始化，请先 await AppDatabase.instance.open()');
    }
    return database;
  }

  /// 是否已打开。
  bool get isOpen => _db != null;

  /// 当前数据库文件绝对路径（内存库时为 inMemoryDatabasePath）。
  String? get path => _path;

  /// 打开数据库。
  ///
  /// [path] 为空时使用平台默认数据库目录下的 [kDatabaseFileName]；
  /// 测试传 [inMemoryDatabasePath] 即可，无需真实文件。
  /// 重复调用直接返回已有连接，不会重复打开。
  Future<Database> open({String? path}) async {
    final existing = _db;
    if (existing != null && existing.isOpen) {
      return existing;
    }

    final resolvedPath =
        path ?? p.join(await getDatabasesPath(), kDatabaseFileName);
    _path = resolvedPath;

    final database = await openDatabase(
      resolvedPath,
      version: kDatabaseVersion,
      onConfigure: _onConfigure,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );

    _db = database;
    await _assertMoneyColumns(database);
    debugPrint('[$_tag] opened at $resolvedPath (version $kDatabaseVersion)');
    return database;
  }

  /// 每次建立连接都要执行的前置配置。
  Future<void> _onConfigure(Database db) async {
    // 关键：不开启则 5 张表里的 REFERENCES 全部不生效。
    await db.execute('PRAGMA foreign_keys = ON');
  }

  /// 首次创建：建表 -> 建索引 -> 写种子数据。
  Future<void> _onCreate(Database db, int version) async {
    final batch = db.batch();
    for (final statement in createTableStatements) {
      batch.execute(statement);
    }
    for (final statement in createIndexStatements) {
      batch.execute(statement);
    }
    await batch.commit(noResult: true);

    await _seedInitialData(db);
    debugPrint('[$_tag] schema v$version created');
  }

  /// 版本升级：按 migrationStatements 逐级执行，缺失的版本直接报错而不是静默跳过。
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    for (var v = oldVersion + 1; v <= newVersion; v++) {
      final statements = migrationStatements[v];
      if (statements == null) {
        throw StateError('缺少 v$v 的迁移脚本：无法从 v$oldVersion 升级到 v$newVersion');
      }
      for (final statement in statements) {
        await _executeMigrationStatement(db, statement);
      }
      debugPrint('[$_tag] migrated to v$v');
    }
  }

  /// 执行一条迁移语句，已经做过的直接跳过。
  ///
  /// 【为什么不能一条条硬跑】迁移可能在「跑到一半被杀掉」之后重跑：
  /// sqlite 只在事务提交时才写 user_version，进程被杀时版本号还停在旧值，
  /// 下次启动会把同一批语句再跑一遍。`ALTER TABLE ADD COLUMN` 撞上已有列
  /// 会直接报 duplicate column name，用户的 App 从此打不开 ——
  /// 而这不是「极端情况」，是每个升级到一半被系统杀掉的后台进程都会遇到的事。
  ///
  /// 所以三类语句都做成可重入：建表 / 建索引补 IF NOT EXISTS，
  /// 加列先查一遍表结构。其余语句（将来可能出现的数据搬运）原样执行，
  /// 写的时候要自己保证可重入。
  Future<void> _executeMigrationStatement(Database db, String statement) async {
    final String sql = statement.trim();
    final String upper = sql.toUpperCase();

    final RegExpMatch? alter = RegExp(
      r'^ALTER TABLE (\w+) ADD COLUMN (\w+)',
      caseSensitive: false,
    ).firstMatch(sql);
    if (alter != null) {
      final String table = alter.group(1)!;
      final String column = alter.group(2)!;
      final List<Map<String, Object?>> info =
          await db.rawQuery('PRAGMA table_info($table)');
      if (info.any((Map<String, Object?> c) => c['name'] == column)) return;
      await db.execute(sql);
      return;
    }

    if (upper.startsWith('CREATE TABLE')) {
      await db.execute(
        sql.replaceFirst('CREATE TABLE', 'CREATE TABLE IF NOT EXISTS'),
      );
      return;
    }
    if (upper.startsWith('CREATE INDEX')) {
      await db.execute(
        sql.replaceFirst('CREATE INDEX', 'CREATE INDEX IF NOT EXISTS'),
      );
      return;
    }
    await db.execute(sql);
  }

  /// 金额列类型自检。
  ///
  /// SQLite 是动态类型，把 REAL 列当 INTEGER 写进去不会报错，只会静默存成浮点，
  /// 于是所有按分计算的逻辑全部失真。这里在打开后立刻校验，宁可启动失败。
  Future<void> _assertMoneyColumns(Database db) async {
    for (final entry in expectedColumnTypes.entries) {
      final table = entry.key;
      final info = await db.rawQuery('PRAGMA table_info($table)');
      if (info.isEmpty) {
        throw StateError('数据库 schema 不匹配：缺少表 $table。请删除本地数据库文件后重启。');
      }
      for (final column in entry.value.entries) {
        final row = info.where((c) => c['name'] == column.key).toList();
        if (row.isEmpty) {
          throw StateError(
              '数据库 schema 不匹配：表 $table 缺少列 ${column.key}。请删除本地数据库文件后重启。');
        }
        final actual = (row.first['type'] as String?)?.toUpperCase() ?? '';
        if (actual != column.value) {
          throw StateError(
            '数据库 schema 不匹配：$table.${column.key} 期望 ${column.value}（金额以「分」存储），实际 $actual。'
            '本地存在旧版（REAL 金额）数据库，请删除 ${_path ?? kDatabaseFileName} 后重启。',
          );
        }
      }
    }
  }

  /// 写入初始账户与分类。
  Future<void> _seedInitialData(Database db) async {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final batch = db.batch();
    for (final row in buildSeedAccountRows(nowMs: nowMs)) {
      batch.insert('accounts', row);
    }
    for (final row in buildSeedCategoryRows()) {
      batch.insert('categories', row);
    }
    await batch.commit(noResult: true);
    debugPrint(
        '[$_tag] seeded ${seedAccounts.length} accounts, ${seedCategories.length} categories');
  }

  /// 关闭连接。替换数据库文件（云端恢复）前必须调用。
  Future<void> close() async {
    final database = _db;
    if (database == null) return;
    await database.close();
    _db = null;
    debugPrint('[$_tag] closed');
  }

  /// 仅供测试：关闭并清空引用。
  @visibleForTesting
  Future<void> resetForTest() async {
    await close();
    _path = null;
  }
}
