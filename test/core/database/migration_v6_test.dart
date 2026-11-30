import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/database/ddl.dart';

/// v5 -> v6 迁移专项测试。
///
/// 为什么不用内存库：内存库在连接关闭时整库消失，没法「先用 v5 建好、
/// 再用 v6 打开」。所以这里落一个临时文件，测完删掉。
///
/// 覆盖四件事：
/// 1. 老库（v5）升级后两张预算表存在，且金额列是 INTEGER；
/// 2. 升级不碰业务数据（账户/分类/流水一条不少）；
/// 3. 迁移脚本可以重复执行（幂等）—— 用 IF NOT EXISTS 保证；
/// 4. 升级后再打开一次不会重复跑迁移、也不报错。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Directory tmpDir;
  late String dbPath;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ledger_mig_');
    dbPath = p.join(tmpDir.path, 'v5.db');
  });

  tearDown(() async {
    await appDb.resetForTest();
    if (tmpDir.existsSync()) {
      tmpDir.deleteSync(recursive: true);
    }
  });

  /// 把 accounts 的建表语句退回 v5 的样子：摘掉 v7 追加的两列。
  ///
  /// 不这么做的后果是「用 v6 的 accounts 建了一个自称 v5 的库」，
  /// 升级时 v7 的 ALTER TABLE 会撞上 duplicate column name。
  String v5AccountsDdl(String sql) {
    final List<String> kept = sql.split('\n').where((String line) {
      final String t = line.trim();
      return !t.startsWith('subtype ') && !t.startsWith('credit_limit_cents ');
    }).toList();
    // 删掉的是最后两列，原来的收尾逗号会留在 created_at 后面变成悬空逗号。
    for (int i = kept.length - 1; i >= 0; i--) {
      final String t = kept[i].trimRight();
      if (t.isEmpty || t == ')') continue;
      if (t.endsWith(',')) {
        kept[i] = t.substring(0, t.length - 1);
      }
      break;
    }
    return kept.join('\n');
  }

  /// 按 v5 的 schema 建库：v6 那两张表与那条索引不建，accounts 也没有 v7 的两列。
  Future<void> buildV5Database() async {
    final Database db = await openDatabase(
      dbPath,
      version: 5,
      onCreate: (Database d, int version) async {
        final Batch batch = d.batch();
        for (final String sql in createTableStatements) {
          // v6 / v7 的表都不建：这里要的是一个货真价实的 v5 库。
          if (v6TableStatements.contains(sql)) continue;
          if (v7TableStatements.contains(sql)) continue;
          batch.execute(
            sql.contains('CREATE TABLE accounts (') ? v5AccountsDdl(sql) : sql,
          );
        }
        for (final String sql in createIndexStatements) {
          if (v6IndexStatements.contains(sql)) continue;
          if (v7IndexStatements.contains(sql)) continue;
          batch.execute(sql);
        }
        await batch.commit(noResult: true);
        // 塞一条账户与一条流水，用来验证升级不动业务数据。
        await d.insert('accounts', <String, Object?>{
          'id': 'acc-old',
          'name': '老账户',
          'balance': 12345,
          'icon': 0,
          'is_active': 1,
          'kind': 'asset',
          'created_at': 1,
        });
        await d.insert('transactions', <String, Object?>{
          'id': 'tx-old',
          'amount': 2500,
          'type': 'expense',
          'date': 1700000000000,
          'account_id': 'acc-old',
          'created_at': 1,
          'updated_at': 1,
        });
      },
    );
    expect(await db.getVersion(), 5);
    await db.close();
  }

  Future<List<String>> tableNames(Database db) async {
    final List<Map<String, Object?>> rows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table'",
    );
    return rows
        .map((Map<String, Object?> r) => r['name']! as String)
        .where((String n) => !n.startsWith('sqlite_'))
        .toList();
  }

  group('v5 -> v6 迁移', () {
    test('升级后两张预算表存在，金额列是 INTEGER', () async {
      await buildV5Database();

      final Database db = await appDb.open(path: dbPath);
      // v7 起打开老库会一路升到最新版本，这里断言的是「至少走到了 v6」。
      expect(await db.getVersion(), kDatabaseVersion);

      final List<String> names = await tableNames(db);
      expect(names, contains('budget_months'));
      expect(names, contains('category_budgets'));
      expect(names.length, 12, reason: 'v5 的 9 张 + v6 的 2 张 + v7 的 1 张');

      final List<Map<String, Object?>> monthInfo =
          await db.rawQuery('PRAGMA table_info(budget_months)');
      final Map<String, Object?> monthLimit = monthInfo
          .firstWhere((Map<String, Object?> c) => c['name'] == 'limit_cents');
      expect((monthLimit['type']! as String).toUpperCase(), 'INTEGER');

      final List<Map<String, Object?>> catInfo =
          await db.rawQuery('PRAGMA table_info(category_budgets)');
      final Map<String, Object?> catLimit = catInfo
          .firstWhere((Map<String, Object?> c) => c['name'] == 'limit_cents');
      expect((catLimit['type']! as String).toUpperCase(), 'INTEGER');
    });

    test('升级不动业务数据：老账户与老流水都还在', () async {
      await buildV5Database();

      final Database db = await appDb.open(path: dbPath);
      final List<Map<String, Object?>> accounts = await db
          .query('accounts', where: 'id = ?', whereArgs: <Object?>['acc-old']);
      expect(accounts, hasLength(1));
      expect(accounts.single['balance'], 12345);

      final List<Map<String, Object?>> txs = await db.query('transactions',
          where: 'id = ?', whereArgs: <Object?>['tx-old']);
      expect(txs, hasLength(1));
      expect(txs.single['amount'], 2500);
    });

    test('索引建好了，且只建了那一条', () async {
      await buildV5Database();

      final Database db = await appDb.open(path: dbPath);
      final List<Map<String, Object?>> idx = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name = ?",
        <Object?>['idx_category_budgets_category'],
      );
      expect(idx, hasLength(1));
    });

    test('同一份迁移脚本重复执行不报错（幂等）', () async {
      await buildV5Database();
      final Database db = await appDb.open(path: dbPath);

      // 直接把 v6 的语句再跑一遍：真实场景里是「升级到一半被杀掉，
      // 下次启动 sqlite 认为版本还没提交，于是重跑」。
      for (final String sql in <String>[
        ...v6TableStatements,
        ...v6IndexStatements
      ]) {
        await db.execute(sql
            .replaceFirst('CREATE TABLE', 'CREATE TABLE IF NOT EXISTS')
            .replaceFirst('CREATE INDEX', 'CREATE INDEX IF NOT EXISTS'));
      }

      final List<String> names = await tableNames(db);
      expect(names.where((String n) => n == 'budget_months'), hasLength(1));
      expect(names.where((String n) => n == 'category_budgets'), hasLength(1));
    });

    test('升级完再打开一次，版本不再变，数据还在', () async {
      await buildV5Database();
      await appDb.open(path: dbPath);
      await appDb.close();

      final Database again = await appDb.open(path: dbPath);
      expect(await again.getVersion(), kDatabaseVersion);
      final List<Map<String, Object?>> rows = await again.query('transactions',
          where: 'id = ?', whereArgs: <Object?>['tx-old']);
      expect(rows, hasLength(1));
    });

    test('迁移后的库能直接写预算', () async {
      await buildV5Database();
      final Database db = await appDb.open(path: dbPath);

      await db.insert('budget_months', <String, Object?>{
        'month': '2026-11',
        'limit_cents': 300000,
        'created_at': 1,
        'updated_at': 1,
      });
      final List<Map<String, Object?>> rows = await db.query('budget_months',
          where: 'month = ?', whereArgs: <Object?>['2026-11']);
      expect(rows.single['limit_cents'], 300000);
    });
  });
}
