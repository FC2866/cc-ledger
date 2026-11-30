import 'package:flutter/material.dart';

import '../../app/config/app_theme.dart';
import 'ledger_icons.dart';

/// 一个可选项。[id] 用来拼测试 key（`quick-pick-item-<id>`），必须唯一。
class QuickPickItem<T> {
  const QuickPickItem({
    required this.id,
    required this.value,
    required this.label,
    this.icon,
    this.fallbackIcon,
    this.hint,
  });

  final String id;
  final T value;
  final String label;

  /// LedgerIcons 里的图标键。
  final String? icon;

  /// [icon] 解析不出来时的兜底图标。
  final IconData? fallbackIcon;

  /// 右侧的次要说明（账户余额、项目盈亏之类）。
  final String? hint;
}

/// 记账页顶部那排「账户 ▾ / 归属 ▾」胶囊。
///
/// 为什么是胶囊 + 弹层，而不是把选项平铺出来：平铺 N 个账户就吃掉一整行高，
/// 账户一多还要横向滑；胶囊永远只占一行，点开才展开。
/// 记账页首屏的垂直空间要留给键盘，选择器只配拿一行。
class QuickPickPill extends StatelessWidget {
  const QuickPickPill({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.fallbackIcon = Icons.expand_more_rounded,
    this.placeholder = false,
  });

  final String label;

  /// LedgerIcons 里的图标键。
  final String? icon;

  /// [icon] 为空或解析不出来时的兜底图标。
  final IconData fallbackIcon;

  final VoidCallback onTap;

  /// 还没选（显示占位文案）时用弱化配色，选过之后才亮起来。
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color fg = placeholder ? scheme.onSurfaceVariant : scheme.onSurface;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        onTap: onTap,
        child: Container(
          height: 40,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: AppTheme.insetFill(scheme),
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              LedgerIcon(
                icon,
                size: 16,
                color: placeholder ? scheme.onSurfaceVariant : scheme.primary,
                fallback: fallbackIcon,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: fg,
                        fontWeight:
                            placeholder ? FontWeight.w400 : FontWeight.w600,
                      ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.expand_more_rounded,
                size: AppTheme.iconSm,
                color: scheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 弹出一个选项列表，返回用户选中的值；直接关掉返回 null。
///
/// 用弹层而不是 DropdownButton：DropdownButton 的菜单项不能带图标、
/// 不能在深色下单独配色，而且它在滚动容器里定位会飘。
Future<T?> showQuickPickSheet<T>({
  required BuildContext context,
  required String title,
  required List<QuickPickItem<T>> items,
  T? selected,
  String? emptyHint,
}) {
  return showModalBottomSheet<T>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext context) => _QuickPickSheet<T>(
      title: title,
      items: items,
      selected: selected,
      emptyHint: emptyHint,
    ),
  );
}

class _QuickPickSheet<T> extends StatelessWidget {
  const _QuickPickSheet({
    required this.title,
    required this.items,
    required this.selected,
    required this.emptyHint,
  });

  final String title;
  final List<QuickPickItem<T>> items;
  final T? selected;
  final String? emptyHint;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final double maxHeight = MediaQuery.sizeOf(context).height * 0.62;

    return Container(
      key: const ValueKey<String>('quick-pick-sheet'),
      constraints: BoxConstraints(maxHeight: maxHeight),
      // 【V23 / P4】顶沿一道微拟态高光，与概览卡同一套语言。
      decoration: AppTheme.sheetDecoration(scheme),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.outlineVariant,
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    key: const ValueKey<String>('quick-pick-close'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
            ),
            Flexible(
              child: items.isEmpty
                  // 弹层里的空态：一行灰字在 400px 高的弹层里会被读成「加载中」。
                  // 图标 + 两行（主文案 + 引导）才说明「这里本来该有东西」。
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(
                            Icons.inbox_outlined,
                            size: 28,
                            color:
                                scheme.onSurfaceVariant.withValues(alpha: 0.55),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            emptyHint ?? '这里还没有可选项',
                            textAlign: TextAlign.center,
                            style:
                                Theme.of(context).textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
                      itemCount: items.length,
                      itemBuilder: (BuildContext context, int index) {
                        final QuickPickItem<T> item = items[index];
                        final bool isSelected = item.value == selected;
                        return Material(
                          color: Colors.transparent,
                          child: InkWell(
                            key: ValueKey<String>('quick-pick-item-${item.id}'),
                            borderRadius:
                                BorderRadius.circular(AppTheme.radiusField),
                            onTap: () => Navigator.of(context).pop(item.value),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 12,
                              ),
                              child: Row(
                                children: <Widget>[
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? scheme.primary
                                              .withValues(alpha: 0.18)
                                          : AppTheme.raisedFill(scheme),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: LedgerIcon(
                                        item.icon,
                                        size: AppTheme.iconSm,
                                        color: isSelected
                                            ? scheme.primary
                                            : scheme.onSurfaceVariant,
                                        fallback: item.fallbackIcon,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: <Widget>[
                                        Text(
                                          item.label,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodyMedium
                                              ?.copyWith(
                                                fontWeight: isSelected
                                                    ? FontWeight.w600
                                                    : FontWeight.w400,
                                                color: isSelected
                                                    ? scheme.primary
                                                    : scheme.onSurface,
                                              ),
                                        ),
                                        if (item.hint != null)
                                          Text(
                                            item.hint!,
                                            style: Theme.of(context)
                                                .textTheme
                                                .labelSmall
                                                ?.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (isSelected)
                                    Icon(
                                      Icons.check_rounded,
                                      size: AppTheme.iconSm,
                                      color: scheme.primary,
                                    ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}
