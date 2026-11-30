/// 「聊聊」的查账结果卡（V30 一期）。
///
/// 【口径】卡上每个数字都从 QuerySummary 直接取，这里不做任何再计算。
/// 一条流水在账本里是什么样，这里就写什么样 —— 一旦这层开始「顺手取个整」
/// 或「粗略算个平均」，对话框里的数字和流水页的数字就会分家，
/// 那时用户只会相信看起来更好看的那个。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/ledger_icons.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../domain/models/assistant_message.dart';
import 'ai_card_header.dart';

class QueryResultCard extends StatelessWidget {
  const QueryResultCard({
    super.key,
    required this.messageId,
    required this.summary,
    required this.onOpenAll,
    this.onOpenRow,
  });

  final String messageId;
  final QuerySummary summary;

  /// 去流水页看全部（带上当前筛选）。
  final VoidCallback onOpenAll;

  /// 点开某一笔。
  final ValueChanged<QuerySampleRow>? onOpenRow;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool hasExpense = summary.expenseCents > 0;
    final bool hasIncome = summary.incomeCents > 0;

    return Container(
      key: ValueKey<String>('assistant-query-card-' + messageId),
      decoration: AppTheme.panelDecoration(scheme),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AiCardHeader(
              icon: Icons.search_rounded,
              title: summary.title,
              trailing: summary.rangeLabel == null
                  ? null
                  : Text(
                      summary.rangeLabel!,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                if (hasExpense) ...<Widget>[
                  MoneyText(
                    summary.expenseCents,
                    tone: MoneyTone.expense,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.2,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: Text(
                      '支出',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                if (hasExpense && hasIncome) const SizedBox(width: 14),
                if (hasIncome) ...<Widget>[
                  MoneyText(
                    summary.incomeCents,
                    tone: MoneyTone.income,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 6),
                  Padding(
                    padding: const EdgeInsets.only(bottom: 2),
                    child: Text(
                      '收入',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
                const Spacer(),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    summary.count.toString() + ' 笔',
                    key: const ValueKey<String>('assistant-query-count'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            if (summary.topCategories.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: <Widget>[
                  for (final QueryTopCategory c in summary.topCategories)
                    _CategoryPill(category: c),
                ],
              ),
            ],
            if (summary.sample.isNotEmpty) ...<Widget>[
              const SizedBox(height: 10),
              Container(
                decoration: AppTheme.insetDecoration(scheme, darkAlpha: 0.35),
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (final QuerySampleRow row in summary.sample)
                      _SampleRow(
                        row: row,
                        onTap: onOpenRow == null ? null : () => onOpenRow!(row),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: ValueKey<String>('assistant-query-open-all'),
                onPressed: onOpenAll,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('在流水里看全部'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CategoryPill extends StatelessWidget {
  const _CategoryPill({required this.category});

  final QueryTopCategory category;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 4, 9, 4),
      decoration: AppTheme.insetDecoration(
        scheme,
        radius: AppTheme.radiusPill,
        darkAlpha: 0.45,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (category.icon != null) ...<Widget>[
            LedgerIcon(category.icon, size: 13),
            const SizedBox(width: 4),
          ],
          Text(
            category.name,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              color: scheme.onSurface,
            ),
          ),
          const SizedBox(width: 5),
          MoneyText(
            category.cents,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _SampleRow extends StatelessWidget {
  const _SampleRow({required this.row, this.onTap});

  final QuerySampleRow row;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DateTime at = DateTime.fromMillisecondsSinceEpoch(row.occurredAtMs);
    final String day = at.month.toString() + '/' + at.day.toString();
    return PressableScale(
      enabled: onTap != null,
      scale: AppTheme.pressScaleCard,
      child: InkWell(
        key: ValueKey<String>('assistant-query-row-' + row.id),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 7, 10, 7),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 38,
                child: Text(
                  day,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                  ),
                ),
              ),
              Expanded(
                child: Text(
                  row.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MoneyText(
                row.cents,
                tone: row.isExpense ? MoneyTone.expense : MoneyTone.income,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
