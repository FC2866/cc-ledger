import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/utils/app_page_route.dart';
import '../../../core/money.dart';
import '../data/models/project_model.dart';
import '../domain/project_calculator.dart';
import 'providers/project_providers.dart';
import 'create_project_dialog.dart';
import 'project_detail_screen.dart';
import 'widgets/project_card.dart';
import '../../../shared/widgets/empty_state_widget.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/entry_fade.dart';
import '../../../app/config/app_theme.dart';

/// 专项项目看板（主文档 6.2 / Phase 4）。
///
/// 一屏回答三个问题：
/// 1. 我手上开了几个项目，一共投进去多少钱；
/// 2. 每个项目回本到哪一步了；
/// 3. 已经回本的项目赚了多少。
class ProjectHubScreen extends ConsumerWidget {
  const ProjectHubScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext context) => const ProjectHubScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<ProjectModel>> projectsAsync =
        ref.watch(projectListNotifierProvider);
    final AsyncValue<Map<String, ProjectMetrics>> metricsAsync =
        ref.watch(projectMetricsAllProvider);

    return Scaffold(
      appBar: const LedgerAppBar(title: '项目看板', subtitle: '小生意的投入、收入与回本'),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.invalidate(projectListNotifierProvider);
          ref.invalidate(projectMetricsAllProvider);
          await ref.read(projectListNotifierProvider.future);
        },
        child: projectsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (Object error, StackTrace stack) => _ErrorView(
            message: '$error',
            onRetry: () => ref.invalidate(projectListNotifierProvider),
          ),
          data: (List<ProjectModel> projects) {
            final Map<String, ProjectMetrics> metrics =
                metricsAsync.valueOrNull ?? const <String, ProjectMetrics>{};
            if (projects.isEmpty) {
              // 【全归档时不写「还没有项目」】那句话在「确实一个都没建过」
              // 和「全归档了」两种情形下长得一样，但后者是用户自己做的
              // 操作 —— 跟他说「还没有项目」，他会以为数据丢了。
              // 所以空列表也走完整列表，只是主体换成空态 + 底部归档区。
              return _ProjectList(
                projects: projects,
                metrics: metrics,
                emptyBody: const _EmptyView(),
              );
            }
            return _ProjectList(projects: projects, metrics: metrics);
          },
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('project-hub-add'),
        onPressed: () => _createProject(context, ref),
        icon: const Icon(Icons.add_rounded),
        label: const Text('新建项目'),
      ),
    );
  }

  Future<void> _createProject(BuildContext context, WidgetRef ref) async {
    final String? projectId = await CreateProjectDialog.show(context);
    if (projectId == null) return;
    ref.invalidate(projectMetricsAllProvider);
  }
}

class _ProjectList extends ConsumerWidget {
  const _ProjectList({
    required this.projects,
    required this.metrics,
    this.emptyBody,
  });

  final List<ProjectModel> projects;
  final Map<String, ProjectMetrics> metrics;

  /// 一个进行中的项目都没有时，主体位置放这个（由调用方决定是空态还是别的）。
  final Widget? emptyBody;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 已归档的另算一份：看板主体只该回答「手上还开着什么」，
    // 归档的收在底部一个折叠区里 —— 和账户页的「已停用（N）」同一个做法。
    final List<ProjectModel> archived =
        ref.watch(archivedProjectListProvider).valueOrNull ??
            const <ProjectModel>[];
    final List<ProjectMetrics> values = metrics.values.toList(growable: false);
    final int totalInvestment = values.fold<int>(
      0,
      (int sum, ProjectMetrics m) => sum + m.initialInvestmentCents,
    );
    final int totalNet = values.fold<int>(
      0,
      (int sum, ProjectMetrics m) => sum + m.netCents,
    );
    final int earnedCount =
        values.where((ProjectMetrics m) => m.isBreakEven).length;

    // 全归档时主体位置要放一句「这里没有进行中的项目」，但归档区还得留着，
    // 否则用户归档完最后一个项目就再也点不到「恢复」。所以空态是列表里的
    // 一个槽位，不是整页替换。
    final Widget? body = projects.isEmpty ? emptyBody : null;
    final int itemCount = projects.length + 2 + (body == null ? 0 : 1);

    return ListView.builder(
      key: const ValueKey<String>('project-hub-list'),
      padding: const EdgeInsets.only(top: 8, bottom: 96),
      physics: const AlwaysScrollableScrollPhysics(),
      // 尾巴两项：空态槽（可能没有）+ 已归档折叠区。归档区在列表末尾而不是
      // 顶部：它是「翻旧账」的入口，不该抢第一屏。
      itemCount: itemCount,
      itemBuilder: (BuildContext context, int index) {
        if (index == itemCount - 1) {
          return EntryFade(
            index: index,
            child: _ArchivedSection(projects: archived),
          );
        }
        if (index == 0) {
          return EntryFade(
            index: 0,
            child: _OverviewBar(
              projectCount: projects.length,
              earnedCount: earnedCount,
              totalInvestmentCents: totalInvestment,
              totalNetCents: totalNet,
            ),
          );
        }
        if (body != null) {
          return EntryFade(index: index, child: body);
        }
        final ProjectModel project = projects[index - 1];
        final ProjectMetrics? metric = metrics[project.id];
        return EntryFade(
          index: index,
          child: ProjectCard(
            project: project,
            metrics: metric ?? _placeholderMetrics(project),
            onTap: () => _openProject(context, ref, project),
            onLongPress: () => _confirmArchive(context, ref, project),
          ),
        );
      },
    );
  }

  /// 指标还没算出来时先给一张全零卡，避免列表跳动或整页 loading。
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

  /// 点卡片进项目详情页（指令 10）。
  ///
  /// 以前这里是「切全局视角 + 关掉看板」，等于把用户扔回首页再自己找感觉；
  /// 现在进详情页：盈亏仪表盘、专属流水、记一笔都在一个页面里闭环，
  /// 也不再动全局视角 —— 看一个项目不该改变整个 App 的记账口径。
  void _openProject(BuildContext context, WidgetRef ref, ProjectModel project) {
    ProjectDetailScreen.push(context, projectId: project.id);
  }

  Future<void> _confirmArchive(
    BuildContext context,
    WidgetRef ref,
    ProjectModel project,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('归档项目'),
        content: Text('「${project.name}」将从看板移除，历史流水保留。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('project-archive-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('归档'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref
        .read(projectListNotifierProvider.notifier)
        .archiveProject(project.id);
  }
}

/// 已归档项目折叠区（V12 批 1）。
///
/// 【为什么默认收起】归档是用户主动说「别再让我看见它」。展开着放在
/// 列表底部，等于把那句话当没说过。收起 + 一个「已归档（N）」的标题，
/// 才是「它还在，但不在你眼前」。
///
/// 【为什么数量为 0 时整块不画】空着写「已归档（0）」是给用户造一个
/// 永远点不开的入口 —— 和账户页只在有停用账户时才显示那一行同理。
class _ArchivedSection extends ConsumerStatefulWidget {
  const _ArchivedSection({required this.projects});

  final List<ProjectModel> projects;

  @override
  ConsumerState<_ArchivedSection> createState() => _ArchivedSectionState();
}

class _ArchivedSectionState extends ConsumerState<_ArchivedSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    if (widget.projects.isEmpty) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          InkWell(
            key: const ValueKey<String>('project-archived-header'),
            onTap: () => setState(() => _expanded = !_expanded),
            borderRadius: BorderRadius.circular(AppTheme.radiusField),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
              child: Row(
                children: <Widget>[
                  Icon(
                    Icons.inventory_2_outlined,
                    size: 16,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '已归档（' + widget.projects.length.toString() + '）',
                      style: typography.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  // 箭头跟着展开态转 180°：不收起的折叠区看起来像一行
                  // 点不动的说明文字，转一下才像个开关。
                  AnimatedRotation(
                    turns: _expanded ? 0.5 : 0,
                    duration: AppTheme.motionFast,
                    curve: AppTheme.motionCurve,
                    child: Icon(
                      Icons.expand_more_rounded,
                      size: 18,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: AppTheme.motionBase,
            curve: AppTheme.motionCurve,
            alignment: Alignment.topCenter,
            child: _expanded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      for (final ProjectModel project in widget.projects)
                        _ArchivedRow(project: project),
                    ],
                  )
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

/// 归档区里的一行：名字 + 恢复按钮。
///
/// 不复用 ProjectCard：那张卡是给「进行中」的项目看的，带回本进度条、
/// 净收益、日维度数字 —— 归档项目算这些没有意义（指标 provider 只算
/// active，硬画会是一排 0）。这里只要一行「它叫什么」和一个能按的按钮。
class _ArchivedRow extends ConsumerWidget {
  const _ArchivedRow({required this.project});

  final ProjectModel project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              project.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: typography.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          TextButton(
            key: ValueKey<String>('project-restore-' + project.id),
            onPressed: () => ref
                .read(projectListNotifierProvider.notifier)
                .unarchiveProject(project.id),
            style: TextButton.styleFrom(
              minimumSize: const Size(0, 32),
              padding: const EdgeInsets.symmetric(horizontal: 10),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('恢复'),
          ),
        ],
      ),
    );
  }
}

class _OverviewBar extends StatelessWidget {
  const _OverviewBar({
    required this.projectCount,
    required this.earnedCount,
    required this.totalInvestmentCents,
    required this.totalNetCents,
  });

  final int projectCount;
  final int earnedCount;
  final int totalInvestmentCents;
  final int totalNetCents;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey<String>('project-hub-overview'),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      padding: AppTheme.cardPadding,
      // 总览卡保留紫色调（它和普通项目卡必须一眼能分开），但走同一套面板
      // 语汇：深色下顶部带内高光，浅色下白卡 + hairline + 轻投影。
      // 浅色时 primaryContainer α0.45 会变成一块很淡的灰紫，和白卡并列显得
      // 脏，所以浅色改用 panelDecoration 的默认白面，靠里面的数字撑层级。
      decoration: AppTheme.panelDecoration(
        scheme,
        radius: 16,
        color: Theme.of(context).brightness == Brightness.dark
            ? scheme.primaryContainer.withValues(alpha: 0.45)
            : null,
        topSheen: true,
      ),
      child: Row(
        children: <Widget>[
          Expanded(
            child: _OverviewCell(
              label: '进行中',
              value: '$projectCount 个',
              hint: earnedCount > 0 ? '$earnedCount 个已回本' : '还没有回本的',
            ),
          ),
          Container(
            width: 1,
            height: 34,
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
          Expanded(
            child: _OverviewCell(
              label: '总投入',
              value: '￥${Money.formatCents(totalInvestmentCents)}',
            ),
          ),
          Container(
            width: 1,
            height: 34,
            color: scheme.outlineVariant.withValues(alpha: 0.6),
          ),
          Expanded(
            child: _OverviewCell(
              label: '总净收益',
              value: '￥${Money.formatCents(totalNetCents)}',
              valueColor: totalNetCents >= 0 ? null : scheme.error,
            ),
          ),
        ],
      ),
    );
  }
}

class _OverviewCell extends StatelessWidget {
  const _OverviewCell({
    required this.label,
    required this.value,
    this.hint,
    this.valueColor,
  });

  final String label;
  final String value;
  final String? hint;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        Text(
          label,
          style: typography.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            maxLines: 1,
            style: typography.titleMedium?.copyWith(
              color: valueColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (hint != null) ...<Widget>[
          const SizedBox(height: 2),
          Text(
            hint!,
            style: typography.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }
}

class _EmptyView extends StatelessWidget {
  const _EmptyView();

  @override
  Widget build(BuildContext context) {
    return EmptyStateWidget(
      key: const ValueKey<String>('project-hub-empty'),
      icon: Icons.account_balance_wallet_outlined,
      title: '还没有项目',
      hint: '新建一个，先投多少、何时回本都帮你算。',
      actionLabel: '新建项目',
      onAction: () => CreateProjectDialog.show(context),
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return ListView(
      key: const ValueKey<String>('project-hub-error'),
      padding: const EdgeInsets.fromLTRB(32, 120, 32, 32),
      children: <Widget>[
        Icon(
          Icons.error_outline_rounded,
          size: 48,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(height: 12),
        Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        Center(
          // 【tonal 要守住自己的语义（V13）】主题给 FilledButton 统一设了主色
          // 底，tonal 变体会被一起盖掉。重试是个次要动作，不该长得像主按钮。
          child: FilledButton.tonal(
            onPressed: onRetry,
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
              foregroundColor:
                  Theme.of(context).colorScheme.onSecondaryContainer,
            ),
            child: const Text('重试'),
          ),
        ),
      ],
    );
  }
}
