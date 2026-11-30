import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/database/ddl.dart';
import 'package:ledger/core/database/seed_data.dart';

void main() {
  // sqflite 依赖平台通道，纯 Dart 单测跑不起来。
  // sqflite_common_ffi 用桌面端 FFI 实现替代，让 DAO/建表逻辑可以在 flutter test 里跑。
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;

  tearDown(() async {
    await db.resetForTest();
  });

  group('AppDatabase 初始化', () {
    test('open() 后 isOpen 为 true，重复 open 返回同一连接', () async {
      expect(db.isOpen, isFalse);

      final first = await db.open(path: inMemoryDatabasePath);
      expect(db.isOpen, isTrue);

      final second = await db.open(path: inMemoryDatabasePath);
      expect(identical(first, second), isTrue, reason: '重复 open 不应新建连接');
    });

    test('未初始化时访问 db 抛 StateError 而不是返回 null', () async {
      expect(() => db.db, throwsStateError);
    });

    test('close() 后 isOpen 为 false，再次 open 可重新连接', () async {
      await db.open(path: inMemoryDatabasePath);
      await db.close();
      expect(db.isOpen, isFalse);

      await db.open(path: inMemoryDatabasePath);
      expect(db.isOpen, isTrue);
    });
  });

  group('表结构', () {
    test('11 张核心表全部创建成功', () async {
      final database = await db.open(path: inMemoryDatabasePath);

      final rows = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'android_%' ORDER BY name",
      );
      final names = rows.map((r) => r['name'] as String).toList();

      expect(
        names,
        containsAll(<String>[
          'accounts',
          'categories',
          'projects',
          'transactions',
          'sync_logs',
          // 指令 22 的三张新表
          'templates',
          'recurring_plans',
          'snapshots',
          // 指令 23 的待确认草稿表
          'recurring_drafts',
          // v6 的两张预算表
          'budget_months',
          'category_budgets',
          // v7 的本地操作日志
          'operation_logs',
        ]),
      );
      expect(names.length, 12, reason: '除 sqflite 内部表外应恰好 12 张业务表');
    });

    test('索引全部创建成功', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final rows = await database.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%' ORDER BY name",
      );
      final names = rows.map((r) => r['name'] as String).toList();
      expect(names.length, createIndexStatements.length);
      expect(names, contains('idx_transactions_date'));
      expect(names, contains('idx_transactions_project'));
    });

    test('accounts 表列定义与 DDL 一致', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final info = await database.rawQuery('PRAGMA table_info(accounts)');
      final columns = info.map((r) => r['name'] as String).toList();
      expect(columns, <String>[
        'id',
        'name',
        'balance',
        'icon',
        'is_active',
        // v3：资产 / 负债，决定余额在净资产里是加还是减
        'kind',
        'created_at',
        // v7：账户子类型与信用卡额度。追加在末尾 —— ALTER TABLE 只能往后加，
        // 这样新装的库和升级上来的库列序才一致。
        'subtype',
        'credit_limit_cents',
        // v8：信用卡账单日 / 还款日（1~28，0 = 没设）。
        'bill_day',
        'due_day',
      ]);
    });

    test('transactions 表包含全部 AI 预留字段', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final info = await database.rawQuery('PRAGMA table_info(transactions)');
      final columns = info.map((r) => r['name'] as String).toList();
      expect(
          columns, containsAll(<String>['source_type', 'raw_input', 'tags']));
    });

    test('三个金额列都是 INTEGER（分），不是 REAL', () async {
      final database = await db.open(path: inMemoryDatabasePath);

      for (final entry in expectedColumnTypes.entries) {
        final info = await database.rawQuery('PRAGMA table_info(${entry.key})');
        for (final column in entry.value.entries) {
          final row = info.firstWhere((c) => c['name'] == column.key);
          expect(
            (row['type'] as String).toUpperCase(),
            column.value,
            reason: '${entry.key}.${column.key} 必须存「分」',
          );
        }
      }
    });

    test('金额列写入后读回是 int 而不是 double', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final now = DateTime.now().millisecondsSinceEpoch;

      await database.insert('accounts', <String, Object?>{
        'id': 'acc-money',
        'name': '测试账户',
        'balance': 12345,
        'icon': null,
        'is_active': 1,
        'created_at': now,
      });
      final row = (await database.query('accounts',
              where: 'id = ?', whereArgs: <Object?>['acc-money']))
          .first;

      expect(row['balance'], isA<int>());
      expect(row['balance'], 12345);
      expect(row['balance'], isNot(isA<double>()));
    });
  });

  group('约束生效', () {
    test('外键约束已开启（PRAGMA foreign_keys = 1）', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final result = await database.rawQuery('PRAGMA foreign_keys');
      expect(result.first.values.first, 1);
    });

    test('插入不存在的 category_id 被外键拒绝', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final now = DateTime.now().millisecondsSinceEpoch;

      expect(
        () => database.insert('transactions', <String, Object?>{
          'id': 'tx-bad-fk',
          'amount': 1,
          'type': 'expense',
          'category_id': 'not-exist-category',
          'account_id': null,
          'target_account_id': null,
          'project_id': null,
          'date': now,
          'note': null,
          'source_type': 'manual',
          'raw_input': null,
          'tags': null,
          'created_at': now,
          'updated_at': now,
        }),
        throwsA(isA<DatabaseException>()),
      );
    });

    test('非法 type 值被 CHECK 约束拒绝', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final now = DateTime.now().millisecondsSinceEpoch;
      expect(
        () => database.insert('transactions', <String, Object?>{
          'id': 'tx-bad-type',
          'amount': 1,
          'type': 'refund',
          'category_id': null,
          'account_id': null,
          'target_account_id': null,
          'project_id': null,
          'date': now,
          'note': null,
          'source_type': 'manual',
          'raw_input': null,
          'tags': null,
          'created_at': now,
          'updated_at': now,
        }),
        throwsA(isA<DatabaseException>()),
      );
    });
  });

  group('种子数据', () {
    test('默认账户写入 4 条且名称正确', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final rows = await database.query('accounts', orderBy: 'name');
      expect(rows.length, seedAccounts.length);
      final names = rows.map((r) => r['name'] as String).toSet();
      expect(names, <String>{'微信钱包', '支付宝', '招商银行', '现金'});
    });

    test('默认账户默认启用、余额为 0 分', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final rows = await database.query('accounts');
      for (final row in rows) {
        expect(row['is_active'], 1);
        expect(row['balance'], 0, reason: '余额以「分」存，种子账户应为整数 0');
        expect(row['created_at'], isA<int>());
        expect(row['icon'], isNotNull);
      }
    });

    test('默认分类写入且收支类型齐全', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final rows = await database.query('categories');
      expect(rows.length, seedCategories.length);

      final expense = rows.where((r) => r['type'] == 'expense').length;
      final income = rows.where((r) => r['type'] == 'income').length;
      expect(expense, greaterThan(0));
      expect(income, greaterThan(0));

      final names = rows.map((r) => r['name'] as String).toSet();
      expect(names, containsAll(<String>['餐饮', '交通', '进货/材料', '摊位费', '工资']));
    });

    test('种子 id 唯一（无重复主键）', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      final accounts = await database.rawQuery('SELECT id FROM accounts');
      final ids = accounts.map((r) => r['id'] as String).toList();
      expect(ids.toSet().length, ids.length);
    });

    test('不预置任何交易与项目', () async {
      final database = await db.open(path: inMemoryDatabasePath);
      expect((await database.query('transactions')).length, 0);
      expect((await database.query('projects')).length, 0);
    });

    test('重新 open（非 onCreate）不会重复写种子数据', () async {
      await db.open(path: inMemoryDatabasePath);
      final first = (await db.db.query('accounts')).length;
      await db.close();
      await db.open(path: inMemoryDatabasePath);
      final second = (await db.db.query('accounts')).length;
      expect(second, first);
    });
  });
}
