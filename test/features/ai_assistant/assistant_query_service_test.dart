import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/ai_assistant/domain/models/cleaning_candidate.dart';
import 'package:ledger/features/ai_assistant/domain/models/insight_card_data.dart';
import 'package:ledger/features/ai_assistant/domain/services/assistant_commit_service.dart';
import 'package:ledger/features/ai_assistant/domain/services/assistant_query_service.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 二期三个引擎的口径测试。
///
/// 这里验的不是「跑得通」，是四件最容易悄悄错掉的事：
/// 1. 重复判定只标后一笔，不把两笔都标（都标会让用户删掉原件）；
/// 2. 缺备注只收 ≥100 元的，否则列表变成噪音墙；
/// 3. 上期为 0 时不出百分比（除零会变成「增长 999%」）；
/// 4. 占比分母严格是同收支类型总额，转账不参与。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database db;
  late TransactionDao txDao;
  late AssistantQueryService service;
  late AssistantCommitService commit;

  /// 2026-03-15 12:00 本地时间。固定时钟，避免「跨月」让断言随机器日期漂。
  final int nowMs = DateTime(2026, 3, 15, 12).millisecondsSinceEpoch;
  int at(int day, {int hour = 12}) =>
      DateTime(2026, 3, day, hour).millisecondsSinceEpoch;

  setUp(() async {
    db = await appDb.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: db);
    commit = AssistantCommitService(transactions: txDao);
    final AccountDao accounts = AccountDao(database: db);
    await accounts.insert(const AccountModel(
      id: 'acc-cash',
      name: '现金',
      balanceCents: 100000,
      createdAt: 1,
    ));
    // 转账必须两个不同账户：DAO 的 _validate 会挡掉「转给自己」，
    // 这里补一个，否则转账相关的用例连插入都过不去。
    await accounts.insert(const AccountModel(
      id: 'acc-bank',
      name: '银行卡',
      balanceCents: 500000,
      createdAt: 1,
    ));
    final CategoryDao cats = CategoryDao(database: db);
    await cats.insert(const CategoryModel(
      id: 'c-food',
      name: '餐饮',
      type: CategoryType.expense,
      sortOrder: 10,
    ));
    await cats.insert(const CategoryModel(
      id: 'c-traffic',
      name: '交通',
      type: CategoryType.expense,
      sortOrder: 20,
    ));
    service = AssistantQueryService(
      transactions: txDao,
      categories: cats,
      accounts: accounts,
      nowMs: nowMs,
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<TransactionModel> add({
    required int cents,
    required int day,
    String? categoryId = 'c-food',
    String? note,
    TransactionType type = TransactionType.expense,
    int? hour,
  }) {
    return txDao.insertTransaction(TransactionModel.createFromCents(
      amountCents: cents,
      type: type,
      categoryId: categoryId,
      accountId: 'acc-cash',
      date: at(day, hour: hour ?? 12),
      note: note,
    ));
  }

  group('scanCleaning', () {
    test('同一天同金额同方向只标后一笔', () async {
      await add(cents: 2800, day: 10, note: '午饭');
      await add(cents: 2800, day: 10, note: '午饭');
      final CleaningScanResult result = await service.scanCleaning(
        scope: LedgerScope.all,
      );
      final List<CleaningCandidate> dup = result.candidates
          .where((CleaningCandidate c) =>
              c.reason == CleaningReason.suspectedDuplicate)
          .toList();
      expect(dup.length, 1);
      expect(dup.first.duplicateOfId, isNotNull);
      // 只标一笔，原件必须是另一笔 —— 两笔都被标会让用户把两笔都删了。
      expect(dup.first.transactionId, isNot(dup.first.duplicateOfId));
    });

    test('同日同额但方向不同不算重复', () async {
      await add(cents: 5000, day: 11, note: '午饭');
      await add(
        cents: 5000,
        day: 11,
        note: '退款',
        categoryId: null,
        type: TransactionType.income,
      );
      final CleaningScanResult result = await service.scanCleaning(
        scope: LedgerScope.all,
      );
      expect(
        result.candidates.where((CleaningCandidate c) =>
            c.reason == CleaningReason.suspectedDuplicate),
        isEmpty,
      );
    });

    test('缺分类全收，缺备注只收 100 元以上', () async {
      await add(cents: 300, day: 12, categoryId: null, note: '奶茶');
      await add(cents: 20000, day: 13, categoryId: 'c-traffic', note: null);
      await add(cents: 500, day: 14, categoryId: 'c-food', note: null);
      final CleaningScanResult result = await service.scanCleaning(
        scope: LedgerScope.all,
      );
      final List<CleaningCandidate> noCat = result.candidates
          .where((CleaningCandidate c) =>
              c.reason == CleaningReason.missingCategory)
          .toList();
      final List<CleaningCandidate> noNote = result.candidates
          .where(
              (CleaningCandidate c) => c.reason == CleaningReason.missingNote)
          .toList();
      expect(noCat.length, 1);
      expect(noCat.first.amountCents, 300);
      // 5 元的那笔没备注很正常，不该被挑出来。
      expect(noNote.length, 1);
      expect(noNote.first.amountCents, 20000);
    });

    test('转账不参与任何一类整理', () async {
      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 10000,
        type: TransactionType.transfer,
        accountId: 'acc-cash',
        targetAccountId: 'acc-bank',
        date: at(9),
      ));
      final CleaningScanResult result = await service.scanCleaning(
        scope: LedgerScope.all,
      );
      expect(result.candidates, isEmpty);
    });
  });

  group('compareOf', () {
    test('上期为 0 时不出百分比', () async {
      await add(cents: 30000, day: 5);
      final CompareCardData data = await service.compareOf(
        title: '本月 vs 上月',
        currentLabel: '本月',
        previousLabel: '上月',
        currentStartMs: DateTime(2026, 3).millisecondsSinceEpoch,
        currentEndMs: DateTime(2026, 4).millisecondsSinceEpoch - 1,
        previousStartMs: DateTime(2026, 2).millisecondsSinceEpoch,
        previousEndMs: DateTime(2026, 3).millisecondsSinceEpoch - 1,
        scope: LedgerScope.all,
      );
      expect(data.currentCents, 30000);
      expect(data.previousCents, 0);
      expect(data.hasBaseline, isFalse);
      expect(data.deltaPercent, isNull);
    });

    test('两期都有数时按绝对差给百分比', () async {
      await add(cents: 30000, day: 5);
      await add(
        cents: 20000,
        day: 5,
        type: TransactionType.expense,
      );
      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 20000,
        type: TransactionType.expense,
        categoryId: 'c-food',
        accountId: 'acc-cash',
        date: DateTime(2026, 2, 10).millisecondsSinceEpoch,
      ));
      final CompareCardData data = await service.compareOf(
        title: '本月 vs 上月',
        currentLabel: '本月',
        previousLabel: '上月',
        currentStartMs: DateTime(2026, 3).millisecondsSinceEpoch,
        currentEndMs: DateTime(2026, 4).millisecondsSinceEpoch - 1,
        previousStartMs: DateTime(2026, 2).millisecondsSinceEpoch,
        previousEndMs: DateTime(2026, 3).millisecondsSinceEpoch - 1,
        scope: LedgerScope.all,
      );
      expect(data.currentCents, 50000);
      expect(data.previousCents, 20000);
      expect(data.deltaPercent, 150);
      expect(data.isUp, isTrue);
    });

    test('转账不计入支出对比', () async {
      await add(cents: 10000, day: 6);
      await txDao.insertTransaction(TransactionModel.createFromCents(
        amountCents: 50000,
        type: TransactionType.transfer,
        accountId: 'acc-cash',
        targetAccountId: 'acc-bank',
        date: at(6),
      ));
      final CompareCardData data = await service.compareOf(
        title: '本月 vs 上月',
        currentLabel: '本月',
        previousLabel: '上月',
        currentStartMs: DateTime(2026, 3).millisecondsSinceEpoch,
        currentEndMs: DateTime(2026, 4).millisecondsSinceEpoch - 1,
        previousStartMs: DateTime(2026, 2).millisecondsSinceEpoch,
        previousEndMs: DateTime(2026, 3).millisecondsSinceEpoch - 1,
        scope: LedgerScope.all,
      );
      expect(data.currentCents, 10000);
    });
  });

  group('shareOf', () {
    test('分母是同类型总额，末位归到其他', () async {
      await add(cents: 60000, day: 3);
      await add(cents: 30000, day: 4);
      await add(cents: 8000, day: 5, categoryId: 'c-traffic');
      await add(cents: 2000, day: 6, categoryId: null);
      final ShareCardData data = await service.shareOf(
        scope: LedgerScope.all,
        startMs: DateTime(2026, 3).millisecondsSinceEpoch,
        endMs: DateTime(2026, 4).millisecondsSinceEpoch - 1,
        topN: 2,
      );
      expect(data.totalCents, 100000);
      // 两类各占一条，第三条是归拢出来的「其他」—— 同分类会先合并，
      // 所以第一根是餐饮 60000+30000=90000，不是单笔金额。
      expect(data.bars.length, 3);
      expect(data.bars.first.cents, 90000);
      expect(data.bars[1].cents, 8000);
      expect(data.bars.last.name, '其他');
      expect(data.bars.last.cents, 2000);
      expect(data.percentOf(data.bars.first), 90);
    });

    test('空账本返回 isEmpty 且不崩', () async {
      final ShareCardData data = await service.shareOf(
        scope: LedgerScope.all,
        startMs: DateTime(2026, 3).millisecondsSinceEpoch,
        endMs: DateTime(2026, 4).millisecondsSinceEpoch - 1,
      );
      expect(data.isEmpty, isTrue);
      expect(data.totalCents, 0);
    });
  });

  group('budgetPace', () {
    test('没设预算返回 null', () async {
      final BudgetPaceData? data = await service.budgetPace(
        monthKey: '2026-03',
        limitCents: 0,
        spentCents: 10000,
      );
      expect(data, isNull);
    });

    test('超支时不给日均，剩余额度为负', () async {
      final BudgetPaceData? data = await service.budgetPace(
        monthKey: '2026-03',
        limitCents: 100000,
        spentCents: 130000,
      );
      expect(data, isNotNull);
      expect(data!.isOverBudget, isTrue);
      expect(data.remainingCents, -30000);
      expect(data.dailyAllowanceCents, isNull);
      expect(data.isPaceTighter, isNull);
    });

    test('预算宽裕时日均按剩余天数摊', () async {
      final BudgetPaceData? data = await service.budgetPace(
        monthKey: '2026-03',
        limitCents: 300000,
        spentCents: 100000,
      );
      expect(data, isNotNull);
      // 3 月 15 日：剩余 17 天（含今天），20 万摊到 17 天。
      expect(data!.remainingDays, 17);
      expect(data.dailyAllowanceCents, 200000 ~/ 17);
      expect(data.usedPercent, 33);
    });
  });

  group('applyCleaning', () {
    test('补分类只改那一行，不新增', () async {
      final TransactionModel row = await add(
        cents: 2800,
        day: 7,
        categoryId: null,
        note: '午饭',
      );
      final CleaningApplyResult result = await commit.applyCleaning(
        <CleaningCandidate>[
          CleaningCandidate(
            transactionId: row.id,
            reason: CleaningReason.missingCategory,
            occurredAtMs: row.date,
            amountCents: row.amountCents,
            isExpense: true,
          ),
        ],
        categoryFix: <String, String>{row.id: 'c-traffic'},
      );
      expect(result.changedIds, contains(row.id));
      final TransactionModel? after = await txDao.getById(row.id);
      expect(after?.categoryId, 'c-traffic');
      expect(after?.amountCents, 2800);
      // 日期必须不变，否则这笔账会跳到流水最前面。
      expect(after?.date, row.date);
    });

    test('重复项走删除并冲正余额', () async {
      final TransactionModel row = await add(cents: 10000, day: 8);
      final int before =
          (await AccountDao(database: db).getById('acc-cash'))!.balanceCents;
      final CleaningApplyResult result = await commit.applyCleaning(
        <CleaningCandidate>[
          CleaningCandidate(
            transactionId: row.id,
            reason: CleaningReason.suspectedDuplicate,
            occurredAtMs: row.date,
            amountCents: row.amountCents,
            isExpense: true,
          ),
        ],
        categoryFix: const <String, String>{},
      );
      expect(result.removedIds, contains(row.id));
      expect(await txDao.getById(row.id), isNull);
      final int after =
          (await AccountDao(database: db).getById('acc-cash'))!.balanceCents;
      expect(after, before + 10000);
    });

    test('缺备注且没选分类时不改任何东西', () async {
      final TransactionModel row = await add(cents: 30000, day: 9, note: null);
      final CleaningApplyResult result = await commit.applyCleaning(
        <CleaningCandidate>[
          CleaningCandidate(
            transactionId: row.id,
            reason: CleaningReason.missingNote,
            occurredAtMs: row.date,
            amountCents: row.amountCents,
            isExpense: true,
            categoryName: '餐饮',
          ),
        ],
        categoryFix: const <String, String>{},
      );
      expect(result.doneCount, 0);
      expect(result.failedIds, contains(row.id));
      final TransactionModel? after = await txDao.getById(row.id);
      expect(after?.categoryId, 'c-food');
    });
  });
}
