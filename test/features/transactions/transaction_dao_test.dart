import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/core/money.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// TransactionDao 的行为契约。
///
/// 重点是两件容易写错、写错了也不报错的事：
/// 1. 三视角 WHERE 骨架（模式 A/B/C）是否真的过滤对了；
/// 2. 转账失败时，余额变更和交易行是否一起回滚（半成功 = 账目永久错位）。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;

  late TransactionDao txDao;
  late AccountDao accountDao;
  late ProjectDao projectDao;
  late AccountModel wechat;
  late AccountModel bank;
  late AccountModel cash;

  setUp(() async {
    final database = await db.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    accountDao = AccountDao(database: database);
    projectDao = ProjectDao(database: database);

    // 用固定 id，断言里好读。
    wechat = const AccountModel(
      id: 'acc-wechat',
      name: '微信钱包',
      balanceCents: 0,
      createdAt: 1,
    );
    bank = const AccountModel(
      id: 'acc-bank',
      name: '招商银行',
      balanceCents: 0,
      createdAt: 2,
    );
    cash = const AccountModel(
      id: 'acc-cash',
      name: '现金',
      balanceCents: 0,
      createdAt: 3,
    );
    for (final account in <AccountModel>[wechat, bank, cash]) {
      await accountDao.insert(account);
    }

    // transactions.project_id 有 REFERENCES projects(id)，项目不存在时插入流水
    // 会被 SQLite 直接拒绝（error 787）。三视角测试要用 proj-a / proj-b，
    // 所以先建好这两条项目行——这不是测试的妥协，是外键在正常工作。
    for (final id in <String>['proj-a', 'proj-b']) {
      await projectDao.insert(ProjectModel(
        id: id,
        name: id,
        initialInvestmentCents: 0,
        createdAt: 4,
      ));
    }
  });

  tearDown(() async {
    await db.resetForTest();
  });

  group('三视角查询（主文档 4.2 模式 A/B/C）', () {
    /// 造一批混合数据：2 条个人日常、2 条属于 proj-a、1 条属于 proj-b。
    Future<void> seedMixedTransactions() async {
      final base = <TransactionModel>[
        TransactionModel.createFromCents(
          amountCents: 2000,
          type: TransactionType.expense,
          accountId: 'acc-wechat',
          date: 1000,
          id: 'tx-p1',
        ),
        TransactionModel.createFromCents(
          amountCents: 500000,
          type: TransactionType.income,
          accountId: 'acc-bank',
          date: 2000,
          id: 'tx-p2',
        ),
        TransactionModel.createFromCents(
          amountCents: 3000,
          type: TransactionType.expense,
          accountId: 'acc-cash',
          projectId: 'proj-a',
          date: 3000,
          id: 'tx-a1',
        ),
        TransactionModel.createFromCents(
          amountCents: 9000,
          type: TransactionType.income,
          accountId: 'acc-cash',
          projectId: 'proj-a',
          date: 4000,
          id: 'tx-a2',
        ),
        TransactionModel.createFromCents(
          amountCents: 1500,
          type: TransactionType.expense,
          accountId: 'acc-wechat',
          projectId: 'proj-b',
          date: 5000,
          id: 'tx-b1',
        ),
      ];
      for (final transaction in base) {
        await txDao.insertTransaction(transaction);
      }
    }

    test('模式 A（personal）：只返回 project_id IS NULL 的流水', () async {
      await seedMixedTransactions();

      final rows = await txDao.getTransactions(scope: LedgerScope.personal);

      expect(rows.map((t) => t.id).toSet(), <String>{'tx-p1', 'tx-p2'});
      expect(rows.every((t) => t.projectId == null), isTrue);
    });

    test('模式 B（all）：全盘汇总，五个项目都算进来', () async {
      await seedMixedTransactions();

      final rows = await txDao.getTransactions(scope: LedgerScope.all);

      expect(rows.length, 5);
      expect(rows.map((t) => t.projectId).toSet(),
          <String?>{null, 'proj-a', 'proj-b'});
    });

    test('模式 C（project）：只返回指定项目，且与模式 A 无交集', () async {
      await seedMixedTransactions();

      final projectA = await txDao.getTransactions(
        scope: LedgerScope.project,
        projectId: 'proj-a',
      );

      expect(projectA.map((t) => t.id).toSet(), <String>{'tx-a1', 'tx-a2'});
      expect(projectA.every((t) => t.projectId == 'proj-a'), isTrue);

      final personal = await txDao.getTransactions(scope: LedgerScope.personal);
      final overlap = projectA.map((t) => t.id).toSet()
        ..retainAll(personal.map((t) => t.id).toSet());
      expect(overlap, isEmpty, reason: '模式 A 与模式 C 必须互斥');
    });

    test('模式 C 不传 projectId 直接抛 ArgumentError（不静默退化成全盘）', () async {
      await seedMixedTransactions();

      expect(
        () => txDao.getTransactions(scope: LedgerScope.project),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('count 与三个视角一致', () async {
      await seedMixedTransactions();

      expect(await txDao.count(scope: LedgerScope.personal), 2);
      expect(await txDao.count(scope: LedgerScope.all), 5);
      expect(await txDao.count(scope: LedgerScope.project, projectId: 'proj-a'),
          2);
    });

    test('时间区间过滤在三种视角下都生效', () async {
      await seedMixedTransactions();

      final rows = await txDao.getTransactions(
        scope: LedgerScope.all,
        startDate: 3000,
        endDate: 4000,
      );
      expect(rows.map((t) => t.id).toSet(), <String>{'tx-a1', 'tx-a2'});
    });
  });

  group('余额联动', () {
    test('支出扣减账户余额，收入增加账户余额', () async {
      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 3000,
        type: TransactionType.expense,
        accountId: 'acc-wechat',
        date: 1,
      ));
      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 100000,
        type: TransactionType.income,
        accountId: 'acc-bank',
        date: 2,
      ));

      expect((await accountDao.getById('acc-wechat'))!.balanceCents, -3000);
      expect((await accountDao.getById('acc-bank'))!.balanceCents, 100000);
    });

    test('转账：转出账户减、转入账户加，总额守恒', () async {
      await accountDao.updateBalanceAbsolute('acc-wechat', 10000);

      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 4000,
        type: TransactionType.transfer,
        accountId: 'acc-wechat',
        targetAccountId: 'acc-bank',
        date: 1,
      ));

      final from = (await accountDao.getById('acc-wechat'))!.balanceCents;
      final to = (await accountDao.getById('acc-bank'))!.balanceCents;
      expect(from, 6000);
      expect(to, 4000);
      expect(from + to, 10000, reason: '转账不创造也不销毁钱');
    });

    test('转账不计入项目收支（signedAmountCents 为 0）', () {
      final transfer = TransactionModel.createFromCents(
        amountCents: 4000,
        type: TransactionType.transfer,
        accountId: 'acc-wechat',
        targetAccountId: 'acc-bank',
        projectId: 'proj-a',
      );
      expect(transfer.signedAmountCents, 0);
    });
  });

  group('失败回滚', () {
    test('转账目标账户不存在：交易行不落库，转出账户余额不变', () async {
      await accountDao.updateBalanceAbsolute('acc-wechat', 10000);
      final before = (await accountDao.getById('acc-wechat'))!.balanceCents;

      final bad = TransactionModel.createFromCents(
        amountCents: 4000,
        type: TransactionType.transfer,
        accountId: 'acc-wechat',
        targetAccountId: 'acc-not-exist',
        date: 1,
        id: 'tx-bad-transfer',
      );

      await expectLater(
        () => txDao.insertTransaction(bad),
        throwsA(isA<StateError>()),
      );

      expect(
        await txDao.getById('tx-bad-transfer'),
        isNull,
        reason: '回滚后交易行必须不存在',
      );
      expect(
        (await accountDao.getById('acc-wechat'))!.balanceCents,
        before,
        reason: '回滚后转出账户余额必须原样不动',
      );
      expect((await accountDao.getById('acc-bank'))!.balanceCents, 0);
      expect(await txDao.count(scope: LedgerScope.all), 0);
    });

    test('普通支出账户不存在同样整体回滚', () async {
      final bad = TransactionModel.createFromCents(
        amountCents: 100,
        type: TransactionType.expense,
        accountId: 'acc-not-exist',
        date: 1,
        id: 'tx-bad-expense',
      );

      // 两条防线都会拦住它，谁先到取决于 SQLite：
      // - transactions.account_id 的 REFERENCES accounts(id) 在 INSERT 时就拒绝（787）；
      // - 即使没有外键，_applyDelta 发现受影响行数 0 也会抛 StateError。
      // 测试关心的是「整体回滚」这个结果，不是抛的是哪一类异常。
      await expectLater(
        () => txDao.insertTransaction(bad),
        throwsA(anyOf(isA<StateError>(), isA<DatabaseException>())),
      );
      expect(
        await txDao.count(scope: LedgerScope.all),
        0,
        reason: '交易行必须整体回滚，不能留下半条',
      );
    });

    test('回滚后数据库仍可继续正常写入（事务未残留）', () async {
      await accountDao.updateBalanceAbsolute('acc-wechat', 5000);

      await expectLater(
        () => txDao.insertTransaction(TransactionModel.createFromCents(
          amountCents: 100,
          type: TransactionType.transfer,
          accountId: 'acc-wechat',
          targetAccountId: 'acc-missing',
          date: 1,
        )),
        throwsA(isA<StateError>()),
      );

      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 1000,
        type: TransactionType.expense,
        accountId: 'acc-wechat',
        date: 2,
      ));

      expect((await accountDao.getById('acc-wechat'))!.balanceCents, 4000);
      expect(await txDao.count(scope: LedgerScope.all), 1);
    });
  });

  group('入参校验', () {
    test('金额必须为正数', () async {
      expect(
        () => txDao.insertTransaction(TransactionModel.createFromCents(
          amountCents: 0,
          type: TransactionType.expense,
          accountId: 'acc-wechat',
          date: 1,
        )),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('转账的转出与转入不能是同一账户', () async {
      expect(
        () => txDao.insertTransaction(TransactionModel.createFromCents(
          amountCents: 100,
          type: TransactionType.transfer,
          accountId: 'acc-wechat',
          targetAccountId: 'acc-wechat',
          date: 1,
        )),
        throwsA(isA<ArgumentError>()),
      );
    });

    test('非转账交易必须指定账户', () async {
      expect(
        () => txDao.insertTransaction(TransactionModel.createFromCents(
          amountCents: 100,
          type: TransactionType.income,
          date: 1,
        )),
        throwsA(isA<ArgumentError>()),
      );
    });
  });

  group('金额精度', () {
    test('元转分再转回元不丢精度（0.1 + 0.2 的经典陷阱）', () async {
      await txDao.insertTransaction(TransactionModel.create(
        amount: 0.1,
        type: TransactionType.expense,
        accountId: 'acc-wechat',
        date: 1,
      ));
      await txDao.insertTransaction(TransactionModel.create(
        amount: 0.2,
        type: TransactionType.expense,
        accountId: 'acc-wechat',
        date: 2,
      ));

      final balance = (await accountDao.getById('acc-wechat'))!.balanceCents;
      expect(balance, -30,
          reason: '0.1 元 + 0.2 元必须恰好是 30 分，不是 0.30000000000000004');
      expect(Money.toYuan(balance), -0.3);
    });
  });

  group('删除交易', () {
    test('删除支出后余额复原', () async {
      final transaction = TransactionModel.createFromCents(
        amountCents: 2500,
        type: TransactionType.expense,
        accountId: 'acc-wechat',
        date: 1,
        id: 'tx-del',
      );
      await txDao.insertTransaction(transaction);
      expect((await accountDao.getById('acc-wechat'))!.balanceCents, -2500);

      await txDao.deleteTransaction('tx-del');

      expect((await accountDao.getById('acc-wechat'))!.balanceCents, 0);
      expect(await txDao.getById('tx-del'), isNull);
    });
  });
}
