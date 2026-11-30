/// 本地账本查询与统计引擎。
///
/// 【为什么它不碰 provider 也不碰 UI】这个类只吃 DAO 与 int 时间戳，吐纯数据。
/// 好处是可测：一条 getTransactions 的结果就能决定一张卡片的每个数字，
/// 不需要 pump 一个 Widget 去验算「是否 ￥3,200」。
///
/// 三条硬口径（与 insight_card_data 的契约一致）：
/// 1. 全程 int 分，不出现 double。
/// 2. 分母为 0 时不出百分比。
/// 3. 转账不计入收支 —— transfer 的 signedAmountCents 是 0，
///    任何按收支汇总的地方都必须走这个 getter，否则「还信用卡 3000」
///    会被算成一笔 3000 的支出，用户当场发现账不对。
library;

import '../../../budget/data/models/budget_models.dart';
import '../../../budget/domain/budget_pace.dart';
import '../../../transactions/data/account_dao.dart';
import '../../../transactions/data/category_dao.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/data/transaction_dao.dart';
import '../models/assistant_message.dart';
import '../models/cleaning_candidate.dart';
import '../models/insight_card_data.dart';
import '../models/parsed_intent.dart';

class AssistantQueryService {
  AssistantQueryService({
    required TransactionDao transactions,
    required CategoryDao categories,
    required AccountDao accounts,
    required this.nowMs,
  })  : _transactions = transactions,
        _categories = categories,
        _accounts = accounts;

  final TransactionDao _transactions;
  final CategoryDao _categories;
  final AccountDao _accounts;

  /// 时钟。做成字段而不是到处 DateTime.now()：查账卡的「本月」必须和
  /// 复盘页的「本月」是同一天算出来的，否则跨零点会一个查 11 月一个查 12 月。
  final int nowMs;

  DateTime get _now => DateTime.fromMillisecondsSinceEpoch(nowMs);

  // ── 查账 ─────────────────────────────────────────────────────────────

  /// 按意图查账，组装成一张结果卡的数据。
  ///
  /// 范围没给就用「本月」：用户说「查一下餐饮」时心里想的是这个月，
  /// 而不是从 2019 年开始的全部。这一点在卡片标题里必须写出来
  /// （title 里带「本月」），不能默默换了口径。
  Future<QuerySummary> queryByIntent(
    ParsedIntent intent, {
    required LedgerScope scope,
    String? projectId,
  }) async {
    final DateTime now = _now;
    final DateTime monthStart = DateTime(now.year, now.month);
    final int startMs = intent.startMs ?? monthStart.millisecondsSinceEpoch;
    final int endMs = intent.endMs ??
        DateTime(now.year, now.month + 1).millisecondsSinceEpoch - 1;

    final List<TransactionModel> rows = await _transactions.getTransactions(
      scope: scope,
      projectId: projectId,
      startDate: startMs,
      endDate: endMs,
    );

    final Map<String, CategoryModel> categoryById = <String, CategoryModel>{
      for (final CategoryModel c in await _categories.getAll()) c.id: c,
    };

    final String? categoryId = intent.categoryId;
    final String? keyword = intent.keyword;
    final List<TransactionModel> hit = rows.where((TransactionModel t) {
      if (categoryId != null && t.categoryId != categoryId) return false;
      if (keyword != null && keyword.isNotEmpty) {
        final String note = t.note ?? '';
        if (!note.contains(keyword)) return false;
      }
      return true;
    }).toList(growable: false);

    int expense = 0;
    int income = 0;
    final Map<String, int> byCategory = <String, int>{};
    final Map<String, int> countByCategory = <String, int>{};
    for (final TransactionModel t in hit) {
      if (t.type == TransactionType.expense) {
        expense += t.amountCents;
        final String key = t.categoryId ?? '__none__';
        byCategory[key] = (byCategory[key] ?? 0) + t.amountCents;
        countByCategory[key] = (countByCategory[key] ?? 0) + 1;
      } else if (t.type == TransactionType.income) {
        income += t.amountCents;
      }
    }

    final List<MapEntry<String, int>> sorted = byCategory.entries.toList()
      ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
          b.value.compareTo(a.value));
    final List<QueryTopCategory> top = <QueryTopCategory>[
      for (final MapEntry<String, int> e in sorted.take(3))
        QueryTopCategory(
          name: categoryById[e.key]?.name ?? '未分类',
          cents: e.value,
          count: countByCategory[e.key] ?? 0,
          icon: categoryById[e.key]?.icon,
        ),
    ];

    final List<QuerySampleRow> sample = <QuerySampleRow>[
      for (final TransactionModel t in hit.take(5))
        QuerySampleRow(
          id: t.id,
          title: (t.note ?? '').isEmpty
              ? (categoryById[t.categoryId]?.name ?? '未分类')
              : t.note!,
          cents: t.amountCents,
          isExpense: t.type == TransactionType.expense,
          occurredAtMs: t.date,
        ),
    ];

    // 标题只回答「查的是什么」，不回答「查的哪段时间」—— 时间段由
    // rangeLabel 单独一行写。两者混在一起会出来「支出 / 本月」这种
    // 自己跟自己重复的标题，用户扫一眼也不知道哪个是筛选条件。
    final String title = intent.categoryName ??
        (keyword != null && keyword.isNotEmpty ? '含「' + keyword + '」' : '全部流水');
    return QuerySummary(
      title: title,
      count: hit.length,
      expenseCents: expense,
      incomeCents: income,
      topCategories: top,
      sample: sample,
      rangeLabel: _rangeLabel(startMs, endMs, now),
    );
  }

  /// 区间的人话。整月就写「11月」，否则写「11月1日 - 11月20日」。
  String _rangeLabel(int startMs, int endMs, DateTime now) {
    final DateTime start = DateTime.fromMillisecondsSinceEpoch(startMs);
    final DateTime end = DateTime.fromMillisecondsSinceEpoch(endMs);
    final bool isWholeMonth = start.day == 1 &&
        end.year == start.year &&
        end.month == start.month &&
        end.day >= DateTime(start.year, start.month + 1, 0).day;
    if (isWholeMonth) {
      if (start.year == now.year && start.month == now.month) return '本月';
      return start.month.toString() + '月';
    }
    return start.month.toString() +
        '月' +
        start.day.toString() +
        '日 - ' +
        end.month.toString() +
        '月' +
        end.day.toString() +
        '日';
  }

  // ── 整理账单 ─────────────────────────────────────────────────────────

  /// 扫最近的流水，找出重复 / 缺分类 / 缺备注。
  ///
  /// 【只看最近 90 天】整理是为了「把本月记清楚」，翻三年前的账没有意义；
  /// 而且全表扫会随账龄线性变慢，这个页面的第一诉求是快。
  Future<CleaningScanResult> scanCleaning({
    required LedgerScope scope,
    String? projectId,
    int days = 90,
  }) async {
    final int endMs = nowMs;
    final int startMs = nowMs - days * 86400000;
    final List<TransactionModel> rows = await _transactions.getTransactions(
      scope: scope,
      projectId: projectId,
      startDate: startMs,
      endDate: endMs,
    );
    final Map<String, CategoryModel> categoryById = <String, CategoryModel>{
      for (final CategoryModel c in await _categories.getAll()) c.id: c,
    };

    final List<CleaningCandidate> found = <CleaningCandidate>[];
    final Set<String> seen = <String>{};

    // 重复判定：同一天 + 同金额 + 同方向。只把后出现的那笔标出来，
    // 前一笔当成「原件」—— 卡片上要能说清「这条和那条像」。
    for (int i = 0; i < rows.length; i++) {
      final TransactionModel t = rows[i];
      if (t.type == TransactionType.transfer) continue;
      final DateTime d = DateTime.fromMillisecondsSinceEpoch(t.date);
      for (int j = i + 1; j < rows.length; j++) {
        final TransactionModel other = rows[j];
        if (other.type != t.type) continue;
        if (other.amountCents != t.amountCents) continue;
        final DateTime od = DateTime.fromMillisecondsSinceEpoch(other.date);
        if (od.year != d.year || od.month != d.month || od.day != d.day) {
          continue;
        }
        if (seen.contains(other.id)) break;
        seen.add(other.id);
        found.add(CleaningCandidate(
          transactionId: other.id,
          reason: CleaningReason.suspectedDuplicate,
          occurredAtMs: other.date,
          amountCents: other.amountCents,
          isExpense: other.type == TransactionType.expense,
          categoryName: categoryById[other.categoryId]?.name,
          note: other.note ?? '',
          hint: '同一天有一笔一样的，可能是重复录入',
          duplicateOfId: t.id,
        ));
        break;
      }
    }

    for (final TransactionModel t in rows) {
      if (seen.contains(t.id)) continue;
      if (t.type == TransactionType.transfer) continue;
      final bool noCategory = t.categoryId == null || t.categoryId!.isEmpty;
      final bool noNote = (t.note ?? '').trim().isEmpty;
      if (noCategory) {
        found.add(CleaningCandidate(
          transactionId: t.id,
          reason: CleaningReason.missingCategory,
          occurredAtMs: t.date,
          amountCents: t.amountCents,
          isExpense: t.type == TransactionType.expense,
          note: t.note ?? '',
          hint: '这笔还没归到分类，补上以后排行才算得准',
        ));
      } else if (noNote && t.amountCents >= 10000) {
        // 只挑 ≥100 元的：三块钱的奶茶没备注很正常，
        // 全勾出来会让列表变成 200 条噪音，用户直接不看这一页了。
        found.add(CleaningCandidate(
          transactionId: t.id,
          reason: CleaningReason.missingNote,
          occurredAtMs: t.date,
          amountCents: t.amountCents,
          isExpense: t.type == TransactionType.expense,
          categoryName: categoryById[t.categoryId]?.name,
          hint: '金额不小却没写备注，过两个月会想不起这是什么',
        ));
      }
    }

    found.sort((CleaningCandidate a, CleaningCandidate b) =>
        b.occurredAtMs.compareTo(a.occurredAtMs));
    return CleaningScanResult(candidates: found, scannedCount: rows.length);
  }

  // ── 分析卡 ───────────────────────────────────────────────────────────

  /// 预算节奏。预算没设过就返回 null —— 卡片不该凭空教人设预算。
  Future<BudgetPaceData?> budgetPace({
    required String monthKey,
    required int limitCents,
    required int spentCents,
  }) async {
    if (limitCents <= 0) return null;
    final DateTime month = BudgetMonthModel.parseMonthKey(monthKey);
    final DateTime now = _now;
    final int remainDays = remainingDaysInMonth(month: month, now: now);
    final int daysLeft = remainDays <= 0 ? 1 : remainDays;
    final int remaining = limitCents - spentCents;
    // 已过天数：本月就是今天几号；历史月份按整月算。
    final int elapsed = (now.year == month.year && now.month == month.month)
        ? now.day
        : DateTime(month.year, month.month + 1, 0).day;
    final int pace = elapsed <= 0 ? 0 : spentCents ~/ elapsed;
    return BudgetPaceData(
      monthLabel: month.year.toString() + '年' + month.month.toString() + '月',
      budgetCents: limitCents,
      spentCents: spentCents,
      remainingDays: daysLeft,
      currentPaceCents: pace,
      dailyAllowanceCents:
          dailyAllowanceCents(remainingCents: remaining, daysLeft: daysLeft),
    );
  }

  /// 分类占比（同收支类型内做分母）。
  Future<ShareCardData> shareOf({
    required LedgerScope scope,
    String? projectId,
    required int startMs,
    required int endMs,
    bool isExpense = true,
    int topN = 5,
  }) async {
    final List<TransactionModel> rows = await _transactions.getTransactions(
      scope: scope,
      projectId: projectId,
      startDate: startMs,
      endDate: endMs,
      type: isExpense ? TransactionType.expense : TransactionType.income,
    );
    final Map<String, CategoryModel> categoryById = <String, CategoryModel>{
      for (final CategoryModel c in await _categories.getAll()) c.id: c,
    };
    int total = 0;
    final Map<String, int> cents = <String, int>{};
    final Map<String, int> counts = <String, int>{};
    for (final TransactionModel t in rows) {
      total += t.amountCents;
      final String key = t.categoryId ?? '__none__';
      cents[key] = (cents[key] ?? 0) + t.amountCents;
      counts[key] = (counts[key] ?? 0) + 1;
    }
    final List<MapEntry<String, int>> sorted = cents.entries.toList()
      ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
          b.value.compareTo(a.value));
    final List<ShareBarData> bars = <ShareBarData>[];
    int restCents = 0;
    int restCount = 0;
    for (int i = 0; i < sorted.length; i++) {
      final MapEntry<String, int> e = sorted[i];
      if (i < topN) {
        bars.add(ShareBarData(
          name: categoryById[e.key]?.name ?? '未分类',
          cents: e.value,
          count: counts[e.key] ?? 0,
          icon: categoryById[e.key]?.icon,
        ));
      } else {
        restCents += e.value;
        restCount += counts[e.key] ?? 0;
      }
    }
    if (restCents > 0) {
      bars.add(ShareBarData(name: '其他', cents: restCents, count: restCount));
    }
    return ShareCardData(
      totalCents: total,
      bars: bars,
      rangeLabel: _rangeLabel(startMs, endMs, _now),
      isExpense: isExpense,
    );
  }

  /// 环比 / 同比对比。
  ///
  /// 【为什么区间由调用方给而不是内部按月推】同比要「去年同月」、环比要
  /// 「上个月」，这两个起点一旦让本方法自己算，就会出现「月度卡按自然月、
  /// 年卡按去年 1-12 月」两种口径混在一张卡上的事。区间交给调用方，
  /// 方法只负责按区间取数、比大小。
  ///
  /// 【上期为 0 时不给百分比】这不是保守，是诚实：上个月刚开账、一条都没
  /// 记，这个月花了 3000，除以零在 UI 上会变成「增长 999%」，而真实情况
  /// 是「没有可比的上期」。CompareCardData.deltaPercent 返回 null，卡片
  /// 改说「上期无记录」，用户才不会以为自己的花销失控了。
  Future<CompareCardData> compareOf({
    required String title,
    required String currentLabel,
    required String previousLabel,
    required int currentStartMs,
    required int currentEndMs,
    required int previousStartMs,
    required int previousEndMs,
    required LedgerScope scope,
    String? projectId,
    bool isExpense = true,
  }) async {
    final TransactionType type =
        isExpense ? TransactionType.expense : TransactionType.income;
    final List<TransactionModel> currentRows =
        await _transactions.getTransactions(
      scope: scope,
      projectId: projectId,
      startDate: currentStartMs,
      endDate: currentEndMs,
      type: type,
    );
    final List<TransactionModel> previousRows =
        await _transactions.getTransactions(
      scope: scope,
      projectId: projectId,
      startDate: previousStartMs,
      endDate: previousEndMs,
      type: type,
    );
    int sum(List<TransactionModel> rows) {
      int total = 0;
      for (final TransactionModel t in rows) {
        // 走 signedAmountCents 而不是 amountCents：转账在这里是 0，
        // 直接用金额会把「还信用卡 3000」算成一笔支出。
        if (isExpense) {
          if (t.type == TransactionType.expense) total += t.amountCents;
        } else if (t.type == TransactionType.income) {
          total += t.amountCents;
        }
      }
      return total;
    }

    return CompareCardData(
      title: title,
      currentLabel: currentLabel,
      previousLabel: previousLabel,
      currentCents: sum(currentRows),
      previousCents: sum(previousRows),
      isExpense: isExpense,
    );
  }

  /// 账户名映射（转账卡的「改了哪个账户」要用）。
  Future<Map<String, String>> accountNames() async {
    final List<AccountModel> all = await _accounts.getAll();
    return <String, String>{for (final AccountModel a in all) a.id: a.name};
  }
}
