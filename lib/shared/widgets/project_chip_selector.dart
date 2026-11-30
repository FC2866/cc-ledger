import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/app_theme.dart';
import '../../features/projects/data/models/project_model.dart';
import '../../features/projects/presentation/providers/project_providers.dart';
import '../../features/transactions/data/models/account_model.dart';
import '../utils/motion.dart';

/// 「个人日常」这一档的固定文案。它不对应任何 ProjectModel，对应 project_id IS NULL。
const String kPersonalChipLabel = '个人日常';

/// 新建项目 Chip 的文案。
const String kCreateProjectChipLabel = '新建项目';

/// 项目归属单选 Chip 组。
///
/// 语义：选中的项目决定这笔流水记进哪个经营体。
/// - 首项固定「个人日常」，回调 [onProjectSelected] 传 null，落库时 project_id 为 NULL；
/// - 其后是 [projectListNotifierProvider] 里的 active 项目；
/// - 末尾「+ 新建项目」就地弹一个只问两件事的微型对话框（名字 + 初始投入），
///   建完立刻选中它 —— 用户点新建的动机就是想记到它头上，不该让他再点一次。
///
/// 视觉：未选中是浅底 + 细边，选中是主色底 + 主色字。
/// 不做虚线边框：Flutter 里画虚线要自己写 CustomPainter，
/// 而这排 Chip 只占 36px 高，虚线在 1x 屏上会糊成实线，收益不抵成本。
class ProjectChipSelector extends ConsumerWidget {
  const ProjectChipSelector({
    super.key,
    required this.onProjectSelected,
    this.selectedProjectId,
    this.allowCreate = true,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.spacing = 8,
  });

  /// 当前选中的项目 id。null 表示「个人日常」。
  final String? selectedProjectId;

  /// 选择回调。选「个人日常」时传 null。
  final ValueChanged<ProjectModel?> onProjectSelected;

  /// 是否显示「+ 新建项目」。只读场景（如筛选条）可以关掉。
  final bool allowCreate;

  final EdgeInsetsGeometry padding;
  final double spacing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<ProjectModel>> async =
        ref.watch(projectListNotifierProvider);

    // 项目列表读库失败不该让记账页崩：退化成只有「个人日常」一档，
    // 用户仍能正常记账，只是暂时挂不到专项项目上。
    final List<ProjectModel> projects = async.maybeWhen(
      data: (List<ProjectModel> list) => list,
      orElse: () => const <ProjectModel>[],
    );

    final bool personalSelected = selectedProjectId == null;

    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        children: <Widget>[
          _ProjectChip(
            key: const ValueKey<String>('project-chip-personal'),
            label: kPersonalChipLabel,
            icon: 'personal',
            selected: personalSelected,
            onTap: () => onProjectSelected(null),
          ),
          for (final ProjectModel project in projects) ...<Widget>[
            SizedBox(width: spacing),
            _ProjectChip(
              key: ValueKey<String>('project-chip-${project.id}'),
              label: project.name,
              icon: 'project',
              selected: project.id == selectedProjectId,
              onTap: () => onProjectSelected(project),
            ),
          ],
          if (allowCreate) ...<Widget>[
            SizedBox(width: spacing),
            _CreateChip(
              onTap: () => _openCreateDialog(context, ref),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openCreateDialog(BuildContext context, WidgetRef ref) async {
    final ProjectModel? created = await showDialog<ProjectModel>(
      context: context,
      builder: (BuildContext ctx) => const _QuickProjectDialog(),
    );
    if (created == null) return;

    await ref.read(projectListNotifierProvider.notifier).addProject(created);
    onProjectSelected(created);
  }
}

/// 单个 Chip。
class _ProjectChip extends StatelessWidget {
  const _ProjectChip({
    super.key,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color fg = selected ? scheme.onPrimary : scheme.onSurfaceVariant;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        // 140ms 不在档位表上，且减少动效开了也照旧补间。
        duration: motionDuration(context, AppTheme.motionFast),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        // 未选中态原来读 surfaceContainerHighest + α0.5，深色下比页面亮、
        // 浅色下比页面暗，同一个语义两种方向；选中态保留实心主色（它是
        // 「我选了这个」，不是槽），未选中态走槽色 + 只有浅色才有的 hairline。
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary
              : AppTheme.insetFill(scheme, darkAlpha: 0.5),
          borderRadius: BorderRadius.circular(AppTheme.radiusCard),
          border: Border.fromBorderSide(
            selected
                ? BorderSide(color: scheme.primary)
                : AppTheme.hairlineBorder(scheme),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              selected ? Icons.check : _iconFor(icon),
              size: AppTheme.iconXs,
              color: fg,
            ),
            const SizedBox(width: 5),
            // Chip 在横向 ListView 里没有父级宽度约束，长名字（24 字）
            // 会直接把整排撑出屏幕。这里给上限 + 省略号：
            // 想知道全名就去项目详情页看，Chip 只负责能认出来。
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 132),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      color: fg,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static IconData _iconFor(String key) {
    switch (key) {
      case 'personal':
        return Icons.person_outline;
      case 'project':
        return Icons.flag_outlined;
      default:
        return Icons.label_outline;
    }
  }
}

/// 「+ 新建项目」Chip。
class _CreateChip extends StatelessWidget {
  const _CreateChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return GestureDetector(
      key: const ValueKey<String>('project-chip-create'),
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTheme.radiusCard),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.5)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.add, size: AppTheme.iconXs, color: scheme.primary),
            const SizedBox(width: 4),
            Text(
              kCreateProjectChipLabel,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 微型新建项目对话框：只问名字和初始投入。
///
/// 刻意不做「图标、是否计入全盘、备注」—— 那些在项目详情页里改。
/// 记账途中弹的东西每多一个字段，用户就多一次想「要不回头再弄」的机会。
class _QuickProjectDialog extends StatefulWidget {
  const _QuickProjectDialog();

  @override
  State<_QuickProjectDialog> createState() => _QuickProjectDialogState();
}

class _QuickProjectDialogState extends State<_QuickProjectDialog> {
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _investmentController = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _investmentController.dispose();
    super.dispose();
  }

  void _submit() {
    final String name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '项目名不能为空');
      return;
    }

    final String raw = _investmentController.text.trim();
    double investment = 0;
    if (raw.isNotEmpty) {
      final double? parsed = double.tryParse(raw);
      if (parsed == null || parsed < 0) {
        setState(() => _error = '初始投入要填不小于 0 的数字');
        return;
      }
      investment = parsed;
    }

    Navigator.of(context).pop<ProjectModel>(
      ProjectModel.create(name: name, initialInvestment: investment),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新建项目'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('new-project-name'),
            controller: _nameController,
            autofocus: true,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: '项目名',
              hintText: '例如：市集摆摊',
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('new-project-investment'),
            controller: _investmentController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
            ],
            decoration: const InputDecoration(
              labelText: '初始投入（可选）',
              prefixText: '¥ ',
            ),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12,
                ),
              ),
            ),
          ],
        ],
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('new-project-submit'),
          onPressed: _submit,
          child: const Text('创建'),
        ),
      ],
    );
  }
}

/// 账户 + 项目 + 分类都选完之后，这笔流水要落库的原始意图。
///
/// 放这里是因为三个选择器的回调最终都汇到同一个结构，
/// 页面层只需要读它，不用再各自持有三个 nullable 字段。
class LedgerDraft {
  const LedgerDraft({
    required this.account,
    this.targetAccount,
    this.projectId,
    this.categoryId,
    this.amountCents = 0,
  });

  /// 支出/收入的记账账户；转账时的转出账户。
  final AccountModel account;

  /// 转账时的转入账户。非转账为 null。
  final AccountModel? targetAccount;

  /// 归属项目。null = 个人日常。
  final String? projectId;
  final String? categoryId;
  final int amountCents;
}
