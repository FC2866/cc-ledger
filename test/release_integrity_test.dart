// 发布完整性测试（Release Integrity）。
//
// 这个文件守护的不是「功能对不对」，而是「发出去的包还能不能读回自己的数据」。
//
// 为什么需要它：下面这些值一旦被改动，App 编译照样通过、测试照样绿、
// 用户装上去也照样能用 —— 直到某天他换手机恢复备份，发现备份打不开。
// 那时数据已经只剩云端那一份加密文件，而解密它的常量已经被改掉了。
//
// 三类被守护的东西：
//   1. 持久化契约 —— toMap/fromMap 的键名、枚举落库的字符串值。
//      改它们等于给老库判死刑（老库的 'expense' 读不进新枚举）。
//   2. 备份格式契约 —— tableOrder、header 键、加密文件头布局。
//      改它们等于让所有历史备份文件失效。
//   3. 打包配置 —— 权限、应用名、ATS、混淆保留规则。
//      改它们不会报错，只会让某台设备上某个功能静默失效。

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' show HMac, KeyParameter, SHA256Digest;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/core/backup/backup_data_engine.dart';
import 'package:ledger/core/crypto/aes_security_helper.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/database/ddl.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 从 CREATE TABLE 语句里抠出列名。
///
/// 只认「行首第一个 token 是列名」这一种写法 —— 够用，且一旦 DDL 改成
/// 别的排版会立刻抛错，不会静默漏检。
Set<String> _columnsOfDdl(String statement) {
  final int open = statement.indexOf('(');
  final int close = statement.lastIndexOf(')');
  expect(open, greaterThan(0), reason: '建表语句必须带括号：$statement');
  expect(close, greaterThan(open));
  final String body = statement.substring(open + 1, close);
  final Set<String> out = <String>{};
  for (final String rawLine in body.split('\n')) {
    final String line = rawLine.trim();
    if (line.isEmpty) continue;
    // SQL 行注释不是列。给新列写说明时 DDL 里会出现 '-- xxx' 这样的行，
    // 它的第一个 token 是 '--'、不含大写字母，两条既有规则都拦不住，
    // 会被当成列名混进集合 —— v4 的 break_even_basis 就是这么被抓出来的。
    if (line.startsWith('--')) continue;
    // 表级约束（PRIMARY KEY(...) / FOREIGN KEY(...) / UNIQUE(...)）不是列。
    final String head = line.split(RegExp(r'\s+')).first;
    if (head.toUpperCase() == head && head.contains(RegExp('[A-Z]'))) continue;
    out.add(head);
  }
  return out;
}

/// 取某张表的建表语句。
String _ddlOf(String table) {
  for (final String statement in createTableStatements) {
    if (statement.contains('CREATE TABLE $table (')) return statement;
  }
  fail('DDL 里找不到表 $table');
}

/// 读仓库根目录下的文件，按 UTF-8 解码。
///
/// flutter test 的工作目录是包根，所以相对路径直接可用。
String _readRepoFile(String relativePath) {
  final File file = File(relativePath);
  expect(file.existsSync(), isTrue, reason: '缺少文件：$relativePath');
  return file.readAsStringSync(encoding: utf8);
}

void main() {
  // ============================================================
  // 一、持久化契约：模型的 map 键名
  // ============================================================
  //
  // 这些键名直接就是 SQLite 的列名。改一个字母，老用户的库就变成
  // 「有一列读不出来」——SQLite 不报错，只是那个字段变成 null，
  // 表现为余额归零、备注消失、分类丢失。所以逐个写死。

  group('模型序列化键名固定（改一个字母 = 老库读不出来）', () {
    test('AccountModel 的键集合与 accounts 表列名完全一致', () {
      final AccountModel model = AccountModel.fromMap(<String, Object?>{
        'id': 'acc-1',
        'name': '微信钱包',
        'balance': 12345,
        'icon': 'wallet',
        'is_active': 1,
        'created_at': 1700000000000,
      });

      expect(model.toMap().keys.toSet(), <String>{
        'id',
        'name',
        'balance',
        'icon',
        'is_active',
        'kind',
        'created_at',
        // v7：账户子类型与信用卡额度
        'subtype',
        'credit_limit_cents',
        // v8：信用卡账单日与还款日
        'bill_day',
        'due_day',
      });
      expect(model.toMap().keys.toSet(), _columnsOfDdl(_ddlOf('accounts')));
    });

    test('CategoryModel 的键集合与 categories 表列名完全一致', () {
      final CategoryModel model = CategoryModel.fromMap(<String, Object?>{
        'id': 'cat-food',
        'name': '吃饭',
        'type': 'expense',
        'icon': 'food',
        'sort_order': 3,
      });

      expect(model.toMap().keys.toSet(), <String>{
        'id',
        'name',
        'type',
        'icon',
        'sort_order',
        'is_archived',
      });
      expect(model.toMap().keys.toSet(), _columnsOfDdl(_ddlOf('categories')));
    });

    test('ProjectModel 的键集合与 projects 表列名完全一致', () {
      final ProjectModel model = ProjectModel.fromMap(<String, Object?>{
        'id': 'prj-1',
        'name': '夜市摆摊',
        'initial_investment': 500000,
        'status': 'active',
        'include_in_global': 0,
        'created_at': 1700000000000,
      });

      expect(model.toMap().keys.toSet(), <String>{
        'id',
        'name',
        'initial_investment',
        'budget_cents',
        'profit_target_cents',
        'status',
        'include_in_global',
        'break_even_basis',
        'created_at',
      });
      expect(model.toMap().keys.toSet(), _columnsOfDdl(_ddlOf('projects')));
      // v4 的键必须落成合法默认值：老库升级时只有 DEFAULT，没有回填脚本。
      expect(model.breakEvenBasis, BreakEvenBasis.fixed);
    });

    test('TransactionModel 的键集合与 transactions 表列名完全一致', () {
      final TransactionModel model = TransactionModel.fromMap(<String, Object?>{
        'id': 'tx-1',
        'amount': 2580,
        'type': 'expense',
        'category_id': 'cat-food',
        'account_id': 'acc-1',
        'target_account_id': null,
        'project_id': null,
        'date': 1700000000000,
        'note': '午饭',
        'source_type': 'manual',
        'raw_input': '25.8',
        'tags': '["午餐","工作日"]',
        'created_at': 1700000000000,
        'updated_at': 1700000000000,
      });

      expect(model.toMap().keys.toSet(), <String>{
        'id',
        'amount',
        'type',
        'category_id',
        'account_id',
        'target_account_id',
        'project_id',
        'date',
        'note',
        'source_type',
        'raw_input',
        'tags',
        'created_at',
        'updated_at',
      });
      expect(model.toMap().keys.toSet(), _columnsOfDdl(_ddlOf('transactions')));
    });

    test('四个模型的 map 键互不越界（toMap 的键必须都是本表列）', () {
      // 防止复制粘贴事故：把 accounts 的 toMap 贴到 projects 里，
      // 键集合会多出 'balance' 而少掉 'initial_investment'。
      final Set<String> allColumns = <String>{
        ..._columnsOfDdl(_ddlOf('accounts')),
        ..._columnsOfDdl(_ddlOf('categories')),
        ..._columnsOfDdl(_ddlOf('projects')),
        ..._columnsOfDdl(_ddlOf('transactions')),
      };

      final TransactionModel tx = TransactionModel.fromMap(<String, Object?>{
        'id': 'tx-1',
        'amount': 100,
        'type': 'expense',
        'date': 1,
        'created_at': 1,
        'updated_at': 1,
      });
      expect(allColumns.containsAll(tx.toMap().keys), isTrue);
    });

    test('TransactionModel 往返后 tags 与金额都不失真', () {
      final TransactionModel origin =
          TransactionModel.fromMap(<String, Object?>{
        'id': 'tx-round',
        'amount': 999999999,
        'type': 'income',
        'category_id': 'cat-salary',
        'account_id': 'acc-1',
        'target_account_id': null,
        'project_id': 'prj-1',
        'date': 1700000000123,
        'note': '年终奖 · 税后',
        'source_type': 'ai_voice',
        'raw_input': '九千九百九十九万九千九百九十九',
        'tags': '["奖金","2026"]',
        'created_at': 1700000000123,
        'updated_at': 1700000000456,
      });

      final TransactionModel back = TransactionModel.fromMap(origin.toMap());

      expect(back.amountCents, 999999999);
      expect(back.type, TransactionType.income);
      expect(back.sourceType, TransactionSource.aiVoice);
      expect(back.tags, <String>['奖金', '2026']);
      expect(back.note, '年终奖 · 税后');
      expect(back.date, 1700000000123);
      expect(back.updatedAt, 1700000000456);
    });
  });

  // ============================================================
  // 二、枚举落库的字符串值
  // ============================================================
  //
  // 枚举的 name（expense）和 value（expense）现在是同一个字符串，
  // 正因为如此，改起来毫无痛感 —— 改完编译通过、新库正常，
  // 只有老库里那条 'system_adjustment' 会在读取时静默变成 manual。

  group('枚举落库值固定（老库里的字符串必须还能读进来）', () {
    test('TransactionType 落库值为 expense / income / transfer', () {
      expect(
        TransactionType.values.map((TransactionType t) => t.value).toList(),
        <String>['expense', 'income', 'transfer'],
      );
      // DDL 的 CHECK 约束是第二道闸：两边不一致时插入会直接失败。
      expect(_ddlOf('transactions'),
          contains("CHECK(type IN ('expense', 'income', 'transfer'))"));
    });

    test('TransactionSource 前四项落库值固定（老库里的字符串必须还能读进来）', () {
      // 【为什么是子集断言而不是全集】V14 加了 sample 这一档，往后还会加。
      // 把集合写死会让「加一档来源」变成「改一条测试」，而真正要守的是：
      // 这四串必须原样存在、顺序不变，老库按值读回才不会错位。
      expect(
        TransactionSource.values
            .map((TransactionSource s) => s.value)
            .take(4)
            .toList(),
        <String>['manual', 'ai_ocr', 'ai_voice', 'system_adjustment'],
      );
      // 平账生成的流水靠这个值被识别出来，读错就等于用户看到的账目
      // 里混进了「不知道从哪来的钱」。
      expect(TransactionSource.fromValue('system_adjustment'),
          TransactionSource.systemAdjustment);
    });

    test('CategoryType 落库值为 expense / income', () {
      expect(
        CategoryType.values.map((CategoryType t) => t.value).toList(),
        <String>['expense', 'income'],
      );
      expect(_ddlOf('categories'),
          contains("CHECK(type IN ('expense', 'income'))"));
    });

    test('ProjectStatus 落库值为 active / archived', () {
      expect(
        ProjectStatus.values.map((ProjectStatus s) => s.value).toList(),
        <String>['active', 'archived'],
      );
      expect(_ddlOf('projects'),
          contains("CHECK(status IN ('active', 'archived'))"));
    });

    test('未知来源值退回 manual 而不是崩溃', () {
      // 未来版本可能新增来源（比如 ai_receipt）。老版本读到不认识的值
      // 必须还能打开账本 —— 崩溃等于用户的账全没了。
      expect(TransactionSource.fromValue('ai_receipt_future'),
          TransactionSource.manual);
    });
  });

  // ============================================================
  // 三、DDL 与 schema 版本
  // ============================================================

  group('数据库 schema 契约', () {
    test('schema 版本与迁移脚本一一对应', () {
      expect(kDatabaseVersion, 8);
      // 每个版本号都必须有对应脚本，且不能有超出当前版本的脚本 ——
      // 缺脚本 = 老用户升级时直接崩；多脚本 = 有人改了版本号却忘了测试。
      expect(migrationStatements.keys.toSet(), <int>{2, 3, 4, 5, 6, 7, 8},
          reason: 'v2 加了 categories.is_archived；v3 加了账户性质、项目预算 / 利润目标'
              '和三张新表；v4 加了项目的回本口径；v5 加了周期账单待确认草稿表；'
              'v6 加了月度总预算与分类预算两张表；v7 加了账户子类型 / 信用额度与操作日志表；'
              'v8 加了信用卡账单日 / 还款日两列。'
              '加迁移必须先升 kDatabaseVersion。');
      expect(migrationStatements[2], isNotEmpty);
      expect(
        migrationStatements[2]!.join(' '),
        contains('is_archived'),
        reason: 'v2 的迁移内容必须是给 categories 补归档列',
      );
      expect(migrationStatements[3], isNotEmpty);
      final String v3 = migrationStatements[3]!.join(' ');
      expect(v3, contains('kind'), reason: 'v3 必须给 accounts 补 kind');
      expect(v3, contains('budget_cents'), reason: 'v3 必须给 projects 补预算列');
      expect(v3, contains('profit_target_cents'),
          reason: 'v3 必须给 projects 补利润目标列');
      expect(v3, contains('CREATE TABLE templates'),
          reason: 'v3 必须建 templates');
      expect(v3, contains('CREATE TABLE recurring_plans'),
          reason: 'v3 必须建 recurring_plans');
      expect(v3, contains('CREATE TABLE snapshots'),
          reason: 'v3 必须建 snapshots');

      expect(migrationStatements[4], isNotEmpty);
      // 迁移只能加 DEFAULT，改不了 CHECK；老项目一律落成 fixed，
      // 与升级前「一次性投入 + 看回本进度」的行为完全一致。
      expect(migrationStatements[4]!.join(' '), contains('break_even_basis'));
      expect(migrationStatements[4]!.join(' '), contains("'fixed'"));

      expect(migrationStatements[5], isNotEmpty);
      final String v5 = migrationStatements[5]!.join(' ');
      expect(v5, contains('CREATE TABLE recurring_drafts'),
          reason: 'v5 必须建 recurring_drafts');
      expect(v5, contains('idx_drafts_status_due'),
          reason: 'v5 必须给草稿表建状态 + 到期索引');

      expect(migrationStatements[6], isNotEmpty);
      final String v6 = migrationStatements[6]!.join(' ');
      expect(v6, contains('CREATE TABLE budget_months'),
          reason: 'v6 必须建月度总预算表');
      expect(v6, contains('CREATE TABLE category_budgets'),
          reason: 'v6 必须建分类预算表');
      expect(v6, contains('idx_category_budgets_category'),
          reason: 'v6 必须给分类预算建分类索引');

      expect(migrationStatements[7], isNotEmpty);
      final String v7 = migrationStatements[7]!.join(' ');
      expect(v7, contains('ADD COLUMN subtype'),
          reason: 'v7 必须给 accounts 补子类型');
      expect(v7, contains('ADD COLUMN credit_limit_cents'),
          reason: 'v7 必须给 accounts 补信用额度');
      expect(v7, contains('CREATE TABLE operation_logs'),
          reason: 'v7 必须建本地操作日志表');
      // 加列一定排在最后：ALTER TABLE 失败会让整批迁移回滚，
      // 而建表用 IF NOT EXISTS 可以重跑，先跑最容易失败的那步。
      expect(
        migrationStatements[7]!.first,
        contains('ADD COLUMN'),
        reason: 'v7 的第一条必须是 ALTER TABLE（先加列再建表）',
      );

      expect(migrationStatements[8], isNotEmpty);
      final String v8 = migrationStatements[8]!.join(' ');
      expect(v8, contains('ADD COLUMN bill_day'),
          reason: 'v8 必须给 accounts 补账单日');
      expect(v8, contains('ADD COLUMN due_day'),
          reason: 'v8 必须给 accounts 补还款日');
      // 迁移只能加列加 DEFAULT，加不了 CHECK：老库升上来的 bill_day 是 0，
      // 而新装库的 CHECK 要求 1~28。写入路径必须自己夹，这条断言守住契约。
      expect(v8, isNot(contains('CHECK')),
          reason:
              'ALTER TABLE ADD COLUMN 的 CHECK 在 SQLite 里不可靠，v8 只能靠 DEFAULT');
    });

    test('十二张表都存在，且索引覆盖高频查询列', () {
      final List<String> tables = createTableStatements
          .map((String s) =>
              RegExp(r'CREATE TABLE (\w+)').firstMatch(s)!.group(1)!)
          .toList();

      expect(tables, <String>[
        'accounts',
        'categories',
        'projects',
        'transactions',
        'sync_logs',
        'templates',
        'recurring_plans',
        'snapshots',
        'recurring_drafts',
        'budget_months',
        'category_budgets',
        'operation_logs',
      ]);
      expect(
          createIndexStatements
              .any((String s) => s.contains('idx_transactions_date')),
          isTrue);
      expect(
          createIndexStatements
              .any((String s) => s.contains('idx_transactions_project')),
          isTrue);
      expect(
          createIndexStatements
              .any((String s) => s.contains('idx_transactions_account')),
          isTrue);
    });

    test('金额列必须是 INTEGER', () {
      // 这条是项目最早也最贵的教训：金额用 REAL 存，累加几千笔后
      // 余额会出现 0.01 的残差，对不上明细，且没有任何报错。
      expect(expectedColumnTypes['accounts']!['balance'], 'INTEGER');
      expect(expectedColumnTypes['projects']!['initial_investment'], 'INTEGER');
      expect(expectedColumnTypes['transactions']!['amount'], 'INTEGER');
    });

    test('数据库文件名固定（改名 = 老用户的库凭空消失）', () {
      expect(kDatabaseFileName, 'app_database.db');
    });
  });

  // ============================================================
  // 四、加密文件格式
  // ============================================================
  //
  // 这一组是整份测试里最要命的一组。备份文件是一段不透明的字节，
  // 里面没有版本号可供协商 —— 布局一变，所有历史备份直接打不开。

  group('加密文件头布局固定（改了 = 历史备份全部打不开）', () {
    test('魔数与各段长度', () {
      // v1 魔数不能动：磁盘上的旧备份靠它认出来。
      expect(AesSecurityHelper.magic, 'MY_APP_ENC_V1');
      expect(AesSecurityHelper.magicV2, 'MY_APP_ENC_V2');
      // 两个魔数必须等长，否则包头切片的偏移会互相错位。
      expect(AesSecurityHelper.magicV2.length, AesSecurityHelper.magic.length);
      expect(AesSecurityHelper.magicLength, 13);
      expect(AesSecurityHelper.paramsLength, 4);
      expect(AesSecurityHelper.saltLength, 16);
      expect(AesSecurityHelper.ivLength, 16);
      expect(AesSecurityHelper.tagLength, 32);
      expect(AesSecurityHelper.keyLength, 32);
      // 旧包用的迭代次数是历史事实，改它等于让所有旧备份失效。
      expect(AesSecurityHelper.legacyIterations, 10000);
      // 新包的迭代次数：OWASP 对 PBKDF2-SHA256 的建议下限是 600,000，
      // 但中端手机上会超过 3 秒；210,000 实测约 1.2 秒，是能接受的折中。
      expect(AesSecurityHelper.defaultIterations, 210000);
      expect(AesSecurityHelper.defaultIterations,
          greaterThan(AesSecurityHelper.legacyIterations),
          reason: '新包的强度不能低于历史包，否则这次改动没有意义。');
    });

    test('文件头长度 = 魔数 + 盐 + IV（v1）', () {
      expect(
        AesSecurityHelper.headerLength,
        AesSecurityHelper.magicLength +
            AesSecurityHelper.saltLength +
            AesSecurityHelper.ivLength,
      );
      expect(AesSecurityHelper.headerLength, 45);
    });

    test('v2 头长度 = 魔数 + 参数 + 盐 + IV', () {
      expect(
        AesSecurityHelper.headerLengthV2,
        AesSecurityHelper.magicLength +
            AesSecurityHelper.paramsLength +
            AesSecurityHelper.saltLength +
            AesSecurityHelper.ivLength,
      );
      expect(AesSecurityHelper.headerLengthV2, 49);
    });

    test('加密输出长度 = 头 + PKCS7 补齐后的密文 + 认证标签', () {
      final Uint8List plain =
          Uint8List.fromList(utf8.encode('CC记账 backup payload'));
      final Uint8List encrypted =
          AesSecurityHelper.encryptBytes(plain, 'correct horse battery');

      // AES-CBC + PKCS7：明文总是补到 16 字节的整数倍（哪怕正好整除，
      // 也要补满一整块，否则解 padding 时无法区分「补了 0 个」和「没补」）。
      final int paddedLength = ((plain.length ~/ 16) + 1) * 16;
      expect(
        encrypted.length,
        AesSecurityHelper.headerLengthV2 +
            paddedLength +
            AesSecurityHelper.tagLength,
      );
      // 前 13 字节必须就是魔数，否则 restore 时连「这是不是我的文件」都判断不了。
      expect(
        utf8.decode(encrypted.sublist(0, AesSecurityHelper.magicLength)),
        AesSecurityHelper.magicV2,
      );
    });

    test('v1 老包必须仍能读：魔数 V1 + 固定 10,000 次迭代', () {
      // 手写一份 v1 布局的包（magic + salt + iv + cipher + tag），
      // 模拟升级前用户手里那份备份。读取端只认包头，不认默认值。
      final Uint8List salt = Uint8List.fromList(
        List<int>.generate(AesSecurityHelper.saltLength, (int i) => i + 1),
      );
      final Uint8List iv = Uint8List.fromList(
        List<int>.generate(AesSecurityHelper.ivLength, (int i) => 200 - i),
      );
      const List<int> plain = <int>[9, 8, 7, 6, 5, 4, 3, 2, 1];
      final Uint8List key = AesSecurityHelper.deriveKey(
        'old-password',
        salt,
        iterations: AesSecurityHelper.legacyIterations,
      );
      final enc.Encrypter encrypter = enc.Encrypter(
        enc.AES(enc.Key(key), mode: enc.AESMode.cbc, padding: 'PKCS7'),
      );
      final enc.Encrypted cipher = encrypter.encryptBytes(
        Uint8List.fromList(plain),
        iv: enc.IV(iv),
      );
      final HMac mac = HMac(SHA256Digest(), 64)
        ..init(KeyParameter(
          Uint8List.fromList(AesSecurityHelper.hmacKeyOf(key)),
        ));
      final List<int> tag = mac.process(cipher.bytes);
      final Uint8List v1Package = Uint8List.fromList(<int>[
        ...utf8.encode(AesSecurityHelper.magic),
        ...salt,
        ...iv,
        ...cipher.bytes,
        ...tag,
      ]);

      // 调用方不给 iterations，读取端靠「魔数 V1」决定用 10,000 次。
      expect(AesSecurityHelper.decryptBytes(v1Package, 'old-password'), plain);
      // 口令错仍然是要报错，不能被静默当成新格式。
      expect(
        () => AesSecurityHelper.decryptBytes(v1Package, 'wrong'),
        throwsA(isA<InvalidPasswordException>()),
      );
    });

    test('同明文同口令两次加密结果不同（盐与 IV 每次随机）', () {
      final Uint8List plain = Uint8List.fromList(utf8.encode('same plaintext'));
      final Uint8List a = AesSecurityHelper.encryptBytes(plain, 'pw');
      final Uint8List b = AesSecurityHelper.encryptBytes(plain, 'pw');

      expect(a, isNot(equals(b)),
          reason: 'IV 固定会让相同内容产生相同密文，等于把「这个用户每天都记了多少钱」暴露给能看见文件的人。');
      // 但两份都必须能解回同一个明文。
      expect(utf8.decode(AesSecurityHelper.decryptBytes(a, 'pw')),
          'same plaintext');
      expect(utf8.decode(AesSecurityHelper.decryptBytes(b, 'pw')),
          'same plaintext');
    });

    test('错误口令必须抛 InvalidPasswordException 而不是返回乱码', () {
      final Uint8List encrypted = AesSecurityHelper.encryptBytes(
        Uint8List.fromList(utf8.encode('secret')),
        'right-password',
      );

      expect(
        () => AesSecurityHelper.decryptBytes(encrypted, 'wrong-password'),
        throwsA(isA<InvalidPasswordException>()),
      );
    });

    test('被篡改的密文必须被认证标签拦下', () {
      final Uint8List encrypted = AesSecurityHelper.encryptBytes(
        Uint8List.fromList(utf8.encode('secret payload that is long enough')),
        'pw',
      );
      // 动中间一个字节：GCM/HMAC 必须发现。
      encrypted[AesSecurityHelper.headerLengthV2 + 3] ^= 0xFF;

      expect(
        () => AesSecurityHelper.decryptBytes(encrypted, 'pw'),
        throwsA(isA<InvalidPasswordException>()),
      );
    });

    test('不是本应用的文件要报 NotAnEncryptedFileException', () {
      final Uint8List garbage = Uint8List.fromList(
        List<int>.generate(200, (int i) => (i * 37) % 256),
      );
      expect(
        () => AesSecurityHelper.decryptBytes(garbage, 'pw'),
        throwsA(isA<NotAnEncryptedFileException>()),
      );
    });
  });

  // ============================================================
  // 五、备份 JSON 格式
  // ============================================================

  group('备份 JSON 契约', () {
    late Database database;
    final AppDatabase appDb = AppDatabase.instance;

    setUpAll(() {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfiNoIsolate;
    });

    setUp(() async {
      database = await appDb.open(path: inMemoryDatabasePath);
    });

    tearDown(() async {
      await appDb.resetForTest();
    });

    test('formatTag 与 formatVersion 固定', () {
      expect(BackupDataEngine.formatTag, 'ledger-backup');
      // v2：包里的表从六张扩到九张（模板 / 周期计划 / 待确认草稿）。
      // 升版本不是为了拒收旧包 —— 旧包走兼容导入，只是要明确告诉
      // 用户「这份备份里没有那三块」。
      expect(BackupDataEngine.formatVersion, 2);
      // 最低可读版本必须比当前版本小：备份功能最不该出的事，
      // 是把用户手里唯一那份历史数据判成「不兼容」。
      expect(BackupDataEngine.minReadableFormatVersion, 1);
      expect(
        BackupDataEngine.minReadableFormatVersion,
        lessThan(BackupDataEngine.formatVersion),
      );
    });

    test('tableOrder 与 DDL 表名一致，且不含 sync_logs', () {
      // v10 起把两张预算表也带进备份：预算是用户自己做的决定，
      // 不是能从流水重算出来的派生量，换机后不该静默消失。
      expect(BackupDataEngine.tableOrder, <String>[
        'accounts',
        'categories',
        'projects',
        'templates',
        'recurring_plans',
        'budget_months',
        'category_budgets',
        'recurring_drafts',
        'transactions',
      ]);

      // 外键顺序：recurring_drafts.plan_id → recurring_plans.id，
      // 后者的 account_id / category_id / project_id 又指向三张主表。
      // 按这个顺序插入才不会撞外键，删除时 tableOrder.reversed 天然可用。
      int indexOf(String table) => BackupDataEngine.tableOrder.indexOf(table);
      expect(indexOf('recurring_plans'), lessThan(indexOf('recurring_drafts')));
      expect(indexOf('accounts'), lessThan(indexOf('recurring_plans')));
      expect(indexOf('categories'), lessThan(indexOf('recurring_drafts')));
      expect(indexOf('projects'), lessThan(indexOf('templates')));

      // 每张导出的表都必须在 DDL 里真实存在。
      final Set<String> ddlTables = createTableStatements
          .map((String s) =>
              RegExp(r'CREATE TABLE (\w+)').firstMatch(s)!.group(1)!)
          .toSet();
      expect(ddlTables.containsAll(BackupDataEngine.tableOrder), isTrue);

      // sync_logs 是设备本地日志，不该跟着备份走 ——
      // 否则换机恢复后会把上一台机器的同步记录带过来，看起来像「刚同步过」。
      expect(BackupDataEngine.tableOrder.contains('sync_logs'), isFalse);
      // operation_logs 同理：它记的是这台设备上谁在什么时候改了什么。
      expect(BackupDataEngine.tableOrder.contains('operation_logs'), isFalse);
      // snapshots 的 payload 是整包 JSON，塞进备份等于「备份的备份」，
      // 层层嵌套会让体积指数级膨胀。
      expect(BackupDataEngine.tableOrder.contains('snapshots'), isFalse);
    });

    test('导出 JSON 的 header 键与值固定', () async {
      final BackupDataEngine engine = BackupDataEngine(database: database);
      final ExportPayload payload = await engine.exportToJson(pretty: false);
      final Map<String, Object?> root = payload.toMap();

      expect(root.keys.toSet(), <String>{'header', 'data'});

      final Map<String, Object?> header =
          root['header']! as Map<String, Object?>;
      expect(header.keys.toSet(), <String>{
        'format',
        'format_version',
        'schema_version',
        'app_version',
        'export_timestamp',
        'record_count',
        'tables',
      });
      expect(header['format'], BackupDataEngine.formatTag);
      expect(header['format_version'], BackupDataEngine.formatVersion);
      expect(header['schema_version'], kDatabaseVersion);
      expect(header['tables'], BackupDataEngine.tableOrder);

      final Map<String, Object?> data = root['data']! as Map<String, Object?>;
      expect(data.keys.toSet(), BackupDataEngine.tableOrder.toSet());
    });

    test('导出的每一行只含本表列，不夹带内部字段', () async {
      final BackupDataEngine engine = BackupDataEngine(database: database);
      final Map<String, Object?> root =
          (await engine.exportToJson(pretty: false)).toMap();
      final Map<String, Object?> data = root['data']! as Map<String, Object?>;

      for (final String table in BackupDataEngine.tableOrder) {
        final Set<String> allowed = _columnsOfDdl(_ddlOf(table));
        for (final Object? row in data[table]! as List<Object?>) {
          final Map<String, Object?> map = row! as Map<String, Object?>;
          final Set<String> extra = map.keys.toSet().difference(allowed);
          final Set<String> missing = allowed.difference(map.keys.toSet());
          expect(
            map.keys.toSet(),
            allowed,
            reason: '$table 导出的列与 DDL 不一致：多出 $extra，缺少 $missing',
          );
        }
      }
    });

    test('空库也能导出，record_count 是 int 而不是 null', () async {
      final BackupDataEngine engine = BackupDataEngine(database: database);
      final ExportPayload payload = await engine.exportToJson(pretty: false);

      // 空库的备份必须是一个合法的空壳 —— 用户新装 App 想「备份一次留个底」
      // 是很自然的行为，不能因为没数据就报错。
      expect(payload.recordCount, greaterThanOrEqualTo(0));
      final Map<String, Object?> root = payload.toMap();
      final Map<String, Object?> header =
          root['header']! as Map<String, Object?>;
      expect(header['record_count'], isA<int>());
    });

    test('备份 JSON 经加密再解密后内容一字不差', () async {
      final BackupDataEngine engine = BackupDataEngine(database: database);
      final ExportPayload payload = await engine.exportToJson(pretty: true);

      final Uint8List encrypted = AesSecurityHelper.encryptBytes(
        utf8.encode(payload.json),
        'user-master-password',
      );
      final String restored = utf8.decode(
          AesSecurityHelper.decryptBytes(encrypted, 'user-master-password'));

      expect(restored, payload.json);
      // 中文备注不能在编解码链路上丢。
      expect(restored, contains('"header"'));
    });
  });

  // ============================================================
  // 六、主题与品牌常量
  // ============================================================

  group('主题常量固定（启动图、图标、App 底色必须是同一个黑）', () {
    test('深色底为 #0F1115', () {
      final ThemeData dark = AppTheme.dark;
      // 【V28】页面底改由 LedgerBackdrop 那层底纹接管，Scaffold 让开：
      // scaffoldBackgroundColor 已是 transparent。底色本身仍在
      // surfaceBase 上（启动图、系统栏都读它），这里改断言它。
      expect(dark.scaffoldBackgroundColor, Colors.transparent);
      expect(AppTheme.surfaceBase(Brightness.dark), const Color(0xFF0E0E10));
      expect(dark.brightness, Brightness.dark);
    });

    test('品牌主色落在橙色区间', () {
      final ThemeData dark = AppTheme.dark;
      // 【V15】主色从雾蓝 #A8C7FA 换成亮橙 #FF9F0A。旧的雾蓝在深色底上
      // 太接近背景，所有主作用色都退成了背景的一部分。
      // 这里仍直接对常量断言：改一个字节，启动图与按钮就会不同色。
      expect(dark.colorScheme.primary, AppTheme.brandAccent);
      expect(AppTheme.brandAccent, const Color(0xFFFF9F0A));
      // 色相必须落在橙区间 —— 换成蓝/紫/绿都算「改配色」了。
      final HSLColor hsl = HSLColor.fromColor(dark.colorScheme.primary);
      expect(hsl.hue, greaterThanOrEqualTo(25.0));
      expect(hsl.hue, lessThanOrEqualTo(45.0));
    });
  });

  // ============================================================
  // 七、打包配置（读仓库文件做静态断言）
  // ============================================================
  //
  // 这一组读的是 pubspec.yaml / AndroidManifest.xml / Info.plist /
  // proguard-rules.pro 的原文。它们不参与 Dart 编译，改错了不会有
  // 任何编译错误 —— 只会在某个平台的某个场景下静默失效。

  group('打包配置静态断言', () {
    test('pubspec 声明了图标与启动图生成器及其资源路径', () {
      final String pubspec = _readRepoFile('pubspec.yaml');

      expect(pubspec, contains('flutter_launcher_icons:'));
      expect(pubspec, contains('flutter_native_splash:'));
      expect(pubspec, contains('assets/branding/app_icon.png'));
      expect(pubspec, contains('assets/branding/app_icon_foreground.png'));
      expect(pubspec, contains('assets/branding/splash_logo.png'));
      // 自适应图标底色必须与 App 深色底一致，否则图标外圈会有一圈色差。
      // 【2026-12】启动图两套配色拆开了：浅色 #F6F7FA、深色 #0E0E10，
      // 都要与首页第一帧同色，否则冷启动会先闪一屏别的颜色。
      expect(pubspec, contains('#0E0E10'));
      expect(pubspec, contains('#F6F7FA'));
    });

    test('AndroidManifest 只申请联网与振动，且禁止备份导出', () {
      final String manifest =
          _readRepoFile('android/app/src/main/AndroidManifest.xml');

      expect(manifest, contains('android.permission.INTERNET'));
      expect(manifest, contains('android.permission.VIBRATE'));

      // 这三类权限一旦混进来，应用市场会按「可能采集隐私」重新分类。
      // 本应用不拍照、不定位、不读存储，一个都不需要。
      expect(manifest.contains('android.permission.CAMERA'), isFalse);
      expect(manifest.contains('ACCESS_FINE_LOCATION'), isFalse);
      expect(manifest.contains('READ_EXTERNAL_STORAGE'), isFalse);
      expect(manifest.contains('READ_MEDIA_IMAGES'), isFalse);

      expect(manifest, contains('android:label="CC记账"'));
      // allowBackup=true 会让系统把 sqlite 库原样复制到云端，
      // 而那个库是明文 —— 等于把用户全部账目交出去。
      expect(manifest, contains('android:allowBackup="false"'));
      expect(manifest, contains('android:fullBackupContent="false"'));
    });

    test('Android 12+ 启动主题：浅色亮底、深色暗底，各自与首页同色', () {
      final String lightV31 =
          _readRepoFile('android/app/src/main/res/values-v31/styles.xml');
      final String darkV31 =
          _readRepoFile('android/app/src/main/res/values-night-v31/styles.xml');

      // 两套都要配 SplashScreen API，否则 Android 12+ 会显示系统默认的
      // 白圆底图标。
      for (final String v31 in <String>[lightV31, darkV31]) {
        expect(v31, contains('windowSplashScreenBackground'));
        expect(v31, contains('windowSplashScreenAnimatedIcon'));
        expect(v31, contains('windowSplashScreenIconBackgroundColor'));
      }
      // 【2026-12】浅色系统原来跟着用 Black 父主题 + #0F1115 底，白天冷启动
      // 先黑一屏再跳白。现在浅色亮底、深色暗底，父主题也跟着分家。
      expect(lightV31, contains('#F6F7FA'));
      expect(lightV31, contains('Theme.Light.NoTitleBar'));
      expect(darkV31, contains('#0E0E10'));
      expect(darkV31, contains('Theme.Black.NoTitleBar'));
      // 两套都不能停在同一块上：浅色一格里出现深色号就是配色串了。
      expect(lightV31.contains('#0E0E10'), isFalse);
      expect(darkV31.contains('#F6F7FA'), isFalse);
    });

    test('iOS Info.plist：中文名、竖屏、ATS、本地网络说明', () {
      final String plist = _readRepoFile('ios/Runner/Info.plist');

      expect(plist, contains('<string>CC记账</string>'));
      expect(plist, contains('CFBundleDisplayName'));
      expect(plist, contains('UIInterfaceOrientationPortrait'));
      // 只留竖屏：自定义键盘是按竖屏高度排的，横屏会挤成一条。
      expect(plist.contains('UIInterfaceOrientationLandscapeLeft'), isFalse);

      expect(plist, contains('NSAppTransportSecurity'));
      expect(plist, contains('NSAllowsArbitraryLoads'));
      expect(plist, contains('dav.jianguoyun.com'));
      expect(plist, contains('NSLocalNetworkUsageDescription'));

      // 状态栏必须可见：App 自己的顶栏要显示余额。
      expect(plist.contains('<key>UIStatusBarHidden</key>'), isFalse);
    });

    test('Info.plist 没有重复键', () {
      // plist 里同名 key 出现两次是未定义行为，Xcode 不报错，
      // 真机上取哪一个取决于解析器实现。生成器很容易写重。
      final String plist = _readRepoFile('ios/Runner/Info.plist');
      final Iterable<RegExpMatch> keys =
          RegExp(r'<key>([^<]+)</key>').allMatches(plist);
      final Map<String, int> counts = <String, int>{};
      for (final RegExpMatch m in keys) {
        final String name = m.group(1)!;
        counts[name] = (counts[name] ?? 0) + 1;
      }
      final List<String> duplicated = counts.entries
          .where((MapEntry<String, int> e) => e.value > 1)
          .map((MapEntry<String, int> e) => e.key)
          .toList();

      expect(duplicated, isEmpty, reason: 'Info.plist 出现重复键：$duplicated');
    });

    test('ProGuard 规则保留了四类关键目标', () {
      final String rules = _readRepoFile('android/app/proguard-rules.pro');

      // 1) 行号：崩溃栈没有行号等于没有栈。
      expect(rules, contains('SourceFile,LineNumberTable'));
      // 2) SQLite 桥接：方法名是字符串，改名就找不到。
      expect(rules, contains('com.tekartik.sqflite'));
      // 3) 密码学：pointycastle 按注册表名查找算法实现，
      //    裁掉任何一个，备份文件就再也解不开。
      expect(rules, contains('org.pointycastle'));
      expect(rules, contains('javax.crypto'));
      // 4) 枚举的 values()/valueOf()：被改写后按名字反查会拿到 null。
      expect(rules, contains('valueOf(java.lang.String)'));
    });

    test('release 构建开启了混淆与资源压缩', () {
      final String gradle = _readRepoFile('android/app/build.gradle.kts');

      expect(gradle, contains('isMinifyEnabled = true'));
      expect(gradle, contains('isShrinkResources = true'));
      expect(gradle, contains('proguard-rules.pro'));
      expect(gradle, contains('proguard-android-optimize.txt'));
      // 签名配置必须从 key.properties 读，不能硬编码口令。
      expect(gradle, contains('key.properties'));
    });

    test('iOS 启动故事板底色是 #0F1115 而不是系统白', () {
      final String board =
          _readRepoFile('ios/Runner/Base.lproj/LaunchScreen.storyboard');

      // storyboard 的 backgroundColor 是纯白时，启动图加载前会闪一帧白，
      // 在深色 App 上特别刺眼。0.0588/0.0667/0.0824 就是 #0F1115 的 sRGB 分量。
      expect(board.contains('red="1" green="1" blue="1"'), isFalse,
          reason: '启动故事板仍然是白底');
      expect(board, contains('red="0.0588"'));
      expect(board, contains('green="0.0667"'));
      expect(board, contains('blue="0.0824"'));
    });

    test('.gitignore 忽略签名密钥与用户数据', () {
      final String ignore = _readRepoFile('.gitignore');

      // 签名密钥泄露 = 别人能发一个看起来完全一样的应用，而系统认它是同一个。
      expect(ignore, contains('android/key.properties'));
      expect(ignore, contains('*.jks'));
      expect(ignore, contains('*.keystore'));
      // 本地导出的库文件与加密包也不该进版本库。
      expect(ignore, contains('*.db'));
      expect(ignore, contains('*.enc'));
    });

    test('签名模板存在且不含真实口令', () {
      final String example = _readRepoFile('android/key.properties.example');
      expect(example, contains('storeFile='));
      expect(example, contains('keyAlias='));
      // 模板里只能是占位符。真实 key.properties 不进版本库。
      expect(example.contains('storePassword=REPLACE_ME'), isTrue);
    });
  });
}
