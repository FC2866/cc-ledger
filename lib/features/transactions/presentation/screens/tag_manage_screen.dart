import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../app/providers.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../providers/tag_providers.dart';

/// 标签管理（V7 三）。
///
/// 【为什么值得单独一页】标签在库里是流水上的一个 JSON 数组列，
/// 没有独立表、没有主数据 —— 于是「改一个标签名」这件事以前根本做不到：
/// 只能一笔一笔打开流水去改。打错一次字，账上就永久留着一个错词。
///
/// 这一页做三件事：看有哪些标签、各挂多少笔、改名与删除。
/// 改名与删除都走 DAO 里的整批事务，不是字符串替换。
class TagManageScreen extends ConsumerWidget {
  const TagManageScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const TagManageScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AsyncValue<List<MapEntry<String, int>>> async =
        ref.watch(tagCountsProvider).whenData(
              (Map<String, int> counts) => ref.read(sortedTagListProvider),
            );

    return Scaffold(
      key: const ValueKey<String>('tag-manage-screen'),
      appBar: const LedgerAppBar(title: '标签', subtitle: '同名标签自动合并计数'),
      body: async.when(
        loading: () => const Center(
          key: ValueKey<String>('tag-manage-loading'),
          child: CircularProgressIndicator(),
        ),
        error: (Object error, StackTrace _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('读取失败：$error', textAlign: TextAlign.center),
          ),
        ),
        data: (List<MapEntry<String, int>> tags) {
          if (tags.isEmpty) {
            return const EmptyStateWidget(
              key: ValueKey<String>('tag-manage-empty'),
              icon: Icons.sell_outlined,
              title: '还没有标签',
              hint: '标签在记账页里加：写完金额点「标签」，写「进货」「报销」都行。',
            );
          }
          return ListView.separated(
            key: const ValueKey<String>('tag-manage-list'),
            padding: const EdgeInsets.fromLTRB(0, 8, 0, 32),
            itemCount: tags.length,
            separatorBuilder: (BuildContext _, int __) => Divider(
              height: 1,
              indent: 20,
              endIndent: 20,
              color: scheme.outlineVariant.withValues(alpha: 0.4),
            ),
            itemBuilder: (BuildContext context, int index) {
              final MapEntry<String, int> entry = tags[index];
              return ListTile(
                key: ValueKey<String>('tag-row-${entry.key}'),
                title: Text(
                  entry.key,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w400,
                  ),
                ),
                subtitle: Text(
                  '${entry.value} 笔',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    IconButton(
                      key: ValueKey<String>('tag-rename-${entry.key}'),
                      tooltip: '改名',
                      onPressed: () => _rename(context, ref, entry.key),
                      icon: const Icon(Icons.edit_outlined),
                      iconSize: AppTheme.iconMd,
                    ),
                    IconButton(
                      key: ValueKey<String>('tag-delete-${entry.key}'),
                      tooltip: '删除',
                      onPressed: () => _delete(context, ref, entry),
                      icon: const Icon(Icons.delete_outline_rounded),
                      iconSize: AppTheme.iconMd,
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    String from,
  ) async {
    final String? next = await _askName(
      context,
      title: '给「$from」改个名',
      initial: from,
      confirmLabel: '改名',
    );
    if (next == null || !context.mounted) return;
    if (next == from) return;

    final int changed = await ref
        .read(transactionDaoProvider)
        .renameTag(from, next, writeLog: true);
    if (!context.mounted) return;
    // 改名会 bump ledgerRevision（DAO 之后由 provider 层统一触发），
    // 这里只负责把结果说清楚：改了几笔比「成功」有用得多。
    ref.invalidate(tagCountsProvider);
    AppToast.info(context, changed == 0 ? '没有流水挂着这个标签' : '已改 $changed 笔');
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    MapEntry<String, int> entry,
  ) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        key: const ValueKey<String>('tag-delete-dialog'),
        title: const Text('删掉这个标签？'),
        content: Text(
          '「${entry.key}」会从 ${entry.value} 笔流水上摘掉。'
          '金额、分类、账户都不动，只是不再带这个标签。',
        ),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('tag-delete-cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const ValueKey<String>('tag-delete-ok'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;

    final int changed = await ref
        .read(transactionDaoProvider)
        .deleteTag(entry.key, writeLog: true);
    if (!context.mounted) return;
    ref.invalidate(tagCountsProvider);
    AppToast.info(context, changed == 0 ? '已经没有了' : '已从 $changed 笔上摘掉');
  }

  /// 改名用的输入弹层。
  ///
  /// 不用 showDialog + TextField 的组合：对话框在系统键盘弹起时会被
  /// 顶上去一半，而这里的输入框是唯一的焦点。用底部弹层，键盘从下面
  /// 顶上来，输入框和按钮都在它上面。
  ///
  /// 输入框的 controller 交给 [_TagNameSheet] 自己持有。早先是在这里
  /// 建一个 controller 再 `.whenComplete(controller.dispose)` —— 那一句
  /// 在 pop 的**同一帧**就跑了，而弹层还要演退场动画，退场期间 TextField
  /// 会重建一次，于是撞上 `A TextEditingController was used after being
  /// disposed.`。controller 的生命周期必须跟 State 走，不能跟 future 走。
  Future<String?> _askName(
    BuildContext context, {
    required String title,
    required String initial,
    required String confirmLabel,
  }) {
    return showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext _) => _TagNameSheet(
        title: title,
        initial: initial,
        confirmLabel: confirmLabel,
      ),
    );
  }
}

/// 改名弹层本体。
///
/// 独立成一个 StatefulWidget 的唯一理由是它需要一个能在弹层真正被移除时
/// 才释放的 TextEditingController —— 放在调用方，生命周期就是「future 完成」，
/// 那是退场动画的开始，不是结束。
class _TagNameSheet extends StatefulWidget {
  const _TagNameSheet({
    required this.title,
    required this.initial,
    required this.confirmLabel,
  });

  final String title;
  final String initial;
  final String confirmLabel;

  @override
  State<_TagNameSheet> createState() => _TagNameSheetState();
}

class _TagNameSheetState extends State<_TagNameSheet> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final String v = _controller.text.trim();
    if (v.isEmpty) return;
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Container(
        key: const ValueKey<String>('tag-rename-sheet'),
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        // 【V23 / P4】顶沿一道微拟态高光，与概览卡同一套语言。
        decoration: AppTheme.sheetDecoration(theme.colorScheme),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              widget.title,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('tag-rename-field'),
              controller: _controller,
              autofocus: true,
              maxLength: 12,
              textInputAction: TextInputAction.done,
              style: theme.textTheme.bodyMedium,
              decoration: InputDecoration(
                counterText: '',
                isDense: true,
                filled: true,
                fillColor: AppTheme.insetFill(theme.colorScheme),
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
                  borderSide: BorderSide(
                    color: theme.colorScheme.primary,
                    width: 1.5,
                  ),
                ),
              ),
              onSubmitted: (String _) => _submit(),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey<String>('tag-rename-confirm'),
                onPressed: _submit,
                child: Text(widget.confirmLabel),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
