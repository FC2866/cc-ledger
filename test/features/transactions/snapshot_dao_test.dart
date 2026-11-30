import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/backup/backup_data_engine.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/snapshot_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/snapshot_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 本地快照（指令 22 四①）的读写契约。
///
/// 快照这东西的价值全在「出事时它还在、还能用」，所以三条硬约束必须测：
/// 1. 数量有上限，不能把手机存满；
/// 2. 列表不带 payload（12 份整包 JSON 塞进列表页会卡）；
/// 3. 回滚前先自动存一份当前状态 —— 否则回滚本身成了数据丢失。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;
  late SnapshotDao dao;
  late AccountDao accountDao;
  late TransactionDao txDao;

  setUp(() async {
    final database = await db.open(path: inMemoryDatabasePath);
    dao = SnapshotDao(database: database);
    accountDao = AccountDao(database: database);
    txDao = TransactionDao(database: database);
  });

  tearDown(() async {
    await db.resetForTest();
  });

  group('生成', () {
    test('快照记下四张表的行数与体积，列表里能直接看出内容多少', () async {
      final SnapshotModel snapshot = await dao.create(
        reason: kSnapshotReasonManual,
        nowMs: DateTime(2026, 11, 29, 14, 5).millisecondsSinceEpoch,
      );

      expect(snapshot.reason, kSnapshotReasonManual);
      expect(snapshot.label, '手动 · 11-29 14:05', reason: '不给名字就按时间自动起名');
      expect(snapshot.accountCount, 4, reason: '种子里有 4 个账户');
      expect(snapshot.categoryCount, 15);
      expect(snapshot.projectCount, 0);
      expect(snapshot.transactionCount, 0);
      expect(snapshot.sizeBytes, greaterThan(0));
      expect(snapshot.sizeText, contains('KB'));
      expect(snapshot.isAutomatic, isFalse);
    });

    test('给了名字就用名字，前后空格去掉', () async {
      final SnapshotModel snapshot = await dao.create(
        reason: kSnapshotReasonManual,
        label: '  双十一之前  ',
      );
      expect(snapshot.label, '双十一之前');
    });

    test('自动存档被标记为 automatic，UI 才好加「自动」徽标', () async {
      final SnapshotModel snapshot =
          await dao.create(reason: kSnapshotReasonBeforeBatch);
      expect(snapshot.isAutomatic, isTrue);
      expect(snapshotReasonLabel(snapshot.reason), '批量操作前');
      expect(snapshot.label, startsWith('批量操作前 · '));
    });
  });

  group('数量上限', () {
    test('超过 12 份时删最旧的，count 不会无限涨', () async {
      for (int i = 0; i < 15; i++) {
        await dao.create(
          reason: kSnapshotReasonManual,
          label: '第 ' + i.toString() + ' 份',
          nowMs: 1000000 + i * 1000,
        );
      }
      expect(await dao.count(), SnapshotDao.maxSnapshots);

      final List<SnapshotModel> kept = await dao.list();
      expect(kept.length, 12);
      expect(kept.first.label, '第 14 份', reason: '新的在前');
      expect(kept.last.label, '第 3 份', reason: '最旧的 0/1/2 被清掉');
    });

    test('prune 在没有超出时不动数据，返回 0', () async {
      await dao.create(reason: kSnapshotReasonManual);
      expect(await dao.prune(), 0);
      expect(await dao.count(), 1);
    });
  });

  group('读取', () {
    test('列表不带 payload，getById 才带整包', () async {
      final SnapshotModel created =
          await dao.create(reason: kSnapshotReasonManual);

      final SnapshotModel fromList = (await dao.list()).single;
      expect(fromList.payload, isEmpty, reason: '列表只查 lightColumns');

      final SnapshotModel full = (await dao.getById(created.id))!;
      expect(full.payload, isNotEmpty);
      expect(full.payload, contains('"accounts"'));
    });

    test('删掉之后 getById 返回 null，count 减一', () async {
      final SnapshotModel created =
          await dao.create(reason: kSnapshotReasonManual);
      await dao.delete(created.id);
      expect(await dao.getById(created.id), isNull);
      expect(await dao.count(), 0);
    });

    test('clear 清空全部', () async {
      await dao.create(reason: kSnapshotReasonManual);
      await dao.create(reason: kSnapshotReasonManual);
      await dao.clear();
      expect(await dao.count(), 0);
    });
  });

  group('回滚', () {
    test('回滚把数据写回快照那一刻的样子', () async {
      await accountDao.insert(const AccountModel(
          id: 'acc-extra', name: '临时账户', balanceCents: 500, createdAt: 9));
      final SnapshotModel snapshot =
          await dao.create(reason: kSnapshotReasonManual);
      expect((await accountDao.getAll()).length, 5);

      // 快照之后又加了账户：回滚应该把它抹掉。
      await accountDao.insert(const AccountModel(
          id: 'acc-later', name: '后加的', balanceCents: 100, createdAt: 10));
      expect((await accountDao.getAll()).length, 6);

      final ImportSummary summary = await dao.restore(snapshot.id);
      expect(summary.accounts, 5);
      final List<AccountModel> after = await accountDao.getAll();
      expect(after.length, 5);
      expect(after.map((AccountModel a) => a.id), isNot(contains('acc-later')));
      expect(after.map((AccountModel a) => a.id), contains('acc-extra'));
    });

    test('回滚前先自动存一份当前状态，用户后悔还有退路', () async {
      final SnapshotModel target =
          await dao.create(reason: kSnapshotReasonManual);
      await accountDao.insert(const AccountModel(
          id: 'acc-later', name: '后加的', balanceCents: 100, createdAt: 10));

      expect(await dao.count(), 1);
      await dao.restore(target.id);
      expect(await dao.count(), 2, reason: '回滚前自动存了一份 before_rollback');

      final List<SnapshotModel> list = await dao.list();
      expect(list.first.reason, kSnapshotReasonBeforeRollback);
      expect(list.first.label, '回滚前自动存档');
    });

    test('回滚不存在的快照抛 StateError，而不是静默清库', () async {
      await expectLater(
        dao.restore('不存在的 id'),
        throwsA(isA<StateError>()),
      );
    });

    test('流水也被回滚：快照之后记的账会消失', () async {
      await accountDao.insert(const AccountModel(
          id: 'acc-tmp', name: '临时', balanceCents: 10000, createdAt: 9));
      final SnapshotModel snapshot =
          await dao.create(reason: kSnapshotReasonManual);

      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 2000,
        type: TransactionType.expense,
        accountId: 'acc-tmp',
        date: 1000,
        id: 'tx-after',
      ));
      expect((await txDao.queryTransactions()).length, 1);
      expect(
          (await accountDao.getAll())
              .firstWhere((AccountModel a) => a.id == 'acc-tmp')
              .balanceCents,
          8000);

      await dao.restore(snapshot.id);
      expect(await txDao.queryTransactions(), isEmpty);
      expect(
          (await accountDao.getAll())
              .firstWhere((AccountModel a) => a.id == 'acc-tmp')
              .balanceCents,
          10000,
          reason: '余额也跟着回到快照那一刻');
    });
  });
}
