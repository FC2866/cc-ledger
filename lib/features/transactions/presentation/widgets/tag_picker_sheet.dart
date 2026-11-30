import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../providers/tag_providers.dart';

/// 「加个标签」弹层（V7 三）。
///
/// 【为什么用弹层而不是在记账页里内联一个输入框】记账页的自定义键盘是
/// 浮层，系统键盘一弹出来会把它顶掉一半；标签输入又是一个**偶尔用一次**
/// 的动作（大多数账不挂标签），为它常驻一行输入框，等于每次记账都多看
/// 一个空框。弹层把「打字」这一件事关进一次会话里，打完即走。
///
/// 【为什么返回 String 而不是直接写库】调用方（记账页）持有尚未保存的
/// 草稿，标签只是草稿的一部分，落库时机由它决定。
class TagPickerSheet extends ConsumerStatefulWidget {
  const TagPickerSheet({super.key, required this.selected});

  /// 已经挂上的标签：建议里要排掉，否则会加出重复项。
  final Set<String> selected;

  static Future<String?> show(
    BuildContext context, {
    required Set<String> selected,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext _) => TagPickerSheet(selected: selected),
    );
  }

  @override
  ConsumerState<TagPickerSheet> createState() => _TagPickerSheetState();
}

class _TagPickerSheetState extends ConsumerState<TagPickerSheet> {
  final TextEditingController _controller = TextEditingController();

  /// 最多给几个建议：再多就要滚动，而滚动区里找词比直接打字慢。
  static const int _kMaxSuggestions = 8;

  @override
  void initState() {
    super.initState();
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String get _text => _controller.text.trim();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool isDark = theme.brightness == Brightness.dark;

    // 建议 = 用过的标签 - 已经挂上的 - 与输入重复的。
    final List<MapEntry<String, int>> suggestions = ref
        .watch(sortedTagListProvider)
        .where((MapEntry<String, int> e) =>
            !widget.selected.contains(e.key) &&
            (_text.isEmpty || e.key.contains(_text)))
        .take(_kMaxSuggestions)
        .toList();

    return Padding(
      // 系统键盘弹起时把面板顶上去：不垫这一段，输入框会被键盘盖住。
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Container(
        key: const ValueKey<String>('tag-picker-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        // 【V23 / P4】顶沿一道微拟态高光，与概览卡同一套语言。
        decoration: AppTheme.sheetDecoration(scheme),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '加个标签',
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '标签是自由词，写「进货」「报销」「孩子的」都行。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('tag-picker-input'),
              controller: _controller,
              autofocus: true,
              maxLength: 12,
              textInputAction: TextInputAction.done,
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                hintText: '例如：进货',
                counterText: '',
                isDense: true,
                filled: true,
                fillColor: isDark
                    ? scheme.surfaceContainerHighest.withValues(alpha: 0.55)
                    : scheme.surfaceContainerHigh,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(AppTheme.radiusCard),
                  borderSide: BorderSide(color: scheme.primary, width: 1.5),
                ),
              ),
              onSubmitted: (String _) => _confirm(),
            ),
            if (suggestions.isNotEmpty) ...<Widget>[
              const SizedBox(height: 12),
              Text(
                '用过的',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.4,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: <Widget>[
                  for (final MapEntry<String, int> entry in suggestions)
                    InkWell(
                      key: ValueKey<String>('tag-suggest-${entry.key}'),
                      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                      onTap: () {
                        // 点建议 = 直接确定，不再要求按一次「加」。
                        // 少一步就少一次犹豫，而这里没有误操作成本。
                        Navigator.of(context).pop(entry.key);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusPill),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Text(
                              entry.key,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              entry.value.toString(),
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('tag-picker-confirm'),
                onPressed: _text.isEmpty ? null : _confirm,
                child: const Text('加上'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _confirm() {
    final String value = _text;
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }
}
