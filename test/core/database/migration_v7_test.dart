import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/database/ddl.dart';

/// v6 -> v7 迁移专项测试。
///
/// 这一版加了两样东西：accounts 的两个新列（subtype / credit_limit_cents）
/// 和一张新表 operation_logs。它们各自有一个容易翻车的点：
///
/// 1. **加列只能加在末尾**。ALTER TABLE ADD COLUMN 没有「插到第几列」这种说法，
///    新装的库如果按 DDL 顺序建，升级的库按迁移顺序加，两边的列序会不一样，
///    而 PRAGMA table_info 是按列序返回的 —— 所以 DDL 里也必须把新列放最后。
/// 2. **迁移可能重跑**。sqlite 只在事务提交时才写 user_version，
///    升级到一半被系统杀掉，下次启动会把同一批语句再跑一遍，
///    ALTER TABLE 撞上已有列直接报 duplicate column name，App 从此打不开。
///
/// 另外这里还钉住一条业务口径：升级不能改变任何已有账户的净值。
/// 净值只认 kind，新加的 subtype 默认落 'cash'，不动 kind。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Directory tmpDir;
  late String dbPath;

  setUp(() async {
    tmpDir = await Directory.systemTemp.createTemp('ledger_mig7_');
    dbPath = p.join(tmpDir.path, 'v6.db');
  });

  tearDown(() async {
    await appDb.resetForTest();
    if (tmpDir.existsSync()) {
      tmpDir.deleteSync(recursive: true);
    }
  });

  /// 把 accounts 的建表语句退回 v6 的样子：摘掉 v7 追加的两列。
  String v6AccountsDdl(String sql) {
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

  /// 按 v6 的 schema 建库：v7 的那张表、两条索引与两个列都不建。
  Future<void> buildV6Database() async {
    final Database db = await openDatabase(
      dbPath,
      version: 6,
      onCreate: (Database d, int version) async {
        final Batch batch = d.batch();
        for (final String sql in createTableStatements) {
          if (v7TableStatements.contains(sql)) continue;
          batch.execute(
            sql.contains('CREATE TABLE accounts (') ? v6AccountsDdl(sql) : sql,
          );
        }
        for (final String sql in createIndexStatements) {
          if (v7IndexStatements.contains(sql)) continue;
          batch.execute(sql);
        }
        await batch.commit(noResult: true);
        // 一个资产账户 + 一个负债账户：用来验证升级后净值口径没被碰过。
        await d.insert('accounts', <String, Object?>{
          'id': 'acc-asset',
          'name': '招商银行',
          'balance': 100000,
          'icon': 'bank',
          'is_active': 1,
          'kind': 'asset',
          'created_at': 1,
        });
        await d.insert('accounts', <String, Object?>{
          'id': 'acc-liability',
          'name': '信用卡',
          'balance': 30000,
          'icon': 'card',
          'is_active': 1,
          'kind': 'liability',
          'created_at': 1,
        });
      },
    );
    expect(await db.getVersion(), 6);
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

  group('v6 -> v7 迁移', () {
    test('升级后 accounts 多两列，operation_logs 建好，版本是 8', () async {
      await buildV6Database();

      final Database db = await appDb.open(path: dbPath);
      // v7 建 operation_logs，v8 补账单周期两列：一路升到当前版本。
      expect(await db.getVersion(), kDatabaseVersion);

      final List<String> names = await tableNames(db);
      expect(names, contains('operation_logs'));
      expect(names.length, 12, reason: 'v6 的 11 张 + v7 的 1 张');

      final List<Map<String, Object?>> info =
          await db.rawQuery('PRAGMA table_info(accounts)');
      final List<String> columns =
          info.map((Map<String, Object?> c) => c['name']! as String).toList();
      expect(columns, contains('subtype'));
      expect(columns, contains('credit_limit_cents'));
      // 新列必须在末尾：升级的库与新建的库列序要一致。
      expect(columns.last, 'credit_limit_cents');
      expect(columns[columns.length - 2], 'subtype');
    });

    test('升级不改净值：老账户落成现金 / 无额度，kind 一动没动', () async {
      await buildV6Database();

      final Database db = await appDb.open(path: dbPath);
      final List<Map<String, Object?>> rows = await db.query(
        'accounts',
        orderBy: 'id ASC',
      );
      expect(rows, hasLength(2));
      for (final Map<String, Object?> row in rows) {
        expect(row['subtype'], 'cash', reason: '旧账户一律落成现金，这是最不容易误判的类型');
        expect(row['credit_limit_cents'], 0, reason: '没设过额度就是 0，不是 null');
      }
      // 净值口径只认 kind：资产 +1000.00、负债 -300.00 => 700.00
      final Map<String, Object?> asset = rows.firstWhere(
        (Map<String, Object?> r) => r['id'] == 'acc-asset',
      );
      final Map<String, Object?> liability = rows.firstWhere(
        (Map<String, Object?> r) => r['id'] == 'acc-liability',
      );
      expect(asset['kind'], 'asset');
      expect(liability['kind'], 'liability');
      expect(asset['balance'], 100000);
      expect(liability['balance'], 30000);
    });

    test('v7 的语句重复执行不报错（升级到一半被杀掉再重跑）', () async {
      await buildV6Database();
      final Database db = await appDb.open(path: dbPath);

      // 直接再跑一遍 v7 的全部语句。守卫在 _onUpgrade 里，
      // 所以这里按同样的规则手工跳过已存在的部分。
      for (final String sql in migrationStatements[7]!) {
        final RegExpMatch? alter = RegExp(
          r'^ALTER TABLE (\w+) ADD COLUMN (\w+)',
          caseSensitive: false,
        ).firstMatch(sql);
        if (alter != null) {
          final List<Map<String, Object?>> info =
              await db.rawQuery('PRAGMA table_info(${alter.group(1)})');
          if (info
              .any((Map<String, Object?> c) => c['name'] == alter.group(2))) {
            continue;
          }
        }
        await db.execute(sql
            .replaceFirst('CREATE TABLE', 'CREATE TABLE IF NOT EXISTS')
            .replaceFirst('CREATE INDEX', 'CREATE INDEX IF NOT EXISTS'));
      }

      final List<String> names = await tableNames(db);
      expect(names.where((String n) => n == 'operation_logs'), hasLength(1));
      final List<Map<String, Object?>> info =
          await db.rawQuery('PRAGMA table_info(accounts)');
      expect(
        info.where((Map<String, Object?> c) => c['name'] == 'subtype'),
        hasLength(1),
      );
    });

    test('重复打开同一个库不会重复跑迁移', () async {
      await buildV6Database();
      await appDb.open(path: dbPath);
      await appDb.close();

      final Database again = await appDb.open(path: dbPath);
      expect(await again.getVersion(), kDatabaseVersion);
      final List<String> names = await tableNames(again);
      expect(names.where((String n) => n == 'operation_logs'), hasLength(1));
    });

    test('operation_logs 的 amount_cents 是 INTEGER', () async {
      await buildV6Database();
      final Database db = await appDb.open(path: dbPath);

      final List<Map<String, Object?>> info =
          await db.rawQuery('PRAGMA table_info(operation_logs)');
      final Map<String, Object?> amount = info
          .firstWhere((Map<String, Object?> c) => c['name'] == 'amount_cents');
      expect((amount['type']! as String).toUpperCase(), 'INTEGER');

      // accounts 的新金额列也必须是 INTEGER。
      final List<Map<String, Object?>> accInfo =
          await db.rawQuery('PRAGMA table_info(accounts)');
      final Map<String, Object?> limit = accInfo.firstWhere(
          (Map<String, Object?> c) => c['name'] == 'credit_limit_cents');
      expect((limit['type']! as String).toUpperCase(), 'INTEGER');
    });

    test('迁移后的库能直接写日志与信用额度', () async {
      await buildV6Database();
      final Database db = await appDb.open(path: dbPath);

      await db.insert('operation_logs', <String, Object?>{
        'id': 'log-1',
        'action': 'create',
        'target_type': 'transaction',
        'target_id': 'tx-1',
        'summary': '记了一笔支出 ￥35.00 · 餐饮 · 微信钱包',
        'amount_cents': 3500,
        'created_at': 1,
      });
      final List<Map<String, Object?>> logs = await db.query('operation_logs');
      expect(logs.single['amount_cents'], 3500);

      await db.update(
        'accounts',
        <String, Object?>{'subtype': 'credit', 'credit_limit_cents': 2000000},
        where: 'id = ?',
        whereArgs: <Object?>['acc-liability'],
      );
      final List<Map<String, Object?>> acc = await db.query(
        'accounts',
        where: 'id = ?',
        whereArgs: <Object?>['acc-liability'],
      );
      expect(acc.single['subtype'], 'credit');
      expect(acc.single['credit_limit_cents'], 2000000);
    });
  });
}
