import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/transaction_filter.dart';

/// 筛选与批量操作（指令 22 一②③）的 DAO 契约。
///
/// 筛选是「用户以为他筛了、其实没筛」的高发区：
/// 时间边界差一天、金额差一分、关键词里的 % 被当通配符 —— 全都不会报错，
/// 只会让用户看着一份错账。所以每一条筛选条件都单独钉一遍。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;
  late Database database;
  late TransactionDao txDao;
  late AccountDao accountDao;
  late ProjectDao projectDao;

  /// 分类 id 是种子随机生成的，测试里按名字查出来再用 ——
  /// 写死 'cat-food' 会撞上 transactions.category_id 的外键。
  late String catFood;
  late String catStock;
  late String catSales;
  late String catBooth;

  Future<String> categoryIdOf(String name) async {
    final rows = await database.query('categories',
        columns: <String>['id'],
        where: 'name = ?',
        whereArgs: <Object?>[name],
        limit: 1);
    return rows.first['id']! as String;
  }

  setUp(() async {
    database = await db.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    accountDao = AccountDao(database: database);
    projectDao = ProjectDao(database: database);
    catFood = await categoryIdOf('餐饮');
    catStock = await categoryIdOf('进货/材料');
    catSales = await categoryIdOf('销售收入');
    catBooth = await categoryIdOf('摊位费');

    for (final AccountModel account in <AccountModel>[
      const AccountModel(
          id: 'acc-wechat', name: '微信钱包', balanceCents: 100000, createdAt: 1),
      const AccountModel(
          id: 'acc-bank', name: '招商银行', balanceCents: 100000, createdAt: 2),
    ]) {
      await accountDao.insert(account);
    }
    for (final String id in <String>['proj-a', 'proj-b']) {
      await projectDao.insert(ProjectModel(
        id: id,
        name: id,
        initialInvestmentCents: 0,
        createdAt: 3,
      ));
    }
  });

  tearDown(() async {
    await db.resetForTest();
  });

  /// 造一批覆盖各种维度的流水：日期、类型、金额、归属、备注。
  Future<void> seed() async {
    final List<TransactionModel> rows = <TransactionModel>[
      // 10/01 微信 餐饮 30 元 个人日常，备注里带一个百分号
      TransactionModel.createFromCents(
        amountCents: 3000,
        type: TransactionType.expense,
        accountId: 'acc-wechat',
        categoryId: catFood,
        note: '省了 50% 的团购',
        date: DateTime(2026, 10, 1, 12).millisecondsSinceEpoch,
        id: 'tx-1',
      ),
      // 10/15 银行 进货 500 元 归 proj-a
      TransactionModel.createFromCents(
        amountCents: 50000,
        type: TransactionType.expense,
        accountId: 'acc-bank',
        categoryId: catStock,
        projectId: 'proj-a',
        note: '进货',
        date: DateTime(2026, 10, 15, 9).millisecondsSinceEpoch,
        id: 'tx-2',
      ),
      // 11/05 微信 收入 800 元 归 proj-a
      TransactionModel.createFromCents(
        amountCents: 80000,
        type: TransactionType.income,
        accountId: 'acc-wechat',
        categoryId: catSales,
        projectId: 'proj-a',
        note: '摆摊收入',
        date: DateTime(2026, 11, 5, 20).millisecondsSinceEpoch,
        id: 'tx-3',
      ),
      // 11/20 银行→微信 转账 200 元
      TransactionModel.createFromCents(
        amountCents: 20000,
        type: TransactionType.transfer,
        accountId: 'acc-bank',
        targetAccountId: 'acc-wechat',
        date: DateTime(2026, 11, 20, 8).millisecondsSinceEpoch,
        id: 'tx-4',
      ),
      // 11/29 现金 摊位费 80 元 归 proj-b
      TransactionModel.createFromCents(
        amountCents: 8000,
        type: TransactionType.expense,
        accountId: 'acc-wechat',
        categoryId: catBooth,
        projectId: 'proj-b',
        note: '夜市摊位',
        date: DateTime(2026, 11, 29, 18).millisecondsSinceEpoch,
        id: 'tx-5',
      ),
    ];
    for (final TransactionModel row in rows) {
      await txDao.insertTransaction(row);
    }
  }

  Future<Set<String>> idsOf(TransactionFilter filter) async {
    final List<TransactionModel> rows =
        await txDao.queryTransactions(filter: filter);
    return rows.map((TransactionModel t) => t.id).toSet();
  }

  group('筛选：时间', () {
    test('startDate/endDate 都是闭区间，边界那一天不能被漏掉', () async {
      await seed();
      final Set<String> ids = await idsOf(TransactionFilter(
        startDate: DateTime(2026, 10, 1).millisecondsSinceEpoch,
        endDate: DateTime(2026, 11, 5, 23, 59, 59).millisecondsSinceEpoch,
      ));
      expect(ids, <String>{'tx-1', 'tx-2', 'tx-3'});
    });
  });

  group('筛选：类型与金额', () {
    test('按类型只留支出', () async {
      await seed();
      final Set<String> ids =
          await idsOf(const TransactionFilter(type: TransactionType.expense));
      expect(ids, <String>{'tx-1', 'tx-2', 'tx-5'});
    });

    test('金额区间按分比较，边界值算命中', () async {
      await seed();
      expect(
        await idsOf(const TransactionFilter(
            minAmountCents: 8000, maxAmountCents: 50000)),
        <String>{'tx-2', 'tx-4', 'tx-5'},
      );
    });
  });

  group('筛选：归属', () {
    test('onlyPersonal 只看个人日常', () async {
      await seed();
      expect(await idsOf(const TransactionFilter(onlyPersonal: true)),
          <String>{'tx-1', 'tx-4'});
    });

    test('指定项目只留那个项目', () async {
      await seed();
      expect(
          await idsOf(const TransactionFilter(projectIds: <String>{'proj-a'})),
          <String>{'tx-2', 'tx-3'});
    });
  });

  group('筛选：账户', () {
    test('转账命中转出方与转入方任意一侧都算', () async {
      await seed();
      final Set<String> ids = await idsOf(
          const TransactionFilter(accountIds: <String>{'acc-bank'}));
      expect(ids, <String>{'tx-2', 'tx-4'}, reason: 'tx-4 是银行转出');
    });
  });

  group('筛选：关键词', () {
    test('关键词命中备注', () async {
      await seed();
      expect(await idsOf(const TransactionFilter(keyword: '进货')),
          <String>{'tx-2'});
    });

    test('备注里的 % 是字面量，不是通配符', () async {
      await seed();
      // 不做 ESCAPE 的话 '%50%%' 会把所有行都匹配上。
      expect(await idsOf(const TransactionFilter(keyword: '50%')),
          <String>{'tx-1'});
    });

    test('只输空格等于没筛', () async {
      await seed();
      expect((await idsOf(const TransactionFilter(keyword: '   '))).length, 5);
    });
  });

  group('筛选：组合与计数', () {
    test('多个条件是 AND，不是 OR', () async {
      await seed();
      final Set<String> ids = await idsOf(const TransactionFilter(
        type: TransactionType.expense,
        projectIds: <String>{'proj-a'},
      ));
      expect(ids, <String>{'tx-2'});
    });

    test('activeCount 数的是真正生效的条件个数', () {
      expect(const TransactionFilter().activeCount, 0);
      expect(const TransactionFilter(type: TransactionType.expense).activeCount,
          1);
      expect(
        const TransactionFilter(
          type: TransactionType.expense,
          keyword: '进货',
          minAmountCents: 100,
        ).activeCount,
        3,
      );
    });
  });

  group('批量删除', () {
    test('一次删多笔，返回真实删除数', () async {
      await seed();
      expect(await txDao.deleteTransactions(<String>['tx-1', 'tx-2']), 2);
      expect((await txDao.queryTransactions()).length, 3);
    });

    test('删掉的账把钱退回账户', () async {
      await seed();
      final int before = (await accountDao.getAll())
          .firstWhere((AccountModel a) => a.id == 'acc-wechat')
          .balanceCents;
      await txDao.deleteTransactions(<String>['tx-1']);
      final int after = (await accountDao.getAll())
          .firstWhere((AccountModel a) => a.id == 'acc-wechat')
          .balanceCents;
      expect(after - before, 3000, reason: '删支出 = 把钱退回来');
    });

    test('id 不存在时跳过而不报错，返回实际删掉的数', () async {
      await seed();
      expect(await txDao.deleteTransactions(<String>['tx-1', '不存在']), 1);
    });

    test('空集合直接返回 0', () async {
      await seed();
      expect(await txDao.deleteTransactions(<String>[]), 0);
    });
  });

  group('批量改写', () {
    test('改归属不动钱', () async {
      await seed();
      final int before = (await accountDao.getAll())
          .firstWhere((AccountModel a) => a.id == 'acc-wechat')
          .balanceCents;

      expect(
          await txDao.batchUpdate(
              ids: <String>['tx-1', 'tx-5'], newProjectId: 'proj-a'),
          2);
      final List<TransactionModel> rows = await txDao.queryTransactions();
      expect(rows.firstWhere((TransactionModel t) => t.id == 'tx-1').projectId,
          'proj-a');
      expect(
          (await accountDao.getAll())
              .firstWhere((AccountModel a) => a.id == 'acc-wechat')
              .balanceCents,
          before,
          reason: '改归属不该碰余额');
    });

    test('清空归属：回到个人日常', () async {
      await seed();
      expect(await txDao.batchUpdate(ids: <String>['tx-2'], clearProject: true),
          1);
      final List<TransactionModel> rows = await txDao.queryTransactions();
      expect(rows.firstWhere((TransactionModel t) => t.id == 'tx-2').projectId,
          isNull);
    });

    test('改账户：旧账户退回、新账户记上，总额守恒', () async {
      await seed();
      final int wechatBefore = (await accountDao.getAll())
          .firstWhere((AccountModel a) => a.id == 'acc-wechat')
          .balanceCents;
      final int bankBefore = (await accountDao.getAll())
          .firstWhere((AccountModel a) => a.id == 'acc-bank')
          .balanceCents;

      // tx-1 是微信支出 30 元，改到银行：微信 +30，银行 -30。
      expect(
          await txDao
              .batchUpdate(ids: <String>['tx-1'], newAccountId: 'acc-bank'),
          1);
      final List<AccountModel> after = await accountDao.getAll();
      expect(
          after
              .firstWhere((AccountModel a) => a.id == 'acc-wechat')
              .balanceCents,
          wechatBefore + 3000);
      expect(
          after.firstWhere((AccountModel a) => a.id == 'acc-bank').balanceCents,
          bankBefore - 3000);
      expect(
        after.fold<int>(0, (int sum, AccountModel a) => sum + a.balanceCents),
        wechatBefore + bankBefore,
        reason: '改账户只是搬家，总额不变',
      );
    });

    test('改分类不动钱，转账没有分类所以跳过', () async {
      await seed();
      expect(
        await txDao.batchUpdate(
            ids: <String>['tx-1', 'tx-4'], newCategoryId: catBooth),
        1,
        reason: 'tx-4 是转账，没有分类可改',
      );
      final List<TransactionModel> rows = await txDao.queryTransactions();
      expect(rows.firstWhere((TransactionModel t) => t.id == 'tx-1').categoryId,
          catBooth);
    });

    test('一个参数都不给时返回 0，不做无意义的遍历', () async {
      await seed();
      expect(await txDao.batchUpdate(ids: <String>['tx-1']), 0);
    });
  });
}
