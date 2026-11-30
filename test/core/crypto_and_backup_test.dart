import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/backup/backup_data_engine.dart';
import 'package:ledger/core/crypto/aes_security_helper.dart';
import 'package:ledger/core/crypto/master_key_store.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/database/ddl.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 指令 12：AES-256 加密与 JSON 灾备。
///
/// 这里守两件事：
/// 1. 加密文件**只有**正确口令能还原，错误口令必须报错且不留残骸；
/// 2. JSON 备份能把四张表一字不差地搬回来（含账户余额与流水的一致性）。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  group('AesSecurityHelper：PBKDF2 与 AES-256-CBC', () {
    test('相同口令 + 相同盐派生相同密钥，换盐则不同', () {
      final Uint8List salt = AesSecurityHelper.randomBytes(16);
      final Uint8List k1 = AesSecurityHelper.deriveKey('correct horse', salt);
      final Uint8List k2 = AesSecurityHelper.deriveKey('correct horse', salt);
      final Uint8List k3 = AesSecurityHelper.deriveKey(
          'correct horse', AesSecurityHelper.randomBytes(16));

      expect(k1.length, 32, reason: 'AES-256 需要 32 字节');
      expect(k1, k2);
      expect(k1, isNot(k3));
    });

    test('空口令被拒绝', () {
      expect(
        () =>
            AesSecurityHelper.deriveKey('', AesSecurityHelper.randomBytes(16)),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('字节加解密往返：任意二进制内容原样还原', () {
      final List<int> plain = List<int>.generate(5000, (int i) => i % 256);
      final Uint8List package = AesSecurityHelper.encryptBytes(plain, '口令123');
      final Uint8List restored =
          AesSecurityHelper.decryptBytes(package, '口令123');
      expect(restored, plain);
    });

    test('同一明文两次加密产生不同密文（盐与 IV 都随机）', () {
      final List<int> plain = utf8.encode('重复的明文');
      final Uint8List a = AesSecurityHelper.encryptBytes(plain, 'pw');
      final Uint8List b = AesSecurityHelper.encryptBytes(plain, 'pw');
      expect(a, isNot(b));
      expect(AesSecurityHelper.decryptBytes(a, 'pw'), plain);
      expect(AesSecurityHelper.decryptBytes(b, 'pw'), plain);
    });

    test('错误口令抛 InvalidPasswordException', () {
      final Uint8List package =
          AesSecurityHelper.encryptBytes(utf8.encode('机密'), 'right');
      expect(
        () => AesSecurityHelper.decryptBytes(package, 'wrong'),
        throwsA(isA<InvalidPasswordException>()),
      );
    });

    test('篡改密文任意一字节会被 HMAC 拦下', () {
      final Uint8List package =
          AesSecurityHelper.encryptBytes(utf8.encode('一段足够长的明文，用来跨过分组'), 'pw');
      final Uint8List tampered = Uint8List.fromList(package);
      tampered[AesSecurityHelper.headerLengthV2 + 2] ^= 0xFF;

      expect(
        () => AesSecurityHelper.decryptBytes(tampered, 'pw'),
        throwsA(isA<InvalidPasswordException>()),
      );
    });

    test('魔数不对时抛 NotAnEncryptedFileException', () {
      final Uint8List garbage = Uint8List.fromList(<int>[
        ...utf8.encode('NOT_MY_MAGIC!!'),
        ...List<int>.filled(100, 7),
      ]);
      expect(
        () => AesSecurityHelper.decryptBytes(garbage, 'pw'),
        throwsA(isA<NotAnEncryptedFileException>()),
      );
    });

    test('密文包结构：魔数 13 + 迭代次数 4 + salt 16 + IV 16 + 密文 + tag 32', () {
      final Uint8List package =
          AesSecurityHelper.encryptBytes(<int>[1, 2, 3], 'pw');
      expect(utf8.decode(package.sublist(0, 13)), AesSecurityHelper.magicV2);
      expect(
        package.length,
        AesSecurityHelper.headerLengthV2 + 16 + AesSecurityHelper.tagLength,
      );
    });

    test('包头里的迭代次数就是实际用的那个值', () {
      final Uint8List package = AesSecurityHelper.encryptBytes(
        utf8.encode('payload'),
        'pw',
        iterations: 12345,
      );
      final ByteData view = ByteData.sublistView(package, 13, 17);
      expect(view.getUint32(0, Endian.big), 12345);
      // 显式传的迭代次数也必须能自己解开（包头优先于调用方默认值）。
      expect(
        utf8.decode(AesSecurityHelper.decryptBytes(package, 'pw')),
        'payload',
      );
    });
  });

  group('文件加解密', () {
    late Directory tmp;

    setUp(() async {
      tmp = await Directory.systemTemp.createTemp('ledger_crypto_test');
    });

    tearDown(() async {
      if (await tmp.exists()) {
        await tmp.delete(recursive: true);
      }
    });

    test('加密后可用正确口令解回，明文不出现在密文里', () async {
      final File dbFile = File('${tmp.path}/plain.bin');
      final List<int> content = utf8.encode('SQLite format 3 - 假的库内容');
      await dbFile.writeAsBytes(content);

      final File encFile = File('${tmp.path}/plain.bin.enc');
      await AesSecurityHelper.encryptDatabaseFile(dbFile, encFile, '主密码');

      expect(await encFile.exists(), isTrue);
      final Uint8List encBytes = await encFile.readAsBytes();
      expect(utf8.decode(encBytes.sublist(0, 13)), AesSecurityHelper.magicV2);
      expect(utf8.decode(encBytes, allowMalformed: true),
          isNot(contains('假的库内容')));

      final File outFile = File('${tmp.path}/restored.bin');
      await AesSecurityHelper.decryptDatabaseFile(encFile, outFile, '主密码');
      expect(await outFile.readAsBytes(), content);
    });

    test('错误口令解密抛异常且不留下目标文件', () async {
      final File src = File('${tmp.path}/a.bin');
      await src.writeAsBytes(List<int>.generate(64, (int i) => i));
      final File enc = File('${tmp.path}/a.bin.enc');
      await AesSecurityHelper.encryptDatabaseFile(src, enc, 'right');

      final File out = File('${tmp.path}/out.bin');
      await expectLater(
        AesSecurityHelper.decryptDatabaseFile(enc, out, 'wrong'),
        throwsA(isA<InvalidPasswordException>()),
      );
      expect(await out.exists(), isFalse, reason: '失败不能留下半截文件');
    });

    test('加密结果端到端：解回来的库能被 sqlite 正常打开查数据', () async {
      final String dbPath = '${tmp.path}/real.db';
      final Database real = await openDatabase(dbPath);
      await real.execute('CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)');
      await real.insert('t', <String, Object?>{'v': '平账记录'});
      await real.close();

      final File plain = File(dbPath);
      final File enc = File('${tmp.path}/real.db.enc');
      await AesSecurityHelper.encryptDatabaseFile(plain, enc, 'pw-123');

      final File restored = File('${tmp.path}/real_restored.db');
      await AesSecurityHelper.decryptDatabaseFile(enc, restored, 'pw-123');

      final Database reopened = await openDatabase(restored.path);
      final List<Map<String, Object?>> rows = await reopened.query('t');
      await reopened.close();
      expect(rows.single['v'], '平账记录');
    });
  });

  group('MasterKeyStore：恢复码', () {
    test('恢复码 32 位、带分隔符，归一化后等长', () {
      final String code = MasterKeyStore.generateRecoveryCode();
      expect(code.replaceAll('-', '').length, 32);
      expect(code, contains('-'));
      expect(
        MasterKeyStore.normalizeRecoveryCode(code.toLowerCase()),
        code.replaceAll('-', ''),
      );
    });

    test('归一化吃掉空格与连字符', () {
      expect(MasterKeyStore.normalizeRecoveryCode(' abcd-efgh 2345 '),
          'ABCDEFGH2345');
    });
  });

  group('BackupDataEngine：JSON 灾备', () {
    late BackupDataEngine engine;
    late AccountDao accountDao;
    late TransactionDao txDao;

    setUp(() async {
      engine = BackupDataEngine(database: database);
      accountDao = AccountDao(database: database);
      txDao = TransactionDao(database: database);
    });

    Future<void> seedData() async {
      await accountDao.insert(
        const AccountModel(
          id: 'acc-a',
          name: '微信',
          balanceCents: 0,
          icon: 'wechat',
          createdAt: 1,
        ),
      );
      await database.insert('categories', <String, Object?>{
        'id': 'cat-food',
        'name': '吃饭',
        'type': 'expense',
        'icon': 'restaurant',
        'sort_order': 10,
      });
      await database.insert('projects', <String, Object?>{
        'id': 'proj-1',
        'name': '摆摊',
        'initial_investment': 50000,
        'status': 'active',
        'include_in_global': 1,
        'created_at': 2,
      });
      await txDao.insertTransaction(
        TransactionModel.createFromCents(
          id: 'tx-1',
          amountCents: 2500,
          type: TransactionType.expense,
          categoryId: 'cat-food',
          accountId: 'acc-a',
          projectId: 'proj-1',
          date: 1000,
          note: '材料',
        ),
      );
    }

    test('导出包含 header 元数据与四张表', () async {
      await seedData();
      final ExportPayload payload = await engine.exportToJson();
      final Map<String, Object?> map = payload.toMap();

      final Map<String, Object?> header =
          map['header']! as Map<String, Object?>;
      expect(header['format'], BackupDataEngine.formatTag);
      expect(header['format_version'], BackupDataEngine.formatVersion);
      // schema_version 跟着 kDatabaseVersion 走：备份与库必须同版本，
      // 否则新库导出的备份会被自己判成「来自更新的版本」。
      expect(header['schema_version'], kDatabaseVersion);
      expect(header['app_version'], isNotEmpty);
      expect(header['export_timestamp'], isA<int>());
      expect(header['record_count'], payload.recordCount);

      final Map<String, Object?> data = map['data']! as Map<String, Object?>;
      for (final String table in BackupDataEngine.tableOrder) {
        expect(data[table], isA<List<Object?>>(), reason: '缺少 $table');
      }
      // AppDatabase 会 seed 4 账户 + 15 分类，所以只断言「至少包含自己的」。
      expect(
          (data['accounts']! as List<Object?>).length, greaterThanOrEqualTo(5));
      expect((data['transactions']! as List<Object?>).length, 1);
    });

    test('导出 → 清空 → 导入：四表 100% 还原，余额与流水一致', () async {
      await seedData();
      final int beforeBalance =
          (await accountDao.getById('acc-a'))!.balanceCents;
      expect(beforeBalance, -2500);

      final ExportPayload payload = await engine.exportToJson();

      await database.delete('transactions');
      await database.delete('projects');
      await database.delete('categories');
      await database.delete('accounts');
      expect(await accountDao.getById('acc-a'), isNull);

      final ImportSummary summary = await engine.importFromJson(payload.json);
      expect(summary.transactions, 1);
      expect(summary.projects, 1);
      expect(summary.cleared, isTrue);

      expect((await accountDao.getById('acc-a'))!.balanceCents, beforeBalance);
      final TransactionModel restored = (await txDao.getTransactions()).single;
      expect(restored.id, 'tx-1');
      expect(restored.amountCents, 2500);
      expect(restored.note, '材料');
      expect(restored.projectId, 'proj-1');
    });

    test('clearExisting=false 时主键冲突导致整体回滚', () async {
      await seedData();
      final ExportPayload payload = await engine.exportToJson();

      await expectLater(
        engine.importFromJson(payload.json, clearExisting: false),
        throwsA(anything),
      );
      expect((await txDao.getTransactions()).single.id, 'tx-1');
    });

    test('record_count 被篡改时拒收', () async {
      await seedData();
      final ExportPayload payload = await engine.exportToJson();
      final Map<String, Object?> map = payload.toMap();
      (map['header']! as Map<String, Object?>)['record_count'] = 999;

      expect(
        () => engine.importFromJson(jsonEncode(map)),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('format 不对时拒收', () async {
      final Map<String, Object?> bad = <String, Object?>{
        'header': <String, Object?>{
          'format': 'someone-else',
          'format_version': 1
        },
        'data': <String, Object?>{},
      };
      expect(
        () => engine.importFromJson(jsonEncode(bad)),
        throwsA(isA<BackupFormatException>()),
      );
    });

    test('schema_version 高于本机时提示先升级', () async {
      final Map<String, Object?> future = <String, Object?>{
        'header': <String, Object?>{
          'format': BackupDataEngine.formatTag,
          'format_version': BackupDataEngine.formatVersion,
          'schema_version': 99,
          'record_count': 0,
        },
        'data': <String, Object?>{
          'accounts': <Object?>[],
          'categories': <Object?>[],
          'projects': <Object?>[],
          'transactions': <Object?>[],
        },
      };
      expect(
        () => engine.importFromJson(jsonEncode(future)),
        throwsA(
          isA<BackupFormatException>().having(
            (BackupFormatException e) => e.message,
            'message',
            contains('升级'),
          ),
        ),
      );
    });

    test('未知列被裁掉，不因多列而炸', () async {
      final Map<String, Object?> withExtra = <String, Object?>{
        'header': <String, Object?>{
          'format': BackupDataEngine.formatTag,
          'format_version': BackupDataEngine.formatVersion,
          'schema_version': 1,
          'record_count': 1,
        },
        'data': <String, Object?>{
          'accounts': <Object?>[
            <String, Object?>{
              'id': 'acc-future',
              'name': '未来账户',
              'balance': 1234,
              'icon': 'cash',
              'is_active': 1,
              'created_at': 9,
              'future_column': 'ignored',
            },
          ],
          'categories': <Object?>[],
          'projects': <Object?>[],
          'transactions': <Object?>[],
        },
      };

      final ImportSummary summary =
          await engine.importFromJson(jsonEncode(withExtra));
      expect(summary.accounts, 1);
      expect((await accountDao.getById('acc-future'))!.balanceCents, 1234);
    });

    test('inspect 只读不写', () async {
      await seedData();
      final ExportPayload payload = await engine.exportToJson();
      await database.delete('transactions');

      final ImportSummary preview = await engine.inspect(payload.json);
      expect(preview.transactions, 1);
      expect(preview.cleared, isFalse);
      expect(await txDao.getTransactions(), isEmpty);
    });

    test('导出内容里的金额是整数分（不会退化成浮点）', () async {
      await seedData();
      final ExportPayload payload = await engine.exportToJson();
      final Map<String, Object?> data =
          payload.toMap()['data']! as Map<String, Object?>;
      final List<Object?> txs = data['transactions']! as List<Object?>;
      final Map<String, Object?> tx = txs.single! as Map<String, Object?>;
      expect(tx['amount'], 2500);
      expect(tx['amount'], isA<int>());
    });
  });
}
