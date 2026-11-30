import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../dashboard/presentation/providers/dashboard_providers.dart';
import '../../../dashboard/presentation/widgets/transaction_tile.dart';
import '../../data/models/category_model.dart';
import '../../data/models/transaction_model.dart';
import '../../domain/transaction_grouper.dart';
import '../providers/transaction_providers.dart';
import '../screens/add_transaction_screen.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/sheen_sweep.dart';

/// 流水明细列表（指令 09）。
///
/// 三个行为契约：
/// 1. **按本地自然日分组**，每组一个日期头（今天/昨天/M月d日 周x + 当日净额）；
/// 2. **左滑删除**，必须过一次确认框 —— 记账 App 的删除是不可撤销的，
///    误滑一下就少一笔账，比多一次点击贵得多；
/// 3. **点击进编辑**，复用 [AddTransactionScreen] 的编辑模式。
///
/// 列表数据源是 `transactionListNotifierProvider`（跟随当前视角），
/// 分类名与账户名走 dashboard 的两个 map provider —— 那两个已经是
/// 「id → 模型」的现成索引，没必要在这里再查一次库。
class TransactionListView extends ConsumerWidget {
  const TransactionListView({
    super.key,
    this.transactions,
    this.emptyTitle,
    this.emptyHint,
    this.emptyActionLabel,
    this.emptyActionIcon,
    this.onEmptyAction,
    this.padding = const EdgeInsets.only(bottom: 96),
    this.batchMode = false,
    this.selectedIds = const <String>{},
    this.onToggleSelected,
  });

  /// 外部数据源（指令 10 的项目详情页用）。
  ///
  /// 传 null 时跟随全局视角（[transactionListNotifierProvider]）—— 首页明细页走这条；
  /// 传了就用它自己渲染，页面负责加载/错误态。
  ///
  /// 之所以做成「可选外部数据」而不是再写一个列表组件：分组、左滑删除、
  /// 点击编辑这三套行为都要一模一样，复制一份迟早会分叉。
  final List<TransactionModel>? transactions;

  /// 空态文案。项目详情页的「还没有流水」和全盘明细页的「这个视角还没有流水」
  /// 是两种语气，硬编码一句会让其中一处别扭。
  final String? emptyTitle;
  final String? emptyHint;

  /// 空态里的出口按钮。
  ///
  /// 【为什么空态要有按钮（B4）】筛选后没结果时，原先只写一句「换个条件」，
  /// 用户得自己回到上面逐个把胶囊点掉 —— 越筛越窄是常见路径，出口不该靠猜。
  /// 只给「清掉筛选」这一种动作：空态里能做的决定本来就只有一个。
  final String? emptyActionLabel;
  final IconData? emptyActionIcon;
  final VoidCallback? onEmptyAction;

  /// 列表底部内边距。页面有 FAB 时留 96，没 FAB 时可以调小。
  final EdgeInsetsGeometry padding;

  /// 批量模式（指令 22 二②）。
  ///
  /// 批量模式下：点击不再进编辑，而是勾选/取消；左滑删除关闭 ——
  /// 两种删除手势同时存在时，用户滑一下就删掉一笔，而他以为自己在多选。
  final bool batchMode;

  /// 已勾选的流水 id。
  final Set<String> selectedIds;

  /// 勾选状态变化。批量模式为 true 时必传。
  final ValueChanged<String>? onToggleSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final Map<String, CategoryModel> categories =
        ref.watch(categoryMapProvider);
    final Map<String, String> accountNames = ref.watch(accountNameMapProvider);
    final Set<String> archivedCategories =
        ref.watch(archivedCategoryIdsProvider);
    final Set<String> archivedAccounts = ref.watch(archivedAccountIdsProvider);
    // 【V26 / V-5 新落笔】刚记下那一笔在列表里扫一道光，1.2s 后自动消失。
    // 只读一个 id：读整个列表去比较时间会让每笔流水每帧都重算。
    final String? justAdded = ref.watch(recentlyAddedTransactionProvider);

    final _ArchiveMarks marks = _ArchiveMarks(
      categories: archivedCategories,
      accounts: archivedAccounts,
    );

    final List<TransactionModel>? injected = transactions;
    if (injected != null) {
      return _buildList(
        context,
        ref,
        injected,
        categories,
        accountNames,
        marks,
        justAdded,
      );
    }

    final AsyncValue<List<TransactionModel>> async =
        ref.watch(transactionListNotifierProvider);

    return async.when(
      loading: () => const Center(
        key: ValueKey<String>('txlist-loading'),
        child: CircularProgressIndicator(),
      ),
      error: (Object error, StackTrace _) => _ErrorState(error: error),
      data: (List<TransactionModel> rows) => _buildList(
        context,
        ref,
        rows,
        categories,
        accountNames,
        marks,
        justAdded,
      ),
    );
  }

  Widget _buildList(
    BuildContext context,
    WidgetRef ref,
    List<TransactionModel> rows,
    Map<String, CategoryModel> categories,
    Map<String, String> accountNames,
    _ArchiveMarks marks,
    String? justAdded,
  ) {
    if (rows.isEmpty) {
      return _EmptyState(
        title: emptyTitle,
        hint: emptyHint,
        actionLabel: emptyActionLabel,
        actionIcon: emptyActionIcon,
        onAction: onEmptyAction,
      );
    }

    // 摊平成「日期头 + 若干行」的一维列表：ListView.builder 只认 index，
    // 用嵌套 Column 会一次性构建全部子项，几百笔流水就卡。
    final List<Object> flat = <Object>[];
    for (final TransactionDayGroup group in groupTransactionsByDay(rows)) {
      flat.add(group);
      flat.addAll(group.transactions);
    }

    return ListView.builder(
      key: const ValueKey<String>('txlist-body'),
      padding: padding,
      itemCount: flat.length,
      itemBuilder: (BuildContext context, int index) {
        final Object item = flat[index];
        if (item is TransactionDayGroup) {
          return EntryFade(index: index, child: _DayHeader(group: item));
        }
        final TransactionModel tx = item as TransactionModel;
        if (batchMode) {
          return EntryFade(
            index: index,
            child: _SelectableRow(
              transaction: tx,
              category:
                  tx.categoryId == null ? null : categories[tx.categoryId],
              accountName: accountNames[tx.accountId],
              selected: selectedIds.contains(tx.id),
              categoryArchived: marks.isCategoryArchived(tx),
              accountArchived: marks.isAccountArchived(tx),
              onTap: () => onToggleSelected?.call(tx.id),
            ),
          );
        }
        // 删除后不需要在这里手动刷新外部数据源：
        // TransactionListNotifier.deleteTransaction 里 bump 了 ledgerRevisionProvider，
        // 项目详情页的 projectTransactionsProvider 正好 watch 它，会自己重查。
        // 【内缩分隔（V13）】行与行之间一条 0.5px 的线，从图标栏之后起
        // （16 padding + 40 圆饼 + 12 gap = 68），这样一列读起来像一个整体，
        // 而不是一堆各自带边框的盒子。日期头之后的第一行不加 —— 那上面
        // 刚有一条日期线，两条挤在一起会变成粗线。
        final bool firstOfDay =
            index > 0 && flat[index - 1] is TransactionDayGroup;
        final Widget row = Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (!firstOfDay)
              Padding(
                padding: const EdgeInsets.only(left: 68),
                child: Container(
                  height: 0.5,
                  color: Theme.of(context)
                      .colorScheme
                      .outlineVariant
                      .withValues(alpha: 0.35),
                ),
              ),
            _DismissibleRow(
              transaction: tx,
              category:
                  tx.categoryId == null ? null : categories[tx.categoryId],
              accountName: accountNames[tx.accountId],
              categoryArchived: marks.isCategoryArchived(tx),
              accountArchived: marks.isAccountArchived(tx),
            ),
          ],
        );

        // 【V26 / V-5 新落笔】刚落下的那一笔扫一道白光（600ms，一次性）。
        // 记账页 pop 回来时列表已经重建，用户面对的是「多了几行、不知道
        // 哪行是新的」；日期头会带上当日净额，但改不了「哪一笔」这个问题。
        //
        // 只包刚加的那一行（id 相等才包），而且 justAdded 1.2s 后自动清空，
        // 所以这棵树里最多同时存在一个 SheenSweep，不会变成整屏流萤。
        return EntryFade(
          index: index,
          child: tx.id == justAdded
              ? SheenSweep(
                  key: ValueKey<String>('tx-row-sheen-${tx.id}'),
                  alpha: 0.12,
                  widthFactor: 0.4,
                  duration: AppTheme.motionWash,
                  child: row,
                )
              : row,
        );
      },
    );
  }
}

/// 可左滑删除的一行。
class _DismissibleRow extends ConsumerWidget {
  const _DismissibleRow({
    required this.transaction,
    required this.category,
    required this.accountName,
    required this.categoryArchived,
    required this.accountArchived,
  });

  final TransactionModel transaction;
  final CategoryModel? category;
  final String? accountName;
  final bool categoryArchived;
  final bool accountArchived;

  Future<bool?> _confirmAndDelete(BuildContext context, WidgetRef ref) async {
    final String label =
        category?.name ?? (transaction.isTransfer ? '转账' : '未分类');
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        key: const ValueKey<String>('tx-delete-dialog'),
        title: const Text('删除这笔流水？'),
        content: Text(
          '$label ￥${transaction.amountText}，删除后账户余额会一并回滚。',
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('tx-delete-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('tx-delete-ok'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );

    if (confirmed != true || !context.mounted) return false;

    // 先把容器与 messenger 抓住（B2）。
    //
    // 删除成功后 provider 会 invalidateSelf，这一行立刻被重建摘掉，
    // 那时 `ref` 已经随 Widget 一起 dispose；而撤销按钮是几秒后才点的，
    // 回调里再碰 ref 就是「用了已销毁的 ref」。ProviderContainer 跟着
    // ProviderScope 活，不跟着行活 —— 从它里面取 notifier 才安全。
    final ProviderContainer container =
        ProviderScope.containerOf(context, listen: false);
    final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
    final TransactionModel deleted = transaction;

    try {
      await ref
          .read(transactionListNotifierProvider.notifier)
          .deleteTransaction(transaction.id);
      if (!context.mounted) return false;

      // 5 秒内可撤销（AppToast.actionDuration）。撤销就是把这笔原样写回去：
      // 原 id、原金额、原账户，DAO 的 insertTransaction 在同一个事务里
      // 重新应用它对余额的影响，等价于一次精确冲正 —— 不需要另算差值，
      // 也不会出现「余额回来了但账目版本没 bump」的中间态。
      AppToast.success(
        context,
        '已删除「$label」',
        actionLabel: '撤销',
        onAction: () {
          Future<void> undo() async {
            try {
              await container
                  .read(transactionListNotifierProvider.notifier)
                  .addTransaction(deleted);
            } catch (error) {
              messenger.showSnackBar(
                SnackBar(content: Text('撤销失败：$error')),
              );
            }
          }

          undo();
        },
      );
    } catch (error) {
      if (context.mounted) {
        AppToast.error(context, '删除失败：$error');
      }
    }

    // 关键：**返回 false**，不让 Dismissible 自己完成移除动画。
    //
    // 行是否消失由 provider 刷新决定。如果这里返回 true，Dismissible 会认为
    // 自己已经把它从树上摘掉，而下一帧 provider 还没重查完、旧行仍在列表里，
    // Flutter 就会抛「A dismissed Dismissible widget is still part of the tree」。
    // 返回 false 让行滑回去，紧接着列表重建把它替换掉 —— 视觉上同样是「划走就没了」。
    return false;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Dismissible(
      key: ValueKey<String>('tx-dismiss-${transaction.id}'),
      direction: DismissDirection.endToStart,
      confirmDismiss: (DismissDirection _) => _confirmAndDelete(context, ref),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        color: scheme.error,
        child: Icon(Icons.delete_outline_rounded, color: scheme.onError),
      ),
      child: TransactionTile(
        transaction: transaction,
        category: category,
        accountName: accountName,
        categoryArchived: categoryArchived,
        accountArchived: accountArchived,
        onTap: () => AddTransactionScreen.push(
          context,
          initialTransaction: transaction,
        ),
      ),
    );
  }
}

/// 批量模式下的可选行：整行点击切换勾选，左侧一个圆圈指示状态。
///
/// 不用 Checkbox 单独接收点击：那样用户必须精准点到 24px 的小方块，
/// 而多选场景下手指是在连续快速点击的，点空一次就要重来。
class _SelectableRow extends StatelessWidget {
  const _SelectableRow({
    required this.transaction,
    required this.category,
    required this.accountName,
    required this.selected,
    required this.categoryArchived,
    required this.accountArchived,
    required this.onTap,
  });

  final TransactionModel transaction;
  final CategoryModel? category;
  final String? accountName;
  final bool selected;
  final bool categoryArchived;
  final bool accountArchived;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: ValueKey<String>('tx-select-' + transaction.id),
      onTap: onTap,
      child: Container(
        color: selected ? scheme.primary.withValues(alpha: 0.10) : null,
        child: Row(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.only(left: 12, right: 2),
              child: Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 20,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
            Expanded(
              child: TransactionTile(
                transaction: transaction,
                category: category,
                accountName: accountName,
                categoryArchived: categoryArchived,
                accountArchived: accountArchived,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 两套「已归档」id 集合，一起往下传。
///
/// 装成一个值对象而不是两个 bool 参数一路加：列表、行、批量行三层都要用，
/// 参数一路加下去迟早有人漏传一个，漏传的表现是「归档标记时有时无」。
class _ArchiveMarks {
  const _ArchiveMarks({required this.categories, required this.accounts});

  final Set<String> categories;
  final Set<String> accounts;

  bool isCategoryArchived(TransactionModel tx) {
    final String? id = tx.categoryId;
    return id != null && categories.contains(id);
  }

  bool isAccountArchived(TransactionModel tx) =>
      accounts.contains(tx.accountId);
}

/// 日期头：今天/昨天/M月d日 周x + 当日净额。
class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.group});

  final TransactionDayGroup group;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // 【V20 今天加重】今天这一组是「正在发生的这一天」，比任何历史日期
    // 都更该被一眼认出来。
    final bool isToday =
        group.dayStartMs == dayStartOf(DateTime.now().millisecondsSinceEpoch);
    final int net = group.netCents;

    // 只记了转账的一天净额为 0，写「±0.00」会让人以为记错了账，直接留空。
    //
    // 【V27 / B3】当日只有一笔时也不写净额。那一天只有一行，
    // 日期头右边写「−35.00」、下面那一行写「−￥35.00」，是同一个数
    // 在同一屏写了两遍，还一处带币符一处不带 —— 读者的第一反应是
    // 「这两个数有什么关系」。净额只在需要求和的那些天才出现。
    final bool showNet = !group.transferOnly && group.count > 1;

    // 【V13 去染色】以前整条日期头是一块 insetFill 色块，一屏五个日期
    // 就是五条横杠，列表被切成五块，读起来像五个独立卡片。现在底色去掉，
    // 只留一条 0.5px 的线 —— 整列是连续的，日期只是「一行更淡的字」。
    return Container(
      key: ValueKey<String>('tx-day-header-${group.dayStartMs}'),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            // 今天那条线跟着主色走，但只给 0.45 透明度：它是一条分隔线，
            // 不该比日期文字更抢眼。
            color: isToday
                ? scheme.primary.withValues(alpha: 0.45)
                : scheme.outlineVariant.withValues(alpha: 0.5),
            width: 0.5,
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Row(
        children: <Widget>[
          // 【V20 今天加重】只加三处：左侧一条主色竖条、日期文字提亮加粗、
          // 净额字重提一档。不加整块底色 —— V13 已经证明过，一屏五条色块
          // 会把列表切成五张卡片，而日期只是「一行更淡的字」。
          if (isToday)
            Container(
              key: const ValueKey<String>('tx-day-today-dot'),
              width: 3,
              height: 13,
              margin: const EdgeInsets.only(right: 7),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          // 左侧两段（日期 + 笔数）整体让位，右侧净额可以很长
          // （12 位金额），窄屏上「今天 · 周五」加「1,234 笔」加
          // 「+99,999,999.99」三个都硬排必然溢出。
          Flexible(
            child: Text(
              dayGroupLabel(group.dayStartMs),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              // 日期是索引不是内容：不加粗，靠「小 + 淡」退到后面。
              // 今天例外 —— 它要能一眼分出来，所以提亮 + w600 一档。
              style: theme.textTheme.labelMedium?.copyWith(
                color: isToday ? scheme.onSurface : scheme.onSurfaceVariant,
                fontWeight: isToday ? FontWeight.w600 : null,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${group.count} 笔',
            maxLines: 1,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
          const SizedBox(width: 8),
          const Spacer(),
          if (showNet)
            Flexible(
              child: MoneyText(
                net,
                textKey: ValueKey<String>('tx-day-net-${group.dayStartMs}'),
                textAlign: TextAlign.right,
                sign: MoneySign.always,
                // 【V27 / B3】币符跟着行内金额走。这里原本是 symbol: false，
                // 于是同一天的分组头和明细行一个是「−35.00」一个是
                // 「−￥35.00」，单位只写在其中一处。
                symbol: true,
                // 一天净额为正染绿、为负留灰：正数是「今天进账了」，
                // 负数已经是常态，再染一片红只会让列表看着像在报警。
                color: net > 0
                    ? AppTheme.incomeColor(theme.brightness)
                    : (isToday ? scheme.onSurface : scheme.onSurfaceVariant),
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: isToday ? FontWeight.w600 : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    this.title,
    this.hint,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
  });

  final String? title;
  final String? hint;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    // 明细页的空态默认不给按钮：右下角已经有 FAB，再放一个会打架。
    // 只有调用方明确传了动作（筛选为空时的「清掉筛选」）才出按钮。
    return EmptyStateWidget(
      key: const ValueKey<String>('txlist-empty'),
      icon: Icons.receipt_long_outlined,
      title: title ?? '这个视角还没有流水',
      hint: hint ?? '记一笔，这里按天排好。',
      actionLabel: actionLabel,
      actionIcon: actionIcon,
      onAction: onAction,
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Center(
      key: const ValueKey<String>('txlist-error'),
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '流水读取失败：$error',
          textAlign: TextAlign.center,
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: scheme.error),
        ),
      ),
    );
  }
}
