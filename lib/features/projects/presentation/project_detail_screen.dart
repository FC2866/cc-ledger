import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/app_theme.dart';
import '../../../core/export/csv_exporter.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/utils/export_helper.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../dashboard/presentation/providers/dashboard_providers.dart';
import '../../transactions/data/models/category_model.dart';
import '../../transactions/data/models/transaction_model.dart';
import '../../transactions/presentation/screens/add_transaction_screen.dart';
import '../../transactions/presentation/widgets/transaction_list_view.dart';
import '../data/models/project_model.dart';
import '../domain/project_calculator.dart';
import 'edit_project_dialog.dart';
import 'providers/project_providers.dart';
import 'widgets/project_pnl_card.dart';

/// 专项项目详情页（主文档 6.2 / 指令 10）。
///
/// 三段结构，自上而下：
/// 1. **盈亏仪表盘** —— 四项指标 + 回本进度/ROI 勋章；
/// 2. **计入全局概览开关** —— 改的是 projects.include_in_global；
/// 3. **专属流水** —— 只查 project_id = 当前项目，与首页的全局视角互不干扰。
///
/// 为什么仪表盘不跟着列表一起滚：它只有 200 多 px，固定住反而让用户在翻流水时
/// 一直能看到自己离回本还有多远 —— 这正是打开这个页面的动机。
class ProjectDetailScreen extends ConsumerWidget {
  const ProjectDetailScreen({super.key, required this.projectId});

  final String projectId;

  static Future<void> push(
    BuildContext context, {
    required String projectId,
  }) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => ProjectDetailScreen(projectId: projectId),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<ProjectModel?> projectAsync =
        ref.watch(projectByIdProvider(projectId));
    final AsyncValue<ProjectMetrics> metricsAsync =
        ref.watch(projectMetricsFamily(projectId));
    final AsyncValue<List<TransactionModel>> txAsync =
        ref.watch(projectTransactionsProvider(projectId));

    final ProjectModel? project = projectAsync.valueOrNull;

    return Scaffold(
      appBar: LedgerAppBar(
        title: project?.name ?? '项目详情',
        subtitle: '投入、收入与回本',
        actions: <Widget>[
          if (project != null)
            PopupMenuButton<String>(
              key: const ValueKey<String>('project-detail-menu'),
              tooltip: '项目操作',
              onSelected: (String value) =>
                  _onMenuSelected(context, ref, project, value),
              itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
                const PopupMenuItem<String>(
                  value: 'edit',
                  child: Text('编辑项目'),
                ),
                const PopupMenuItem<String>(
                  value: 'export',
                  child: Text('导出本项目 CSV'),
                ),
                PopupMenuItem<String>(
                  value: project.isActive ? 'archive' : 'unarchive',
                  child: Text(project.isActive ? '归档项目' : '取消归档'),
                ),
              ],
            ),
        ],
      ),
      // 已归档项目不给记账入口：归档 = 这件事结束了，还能往里加流水的话
      // 「归档」就只是个滤镜，回本进度会继续变，用户以为账封存了其实没有。
      floatingActionButton: (project == null || !project.isActive)
          ? null
          : FloatingActionButton.extended(
              key: const ValueKey<String>('project-detail-add'),
              tooltip: '记一笔',
              onPressed: () => AddTransactionScreen.push(
                context,
                initialProjectId: projectId,
              ),
              icon: const Icon(Icons.add_rounded),
              label: const Text('记一笔'),
            ),
      body: projectAsync.when(
        loading: () => const Center(
          key: ValueKey<String>('project-detail-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => _ErrorView(
          message: '项目读取失败：$error',
          onRetry: () => ref.invalidate(projectByIdProvider(projectId)),
        ),
        data: (ProjectModel? project) {
          if (project == null) {
            return const _ErrorView(message: '这个项目已经不在了');
          }
          return Column(
            children: <Widget>[
              ProjectPnlCard(
                metrics:
                    metricsAsync.valueOrNull ?? _placeholderMetrics(project),
              ),
              _GlobalSwitch(project: project),
              if (!project.isActive) const _ArchivedBanner(),
              Divider(
                height: 1,
                color: Theme.of(context)
                    .colorScheme
                    .outlineVariant
                    .withValues(alpha: 0.4),
              ),
              Expanded(
                child: txAsync.when(
                  loading: () => const Center(
                    key: ValueKey<String>('project-detail-tx-loading'),
                    child: CircularProgressIndicator(),
                  ),
                  error: (Object error, StackTrace _) => _ErrorView(
                    message: '流水读取失败：$error',
                    onRetry: () =>
                        ref.invalidate(projectTransactionsProvider(projectId)),
                  ),
                  data: (List<TransactionModel> rows) => TransactionListView(
                    transactions: rows,
                    emptyTitle: '这个项目还没有流水',
                    emptyHint: '点右下角记第一笔，回本进度会跟着动',
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 指标还没算出来时先给一张全零卡（投入用项目自己的值），避免整页闪 loading。
  ProjectMetrics _placeholderMetrics(ProjectModel project) {
    return ProjectMetrics(
      projectId: project.id,
      incomeCents: 0,
      expenseCents: 0,
      initialInvestmentCents: project.initialInvestmentCents,
      // 口径必须跟着项目走：否则占位卡会先按 fixed 画出进度条，
      // 真指标到位后又整块换成日维度图，用户看到一次跳变。
      breakEvenBasis: project.breakEvenBasis,
    );
  }

  Future<void> _onMenuSelected(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
    String action,
  ) async {
    switch (action) {
      case 'edit':
        await EditProjectDialog.show(context, project: project);
      case 'export':
        await _exportCsv(context, ref, project);
      case 'archive':
        await _confirmArchive(context, ref, project);
      case 'unarchive':
        await _restore(context, ref, project);
    }
  }

  /// 按项目导出 CSV（指令 22 四③）。
  ///
  /// 为什么在项目详情页再放一个导出：流水页那个导出走的是**当前筛选条件**，
  /// 而看项目时想要的是「这个项目的全部流水」，跟流水页筛选没关系。
  /// 让用户先去流水页筛一遍项目再导出，等于逼他把两件事拼起来。
  Future<void> _exportCsv(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
  ) async {
    final List<TransactionModel> rows =
        ref.read(projectTransactionsProvider(project.id)).valueOrNull ??
            const <TransactionModel>[];
    if (rows.isEmpty) {
      AppToast.info(context, '这个项目还没有流水');
      return;
    }

    // 起止日期从数据里取极值，不信列表顺序：DAO 今天按日期倒序，
    // 哪天改成按创建时间排，文件名就会悄悄变成「最新到最早」。
    int startMs = rows.first.date;
    int endMs = rows.first.date;
    for (final TransactionModel row in rows) {
      if (row.date < startMs) startMs = row.date;
      if (row.date > endMs) endMs = row.date;
    }

    try {
      final String csv = CsvExporter.build(
        transactions: rows,
        accountNames: ref.read(accountNameMapProvider),
        categoryNames: <String, String>{
          for (final MapEntry<String, CategoryModel> entry
              in ref.read(categoryMapProvider).entries)
            entry.key: entry.value.name,
        },
        projectNames: <String, String>{project.id: project.name},
      );
      final String path = await ExportHelper.writeText(
        content: csv,
        fileName: fileNameFor(project, startMs, endMs),
      );
      if (!context.mounted) return;
      AppToast.success(
        context,
        '已导出到 ' + path,
        actionLabel: '复制路径',
        onAction: () => ExportHelper.copyPath(path),
      );
    } catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, '导出失败：' + error.toString());
    }
  }

  /// 文件名里带上项目名。
  ///
  /// 导过三个项目之后，下载目录里躺着三份 ledger-20261101_20261130.csv，
  /// 谁也认不出哪份是哪个项目的 —— 而按项目导出本来就是冲着「分开看」来的。
  ///
  /// 公开而不是私有：这是唯一一段「字符串进来、字符串出去」的纯逻辑，
  /// 单独测它比在 widget 测试里等着真写盘便宜得多。
  static String fileNameFor(ProjectModel project, int startMs, int endMs) {
    final String base =
        CsvExporter.suggestFileName(startMs: startMs, endMs: endMs);
    final String safe = project.name
        .replaceAll(RegExp(r'[\\/:*?"<>|\s]+'), '-')
        .replaceAll(RegExp(r'-+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    if (safe.isEmpty) return base;
    // 项目名可能很长，而部分文件系统对单段文件名有长度限制。
    final String clipped = safe.length > 24 ? safe.substring(0, 24) : safe;
    return base.replaceFirst('ledger-', 'ledger-' + clipped + '-');
  }

  Future<void> _confirmArchive(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('project-detail-archive-dialog'),
        title: const Text('归档项目'),
        content: Text('「${project.name}」会从看板移除，历史流水全部保留。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('project-detail-archive-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('project-detail-archive-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('归档'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final NavigatorState navigator = Navigator.of(context);
    await ref
        .read(projectListNotifierProvider.notifier)
        .archiveProject(project.id);
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text('已归档「${project.name}」'),
        duration: const Duration(milliseconds: 1400),
      ),
    );
    // 归档后这个页面已经没有可做的事：它不在看板里，也不该继续往里记账。
    navigator.pop();
  }

  Future<void> _restore(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
  ) async {
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    await ref
        .read(projectListNotifierProvider.notifier)
        .unarchiveProject(project.id);
    if (!context.mounted) return;
    messenger.showSnackBar(
      SnackBar(
        content: Text('已重新激活「${project.name}」'),
        duration: const Duration(milliseconds: 1400),
      ),
    );
  }
}

/// 已归档提示条：说明为什么右下角没有「记一笔」。
///
/// 光把按钮藏掉不够 —— 用户会以为页面坏了或者权限没了。给一句话解释，
/// 并把出口指到菜单（那里有「取消归档」）。
class _ArchivedBanner extends StatelessWidget {
  const _ArchivedBanner();

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey<String>('project-detail-archived-banner'),
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
      ),
      child: Row(
        children: <Widget>[
          Icon(
            Icons.inventory_2_outlined,
            size: AppTheme.iconSm,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '这个项目已归档，不再新增流水。要接着经营请在右上角菜单里取消归档。',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 「是否计入全局总概览」开关。
class _GlobalSwitch extends ConsumerWidget {
  const _GlobalSwitch({required this.project});

  final ProjectModel project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SwitchListTile.adaptive(
      key: const ValueKey<String>('project-detail-global-switch'),
      value: project.includeInGlobal,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      title: const Text('计入全局概览'),
      subtitle: const Text('打开后，该项目的流水也会出现在「全部」视角'),
      onChanged: (bool value) async {
        try {
          await ref
              .read(projectListNotifierProvider.notifier)
              .setIncludeInGlobal(project.id, value);
        } catch (error) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('设置失败：$error')),
          );
        }
      },
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Center(
      key: const ValueKey<String>('project-detail-error'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: scheme.error),
            ),
            if (onRetry != null) ...<Widget>[
              const SizedBox(height: 8),
              TextButton(onPressed: onRetry, child: const Text('重试')),
            ],
          ],
        ),
      ),
    );
  }
}
