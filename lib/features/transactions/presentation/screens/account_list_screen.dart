import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/utils/feedback_helper.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/ledger_icons.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../core/money.dart';
import '../../data/models/account_model.dart';
import '../../domain/billing_cycle.dart';
import '../../domain/net_worth.dart';
import '../providers/account_providers.dart';
import '../edit_account_dialog.dart';
import '../reconcile_balance_dialog.dart';

/// 资产账户管理页（主文档 6.4 / 指令 11）。
///
/// 三个不变量，页面上的每个按钮都是它们的投影：
/// 1. **余额只能被流水改动** —— 想改余额只能「平账」，而平账会自动补一条
///    system_adjustment 流水。这里没有「直接改余额」的入口。
/// 2. **有历史的账户不能删** —— 只允许停用。删掉会让历史流水失去归属。
/// 3. **停用不是删除** —— 停用账户仍在列表里（折叠区），历史还在，只是
///    不再出现在记账页的账户选择器里。
class AccountListScreen extends ConsumerWidget {
  const AccountListScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
          builder: (BuildContext _) => const AccountListScreen()),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<AccountModel>> async =
        ref.watch(accountListNotifierProvider);

    return Scaffold(
      appBar: const LedgerAppBar(title: '资产账户', subtitle: '余额各自独立，信用卡只算可用额度'),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('account-add'),
        tooltip: '新建账户',
        onPressed: () => EditAccountDialog.show(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('新建账户'),
      ),
      body: async.when(
        loading: () => const Center(
          key: ValueKey<String>('account-list-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => Center(
          key: const ValueKey<String>('account-list-error'),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              '账户读取失败：$error',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.error,
                  ),
            ),
          ),
        ),
        data: (List<AccountModel> all) {
          final List<AccountModel> active =
              all.where((AccountModel a) => a.isActive).toList(growable: false);
          final List<AccountModel> archived = all
              .where((AccountModel a) => !a.isActive)
              .toList(growable: false);
          // 净值口径统一走 NetWorth：资产减去负债/信用。
          // 旧版本把负数余额直接加进「总资产」，于是一张刷爆的信用卡会
          // 把总资产拉低成负数，而用户以为「我欠的钱不该算进资产里」——
          // 拆成三段之后两个数字都在，怎么理解交给用户。
          final NetWorth netWorth = NetWorth.fromAccounts(all);

          return ListView(
            key: const ValueKey<String>('account-list-body'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: <Widget>[
              // 净资产卡是这一页的主角，先到；账户卡按顺序各晚 18ms 跟上。
              EntryFade(
                index: 0,
                child: _NetWorthCard(
                    netWorth: netWorth, activeCount: active.length),
              ),
              const SizedBox(height: 16),
              if (active.isEmpty)
                const EmptyStateWidget(
                  key: ValueKey<String>('account-empty'),
                  icon: Icons.account_balance_wallet_outlined,
                  title: '还没有启用的账户',
                  hint: '新建一个，流水都归到账户上。',
                  compact: true,
                )
              else
                ...active.indexed.map(
                  ((int, AccountModel) entry) => EntryFade(
                    index: entry.$1 + 1,
                    child: _AccountCard(
                      account: entry.$2,
                      onReconcile: () => ReconcileBalanceDialog.show(context,
                          account: entry.$2),
                      onEdit: () =>
                          EditAccountDialog.show(context, account: entry.$2),
                      onToggleActive: () =>
                          _setActive(context, ref, entry.$2, false),
                      onDelete: () => _delete(context, ref, entry.$2),
                    ),
                  ),
                ),
              if (archived.isNotEmpty) ...<Widget>[
                const SizedBox(height: 20),
                Padding(
                  padding: const EdgeInsets.only(left: 4, bottom: 8),
                  child: Text(
                    '已停用（${archived.length}）',
                    key: const ValueKey<String>('account-archived-header'),
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                  ),
                ),
                ...archived.indexed.map(
                  ((int, AccountModel) entry) => EntryFade(
                    index: active.length + entry.$1 + 1,
                    child: _AccountCard(
                      account: entry.$2,
                      onReconcile: () => ReconcileBalanceDialog.show(context,
                          account: entry.$2),
                      onEdit: () =>
                          EditAccountDialog.show(context, account: entry.$2),
                      onToggleActive: () =>
                          _setActive(context, ref, entry.$2, true),
                      onDelete: () => _delete(context, ref, entry.$2),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Future<void> _setActive(
    BuildContext context,
    WidgetRef ref,
    AccountModel account,
    bool active,
  ) async {
    try {
      await ref
          .read(accountListNotifierProvider.notifier)
          .setActive(account.id, active);
      if (!context.mounted) return;
      AppToast.info(
          context, active ? '已启用 ${account.name}' : '已停用 ${account.name}');
    } catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, '操作失败：$error');
    }
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    AccountModel account,
  ) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        key: const ValueKey<String>('account-delete-dialog'),
        title: Text('删除「${account.name}」？'),
        content: const Text('只有从未记过账的账户才能删除。有历史流水的账户请改用「停用」。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('account-delete-cancel'),
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('account-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    // 确认删除是一次破坏性动作：给一次更重的震动，让手指知道「这个不可撤销」。
    FeedbackHelper.warning();

    try {
      await ref
          .read(accountListNotifierProvider.notifier)
          .deleteAccount(account.id);
      if (!context.mounted) return;
      AppToast.success(context, '已删除 ${account.name}');
    } on StateError catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, error.message);
    } catch (error) {
      if (!context.mounted) return;
      AppToast.error(context, '删除失败：$error');
    }
  }
}

/// 顶部净值卡片（指令 22 三①）：资产 / 负债信用 / 净资产三段。
///
/// 【为什么不只给一个「总资产」】旧版本把所有余额加在一起，
/// 一张刷了 8000 的信用卡会把「总资产」直接拉低 8000 —— 数字没错，
/// 但它回答的不是用户心里的问题。拆成三段后：
/// 「我有多少」（资产）、「我欠多少」（负债）、「净剩多少」（净资产），
/// 三个问题各有各的答案，谁也不替谁解释。
///
/// 【停用账户去哪了】停用账户不进净资产，但单独一行写出来：
/// 它们的历史流水还在统计里，只是不再参与「我现在有多少钱」。
class _NetWorthCard extends StatelessWidget {
  const _NetWorthCard({required this.netWorth, required this.activeCount});

  final NetWorth netWorth;
  final int activeCount;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    final int total = netWorth.totalCents;

    return Container(
      key: const ValueKey<String>('account-total-card'),
      padding: AppTheme.cardPadding,
      // 账户页最重的一块，和首页摘要卡同一处理：深色下带顶部内高光。
      decoration: AppTheme.panelDecoration(scheme, topSheen: true),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '净资产（' + activeCount.toString() + ' 个启用账户）',
            style:
                typography.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 6),
          MoneyText(
            total,
            textKey: const ValueKey<String>('account-total-value'),
            tone: MoneyTone.auto,
            style: typography.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: <Widget>[
              Expanded(
                child: _WorthCell(
                  label: '资产',
                  cents: netWorth.assetCents,
                  keyName: 'account-asset-value',
                ),
              ),
              Container(
                width: 1,
                height: 30,
                color: scheme.outlineVariant.withValues(alpha: 0.5),
              ),
              Expanded(
                child: _WorthCell(
                  label: '负债 / 信用',
                  cents: netWorth.liabilityCents,
                  keyName: 'account-liability-value',
                  negativeTone: true,
                ),
              ),
            ],
          ),
          if (netWorth.archivedCents != 0) ...<Widget>[
            const SizedBox(height: 10),
            Row(
              key: const ValueKey<String>('account-archived-note'),
              children: <Widget>[
                Text(
                  '另有停用账户 ',
                  style: typography.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                MoneyText(
                  netWorth.archivedCents,
                  fitted: false,
                  style: typography.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                Text(
                  '（不计入净资产）',
                  style: typography.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _WorthCell extends StatelessWidget {
  const _WorthCell({
    required this.label,
    required this.cents,
    required this.keyName,
    this.negativeTone = false,
  });

  final String label;
  final int cents;
  final String keyName;

  /// 负债一栏用暖色强调「这是欠的钱」，即便余额是正数。
  final bool negativeTone;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style:
              typography.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 2),
        MoneyText(
          cents,
          textKey: ValueKey<String>(keyName),
          // 负债那一栏即便余额为正也染红：它表示「这是欠的钱」，
          // 不是「这是一笔资产」。
          color: negativeTone && cents != 0 ? scheme.error : null,
          style: typography.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// 账户卡上的账单周期文案，如「5 号出账 · 20 号还款」。
///
/// 抽成顶层函数而不是塞进 build：同一个串在卡片和测试里都要用到，
/// 分头拼一次就会出现「5 号出账」和「每月 5 号出账」两种写法。
String _billingCycleText(AccountModel account) {
  final List<String> parts = <String>[
    if (account.billDay > 0) '${account.billDay} 号出账',
    if (account.dueDay > 0) '${account.dueDay} 号还款',
  ];
  // 还款日在 7 天内才追一句倒计时：天天挂着「还有 27 天」等于没有信息，
  // 而「还有 2 天」是真的会让人去还钱的那句话。
  final int? days = BillingCycle.daysUntilDue(account);
  if (days != null && days <= 7) {
    parts.add(days == 0 ? '今天还款' : '还有 $days 天');
  }
  return parts.join(' · ');
}

/// 单个账户卡片：图标 + 名称 + 余额 + 三个动作。
class _AccountCard extends StatelessWidget {
  const _AccountCard({
    required this.account,
    required this.onReconcile,
    required this.onEdit,
    required this.onToggleActive,
    required this.onDelete,
  });

  final AccountModel account;
  final VoidCallback onReconcile;
  final VoidCallback onEdit;
  final VoidCallback onToggleActive;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool inactive = !account.isActive;

    return Container(
      key: ValueKey<String>('account-card-${account.id}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
      // 同首页摘要卡：分层交给主题（深色 = 色阶，浅色 = 白面 + hairline）。
      // 原来 surface 底色 + outlineVariant 描边，和页面底几乎同色，
      // 四张账户卡看起来像四个输入框。
      decoration: AppTheme.panelDecoration(scheme, radius: 14),
      child: Column(
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                child: LedgerIcon(account.icon, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Row(
                      children: <Widget>[
                        Flexible(
                          child: Text(
                            account.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context)
                                .textTheme
                                .titleSmall
                                ?.copyWith(
                                  color:
                                      inactive ? scheme.onSurfaceVariant : null,
                                ),
                          ),
                        ),
                        if (inactive) ...<Widget>[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: scheme.surfaceContainerHighest,
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusSmall),
                            ),
                            child: Text(
                              '已停用',
                              style: Theme.of(context)
                                  .textTheme
                                  .labelSmall
                                  ?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 2),
                    MoneyText(
                      account.balanceCents,
                      textKey:
                          ValueKey<String>('account-balance-${account.id}'),
                      tone: MoneyTone.auto,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                    // 【子类型与可用额度（V9 三）】只给信用卡多一行：
                    // 别的账户「类型」是常识（现金就是现金），写上只是噪音；
                    // 信用卡的「还能刷多少」才是用户真正想知道的那个数。
                    if (account.hasCreditLimit) ...<Widget>[
                      const SizedBox(height: 3),
                      Text(
                        '额度 ' +
                            Money.formatCents(account.creditLimitCents) +
                            ' · 可用 ' +
                            Money.formatCents(
                                account.availableCreditCents ?? 0),
                        key: ValueKey<String>('account-credit-${account.id}'),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                    // 【账单周期（V22 L9）】和上面那行额度同一档字号：
                    // 它们都是「这张卡怎么用」的说明，不是钱本身。
                    // 只写了其中一天时不补齐另一天 —— 用户设了出账日却没设
                    // 还款日，是真的还没想好，替他猜一个 20 天后是编数据。
                    if (account.hasBillingCycle) ...<Widget>[
                      const SizedBox(height: 2),
                      Text(
                        _billingCycleText(account),
                        key: ValueKey<String>('account-cycle-${account.id}'),
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              TextButton.icon(
                key: ValueKey<String>('account-reconcile-${account.id}'),
                onPressed: onReconcile,
                icon: const Icon(Icons.balance_rounded, size: 18),
                label: const Text('平账'),
              ),
              TextButton.icon(
                key: ValueKey<String>('account-edit-${account.id}'),
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 18),
                label: const Text('编辑'),
              ),
              PopupMenuButton<String>(
                key: ValueKey<String>('account-more-${account.id}'),
                tooltip: '更多',
                onSelected: (String value) {
                  if (value == 'toggle') onToggleActive();
                  if (value == 'delete') onDelete();
                },
                itemBuilder: (BuildContext _) => <PopupMenuEntry<String>>[
                  PopupMenuItem<String>(
                    value: 'toggle',
                    child: Text(account.isActive ? '停用账户' : '重新启用'),
                  ),
                  const PopupMenuItem<String>(
                    value: 'delete',
                    child: Text('删除账户'),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

// 旧的纯文字空态已被 EmptyStateWidget 取代（指令 16）。
