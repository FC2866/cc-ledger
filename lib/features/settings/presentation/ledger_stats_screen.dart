import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../logs/data/operation_log_dao.dart';
import 'providers/ledger_stats_providers.dart';

/// 数据管理 / 家底（V7 二）。
///
/// 【为什么值得单独一页】改之前，「我有多少数据」这个问题在 App 里
/// 没有答案：用户不知道自己记了几笔、几个账户在用、标签是不是已经
/// 一堆重名。数据不可见，用户就不会去整理它 —— 而整理是记账能长期
/// 活下去的前提。
///
/// 这一页只做一件事：把十个数字摊开。不做清理、不做导出（那些在
/// 设置页里各自有入口），因为「先看见」和「再处理」是两步。
///
/// 【V22 L13 为什么补了「操作日志」这一组】前九项都是「我记了多少东西」，
/// 只有日志是「App 替我记了多少」。它是唯一会被自动裁剪的表（[kLogPageSize]
/// 那页之外，[OperationLogDao.prune] 默认只留 2000 条），用户看不到这个数，
/// 就不知道「三个月前那次误删」的记录是不是已经没了。
class LedgerStatsScreen extends ConsumerWidget {
  const LedgerStatsScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const LedgerStatsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<LedgerStats> async = ref.watch(ledgerStatsProvider);

    return Scaffold(
      key: const ValueKey<String>('ledger-stats-screen'),
      appBar: const LedgerAppBar(title: '数据管理', subtitle: '备份、导入导出、清库都在这里'),
      body: async.when(
        loading: () => const Center(
          key: ValueKey<String>('ledger-stats-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('读取失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (LedgerStats stats) => ListView(
          key: const ValueKey<String>('ledger-stats-body'),
          padding: const EdgeInsets.fromLTRB(0, 8, 0, 32),
          children: <Widget>[
            _StatsGroup(
              title: '流水',
              rows: <_StatsRow>[
                _StatsRow(
                  itemKey: 'stats-transactions',
                  label: '交易',
                  value: stats.transactions,
                  unit: '笔',
                ),
              ],
            ),
            const Divider(height: 24),
            _StatsGroup(
              title: '结构',
              rows: <_StatsRow>[
                _StatsRow(
                  itemKey: 'stats-accounts',
                  label: '账户',
                  value: stats.accounts,
                  unit: '个',
                  // 总数与在用数不一致时把「在用几个」补在说明里：
                  // 光看总数会以为它们都还在用。
                  note: stats.activeAccounts == stats.accounts
                      ? null
                      : '在用 ${stats.activeAccounts}',
                ),
                _StatsRow(
                  itemKey: 'stats-categories',
                  label: '分类',
                  value: stats.categories,
                  unit: '个',
                ),
                _StatsRow(
                  itemKey: 'stats-projects',
                  label: '项目',
                  value: stats.projects,
                  unit: '个',
                  note: stats.activeProjects == stats.projects
                      ? null
                      : '进行中 ${stats.activeProjects}',
                ),
                _StatsRow(
                  itemKey: 'stats-tags',
                  label: '标签',
                  value: stats.tags,
                  unit: '个',
                ),
              ],
            ),
            const Divider(height: 24),
            _StatsGroup(
              title: '自动化与存档',
              rows: <_StatsRow>[
                _StatsRow(
                  itemKey: 'stats-templates',
                  label: '快捷模板',
                  value: stats.templates,
                  unit: '个',
                ),
                _StatsRow(
                  itemKey: 'stats-recurring',
                  label: '周期规则',
                  value: stats.recurringPlans,
                  unit: '条',
                ),
                _StatsRow(
                  itemKey: 'stats-drafts',
                  label: '待确认草稿',
                  value: stats.pendingDrafts,
                  unit: '笔',
                  note: stats.pendingDrafts > 0 ? '在周期账单页确认' : null,
                ),
                _StatsRow(
                  itemKey: 'stats-snapshots',
                  label: '本地快照',
                  value: stats.snapshots,
                  unit: '份',
                  note: '最多保留 12 份',
                ),
              ],
            ),
            const Divider(height: 24),
            // 【为什么单独一组而不是塞进「自动化与存档」】那一组回答的是
            // 「我配了几个会自动跑的东西」，日志不是配置项，是历史记录；
            // 而且它有自己的一条规矩（超过上限就裁掉最老的），需要一行说明。
            _StatsGroup(
              title: '操作日志',
              rows: <_StatsRow>[
                _StatsRow(
                  itemKey: 'stats-logs',
                  label: '日志条数',
                  value: stats.logs,
                  unit: '条',
                  note:
                      stats.logs >= kLogArchiveLimit ? '已到上限，更早的记录会被裁掉' : null,
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
              child: Text(
                '这些数字只统计这台手机上的本地数据，'
                '不含坚果云上的备份。',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatsGroup extends StatelessWidget {
  const _StatsGroup({required this.title, required this.rows});

  final String title;
  final List<_StatsRow> rows;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
          child: Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        for (final _StatsRow row in rows) row,
      ],
    );
  }
}

class _StatsRow extends StatelessWidget {
  const _StatsRow({
    required this.itemKey,
    required this.label,
    required this.value,
    required this.unit,
    this.note,
  });

  final String itemKey;
  final String label;
  final int value;
  final String unit;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      key: ValueKey<String>(itemKey),
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w400,
                  ),
                ),
                if (note != null) ...<Widget>[
                  const SizedBox(height: 2),
                  Text(
                    note!,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          // 数字与单位分开排：单位用弱色小字，数字才能一眼被读成数量。
          Text(
            value.toString(),
            key: ValueKey<String>('$itemKey-value'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
              fontFeatures: const <FontFeature>[
                FontFeature.tabularFigures(),
              ],
            ),
          ),
          const SizedBox(width: 3),
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              unit,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
