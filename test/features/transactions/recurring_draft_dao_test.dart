import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_draft_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/recurring_draft_dao.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';

int _ms(int year, int month, int day, [int hour = 0]) =>
    DateTime(year, month, day, hour).millisecondsSinceEpoch;

/// 周期账单待确认草稿（指令 23 二②）的读写契约。
///
/// 这一层最容易出事的三个点被钉在这里：
/// 1. 铺草稿必须幂等 —— 首页每次进入都调一次，去重失效就是无限增长；
/// 2. 删草稿**不能**动余额 —— 草稿是还没发生的账；
/// 3. 「相近支出」的金额区间是 ±10%，边界要能算准。
///
/// 注意 recurring_drafts.plan_id 是真外键（PRAGMA foreign_keys = ON），
/// 所以每个草稿的来源计划都必须先落库，否则插不进去。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;
  late RecurringDraftDao dao;
  late RecurringPlanDao planDao;
  late TransactionDao txDao;
  late AccountDao accountDao;
  late String accountId;
  late String projectId;

  setUp(() async {
    final database = await db.open(path: inMemoryDatabasePath);
    dao = RecurringDraftDao(database: database);
    planDao = RecurringPlanDao(database: database);
    txDao = TransactionDao(database: database);
    accountDao = AccountDao(database: database);

    final List<AccountModel> accounts = await accountDao.getAll();
    accountId = accounts.first.id;

    final ProjectModel project = ProjectModel.create(
      name: '市集摆摊',
      initialInvestment: 500,
      id: 'p-booth',
      nowMs: _ms(2026, 11, 1),
    );
    await ProjectDao(database: database).insert(project);
    projectId = project.id;
  });

  tearDown(() async {
    await db.resetForTest();
  });

  /// 造一条**已落库**的计划 —— 草稿的 plan_id 是外键，不落库就插不进草稿。
  Future<RecurringPlanModel> mkPlan({
    String name = '摊位费',
    int amountYuan = 35,
    String? project,
    int dayOfMonth = 1,
  }) async {
    final RecurringPlanModel p = RecurringPlanModel.create(
      name: name,
      type: TransactionType.expense,
      amount: amountYuan.toDouble(),
      accountId: accountId,
      projectId: project,
      frequency: RecurrenceFrequency.monthly,
      dayOfMonth: dayOfMonth,
      nowMs: _ms(2026, 11, 1),
    );
    await planDao.insert(p);
    return p;
  }

  group('写入与读回', () {
    test('草稿整组拷自计划，金额落成整数分', () async {
      final RecurringPlanModel p = await mkPlan(project: projectId);

      final RecurringDraftModel draft =
          RecurringDraftModel.fromPlan(p, nowMs: _ms(2026, 11, 1, 9));
      await dao.insert(draft);

      final RecurringDraftModel loaded = (await dao.getById(draft.id))!;
      expect(loaded.planId, p.id);
      expect(loaded.name, '摊位费');
      expect(loaded.amountCents, 3500);
      expect(loaded.type, TransactionType.expense);
      expect(loaded.accountId, accountId);
      expect(loaded.projectId, projectId);
      expect(loaded.dueAt, p.nextDueAt);
      expect(loaded.status, DraftStatus.pending);
      expect(loaded.isPending, isTrue);
      expect(loaded.amountText, '35.00');
    });

    test('默认只取待确认，ignored 的行不出现', () async {
      final RecurringDraftModel a = RecurringDraftModel.fromPlan(
        await mkPlan(name: 'A'),
        nowMs: _ms(2026, 11, 1),
      );
      final RecurringDraftModel b = RecurringDraftModel.fromPlan(
        await mkPlan(name: 'B'),
        nowMs: _ms(2026, 11, 1),
      ).copyWith(status: DraftStatus.ignored);
      await dao.insert(a);
      await dao.insert(b);

      final List<RecurringDraftModel> pending = await dao.getAll();
      expect(pending.length, 1);
      expect(pending.first.name, 'A');

      final List<RecurringDraftModel> all =
          await dao.getAll(onlyPending: false);
      expect(all.length, 2);
    });

    test('列表按到期日升序：早该确认的排前面', () async {
      final RecurringDraftModel late = RecurringDraftModel.fromPlan(
        await mkPlan(name: '晚'),
        dueAt: _ms(2026, 11, 20),
        nowMs: _ms(2026, 11, 1),
      );
      final RecurringDraftModel early = RecurringDraftModel.fromPlan(
        await mkPlan(name: '早'),
        dueAt: _ms(2026, 11, 3),
        nowMs: _ms(2026, 11, 1),
      );
      await dao.insert(late);
      await dao.insert(early);

      final List<RecurringDraftModel> rows = await dao.getAll();
      expect(
        rows.map((RecurringDraftModel d) => d.name).toList(),
        <String>['早', '晚'],
      );
    });

    test('countPending 只数待确认', () async {
      expect(await dao.countPending(), 0);
      await dao.insert(RecurringDraftModel.fromPlan(await mkPlan(name: 'A')));
      await dao.insert(RecurringDraftModel.fromPlan(await mkPlan(name: 'B')));
      await dao.insert(
        RecurringDraftModel.fromPlan(await mkPlan(name: 'C'))
            .copyWith(status: DraftStatus.ignored),
      );
      expect(await dao.countPending(), 2);
    });
  });

  group('铺草稿的幂等去重', () {
    test('同计划同到期日只算一次', () async {
      final RecurringPlanModel p = await mkPlan();

      expect(await dao.existsForPlan(p.id, p.nextDueAt), isFalse);
      await dao.insert(RecurringDraftModel.fromPlan(p));
      expect(await dao.existsForPlan(p.id, p.nextDueAt), isTrue);
    });

    test('同计划不同到期日算两期，互不影响', () async {
      final RecurringPlanModel p = await mkPlan();
      await dao.insert(RecurringDraftModel.fromPlan(p));

      expect(
        await dao.existsForPlan(p.id, _ms(2026, 12, 1)),
        isFalse,
        reason: '12 月那一期还没铺',
      );
    });

    test('同到期日不同计划各算各的', () async {
      final RecurringPlanModel a = await mkPlan(name: 'A');
      final RecurringPlanModel b = await mkPlan(name: 'B');
      await dao.insert(RecurringDraftModel.fromPlan(a));

      expect(await dao.existsForPlan(b.id, b.nextDueAt), isFalse);
    });
  });

  group('删除与余额', () {
    test('删草稿不动账户余额', () async {
      final int before = (await accountDao.getById(accountId))!.balanceCents;

      final RecurringDraftModel draft =
          RecurringDraftModel.fromPlan(await mkPlan(amountYuan: 1800));
      await dao.insert(draft);
      await dao.delete(draft.id);

      final int after = (await accountDao.getById(accountId))!.balanceCents;
      expect(after, before, reason: '草稿是「还没发生」的账，任何操作都不能改余额');
      expect(await dao.getById(draft.id), isNull);
    });

    test('deleteMany 整批一个事务，返回删除条数', () async {
      final List<RecurringDraftModel> drafts = <RecurringDraftModel>[
        for (int i = 0; i < 3; i++)
          RecurringDraftModel.fromPlan(await mkPlan(name: 'P$i')),
      ];
      for (final RecurringDraftModel d in drafts) {
        await dao.insert(d);
      }

      final int removed =
          await dao.deleteMany(drafts.map((RecurringDraftModel d) => d.id));
      expect(removed, 3);
      expect(await dao.getAll(onlyPending: false), isEmpty);
    });

    test('deleteMany 空列表直接返回 0，不抛错', () async {
      expect(await dao.deleteMany(const <String>[]), 0);
    });

    test('clear 清空整表', () async {
      await dao.insert(RecurringDraftModel.fromPlan(await mkPlan(name: 'A')));
      await dao.insert(RecurringDraftModel.fromPlan(await mkPlan(name: 'B')));
      expect(await dao.clear(), 2);
      expect(await dao.countPending(), 0);
    });
  });

  group('相近支出计数', () {
    Future<void> seedExpense({
      required int amountCents,
      required int when,
      String? project,
      TransactionType type = TransactionType.expense,
    }) async {
      await txDao.insertTransaction(
        TransactionModel.createFromCents(
          amountCents: amountCents,
          type: type,
          accountId: accountId,
          projectId: project,
          date: when,
          nowMs: when,
        ),
      );
    }

    test('同项目同一天 ±10% 内的支出被数出来', () async {
      await seedExpense(
        amountCents: 32000,
        when: _ms(2026, 11, 29, 9),
        project: projectId,
      );
      await seedExpense(
        amountCents: 29000,
        when: _ms(2026, 11, 29, 15),
        project: projectId,
      );

      final int count = await dao.countSimilarTransactions(
        dayStartMs: _ms(2026, 11, 29),
        dayEndMs: _ms(2026, 11, 30),
        projectId: projectId,
        amountCents: 32000,
      );
      expect(count, 2, reason: '29000 落在 28800~35200 区间内');
    });

    test('超出 ±10% 的不算', () async {
      await seedExpense(
        amountCents: 50000,
        when: _ms(2026, 11, 29, 9),
        project: projectId,
      );

      final int count = await dao.countSimilarTransactions(
        dayStartMs: _ms(2026, 11, 29),
        dayEndMs: _ms(2026, 11, 30),
        projectId: projectId,
        amountCents: 32000,
      );
      expect(count, 0);
    });

    test('别的日期、别的项目、收入都不算', () async {
      await seedExpense(
        amountCents: 32000,
        when: _ms(2026, 11, 28, 9),
        project: projectId,
      );
      await seedExpense(amountCents: 32000, when: _ms(2026, 11, 29, 9));
      await seedExpense(
        amountCents: 32000,
        when: _ms(2026, 11, 29, 10),
        project: projectId,
        type: TransactionType.income,
      );

      final int count = await dao.countSimilarTransactions(
        dayStartMs: _ms(2026, 11, 29),
        dayEndMs: _ms(2026, 11, 30),
        projectId: projectId,
        amountCents: 32000,
      );
      expect(count, 0);
    });

    test('projectId 为空时只数「个人日常」的支出', () async {
      await seedExpense(amountCents: 32000, when: _ms(2026, 11, 29, 9));
      await seedExpense(
        amountCents: 32000,
        when: _ms(2026, 11, 29, 11),
        project: projectId,
      );

      final int count = await dao.countSimilarTransactions(
        dayStartMs: _ms(2026, 11, 29),
        dayEndMs: _ms(2026, 11, 30),
        projectId: null,
        amountCents: 32000,
      );
      expect(count, 1);
    });
  });
}
