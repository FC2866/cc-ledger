import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/export/csv_exporter.dart';
import '../../../../core/money.dart';
import '../../../../shared/widgets/month_stepper.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/utils/export_helper.dart';
import '../../../dashboard/presentation/providers/dashboard_providers.dart';
import '../../../projects/data/models/project_model.dart';
import '../../../projects/presentation/providers/project_providers.dart';
import '../../data/models/category_model.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/page_header.dart';
import '../../data/models/transaction_model.dart';
import '../../data/transaction_dao.dart';
import '../../domain/transaction_filter.dart';
import '../providers/filter_providers.dart';
import '../providers/transaction_providers.dart';
import '../widgets/batch_action_bar.dart';
import '../widgets/transaction_filter_sheet.dart';
import '../widgets/transaction_list_view.dart';
import 'add_transaction_screen.dart';

/// 流水明细页（指令 09，指令 22 二加多维筛选与批量处理）。
///
/// 与首页的区别：首页只给「最近 50 笔」的速览，这里是**全量**明细，
/// 带日期分组、左滑删除、点击编辑。列表本体在 [TransactionListView]，
/// 这个页面只负责 Scaffold、视角标题、筛选条和批量入口 ——
/// 把列表做成独立 Widget 才能脱离路由单独测试。
///
/// 【筛选与批量的关系】筛选改变「列表显示哪批」，批量改变「勾中的那批」。
/// 两者共用同一条流水查询：进批量模式后列表切到筛选结果，
/// 这样「筛出 11 月的进货，全部改归属」才是一个动作。
class TransactionListScreen extends ConsumerStatefulWidget {
  const TransactionListScreen({
    super.key,
    this.embedded = false,
    this.linkedStartMs,
    this.linkedEndMs,
  });

  /// 是否作为 [HomeShell] 的一个 tab 显示（V15）。
  ///
  /// 嵌进去时不要返回箭头，页头换成 34 号大标题 + 「N 笔 · 合计」副标题；
  /// 单独 push（从复盘排行、从抽屉、从搜索页跳过来）时保持原来的 AppBar。
  final bool embedded;

  /// 由外部（复盘页的月份/年份口径）指定的区间，V53。
  ///
  /// 嵌进复盘页第四段时，那一段的月份不再是流水页自己那条「全部时间」，
  /// 而是跟上面三段共用的那一个 —— 页头写 2026 年 12 月，列表就不能还在
  /// 显示全部时间。所以区间由外面给，这里只负责把它落到筛选器上。
  ///
  /// 单独打开流水页时这两个都是 null，月份条照旧自己管。
  final int? linkedStartMs;
  final int? linkedEndMs;

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const TransactionListScreen(),
      ),
    );
  }

  @override
  ConsumerState<TransactionListScreen> createState() =>
      _TransactionListScreenState();
}

class _TransactionListScreenState extends ConsumerState<TransactionListScreen> {
  /// 是否在批量模式（V53 从 State 提到 provider）。
  ///
  /// 【为什么必须提出来】原来它是这个 State 的字段，注释写着「离开这一页
  /// 就该退出批量模式」—— 可这一页嵌在 IndexedStack 里，切 tab 只换 index，
  /// State 不销毁，dispose 永远不跑，那句注释从来没兑现过。于是「点全选
  /// 再切到别的页」时选中集合还在，壳层按「集合非空」收起悬浮底栏，
  /// 切到哪都看不到导航栏，只有回流水点一次退出才恢复。
  ///
  /// 提到 provider 之后壳层能直接读到它，切页时一次清干净（见
  /// [BatchModeNotifier.exit]）。
  bool get _batchMode => ref.watch(batchModeProvider);

  void _enterBatch() => ref.read(batchModeProvider.notifier).set(true);

  void _exitBatch() => ref.read(batchModeProvider.notifier).exit();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncLinkedRange());
  }

  @override
  void didUpdateWidget(covariant TransactionListScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.linkedStartMs != widget.linkedStartMs ||
        oldWidget.linkedEndMs != widget.linkedEndMs) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _syncLinkedRange());
    }
  }

  /// 把复盘页给的口径落到筛选器上（V53）。
  ///
  /// 放在 postFrame 而不是 build 里：build 期间改 provider 会触发
  /// 「build 中修改状态」的断言。也只在真的不一致时才写，避免每次
  /// 重建都发一次 setFilter 把列表打回加载态。
  void _syncLinkedRange() {
    final int? start = widget.linkedStartMs;
    final int? end = widget.linkedEndMs;
    if (!mounted || start == null || end == null) return;
    final TransactionFilter filter = ref.read(transactionFilterProvider);
    if (filter.startDate == start && filter.endDate == end) return;
    ref.read(transactionFilterProvider.notifier).setFilter(
          filter.copyWith(startDate: start, endDate: end),
        );
  }

  @override
  Widget build(BuildContext context) {
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    // 【月份口径（V14 / P0-2）】月份不另存一个 DateTime，就落在
    // TransactionFilter 的 startDate/endDate 上 —— 首页跟 dashboardMonthProvider、
    // 复盘跟 analyticsMonthProvider、流水再存第三份的话，三处迟早对不上
    // （V3 方案 258 行记的就是这个坑）。这里只负责把「正好一个月」的区间
    // 反解回 DateTime，好让步进器显示得出来。
    final DateTime? month = _monthOfFilter(filter);
    // 除了月份之外还有别的条件吗？只有月份时不该再出一条「匹配 N 笔」的
    // 筛选摘要 —— 那一行和下面的计数条说的是同一个数。
    final bool hasOtherConditions =
        filter.activeCount > (month == null ? 0 : 1);
    final bool filtered = !filter.isEmpty;
    final AsyncValue<List<TransactionModel>> async = filtered
        ? ref.watch(filteredTransactionsProvider)
        : ref.watch(transactionListNotifierProvider);
    final Set<String> selected = ref.watch(batchSelectionProvider);

    final List<TransactionModel> rows =
        async.valueOrNull ?? const <TransactionModel>[];

    // 页头右侧的两个动作：筛选 + 批量。两套外壳共用同一批按钮，
    // 只有「放进 AppBar 的 actions」还是「放进 PageHeader 的 actions」不同。
    final Widget filterAction = IconButton(
      key: const ValueKey<String>('txlist-filter'),
      tooltip: filtered ? '筛选（已生效）' : '筛选',
      onPressed: () => TransactionFilterSheet.show(context),
      // 【V52】36×36 紧凑尺寸：这两颗图标现在有两种去处 —— 单独打开时在
      // AppBar 右侧，嵌进复盘页时挤进月份条那一行的右端。默认的 48 号
      // 点击框会把月份条撑高一行，看着像多出一条工具栏。
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      icon: Stack(
        clipBehavior: Clip.none,
        children: <Widget>[
          const Icon(Icons.filter_list_rounded),
          if (filtered)
            Positioned(
              right: -1,
              top: -1,
              child: Container(
                key: const ValueKey<String>('txlist-filter-dot'),
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
    final Widget batchAction = IconButton(
      key: const ValueKey<String>('txlist-batch'),
      tooltip: '批量操作',
      onPressed: rows.isEmpty ? null : _enterBatch,
      visualDensity: VisualDensity.compact,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints.tightFor(width: 36, height: 36),
      icon: const Icon(Icons.checklist_rounded),
    );

    if (widget.embedded) {
      return Scaffold(
        key: const ValueKey<String>('txlist-screen'),
        bottomNavigationBar: _batchMode
            ? BatchActionBar(
                filteredCount: filtered ? rows.length : null,
              )
            : null,
        body: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              // 【V52 为什么不再有 34 号「流水明细」】复盘页四个页签里，
              // 总览 / 明细 / 排行都直接从分段控件下面开始内容，只有流水
              // 这一格顶着一个 34 号大标题 —— 来回切页签时，这一格的内容
              // 比另外三格矮了整整一行标题，看着像另一个 App 的页面。
              //
              // 大标题在「单独打开流水页」时是必要的（那一屏没有分段控件，
              // 也没有别的地方写「你现在在哪」），所以只去掉嵌进壳里的这一份：
              // 月份条那一行接管它的位置，右侧补上筛选与批量两颗图标，
              // 一行读完「看的是哪个月 + 能做什么」。
              //
              // 批量模式保留页头：那一行要写「已选 N 笔」和退出 / 全选，
              // 信息量放不进月份条。
              if (_batchMode)
                PageHeader(
                  title: '已选 ' + selected.length.toString() + ' 笔',
                  subtitle: _embeddedSubtitle(rows, month),
                  leading: HeaderBackButton(
                    onPressed: _exitBatch,
                  ),
                  actions: <Widget>[
                    HeaderIconButton(
                      icon: Icons.select_all_rounded,
                      tooltip: '全选',
                      onPressed: rows.isEmpty
                          ? () {}
                          : () => ref
                              .read(batchSelectionProvider.notifier)
                              .selectAll(
                                  rows.map((TransactionModel t) => t.id)),
                    ),
                  ],
                ),
              Expanded(
                  child: _body(context, ref, filtered, async, rows, month,
                      hasOtherConditions, selected,
                      trailing: _batchMode
                          ? const <Widget>[]
                          : <Widget>[filterAction, batchAction])),
            ],
          ),
        ),
      );
    }

    return Scaffold(
      appBar: LedgerAppBar(
        title: _batchMode ? '已选 ' + selected.length.toString() + ' 笔' : '流水明细',
        subtitle: _embeddedSubtitle(rows, month),
        automaticallyImplyLeading: false,
        leading: _batchMode
            ? IconButton(
                key: const ValueKey<String>('txlist-exit-batch'),
                tooltip: '退出批量',
                onPressed: _exitBatch,
                icon: const Icon(Icons.close_rounded),
              )
            : null,
        actions: <Widget>[
          if (!_batchMode) ...<Widget>[
            // V5 三①：筛选标识从「数字角标」改成「一个小圆点」。
            // 数字原本表达「生效了几个条件」，但 AppBar 右边还有一个
            // 「N 笔 · 筛选中」，两个数字挨在一起，读的人分不清哪个是
            // 笔数哪个是条件数。圆点只回答「现在筛没筛」，具体几条
            // 条件在下面的汇总条里写清楚。
            IconButton(
              key: const ValueKey<String>('txlist-filter'),
              tooltip: filtered ? '筛选（已生效）' : '筛选',
              onPressed: () => TransactionFilterSheet.show(context),
              icon: Stack(
                clipBehavior: Clip.none,
                children: <Widget>[
                  const Icon(Icons.filter_list_rounded),
                  if (filtered)
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        key: const ValueKey<String>('txlist-filter-dot'),
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              key: const ValueKey<String>('txlist-batch'),
              tooltip: '批量操作',
              onPressed: rows.isEmpty ? null : _enterBatch,
              icon: const Icon(Icons.checklist_rounded),
            ),
          ],
          if (_batchMode)
            IconButton(
              key: const ValueKey<String>('txlist-select-all'),
              tooltip: '全选',
              onPressed: rows.isEmpty
                  ? null
                  : () => ref
                      .read(batchSelectionProvider.notifier)
                      .selectAll(rows.map((TransactionModel t) => t.id)),
              icon: const Icon(Icons.select_all_rounded),
            ),
        ],
      ),
      floatingActionButton: _batchMode
          ? null
          : FloatingActionButton(
              key: const ValueKey<String>('txlist-add'),
              tooltip: '记一笔',
              onPressed: () => AddTransactionScreen.push(context),
              child: const Icon(Icons.add_rounded),
            ),
      bottomNavigationBar: _batchMode
          ? BatchActionBar(
              // V5 三②：批量态下若还带着筛选，必须说清「改的是哪一批」。
              // 批量条只报选中笔数，看不出列表本来就只有筛出来的这些。
              filteredCount: filtered ? rows.length : null,
            )
          : null,
      body: SafeArea(
        top: false,
        child: _body(context, ref, filtered, async, rows, month,
            hasOtherConditions, selected,
            trailing: const <Widget>[]),
      ),
    );
  }

  /// 页头副标题：这一屏现在有多少笔、花多少、进多少（V15）。
  ///
  /// 以前这串数字长在列表上方那根 _MonthBar 里。嵌进壳之后页头本来就要
  /// 一行副标题（大标题下面空着会显得头重脚轻），把总数搬上来正好：
  /// 读者一眼看到「2 笔 · 支出 ￥37.00」，比看到「今天」这种废话有用。
  String _embeddedSubtitle(List<TransactionModel> rows, DateTime? month) {
    if (rows.isEmpty) {
      return month == null ? '还没有流水' : month.month.toString() + ' 月还没有流水';
    }
    int expense = 0;
    int income = 0;
    for (final TransactionModel t in rows) {
      if (t.type == TransactionType.expense) {
        expense += t.amountCents;
      } else if (t.type == TransactionType.income) {
        income += t.amountCents;
      }
    }
    // 金额一律带 ￥：同屏下面的流水行写的是「-￥200.00」，这里若只写裸数字
    // （「3 笔 · 支出 600.00」），读者得靠上下文猜单位。
    final StringBuffer sb = StringBuffer()
      ..write(rows.length)
      ..write(' 笔 · 支出 ￥')
      ..write(Money.formatCents(expense));
    if (income > 0) {
      sb
        ..write(' · 收入 ￥')
        ..write(Money.formatCents(income));
    }
    return sb.toString();
  }

  /// 列表的留白。
  ///
  /// 【V53 / 为什么联动时多出左右 16】复盘页另外三段都在一个左右各 16 的
  /// ListView 里，只有流水这一格是全宽的：行本身（TransactionTile）左右
  /// 各 16，而批量行的选中底色、日期分组线都是铺满整宽的。于是切到流水时
  /// 内容比刚才宽了 32，看起来像「点一下放大了一截」。联动时补上同样的
  /// 16，四段就对得齐了。
  EdgeInsets get _listPadding => EdgeInsets.fromLTRB(
        widget.linkedStartMs != null ? 16 : 0,
        0,
        widget.linkedStartMs != null ? 16 : 0,
        _batchMode ? 16 : 96,
      );

  /// 列表主体：月份条 + 筛选汇总条 + 流水（V15 从两个外壳里抽出来共用）。
  ///
  /// 抽出来之前这段在 `body:` 里直接写了 100 行，加第二套外壳（嵌进 tab）
  /// 就得整段复制一遍 —— 复制的那份迟早会跟原件跑偏。
  Widget _body(
    BuildContext context,
    WidgetRef ref,
    bool filtered,
    AsyncValue<List<TransactionModel>> async,
    List<TransactionModel> rows,
    DateTime? month,
    bool hasOtherConditions,
    Set<String> selected, {
    List<Widget> trailing = const <Widget>[],
  }) {
    final TransactionFilter filter = ref.watch(transactionFilterProvider);
    return Column(
      children: <Widget>[
        // V5 二①：笔数从 AppBar 挪到这里。
        // AppBar 里塞着标题 + 两个图标 + 一段计数，320 窄屏上标题会被
        // 压成「流水…」；而这个数字本身不是操作，只是背景信息 ——
        // 它该跟列表待在一起，不该跟按钮抢那一行。
        // 【月份切换 + 当月合计（V14 / P0-2）】改之前这一行只报
        // 「N 笔 · 哪个视角」：全量笔数、不分月，也没有合计。翻旧账时
        // 想知道「11 月花了多少」只能去复盘页 —— 而复盘页看的是分类，
        // 不是那几笔账本身。
        //
        // 默认值是「全部时间」而不是当月：这一页的主要用途是翻旧账，
        // 一进来就锁死当月，会让人以为别的月份的数据没了。
        _MonthBar(
          month: month,
          rows: rows,
          scopeLabel: _scopeLabel(ref.watch(activeLedgerScopeProvider)),
          showCount: !hasOtherConditions,
          // 【V52】嵌入时页头没了，合计不能再指望它 —— 原来这里写的是
          // `!widget.embedded`，页头一撤就成了「笔数、支出、收入」全不见。
          // 现在合计固定回到月份条这一行，两种外壳读到的信息一样。
          showTotals: true,
          trailing: trailing,
          // 【V53】口径由外面给时，这一条不再画自己的月份步进器。
          linked: widget.linkedStartMs != null,
          onPrev: () => _shiftMonth(-1),
          onNext: () => _shiftMonth(1),
          onReset: () => ref.read(transactionFilterProvider.notifier).clear(),
        ),
        if (hasOtherConditions)
          _FilterSummaryBar(
            filter: filter,
            count: rows.length,
            // 按月模式下日期段已经在上面那行步进器里说了，
            // describe() 再吐一遍「12/01 至 12/31」就是同一件事说两次。
            // 传 null 让它退回「起点 / 终点」—— 那两段只在日期是
            // 用户手选的时候才有意义，而按月模式不是手选的。
            parts: filter.describe(
              categoryName: (String id) =>
                  ref.read(categoryMapProvider)[id]?.name,
              accountName: (String id) => ref.read(accountNameMapProvider)[id],
              projectName: (String id) =>
                  ref.read(projectListNotifierProvider).maybeWhen(
                        data: (List<ProjectModel> all) => all
                            .where((ProjectModel p) => p.id == id)
                            .map((ProjectModel p) => p.name)
                            .firstOrNull,
                        orElse: () => null,
                      ),
              dateLabel: month == null ? _shortDate : null,
            ),
            onClear: () => ref.read(transactionFilterProvider.notifier).clear(),
            onExport: () => _exportCsv(rows),
          ),
        Expanded(
          child: filtered
              ? async.when(
                  loading: () => const Center(
                    key: ValueKey<String>('txlist-loading'),
                    child: CircularProgressIndicator(),
                  ),
                  error: (Object error, StackTrace _) => Center(
                    key: const ValueKey<String>('txlist-error'),
                    child: Text('流水读取失败：' + error.toString()),
                  ),
                  data: (List<TransactionModel> data) => TransactionListView(
                    transactions: data,
                    batchMode: _batchMode,
                    selectedIds: selected,
                    onToggleSelected: (String id) =>
                        ref.read(batchSelectionProvider.notifier).toggle(id),
                    // 【空月份 ≠ 空账本（V14 / P0-2）】以前两种情况共用
                    // 一句「没有符合条件的流水」：翻到还没开始记账的月份，
                    // 看到的是「换个条件试试」，等于把「这个月本来就没有」
                    // 说成了「你筛错了」。空月份该给的出口是回到全部时间。
                    emptyTitle: month != null && !hasOtherConditions
                        ? month.month.toString() + ' 月没有流水'
                        : '没有符合条件的流水',
                    emptyHint: month != null && !hasOtherConditions
                        ? '这个月还没记账，或者看看别的月份'
                        : '换个条件，或者清掉筛选看看全部',
                    emptyActionLabel: month != null && !hasOtherConditions
                        ? '回到全部时间'
                        : '清掉筛选',
                    emptyActionIcon: month != null && !hasOtherConditions
                        ? Icons.all_inclusive_rounded
                        : Icons.filter_alt_off_rounded,
                    onEmptyAction: () =>
                        ref.read(transactionFilterProvider.notifier).clear(),
                    padding: _listPadding,
                  ),
                )
              : TransactionListView(
                  batchMode: _batchMode,
                  selectedIds: selected,
                  onToggleSelected: (String id) =>
                      ref.read(batchSelectionProvider.notifier).toggle(id),
                  padding: _listPadding,
                ),
        ),
      ],
    );
  }

  /// 把月份步进器的一次点击翻译成筛选区间的变化（V14 / P0-2）。
  ///
  /// [delta] 是月份增量（-1 / +1）。当前是「全部时间」时，往前翻从本月
  /// 开始算、往后翻也从本月开始算 —— 从「全部」直接跳到某个月必须有个锚点，
  /// 本月是唯一不让人意外的那个。
  void _shiftMonth(int delta) {
    final TransactionFilter filter = ref.read(transactionFilterProvider);
    final DateTime base = _monthOfFilter(filter) ?? DateTime.now();
    final DateTime next = DateTime(base.year, base.month + delta);
    ref.read(transactionFilterProvider.notifier).setFilter(
          filter.copyWith(
            startDate: next.millisecondsSinceEpoch,
            endDate:
                DateTime(next.year, next.month + 1).millisecondsSinceEpoch - 1,
          ),
        );
  }

  /// 按当前筛选结果导出 CSV（指令 22 四②）。
  Future<void> _exportCsv(List<TransactionModel> rows) async {
    if (rows.isEmpty) {
      AppToast.info(context, '当前没有可导出的流水');
      return;
    }
    try {
      // 名称字典直接复用首页那两个现成的 id→模型映射：
      // 它们已经 watch 了账户/分类列表，这里再查一次库是白跑。
      final Map<String, String> accountNames = ref.read(accountNameMapProvider);
      final Map<String, CategoryModel> categoryMap =
          ref.read(categoryMapProvider);
      final List<ProjectModel> projects =
          ref.read(projectListNotifierProvider).maybeWhen(
                data: (List<ProjectModel> all) => all,
                orElse: () => const <ProjectModel>[],
              );
      final String csv = CsvExporter.build(
        transactions: rows,
        accountNames: accountNames,
        categoryNames: <String, String>{
          for (final MapEntry<String, CategoryModel> e in categoryMap.entries)
            e.key: e.value.name,
        },
        projectNames: <String, String>{
          for (final ProjectModel project in projects) project.id: project.name,
        },
      );
      final String path = await ExportHelper.writeText(
        content: csv,
        fileName: CsvExporter.suggestFileName(
          startMs: rows.last.date,
          endMs: rows.first.date,
        ),
      );
      if (!mounted) return;
      AppToast.success(
        context,
        '已导出到 ' + path,
        actionLabel: '复制路径',
        onAction: () => ExportHelper.copyPath(path),
      );
    } catch (error) {
      if (!mounted) return;
      AppToast.error(context, '导出失败：' + error.toString());
    }
  }

  /// 筛选摘要里的日期写法：月/日就够，年份在流水场景里几乎总是今年。
  static String _shortDate(int ms) {
    final DateTime at = DateTime.fromMillisecondsSinceEpoch(ms);
    return at.month.toString() + '/' + at.day.toString();
  }

  static String _scopeLabel(LedgerScopeSelection selection) {
    return switch (selection.scope) {
      LedgerScope.personal => '个人日常',
      LedgerScope.all => '全盘',
      LedgerScope.project => '专项项目',
    };
  }
}

/// 把「正好一个月」的筛选区间反解回月份（V14 / P0-2）。
///
/// 只认严格对齐的区间：起点是某月 1 日 00:00:00.000、终点是次月 1 日
/// 减 1 毫秒。用户手选了 12/03 到 12/17 这种，[month] 是 null —— 那
/// 不是「在看某个月」，步进器不该假装是，翻页也不该从那天开始算。
DateTime? _monthOfFilter(TransactionFilter filter) {
  final int? start = filter.startDate;
  final int? end = filter.endDate;
  if (start == null || end == null) return null;
  final DateTime from = DateTime.fromMillisecondsSinceEpoch(start);
  if (from.day != 1 ||
      from.hour != 0 ||
      from.minute != 0 ||
      from.second != 0 ||
      from.millisecond != 0) {
    return null;
  }
  final DateTime next = DateTime(from.year, from.month + 1);
  if (end != next.millisecondsSinceEpoch - 1) return null;
  return DateTime(from.year, from.month);
}

/// 列表顶部的「看哪个月 + 这个月花了多少」。
///
/// 【V14 / P0-2】改之前这里只有一行「N 笔 · 个人日常」：全量笔数、
/// 不分月、没有合计。翻旧账时想知道「11 月花了多少」，只能跑去复盘页，
/// 而复盘页给的是分类占比，不是那几笔账本身。
///
/// 【为什么默认「全部时间」】流水页的主要用途是翻旧账，一进来就锁死
/// 当月，会让人以为别的月份的数据没了。要看某个月得自己点箭头。
///
/// 【为什么合计要跳过转账】转账在两个账户之间搬钱，既不是支出也不是
/// 收入。复盘页的月度趋势（analytics.dart 的 transfer 分支直接 break）
/// 也是这么算的 —— 两处口径必须一致，否则「支出 ￥X」对不上。
class _MonthBar extends StatelessWidget {
  const _MonthBar({
    required this.month,
    required this.rows,
    required this.scopeLabel,
    required this.showCount,
    this.showTotals = true,
    this.trailing = const <Widget>[],
    this.linked = false,
    required this.onPrev,
    required this.onNext,
    required this.onReset,
  });

  /// 当前看的是哪个月，null = 全部时间。
  final DateTime? month;

  /// 当前列表里的流水（已经过筛选/月份），合计从这里现算。
  final List<TransactionModel> rows;

  /// 「个人日常 / 全盘 / 专项项目」。
  final String scopeLabel;

  /// 是否在这一行里报笔数。别的条件生效时笔数已经在筛选摘要条里，
  /// 再说一遍就是两个数打架。
  final bool showCount;

  /// 是否在这一行下面再报一次「支出 / 收入 / 视角」。
  ///
  /// 【V15】嵌进壳里时页头副标题已经把「N 笔 · 支出 X · 收入 Y」写了一遍，
  /// 这里再写一遍就是同一句话说两次 —— 截图上两行数字一模一样，读的人
  /// 会以为其中一行是错的。所以嵌进去时只留月份步进器。
  final bool showTotals;

  /// 月份步进器右端挂的图标（筛选 / 批量）。
  ///
  /// 【V52】只有嵌进复盘页时才非空：那里去掉了 34 号页头，两颗操作图标
  /// 得有个落处。单独打开流水页时它们在 AppBar 上，这里保持空。
  final List<Widget> trailing;

  /// 月份口径是不是由外面（复盘页的月/年步进器）给（V53）。
  ///
  /// true 时这一条不再画月份步进器与「全部」按钮 —— 上面那行已经有一模一样
  /// 的控件，两个步进器并排出现在同一屏上，读的人会以为其中一个管着另一个。
  /// 留下的只有合计与右端那两颗图标（筛选 / 批量）。
  final bool linked;

  final VoidCallback onPrev;
  final VoidCallback onNext;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    int expense = 0;
    int income = 0;
    for (final TransactionModel t in rows) {
      switch (t.type) {
        case TransactionType.expense:
          expense += t.amountCents;
        case TransactionType.income:
          income += t.amountCents;
        case TransactionType.transfer:
          break;
      }
    }

    final String total = '支出 ￥' +
        Money.formatCents(expense) +
        ' · 收入 ￥' +
        Money.formatCents(income);
    final String label = month == null
        ? '全部时间'
        : month!.year.toString() + ' 年 ' + month!.month.toString() + ' 月';

    return Padding(
      key: const ValueKey<String>('txlist-meta-bar'),
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              // 【V53 / linked 时这一行只剩合计】嵌进复盘页第四段时，月份
              // 由上面那行月/年步进器管，这里再画一个一模一样的步进器，
              // 屏幕上就有两个能翻月的地方 —— 用户会以为其中一个管着另一个。
              if (!linked) ...<Widget>[
                MonthStepper(
                  label: label,
                  // 已经在「全部时间」时不给「点回本月」：点了没变化，
                  // 可点的外观只会让人以为坏了（与首页、复盘页同一套约定）。
                  onLabelTap: month == null ? null : onReset,
                  labelTooltip: '回到全部时间',
                  prevKey: const ValueKey<String>('txlist-prev-month'),
                  labelKey: const ValueKey<String>('txlist-month-label'),
                  nextKey: const ValueKey<String>('txlist-next-month'),
                  onPrev: onPrev,
                  onNext: onNext,
                ),
                if (month != null)
                  TextButton(
                    key: const ValueKey<String>('txlist-month-reset'),
                    onPressed: onReset,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('全部'),
                  ),
              ],
              // 【V53 / linked 时合计搬进这一行】上面那行月份控件撤掉之后，
              // 若还照原样把合计留在下面一行，屏幕中间就多出一条只剩两颗
              // 图标的空行，再接一行数字 —— 白白多出 40 多像素空白，正是
              // 用户说的「像硬塞进来的」。合计左对齐、图标右对齐，一行读完。
              if (linked)
                Expanded(
                  // 左端补 8：这一条的外边距是 8，而列表里的日期分组标题
                  // 与行内容都从 16 起。不加这一段，合计会比下面每一行都
                  // 左伸 8 像素，看着像没对齐的标签。
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Text(
                      (showCount ? rows.length.toString() + ' 笔 · ' : '') +
                          total +
                          ' · ' +
                          scopeLabel,
                      key: const ValueKey<String>('txlist-month-summary'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                )
              else
                const Spacer(),
              ...trailing,
            ],
          ),
          if (showTotals && !linked)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 6),
              child: Text(
                (showCount ? rows.length.toString() + ' 笔 · ' : '') +
                    total +
                    ' · ' +
                    scopeLabel,
                key: const ValueKey<String>('txlist-month-summary'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  letterSpacing: 0.2,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 筛选生效时的顶部摘要条：把条件摊开成可读文字，并给「清掉」与「导出」。
///
/// 为什么必须把条件显示出来：筛过之后列表少了二十笔，用户过一会儿就
/// 忘了自己筛过，只会觉得「账丢了」。
class _FilterSummaryBar extends StatelessWidget {
  const _FilterSummaryBar({
    required this.filter,
    required this.count,
    required this.parts,
    required this.onClear,
    required this.onExport,
  });

  final TransactionFilter filter;
  final int count;

  /// 已经拼好的条件摘要（由上层用名字表解析好）。
  final List<String> parts;
  final VoidCallback onClear;
  final VoidCallback onExport;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;

    return Container(
      key: const ValueKey<String>('txlist-filter-summary'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
      color: scheme.primary.withValues(alpha: 0.07),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              '匹配 ' +
                  count.toString() +
                  ' 笔' +
                  (parts.isEmpty ? '' : ' · ' + parts.join(' · ')),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
            ),
          ),
          TextButton(
            key: const ValueKey<String>('txlist-export-csv'),
            onPressed: onExport,
            // V5 二③：说清导出的是「筛出来的这些」，不是全部。
            child: const Text('导出筛选结果'),
          ),
          TextButton(
            key: const ValueKey<String>('txlist-clear-filter'),
            onPressed: onClear,
            child: const Text('清除'),
          ),
        ],
      ),
    );
  }
}
