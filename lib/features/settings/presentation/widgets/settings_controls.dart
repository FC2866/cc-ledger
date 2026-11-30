import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/ledger_icons.dart';

/// 设置行右侧的「当前值 + 细箭头」。
///
/// 【为什么从设置主页搬出来】V36 之后设置页有三层：主页（只回答「开没开」）、
/// 二级页（回答「怎么配」）、弹层（回答「选哪个」）。主页和二级页都要在行
/// 尾摆同一枚「灰字 + 箭头」，两边各写一份迟早会在字号或对齐上分叉。
///
/// 【showChevron 为什么默认开】多数行点进去还有下一层，箭头是唯一能让用户
/// 分清「这行可以点」与「这行只是显示」的线索。少数行（已经到位的状态值）
/// 传 false。
class SettingsTrailingValue extends StatelessWidget {
  const SettingsTrailingValue({
    super.key,
    required this.valueKey,
    required this.text,
    this.tone,
    this.showChevron = true,
  });

  final String valueKey;
  final String text;
  final Color? tone;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Color color = tone ?? theme.colorScheme.onSurfaceVariant;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (text.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 132),
            child: Text(
              text,
              key: ValueKey<String>(valueKey),
              textAlign: TextAlign.right,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: color,
                fontFeatures: const <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
        if (showChevron) ...<Widget>[
          const SizedBox(width: 4),
          Icon(Icons.chevron_right_rounded, size: 18, color: color),
        ],
      ],
    );
  }
}

/// 一个可选项（账户 / 分类）。设置页只需要 id + 显示名 + 图标三样，
/// 不需要整个模型 —— 这样弹层不必知道 AccountModel 有哪些字段。
class SettingsPickItem {
  const SettingsPickItem({required this.id, required this.label, this.icon});

  final String id;
  final String label;
  final String? icon;
}

/// 选择结果。
///
/// 【为什么要一个 changed 布尔】「划走弹层」和「选了『不设默认』」是两件
/// 不同的事：前者什么都不该改，后者要清空。只靠 id == null 分不出来。
class SettingsPickResult {
  const SettingsPickResult({this.changed = false, this.id});

  final bool changed;
  final String? id;
}

const String _kCleared = '__settings_pick_cleared__';

/// 从底部弹一层单选列表。返回 null 语义的「没改」用 `changed == false` 表达。
Future<SettingsPickResult> pickSetting(
  BuildContext context, {
  required String title,
  required List<SettingsPickItem> items,
  required String? selectedId,
  Key? sheetKey,
}) async {
  final String? picked = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (BuildContext ctx) {
      final ThemeData theme = Theme.of(ctx);
      return SafeArea(
        key: sheetKey,
        top: false,
        child: Container(
          // 【为什么是 sheetDecoration 而不是 panelDecoration】panelDecoration
          // 深色档填充只有 0.35 不透明度 —— 它是给「浮在卡片上的小块」用的。
          // 拿来做整页高的底部弹层，背后页面的标题和行文字会直接透上来与
          // 弹层行叠在一起，看着像排版崩了（真机上就是这么糊的）。
          // sheetDecoration 是不透明的 surfaceRaised + 顶部一道 6% 内高光，
          // 既有「推上来的一层实心板」的实体感，又不透光。
          decoration: AppTheme.sheetDecoration(theme.colorScheme),
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
          ),
          // 【为什么要一层 Material】容器带背景色时，ListTile 的底色与点击
          // 水波画在最近的 Material 上，会被这层 DecoratedBox 盖住 —— 点下去
          // 没有任何反馈。透明 Material 只提供一个画布，不改外观。
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                  child: Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: <Widget>[
                      for (final SettingsPickItem item in items)
                        ListTile(
                          key: ValueKey<String>('pick-' + item.id),
                          dense: true,
                          // 【不能直接把 icon 当字画】SettingsPickItem.icon 是
                          // categories.icon 列的稳定字符串键（'salary' / 'restaurant'），
                          // 不是 emoji。原样交给 Text 的结果是弹层左边列出一串
                          // "salary / parttime / sales"，比没有图标更糟。
                          // 这里统一走 LedgerIcons.resolve：表外键给兜底图标，
                          // 一个分类图标缺失不该让整层弹窗看着像坏了。
                          leading: item.icon == null
                              ? null
                              : Icon(
                                  LedgerIcons.resolve(item.icon),
                                  size: 20,
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                          title: Text(item.label),
                          trailing: item.id == selectedId
                              ? Icon(Icons.check_rounded,
                                  size: 18, color: theme.colorScheme.primary)
                              : null,
                          onTap: () => Navigator.of(ctx).pop(item.id),
                        ),
                      ListTile(
                        key: const ValueKey<String>('pick-clear'),
                        dense: true,
                        title: Text(
                          '不设默认',
                          style: TextStyle(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        onTap: () => Navigator.of(ctx).pop(_kCleared),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
  if (picked == null) return const SettingsPickResult();
  if (picked == _kCleared) return const SettingsPickResult(changed: true);
  return SettingsPickResult(changed: true, id: picked);
}
