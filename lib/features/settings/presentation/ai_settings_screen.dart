import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../shared/utils/app_page_route.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/settings_group_card.dart';
import '../../ai_assistant/domain/ai/ai_settings.dart';

/// AI 分析的开关与凭据（V36 从设置主页拆出来的二级页）。
///
/// 【为什么单独一页】这四行都是「填一次、之后几个月不动」的东西，却把
/// 主页挤成三段。更重要的理由是可读性：接口地址与模型名都是长串，
/// 主页那一格只有 132 宽，全被省略号吃掉；二级页有整行宽度，能看清。
///
/// 【为什么开关不跟凭据分成两页】关掉它和填错 key 是同一件事的两面：
/// 用户排查「为什么点了没反应」时，必须在同一屏里同时看到开关状态和
/// 三项凭据是否齐全。分开就变成来回翻。
class AiSettingsScreen extends ConsumerWidget {
  const AiSettingsScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const AiSettingsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AiSettings ai =
        ref.watch(aiSettingsProvider).valueOrNull ?? const AiSettings();
    final ThemeData theme = Theme.of(context);

    final bool hasKey = ai.apiKey.trim().isNotEmpty;
    final String status = ai.isReady
        ? '已就绪'
        : !ai.enabled
            ? '已关闭'
            : hasKey
                ? '缺配置'
                : '没填 Key';

    return Scaffold(
      key: const ValueKey<String>('ai-settings-screen'),
      appBar: const LedgerAppBar(
        title: 'AI 分析',
        subtitle: '只在点固定按钮时联网，聊天本身不发请求',
      ),
      body: ListView(
        key: const ValueKey<String>('ai-settings-body'),
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 40),
        children: <Widget>[
          const SettingsSectionHeader(
            key: ValueKey<String>('ai-settings-switch-group'),
            title: '总开关',
            subtitle: '关掉之后一次请求都不会发出',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              SwitchListTile.adaptive(
                key: const ValueKey<String>('ai-settings-enabled'),
                secondary: const SettingsIconTile(
                  Icons.auto_awesome_rounded,
                  SettingsTileTint.blue,
                ),
                title: const Text('启用 AI 分析'),
                subtitle: Text(
                    ai.enabled ? '四个固定按钮可以发请求，其余时候不联网' : '四个固定按钮变灰，点了只提示去打开'),
                value: ai.enabled,
                onChanged: (bool value) =>
                    ref.read(aiSettingsProvider.notifier).setEnabled(value),
              ),
            ],
          ),
          const SettingsSectionHeader(
            key: ValueKey<String>('ai-settings-credential-group'),
            title: '凭据',
            subtitle: '三项齐全才会真正发请求；缺一项就静默不联网',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>('ai-settings-base-url'),
                leading: const SettingsIconTile(
                  Icons.link_rounded,
                  SettingsTileTint.blue,
                ),
                title: const Text('接口地址'),
                subtitle: Text(
                  ai.baseUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () async {
                  final String? value = await _askText(
                    context,
                    title: '接口地址',
                    initial: ai.baseUrl,
                    hint: AiSettings.defaultBaseUrl,
                    isUrl: true,
                  );
                  if (value == null) return;
                  await ref.read(aiSettingsProvider.notifier).setBaseUrl(value);
                },
              ),
              ListTile(
                key: const ValueKey<String>('ai-settings-model'),
                leading: const SettingsIconTile(
                  Icons.memory_rounded,
                  SettingsTileTint.purple,
                ),
                title: const Text('模型名'),
                subtitle: Text(ai.model, maxLines: 1),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () async {
                  final String? value = await _askText(
                    context,
                    title: '模型名',
                    initial: ai.model,
                    hint: AiSettings.defaultModel,
                  );
                  if (value == null) return;
                  await ref.read(aiSettingsProvider.notifier).setModel(value);
                },
              ),
              ListTile(
                key: const ValueKey<String>('ai-settings-key'),
                leading: const SettingsIconTile(
                  Icons.vpn_key_outlined,
                  SettingsTileTint.orange,
                ),
                title: const Text('API Key'),
                subtitle: Text(
                  hasKey ? ai.maskedKey : '还没填，四个按钮都不会发请求',
                ),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: () async {
                  final String? value = await _askText(
                    context,
                    title: 'API Key',
                    initial: '',
                    hint: '粘贴之后只存本机钥匙串',
                  );
                  if (value == null) return;
                  await ref.read(aiSettingsProvider.notifier).setApiKey(value);
                },
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              '现在：$status。Key 只存在本机钥匙串，设置页只显示掩码，'
              '换机之后要重填一次。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 弹一个单行输入框。返回 null = 用户取消；返回空串 = 用户清空。
  ///
  /// 【为什么不在这里持有 controller】showDialog 的 future 在弹出动画开始
  /// 时就完成了，此时 dialog 还在退场，TextField 仍在树上。若在这里
  /// dispose 掉 controller，退场那一帧的 EditableText 就会握着一个已销毁的
  /// 控制器，报 'attached' 断言失败。交给 StatefulWidget 管，才能对齐
  /// 真正的生命期。
  static Future<String?> _askText(
    BuildContext context, {
    required String title,
    required String initial,
    required String hint,
    bool isUrl = false,
  }) {
    return showDialog<String>(
      context: context,
      builder: (BuildContext _) => _AiFieldDialog(
        title: title,
        initial: initial,
        hint: hint,
        isUrl: isUrl,
      ),
    );
  }
}

/// 单行输入弹框。自己持有 controller，随弹框一起生灭。
class _AiFieldDialog extends StatefulWidget {
  const _AiFieldDialog({
    required this.title,
    required this.initial,
    required this.hint,
    required this.isUrl,
  });

  final String title;
  final String initial;
  final String hint;
  final bool isUrl;

  @override
  State<_AiFieldDialog> createState() => _AiFieldDialogState();
}

class _AiFieldDialogState extends State<_AiFieldDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey<String>('ai-settings-field-dialog'),
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey<String>('ai-settings-field-input'),
        controller: _controller,
        autofocus: true,
        obscureText: widget.title == 'API Key',
        keyboardType: widget.isUrl ? TextInputType.url : TextInputType.text,
        decoration: InputDecoration(hintText: widget.hint),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('ai-settings-field-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('ai-settings-field-save'),
          onPressed: () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
