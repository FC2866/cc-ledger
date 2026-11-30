/// 「聊聊」的整理账单卡（V31 二期）。
///
/// 【为什么每条都要人点一次】整理的三类能自动判断「可疑」，但判断不了
/// 「该不该」。同一天同一金额两笔 28，可能是重复录入，也可能是中午和晚上
/// 各吃了一顿 —— 只有用户知道。所以这张卡只做三件事：把可疑的挑出来、
/// 把差异摆清楚、把动作的选择权交回去。
///
/// 【为什么重复项默认不勾】删除是不可逆的。误删一笔比漏删一笔贵得多，
/// 因为它连痕迹都不留（除了操作日志）。补分类则相反，补错了还能再改。
/// 所以默认勾选状态由 CleaningCandidate.defaultSelected 决定，不在这里写死。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../shared/widgets/category_selector.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../domain/models/assistant_message.dart';
import '../../domain/models/cleaning_candidate.dart';
import 'ai_card_header.dart';

class CleaningCard extends StatelessWidget {
  const CleaningCard({
    super.key,
    required this.messageId,
    required this.result,
    required this.status,
    required this.selection,
    required this.categoryFixes,
    required this.onToggle,
    required this.onToggleAll,
    required this.onPickCategory,
    required this.onApply,
    required this.onCancel,
    this.note,
  });

  final String messageId;
  final CleaningScanResult result;
  final CardActionStatus status;
  final Set<String> selection;
  final Map<String, String> categoryFixes;
  final String? note;
  final ValueChanged<String> onToggle;
  final ValueChanged<bool> onToggleAll;
  final void Function(CleaningCandidate candidate, CategoryModel category)
      onPickCategory;
  final VoidCallback onApply;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool locked = status != CardActionStatus.pending;
    final Map<CleaningReason, int> counts = result.countByReason;
    final List<String> parts = <String>[
      if ((counts[CleaningReason.suspectedDuplicate] ?? 0) > 0)
        '疑似重复 ' + counts[CleaningReason.suspectedDuplicate].toString() + ' 条',
      if ((counts[CleaningReason.missingCategory] ?? 0) > 0)
        '缺分类 ' + counts[CleaningReason.missingCategory].toString() + ' 条',
      if ((counts[CleaningReason.missingNote] ?? 0) > 0)
        '缺备注 ' + counts[CleaningReason.missingNote].toString() + ' 条',
    ];

    return Container(
      key: ValueKey<String>('assistant-cleaning-card-' + messageId),
      decoration: AppTheme.panelDecoration(scheme),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            AiCardHeader(
              icon: Icons.auto_fix_high_rounded,
              title: '整理了 ' + result.scannedCount.toString() + ' 笔',
            ),
            // 三类计数单独一行：和标题挤在一行时，中文一长就把「整理了 328 笔」
            // 折成两行，标题看着像断了。计数是补充信息，本来就该退到第二行。
            if (parts.isNotEmpty)
              // 缩进 = AiCardHeader.box(26) + AiCardHeader.gap(8)，跟着头部走。
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AiCardHeader.box + AiCardHeader.gap,
                  2,
                  0,
                  0,
                ),
                child: Text(
                  parts.join(' · '),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 11,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
            if (result.isEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                '最近的记录挺干净，没有需要整理的。',
                key: const ValueKey<String>('assistant-cleaning-empty'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ] else ...<Widget>[
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  TextButton(
                    key: const ValueKey<String>('assistant-cleaning-all'),
                    onPressed: locked
                        ? null
                        : () => onToggleAll(
                            selection.length < result.candidates.length),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(
                      selection.length < result.candidates.length
                          ? '全选'
                          : '取消全选',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '已选 ' + selection.length.toString(),
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              for (final CleaningCandidate c in result.candidates.take(12))
                _Row(
                  candidate: c,
                  checked: selection.contains(c.transactionId),
                  locked: locked,
                  fixedCategoryId: categoryFixes[c.transactionId],
                  onToggle: () => onToggle(c.transactionId),
                  onPickCategory: () => _pick(context, c),
                ),
              if (result.candidates.length > 12)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Text(
                    '还有 ' +
                        (result.candidates.length - 12).toString() +
                        ' 条，改完这一批再说',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontSize: 11,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
            if (note != null && note!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                note!,
                key: const ValueKey<String>('assistant-cleaning-note'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: status == CardActionStatus.committed
                      ? AppTheme.incomeColor(theme.brightness)
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 8),
            _Actions(
              status: status,
              hasSelection: selection.isNotEmpty,
              onApply: onApply,
              onCancel: onCancel,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pick(BuildContext context, CleaningCandidate c) async {
    final CategoryModel? picked = await showModalBottomSheet<CategoryModel>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) => _CategorySheet(candidate: c),
    );
    if (picked == null) return;
    onPickCategory(c, picked);
  }
}

class _Row extends StatelessWidget {
  const _Row({
    required this.candidate,
    required this.checked,
    required this.locked,
    required this.fixedCategoryId,
    required this.onToggle,
    required this.onPickCategory,
  });

  final CleaningCandidate candidate;
  final bool checked;
  final bool locked;
  final String? fixedCategoryId;
  final VoidCallback onToggle;
  final VoidCallback onPickCategory;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DateTime at =
        DateTime.fromMillisecondsSinceEpoch(candidate.occurredAtMs);
    final String day = at.month.toString() + '月' + at.day.toString() + '日';
    final bool isDup = candidate.reason == CleaningReason.suspectedDuplicate;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: PressableScale(
        enabled: !locked,
        child: InkWell(
          key: ValueKey<String>(
              'assistant-cleaning-row-' + candidate.transactionId),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
          onTap: locked ? null : onToggle,
          child: Container(
            padding: const EdgeInsets.fromLTRB(8, 7, 10, 7),
            decoration: AppTheme.insetDecoration(scheme, darkAlpha: 0.35),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Icon(
                  checked
                      ? Icons.check_box_rounded
                      : Icons.check_box_outline_blank_rounded,
                  size: 18,
                  color: checked
                      ? scheme.primary
                      : scheme.onSurfaceVariant.withValues(alpha: 0.55),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        day +
                            ' · ' +
                            (candidate.categoryName ?? '未分类') +
                            (candidate.note.isEmpty
                                ? ''
                                : ' · ' + candidate.note),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      if (isDup)
                        Text(
                          '和同一天另一笔一模一样',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: scheme.error.withValues(alpha: 0.85),
                          ),
                        )
                      else if (candidate.reason ==
                          CleaningReason.missingCategory)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            fixedCategoryId == null ? '点这里选个分类' : '已选分类',
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontSize: 10,
                              color: scheme.primary.withValues(alpha: 0.9),
                            ),
                          ),
                        )
                      else
                        Text(
                          candidate.hint ?? '',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                MoneyText(
                  candidate.amountCents,
                  tone: candidate.isExpense
                      ? MoneyTone.expense
                      : MoneyTone.income,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                  ),
                ),
                if (candidate.reason == CleaningReason.missingCategory &&
                    !locked) ...<Widget>[
                  const SizedBox(width: 2),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 15,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.status,
    required this.hasSelection,
    required this.onApply,
    required this.onCancel,
  });

  final CardActionStatus status;
  final bool hasSelection;
  final VoidCallback onApply;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    switch (status) {
      case CardActionStatus.committed:
        return Row(
          children: <Widget>[
            Icon(
              Icons.check_circle_rounded,
              size: 16,
              color: AppTheme.incomeColor(theme.brightness),
            ),
            const SizedBox(width: 6),
            Text(
              '已整理',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: AppTheme.incomeColor(theme.brightness),
              ),
            ),
          ],
        );
      case CardActionStatus.undone:
      case CardActionStatus.dismissed:
        return Text(
          '这次整理没有应用',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        );
      case CardActionStatus.submitting:
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 8),
            Text(
              '正在处理…',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        );
      case CardActionStatus.pending:
        return Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            TextButton(
              key: const ValueKey<String>('assistant-cleaning-cancel'),
              onPressed: onCancel,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              child: const Text('算了'),
            ),
            const SizedBox(width: 6),
            FilledButton(
              key: const ValueKey<String>('assistant-cleaning-apply'),
              onPressed: hasSelection ? onApply : null,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              child: const Text('应用选中'),
            ),
          ],
        );
    }
  }
}

class _CategorySheet extends StatelessWidget {
  const _CategorySheet({required this.candidate});

  final CleaningCandidate candidate;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      decoration: AppTheme.sheetDecoration(scheme),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '这笔归到哪一类',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            CategorySelectorBound(
              type: candidate.isExpense
                  ? CategoryType.expense
                  : CategoryType.income,
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              onCategorySelected: (CategoryModel c) {
                Navigator.of(context).maybePop(c);
              },
            ),
          ],
        ),
      ),
    );
  }
}
