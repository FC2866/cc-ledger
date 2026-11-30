import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/config/app_theme.dart';
import '../../../shared/widgets/ledger_icons.dart';
import '../../../core/money.dart';
import '../data/models/account_model.dart';
import '../domain/account_subtype.dart';
import 'providers/account_providers.dart';

/// 账户可选的图标键（与 LedgerIcons.table 里的账户键对齐）。
const List<String> kAccountIconKeys = <String>[
  'wechat',
  'alipay',
  'bank',
  'cash',
  'transfer',
  'personal',
];

/// 新建 / 编辑账户弹窗（指令 11）。
///
/// 两件事刻意不给：**改余额**（走平账弹窗，必须留流水）与**物理删除**
/// （有历史的账户只允许停用，否则历史流水会变成无主账）。
class EditAccountDialog extends ConsumerStatefulWidget {
  const EditAccountDialog({super.key, this.account});

  /// 为 null 表示新建。
  final AccountModel? account;

  /// 打开弹窗；保存成功返回 true，取消返回 null。
  static Future<bool?> show(BuildContext context, {AccountModel? account}) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) => EditAccountDialog(account: account),
    );
  }

  @override
  ConsumerState<EditAccountDialog> createState() => _EditAccountDialogState();
}

/// 一天的选择器行：左边标签 + 当前值，点开一个 1~28 的网格。
///
/// 【为什么上限是 28】二月没有 30/31 号。允许 31 就等于每年有两次
/// 「这个月没有账单日」，展示层到处要兜底；不许，用户就得在 28 和 1 之间
/// 自己挑一个最接近的 —— 后者只是少了一个能选错的值，代价很小。
class _DayPickerRow extends StatelessWidget {
  const _DayPickerRow({
    required this.fieldKey,
    required this.label,
    required this.hint,
    required this.value,
    required this.onChanged,
  });

  final String fieldKey;
  final String label;
  final String hint;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool unset = value <= 0;
    return InkWell(
      key: ValueKey<String>(fieldKey),
      borderRadius: BorderRadius.circular(AppTheme.radiusField),
      onTap: () async {
        final int? picked = await showDialog<int>(
          context: context,
          builder: (BuildContext context) => _DayPickerDialog(
            title: label,
            current: value,
          ),
        );
        if (picked != null) onChanged(picked);
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: AppTheme.insetFill(scheme, darkAlpha: 0.5),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
          border: Border.fromBorderSide(AppTheme.hairlineBorder(scheme)),
        ),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(label, style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: 1),
                  Text(
                    hint,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Text(
              unset ? '不设' : '每月 $value 号',
              key: ValueKey<String>(fieldKey + '-value'),
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                    color: unset ? scheme.onSurfaceVariant : scheme.primary,
                    fontWeight: unset ? FontWeight.w400 : FontWeight.w600,
                  ),
            ),
            const SizedBox(width: 2),
            Icon(
              Icons.chevron_right_rounded,
              size: AppTheme.iconSm,
              color: scheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// 1~28 的日期网格。返回值 0 表示「不设」，null 表示取消。
class _DayPickerDialog extends StatelessWidget {
  const _DayPickerDialog({required this.title, required this.current});

  final String title;
  final int current;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      key: const ValueKey<String>('edit-account-day-picker'),
      title: Text(title),
      content: SizedBox(
        width: 300,
        child: SingleChildScrollView(
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: <Widget>[
              for (int day = 1; day <= 28; day++)
                InkWell(
                  key: ValueKey<String>('day-option-$day'),
                  borderRadius: BorderRadius.circular(AppTheme.radiusField),
                  onTap: () => Navigator.of(context).pop(day),
                  child: Container(
                    width: 40,
                    height: 36,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: day == current
                          ? scheme.primaryContainer
                          : AppTheme.insetFill(scheme, darkAlpha: 0.5),
                      borderRadius: BorderRadius.circular(AppTheme.radiusField),
                      border: Border.fromBorderSide(
                        day == current
                            ? BorderSide(color: scheme.primary)
                            : AppTheme.hairlineBorder(scheme),
                      ),
                    ),
                    child: Text(
                      '$day',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            fontWeight: day == current
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('day-picker-unset'),
          onPressed: () => Navigator.of(context).pop(0),
          child: const Text('不设'),
        ),
        TextButton(
          key: const ValueKey<String>('day-picker-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
      ],
    );
  }
}

class _EditAccountDialogState extends ConsumerState<EditAccountDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController =
      TextEditingController(text: widget.account?.name ?? '');
  late String _icon = widget.account?.icon ?? 'wechat';
  late AccountKind _kind = widget.account?.kind ?? AccountKind.asset;
  late AccountSubtype _subtype = widget.account?.subtype ?? AccountSubtype.cash;
  late final TextEditingController _creditController = TextEditingController(
    text: (widget.account?.creditLimitCents ?? 0) > 0
        ? Money.formatCents(widget.account!.creditLimitCents)
        : '',
  );
  late bool _active = widget.account?.isActive ?? true;

  /// 账单日 / 还款日，0 表示不设。
  ///
  /// 【用 int 而不是 TextEditingController】这两个值是 1~28 的枚举，
  /// 不是可以随便填的数字：让用户打字就得校验「不能是 0」「不能超过 28」
  /// 「不能是 31 号，因为二月没有」，而一个下拉框天然只有合法选项。
  late int _billDay = widget.account?.billDay ?? 0;
  late int _dueDay = widget.account?.dueDay ?? 0;
  bool _saving = false;

  bool get _isNew => widget.account == null;

  /// 只有信用卡才有额度；其余子类型一律存 0，避免换个类型后旧额度
  /// 悄悄留着、哪天又被算进可用额度里。
  int _resolvedCreditLimit() {
    if (!_subtype.usesCreditLimit) return 0;
    return Money.tryParseCents(_creditController.text) ?? 0;
  }

  /// 非信用卡一律存 0：换成储蓄卡之后，上一张信用卡的账单日不该留着，
  /// 否则哪天又切回信用卡，会看到一个自己没设过的「每月 5 号出账」。
  int _resolvedBillDay() => _subtype.usesCreditLimit ? _billDay : 0;
  int _resolvedDueDay() => _subtype.usesCreditLimit ? _dueDay : 0;

  @override
  void dispose() {
    _nameController.dispose();
    _creditController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _saving = true);
    final AccountListNotifier notifier =
        ref.read(accountListNotifierProvider.notifier);
    try {
      final int creditLimit = _resolvedCreditLimit();
      final int billDay = _resolvedBillDay();
      final int dueDay = _resolvedDueDay();
      if (_isNew) {
        await notifier.addAccount(
          AccountModel.create(
            name: _nameController.text.trim(),
            icon: _icon,
            isActive: _active,
            kind: _kind,
            subtype: _subtype,
            creditLimitCents: creditLimit,
            billDay: billDay,
            dueDay: dueDay,
          ),
        );
      } else {
        // 一次改完再 bump：逐项调用会在第一项之后就让本 Notifier 失效，
        // 第二项拿不到 ref，用户看到「保存失败」。详见 updateAccount 注释。
        await notifier.updateAccount(
          accountId: widget.account!.id,
          name: _nameController.text.trim(),
          icon: _icon,
          kind: _kind != widget.account!.kind ? _kind : null,
          subtype: _subtype != widget.account!.subtype ? _subtype : null,
          creditLimitCents: creditLimit != widget.account!.creditLimitCents
              ? creditLimit
              : null,
          billDay: billDay != widget.account!.billDay ? billDay : null,
          dueDay: dueDay != widget.account!.dueDay ? dueDay : null,
          isActive: _active != widget.account!.isActive ? _active : null,
        );
      }
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('保存失败：$error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return AlertDialog(
      key: const ValueKey<String>('edit-account-dialog'),
      title: Text(_isNew ? '新建账户' : '编辑账户'),
      content: Form(
        key: _formKey,
        // 【顶部留 6】第一个输入框用的是浮动 label，聚焦后 label 会升到
        // 输入框上沿之上；而 content 是一个 SingleChildScrollView，它自带的
        // ClipRect 正好卡在输入框上沿 —— 于是「账户名称」四个字被切掉上半截。
        // 实测 label 顶边比滚动区顶边高 6 像素（117 vs 123），这里补回来。
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(top: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextFormField(
                key: const ValueKey<String>('edit-account-name-field'),
                controller: _nameController,
                autofocus: _isNew,
                maxLength: 16,
                decoration:
                    const InputDecoration(labelText: '账户名称', counterText: ''),
                validator: (String? value) {
                  final String text = (value ?? '').trim();
                  if (text.isEmpty) return '给账户起个名字';
                  if (text.length > 16) return '名字最多 16 个字';
                  return null;
                },
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: Text('图标', style: Theme.of(context).textTheme.bodySmall),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: kAccountIconKeys.map((String key) {
                  final bool selected = key == _icon;
                  return InkWell(
                    key: ValueKey<String>('edit-account-icon-$key'),
                    borderRadius: BorderRadius.circular(AppTheme.radiusField),
                    onTap: () => setState(() => _icon = key),
                    child: Container(
                      width: 44,
                      height: 44,
                      // 选中态是实心容器色 + 主色边（它回答「我挑的是这个」）；
                      // 未选中态走槽色 + 只有浅色才有的 hairline，深色下不再
                      // 每个格子都描一圈灰框。
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primaryContainer
                            : AppTheme.insetFill(scheme, darkAlpha: 0.5),
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusField),
                        border: Border.fromBorderSide(
                          selected
                              ? BorderSide(color: scheme.primary)
                              : AppTheme.hairlineBorder(scheme),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: LedgerIcon(key, size: AppTheme.iconLg),
                    ),
                  );
                }).toList(growable: false),
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child:
                    Text('账户性质', style: Theme.of(context).textTheme.bodySmall),
              ),
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  for (final AccountKind kind in AccountKind.values)
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: InkWell(
                          key: ValueKey<String>(
                              'edit-account-kind-' + kind.value),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusField),
                          onTap: () => setState(() => _kind = kind),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: kind == _kind
                                  ? scheme.primaryContainer
                                  : AppTheme.insetFill(scheme, darkAlpha: 0.5),
                              borderRadius:
                                  BorderRadius.circular(AppTheme.radiusField),
                              border: Border.fromBorderSide(
                                kind == _kind
                                    ? BorderSide(color: scheme.primary)
                                    : AppTheme.hairlineBorder(scheme),
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: <Widget>[
                                Text(
                                  kind.label,
                                  style: Theme.of(context)
                                      .textTheme
                                      .labelLarge
                                      ?.copyWith(
                                        fontWeight: kind == _kind
                                            ? FontWeight.w600
                                            : FontWeight.w400,
                                      ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  kind == AccountKind.asset
                                      ? '余额算进净资产'
                                      : '余额算作欠款，从净资产里扣',
                                  style: Theme.of(context)
                                      .textTheme
                                      .bodySmall
                                      ?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                        fontSize: 11,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '账户类型',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              const SizedBox(height: 8),
              // 【子类型（V9 三）】与上面的「性质」正交：性质决定这个余额
              // 是资产还是欠款（影响净值），类型只决定它长什么样、
              // 哪些字段有意义。所以分成两排，不合并成一个下拉。
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: AccountSubtype.values.map((AccountSubtype s) {
                  final bool selected = s == _subtype;
                  return InkWell(
                    key: ValueKey<String>('edit-account-subtype-' + s.value),
                    borderRadius: BorderRadius.circular(AppTheme.radiusField),
                    onTap: () => setState(() => _subtype = s),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: selected
                            ? scheme.primaryContainer
                            : AppTheme.insetFill(scheme, darkAlpha: 0.5),
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusField),
                        border: Border.fromBorderSide(
                          selected
                              ? BorderSide(color: scheme.primary)
                              : AppTheme.hairlineBorder(scheme),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          LedgerIcon(s.iconKey, size: AppTheme.iconSm),
                          const SizedBox(width: 6),
                          Text(
                            s.label,
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                ),
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(growable: false),
              ),
              if (_subtype.usesCreditLimit) ...<Widget>[
                const SizedBox(height: 12),
                TextFormField(
                  key: const ValueKey<String>('edit-account-credit-field'),
                  controller: _creditController,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: '信用额度',
                    prefixText: '￥ ',
                    helperText: '额度只用来算可用额度，不计入净资产',
                  ),
                  validator: (String? value) {
                    final String text = (value ?? '').trim();
                    if (text.isEmpty) return null;
                    final int? cents = Money.tryParseCents(text);
                    if (cents == null) return '填一个金额，比如 20000';
                    if (cents < 0) return '额度不能是负数';
                    return null;
                  },
                ),
                const SizedBox(height: 14),
                // 【账单周期的两个选择器】不用输入框：1~28 是枚举，
                // 手打就得校验「0」「31」「二月没有 31 号」，而选择器天然只有
                // 合法选项。默认都是「不设」，不猜一个用户没设过的日期。
                _DayPickerRow(
                  fieldKey: 'edit-account-bill-day',
                  label: '账单日',
                  hint: '这一笔刷下去，算在哪一期账单上',
                  value: _billDay,
                  onChanged: (int day) => setState(() => _billDay = day),
                ),
                const SizedBox(height: 10),
                _DayPickerRow(
                  fieldKey: 'edit-account-due-day',
                  label: '还款日',
                  hint: '每月几号要还，到日子了会提醒你',
                  value: _dueDay,
                  onChanged: (int day) => setState(() => _dueDay = day),
                ),
                const SizedBox(height: 6),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '账单周期只用来提醒和展示，不参与净资产与可用额度的计算。',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 11,
                        ),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SwitchListTile(
                key: const ValueKey<String>('edit-account-active-switch'),
                contentPadding: EdgeInsets.zero,
                value: _active,
                onChanged: (bool value) => setState(() => _active = value),
                title: const Text('启用'),
                subtitle: Text(
                  _active ? '记账时可选' : '停用后不出现在记账页，历史流水仍保留',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('edit-account-cancel'),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('edit-account-save'),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('保存'),
        ),
      ],
    );
  }
}
