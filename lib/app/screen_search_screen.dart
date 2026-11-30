import 'package:flutter/material.dart';

import '../../../app/config/app_theme.dart';
import '../../../app/nav_registry.dart';

/// 全应用搜索页（V14 / P2-1）。
///
/// 【为什么要有这一页】抽屉只放五个高频入口，剩下的十几页藏在二级页里。
/// 想找「标签管理」得记住它在「分类、账户与项目」下面 —— 而用户记的是
/// 功能名，不是目录结构。搜索框把「记住路径」换成「想起名字就行」。
///
/// 【为什么搜索页和抽屉里的搜索框是两个东西】抽屉里的输入框只做跳转，
/// 敲字后把关键词带进这一页（还有键盘收起、路由切换两件事要处理）；
/// 这一页自己也有输入框，是因为从抽屉进来之后用户往往会改主意。
/// 两处共用 [kNavEntries] 这一份清单，不重复实现匹配逻辑。
class ScreenSearchScreen extends StatefulWidget {
  const ScreenSearchScreen({super.key, this.initialQuery = ''});

  final String initialQuery;

  static Future<void> push(BuildContext context, {String initialQuery = ''}) {
    return Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext _) =>
            ScreenSearchScreen(initialQuery: initialQuery),
      ),
    );
  }

  @override
  State<ScreenSearchScreen> createState() => _ScreenSearchScreenState();
}

class _ScreenSearchScreenState extends State<ScreenSearchScreen> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialQuery);
  late String _query = widget.initialQuery;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    final String next = value.trim();
    if (next == _query) {
      return;
    }
    setState(() => _query = next);
  }

  Future<void> _open(NavEntry entry) async {
    // 先 pop 再跳：和抽屉同一套理由 —— 顺序反了会看到新页面先出现、
    // 搜索页后消失，两层动画叠在一起。
    final NavigatorState navigator = Navigator.of(context);
    navigator.pop();
    await entry.open(navigator.context);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final List<NavEntry> hits = kNavEntries
        .where((NavEntry e) => e.matches(_query))
        .toList(growable: false);

    // 按分组排：搜索结果是「一堆同名同权的行」时，分组标题是唯一
    // 能让人快速定位的锚点。空查询时不分组（顺序就是清单顺序）。
    final List<String> groups = <String>[];
    for (final NavEntry e in hits) {
      if (!groups.contains(e.group)) {
        groups.add(e.group);
      }
    }

    return Scaffold(
      key: const ValueKey<String>('screen-search'),
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          key: const ValueKey<String>('screen-search-field'),
          controller: _controller,
          autofocus: widget.initialQuery.isEmpty,
          textInputAction: TextInputAction.search,
          onChanged: _onChanged,
          decoration: InputDecoration(
            hintText: '搜索功能，比如「备份」「分类」「动效」',
            border: InputBorder.none,
            hintStyle: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
          style: theme.textTheme.bodyLarge,
        ),
        actions: <Widget>[
          if (_query.isNotEmpty)
            IconButton(
              key: const ValueKey<String>('screen-search-clear'),
              icon: const Icon(Icons.close_rounded, size: 20),
              tooltip: '清空',
              onPressed: () {
                _controller.clear();
                _onChanged('');
              },
            ),
        ],
      ),
      body: hits.isEmpty
          ? _NoHit(query: _query)
          : ListView(
              key: const ValueKey<String>('screen-search-body'),
              padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
              children: <Widget>[
                for (final String group in groups) ...<Widget>[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 4),
                    child: Text(
                      group,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  for (final NavEntry e in hits.where(
                    (NavEntry x) => x.group == group,
                  ))
                    _ResultRow(entry: e, onTap: () => _open(e)),
                ],
              ],
            ),
    );
  }
}

class _ResultRow extends StatelessWidget {
  const _ResultRow({required this.entry, required this.onTap});

  final NavEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return InkWell(
      key: ValueKey<String>('screen-search-' + entry.id),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
              child: Icon(entry.icon, size: 17, color: scheme.onSurfaceVariant),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    entry.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 1),
                  Text(
                    entry.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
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

class _NoHit extends StatelessWidget {
  const _NoHit({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Center(
      key: const ValueKey<String>('screen-search-empty'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(
              Icons.search_off_rounded,
              size: 40,
              color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 12),
            Text(
              '没有叫「' + query + '」的功能',
              style: theme.textTheme.bodyMedium,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text(
              '试试「备份」「分类」「预算」这类词',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
