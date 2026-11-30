/// 「聊聊」的环比对比微图卡（V31 二期）。
///
/// 【为什么是两根条而不是一条涨跌线】一张卡里只有两个数时，折线图什么也
/// 表达不了 —— 两点连成线，除了「斜着」看不出第三种信息。两根并排的条
/// 让人一眼看到「这期比上期长多少」，而长度比较是人眼最擅长的判断。
///
/// 【上期无记录时不给百分比】CompareCardData.deltaPercent 在这一情形下
/// 是 null。卡片改说「上期没有记录，只比绝对金额」，绝不出「增长 999%」
/// 这种把一个新账本说成消费失控的结论。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/models/insight_card_data.dart';
import 'ai_card_header.dart';

class CompareMiniCard extends StatelessWidget {
  const CompareMiniCard({
    super.key,
    required this.messageId,
    required this.data,
  });

  final String messageId;
  final CompareCardData data;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int? percent = data.deltaPercent;
    final int maxCents = data.currentCents > data.previousCents
        ? data.currentCents
        : data.previousCents;
    final Color mainColor =
        data.isExpense ? scheme.error : AppTheme.incomeColor(theme.brightness);
    final Color downColor = AppTheme.incomeColor(theme.brightness);

    return Container(
      key: ValueKey<String>('assistant-compare-card-' + messageId),
      decoration: AppTheme.panelDecoration(scheme),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AiCardHeader(
            icon: Icons.compare_arrows_rounded,
            title: data.title,
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (percent != null)
                  Container(
                    key: const ValueKey<String>('assistant-compare-delta'),
                    padding: const EdgeInsets.fromLTRB(7, 3, 8, 3),
                    decoration: BoxDecoration(
                      color: (data.isUp ? mainColor : downColor)
                          .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(
                          data.isFlat
                              ? Icons.remove_rounded
                              : (data.isUp
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded),
                          size: 12,
                          color: data.isUp ? mainColor : downColor,
                        ),
                        const SizedBox(width: 2),
                        Text(
                          percent.toString() + '%',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: data.isUp ? mainColor : downColor,
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Text(
                    '上期无记录',
                    key: const ValueKey<String>('assistant-compare-nobase'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _Bar(
            label: data.currentLabel,
            cents: data.currentCents,
            ratio: maxCents <= 0 ? 0 : data.currentCents / maxCents,
            color: mainColor,
            emphasize: true,
          ),
          const SizedBox(height: 8),
          _Bar(
            label: data.previousLabel,
            cents: data.previousCents,
            ratio: maxCents <= 0 ? 0 : data.previousCents / maxCents,
            color: scheme.onSurfaceVariant,
            emphasize: false,
          ),
          const SizedBox(height: 10),
          Text(
            _verdict(),
            key: const ValueKey<String>('assistant-compare-verdict'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  /// 一句账面事实。
  ///
  /// 【只说数字，不说教】「你该省一点」这种话在这一页没有位置：它不知道
  /// 这个月是不是有房租、是不是刚发年终奖。能说的只有「多了多少」。
  String _verdict() {
    final String unit = data.isExpense ? '支出' : '收入';
    if (!data.hasBaseline) {
      final String amount = (data.currentCents ~/ 100).toString();
      return data.currentLabel +
          '的' +
          unit +
          '是 ' +
          amount +
          ' 元，' +
          data.previousLabel +
          '没有记账，只比金额。';
    }
    final int deltaYuan = data.deltaCents.abs() ~/ 100;
    if (data.isFlat) return '两期' + unit + '一样多。';
    return data.currentLabel +
        '比' +
        data.previousLabel +
        (data.isUp ? '多' : '少') +
        ' ' +
        deltaYuan.toString() +
        ' 元。';
  }
}

class _Bar extends StatelessWidget {
  const _Bar({
    required this.label,
    required this.cents,
    required this.ratio,
    required this.color,
    required this.emphasize,
  });

  final String label;
  final int cents;
  final double ratio;
  final Color color;
  final bool emphasize;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final double clamped = ratio.isNaN ? 0 : ratio.clamp(0.0, 1.0);
    return Row(
      children: <Widget>[
        SizedBox(
          width: 52,
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              fontSize: 11,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Stack(
              children: <Widget>[
                Container(
                  height: 10,
                  color: scheme.surfaceContainerHighest,
                ),
                FractionallySizedBox(
                  widthFactor: clamped == 0 ? 0.02 : clamped,
                  child: Container(
                    height: 10,
                    color: color.withValues(alpha: emphasize ? 0.95 : 0.55),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 78,
          child: MoneyText(
            cents,
            maxLines: 1,
            style: TextStyle(
              fontSize: emphasize ? 12 : 11,
              fontWeight: emphasize ? FontWeight.w700 : FontWeight.w500,
              color: emphasize ? scheme.onSurface : scheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
