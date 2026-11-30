import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../projects/data/models/project_model.dart';
import '../../../projects/presentation/providers/project_providers.dart';
import '../../data/models/account_model.dart';
import '../../data/models/category_model.dart';
import '../../data/models/transaction_model.dart';
import '../../domain/transaction_filter.dart';
import '../providers/account_providers.dart';
import '../providers/category_providers.dart';
import '../providers/filter_providers.dart';

/// 流水多维筛选面板（指令 22 二①）。
///
/// 【为什么是底部弹层而不是整页】筛选是「在列表上叠加条件」的动作，
/// 用户需要一边调条件一边看见下面的列表还剩多少笔。整页跳转会把列表
/// 完全遮住，改完才知道筛出来什么，来来回回。
///
/// 【为什么点「应用」才生效而不是即时】即时生效每次勾选都要重查一遍库，
/// 用户在勾三个分类时会看到列表闪三次；而且中途的中间态（只勾了一个分类）
/// 并不是他想要的结果。
///
/// 【为什么分组可折叠】七组全常驻展开时，面板要滚三屏才够到「应用筛选」，
/// 而绝大多数人一次只改一个维度。现在默认只展开「收支类型」与「时间范围」
/// 两组高频项，其余折叠成一行标题 + 已选个数；顶部再加一条已选条件汇总，
/// 任何一个条件都能就地 × 掉，不必先找到它属于哪一组。
class TransactionFilterSheet extends ConsumerStatefulWidget {
  const TransactionFilterSheet({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (BuildContext _) => const TransactionFilterSheet(),
    );
  }

  @override
  ConsumerState<TransactionFilterSheet> createState() =>
      _TransactionFilterSheetState();
}

class _TransactionFilterSheetState
    extends ConsumerState<TransactionFilterSheet> {
  late TransactionFilter _draft = ref.read(transactionFilterProvider);
  late final TextEditingController _keyword =
      TextEditingController(text: _draft.keyword ?? '');
  late final TextEditingController _min = TextEditingController(
    text: _draft.minAmountCents == null
        ? ''
        : Money.formatCents(_draft.minAmountCents!),
  );
  late final TextEditingController _max = TextEditingController(
    text: _draft.maxAmountCents == null
        ? ''
        : Money.formatCents(_draft.maxAmountCents!),
  );

  /// 打开面板时把「已有值的分组」补进展开态。
  ///
  /// 展开态本身存在 [filterExpandedGroupsProvider] 里（V5 三①）：
  /// 关掉面板再打开，上次展开的那几组还在 —— 多维筛选是来回调的，
  /// 每关一次就折回去等于每次调维度都要重新点开。
  ///
  /// 这里只在 initState 补一次「有值但没展开」的组，不在 build 里补：
  /// 用户手动折起一个仍有值的组，是明确的意思（他不想看那一组），
  /// 每帧再给他展开回来就成了斗气。
  void _revealGroupsWithValue() {
    final Set<String> open = <String>{};
    if (_draft.minAmountCents != null || _draft.maxAmountCents != null) {
      open.add('amount');
    }
    if (_draft.trimmedKeyword != null) open.add('keyword');
    if (_draft.projectIds.isNotEmpty || _draft.onlyPersonal) {
      open.add('project');
    }
    if (_draft.accountIds.isNotEmpty) open.add('account');
    if (_draft.categoryIds.isNotEmpty) open.add('category');
    ref.read(filterExpandedGroupsProvider.notifier).reveal(open);
  }

  /// 输入框是唯一不经过 setState 的入口：用户敲字时 _draft 必须跟着变，
  /// 否则顶部的已选汇总和分组角标要等点「应用」才更新。
  @override
  void initState() {
    super.initState();
    _keyword.addListener(_onKeywordInput);
    _min.addListener(_onAmountInput);
    _max.addListener(_onAmountInput);
    // 必须等首帧之后：Riverpod 不允许在 initState（build 期）改 provider，
    // 面板第一帧只读展开态就够了，展开哪几组晚一帧没人看得出。
    WidgetsBinding.instance.addPostFrameCallback(
      (Duration _) => _revealGroupsWithValue(),
    );
  }

  void _onKeywordInput() {
    final String next = _keyword.text.trim();
    final String? current = _draft.trimmedKeyword;
    if (next == (current ?? '')) return;
    setState(
      () => _draft = _draft.copyWith(keyword: next.isEmpty ? null : next),
    );
  }

  void _onAmountInput() {
    final int? low = _parseCents(_min.text);
    final int? high = _parseCents(_max.text);
    if (low == _draft.minAmountCents && high == _draft.maxAmountCents) return;
    setState(
      () => _draft = _draft.copyWith(
        minAmountCents: low,
        maxAmountCents: high,
      ),
    );
  }

  @override
  void dispose() {
    _keyword.removeListener(_onKeywordInput);
    _min.removeListener(_onAmountInput);
    _max.removeListener(_onAmountInput);
    _keyword.dispose();
    _min.dispose();
    _max.dispose();
    super.dispose();
  }

  /// 输入框已经通过 listener 实时写进 _draft，这里直接交出去即可。
  void _apply() {
    ref.read(transactionFilterProvider.notifier).setFilter(_draft);
    Navigator.of(context).pop();
  }

  void _reset() {
    // 只清条件，不动展开态：清完之后「我习惯看哪几组」还是同一个答案。
    setState(() => _draft = const TransactionFilter());
    // 控制器要在草稿清空之后再清：listener 看到「新值 == 当前值」
    // 会提前返回，不会把刚清空的草稿又写回去。
    _keyword.clear();
    _min.clear();
    _max.clear();
  }

  static int? _parseCents(String raw) {
    final String text = raw.trim();
    if (text.isEmpty) return null;
    final double? yuan = double.tryParse(text);
    if (yuan == null) return null;
    return Money.fromYuan(yuan);
  }

  void _toggleGroup(String groupId) {
    ref.read(filterExpandedGroupsProvider.notifier).toggle(groupId);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final List<CategoryModel> categories =
        ref.watch(categoryListNotifierProvider).maybeWhen(
              data: (List<CategoryModel> all) => all,
              orElse: () => const <CategoryModel>[],
            );
    final List<AccountModel> accounts =
        ref.watch(accountListNotifierProvider).maybeWhen(
              data: (List<AccountModel> all) => all,
              orElse: () => const <AccountModel>[],
            );
    final List<ProjectModel> projects =
        ref.watch(projectListNotifierProvider).maybeWhen(
              data: (List<ProjectModel> all) => all,
              orElse: () => const <ProjectModel>[],
            );

    return Container(
      key: const ValueKey<String>('filter-sheet'),
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.86,
      ),
      // 【V23 / P4】顶沿一道微拟态高光（[AppTheme.sheetDecoration]）。
      //
      // 【为什么这里不做真玻璃】这个面板浮在 modal barrier 之上 —— 背后
      // 是「被压暗 32% 的页面」，本来就接近一块纯色。对它做 BackdropFilter
      // 只能把一块均匀的暗色再糊一遍，视觉上什么都不会变，白付一次
      // saveLayer（面板面积还不小）。真玻璃只在「底下有东西在动」的地方
      // 才成立：底栏、提示条。
      //
      // 高光走 decoration 而不是叠一层 Widget：面板高矮差很大，按比例给
      // 高光才不会被矮面板吃掉三分之一，调用方也不用自己算像素。
      decoration: AppTheme.sheetDecoration(scheme),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(height: 10),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: scheme.outlineVariant,
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 10, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '筛选流水',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    key: const ValueKey<String>('filter-reset'),
                    onPressed: _reset,
                    child: const Text('重置'),
                  ),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
                children: <Widget>[
                  _conditionSummary(context, accounts, categories, projects),
                  _group(
                    context,
                    groupId: 'type',
                    title: '收支类型',
                    count: _draft.type == null ? 0 : 1,
                    body: <Widget>[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          _chip(
                            context,
                            itemKey: 'filter-type-all',
                            label: '全部',
                            selected: _draft.type == null,
                            onTap: () => setState(
                              () => _draft = _draft.copyWith(type: null),
                            ),
                          ),
                          _chip(
                            context,
                            itemKey: 'filter-type-expense',
                            label: '支出',
                            selected: _draft.type == TransactionType.expense,
                            onTap: () => setState(
                              () => _draft = _draft.copyWith(
                                type: TransactionType.expense,
                              ),
                            ),
                          ),
                          _chip(
                            context,
                            itemKey: 'filter-type-income',
                            label: '收入',
                            selected: _draft.type == TransactionType.income,
                            onTap: () => setState(
                              () => _draft = _draft.copyWith(
                                type: TransactionType.income,
                              ),
                            ),
                          ),
                          _chip(
                            context,
                            itemKey: 'filter-type-transfer',
                            label: '转账',
                            selected: _draft.type == TransactionType.transfer,
                            onTap: () => setState(
                              () => _draft = _draft.copyWith(
                                type: TransactionType.transfer,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  _group(
                    context,
                    groupId: 'date',
                    title: '时间范围',
                    count: _draft.startDate == null ? 0 : 1,
                    body: <Widget>[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          _chip(
                            context,
                            itemKey: 'filter-date-any',
                            label: '不限',
                            selected: _draft.startDate == null,
                            onTap: () => setState(
                              () => _draft = _draft.copyWith(
                                startDate: null,
                                endDate: null,
                              ),
                            ),
                          ),
                          _chip(
                            context,
                            itemKey: 'filter-date-this-month',
                            label: '本月',
                            selected: _isThisMonth(),
                            onTap: () =>
                                setState(() => _draft = _monthRange(0)),
                          ),
                          _chip(
                            context,
                            itemKey: 'filter-date-last-month',
                            label: '上月',
                            selected: _isLastMonth(),
                            onTap: () =>
                                setState(() => _draft = _monthRange(-1)),
                          ),
                          // 自定义的胶囊只写「自定义」，不再随区间变长：
                          // label 一长就换行，Wrap 里整排胶囊跟着重排，
                          // 手指还没抬起来按钮就跑到别处去了。真正的
                          // 日期落在下面单独一行，可点可改。
                          _chip(
                            context,
                            itemKey: 'filter-date-custom',
                            label: '自定义',
                            selected: _isCustomRange(),
                            onTap: _pickRange,
                          ),
                        ],
                      ),
                      if (_isCustomRange())
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: _customRangeRow(context),
                        ),
                    ],
                  ),
                  _group(
                    context,
                    groupId: 'amount',
                    title: '金额区间（元）',
                    count: (_draft.minAmountCents != null ||
                            _draft.maxAmountCents != null)
                        ? 1
                        : 0,
                    body: <Widget>[
                      Row(
                        children: <Widget>[
                          Expanded(
                            child: _numberField(
                              controller: _min,
                              hint: '最小',
                              itemKey: 'filter-min-amount',
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Text('—'),
                          ),
                          Expanded(
                            child: _numberField(
                              controller: _max,
                              hint: '最大',
                              itemKey: 'filter-max-amount',
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  _group(
                    context,
                    groupId: 'keyword',
                    title: '关键词（备注 / 标签）',
                    count: _draft.trimmedKeyword == null ? 0 : 1,
                    body: <Widget>[
                      TextField(
                        key: const ValueKey<String>('filter-keyword'),
                        controller: _keyword,
                        decoration: const InputDecoration(
                          hintText: '例如：进货',
                          isDense: true,
                        ),
                      ),
                    ],
                  ),
                  _group(
                    context,
                    groupId: 'project',
                    title: '归属',
                    count: _draft.projectIds.length +
                        (_draft.onlyPersonal ? 1 : 0),
                    body: <Widget>[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          _chip(
                            context,
                            itemKey: 'filter-project-personal',
                            label: '个人日常',
                            selected: _draft.onlyPersonal,
                            checkable: true,
                            onTap: () => setState(
                              () => _draft = _draft.copyWith(
                                onlyPersonal: !_draft.onlyPersonal,
                                projectIds: const <String>{},
                              ),
                            ),
                          ),
                          for (final ProjectModel project in projects)
                            _chip(
                              context,
                              itemKey: 'filter-project-${project.id}',
                              label: project.name,
                              selected: _draft.projectIds.contains(project.id),
                              checkable: true,
                              onTap: () => setState(
                                () => _draft = _draft.copyWith(
                                  onlyPersonal: false,
                                  projectIds: _toggle(
                                    _draft.projectIds,
                                    project.id,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  _group(
                    context,
                    groupId: 'account',
                    title: '账户',
                    count: _draft.accountIds.length,
                    body: <Widget>[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final AccountModel account in accounts)
                            _chip(
                              context,
                              itemKey: 'filter-account-${account.id}',
                              label: account.name,
                              selected: _draft.accountIds.contains(account.id),
                              checkable: true,
                              onTap: () => setState(
                                () => _draft = _draft.copyWith(
                                  accountIds: _toggle(
                                    _draft.accountIds,
                                    account.id,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                  _group(
                    context,
                    groupId: 'category',
                    title: '分类',
                    count: _draft.categoryIds.length,
                    body: <Widget>[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final CategoryModel category in categories)
                            _chip(
                              context,
                              itemKey: 'filter-category-${category.id}',
                              label: category.name,
                              selected:
                                  _draft.categoryIds.contains(category.id),
                              checkable: true,
                              onTap: () => setState(
                                () => _draft = _draft.copyWith(
                                  categoryIds: _toggle(
                                    _draft.categoryIds,
                                    category.id,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      key: const ValueKey<String>('filter-cancel'),
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      key: const ValueKey<String>('filter-apply'),
                      onPressed: _apply,
                      child: Text(
                        _draft.activeCount == 0
                            ? '应用筛选'
                            : '应用筛选 · ${_draft.activeCount} 项',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 顶部「已选条件」汇总：每个生效条件一个可 × 掉的胶囊。
  ///
  /// 分组折叠之后，条件可能藏在一个收起来的组里；这条汇总让用户
  /// 一眼看见「现在到底在筛什么」，并且不用展开就能撤掉任意一条。
  Widget _conditionSummary(
    BuildContext context,
    List<AccountModel> accounts,
    List<CategoryModel> categories,
    List<ProjectModel> projects,
  ) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final List<Widget> tags = <Widget>[];

    void add(String id, String label, VoidCallback onRemove) {
      tags.add(_summaryChip(context, id: id, label: label, onRemove: onRemove));
    }

    final TransactionType? type = _draft.type;
    if (type != null) {
      add('type', _typeLabel(type), () {
        setState(() => _draft = _draft.copyWith(type: null));
      });
    }
    if (_draft.startDate != null) {
      final String label =
          _isThisMonth() ? '本月' : (_isLastMonth() ? '上月' : _rangeText());
      add('date', label, () {
        setState(
            () => _draft = _draft.copyWith(startDate: null, endDate: null));
      });
    }
    if (_draft.minAmountCents != null || _draft.maxAmountCents != null) {
      add('amount', _amountLabel(), () {
        _min.clear();
        _max.clear();
        setState(
          () => _draft = _draft.copyWith(
            minAmountCents: null,
            maxAmountCents: null,
          ),
        );
      });
    }
    final String? keyword = _draft.trimmedKeyword;
    if (keyword != null) {
      add('keyword', '「$keyword」', () {
        _keyword.clear();
        setState(() => _draft = _draft.copyWith(keyword: null));
      });
    }
    if (_draft.onlyPersonal) {
      add('project-personal', '个人日常', () {
        setState(() => _draft = _draft.copyWith(onlyPersonal: false));
      });
    }
    for (final ProjectModel project in projects) {
      if (!_draft.projectIds.contains(project.id)) continue;
      add('project-${project.id}', project.name, () {
        setState(
          () => _draft = _draft.copyWith(
            projectIds: _toggle(_draft.projectIds, project.id),
          ),
        );
      });
    }
    for (final AccountModel account in accounts) {
      if (!_draft.accountIds.contains(account.id)) continue;
      add('account-${account.id}', account.name, () {
        setState(
          () => _draft = _draft.copyWith(
            accountIds: _toggle(_draft.accountIds, account.id),
          ),
        );
      });
    }
    for (final CategoryModel category in categories) {
      if (!_draft.categoryIds.contains(category.id)) continue;
      add('category-${category.id}', category.name, () {
        setState(
          () => _draft = _draft.copyWith(
            categoryIds: _toggle(_draft.categoryIds, category.id),
          ),
        );
      });
    }

    if (tags.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(2, 6, 2, 2),
        child: Text(
          '还没有任何条件，下面按需要展开一组',
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
            letterSpacing: 0.2,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 6, 0, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
            child: Text(
              '已选 ${tags.length} 项',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.4,
              ),
            ),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: tags),
        ],
      ),
    );
  }

  Widget _summaryChip(
    BuildContext context, {
    required String id,
    required String label,
    required VoidCallback onRemove,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return InkWell(
      key: ValueKey<String>('filter-summary-$id'),
      borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      onTap: onRemove,
      child: Container(
        height: 28,
        padding: const EdgeInsets.only(left: 10, right: 8),
        decoration: BoxDecoration(
          color: scheme.primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              label,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                  ),
            ),
            const SizedBox(width: 4),
            Icon(Icons.close_rounded, size: 14, color: scheme.primary),
          ],
        ),
      ),
    );
  }

  Widget _group(
    BuildContext context, {
    required String groupId,
    required String title,
    required int count,
    required List<Widget> body,
  }) {
    final bool expanded =
        ref.watch(filterExpandedGroupsProvider).contains(groupId);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _groupHeader(
          context,
          groupId: groupId,
          title: title,
          count: count,
          expanded: expanded,
        ),
        if (expanded) ...body,
      ],
    );
  }

  Widget _groupHeader(
    BuildContext context, {
    required String groupId,
    required String title,
    required int count,
    required bool expanded,
  }) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return InkWell(
      key: ValueKey<String>('filter-group-$groupId'),
      borderRadius: BorderRadius.circular(AppTheme.radiusField),
      onTap: () => _toggleGroup(groupId),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(2, 12, 2, 8),
        child: Row(
          children: <Widget>[
            Text(
              title,
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
                letterSpacing: 0.4,
              ),
            ),
            if (count > 0) ...<Widget>[
              const SizedBox(width: 6),
              Container(
                key: ValueKey<String>('filter-group-count-$groupId'),
                height: 18,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: scheme.primary.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
                child: Text(
                  '$count',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const Spacer(),
            Icon(
              expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ),
      ),
    );
  }

  /// 自定义区间单独一行：胶囊只写「自定义」，真正的日期落在这里。
  Widget _customRangeRow(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return InkWell(
      key: const ValueKey<String>('filter-custom-range-row'),
      borderRadius: BorderRadius.circular(AppTheme.radiusField),
      onTap: _pickRange,
      child: Container(
        height: 40,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: AppTheme.raisedFill(scheme),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
        ),
        child: Row(
          children: <Widget>[
            Icon(
              Icons.event_outlined,
              size: 16,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _rangeText(),
                key: const ValueKey<String>('filter-custom-range-label'),
                style: theme.textTheme.bodySmall,
              ),
            ),
            Text(
              '修改',
              style: theme.textTheme.labelMedium?.copyWith(
                color: scheme.primary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _typeLabel(TransactionType type) {
    switch (type) {
      case TransactionType.expense:
        return '支出';
      case TransactionType.income:
        return '收入';
      case TransactionType.transfer:
        return '转账';
    }
  }

  String _amountLabel() {
    final int? low = _draft.minAmountCents;
    final int? high = _draft.maxAmountCents;
    if (low != null && high != null) {
      return '￥${Money.formatCents(low)}–￥${Money.formatCents(high)}';
    }
    if (low != null) return '≥ ￥${Money.formatCents(low)}';
    return '≤ ￥${Money.formatCents(high ?? 0)}';
  }

  static Set<String> _toggle(Set<String> current, String id) {
    final Set<String> next = Set<String>.of(current);
    if (!next.remove(id)) next.add(id);
    return next;
  }

  bool _isThisMonth() {
    final TransactionFilter f = _monthRange(0);
    return _draft.startDate == f.startDate && _draft.endDate == f.endDate;
  }

  bool _isLastMonth() {
    final TransactionFilter f = _monthRange(-1);
    return _draft.startDate == f.startDate && _draft.endDate == f.endDate;
  }

  bool _isCustomRange() =>
      _draft.startDate != null && !_isThisMonth() && !_isLastMonth();

  TransactionFilter _monthRange(int offset) {
    final DateTime now = DateTime.now();
    final DateTime start = DateTime(now.year, now.month + offset);
    final DateTime end = DateTime(start.year, start.month + 1);
    return _draft.copyWith(
      startDate: start.millisecondsSinceEpoch,
      endDate: end.millisecondsSinceEpoch - 1,
    );
  }

  String _rangeText() {
    if (_draft.startDate == null || _draft.endDate == null) return '选择日期';
    final DateTime s = DateTime.fromMillisecondsSinceEpoch(_draft.startDate!);
    final DateTime e = DateTime.fromMillisecondsSinceEpoch(_draft.endDate!);
    return '${s.year}/${s.month}/${s.day} – ${e.year}/${e.month}/${e.day}';
  }

  Future<void> _pickRange() async {
    final DateTime now = DateTime.now();
    final DateTimeRange? range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(now.year - 5),
      lastDate: DateTime(now.year + 1, 12, 31),
      initialDateRange: _draft.startDate != null && _draft.endDate != null
          ? DateTimeRange(
              start: DateTime.fromMillisecondsSinceEpoch(_draft.startDate!),
              end: DateTime.fromMillisecondsSinceEpoch(_draft.endDate!),
            )
          : null,
    );
    if (range == null || !mounted) return;
    final DateTime endExclusive =
        DateTime(range.end.year, range.end.month, range.end.day + 1);
    setState(() {
      _draft = _draft.copyWith(
        startDate:
            DateTime(range.start.year, range.start.month, range.start.day)
                .millisecondsSinceEpoch,
        endDate: endExclusive.millisecondsSinceEpoch - 1,
      );
    });
  }

  Widget _numberField({
    required TextEditingController controller,
    required String hint,
    required String itemKey,
  }) {
    return TextField(
      key: ValueKey<String>(itemKey),
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: <TextInputFormatter>[
        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
      ],
      decoration: InputDecoration(hintText: hint, isDense: true),
    );
  }

  Widget _chip(
    BuildContext context, {
    required String itemKey,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    bool checkable = false,
  }) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool showCheck = checkable && selected;
    // 【按压反馈（A4）】胶囊原先只有换色，手指按下去像按在一块贴纸上。
    // 0.94 比卡片类的 0.985 明显一档：小元件位移量小，缩得不够就看不出来。
    return PressableScale(
      scale: AppTheme.pressScaleSmall,
      child: InkWell(
        key: ValueKey<String>(itemKey),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        onTap: onTap,
        // 不要给这个 Container 加 alignment：带 alignment 的 Container
        // 会把父级的宽松约束吃满，在 Wrap 里每个胶囊就变成撑满一整行。
        // 居中是靠内部 Row 的 mainAxisSize.min 实现的。
        child: Container(
          height: 32,
          padding: EdgeInsets.only(left: showCheck ? 8 : 12, right: 12),
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.16)
                : AppTheme.raisedFill(scheme),
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            border: Border.all(
              color: selected ? scheme.primary : Colors.transparent,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (showCheck) ...<Widget>[
                Icon(Icons.check_rounded, size: 14, color: scheme.primary),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
