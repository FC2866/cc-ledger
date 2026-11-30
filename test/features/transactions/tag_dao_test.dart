import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 标签的三个数据层能力（V7 三）。
///
/// 标签在库里不是一张表，而是流水上的一个 JSON 数组列 —— 所以
/// 「改名」和「删除」本质上是**整批改写一段编码过的字符串**。
/// 这一段测的就是它没有把字符串改坏：
/// 1. 带逗号、带引号、带反斜杠的标签改名之后还能读回来；
/// 2. 改名撞上已有标签时是合并去重，不是并存两个同名；
/// 3. 摘标签不动金额、不动余额（标签不参与任何汇总）。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase db = AppDatabase.instance;
  late TransactionDao txDao;

  setUp(() async {
    final Database database = await db.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
        id: 'acc-a',
        name: '微信钱包',
        balanceCents: 0,
        createdAt: 1,
      ),
    );
    await ProjectDao(database: database).insert(
      const ProjectModel(
        id: 'proj-a',
        name: '夜市摊',
        initialInvestmentCents: 0,
        createdAt: 2,
      ),
    );
  });

  tearDown(() async {
    await db.resetForTest();
  });

  Future<void> seed({
    required String id,
    List<String> tags = const <String>[],
    String? projectId,
    int amountCents = 1000,
  }) async {
    await txDao.insertTransaction(
      TransactionModel(
        id: id,
        amountCents: amountCents,
        type: TransactionType.expense,
        accountId: 'acc-a',
        projectId: projectId,
        date: 1,
        tags: tags,
        createdAt: 1,
        updatedAt: 1,
      ),
    );
  }

  group('queryTagCounts', () {
    test('按标签聚合笔数，同一个标签在两条流水上算两笔', () async {
      await seed(id: 't1', tags: <String>['进货', '报销']);
      await seed(id: 't2', tags: <String>['进货']);
      await seed(id: 't3');

      final Map<String, int> counts = await txDao.queryTagCounts();

      expect(counts['进货'], 2);
      expect(counts['报销'], 1);
      expect(counts.length, 2, reason: '没打标签的流水不该贡献任何键');
    });

    test('personal 视角只数没有项目的流水', () async {
      await seed(id: 't1', tags: <String>['进货']);
      await seed(id: 't2', tags: <String>['进货'], projectId: 'proj-a');

      final Map<String, int> personal =
          await txDao.queryTagCounts(scope: LedgerScope.personal);
      final Map<String, int> all = await txDao.queryTagCounts();

      expect(personal['进货'], 1);
      expect(all['进货'], 2);
    });

    test('标签里带逗号、引号、反斜杠也能原样读回来', () async {
      // 这三个字符是手写 JSON 编解码最容易翻车的地方：
      // 逗号会被当成数组分隔符，引号和反斜杠是转义符。
      const List<String> tricky = <String>[
        'a,b',
        'say "hi"',
        r'back\slash',
      ];
      await seed(id: 't1', tags: tricky);

      final Map<String, int> counts = await txDao.queryTagCounts();

      expect(counts.keys.toSet(), tricky.toSet());
    });
  });

  group('renameTag', () {
    test('改名的笔数等于挂着它的流水数，且旧名不再出现', () async {
      await seed(id: 't1', tags: <String>['进货']);
      await seed(id: 't2', tags: <String>['进货', '报销']);
      await seed(id: 't3', tags: <String>['打车']);

      final int changed = await txDao.renameTag('进货', '采买');

      expect(changed, 2);
      final Map<String, int> counts = await txDao.queryTagCounts();
      expect(counts.containsKey('进货'), isFalse);
      expect(counts['采买'], 2);
      expect(counts['报销'], 1, reason: '同一行上的其它标签不该被动');
      expect(counts['打车'], 1);
    });

    test('改名撞上已有标签时合并去重，不并存两个同名', () async {
      await seed(id: 't1', tags: <String>['进货', '采买']);

      await txDao.renameTag('进货', '采买');

      final TransactionModel row = (await txDao.getById('t1'))!;
      expect(row.tags, <String>['采买'], reason: '同一行合并后只该剩一个');
    });

    test('旧名不存在时返回 0，什么都不改', () async {
      await seed(id: 't1', tags: <String>['进货']);

      expect(await txDao.renameTag('不存在', '新名'), 0);
      expect(await txDao.renameTag('进货', '进货'), 0, reason: '改成自己是空操作');
      expect(await txDao.renameTag('进货', '  '), 0, reason: '空目标要挡掉');
    });

    test('改名不改金额、不改余额', () async {
      await seed(id: 't1', tags: <String>['进货'], amountCents: 5000);
      final int before = (await AccountDao(
        database: await db.open(path: inMemoryDatabasePath),
      ).getById('acc-a'))!
          .balanceCents;

      await txDao.renameTag('进货', '采买');

      final AccountDao after = AccountDao(
        database: await db.open(path: inMemoryDatabasePath),
      );
      expect((await after.getById('acc-a'))!.balanceCents, before);
      expect((await txDao.getById('t1'))!.amountCents, 5000);
    });
  });

  group('deleteTag', () {
    test('摘掉标签只影响挂着它的流水，返回笔数', () async {
      await seed(id: 't1', tags: <String>['进货', '报销']);
      await seed(id: 't2', tags: <String>['进货']);
      await seed(id: 't3', tags: <String>['打车']);

      final int changed = await txDao.deleteTag('进货');

      expect(changed, 2);
      expect((await txDao.getById('t1'))!.tags, <String>['报销']);
      expect((await txDao.getById('t2'))!.tags, isEmpty);
      expect((await txDao.getById('t3'))!.tags, <String>['打车']);
    });

    test('最后一笔标签被摘掉后整列回到空，再查聚合里没有这个键', () async {
      await seed(id: 't1', tags: <String>['进货']);

      await txDao.deleteTag('进货');

      expect(await txDao.queryTagCounts(), isEmpty);
    });

    test('不存在的标签返回 0', () async {
      await seed(id: 't1', tags: <String>['进货']);
      expect(await txDao.deleteTag('不存在'), 0);
      expect(await txDao.deleteTag(''), 0);
    });
  });
}
