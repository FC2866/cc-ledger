import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/recurring_plan_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/recurring_plan_dao.dart';
import 'package:ledger/features/transactions/domain/recurrence_schedule.dart';

int _ms(int year, int month, int day) =>
    DateTime(year, month, day).millisecondsSinceEpoch;

/// 周期账单计划（指令 22 二①）的读写契约。
///
/// 两个容易出事的点被钉在这里：
/// 1. 「已到期」必须是当天零点比较，不是 24 小时窗口；
/// 2. 入账与推进到期日必须一起发生 —— 只入账不推进 = 用户重复记两次。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  final db = AppDatabase.instance;
  late RecurringPlanDao dao;
  late String accountId;

  setUp(() async {
    final database = await db.open(path: inMemoryDatabasePath);
    dao = RecurringPlanDao(database: database);
    final List<AccountModel> accounts =
        await AccountDao(database: database).getAll();
    accountId = accounts.first.id;
  });

  tearDown(() async {
    await db.resetForTest();
  });

  group('写入与读回', () {
    test('月租计划：频率、号数、到期日都落得住', () async {
      final RecurringPlanModel plan = RecurringPlanModel.create(
        name: '房租',
        type: TransactionType.expense,
        amount: 1800,
        accountId: accountId,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 15,
        nowMs: _ms(2026, 11, 29),
      );
      await dao.insert(plan);

      final RecurringPlanModel loaded = (await dao.getById(plan.id))!;
      expect(loaded.name, '房租');
      expect(loaded.amountCents, 180000);
      expect(loaded.frequency, RecurrenceFrequency.monthly);
      expect(loaded.dayOfMonth, 15);
      expect(loaded.dayOfWeek, isNull, reason: '月计划不该带星期几');
      expect(loaded.nextDueAt, _ms(2026, 12, 15));
      expect(loaded.isEnabled, isTrue);
      expect(loaded.frequencyLabel, '每月 15 日');
    });

    test('周计划只存星期几，不存号数', () async {
      final RecurringPlanModel plan = RecurringPlanModel.create(
        name: '每周进货',
        type: TransactionType.expense,
        amount: 320,
        frequency: RecurrenceFrequency.weekly,
        dayOfWeek: 3,
        nowMs: _ms(2026, 11, 29),
      );
      await dao.insert(plan);

      final RecurringPlanModel loaded = (await dao.getById(plan.id))!;
      expect(loaded.dayOfWeek, 3);
      expect(loaded.dayOfMonth, isNull);
      expect(loaded.frequencyLabel, '每周三');
    });
  });

  group('到期查询', () {
    test('当天到期算到期，明天的还没到', () async {
      final RecurringPlanModel today = RecurringPlanModel.create(
        name: '今天',
        type: TransactionType.expense,
        amount: 10,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 29,
        nowMs: _ms(2026, 11, 29),
      );
      final RecurringPlanModel tomorrow = RecurringPlanModel.create(
        name: '明天',
        type: TransactionType.expense,
        amount: 10,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 30,
        nowMs: _ms(2026, 11, 29),
      );
      await dao.insert(today);
      await dao.insert(tomorrow);

      final List<RecurringPlanModel> due = await dao.getDue(_ms(2026, 11, 29));
      expect(
          due.map((RecurringPlanModel p) => p.name).toList(), <String>['今天']);
    });

    test('逾期很久的仍然在「已到期」里，不会因为过了几天就消失', () async {
      final RecurringPlanModel overdue = RecurringPlanModel.create(
        name: '逾期房租',
        type: TransactionType.expense,
        amount: 1800,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 1,
        nowMs: _ms(2026, 11, 1),
      );
      await dao.insert(overdue);

      final List<RecurringPlanModel> due = await dao.getDue(_ms(2026, 11, 29));
      expect(due.length, 1);
      expect(due.single.dueLabelAt(_ms(2026, 11, 29)), '逾期 28 天');
    });

    test('停用的计划不提醒', () async {
      final RecurringPlanModel plan = RecurringPlanModel.create(
        name: '会员费',
        type: TransactionType.expense,
        amount: 15,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 29,
        nowMs: _ms(2026, 11, 29),
      );
      await dao.insert(plan);
      expect((await dao.getDue(_ms(2026, 11, 29))).length, 1);

      await dao.setEnabled(plan.id, false);
      expect(await dao.getDue(_ms(2026, 11, 29)), isEmpty);
      expect((await dao.getById(plan.id))!.isEnabled, isFalse);
    });

    test('列表排序：启用的在前，同类按到期日从早到晚', () async {
      final RecurringPlanModel later = RecurringPlanModel.create(
        name: '晚的',
        type: TransactionType.expense,
        amount: 10,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 20,
        nowMs: _ms(2026, 11, 1),
      );
      final RecurringPlanModel sooner = RecurringPlanModel.create(
        name: '早的',
        type: TransactionType.expense,
        amount: 10,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 5,
        nowMs: _ms(2026, 11, 1),
      );
      final RecurringPlanModel disabled = RecurringPlanModel.create(
        name: '停用的',
        type: TransactionType.expense,
        amount: 10,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 1,
        nowMs: _ms(2026, 11, 1),
      );
      await dao.insert(later);
      await dao.insert(sooner);
      await dao.insert(disabled);
      await dao.setEnabled(disabled.id, false);

      final List<String> names =
          (await dao.getAll()).map((RecurringPlanModel p) => p.name).toList();
      expect(names, <String>['早的', '晚的', '停用的']);
    });
  });

  group('入账与推进', () {
    test('markRun 同时记账所需数据与下一次到期日，不会留下「账记了提醒还在」', () async {
      final RecurringPlanModel plan = RecurringPlanModel.create(
        name: '房租',
        type: TransactionType.expense,
        amount: 1800,
        accountId: accountId,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 15,
        nowMs: _ms(2026, 11, 29),
      );
      await dao.insert(plan);

      final RecurringPlanModel next =
          await dao.markRun(plan, runAtMs: _ms(2026, 12, 15));
      expect(next.nextDueAt, _ms(2027, 1, 15));
      expect(next.lastRunAt, _ms(2026, 12, 15));

      final RecurringPlanModel loaded = (await dao.getById(plan.id))!;
      expect(loaded.nextDueAt, _ms(2027, 1, 15), reason: '推进必须真的落库');
      expect(await dao.getDue(_ms(2026, 12, 15)), isEmpty,
          reason: '推走后当天就不再提醒');
    });

    test('生成的流水带上计划名与到期日，事后翻账能认出来源', () {
      final RecurringPlanModel plan = RecurringPlanModel.create(
        name: '房租',
        type: TransactionType.expense,
        amount: 1800,
        accountId: 'acc-1',
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 15,
        nowMs: _ms(2026, 11, 29),
      );
      final TransactionModel tx = plan.toTransaction(nowMs: _ms(2026, 12, 15));

      expect(tx.amountCents, 180000);
      expect(tx.note, '房租');
      expect(tx.date, _ms(2026, 12, 15));
      expect(tx.sourceType, TransactionSource.manual,
          reason: '周期账单是用户点确认才入账的，不是系统擅自动账');
    });
  });

  group('删除', () {
    test('删掉后读不到，也不在到期列表里', () async {
      final RecurringPlanModel plan = RecurringPlanModel.create(
        name: '临时',
        type: TransactionType.expense,
        amount: 1,
        frequency: RecurrenceFrequency.monthly,
        dayOfMonth: 29,
        nowMs: _ms(2026, 11, 29),
      );
      await dao.insert(plan);
      await dao.delete(plan.id);

      expect(await dao.getById(plan.id), isNull);
      expect(await dao.getDue(_ms(2026, 11, 29)), isEmpty);
    });
  });
}
