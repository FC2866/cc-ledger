import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/sheen_sweep.dart';
import '../../../analytics/presentation/screens/analytics_screen.dart';
import '../../../../shared/widgets/month_stepper.dart';
import '../../domain/dashboard_summary.dart';
import '../../domain/spending_metaphor.dart';
import '../../domain/summary_tone.dart';
import '../../domain/summary_delta.dart';
import '../providers/dashboard_providers.dart';
import '../../../budget/presentation/widgets/budget_ring.dart';
import 'balance_sparkline.dart';
import 'filter_dropdown.dart';
import 'summary_tone_palette.dart';
import '../../../../app/config/app_theme.dart';

/// 首页顶部的概览卡片：资产结余（主）+ 本月支出 / 本月收入（次）+ 视角过滤器。
///
/// 一个主数字、两个分项：结余答「还剩多少」，支出和收入答「这个月怎么了」。
/// 三者等宽等字号时，读者只能靠数字长短猜重点，所以这里分两层排版。
class SummaryCard extends ConsumerWidget {
  const SummaryCard({super.key});

  /// 加载占位符。两个连字符和真实金额的字形宽度接近，切换时数字不会横向跳动。
  static const String _placeholder = '--';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final AsyncValue<DashboardSummary> summaryAsync =
        ref.watch(dashboardSummaryProvider);
    final AsyncValue<int> balanceAsync =
        ref.watch(dashboardBalanceAsyncProvider);
    final AsyncValue<List<int>> trendAsync = ref.watch(dashboardTrendProvider);
    final AsyncValue<DashboardSummary> previousAsync =
        ref.watch(dashboardPreviousSummaryProvider);
    final DateTime month = ref.watch(dashboardMonthProvider);

    // 环比：本月 vs 上月。任一月份的数据没到就按「未知」画 —— 先画 0% 再跳成
    // 真实百分比，读者会以为上个月刚好一样。
    final DashboardSummary? current = summaryAsync.valueOrNull;
    // 数字比喻：只在有支出且能换算出量级时给一句话（见 spending_metaphor）。
    final String? metaphorLine =
        current == null ? null : spendingMetaphorText(current.expenseCents);
    final DashboardSummary? previous = previousAsync.valueOrNull;
    final SummaryDelta expenseDelta = (current == null || previous == null)
        ? SummaryDelta.unknown
        : summaryDelta(
            current: current.expenseCents,
            previous: previous.expenseCents,
          );
    final SummaryDelta incomeDelta = (current == null || previous == null)
        ? SummaryDelta.unknown
        : summaryDelta(
            current: current.incomeCents,
            previous: previous.incomeCents,
          );

    // 数据没到之前画占位符，不画 0.00。
    //
    // 之前这里是 `valueOrNull ?? DashboardSummary.empty` —— 空汇总的金额恰好
    // 是 0，于是首帧一定会先显示「0.00」，库查完再跳成真实数字。用户看到的是
    // 一个闪变，读到的却是「这个月没花钱」，两件事都不对。
    // 占位符用 `--`：它和真实数字等宽，不会让三个数字左右横跳，也不会被误读成金额。
    // 【V22 / L17 情绪档】这张卡的底色现在随「余额够不够撑下去」变：
    // 手上宽裕是绿、只够一个月是琥珀、透支是红。判据在 summary_tone.dart。
    //
    // 只在数据都到了之后才染色：首帧 balance 是 null 时用中性面，
    // 否则会先闪一下绿再跳红 —— 那比一直灰着更像是「出事了」。
    final SummaryTone tone = summaryToneOf(
      balanceCents: balanceAsync.valueOrNull,
      expenseCents: current?.expenseCents ?? 0,
    );
    // 【V26 / V-6 情绪换色】tint 用一个 ColorTween 过渡。
    //
    // TweenAnimationBuilder 的首帧行为是「begin 补成 end」，所以第一次进入
    // 首页不会从透明染上来 —— 只有这张卡留着、而情绪档变了（比如刚记完一笔
    // 大额支出，从绿跳红）时才会花 600ms 过渡过去。600ms 比数字滚动（260ms）
    // 长一倍多，是因为颜色的变化比数字更容易被眼睛抓住，快了像闪屏。
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: summaryToneColor(tone, scheme)),
      duration: AppTheme.motionWash,
      curve: Curves.easeInOut,
      builder: (BuildContext _, Color? wash, Widget? __) => Container(
        key: const ValueKey<String>('summary-card'),
        margin: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        padding: AppTheme.cardPadding,
        // 【这一屏最重的一块】tintedPanelDecoration：深色下顶部压一层来自
        // 情绪色的光往下收，浅色下整块极淡地染 —— 深浅两套各自算对，见
        // app_theme.dart 里那段注释。hairline 与浅色投影照旧保留，色相只
        // 解释「情绪」，高度还是交给边和影解释。
        //
        // 【V23 / P6】顶端再压一道 4.5% 高的白内高光：深色下 tintedPanel
        // 原本只是「顶部有颜色、往下淡出」，读起来像一块渐变玻璃片；加一道
        // 贴顶高光之后才是「被上方照亮的实体卡」。只有这一块开 —— 首页概览
        // 卡是全屏视觉重心，别处开了会到处反光。
        //
        // 【V26 / V-6】tint 取的是补间中的那一帧 wash，不是终值 tone，
        // 这样情绪档变化时颜色是走过去而不是跳过去。
        decoration: AppTheme.tintedPanelDecoration(
          scheme,
          tint: wash ?? summaryToneColor(tone, scheme),
          topHighlight: true,
        ),
        child: SheenSweep(
          key: const ValueKey<String>('summary-card-sheen'),
          repeat: true,
          travel: 0.66,
          duration: AppTheme.motionSheenCycle,
          // 白底上 0.10 才看得出，深色底 0.05 就到顶了 —— 再多就是一块
          // 灰雾，而不是光。
          alpha: scheme.brightness == Brightness.dark ? 0.05 : 0.10,
          widthFactor: 0.18,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              // 月份步进器和视角胶囊都可能很长（「2026 年 12 月」+
              // 「摆摊卖手打柠檬茶」）。两者抢的是一条 326px 的窄带，谁都不能
              // 溢出，也谁都不该被截成「2026 年 1…」——月份是这一屏的时间锚点，
              // 读不出月份，下面三张卡的数字就没有主语。
              //
              // 规则：月份拿走全部剩余宽度（它是必需信息），视角胶囊封顶到
              // 42% 宽度、最多 180（它是可选项，点开就能看全名）。这样 320 窄屏
              // 上月份仍有约 140px，胶囊退成省略号也不影响使用。
              LayoutBuilder(
                builder: (BuildContext context, BoxConstraints constraints) {
                  final double scopeMax =
                      (constraints.maxWidth * 0.42).clamp(80.0, 180.0);
                  return Row(
                    children: <Widget>[
                      Expanded(child: _MonthStepper(month: month)),
                      const SizedBox(width: 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: scopeMax),
                        child: const ScopeFilterDropdown(),
                      ),
                    ],
                  );
                },
              ),
              const SizedBox(height: 14),
              // 【主次分层，不再三列等重】
              //
              // 支出和收入回答「这个月发生了什么」，是解释；资产结余回答
              // 「到此刻还剩多少」，是抬头第一眼真正想看的那个数。三列等宽在
              // 数字都小的时候勉强能用，一旦结余到了五位数，就只剩「哪个字更多
              // 哪个更显眼」这种偶然层级 —— 层级得由我们定。
              //
              // 所以拆成两层：结余独占一行，字号 headlineMedium（28）w700；
              // 一条 hairline 把「存量」和「流量」分开；下面并排两个分项，
              // 字号只有主数字的一半（titleSmall 14）w600。
              _Metric(
                label: '资产结余',
                cents: balanceAsync.valueOrNull,
                tone: MoneyTone.neutral,
                valueKey: const ValueKey<String>('summary-balance'),
                prominent: true,
                rollFromZero: true,
                // 【迷你走势（D5）】只在结余这一行给：它是「存量」这一栏，
                // 走势回答的是「存量在往哪走」。支出/收入那两栏是流量，
                // 各自已经有对比卡和热力图去解释，再塞走势就是三处重复。
                // 数据没到（null）时干脆不画 —— 画一条 0 线等于告诉用户
                // 「这半年收支相抵」，那是编出来的信息。
                trailing: trendAsync.valueOrNull == null
                    ? null
                    : BalanceSparkline(
                        values: trendAsync.requireValue,
                        onTap: () => AnalyticsScreen.push(context),
                      ),
              ),
              const SizedBox(height: 12),
              Container(
                height: 0.5,
                color: scheme.outlineVariant.withValues(alpha: 0.4),
              ),
              const SizedBox(height: 10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: _Metric(
                      label: '本月支出',
                      cents: summaryAsync.hasValue
                          ? summaryAsync.requireValue.expenseCents
                          : null,
                      tone: MoneyTone.expense,
                      valueKey: const ValueKey<String>('summary-expense'),
                      // 支出涨是坏消息：颜色要反过来判。
                      delta: expenseDelta,
                      deltaKey: 'summary-expense-delta',
                      deltaInvert: true,
                    ),
                  ),
                  // 竖分隔只给眼睛一个「这里换话题了」的停顿，不承载信息，
                  // 所以用最低对比度的 hairline。
                  Container(
                    width: 0.5,
                    height: 30,
                    margin: const EdgeInsets.symmetric(horizontal: 12),
                    color: scheme.outlineVariant.withValues(alpha: 0.5),
                  ),
                  Expanded(
                    child: _Metric(
                      label: '本月收入',
                      cents: summaryAsync.hasValue
                          ? summaryAsync.requireValue.incomeCents
                          : null,
                      tone: MoneyTone.income,
                      valueKey: const ValueKey<String>('summary-income'),
                      delta: incomeDelta,
                      deltaKey: 'summary-income-delta',
                    ),
                  ),
                ],
              ),
              // 【V16 数字比喻】把「本月支出 ￥3,842.50」翻译成「大约 153 杯咖啡」。
              // 金额是准确的但不可感 —— 没人知道自己一个月花三千八是多是少，
              // 但「153 杯咖啡」立刻就能判断。这行只在有支出且能换算出量级时出现。
              if (metaphorLine != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  metaphorLine,
                  key: const ValueKey<String>('summary-metaphor'),
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        fontSize: AppTheme.fontSizeLabel,
                        fontStyle: FontStyle.italic,
                        height: 1.3,
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.85),
                      ),
                ),
              ],
              // 【V8 预算】预算块挂在收支行下面而不是上面：上面那条 hairline
              // 分的是「存量 vs 流量」，预算是流量的一个约束，属于下半区。
              // 没设预算时它退化成一个小胶囊，不占预算块的位置。
              // V17：从 52 的小环换成「大数字 + 通宽横条」，横条要占满卡宽，
              // 所以不再包 Align(centerLeft) —— 那会让它缩回内容宽度。
              const SizedBox(height: 10),
              const BudgetRing(),
              if (summaryAsync.hasError) ...<Widget>[
                const SizedBox(height: 10),
                Text(
                  '汇总读取失败：${summaryAsync.error}',
                  style: Theme.of(context)
                      .textTheme
                      .bodySmall
                      ?.copyWith(color: scheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 月份左右翻页。
class _MonthStepper extends ConsumerWidget {
  const _MonthStepper({required this.month});

  final DateTime month;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DashboardMonth notifier = ref.read(dashboardMonthProvider.notifier);
    // V5：翻到别的月份之后，月份文字本身就是「回本月」的按钮。
    // 已经在本月时不传 —— 点了什么都不会变的控件比没有更糟。
    final DateTime now = DateTime.now();
    final bool atCurrent = month.year == now.year && month.month == now.month;

    // 与复盘页共用同一个步进器（C3）：箭头大小、点击区、文字缩放规则
    // 只在这里定义一次，两页的「翻月」长一个样。
    return MonthStepper(
      label: '${month.year} 年 ${month.month} 月',
      onLabelTap: atCurrent ? null : notifier.resetToToday,
      labelTooltip: '回到本月',
      prevKey: const ValueKey<String>('month-prev'),
      labelKey: const ValueKey<String>('month-label'),
      nextKey: const ValueKey<String>('month-next'),
      onPrev: () => notifier.shift(-1),
      onNext: () => notifier.shift(1),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({
    required this.label,
    required this.cents,
    required this.tone,
    required this.valueKey,
    this.prominent = false,
    this.trailing,
    this.delta,
    this.deltaKey,
    this.deltaInvert = false,
    this.rollFromZero = false,
  });

  final String label;

  /// null = 数据还没到，画占位符而不是 0.00。
  final int? cents;

  final MoneyTone tone;
  final Key valueKey;

  /// 主数字档：资产结余用。headlineMedium（28）w700，是次要分项的两倍字号；
  /// 次要档用 titleSmall（14）w600 —— 够读，但不会跟主数字抢第一眼。
  final bool prominent;

  /// 数字右侧的附属件（目前只有资产结余的迷你走势）。
  ///
  /// 它跟着数字走同一行而不是另起一行：走势是数字的注解，
  /// 换行之后会被读成「另一个指标」。
  final Widget? trailing;

  /// 环比。null = 不给这一项画环比（结余是存量，没有「上月同期」这种说法）。
  final SummaryDelta? delta;

  /// 环比文字上的 key，测试靠它定位。
  final String? deltaKey;

  /// 涨了算好还是算坏。支出涨是坏消息，所以要反过来判颜色。
  final bool deltaInvert;

  /// 首次出现时从 0 滚到这个数（而不是直接落值）。
  ///
  /// 只给「资产结余」开。用户要的是：打开首页，那个大数字自己数上来，最后
  /// 停在真实金额 —— 数字在动，人就知道「这是刚算出来的」，比静态一片 0.00
  /// 或直接跳一个数要可信。分项（本月支出/收入）不开：三行同时数会吵，
  /// 而且那两个本来就是「本月」的量，没有「累积到现在」的叙事。
  ///
  /// 记账之后再回到首页时，这条路径不会重放（组件没重建、rollFromZero
  /// 只在首挂载生效），续写的是「从旧值滚到新值」——那是另一条动效。
  final bool rollFromZero;

  @override
  Widget build(BuildContext context) {
    final TextTheme typography = Theme.of(context).textTheme;
    // 【大数字收紧字距】字号越大，字与字之间的空隙在视觉上越宽 —— 28 的
    // 结余不收紧会显得松。负数在中文排版里不适用（汉字是方块，密排会糊），
    // 只给金额这类数字用，-0.4 与计算器显示屏的 -0.6 是同一套做法。
    // 【V15 数字层级】原来主数字 28 / 分项 14 —— 差 2 倍，但 14 的
    // 「本月支出」和它上面 11 号的标签只差 3，读者分不清哪个是值哪个是名。
    // openGym 的做法是三级跳：34 页标题 / 17 卡标题 / 12 标签，中间那档
    // 数字用 20+ 撑住。这里主数字提到 32（w800，字距 -1.2 收紧），
    // 分项提到 20（w700），标签压回 11 —— 三级之间每级至少差 8。
    final TextStyle valueStyle = prominent
        ? (typography.headlineMedium?.copyWith(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.2,
              height: 1.05,
            ) ??
            const TextStyle(
              fontSize: 32,
              fontWeight: FontWeight.w800,
              letterSpacing: -1.2,
              height: 1.05,
            ))
        : (typography.titleMedium?.copyWith(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              height: 1.1,
            ) ??
            const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
              height: 1.1,
            ));
    final int? value = cents;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(
          label,
          style: typography.labelSmall?.copyWith(
            // 标签统一 12 号：数字放大之后，标签必须同步退一档，
            // 否则「本月支出」四个字会和 20 号的数字抢视线。
            fontSize: AppTheme.fontSizeLabel,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        SizedBox(height: prominent ? 6 : 4),
        // 数字 + 走势排一行：走势是数字的注解，换行会被读成另一个指标。
        // 数字用 Flexible 包住而不是固定宽 —— 结余到七位数时它会先缩字号，
        // 而不是把 56px 的走势挤出屏幕。
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            Flexible(child: _value(context, value, valueStyle)),
            if (trailing != null) ...<Widget>[
              const SizedBox(width: 10),
              trailing!,
            ],
          ],
        ),
        if (delta != null) ...<Widget>[
          const SizedBox(height: 2),
          _DeltaLine(
            delta: delta!,
            textKey: deltaKey,
            invert: deltaInvert,
            // 数字没到时不画环比：占位符旁边挂一个「上月无数据」
            // 读起来像「这个月的数据也没有」。
            enabled: value != null,
          ),
        ],
      ],
    );
  }

  /// 金额本体（占位符 / 真值）。抽出来是为了让 Row 里那层 Flexible 干净些。
  Widget _value(BuildContext context, int? value, TextStyle valueStyle) {
    return AnimatedSwitcher(
      // 【外壳 200ms，里面 900ms —— 两段时间轴分开】早先这里跟金额滚动
      // 同拍（motionRoll）。问题是交叉淡入期间新旧两个数**叠在同一位置**，
      // 900ms 就意味着两个半透明的数字互相盖着走完整个滚动过程，读起来
      // 是一团糊的灰字在变，不是「一个数在数」。
      // 现在外壳 200ms 快速完成「换人」，把位置和透明度交代清楚；内层
      // MoneyText 的 900ms 滚动在这之后继续跑，读者看到的是「换成新数，
      // 然后这个数一路数上去」—— 两件事分开，各自都清楚。
      duration: AppTheme.motionBase,
      switchInCurve: AppTheme.motionCurve,
      switchOutCurve: AppTheme.motionCurve,
      // 换人时同时上浮一点点（A2）：纯淡入像「刷新」，带 6% 的位移
      // 才像「换成另一个数」。位移量刻意小 —— 大位移在摘要卡这种
      // 大字上会晃眼，而且占位符 → 真值的首帧不该有入场感。
      transitionBuilder: (Widget child, Animation<double> animation) {
        return FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.16),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        );
      },
      // key 只区分「占位符 / 有值」，**不带数值**：
      // 数值变化交给 MoneyText 的 roll 原位滚动，
      // 两套动画叠在一起会变成「旧数淡出 + 新数从零滚上来」，很乱。
      child: value == null
          ? Text(
              SummaryCard._placeholder,
              key: ValueKey<String>(
                '${valueKey.toString()}|placeholder',
              ),
              maxLines: 1,
              style: valueStyle.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            )
          : MoneyText(
              value,
              key: ValueKey<String>('${valueKey.toString()}|value'),
              textKey: valueKey,
              tone: tone,
              symbol: false,
              style: valueStyle,
              roll: true,
              rollFromZero: rollFromZero,
            ),
    );
  }
}

/// 环比小字：箭头 + 百分比。
///
/// 【为什么不做成一整行对比卡】摘要卡的高度是有预算的（320 窄屏要塞下
/// 月份条 + 结余 + 走势 + 收支 + 预算环）。环比是对上面那个数字的注解，
/// 一行小字就够，做成卡片会把 56px 的走势挤到第二屏去。
///
/// 【为什么颜色和箭头分开】颜色说「这是好消息还是坏消息」，箭头说
/// 「数字涨了还是跌了」。支出涨了是坏消息，但数字确实是涨的 —— 只留
/// 其中一个都会读错，所以两样都画。
class _DeltaLine extends StatelessWidget {
  const _DeltaLine({
    required this.delta,
    required this.invert,
    required this.enabled,
    this.textKey,
  });

  final SummaryDelta delta;
  final bool invert;
  final bool enabled;
  final String? textKey;

  @override
  Widget build(BuildContext context) {
    if (!enabled) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final int direction = delta.direction;

    // 未知与持平都不上色：未知不是「没变」，持平不是「好消息」。
    Color color = scheme.onSurfaceVariant;
    if (direction != 0) {
      final bool good = invert ? direction < 0 : direction > 0;
      color = good ? AppTheme.incomeColor(theme.brightness) : scheme.error;
    }

    // 未知时**不画图标**：横线表示「持平」，而这里的意思是「不知道」。
    // 一个横线加一句「上月无数据」自己跟自己打架。
    final IconData? icon = delta.isUnknown
        ? null
        : (direction == 0
            ? Icons.remove_rounded
            : (direction > 0
                ? Icons.arrow_upward_rounded
                : Icons.arrow_downward_rounded));

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        if (icon != null) ...<Widget>[
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 2),
        ],
        Flexible(
          child: Text(
            delta.text,
            key: textKey == null ? null : ValueKey<String>(textKey!),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
              fontSize: 11,
            ),
          ),
        ),
        if (!delta.isUnknown) ...<Widget>[
          const SizedBox(width: 3),
          Text(
            '较上月',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              // 11px 小字走 w500：w400 在深色底上笔画发虚（V4 方案坑 4）。
              fontWeight: FontWeight.w500,
              fontSize: 11,
            ),
          ),
        ],
      ],
    );
  }
}
