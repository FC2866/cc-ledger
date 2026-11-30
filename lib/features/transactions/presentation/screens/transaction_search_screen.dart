import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../data/models/transaction_model.dart';
import '../providers/search_providers.dart';
import '../widgets/transaction_list_view.dart';

/// 全账本搜索页（V7 一）。
///
/// 【为什么是独立页而不是顶栏里的下拉搜索框】首页顶栏下面是摘要卡、
/// 到期横幅、最近流水，行高都不高；把结果直接摊在首页会把这三块挤走，
/// 而且搜完返回时首页已经滚到别处。独立页有完整高度放结果、退出即恢复。
///
/// 【为什么用 push 而不是 showSearch】showSearch 的 SearchDelegate 会
/// 把整个 AppBar 换成它自己的输入框（自带一条半透明遮罩和一套固定样式），
/// 主题里的字体和圆角都不跟过来。这里要的是「同一个 AppBar，只是标题
/// 变成输入框」，自己写比改 SearchDelegate 便宜。
class TransactionSearchScreen extends ConsumerStatefulWidget {
  const TransactionSearchScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const TransactionSearchScreen(),
      ),
    );
  }

  @override
  ConsumerState<TransactionSearchScreen> createState() =>
      _TransactionSearchScreenState();
}

class _TransactionSearchScreenState
    extends ConsumerState<TransactionSearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    // 进页即聚焦：搜索页唯一的目的就是打字，让用户再点一次输入框
    // 是白收一次税。
    WidgetsBinding.instance.addPostFrameCallback((Duration _) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    // 搜索词由 searchKeywordProvider 的 autoDispose 收掉：页面 unmount 后
    // 没有监听者，Riverpod 自己把它释放掉，下次进来是空的。
    // 不能在这里写 ref.read(...).clear() —— dispose 阶段 element 已标记
    // disposed，读 ref 会抛 `Cannot use "ref" after the widget was disposed.`
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final String keyword = ref.watch(searchKeywordProvider);
    // 结果按当前词取：换一个词就是另一个 element，旧词的结果不会
    // 在两帧之间顶上来。
    final AsyncValue<List<TransactionModel>> async =
        ref.watch(searchResultsProvider(keyword));

    return Scaffold(
      key: const ValueKey<String>('search-screen'),
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const ValueKey<String>('search-field'),
          controller: _controller,
          focusNode: _focus,
          textInputAction: TextInputAction.search,
          style: theme.textTheme.bodyLarge,
          decoration: InputDecoration(
            hintText: '搜备注、金额、标签',
            border: InputBorder.none,
            isDense: true,
            hintStyle: theme.textTheme.bodyLarge?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
          onChanged: (String value) =>
              ref.read(searchKeywordProvider.notifier).set(value),
        ),
        actions: <Widget>[
          if (keyword.isNotEmpty)
            IconButton(
              key: const ValueKey<String>('search-clear'),
              tooltip: '清空',
              onPressed: () {
                _controller.clear();
                ref.read(searchKeywordProvider.notifier).clear();
                _focus.requestFocus();
              },
              icon: const Icon(Icons.close_rounded),
            ),
        ],
      ),
      body: keyword.trim().isEmpty
          ? const _SearchHint()
          : async.when(
              loading: () => const Center(
                key: ValueKey<String>('search-loading'),
                child: CircularProgressIndicator(),
              ),
              error: (Object error, StackTrace _) => Center(
                key: const ValueKey<String>('search-error'),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    '搜索失败：$error',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.error,
                    ),
                  ),
                ),
              ),
              data: (List<TransactionModel> rows) {
                if (rows.isEmpty) {
                  return EmptyStateWidget(
                    key: const ValueKey<String>('search-empty'),
                    icon: Icons.search_off_rounded,
                    title: '没找到「${keyword.trim()}」',
                    hint: '换个词试试：备注里的字、标签名、或者金额。',
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _ResultHeader(count: rows.length, keyword: keyword.trim()),
                    Expanded(
                      child: TransactionListView(
                        transactions: rows,
                        emptyTitle: '没找到匹配的流水',
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

/// 关键词为空时的引导。
///
/// 这里不放「最近搜索」：本地存储里没有这一项，为了一个引导语去加一张表
/// 或一段 SharedPreferences 不划算。改成一个说清楚「能搜什么」的提示，
/// 用户第一次就知道备注、标签、金额都在索引范围内。
class _SearchHint extends StatelessWidget {
  const _SearchHint();

  @override
  Widget build(BuildContext context) {
    return const EmptyStateWidget(
      key: ValueKey<String>('search-hint'),
      icon: Icons.manage_search_rounded,
      title: '搜点什么',
      hint: '备注、标签、金额都能搜。比如「进货」「房租」「68」。',
    );
  }
}

/// 结果条数。
///
/// 单独一行而不是塞进 AppBar：AppBar 里已经有输入框和一个清空按钮，
/// 再挂一个数字会把输入框压到只剩一百来像素，中文输入法的候选条
/// 一弹出来就看不见了。
class _ResultHeader extends StatelessWidget {
  const _ResultHeader({required this.count, required this.keyword});

  final int count;
  final String keyword;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      child: Text(
        '$count 笔 · 含「$keyword」',
        key: const ValueKey<String>('search-result-count'),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.labelMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
