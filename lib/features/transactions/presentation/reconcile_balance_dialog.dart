import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/app_theme.dart';
import '../../../core/money.dart';
import '../../../shared/utils/feedback_helper.dart';
import '../../../shared/widgets/money_text.dart';
import '../../../shared/widgets/app_toast.dart';
import '../data/account_dao.dart';
import '../data/models/account_model.dart';
import 'providers/account_providers.dart';

/// 手动平账弹窗（指令 11）。
///
/// 用户对账时手里只有「现实中这个账户里有多少钱」这一个事实，所以这里
/// 只让他输真实余额，差额由系统算。确认后走 [AccountListNotifier.reconcile]：
/// 生成一条 system_adjustment 流水 + 写余额，同一个事务。
///
/// 刻意**不**提供「直接改系统余额」的输入框 —— 那等于允许账本凭空变钱。
class ReconcileBalanceDialog extends ConsumerStatefulWidget {
  const ReconcileBalanceDialog({super.key, required this.account});

  final AccountModel account;

  /// 打开弹窗；平账成功（含「已对齐」）返回 true，取消返回 null。
  static Future<bool?> show(BuildContext context,
      {required AccountModel account}) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) =>
          ReconcileBalanceDialog(account: account),
    );
  }

  @override
  ConsumerState<ReconcileBalanceDialog> createState() =>
      _ReconcileBalanceDialogState();
}

class _ReconcileBalanceDialogState
    extends ConsumerState<ReconcileBalanceDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: Money.formatCents(widget.account.balanceCents),
  );
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 解析输入框里的「元」为分。空串或非法输入返回 null。
  int? get _actualCents {
    final String text = _controller.text.trim();
    if (text.isEmpty) return null;
    final double? yuan = double.tryParse(text);
    if (yuan == null || yuan.isNaN || yuan.isInfinite) return null;
    return Money.fromYuan(yuan);
  }

  Future<void> _submit() async {
    if (_saving) return;
    final int? actual = _actualCents;
    if (actual == null) {
      setState(() => _error = '请输入一个有效金额');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final ReconcileResult result = await ref
          .read(accountListNotifierProvider.notifier)
          .reconcile(accountId: widget.account.id, actualBalanceCents: actual);
      if (!mounted) return;
      // 先取 messenger 再 pop：pop 之后这个 context 已经失效，
      // 再 ScaffoldMessenger.of(context) 会拿到被卸载的祖先。
      // 先弹提示再 pop：AppToast 用的是 App 级 ScaffoldMessenger，
      // pop 之后 context 就失效了，顺序反了会静默丢掉这条提示。
      FeedbackHelper.success();
      AppToast.success(
        context,
        result.changed
            ? '已平账：差额 ${_signedText(result.deltaCents)} 已记为一笔系统调整'
            : '余额已对齐，无需调整',
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '平账失败：$error';
      });
    }
  }

  static String _signedText(int cents) {
    final String sign = cents >= 0 ? '+' : '−';
    return '$sign￥${Money.formatCents(cents.abs())}';
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final int? actual = _actualCents;
    final int? delta =
        actual == null ? null : actual - widget.account.balanceCents;
    final int deltaValue = delta ?? 0;

    return AlertDialog(
      key: const ValueKey<String>('reconcile-dialog'),
      title: Text('平账 · ${widget.account.name}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            _ReadOnlyRow(
              label: '系统记录余额',
              cents: widget.account.balanceCents,
              valueKey: const ValueKey<String>('reconcile-current'),
            ),
            const SizedBox(height: 14),
            TextField(
              key: const ValueKey<String>('reconcile-input'),
              controller: _controller,
              autofocus: true,
              keyboardType:
                  const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.allow(
                    RegExp(r'^-?[0-9]*\.?[0-9]{0,2}')),
              ],
              onChanged: (_) => setState(() => _error = null),
              decoration: const InputDecoration(
                labelText: '真实余额',
                prefixText: '￥ ',
                helperText: '填你现在实际有多少钱，系统按差额自动记一笔调整',
              ),
            ),
            const SizedBox(height: 12),
            Container(
              key: const ValueKey<String>('reconcile-delta-box'),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.insetFill(scheme, darkAlpha: 0.5),
                borderRadius: BorderRadius.circular(AppTheme.radiusField),
              ),
              child: Row(
                children: <Widget>[
                  Text('差额', style: Theme.of(context).textTheme.bodySmall),
                  const Spacer(),
                  if (delta == null)
                    Text(
                      '—',
                      key: const ValueKey<String>('reconcile-delta'),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                    )
                  else
                    MoneyText(
                      delta,
                      textKey: const ValueKey<String>('reconcile-delta'),
                      sign: MoneySign.always,
                      // 差额为正 = 账上少了钱，记一笔支出方向；为负 = 多出来了。
                      // 这里不用 tone：差额的正负含义和收支相反，交给颜色直说。
                      color: deltaValue == 0
                          ? scheme.onSurfaceVariant
                          : (deltaValue > 0
                              ? AppTheme.incomeColor(
                                  Theme.of(context).brightness)
                              : scheme.error),
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                    ),
                ],
              ),
            ),
            if (_error != null) ...<Widget>[
              const SizedBox(height: 10),
              Text(
                _error!,
                key: const ValueKey<String>('reconcile-error'),
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: scheme.error),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('reconcile-cancel'),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('reconcile-confirm'),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('确认平账'),
        ),
      ],
    );
  }
}

class _ReadOnlyRow extends StatelessWidget {
  const _ReadOnlyRow({required this.label, required this.cents, this.valueKey});

  final String label;
  final int cents;
  final Key? valueKey;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Text(label, style: Theme.of(context).textTheme.bodySmall),
        const Spacer(),
        MoneyText(
          cents,
          textKey: valueKey,
          fitted: false,
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ],
    );
  }
}
