import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../transactions/data/models/transaction_model.dart';
import '../../../transactions/presentation/screens/add_transaction_screen.dart';
import '../../../transactions/presentation/screens/transaction_search_screen.dart';
import '../../../transactions/presentation/widgets/recurring_due_banner.dart';
import '../widgets/profile_drawer.dart';
import '../widgets/streak_card.dart';
import '../widgets/summary_card.dart';
import '../../../analytics/domain/category_breakdown.dart';
import '../../../analytics/presentation/breakdown_navigation.dart';
import '../../../analytics/presentation/providers/breakdown_providers.dart';
import '../../../analytics/presentation/widgets/breakdown_card.dart';
import '../../../../app/config/app_theme.dart';
import '../../../../app/dashboard_layout_provider.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../shared/widgets/page_header.dart';

/// 主页容器（主文档 6.3，指令 21 顶栏收敛）。
///
/// 结构自上而下：极简顶栏 → 概览卡片（含视角过滤器）→ 构成卡 → 连续记账。
///
/// 【V20：首页不再铺流水】这一页原来最下方还接一段「最近流水」，上限
/// 二十笔、按天排。底部第二个 tab 就是完整的流水明细 —— 同一批数据
/// 在两个地方各排一遍，首页因此多出一整屏滚动和一套「收起 / 展开」
/// 的开关。现在首页只回答「这个月过得怎么样」，要看每一笔去流水页。
///
/// 顶栏只剩一个头像入口。原来那六个图标（流水 / 项目 / 账户 / 备份 /
/// 回到本月 / 设置）全部搬进左侧抽屉 —— 它们都是低频入口，
/// 却占着单手最难够到的一行；头像点开的抽屉从左边滑出，拇指正好够得着。
///
/// 数据没回来时也先画卡片骨架 —— 概览卡片先渲染出来，用户在数据到达前
/// 就能切视角、翻月份。
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key, this.embedded = false, this.onOpenDrawer});

  /// 是否作为 [HomeShell] 的一个 tab 显示。
  ///
  /// 嵌进去时**不要**自己的 AppBar 和 FAB：页头换成 34 号大标题，
  /// 「记一笔」交给底部胶囊中央那颗凸起按钮。单独 pump 这一页
  /// （测试、深链）时仍按老样子给 AppBar + FAB，页面自己就是完整的。
  final bool embedded;

  /// 【V30 抽屉层级】嵌进 [HomeShell] 时，抽屉挂在壳层 Scaffold 上（首页
  /// 自己的 Scaffold 在 IndexedStack 里，比悬浮底栏先画，抽屉会被底栏压
  /// 掉一截）。所以开抽屉这个动作交给壳层执行。
  ///
  /// 为 null 时退回 `Scaffold.of(...).openDrawer()` —— 单独 pump 这一页
  /// （测试、深链）时它自己的 Scaffold 仍带 drawer，照旧能用。
  final VoidCallback? onOpenDrawer;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // 【V14 / P2-2】首页块显隐。读盘没回来时按全开渲染 —— 默认值就是
    // 全开，先画出来再按偏好收起，比先画一屏空白再填内容稳。
    final DashboardLayout layout =
        ref.watch(dashboardLayoutProvider).valueOrNull ??
            const DashboardLayout();
    // 头像按钮：嵌进壳里时放进页头，单独显示时放进 AppBar。两处是同一个
    // 组件、同一个 key —— 测试与无障碍只看 key，不看它在哪一层。
    final Widget avatar = Builder(
      builder: (BuildContext inner) => IconButton(
        key: const ValueKey<String>('dashboard-avatar'),
        tooltip: '个人中心',
        onPressed: () {
          if (onOpenDrawer != null) {
            onOpenDrawer!();
            return;
          }
          Scaffold.of(inner).openDrawer();
        },
        icon: const _AvatarBadge(),
      ),
    );
    final Widget searchAction = IconButton(
      key: const ValueKey<String>('dashboard-search'),
      tooltip: '搜索流水',
      onPressed: () => TransactionSearchScreen.push(context),
      icon: const Icon(Icons.search_rounded),
    );

    if (embedded) {
      return Scaffold(
        key: const ValueKey<String>('dashboard-screen'),
        // 嵌壳时抽屉归壳层管（见 onOpenDrawer）：这里再挂一个，就是两把
        // 抽屉抢同一个头像按钮，而且开出来的还是被底栏压住的那把。
        drawer: onOpenDrawer == null ? const ProfileDrawer() : null,
        // 没有 AppBar：标题是 34 号大标题，直接铺在内容上（V15）。
        body: SafeArea(
          bottom: false,
          child: _HomeScroll(
            embedded: true,
            header: PageHeader(
              title: '记账',
              subtitle: _todaySubtitle(),
              leading: avatar,
              actions: <Widget>[searchAction],
            ),
            layout: layout,
          ),
        ),
      );
    }

    return Scaffold(
      drawer: const ProfileDrawer(),
      appBar: LedgerAppBar(
        // 用 Builder 拿到 AppBar 下方的 Scaffold context：
        // 直接 Scaffold.of(context) 会向上找到外面那层（如果有），
        // 拿不到这个 Scaffold 自己的 drawer。
        leading: avatar,
        title: '记账',
        subtitle: _todaySubtitle(),
        automaticallyImplyLeading: false,
        // 【V7 一：顶栏搜索】以前顶栏右侧一整片是空的，找一笔旧账要先进
        // 流水页、再点筛选、再展开「关键词」分组 —— 四步。搜索是查账
        // 最高频的动作，它该在顶栏上。
        //
        // 只放一个图标不放输入框：390 的屏上标题占 40，一个输入框再窄
        // 也要 180 才够打中文（候选条一出来就挤成两行），加上头像就
        // 排不下了。图标 + 独立搜索页是这块宽度下唯一不挤的方案。
        actions: <Widget>[
          searchAction,
          const SizedBox(width: 4),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey<String>('dashboard-add'),
        onPressed: () => AddTransactionScreen.push(context),
        icon: const Icon(Icons.add_rounded),
        label: const Text('记一笔'),
      ),
      body: _HomeScroll(
        embedded: false,
        layout: layout,
      ),
    );
  }
}

/// 首页的滚动体。嵌壳与独立两种形态共用，只差页头与底部留白。
///
/// 【为什么是整页滚动】V15 之后首页上面堆了四张卡（概览 / 本周 /
/// 这个月 / 连续记账），320x568 上已经放不下；用 Column + Expanded 会把
/// 最后一块压成零高度。整页滚动之后，卡片自然往上推，永远有地方接。
class _HomeScroll extends ConsumerWidget {
  const _HomeScroll({
    required this.embedded,
    required this.layout,
    this.header,
  });

  final bool embedded;
  final DashboardLayout layout;
  final Widget? header;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final double bottomInset =
        embedded ? 104 + MediaQuery.viewPaddingOf(context).bottom : 124;
    return ListView(
      key: const ValueKey<String>('dashboard-scroll'),
      padding: EdgeInsets.only(
        top: embedded ? 0 : 8,
        bottom: bottomInset,
      ),
      children: <Widget>[
        if (header != null) header!,
        if (layout.showSummary) const SummaryCard(),
        // 周期账单提醒条：有待确认草稿或今天到期的计划时才出现，
        // 平时是 SizedBox.shrink()，不占高度。
        if (layout.showRecurringBanner) const RecurringDueBanner(),
        // 【V18 收卡】原来这里并排三张（本周 / 这个月 / 连续记账），
        // 说的都是「我最近记没记」—— 同一件事的三种画法，加起来占掉
        // 大半个首屏，还把「这个月花在哪」挤到下面去。只留连续记账：
        // 它是唯一一个「今天不做就会掉」的指标，另两张都只是它的注脚。
        if (layout.showSummary) const _HomeBreakdown(),
        if (layout.showSummary) const StreakCard(),
      ],
    );
  }
}

/// 首页构成卡：一张环形图，周 / 月切换，支出 / 收入切换。
///
/// 【为什么把「本周 / 这个月」两张卡换成一张饼】原来那两张说的是同一件事：
/// 这一周记了几天、这个月记了几天。日历格再多，读到的也只是「密度」；
/// 而真正决定下个月怎么过的是「钱花在哪几类」。构成图一屏就把这件事说完，
/// 顺带把周与月两种口径合并成一个开关。
///
/// 【选中态是本地的还是 provider 的】本地。它只影响这一张卡的强调，
/// 换窗口、换收支、离开首页都该丢掉 —— 存进 provider 反而会在返回时
/// 恢复一个已经不存在的高亮。
class _HomeBreakdown extends ConsumerStatefulWidget {
  const _HomeBreakdown();

  @override
  ConsumerState<_HomeBreakdown> createState() => _HomeBreakdownState();
}

class _HomeBreakdownState extends ConsumerState<_HomeBreakdown> {
  String? _selectedId;

  @override
  Widget build(BuildContext context) {
    final BreakdownScale scale = ref.watch(homeBreakdownScaleProvider);
    final TransactionType type = ref.watch(homeBreakdownTypeProvider);
    final AsyncValue<BreakdownResult> async = ref.watch(homeBreakdownProvider);

    return BreakdownCard(
      result: async.valueOrNull,
      loading: async.isLoading,
      scales: BreakdownCard.homeScales,
      scale: scale,
      onScaleChange: (BreakdownScale next) {
        // 换窗口后原来那一瓣可能不存在了，选中态跟着清掉。
        setState(() => _selectedId = null);
        ref.read(homeBreakdownScaleProvider.notifier).select(next);
      },
      type: type,
      onTypeChange: (TransactionType next) {
        setState(() => _selectedId = null);
        ref.read(homeBreakdownTypeProvider.notifier).select(next);
      },
      keyPrefix: 'home-breakdown',
      selectedId: _selectedId,
      onSelect: (String? id) => setState(() => _selectedId = id),
      // 图例行尾的箭头：跳去看这一类的流水。首页算的是「本月 / 本周」，
      // 跳过去必须把窗口一起带过去，否则会变成「全时段购物」。
      onDrill: (BreakdownSlice slice) {
        final BreakdownResult? data = async.valueOrNull;
        if (data == null) return;
        breakdownDrillOf(context, ref, data, slice)?.call();
      },
    );
  }
}

/// 页头副标题：今天是几号、星期几。
///
/// 不写「欢迎回来」这类寒暄：这行字的位置留给**时间**，因为下面那张
/// 概览卡说的是「本月花了多少」，读者第一件想确认的事就是「今天几号」。
String _todaySubtitle() {
  const List<String> weekdays = <String>[
    '一',
    '二',
    '三',
    '四',
    '五',
    '六',
    '日',
  ];
  final DateTime now = DateTime.now();
  return now.month.toString() +
      ' 月 ' +
      now.day.toString() +
      ' 日 · 星期' +
      weekdays[now.weekday - 1];
}

/// 顶栏头像。用品牌色描一圈，暗示「这里可以点」——
/// 一个纯灰头像在深色顶栏里看起来像装饰，不像入口。
class _AvatarBadge extends StatelessWidget {
  const _AvatarBadge();

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      width: 32,
      height: 32,
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.18),
        shape: BoxShape.circle,
        border: Border.all(color: scheme.primary.withValues(alpha: 0.5)),
      ),
      child: Icon(
        Icons.person_rounded,
        size: AppTheme.iconSm,
        color: scheme.primary,
      ),
    );
  }
}
