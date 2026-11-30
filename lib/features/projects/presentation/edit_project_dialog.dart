import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/segmented_field.dart';
import '../data/models/project_model.dart';
import 'providers/project_providers.dart';

/// 编辑项目弹窗（指令 10）：只允许改名字与初始投入。
///
/// 刻意不提供「改 id / 改创建时间 / 改状态」：
/// - id 是历史流水的 project_id 外键，改了就断链；
/// - 创建时间决定看板排序，用户手动改只会制造混乱；
/// - 状态走归档按钮，和这里是两条不同的语义。
class EditProjectDialog extends ConsumerStatefulWidget {
  const EditProjectDialog({super.key, required this.project});

  final ProjectModel project;

  /// 打开弹窗；保存成功返回 true，取消返回 null。
  static Future<bool?> show(
    BuildContext context, {
    required ProjectModel project,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) => EditProjectDialog(project: project),
    );
  }

  @override
  ConsumerState<EditProjectDialog> createState() => _EditProjectDialogState();
}

class _EditProjectDialogState extends ConsumerState<EditProjectDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController =
      TextEditingController(text: widget.project.name);
  late final TextEditingController _investmentController =
      TextEditingController(text: widget.project.initialInvestmentText);
  late final TextEditingController _budgetController = TextEditingController(
    text: widget.project.hasBudget ? widget.project.budgetText : '',
  );
  late final TextEditingController _targetController = TextEditingController(
    text: widget.project.hasProfitTarget ? widget.project.profitTargetText : '',
  );
  late BreakEvenBasis _basis = widget.project.breakEvenBasis;
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _investmentController.dispose();
    _budgetController.dispose();
    _targetController.dispose();
    super.dispose();
  }

  double _parseYuan(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) return 0;
    return double.tryParse(text) ?? 0;
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() => _saving = true);
    try {
      final ProjectModel updated = widget.project.copyWith(
        name: _nameController.text.trim(),
        initialInvestmentCents:
            Money.fromYuan(_parseYuan(_investmentController.text)),
        budgetCents: Money.fromYuan(_parseYuan(_budgetController.text)),
        profitTargetCents: Money.fromYuan(_parseYuan(_targetController.text)),
        breakEvenBasis: _basis,
      );
      await ref
          .read(projectListNotifierProvider.notifier)
          .updateProject(updated);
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
    return AlertDialog(
      title: const Text('编辑项目'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextFormField(
                key: const ValueKey<String>('edit-project-name-field'),
                controller: _nameController,
                autofocus: true,
                maxLength: 24,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '项目名称',
                  counterText: '',
                ),
                validator: (String? value) {
                  final String text = (value ?? '').trim();
                  if (text.isEmpty) return '给项目起个名字';
                  if (text.length > 24) return '名字最多 24 个字';
                  return null;
                },
              ),
              const SizedBox(height: 14),
              BreakEvenBasisField(
                fieldKey: const ValueKey<String>('edit-project-basis-field'),
                value: _basis,
                onChanged: (BreakEvenBasis value) =>
                    setState(() => _basis = value),
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey<String>('edit-project-investment-field'),
                controller: _investmentController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                textInputAction: TextInputAction.done,
                onFieldSubmitted: (_) => _submit(),
                // 不能是 const：labelText 与 helperText 都跟着口径在变。
                decoration: InputDecoration(
                  labelText:
                      _basis == BreakEvenBasis.fixed ? '初始投入（元）' : '回本线（元）',
                  prefixText: '￥',
                  helperText: _basis == BreakEvenBasis.fixed
                      ? '改了只影响回本进度，不动历史流水'
                      : '想赚回多少才算这笔生意成了，不动历史流水',
                ),
                validator: (String? value) {
                  final String text = (value ?? '').trim();
                  if (text.isEmpty) return null;
                  final double? parsed = double.tryParse(text);
                  if (parsed == null) return '填个数字';
                  if (parsed < 0) return '初始投入不能是负数';
                  if (parsed > 100000000) return '数字太大了';
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey<String>('edit-project-budget-field'),
                controller: _budgetController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: const InputDecoration(
                  labelText: '预算（元，可选）',
                  prefixText: '￥',
                  helperText: '填 0 或留空表示不设预算',
                ),
                validator: (String? value) {
                  final String text = (value ?? '').trim();
                  if (text.isEmpty) return null;
                  final double? parsed = double.tryParse(text);
                  if (parsed == null) return '填个数字';
                  if (parsed < 0) return '预算不能是负数';
                  if (parsed > 100000000) return '数字太大了';
                  return null;
                },
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey<String>('edit-project-target-field'),
                controller: _targetController,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: <TextInputFormatter>[
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                decoration: const InputDecoration(
                  labelText: '利润目标（元，可选）',
                  prefixText: '￥',
                  helperText: '净收益达到这个数就算达标',
                ),
                validator: (String? value) {
                  final String text = (value ?? '').trim();
                  if (text.isEmpty) return null;
                  final double? parsed = double.tryParse(text);
                  if (parsed == null) return '填个数字';
                  if (parsed < 0) return '目标不能是负数';
                  if (parsed > 100000000) return '数字太大了';
                  return null;
                },
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('edit-project-cancel'),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('edit-project-save'),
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
