/// 「聊聊」的记账确认卡（V30 一期）。
///
/// 【设计约束】这张卡是「预览」，不是「表单」。用户在输入框里说完一句话，
/// 这里必须让他一眼看出「系统听成了什么」——所以每一条都按「分类 · 金额 ·
/// 账户」三件事横着排，读一遍就等于核对一遍。
///
/// 【状态为什么在消息里】卡片外观跟着 AssistantMessage.cardStatus 走，
/// 不放进本组件的 State。列表滚动复用 Widget 时 State 会被重建，
/// 「已入账」会复活成可再点一次 —— 那就是重复记账。
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/account_selector.dart';
import '../../../../shared/widgets/category_selector.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../domain/models/assistant_message.dart';
import '../../domain/models/tx_draft_item.dart';
import 'ai_card_header.dart';

class TxDraftCard extends StatelessWidget {
  const TxDraftCard({
    super.key,
    required this.messageId,
    required this.drafts,
    required this.status,
    required this.onEdit,
    required this.onConfirm,
    required this.onCancel,
    required this.onUndo,
    this.note,
    this.committedIds = const <String>[],
  });

  final String messageId;
  final List<TxDraftItem> drafts;
  final CardActionStatus status;
  final String? note;
  final List<String> committedIds;
  final ValueChanged<TxDraftItem> onEdit;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onUndo;

  int get _totalCents {
    int total = 0;
    for (final TxDraftItem d in drafts) {
      total += d.amountCents;
    }
    return total;
  }

  bool get _allExpense {
    for (final TxDraftItem d in drafts) {
      if (!d.isExpense) return false;
    }
    return true;
  }

  /// 第一条没补齐的草稿（缺金额或缺分类），全齐了返回 null。
  ///
  /// 【为什么要先找它】整批里只要有一条不全，落库就只会写进去「齐的那几条」，
  /// 剩下的一条留在卡上变成永远点不动的死条目 —— 用户以为记全了，其实少了一笔。
  /// 所以缺一条就整体拦住，把用户直接送到那条上。
  TxDraftItem? get _firstUnready {
    for (final TxDraftItem d in drafts) {
      if (!d.isReady) return d;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool locked = status != CardActionStatus.pending;
    final TxDraftItem? unready = _firstUnready;

    // 【按钮永不置灰】+53 里缺分类时 FilledButton 的 onPressed 是 null，
    // 用户点下去什么都不会发生，也没有一句话告诉他为什么 —— 他看到的
    // 就是「记不下来」。现在按钮一直能按：缺东西时按它直接弹开那一条的
    // 编辑层，用户的下一个动作本来就是补全。
    void handleConfirm() {
      if (unready != null) {
        onEdit(unready);
        return;
      }
      onConfirm();
    }

    return Container(
      key: ValueKey<String>('assistant-tx-card-' + messageId),
      decoration: AppTheme.panelDecoration(scheme),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            _Header(
              count: drafts.length,
              totalCents: _totalCents,
              isExpense: _allExpense,
            ),
            const SizedBox(height: 8),
            for (int i = 0; i < drafts.length; i++) ...<Widget>[
              if (i > 0) const SizedBox(height: 6),
              _DraftRow(
                draft: drafts[i],
                locked: locked,
                onTap: () => onEdit(drafts[i]),
              ),
            ],
            if (note != null && note!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                note!,
                key: const ValueKey<String>('assistant-tx-note'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: locked && status == CardActionStatus.committed
                      ? AppTheme.incomeColor(theme.brightness)
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            _Actions(
              status: status,
              canConfirm: true,
              confirmLabel: unready == null ? '记下来' : '补全',
              onConfirm: handleConfirm,
              onCancel: onCancel,
              onUndo: onUndo,
            ),
          ],
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.count,
    required this.totalCents,
    required this.isExpense,
  });

  final int count;
  final int totalCents;
  final bool isExpense;

  @override
  Widget build(BuildContext context) {
    // 头部几何全部交给 AiCardHeader，这里不再取 theme/scheme —— 少两个
    // 局部变量，也就少一处「以后有人在这儿加颜色」的机会。
    return AiCardHeader(
      icon: Icons.receipt_long_rounded,
      title: '待记账 ' + count.toString() + ' 笔',
      trailing: MoneyText(
        totalCents,
        tone: isExpense ? MoneyTone.expense : MoneyTone.income,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
        ),
      ),
    );
  }
}

class _DraftRow extends StatelessWidget {
  const _DraftRow({
    required this.draft,
    required this.locked,
    required this.onTap,
  });

  final TxDraftItem draft;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String categoryLabel =
        draft.categoryName ?? (draft.categoryId == null ? '未分类' : '已分类');
    final bool missing = !draft.isReady;
    final String subtitle = <String>[
      categoryLabel,
      if (draft.accountName != null && draft.accountName!.isNotEmpty)
        draft.accountName!,
      if (draft.note.isNotEmpty) draft.note,
    ].join(' · ');

    return PressableScale(
      enabled: !locked,
      scale: AppTheme.pressScaleCard,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>('assistant-tx-row-' + draft.draftId),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
          onTap: locked ? null : onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
            decoration: AppTheme.insetDecoration(
              scheme,
              darkAlpha: 0.4,
            ),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: missing
                              ? scheme.error.withValues(alpha: 0.9)
                              : scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      if (draft.hintMessage != null) ...<Widget>[
                        const SizedBox(height: 2),
                        Text(
                          draft.hintMessage!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 11,
                            color: scheme.primary.withValues(alpha: 0.85),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (draft.amountCents > 0)
                  MoneyText(
                    draft.amountCents,
                    tone:
                        draft.isExpense ? MoneyTone.expense : MoneyTone.income,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
                    ),
                  )
                else
                  Text(
                    '补金额',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.error,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                if (!locked) ...<Widget>[
                  const SizedBox(width: 4),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 16,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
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
    required this.canConfirm,
    required this.confirmLabel,
    required this.onConfirm,
    required this.onCancel,
    required this.onUndo,
  });

  final CardActionStatus status;
  final bool canConfirm;
  final String confirmLabel;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onUndo;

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
              '已写进账本',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: AppTheme.incomeColor(theme.brightness),
              ),
            ),
            const Spacer(),
            TextButton(
              key: ValueKey<String>('assistant-tx-undo'),
              onPressed: onUndo,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              child: const Text('撤销'),
            ),
          ],
        );
      case CardActionStatus.undone:
        return Text(
          '这一笔已撤销，账本回到原样',
          key: const ValueKey<String>('assistant-tx-undone'),
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        );
      case CardActionStatus.dismissed:
        return Text(
          '已放弃这次记账',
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
              '正在写入…',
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
              key: ValueKey<String>('assistant-tx-cancel'),
              onPressed: onCancel,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              child: const Text('不用'),
            ),
            const SizedBox(width: 6),
            FilledButton(
              key: ValueKey<String>('assistant-tx-confirm'),
              onPressed: canConfirm ? onConfirm : null,
              style: FilledButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 18),
              ),
              child: Text(confirmLabel),
            ),
          ],
        );
    }
  }
}

/// 点开一条草稿时的编辑弹层。
///
/// 【为什么用一个弹层而不是行内展开】行内展开会把卡片顶高一截，
/// 下方的「记下来」按钮被顶出屏幕 —— 用户改完还得再滑回来。弹层里
/// 键盘和选择器各占一块，改完直接关，卡片高度一直稳定。
Future<void> showDraftEditor(
  BuildContext context, {
  required TxDraftItem draft,
  required ValueChanged<TxDraftItem> onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (BuildContext context) => _DraftEditorSheet(
      draft: draft,
      onChanged: onChanged,
    ),
  );
}

class _DraftEditorSheet extends StatefulWidget {
  const _DraftEditorSheet({required this.draft, required this.onChanged});

  final TxDraftItem draft;
  final ValueChanged<TxDraftItem> onChanged;

  @override
  State<_DraftEditorSheet> createState() => _DraftEditorSheetState();
}

class _DraftEditorSheetState extends State<_DraftEditorSheet> {
  late final TextEditingController _amount;
  late final TextEditingController _note;
  late String? _categoryId;
  late String? _categoryName;
  late String? _accountId;
  late String? _accountName;

  @override
  void initState() {
    super.initState();
    _amount = TextEditingController(
      text: widget.draft.amountCents > 0
          ? Money.formatCents(widget.draft.amountCents)
          : '',
    );
    _note = TextEditingController(text: widget.draft.note);
    _categoryId = widget.draft.categoryId;
    _categoryName = widget.draft.categoryName;
    _accountId = widget.draft.accountId;
    _accountName = widget.draft.accountName;
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  void _submit() {
    final int? cents = Money.tryParseCents(_amount.text.trim());
    widget.onChanged(widget.draft.copyWith(
      amountCents: cents ?? 0,
      categoryId: _categoryId,
      categoryName: _categoryName,
      accountId: _accountId,
      accountName: _accountName,
      note: _note.text.trim(),
      hintMessage: '',
    ));
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final EdgeInsets viewInsets = MediaQuery.viewInsetsOf(context);
    final CategoryType type =
        widget.draft.isExpense ? CategoryType.expense : CategoryType.income;

    return Padding(
      padding: EdgeInsets.only(bottom: viewInsets.bottom),
      child: Container(
        decoration: AppTheme.sheetDecoration(scheme),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            key: const ValueKey<String>('assistant-draft-editor'),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                TextField(
                  key: const ValueKey<String>('assistant-draft-amount'),
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.allow(
                      RegExp(r'[0-9.]'),
                    ),
                  ],
                  decoration: const InputDecoration(
                    labelText: '金额',
                    prefixText: '￥ ',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  '分类',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                CategorySelectorBound(
                  type: type,
                  selectedId: _categoryId,
                  collapsedRows: 2,
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
                  onCategorySelected: (CategoryModel c) {
                    setState(() {
                      _categoryId = c.id;
                      _categoryName = c.name;
                    });
                  },
                ),
                const SizedBox(height: 10),
                Text(
                  '账户',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                AccountSelectorBound(
                  selectedId: _accountId,
                  padding: const EdgeInsets.fromLTRB(0, 8, 0, 0),
                  onAccountSelected: (AccountModel a) {
                    setState(() {
                      _accountId = a.id;
                      _accountName = a.name;
                    });
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey<String>('assistant-draft-note'),
                  controller: _note,
                  decoration: const InputDecoration(
                    labelText: '备注',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 16),
                FilledButton(
                  key: const ValueKey<String>('assistant-draft-save'),
                  onPressed: _submit,
                  child: const Text('确定'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
