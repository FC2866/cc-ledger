import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../data/models/template_model.dart';
import '../../data/models/transaction_model.dart';
import '../providers/template_providers.dart';

/// 记账页顶部的快捷模板横条（指令 22 一①）。
///
/// 为什么做成一条横向滚动而不是下拉菜单：模板的核心价值是「一次点击」——
/// 收进菜单就变成「点开 → 找 → 点」，跟手动选分类没差多少。
/// 横条最多占一行 44px，键盘高度不受影响。
///
/// 空态不占位：一个模板都没有时只露一个「存为模板」小胶囊，
/// 不摆一条空横条占掉首屏空间。
class TemplateStrip extends ConsumerWidget {
  const TemplateStrip({
    super.key,
    required this.onApply,
    this.onSaveCurrent,
    this.enabled = true,
  });

  /// 点某个模板：把它的字段填进表单。
  final void Function(TemplateModel template) onApply;

  /// 「存为模板」：把当前表单存成一个新模板。null 表示不提供入口。
  final VoidCallback? onSaveCurrent;

  final bool enabled;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<TemplateModel> templates =
        ref.watch(templateListProvider).maybeWhen(
              data: (List<TemplateModel> all) => all,
              orElse: () => const <TemplateModel>[],
            );

    if (templates.isEmpty && onSaveCurrent == null) {
      return const SizedBox.shrink();
    }

    return SizedBox(
      height: 46,
      child: ListView(
        key: const ValueKey<String>('template-strip'),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
        children: <Widget>[
          for (final TemplateModel template in templates)
            _TemplateChip(
              template: template,
              enabled: enabled,
              onTap: () => onApply(template),
              onLongPress: () => _confirmDelete(context, ref, template),
            ),
          if (onSaveCurrent != null)
            Padding(
              padding: const EdgeInsets.only(left: 2),
              child: _GhostChip(
                itemKey: 'template-save-current',
                icon: Icons.bookmark_add_outlined,
                label: templates.isEmpty ? '存为模板' : '存模板',
                onTap: enabled ? onSaveCurrent : null,
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TemplateModel template,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        key: const ValueKey<String>('template-delete-dialog'),
        title: const Text('删除模板'),
        content: Text('删掉「' + template.name + '」？已经记下的流水不受影响。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('template-delete-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('template-delete-ok'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(templateListProvider.notifier).deleteTemplate(template.id);
  }
}

class _TemplateChip extends StatelessWidget {
  const _TemplateChip({
    required this.template,
    required this.enabled,
    required this.onTap,
    required this.onLongPress,
  });

  final TemplateModel template;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isIncome = template.type == TransactionType.income;

    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: AppTheme.insetFill(scheme),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        child: InkWell(
          key: ValueKey<String>('template-chip-' + template.id),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          onTap: enabled ? onTap : null,
          onLongPress: enabled ? onLongPress : null,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            // 底是 Material 给的槽色，这里只补一条「浅色才有」的边：
            // 深色下槽色自己就分得开，手写的 1px 灰边只是一圈框。
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              border: Border.fromBorderSide(
                AppTheme.hairlineBorder(scheme, alpha: 0.5),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(
                  isIncome
                      ? Icons.arrow_downward_rounded
                      : Icons.arrow_upward_rounded,
                  size: AppTheme.iconXs,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 4),
                Text(
                  template.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                ),
                if (template.hasAmount) ...<Widget>[
                  const SizedBox(width: 5),
                  Text(
                    '￥' + template.amountText,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 「存为模板」这种次要入口：虚线感的弱化胶囊。
class _GhostChip extends StatelessWidget {
  const _GhostChip({
    required this.itemKey,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final String itemKey;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      child: InkWell(
        key: ValueKey<String>(itemKey),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        onTap: onTap,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          // 这个胶囊没有底色，全靠描边成形 —— 所以深色下也留边，
          // 只是把 alpha 从 0.7 提到 hairline 的默认档，别再手写一套。
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            border: Border.fromBorderSide(
              AppTheme.hairlineBorder(scheme, alpha: 0.7),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon, size: AppTheme.iconXs, color: scheme.onSurfaceVariant),
              const SizedBox(width: 4),
              Text(
                label,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
