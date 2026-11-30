import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/money.dart';
import '../../../../features/budget/data/budget_dao.dart';
import '../../../../features/transactions/data/transaction_dao.dart';
import '../models/cleaning_candidate.dart';
import '../models/insight_card_data.dart';
import '../services/assistant_query_service.dart';
import 'ai_client.dart';
import 'ai_fact_table.dart';
import 'ai_prompt.dart';
import 'ai_result.dart';
import 'ai_settings.dart';
import 'ai_task.dart';

/// 四个按钮背后唯一的编排者（V32）。
///
/// 【它不持有网络能力】真正的 HTTP 走 [AiTransport] 注进来的实现。跑测试时
/// 注一个直接抛错的 transport，就能证明「聊天路径不联网」不是靠自觉 ——
/// 任何一次误接都会让测试红。
///
/// 【它也不算数】所有数字都从 AssistantQueryService 取现成的，这里只把
/// 结果摊平成「key → 已格式化字符串」的事实表。算两遍就会有两个数字。
class AiRunner {
  AiRunner({
    required this.query,
    required this.budget,
    required this.transport,
    required this.settings,
    required this.nowMs,
    required this.scope,
    this.projectId,
  });

  final AssistantQueryService query;
  final BudgetDao budget;
  final AiTransport transport;
  final AiSettings settings;
  final int nowMs;
  final LedgerScope scope;
  final String? projectId;

  /// 单条事实最多带这么多分类，多了模型会挑着说，而挑错的那条我们分不出来。
  static const int topCategories = 5;

  /// 跑一次任务。任何一步不成就返回 failed，绝不抛异常到 UI。
  Future<AiRunOutcome<AiInsight>> run(AiTask task) async {
    if (!settings.isReady) {
      return const AiRunOutcome<AiInsight>.failed(AiFailure.notConfigured);
    }

    final _Prepared? prepared = await _prepare(task);
    if (prepared == null || prepared.table.isEmpty) {
      return const AiRunOutcome<AiInsight>.failed(AiFailure.badResponse);
    }

    final AiPromptPackage prompt = buildPrompt(
      task: task,
      table: prepared.table,
      scopeLabel: prepared.scopeLabel,
    );

    final String? content = await callAi(
      AiRequest(
        endpoint: settings.baseUrl,
        model: settings.model,
        apiKey: settings.apiKey,
        systemPrompt: prompt.systemPrompt,
        userPayload: prompt.userPayload,
      ),
      transport: transport,
    );
    if (content == null) {
      return const AiRunOutcome<AiInsight>.failed(AiFailure.network);
    }

    final Map<String, Object?>? json = parseAiJson(content);
    if (json == null) {
      return const AiRunOutcome<AiInsight>.failed(AiFailure.badResponse);
    }

    final AiInsight? insight = AiInsight.tryParse(json, prepared.table);
    if (insight == null) {
      return const AiRunOutcome<AiInsight>.failed(AiFailure.badResponse);
    }
    return AiRunOutcome<AiInsight>.ok(insight);
  }

  Future<_Prepared?> _prepare(AiTask task) async {
    switch (task) {
      case AiTask.analyzeBill:
        return _prepareBill();
      case AiTask.findIssues:
        return _prepareIssues();
      case AiTask.saveTips:
        return _prepareTips();
      case AiTask.trend:
        return _prepareTrend();
    }
  }

  DateTime get _now => DateTime.fromMillisecondsSinceEpoch(nowMs);

  int _monthStart(DateTime m) => m.millisecondsSinceEpoch;

  int _monthEnd(DateTime m) =>
      DateTime(m.year, m.month + 1).millisecondsSinceEpoch - 1;

  String _monthLabel(DateTime m) => '${m.year}年${m.month}月';

  // ── 分析账单：本月分类结构 + 总额 ──────────────────────────────────

  Future<_Prepared?> _prepareBill() async {
    final DateTime month = DateTime(_now.year, _now.month);
    final ShareCardData share = await query.shareOf(
      scope: scope,
      projectId: projectId,
      startMs: _monthStart(month),
      endMs: _monthEnd(month),
      topN: topCategories,
    );
    if (share.isEmpty) return null;

    final Map<String, String> facts = <String, String>{
      'total': Money.formatCents(share.totalCents),
    };
    int index = 0;
    for (final ShareBarData bar in share.bars) {
      index += 1;
      final String i = '$index';
      facts['c$i'] = '${bar.name} ${Money.formatCents(bar.cents)}';
      facts['p$i'] = '${share.percentOf(bar)}%';
      facts['n$i'] = '${bar.count} 笔';
    }

    return _Prepared(
      table: AiFactTable(facts),
      scopeLabel: '${_monthLabel(month)}支出',
    );
  }

  // ── 找问题：疑似重复 / 缺分类 / 缺备注的条数 ──────────────────────

  Future<_Prepared?> _prepareIssues() async {
    final DateTime month = DateTime(_now.year, _now.month);
    // scanCleaning 自己按 days 往回扫（默认 90 天），不吃区间参数 ——
    // 别在这里另起一套口径，否则卡片说「近 90 天」而这里算的是自然月。
    final CleaningScanResult scan = await query.scanCleaning(
      scope: scope,
      projectId: projectId,
    );
    if (scan.scannedCount == 0) return null;

    final Map<CleaningReason, int> counts = scan.countByReason;
    final Map<String, String> facts = <String, String>{
      'n1': '${scan.scannedCount} 笔',
      'n2': '${counts[CleaningReason.suspectedDuplicate] ?? 0} 笔',
      'n3': '${counts[CleaningReason.missingCategory] ?? 0} 笔',
      'n4': '${counts[CleaningReason.missingNote] ?? 0} 笔',
    };

    return _Prepared(
      table: AiFactTable(facts),
      scopeLabel: '${_monthLabel(month)}前后 90 天流水',
    );
  }

  // ── 怎么省：分类小计 + 上月同期 ────────────────────────────────────

  Future<_Prepared?> _prepareTips() async {
    final DateTime month = DateTime(_now.year, _now.month);
    final ShareCardData share = await query.shareOf(
      scope: scope,
      projectId: projectId,
      startMs: _monthStart(month),
      endMs: _monthEnd(month),
      topN: topCategories,
    );
    if (share.isEmpty) return null;

    final DateTime prev = DateTime(_now.year, _now.month - 1);
    final CompareCardData compare = await query.compareOf(
      title: '本月 vs 上月',
      currentLabel: '本月',
      previousLabel: '上月',
      currentStartMs: _monthStart(month),
      currentEndMs: _monthEnd(month),
      previousStartMs: _monthStart(prev),
      previousEndMs: _monthEnd(prev),
      scope: scope,
      projectId: projectId,
    );

    final int? delta = compare.deltaPercent;
    final Map<String, String> facts = <String, String>{
      'total': Money.formatCents(share.totalCents),
      'prev': Money.formatCents(compare.previousCents),
      'd1': delta == null ? '上月没有记录' : '${compare.isUp ? '多了' : '少了'} $delta%',
      'd2': Money.formatCents(compare.deltaCents.abs()),
    };

    int index = 0;
    for (final ShareBarData bar in share.bars) {
      index += 1;
      final String i = '$index';
      facts['c$i'] = '${bar.name} ${Money.formatCents(bar.cents)}';
      facts['p$i'] = '${share.percentOf(bar)}%';
    }

    return _Prepared(
      table: AiFactTable(facts),
      scopeLabel: '${_monthLabel(month)}支出，含上月对比',
    );
  }

  // ── 看趋势：近六个月总额 ──────────────────────────────────────────

  Future<_Prepared?> _prepareTrend() async {
    final Map<String, String> facts = <String, String>{};
    int index = 0;
    for (int back = 5; back >= 0; back--) {
      final DateTime month = DateTime(_now.year, _now.month - back);
      final ShareCardData share = await query.shareOf(
        scope: scope,
        projectId: projectId,
        startMs: _monthStart(month),
        endMs: _monthEnd(month),
        topN: 1,
      );
      index += 1;
      final String i = '$index';
      facts['m$i'] =
          '${_monthLabel(month)} ${Money.formatCents(share.totalCents)}';
      if (share.bars.isNotEmpty) {
        facts['t$i'] = share.bars.first.name;
      }
    }
    if (facts.isEmpty) return null;

    return _Prepared(table: AiFactTable(facts), scopeLabel: '近六个月支出');
  }
}

class _Prepared {
  const _Prepared({required this.table, required this.scopeLabel});
  final AiFactTable table;
  final String scopeLabel;
}

/// 生产用的 AiRunner 工厂。**只在按钮的 onPressed 里调用** ——
/// 不放进任何 Provider，是为了让「谁联网」这件事在代码里一眼可数。
AiRunner buildAiRunner({
  required WidgetRef ref,
  required AiSettings settings,
}) {
  final LedgerScopeSelection selection = ref.read(activeLedgerScopeProvider);
  final int stamp = ref.read(nowMsProvider)();
  return AiRunner(
    query: AssistantQueryService(
      transactions: ref.read(transactionDaoProvider),
      categories: ref.read(categoryDaoProvider),
      accounts: ref.read(accountDaoProvider),
      nowMs: stamp,
    ),
    budget: ref.read(budgetDaoProvider),
    transport: const IoAiTransport().call,
    settings: settings,
    nowMs: stamp,
    scope: selection.scope,
    projectId: selection.projectId,
  );
}
