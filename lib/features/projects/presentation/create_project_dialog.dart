import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/money.dart';
import '../../../shared/widgets/segmented_field.dart';
import '../data/models/project_model.dart';
import 'providers/project_providers.dart';

/// 新建项目弹窗（主文档 5 目录树 features/projects/presentation/create_project_dialog.dart）。
///
/// 只做两件事：收名字 + 收初始投入，然后交给 ProjectListNotifier.addProject。
/// 保存成功后 pop 出新项目的 id，方便调用方立刻切到该项目视角。
class CreateProjectDialog extends ConsumerStatefulWidget {
  const CreateProjectDialog({super.key});

  /// 打开弹窗；返回新项目 id，取消返回 null。
  static Future<String?> show(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext context) => const CreateProjectDialog(),
    );
  }

  @override
  ConsumerState<CreateProjectDialog> createState() =>
      _CreateProjectDialogState();
}

class _CreateProjectDialogState extends ConsumerState<CreateProjectDialog> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _investmentController = TextEditingController();
  bool _includeInGlobal = false;
  // 默认 fixed：老用户点「新建项目」时脑子里想的还是「先投一笔」。
  // 让他自己去选「我是天天进货那种」，比反过来猜要稳。
  BreakEvenBasis _basis = BreakEvenBasis.fixed;
  bool _saving = false;

  @override
  void dispose() {
    _nameController.dispose();
    _investmentController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;
    setState(() => _saving = true);
    try {
      final ProjectModel project = ProjectModel.create(
        name: _nameController.text.trim(),
        initialInvestment: _parseYuan(_investmentController.text),
        includeInGlobal: _includeInGlobal,
        breakEvenBasis: _basis,
      );
      await ref.read(projectListNotifierProvider.notifier).addProject(project);
      if (!mounted) return;
      Navigator.of(context).pop(project.id);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('创建失败：$error')),
      );
    }
  }

  double _parseYuan(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) return 0;
    return double.tryParse(text) ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('新建项目'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              TextFormField(
                key: const ValueKey<String>('project-name-field'),
                controller: _nameController,
                autofocus: true,
                maxLength: 24,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '项目名称',
                  hintText: '例如：夜市摊位',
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
              // 口径放在金额上面：先问「这钱是怎么花的」，
              // 金额填多填少都只是数字，填错口径整个项目的看板都会错。
              BreakEvenBasisField(
                fieldKey: const ValueKey<String>('project-basis-field'),
                value: _basis,
                onChanged: (BreakEvenBasis value) =>
                    setState(() => _basis = value),
              ),
              const SizedBox(height: 14),
              TextFormField(
                key: const ValueKey<String>('project-investment-field'),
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
                  // 口径一变，这一栏的含义就变了，标签必须跟着变，
                  // 否则持续投入的项目里会写着「初始投入」让人以为开工那天付过钱。
                  labelText:
                      _basis == BreakEvenBasis.fixed ? '初始投入（元）' : '回本线（元）',
                  hintText: '0',
                  prefixText: '￥',
                  helperText: _basis == BreakEvenBasis.fixed
                      ? '不算支出，只用来算回本进度'
                      : '想赚回多少才算这笔生意成了，可以填 0',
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
              const SizedBox(height: 6),
              SwitchListTile.adaptive(
                key: const ValueKey<String>('project-global-switch'),
                contentPadding: EdgeInsets.zero,
                value: _includeInGlobal,
                onChanged: (bool value) =>
                    setState(() => _includeInGlobal = value),
                title: const Text('计入全局统计'),
                subtitle: const Text('打开后，该项目的流水也会出现在「全部」视角'),
              ),
              ListenableBuilder(
                listenable: _investmentController,
                builder: (BuildContext context, Widget? child) {
                  final double yuan = _parseYuan(_investmentController.text);
                  if (yuan <= 0) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '${_basis == BreakEvenBasis.fixed ? '初始投入' : '回本线'} '
                      '￥${Money.formatCents(Money.fromYuan(yuan))}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('project-cancel-button'),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('project-save-button'),
          onPressed: _saving ? null : _submit,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('创建'),
        ),
      ],
    );
  }
}
