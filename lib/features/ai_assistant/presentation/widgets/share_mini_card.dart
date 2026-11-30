/// 「聊聊」的分类占比微图卡（V31 二期）。
///
/// 【为什么是横向堆叠条而不是饼图】饼图在 5 段以上就开始失效：两块 18% 和
/// 20% 的扇形，没有人能靠眼睛判出谁大。横向条让长度对齐同一条基线，
/// 差 2% 也看得出来。而这一页要回答的正是「哪几类顶住了这个月的花销」。
///
/// 【分母只说一次】所有百分比都按同收支类型的总额算。卡片顶部写一次总额，
/// 条上不再重复 —— 同一个分母重复写三遍，读者会以为是三个不同的分母。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/ledger_icons.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../domain/models/insight_card_data.dart';
import 'ai_card_header.dart';

class ShareMiniCard extends StatelessWidget {
  const ShareMiniCard({
    super.key,
    required this.messageId,
    required this.data,
  });

  final String messageId;
  final ShareCardData data;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String unit = data.isExpense ? '支出' : '收入';

    // 一条条按额排序，最大的一根占满，其余按比例缩 —— 绝对长度会让
    // 一根 5% 的条细成一条线，看上去像渲染失败。
    final int maxCents = data.bars.isEmpty
        ? 0
        : data.bars
            .map((ShareBarData b) => b.cents)
            .reduce((int a, int b) => a > b ? a : b);

    return Container(
      key: ValueKey<String>('assistant-share-card-' + messageId),
      decoration: AppTheme.panelDecoration(scheme),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          AiCardHeader(
            icon: Icons.donut_small_rounded,
            title: '这个月的' + unit + '构成',
            trailing: MoneyText(
              data.totalCents,
              tone: data.isExpense ? MoneyTone.expense : MoneyTone.income,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (data.isEmpty) ...<Widget>[
            const SizedBox(height: 12),
            Text(
              '这个月还没有' + unit + '。',
              key: const ValueKey<String>('assistant-share-empty'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ] else ...<Widget>[
            const SizedBox(height: 10),
            // 一整条堆叠：各段按占比切，段与段之间留 1.5 的缝，
            // 缝用底色而不是白色描边 —— 浅色主题里白缝会亮成一根根灯管。
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                height: 10,
                child: Row(
                  children: <Widget>[
                    for (int i = 0; i < data.bars.length; i++) ...<Widget>[
                      if (i > 0) const SizedBox(width: 2),
                      Expanded(
                        flex: data.bars[i].cents <= 0 ? 1 : data.bars[i].cents,
                        child: Container(
                          color: _barColor(
                            scheme,
                            index: i,
                            total: data.bars.length,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            for (int i = 0; i < data.bars.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 7),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: _barColor(scheme,
                            index: i, total: data.bars.length),
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (data.bars[i].icon != null) ...<Widget>[
                      LedgerIcon(data.bars[i].icon, size: 13),
                      const SizedBox(width: 4),
                    ],
                    Expanded(
                      child: Text(
                        data.bars[i].name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      data.percentOf(data.bars[i]).toString() + '%',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                        fontFeatures: const <FontFeature>[
                          FontFeature.tabularFigures(),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 72,
                      child: MoneyText(
                        data.bars[i].cents,
                        textAlign: TextAlign.right,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          fontFeatures: <FontFeature>[
                            FontFeature.tabularFigures(),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (maxCents > 0 && data.bars.length > 1)
              Text(
                '这一类占了 ' +
                    data.percentOf(data.bars.first).toString() +
                    '%，是最大的一块。',
                key: const ValueKey<String>('assistant-share-verdict'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  height: 1.35,
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// 第 i 段的颜色：主色按段序渐次变浅，最后一根（通常是「其他」）用中性色。
  ///
  /// 【为什么不用分类身份色】分类身份色是「让眼睛认路」用的，属于分类管理页；
  /// 这一页要读的是「大小顺序」，同一个色相渐次变浅正好把顺序看出来。
  /// 混进七八种色相，视线会先去找色块名字而不是看长度。
  Color _barColor(ColorScheme scheme,
      {required int index, required int total}) {
    if (index >= total - 1 && total > 1) {
      return scheme.onSurfaceVariant.withValues(alpha: 0.35);
    }
    final double alpha = (1.0 - index * 0.14).clamp(0.35, 1.0);
    return scheme.primary.withValues(alpha: alpha);
  }
}
