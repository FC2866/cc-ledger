import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/config/app_theme.dart';
import '../../features/transactions/data/models/account_model.dart';
import '../../features/transactions/presentation/providers/account_providers.dart';
import '../utils/motion.dart';
import 'ledger_icons.dart';

/// 账户选择模式。
enum AccountSelectorMode {
  /// 支出/收入：只选一个账户。
  single,

  /// 转账：选「转出」和「转入」两个账户。
  transfer,
}

/// 账户选择器（横向平铺 Chip）。
///
/// 纯展示组件，账户数据由调用方传入 —— 测试里塞两个假账户就能跑。
///
/// 为什么不用 DropdownButton：下拉要点两下（展开 + 选），
/// 而记账页 90% 的情况都是「上次那个账户」，平铺出来一眼就能点中；
/// 账户一般就 3-5 个，一屏放得下，也不需要滚动。
class AccountSelector extends StatelessWidget {
  const AccountSelector({
    super.key,
    required this.accounts,
    required this.onAccountSelected,
    this.selectedId,
    this.mode = AccountSelectorMode.single,
    this.targetAccountId,
    this.onTargetAccountSelected,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.spacing = 8,
  });

  /// 可选账户（已按 isActive 过滤）。
  final List<AccountModel> accounts;

  /// 主账户（支出/收入的记账账户，或转账的转出账户）选择回调。
  final ValueChanged<AccountModel> onAccountSelected;

  final String? selectedId;
  final AccountSelectorMode mode;

  /// 转账模式下的转入账户。
  final String? targetAccountId;
  final ValueChanged<AccountModel>? onTargetAccountSelected;

  final EdgeInsetsGeometry padding;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    if (accounts.isEmpty) {
      // 【空态不写成一行灰字】记账页上「还没有可用账户」这句出现在本该是一排
      // 胶囊的位置，如果只是一行 bodySmall，用户会以为这块坏了。给个图标圆底
      // 说明「这里要放东西，只是还没有」，比文字本身有用。
      final ColorScheme scheme = Theme.of(context).colorScheme;
      return Padding(
        padding: padding,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.account_balance_wallet_outlined,
                size: AppTheme.iconSm,
                color: scheme.primary.withValues(alpha: 0.8),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                '还没有可用账户，先在账户页建一个',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
              ),
            ),
          ],
        ),
      );
    }

    if (mode == AccountSelectorMode.single) {
      return _ChipRow(
        accounts: accounts,
        selectedId: selectedId,
        onSelected: onAccountSelected,
        padding: padding,
        spacing: spacing,
      );
    }

    // 转账：转出在上、转入在下，中间一个箭头。
    // 转入行里剔掉已选的转出账户 —— 从数据源头断掉「自己转给自己」，
    // 比让用户点了再弹错误提示更省事。
    final List<AccountModel> targets = accounts
        .where((AccountModel a) => a.id != selectedId)
        .toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        _LabeledRow(
          label: '转出',
          child: _ChipRow(
            accounts: accounts,
            selectedId: selectedId,
            onSelected: onAccountSelected,
            padding: padding,
            spacing: spacing,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: <Widget>[
              const SizedBox(width: 18),
              Icon(
                Icons.south,
                size: AppTheme.iconXs,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
        _LabeledRow(
          label: '转入',
          child: _ChipRow(
            accounts: targets,
            selectedId: targetAccountId,
            onSelected: onTargetAccountSelected ?? (_) {},
            padding: padding,
            spacing: spacing,
          ),
        ),
      ],
    );
  }
}

class _LabeledRow extends StatelessWidget {
  const _LabeledRow({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: <Widget>[
        SizedBox(
          width: 34,
          child: Text(
            label,
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _ChipRow extends StatelessWidget {
  const _ChipRow({
    required this.accounts,
    required this.selectedId,
    required this.onSelected,
    required this.padding,
    required this.spacing,
  });

  final List<AccountModel> accounts;
  final String? selectedId;
  final ValueChanged<AccountModel> onSelected;
  final EdgeInsetsGeometry padding;
  final double spacing;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: padding,
        itemCount: accounts.length,
        separatorBuilder: (BuildContext c, int i) => SizedBox(width: spacing),
        itemBuilder: (BuildContext context, int index) {
          final AccountModel account = accounts[index];
          return _AccountChip(
            key: ValueKey<String>('account-chip-${account.id}'),
            account: account,
            selected: account.id == selectedId,
            onTap: () => onSelected(account),
          );
        },
      ),
    );
  }
}

class _AccountChip extends StatelessWidget {
  const _AccountChip({
    super.key,
    required this.account,
    required this.selected,
    required this.onTap,
  });

  final AccountModel account;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color fg = selected ? scheme.onPrimary : scheme.onSurface;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        // 140ms 不在档位表上，且减少动效开了也照旧补间。
        duration: motionDuration(context, AppTheme.motionFast),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 12),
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
            LedgerIcon(
              account.icon,
              size: AppTheme.iconXs,
              color: selected ? scheme.onPrimary : scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 5),
            Text(
              account.name,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: fg,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 接 Provider 的账户选择器。
///
/// 只展示 isActive 的账户：停用账户仍然留在库里（历史流水还指着它），
/// 但不该再出现在「这笔钱从哪出」的选项里。
class AccountSelectorBound extends ConsumerWidget {
  const AccountSelectorBound({
    super.key,
    required this.onAccountSelected,
    this.selectedId,
    this.mode = AccountSelectorMode.single,
    this.targetAccountId,
    this.onTargetAccountSelected,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
    this.spacing = 8,
  });

  final ValueChanged<AccountModel> onAccountSelected;
  final String? selectedId;
  final AccountSelectorMode mode;
  final String? targetAccountId;
  final ValueChanged<AccountModel>? onTargetAccountSelected;
  final EdgeInsetsGeometry padding;
  final double spacing;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<AccountModel>> async =
        ref.watch(accountListNotifierProvider);

    return async.when(
      data: (List<AccountModel> list) {
        final List<AccountModel> active =
            list.where((AccountModel a) => a.isActive).toList(growable: false);
        return AccountSelector(
          accounts: active,
          selectedId: selectedId,
          onAccountSelected: onAccountSelected,
          mode: mode,
          targetAccountId: targetAccountId,
          onTargetAccountSelected: onTargetAccountSelected,
          padding: padding,
          spacing: spacing,
        );
      },
      loading: () => const SizedBox(height: 44),
      error: (Object error, StackTrace stack) => Padding(
        padding: padding,
        child: Text(
          '账户加载失败：${error.toString()}',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.error,
              ),
        ),
      ),
    );
  }
}
