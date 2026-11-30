/// 「聊聊」的预算水位卡（V31 二期）。
///
/// 【为什么叫「水位」而不是「进度」】进度条回答「花了多少比例」，水位回答
/// 「还剩多深的水」。同一组数字，后者才让人立刻知道「今天还能花多少」。
/// 所以这张卡的主数字是「剩余日均」，不是「已用百分比」—— 百分比是结论，
/// 日均是行动。
///
/// 【超支时不画日均】剩余额度为负时 `dailyAllowanceCents` 是 null，这时候
/// 给一个「每天还能花 -23 元」是荒谬的。改成直说超了多少，并把这句话
/// 放在最容易看到的位置。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/ledger_progress_bar.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/models/insight_card_data.dart';
import 'ai_card_header.dart';

class BudgetPaceCard extends StatelessWidget {
  const BudgetPaceCard({
    super.key,
    required this.messageId,
    required this.data,
    this.onOpenBudget,
  });

  final String messageId;
  final BudgetPaceData data;
  final VoidCallback? onOpenBudget;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int usedPercent = data.usedPercent;
    final bool over = data.isOverBudget;
    final bool? tighter = data.isPaceTighter;
    // 超预算用 error，快用完（≥80%）用主色提示，其余用收入绿。
    final Color barColor = over
        ? scheme.error
        : (usedPercent >= 80
            ? scheme.primary
            : AppTheme.incomeColor(theme.brightness));

    return Container(
      key: ValueKey<String>('assistant-budget-card-' + messageId),
      decoration: AppTheme.panelDecoration(scheme),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AiCardHeader(
            icon: Icons.speed_rounded,
            title: data.monthLabel + '的预算',
            trailing: Text(
              usedPercent.toString() + '%',
              key: const ValueKey<String>('assistant-budget-percent'),
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w700,
                color: barColor,
                fontFeatures: const <FontFeature>[
                  FontFeature.tabularFigures(),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          LedgerProgressBar(
            value: (usedPercent.clamp(0, 100)) / 100,
            color: barColor,
            height: LedgerProgressBar.thick,
            barKey: ValueKey<String>('assistant-budget-bar-' + messageId),
          ),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              Text(
                '已花 ',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              MoneyText(
                data.spentCents,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: scheme.onSurface,
                ),
              ),
              Text(
                ' / ',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              MoneyText(
                data.budgetCents,
                style: TextStyle(
                  fontSize: 12,
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const Spacer(),
              Text(
                '还剩 ' + data.remainingDays.toString() + ' 天',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontSize: 11,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (over)
            _Banner(
              key: const ValueKey<String>('assistant-budget-over'),
              icon: Icons.error_outline_rounded,
              color: scheme.error,
              text: '已经超了 ',
              cents: -data.remainingCents,
            )
          else if (data.dailyAllowanceCents != null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      '往后每天还能花',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    MoneyText(
                      data.dailyAllowanceCents!,
                      key: const ValueKey<String>('assistant-budget-daily'),
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: barColor,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      '现在每天花',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 2),
                    MoneyText(
                      data.currentPaceCents,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          if (tighter != null) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              tighter ? '照现在的节奏走下去，会在月底前超出去 —— 后面几天收一点。' : '照现在的节奏走下去，月底还能剩一点。',
              key: const ValueKey<String>('assistant-budget-verdict'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.35,
              ),
            ),
          ],
          if (onOpenBudget != null) ...<Widget>[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey<String>('assistant-budget-open'),
                onPressed: onOpenBudget,
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                child: const Text('去预算页调整'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Banner extends StatelessWidget {
  const _Banner({
    super.key,
    required this.icon,
    required this.color,
    required this.text,
    required this.cents,
  });

  final IconData icon;
  final Color color;
  final String text;
  final int cents;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Row(
      children: <Widget>[
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 6),
        Text(
          text,
          style: theme.textTheme.bodySmall?.copyWith(color: color),
        ),
        MoneyText(
          cents,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w700,
            color: color,
          ),
        ),
      ],
    );
  }
}
