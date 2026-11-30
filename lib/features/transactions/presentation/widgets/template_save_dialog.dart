import 'package:flutter/material.dart';

/// 把当前表单存成快捷模板时，只问一个名字（指令 22 一①）。
///
/// 其余字段（类型/金额/分类/账户/归属/备注）全部由调用方从表单直接带走 ——
/// 让用户在一个弹窗里重填一遍等于把「省事」这件事本身给否了。
class TemplateSaveDialog extends StatefulWidget {
  const TemplateSaveDialog({super.key, this.initialName});

  final String? initialName;

  /// 返回模板名；取消返回 null。
  static Future<String?> show(BuildContext context, {String? initialName}) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext context) =>
          TemplateSaveDialog(initialName: initialName),
    );
  }

  @override
  State<TemplateSaveDialog> createState() => _TemplateSaveDialogState();
}

class _TemplateSaveDialogState extends State<TemplateSaveDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialName ?? '');
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String name = _controller.text.trim();
    if (name.isEmpty) {
      setState(() => _error = '给模板起个名字');
      return;
    }
    if (name.length > 8) {
      setState(() => _error = '模板名最多 8 个字，横条上放不下');
      return;
    }
    Navigator.of(context).pop(name);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey<String>('template-save-dialog'),
      title: const Text('存为快捷模板'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          TextField(
            key: const ValueKey<String>('template-name-field'),
            controller: _controller,
            autofocus: true,
            maxLength: 8,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            decoration: InputDecoration(
              labelText: '模板名',
              hintText: '例如：进货',
              counterText: '',
              errorText: _error,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '当前的类型、金额、分类、账户、归属和备注都会一起存进去。',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('template-save-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('template-save-ok'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
