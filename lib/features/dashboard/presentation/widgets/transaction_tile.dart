import 'package:flutter/material.dart';

import '../../../../shared/utils/category_tint.dart';
import '../../../../shared/widgets/ledger_icons.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../../../app/config/app_theme.dart';

/// 首页流水列表里的一行。
///
/// 金额符号由 signedAmountCents 决定：收入 +、支出 −、转账不显示符号
/// （转账不是收支，标 +/- 会让人误以为当月多赚/多花了一笔）。
class TransactionTile extends StatelessWidget {
  const TransactionTile({
    super.key,
    required this.transaction,
    this.category,
    this.accountName,
    this.onTap,
    this.categoryArchived = false,
    this.accountArchived = false,
  });

  final TransactionModel transaction;
  final CategoryModel? category;
  final String? accountName;
  final VoidCallback? onTap;

  /// 这笔账挂的分类已被归档（指令 22 三①）。
  ///
  /// 归档不影响历史：这一笔仍是真实的支出，只是这个分类不再出现在
  /// 新记账的下拉里。行上补一个小标记，避免用户以为分类丢了。
  final bool categoryArchived;

  /// 这笔账用的账户已停用。语义同上，停用只影响「新记账能不能选它」。
  final bool accountArchived;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;

    final bool isTransfer = transaction.isTransfer;
    final bool isIncome = transaction.type == TransactionType.income;

    final String title = isTransfer ? '转账' : (category?.name ?? '未分类');
    final String subtitle = _subtitle(isTransfer);
    // 转账不是收支，既不带 +/- 也不染绿染红 —— 染色会让人误以为
    // 当月多赚/多花了一笔。它只用「比正文淡一档」退到后面。
    final MoneyTone amountTone = isTransfer
        ? MoneyTone.neutral
        : (isIncome ? MoneyTone.income : MoneyTone.expense);

    // 按下时整行轻缩 1.5%（见 PressableScale）：InkWell 的 splash 松手后
    // 还在扩散，一天点十几次就成了噪声，换成更安静的按压反馈。
    return PressableScale(
      scale: AppTheme.pressScaleCard,
      child: InkWell(
        key: ValueKey<String>('tx-tile-${transaction.id}'),
        onTap: onTap,
        child: Padding(
          padding: AppTheme.rowPadding,
          child: Row(
            children: <Widget>[
              // 【分类色身份（C2）】颜色按图标键算，同一分类在任何页面
              // 都是同一个色 —— 一屏流水从一排灰点变成能扫的颜色。
              // 未分类仍是中性灰：它不该有「身份」。
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: CategoryTint.background(context, _tintKey),
                  shape: BoxShape.circle,
                ),
                alignment: Alignment.center,
                // 40 的圆饼里放 20 的图标，四周留白太多、图标显得虚；
                // 22 是这套圆饼的视觉重心（分类格子里用的是 iconLg 24）。
                child: LedgerIcon(
                  _tintKey,
                  size: 22,
                  color: CategoryTint.foreground(context, _tintKey),
                ),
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
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: typography.bodyMedium,
                          ),
                        ),
                        // 归档标记跟在标题后面而不是另起一行：
                        // 它只是「这个名字暂时不参与新记账」，不该占据
                        // 和备注同级的视觉权重。
                        if (categoryArchived) ...<Widget>[
                          const SizedBox(width: 6),
                          const _ArchivedTag(
                            tagKey: 'tx-category-archived',
                          ),
                        ],
                      ],
                    ),
                    if (subtitle.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 2),
                      Row(
                        children: <Widget>[
                          Flexible(
                            child: Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: typography.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (accountArchived) ...<Widget>[
                            const SizedBox(width: 6),
                            const _ArchivedTag(tagKey: 'tx-account-archived'),
                          ],
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // 金额最多 12 位（￥99,999,999.99）。左侧 Expanded 已经让位，
              // 但窄屏下两块还是可能打架，所以金额自己也给一个上限：
              // 先按自然宽度排，挤不下就整块等比缩小，绝不断行也不溢出。
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 132),
                child: MoneyText(
                  // 支出在库里存的是正数（金额本身不带符号，方向由 type 表达），
                  // 所以这里按类型取负号，而不是让 MoneyText 看数字正负 ——
                  // 否则一笔 35 元的支出会画成「+￥35.00 红色」，读起来像又赚了 35。
                  isIncome ? transaction.amountCents : -transaction.amountCents,
                  textKey: ValueKey<String>('tx-amount-${transaction.id}'),
                  textAlign: TextAlign.right,
                  sign: isTransfer ? MoneySign.none : MoneySign.always,
                  tone: amountTone,
                  color: isTransfer ? scheme.onSurfaceVariant : null,
                  style: typography.bodyLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 参与取色的键：转账优先（它有专属色），其次分类图标，
  /// 都没有就是未分类（中性灰）。
  String? get _tintKey {
    if (transaction.isTransfer) return 'transfer';
    return category?.icon;
  }

  /// 副标题只有一行，谁被挤掉要先定好。
  ///
  /// 顺序是「日期 · 账户 · 备注」，整行 ellipsis 时丢的永远是最右边 ——
  /// 也就是备注。这是刻意的：日期回答「什么时候」，账户回答「从哪个
  /// 口袋出的」，备注只是补充；备注写满 40 字时把账户名挤没了，等于
  /// 让人对不上账。反过来如果备注很短，它就完整显示。
  ///
  /// 另外把备注里的换行压成空格：note 是自由输入，粘进来的一段多行
  /// 文本会在 Text 里变成一行里的连续空白，看起来像一串空格。
  String _subtitle(bool isTransfer) {
    final String date = _formatDate(transaction.date);
    final String account = accountName ?? '';
    if (isTransfer) {
      return account.isEmpty ? date : '$date · $account → 转账';
    }
    final String note =
        (transaction.note ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
    final String tail = account.isEmpty ? date : '$date · $account';
    return note.isEmpty ? tail : '$tail · $note';
  }

  static String _formatDate(int ms) {
    final DateTime dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final String mm = dt.month.toString().padLeft(2, '0');
    final String dd = dt.day.toString().padLeft(2, '0');
    return '$mm-$dd';
  }
}

/// 「已归档」小标记。
///
/// 用「槽色胶囊 + 浅色 hairline」而不是实心主色块：这是状态说明，不是徽章，
/// 实心会在深色列表里变成一格格亮点，把金额的注意力抢走。
class _ArchivedTag extends StatelessWidget {
  const _ArchivedTag({required this.tagKey});

  final String tagKey;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final TextTheme typography = Theme.of(context).textTheme;
    return Container(
      key: ValueKey<String>(tagKey),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      // 底走 insetFill、边只有浅色有：深色下 1px 灰边在 #0F1115 上会
      // 画成一个框，和「状态说明」的语气不符；浅色没这条边又浮不起来。
      decoration: AppTheme.insetDecoration(
        scheme,
        radius: AppTheme.radiusPill,
        darkAlpha: 0.5,
      ),
      child: Text(
        '已归档',
        maxLines: 1,
        style: typography.labelSmall?.copyWith(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
          height: 1.2,
        ),
      ),
    );
  }
}
