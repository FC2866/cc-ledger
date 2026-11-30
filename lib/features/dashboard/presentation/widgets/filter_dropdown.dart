import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../app/providers.dart';
import '../../../projects/data/models/project_model.dart';
import '../../../projects/presentation/providers/project_providers.dart';
import '../../../transactions/data/transaction_dao.dart';

/// 首页右上角的视角过滤器（主文档 4.2 / 6.3）。
///
/// 三档语义就是主文档的三条 SQL：
/// - 仅个人日常 → `WHERE project_id IS NULL`；
/// - 全盘汇总   → `WHERE 1=1`；
/// - 单个项目   → `WHERE project_id = ?`。
///
/// 项目列表为空时不显示分隔线，避免出现一条悬空横杠。
class ScopeFilterDropdown extends ConsumerWidget {
  const ScopeFilterDropdown({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final LedgerScopeSelection selection = ref.watch(activeLedgerScopeProvider);
    final List<ProjectModel> projects =
        ref.watch(projectListNotifierProvider).valueOrNull ??
            const <ProjectModel>[];

    final String label = labelOf(selection, projects);

    return PopupMenuButton<String>(
      key: const ValueKey<String>('dashboard-scope-filter'),
      tooltip: '切换视角',
      position: PopupMenuPosition.under,
      onSelected: (String value) {
        final ActiveLedgerScope notifier =
            ref.read(activeLedgerScopeProvider.notifier);
        if (value == 'personal') {
          notifier.setScope(LedgerScope.personal);
        } else if (value == 'all') {
          notifier.setScope(LedgerScope.all);
        } else {
          notifier.selectProject(value.replaceFirst('project:', ''));
        }
      },
      itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
        const PopupMenuItem<String>(
          value: 'personal',
          child: Text('仅个人日常（排除项目）'),
        ),
        const PopupMenuItem<String>(
          value: 'all',
          child: Text('全盘汇总（包含项目）'),
        ),
        if (projects.isNotEmpty) const PopupMenuDivider(),
        for (final ProjectModel project in projects)
          PopupMenuItem<String>(
            value: 'project:${project.id}',
            child: Text(project.name),
          ),
      ],
      child: Container(
        // 长项目名（「摆摊卖手打柠檬茶」）会把这一枚胶囊撑到屏幕外。
        // 交给父级 Flexible 约束宽度，内部文字省略号收尾。
        constraints: const BoxConstraints(maxWidth: 180),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Flexible(
              child: Text(
                label,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: scheme.primary,
                    ),
              ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.expand_more_rounded,
              size: AppTheme.iconSm,
              color: scheme.primary,
            ),
          ],
        ),
      ),
    );
  }

  /// 当前视角的展示名。项目已归档/被删时退化成「项目视角」。
  static String labelOf(
    LedgerScopeSelection selection,
    List<ProjectModel> projects,
  ) {
    switch (selection.scope) {
      case LedgerScope.personal:
        return '个人日常';
      case LedgerScope.all:
        return '全盘汇总';
      case LedgerScope.project:
        final String id = selection.projectId ?? '';
        for (final ProjectModel project in projects) {
          if (project.id == id) return project.name;
        }
        return '项目视角';
    }
  }
}
