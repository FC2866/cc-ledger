/// 「聊聊」的转账确认卡（V30 一期）。
///
/// 【为什么要单独一张卡】转账不是一笔收支，它同时改两个账户的余额，
/// 而账面总支出不变。用记账卡的「分类 + 金额」那套排版会让人以为
/// 这是又花了一笔钱。这里改成一条流向：源账户 ─(金额)─► 目标账户，
/// 读的是「钱从哪到哪」，不是「花了多少」。
library;

import 'package:flutter/material.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../domain/models/assistant_message.dart';
import '../../domain/models/transfer_draft.dart';
import 'ai_card_header.dart';
import '../../../../shared/widgets/account_selector.dart';

class TransferFlowCard extends StatelessWidget {
  const TransferFlowCard({
    super.key,
    required this.messageId,
    required this.draft,
    required this.status,
    required this.onEdit,
    required this.onConfirm,
    required this.onCancel,
    required this.onUndo,
    this.note,
  });

  final String messageId;
  final TransferDraft draft;
  final CardActionStatus status;
  final String? note;
  final ValueChanged<TransferDraft> onEdit;
  final VoidCallback onConfirm;
  final VoidCallback onCancel;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool locked = status != CardActionStatus.pending;

    return Container(
      key: ValueKey<String>('assistant-transfer-card-' + messageId),
      decoration: AppTheme.panelDecoration(scheme),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const AiCardHeader(
              icon: Icons.swap_horiz_rounded,
              title: '账户间转账',
            ),
            const SizedBox(height: 10),
            _FlowRow(
              draft: draft,
              locked: locked,
              onPickFrom: () => _pickAccount(context, isFrom: true),
              onPickTo: () => _pickAccount(context, isFrom: false),
              onPickAmount: () => _pickAmount(context),
            ),
            if (note != null && note!.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text(
                note!,
                key: const ValueKey<String>('assistant-transfer-note'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: status == CardActionStatus.committed
                      ? AppTheme.incomeColor(theme.brightness)
                      : scheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 10),
            _Actions(
              status: status,
              confirmLabel: draft.isReady ? '转过去' : '补全',
              // 缺东西也让按钮能按：按下去直接打开缺的那一格，而不是
              // 一颗按不动、也不解释为什么不动的按钮。
              onConfirm: () {
                if (draft.amountCents <= 0) {
                  _pickAmount(context);
                  return;
                }
                if (draft.fromAccountName == null ||
                    draft.fromAccountName!.isEmpty) {
                  _pickAccount(context, isFrom: true);
                  return;
                }
                if (draft.toAccountName == null ||
                    draft.toAccountName!.isEmpty) {
                  _pickAccount(context, isFrom: false);
                  return;
                }
                if (draft.fromAccountId != null &&
                    draft.fromAccountId == draft.toAccountId) {
                  _pickAccount(context, isFrom: false);
                  return;
                }
                onConfirm();
              },
              onCancel: onCancel,
              onUndo: onUndo,
            ),
          ],
        ),
      ),
    );
  }

  /// 弹一个只输金额的小层。
  ///
  /// 【为什么转账要单独补金额】「从微信转到银行卡」这句话里只有两个账户、
  /// 没有钱数 —— 规则层不猜金额，卡片上就一直是「金额?」。用户点它时
  /// 想做的就是填个数，不该被丢进整张记账表单。
  Future<void> _pickAmount(BuildContext context) async {
    if (status != CardActionStatus.pending) return;
    final String initial =
        draft.amountCents > 0 ? Money.formatCents(draft.amountCents) : '';
    final int? cents = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) => _AmountSheet(initial: initial),
    );
    if (cents == null || cents <= 0) return;
    onEdit(draft.copyWith(amountCents: cents, hintMessage: ''));
  }

  Future<void> _pickAccount(BuildContext context,
      {required bool isFrom}) async {
    final AccountModel? picked = await showModalBottomSheet<AccountModel>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) => _AccountSheet(
        title: isFrom ? '从哪个账户转出' : '转到哪个账户',
        excludeId: isFrom ? draft.toAccountId : draft.fromAccountId,
      ),
    );
    if (picked == null) return;
    onEdit(
      isFrom
          ? draft.copyWith(
              fromAccountId: picked.id,
              fromAccountName: picked.name,
              hintMessage: '',
            )
          : draft.copyWith(
              toAccountId: picked.id,
              toAccountName: picked.name,
              hintMessage: '',
            ),
    );
  }
}

class _FlowRow extends StatelessWidget {
  const _FlowRow({
    required this.draft,
    required this.locked,
    required this.onPickFrom,
    required this.onPickTo,
    required this.onPickAmount,
  });

  final TransferDraft draft;
  final bool locked;
  final VoidCallback onPickFrom;
  final VoidCallback onPickTo;
  final VoidCallback onPickAmount;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Row(
      children: <Widget>[
        Expanded(
          child: _AccountSlot(
            label: '从',
            name: draft.fromAccountName,
            slotKey: 'assistant-transfer-from',
            locked: locked,
            onTap: onPickFrom,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(
                Icons.arrow_forward_rounded,
                size: 14,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
              const SizedBox(height: 2),
              // 金额这一格本身也能点：缺钱数时它是唯一的入口。
              InkWell(
                key: const ValueKey<String>('assistant-transfer-amount'),
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                onTap: locked ? null : onPickAmount,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
                  child: draft.amountCents > 0
                      ? MoneyText(
                          draft.amountCents,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: scheme.onSurfaceVariant,
                          ),
                        )
                      : Text(
                          '金额?',
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontSize: 10,
                            color: scheme.error,
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: _AccountSlot(
            label: '到',
            name: draft.toAccountName,
            slotKey: 'assistant-transfer-to',
            locked: locked,
            onTap: onPickTo,
          ),
        ),
      ],
    );
  }
}

class _AccountSlot extends StatelessWidget {
  const _AccountSlot({
    required this.label,
    required this.name,
    required this.slotKey,
    required this.locked,
    required this.onTap,
  });

  final String label;
  final String? name;
  final String slotKey;
  final bool locked;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool empty = name == null || name!.isEmpty;
    return PressableScale(
      enabled: !locked,
      scale: AppTheme.pressScaleCard,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey<String>(slotKey),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
          onTap: locked ? null : onTap,
          child: Container(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            decoration: AppTheme.insetDecoration(scheme, darkAlpha: 0.4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontSize: 10,
                    color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  empty ? '选一个' : name!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: empty ? scheme.error : scheme.onSurface,
                  ),
                ),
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
    required this.confirmLabel,
    required this.onConfirm,
    required this.onCancel,
    required this.onUndo,
  });

  final CardActionStatus status;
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
              '已转账',
              style: theme.textTheme.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: AppTheme.incomeColor(theme.brightness),
              ),
            ),
            const Spacer(),
            TextButton(
              key: const ValueKey<String>('assistant-transfer-undo'),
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
          '这次转账已撤销，两个账户回到原样',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        );
      case CardActionStatus.dismissed:
        return Text(
          '已放弃这次转账',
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
              key: const ValueKey<String>('assistant-transfer-cancel'),
              onPressed: onCancel,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: scheme.onSurfaceVariant,
              ),
              child: const Text('不用'),
            ),
            const SizedBox(width: 6),
            FilledButton(
              key: const ValueKey<String>('assistant-transfer-confirm'),
              onPressed: onConfirm,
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

class _AccountSheet extends StatelessWidget {
  const _AccountSheet({required this.title, this.excludeId});

  final String title;
  final String? excludeId;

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
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            AccountSelectorBound(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              onAccountSelected: (AccountModel a) {
                if (a.id == excludeId) return;
                Navigator.of(context).maybePop(a);
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _AmountSheet extends StatefulWidget {
  const _AmountSheet({required this.initial});

  final String initial;

  @override
  State<_AmountSheet> createState() => _AmountSheetState();
}

class _AmountSheetState extends State<_AmountSheet> {
  late final TextEditingController _text;
  String? _error;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: widget.initial);
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final int? cents = Money.tryParseCents(_text.text.trim());
    if (cents == null || cents <= 0) {
      setState(() => _error = '请输入大于 0 的金额');
      return;
    }
    Navigator.of(context).maybePop(cents);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: Container(
        decoration: AppTheme.sheetDecoration(scheme),
        child: SafeArea(
          top: false,
          child: Padding(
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
                  key:
                      const ValueKey<String>('assistant-transfer-amount-input'),
                  controller: _text,
                  autofocus: true,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(
                    labelText: '转账金额',
                    prefixText: '￥ ',
                    isDense: true,
                    errorText: _error,
                  ),
                  onSubmitted: (String _) => _submit(),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  key: const ValueKey<String>('assistant-transfer-amount-save'),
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
