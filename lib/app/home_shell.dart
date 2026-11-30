import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/ai_assistant/presentation/screens/ai_assistant_screen.dart';
import '../features/analytics/presentation/providers/analytics_providers.dart';
import '../features/analytics/presentation/screens/analytics_screen.dart';
import '../features/dashboard/presentation/screens/dashboard_screen.dart';
import '../features/dashboard/presentation/widgets/profile_drawer.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/transactions/presentation/screens/add_transaction_screen.dart';
import '../features/transactions/presentation/providers/filter_providers.dart';
import '../shared/utils/feedback_helper.dart';
import '../shared/utils/motion.dart';
import '../shared/widgets/pressable_scale.dart';
import '../shared/widgets/sheen_sweep.dart';
import 'config/app_theme.dart';
import 'glass_effect_provider.dart';

/// 应用主壳：四个常驻页 + 悬浮胶囊 tab bar。
///
/// 【为什么要它（V15）】上一版全应用只有首页一个常驻页，流水 / 复盘 / 设置
/// 全靠 push —— 用户翻到复盘想回首页，要先按返回；四个页面之间没有「平级」
/// 关系，只有「进去 / 出来」。openGym 的做法是底部一条悬浮胶囊，四个 tab
/// 平级切换，中间凸起一个橙色圆按钮做「最常做的那件事」。
///
/// 用 [IndexedStack] 而不是每次重建：四个页各自带滚动位置、筛选条件、
/// 月份选择，切回来必须还是原来那一屏。代价是四页同时挂在树上 ——
/// 它们的 provider 都是懒读的，不活跃的页不会发查询。
///
/// 【为什么不把 tab bar 做成 Scaffold.bottomNavigationBar】
/// 要的是「浮在内容之上、左右留 16、圆角 999」的胶囊，而 bottomNavigationBar
/// 是一条通到底的实心带。用 Stack + Positioned 才能让它真的浮起来，
/// 底下滚过去的内容从胶囊两侧的缝隙里透出来。
class HomeShell extends ConsumerStatefulWidget {
  const HomeShell({super.key});

  @override
  ConsumerState<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends ConsumerState<HomeShell> {
  int _index = 0;

  /// 上一次停在哪一页。切页动效要靠它判断新页该从左边来还是右边来 ——
  /// 从「设置」回「首页」和从「流水」去「复盘」，方向感完全不一样。
  int _previousIndex = 0;

  /// 【V30 抽屉层级】抽屉原来挂在首页那层 Scaffold 上，而悬浮底栏是
  /// 壳层 Stack 里 Positioned 的一个兄弟节点 —— 兄弟永远后画，于是抽屉
  /// 滑出来时右边会被底栏压掉一截，看起来像「抽屉在导航栏下面」。
  ///
  /// 修法是把抽屉提到壳层：Scaffold 自带的 drawer 画在 body 之上，底栏
  /// 在 body 里面，所以一定会被盖住。这需要一把壳层 Scaffold 的钥匙，
  /// 让首页那个头像按钮跨层去开它（见 DashboardScreen.onOpenDrawer）。
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();

  void _openDrawer() => _scaffoldKey.currentState?.openDrawer();

  static const List<_TabSpec> _tabs = <_TabSpec>[
    _TabSpec(
      icon: Icons.home_outlined,
      activeIcon: Icons.home_rounded,
      label: '首页',
      tabKey: 'home-tab-home',
    ),
    // 【V31】原来这格是「流水」。流水明细已经并进「复盘」页的第四段
    // （见 AnalyticsSegment.ledger），底部腾出的一格给了账本助手。
    // 记账 App 最常做的两件事：翻账、记一笔；现在第二格是「直接说一句」。
    _TabSpec(
      icon: Icons.forum_outlined,
      activeIcon: Icons.forum_rounded,
      label: '聊聊',
      tabKey: 'home-tab-chat',
    ),
    _TabSpec(
      icon: Icons.insights_outlined,
      activeIcon: Icons.insights_rounded,
      label: '复盘',
      tabKey: 'home-tab-analytics',
    ),
    _TabSpec(
      icon: Icons.settings_outlined,
      activeIcon: Icons.settings_rounded,
      label: '设置',
      tabKey: 'home-tab-settings',
    ),
  ];

  void _select(int next) {
    if (next == _index) return;
    // 【V53】离开复盘页就把批量态收掉：批量条与全选按钮只属于流水段，
    // 切走之后它们不该继续占着「已选 N 笔」这个状态（更不该让底栏消失）。
    if (ref.read(batchModeProvider)) {
      ref.read(batchModeProvider.notifier).exit();
    }
    setState(() {
      _previousIndex = _index;
      _index = next;
    });
  }

  @override
  Widget build(BuildContext context) {
    // 【V23 / P1 与批量态的冲突】流水页进批量模式时，屏幕底部会换成一条
    // 不透明的批量操作条（BatchActionBar）。雾化带的渐变一路铺到屏底，
    // 会压在操作条上，把「删除」这种最需要看清楚的动作淡掉一层。
    //
    // 判据用「选中集合非空」而不是「是否进了批量模式」：没选中任何一笔时
    // BatchActionBar 自己就返回 SizedBox.shrink，底部本来什么都没有，
    // 雾化带留着没有害处，也不该因为点了一下「批量」就整条消失。
    // 【V53 为什么还要看 batchModeProvider】原来只看「选中集合非空」，
    // 而那个集合活在 provider 里、跨页存活：在流水里点一次「全选」，
    // 再切到首页 / 聊聊 / 设置，集合仍非空 —— 底栏就一直不回来，
    // 用户在别的页面上彻底失去了导航。现在两个条件一起看：既在批量模式里，
    // 又确实选中了东西，才收起底栏；切页时 [BatchModeNotifier.exit]
    // 会把模式与集合一起清掉，底栏自然回来。
    final bool batchActive = ref.watch(batchModeProvider) &&
        ref.watch(batchSelectionProvider).isNotEmpty;

    // 【V53】批量态只属于「复盘 → 流水」这一格。一旦离开这一格（切 tab、
    // 或者把分段切回总览/明细/排行），就把它连选中集合一起收掉 ——
    // 不然底栏会一直缺席，用户以为导航栏坏了。
    //
    // 放在 postFrame 而不是这里直接改：build 期间改 provider 会触发
    // 「build 中修改状态」的断言。
    // 「还在那一格」= 停在复盘 tab（_index == 2）且分段是流水。
    // 两个条件缺一不可：只看分段的话，切到首页时分段仍停在流水，
    // 批量态就不会被收，底栏还是回不来。
    final bool inLedgerStage = _index == 2 &&
        ref.watch(analyticsSegmentProvider) == AnalyticsSegment.ledger;
    if (ref.watch(batchModeProvider) && !inLedgerStage) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ref.read(batchModeProvider.notifier).exit();
      });
    }
    // 'home-shell' 这个 key 是测试锚点，不能丢；但 Scaffold 自己这一格要
    // 换成 GlobalKey 才开得动抽屉。所以把锚点移到外面这层 KeyedSubtree。
    return KeyedSubtree(
      key: const ValueKey<String>('home-shell'),
      child: Scaffold(
        key: _scaffoldKey,
        drawer: const ProfileDrawer(),
        // 【V28】底色交给 MaterialApp.builder 里的 LedgerBackdrop，
        // 壳层再刷一层 surface 会把纹理整片盖掉。四页 Scaffold 同样透明，
        // 于是从状态栏到屏幕底是一张连着的纸，而不是四条各刷一遍的灰。
        backgroundColor: Colors.transparent,
        body: Stack(
          children: <Widget>[
            // 【为什么 SafeArea 放在壳层】
            // 四个 tab 页里，首页与流水页各自包了一层 SafeArea(bottom: false)，
            // 复盘与设置页没有 —— 于是这两页的页头会顶到状态栏底下，看起来
            // 比另外两页「高了一截」。这不是某一页的 padding 写错了，而是
            // 「谁该负责让出状态栏」这件事没有统一规定。
            //
            // 放到壳层包住整个 IndexedStack 之后，让位由唯一的壳负责：
            // SafeArea 会把 MediaQuery.padding 置零，首页/流水页里那两层
            // 原本的 SafeArea 自动退化成无操作，不会变成双倍留白。
            SafeArea(
              bottom: false,
              // 【V26 常驻动效必须能被关掉】IndexedStack 只画当前页，
              // 但其余三页的 State 全部活着、ticker 也照跑 —— 概览卡的光带、
              // 热力图的呼吸会留在看不见的页里每帧回调。TickerMode 一关，
              // 那几页的 AnimationController 自动静默，切回来再续上。
              child: _TabStage(
                stage: _index,
                previous: _previousIndex,
                child: IndexedStack(
                  index: _index,
                  children: <Widget>[
                    TickerMode(
                      enabled: _index == 0,
                      child: DashboardScreen(
                        embedded: true,
                        onOpenDrawer: _openDrawer,
                      ),
                    ),
                    TickerMode(
                      enabled: _index == 1,
                      child: const AiAssistantScreen(embedded: true),
                    ),
                    TickerMode(
                      enabled: _index == 2,
                      child: const AnalyticsScreen(embedded: true),
                    ),
                    TickerMode(
                      enabled: _index == 3,
                      child: const SettingsScreen(embedded: true),
                    ),
                  ],
                ),
              ),
            ),
            // 【批量态下收起整条底栏】流水页进批量模式时，底部换成一条
            // 不透明的批量操作条；而这条悬浮胶囊是 Positioned 盖在整页之上的，
            // 两条都留着就会叠在一起 —— 删除按钮正好被胶囊压住一角。
            //
            // 收起而不是只在上面加 padding：批量是一次「暂离导航」的操作，
            // 这段时间里的动作全在底部那条操作条上，导航留在那儿只会造成
            // 误触（比如想点「删除」点到了「复盘」）。
            if (!batchActive)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: _FloatingTabBar(
                  tabs: _tabs,
                  index: _index,
                  onSelect: _select,
                  onAdd: () => AddTransactionScreen.push(context),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 切页时整页的一点点「接上」动效。
///
/// 【要解决的事】四个 tab 之间是 IndexedStack 直接换 index —— 上一页消失、
/// 下一页出现，中间零帧过渡。内容一直在，但读起来像电视换台：一整页东西
/// 被另一整页东西平推替换，眼睛必须重新找焦点。
///
/// 【为什么不是滑动】四页是平级的，滑动的语义是「右滑进前一层、左滑进后
/// 一层」，而 tab 之间没有图层关系（从设置跳首页不是「退回」，是平移）。
/// 给用户一个假的空间模型，下次他就按这个模型去预期，然后被驳回。
///
/// 【所以只给三件小事】整页淡入、从 0.985 放到 1、按方向错开 6 像素。
/// 三者都只作用在外层，不重建子树（IndexedStack 的 State 全部保留，
/// 滚动位置、筛选条件、月份选择一样不动）。加起来 200ms —— 短到察觉
/// 不出「在等动画」，长到足以让眼睛知道「换了一块东西」。
class _TabStage extends StatefulWidget {
  const _TabStage({
    required this.stage,
    required this.previous,
    required this.child,
  });

  /// 当前页序号。
  final int stage;

  /// 上一页序号，用来定方向。
  final int previous;

  final Widget child;

  @override
  State<_TabStage> createState() => _TabStageState();
}

class _TabStageState extends State<_TabStage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  /// 这一次切换的方向：往后翻给 1，往前翻给 -1。
  double _direction = 1;

  @override
  void initState() {
    super.initState();
    // 初始值给 1：首帧就是「已经落位」，进应用不该先演一遍入场。
    _controller = AnimationController(
      vsync: this,
      duration: AppTheme.motionBase,
      value: 1,
    );
  }

  @override
  void didUpdateWidget(covariant _TabStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.stage == widget.stage) return;
    _direction = widget.stage > widget.previous ? 1 : -1;
    if (reduceMotion(context)) {
      _controller.value = 1;
      return;
    }
    _controller.forward(from: 0);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double> curved = CurvedAnimation(
      parent: _controller,
      curve: AppTheme.motionCurve,
    );
    return AnimatedBuilder(
      animation: curved,
      builder: (BuildContext context, Widget? child) {
        final double t = curved.value;
        // 落位后直通：恒等的 Opacity/Transform 也会各压一层绘制上下文，
        // 四页常驻的 IndexedStack 每秒都在重绘，这层白留着的开销不该留。
        if (t >= 1) return child ?? const SizedBox.shrink();
        // 不淡到 0：从 0.35 起，避免切页时整屏黑一下。
        final double fade = 0.35 + 0.65 * t;
        // 6 像素：小于这个数看不出移动，大于这个数会读成「页面滑了一下」，
        // 而 tab 之间没有可滑的关系。
        final double shift = (1 - t) * 6 * _direction;
        return Opacity(
          opacity: fade,
          child: Transform.translate(
            offset: Offset(shift, 0),
            child: Transform.scale(
              scale: 0.985 + 0.015 * t,
              child: child,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _TabSpec {
  const _TabSpec({
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.tabKey,
  });

  final IconData icon;
  final IconData activeIcon;
  final String label;
  final String tabKey;
}

/// 悬浮胶囊 tab bar。
///
/// 结构：**底部雾化带** + 一条半透明毛玻璃胶囊 + 四个等宽 tab，
/// 中间留一格给凸起的圆按钮。圆按钮比胶囊高出 18，浮在它上面。
///
/// 【V23 为什么外面多了一层雾化带】参考图里那种「内容滚到导航栏附近
/// 就化掉」的质感，靠的不是胶囊本身更透，而是**胶囊背后那一段页面先
/// 渐变到底色**。只有胶囊是玻璃时，胶囊两侧的缝隙里会露出很硬的一条
/// 流水文字，越过胶囊边缘的那半行字完全没过渡，像被剪刀剪断。
/// 加一条 106 高的渐变带压在胶囊后面（且在内容之上），滚过去的内容
/// 在接近胶囊时先淡出，剩下的才被玻璃模糊。
///
/// 【顺序很重要】雾化带必须在**胶囊之下、内容之上**：
///   Stack → [ 内容 ] → [ 雾化带 ] → [ 胶囊 + 按钮 ]
/// 反过来（雾化带盖在胶囊上）会把胶囊本身也糊掉一层灰。
class _FloatingTabBar extends StatelessWidget {
  const _FloatingTabBar({
    required this.tabs,
    required this.index,
    required this.onSelect,
    required this.onAdd,
  });

  final List<_TabSpec> tabs;
  final int index;
  final ValueChanged<int> onSelect;
  final VoidCallback onAdd;

  /// 胶囊高度。64 是 openGym 的数：图标 22 + 文字 11 + 上下各 12。
  static const double _barHeight = 64;

  /// 中央按钮直径。62 比胶囊矮 2，凸出来 18。
  static const double _addSize = 62;

  /// 底部安全区之外再留的距离。
  static const double _bottomGap = 14;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isDark = scheme.brightness == Brightness.dark;
    // 只有「玻璃开着」且「用户没要求减弱透明」时才画雾化带与模糊。
    final bool glass = GlassScope.of(context);
    final bool withScrim = glass;
    final double safeBottom = MediaQuery.viewPaddingOf(context).bottom;
    final double totalBottom = _bottomGap + safeBottom;
    // 雾化带要盖住「胶囊 + 下面那段留白 + 一点羽化」，否则羽化会从胶囊
    // 下方开始，胶囊底边到屏底之间那 28 会露出没被化掉的文字。
    final double scrimHeight = _barHeight + totalBottom + 28;

    return SizedBox(
      height: scrimHeight,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: <Widget>[
          // 雾化带：只有玻璃开着才画。关掉时它就是一层不透明底色的重复，
          // 白白多一次 saveLayer。
          if (withScrim)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: scrimHeight,
              child: IgnorePointer(
                child: DecoratedBox(
                  key: const ValueKey<String>('home-tab-scrim'),
                  decoration: AppTheme.scrimDecoration(scheme),
                ),
              ),
            ),
          Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, totalBottom),
            child: SizedBox(
              height: _barHeight,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: <Widget>[
                  Positioned.fill(
                    child: _barSurface(scheme, isDark, glass),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      children: <Widget>[
                        Expanded(child: _tab(context, 0)),
                        Expanded(child: _tab(context, 1)),
                        const SizedBox(width: _addSize),
                        Expanded(child: _tab(context, 2)),
                        Expanded(child: _tab(context, 3)),
                      ],
                    ),
                  ),
                  Positioned(
                    top: -18,
                    child: _AddButton(onTap: onAdd, size: _addSize),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 胶囊的底。
  ///
  /// 【玻璃开】glassDecoration 给色与描边，glassLayer 给模糊，sigma 走
  /// glassSigma(深色降一档) —— 深色屏上同样的 12 会比浅色糊得更明显。
  /// 【玻璃关】直接一层实底 + 同样的圆角与描边，形状一点不变，只是
  /// 不再透、不再算模糊。关掉开关不该让导航栏「换个样子」。
  Widget _barSurface(ColorScheme scheme, bool isDark, bool glass) {
    // 【浅色为什么要单独调】深色下这层玻璃是「比页面亮一级的块」，天然分得开；
    // 浅色下 glassDecoration 的默认底是纯白 α0.72，压在 #FFFFFF 的卡片和
    // #F6F7FA 的页面上几乎同色 —— 截图里胶囊只剩一圈极淡的边，看起来像
    // 内容被裁掉一条。三处一起补：底色更实（0.90）、描边更明确、加一层
    // 很软的投影把它从页面里托起来。深色一档保持原样，不要动。
    final BoxDecoration decoration = glass
        ? (isDark
            ? AppTheme.glassDecoration(scheme)
            : AppTheme.glassDecoration(scheme, lightAlpha: 0.90).copyWith(
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.9),
                  width: 0.6,
                ),
                boxShadow: <BoxShadow>[
                  BoxShadow(
                    color: const Color(0x141A1B21),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ))
        : BoxDecoration(
            color: (isDark ? const Color(0xFF1C1C1E) : Colors.white),
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            border: Border.all(
              color:
                  scheme.outlineVariant.withValues(alpha: isDark ? 0.5 : 0.9),
              width: 0.5,
            ),
            boxShadow: isDark
                ? null
                : <BoxShadow>[
                    BoxShadow(
                      color: const Color(0x141A1B21),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
          );
    // 【V26 / V-2 底栏折射】胶囊上有一道极慢的光从左向右平移（20s 一圈，
    // 匀速）。它不解释任何数据，只负责让这块「浮在内容上的玻璃」看起来
    // 是活的 —— 静止的毛玻璃读起来像贴上去的一张图。
    //
    // alpha 压到 0.035/0.045：底栏正上方没有任何文字，但胶囊内部有图标和
    // 标签，再亮一点白色就会啃掉 onSurfaceVariant 的对比度。widthFactor 0.5
    // 是「宽而软」，窄带读起来像有个东西在跑，宽带才像环境光。
    final Widget face = SheenSweep(
      key: const ValueKey<String>('home-tab-refraction'),
      alpha: isDark ? 0.035 : 0.045,
      widthFactor: 0.5,
      duration: AppTheme.motionAmbient,
      curve: Curves.linear,
      repeat: true,
      child: DecoratedBox(decoration: decoration),
    );
    if (!glass) return face;
    return AppTheme.glassLayer(
      radius: AppTheme.radiusPill,
      sigma: AppTheme.glassSigma(scheme.brightness),
      child: face,
    );
  }

  Widget _tab(BuildContext context, int i) {
    final _TabSpec spec = tabs[i];
    final bool active = index == i;
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color color = active ? scheme.primary : scheme.onSurfaceVariant;
    // 未选中的两页缩到 0.94：4 个 tab 只差颜色和字重时，切换像是「换了个色」；
    // 加一层极小的缩放，「这一格被点亮了」才有物理感。减少动效时恒为 1。
    final bool still = reduceMotion(context);
    // 【V50 底部导航的按压反馈】截图与真机上都反馈过同一件事：夜里点导航栏
    // 「有反应」，点「聊聊」和「设置」像没点着。
    //
    // 根因不是深浅色 —— 四格用的是同一个 InkResponse，而它没有自己的 Material
    // 祖先，水波会被画到 Scaffold 那层 Material 上，位置在 IndexedStack 的内容
    // 底下、胶囊表面之上，等于永远被盖住。中央那颗「记一笔」走的是
    // GestureDetector + 缩放，本来就看得见，于是读起来就成了「只有它和首页有反馈」。
    //
    // 修法不去补水波（那东西在深底上照样发虚），改用全库统一的按压语言：
    // PressableScale 整格压到 0.94 + selectionClick。四格与中央按钮同一套手势
    // 反馈，谁也不会显得是漏掉的。
    return Semantics(
      selected: active,
      button: true,
      child: PressableScale(
        scale: 0.94,
        child: InkResponse(
          key: ValueKey<String>(spec.tabKey),
          onTap: () {
            FeedbackHelper.tap();
            onSelect(i);
          },
          radius: 34,
          child: Stack(
            alignment: Alignment.center,
            children: <Widget>[
              // 【V23 / P3 选中药丸】选中那一格垫一枚极淡的强调色药丸。
              //
              // 只靠「图标变橙 + 加粗」在 4 个 tab 之间其实够用，但参考图里
              // 那种质感来自「选中处有一块圆角矩形托着」——它同时解决了
              // 一件事：橙色图标浮在模糊背景上，明度接近时会发虚，底下垫一层
              // 8% 的强调色就把它压实了。
              //
              // 不用 AnimatedContainer：tab 切换是瞬时的，做 200ms 过渡反而
              // 会让「我点到了吗」多等一拍。药丸只在选中格出现，位置不动，
              // 没有可插值的东西。
              if (active)
                Positioned.fill(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 6,
                    ),
                    child: DecoratedBox(
                      key: ValueKey<String>('home-tab-pill-${spec.tabKey}'),
                      decoration: BoxDecoration(
                        // 深色底上 8% 的橙几乎看不见，给 14%；浅色白底上 8%
                        // 刚好是「一眼看出选中、又不至于变成一块色块」。
                        color: scheme.primary.withValues(
                          alpha: scheme.brightness == Brightness.dark
                              ? 0.14
                              : 0.08,
                        ),
                        borderRadius:
                            BorderRadius.circular(AppTheme.radiusPill),
                      ),
                    ),
                  ),
                ),
              AnimatedScale(
                scale: still || active ? 1 : 0.94,
                duration: AppTheme.motionFast,
                curve: AppTheme.motionCurve,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: <Widget>[
                    Icon(
                      active ? spec.activeIcon : spec.icon,
                      size: 22,
                      color: color,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      spec.label,
                      style: TextStyle(
                        fontSize: 11,
                        height: 1.1,
                        // 选中态加粗到 w700：颜色之外再给一层区分，
                        // 灰度屏 / 色弱用户也能看出当前在哪一页。
                        fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        color: color,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 中央凸起的「记一笔」。
///
/// 实心强调色圆 + 纯黑加号，按下时缩到 0.94 并压暗一档。
/// 不做长按菜单：这颗按钮的语义只有一个 —— 立刻开始记一笔。
class _AddButton extends StatefulWidget {
  const _AddButton({required this.onTap, required this.size});

  final VoidCallback onTap;
  final double size;

  @override
  State<_AddButton> createState() => _AddButtonState();
}

class _AddButtonState extends State<_AddButton> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool isDark = scheme.brightness == Brightness.dark;
    // 深色下强调色就是亮橙 #FF9F0A，字用纯黑；浅色下 primary 是深蓝
    // #1D4ED8，字改用纯白，两边都过 4.5:1。
    final Color fill = scheme.primary;
    final Color ink = isDark ? AppTheme.onBrand : Colors.white;
    return GestureDetector(
      key: const ValueKey<String>('home-tab-add'),
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: () {
        FeedbackHelper.tap();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _down ? 0.94 : 1,
        duration: const Duration(milliseconds: 90),
        child: Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: _down && isDark ? AppTheme.brandAccentPressed : fill,
            shape: BoxShape.circle,
            // 一圈 4 的页面底色描边：按钮压在胶囊上时，没有这圈边
            // 会和胶囊糊成一块，凸起的层次就没了。
            // 【V28】底色不再是 scheme.surface（那已经是整页的浅底，
            // 描边会变成一圈灰）；取页面基色的浅色档，与胶囊的浮起
            // 关系才对。
            border: Border.all(
              color: isDark
                  ? const Color(0xFF1C1C1E)
                  : AppTheme.surfaceCard(Brightness.light),
              width: 4,
            ),
          ),
          child: Icon(Icons.add_rounded, size: 30, color: ink),
        ),
      ),
    );
  }
}
