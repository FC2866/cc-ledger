import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../../app/screen_search_screen.dart';
import '../../../../app/theme_mode_provider.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/widgets/brand_logo.dart';
import '../../../../shared/widgets/entry_fade.dart';
import '../../../../shared/widgets/money_text.dart';
import '../../../../shared/widgets/pressable_scale.dart';
import '../../../../shared/widgets/theme_reveal.dart';
import '../../../settings/presentation/backup_and_sync_screen.dart';
import '../../../settings/presentation/ledger_settings_screen.dart';
import '../../../transactions/presentation/providers/draft_providers.dart';
import '../../../transactions/presentation/screens/draft_review_screen.dart';
import '../../../transactions/presentation/screens/recurring_plan_screen.dart';
import '../../../transactions/presentation/screens/snapshot_screen.dart';
import '../../domain/dashboard_summary.dart';
import '../providers/dashboard_providers.dart';

/// 左侧半屏「个人中心」抽屉（指令 21 / V20 重排）。
///
/// 为什么把六个顶栏图标全收进来：顶栏原本一排六个图标，
/// 每个都只有 48×48 的点击区，还在系统状态栏正下方 ——
/// 单手拿手机时最难够到的就是那个位置。
/// 抽屉从左侧滑出，拇指自然落在上面；顶栏只留一个头像入口。
///
/// 宽度取屏宽 66%（上限 320）：再窄一行放不下「坚果云备份与恢复」，
/// 再宽就遮住了整个首页，用户看不到「我从哪里滑出来的」。
///
/// 【V20：只留 tab 到不了的东西】抽屉原来十一项五个分组，其中流水明细、
/// 复盘、通用设置三项与底部胶囊 tab 完全重复，「回到本月」与胶囊中央的
/// 「记一笔」抢同一个位置。重复入口的代价不是占地方，是两个入口长出
/// 不同的肌肉记忆：有人一直从抽屉进流水页，于是永远发现不了底部第二个
/// tab 还有批量选择。
///
/// 现在的结构：概览卡（回答「我现在有多少钱」）→ 搜索 → 2×2 宫格
/// （周期账单 / 待确认草稿 / 本地快照 / 账本设置，这四项 tab 到不了）
/// → 云同步 → 回到本月。想进流水和复盘，底部 tab 就在拇指下面。
class ProfileDrawer extends StatelessWidget {
  const ProfileDrawer({super.key});

  static const double _maxWidth = 320;

  static double widthOf(BuildContext context) {
    final double w = MediaQuery.sizeOf(context).width * 0.66;
    return w > _maxWidth ? _maxWidth : w;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);

    return Drawer(
      key: const ValueKey<String>('profile-drawer'),
      width: widthOf(context),
      backgroundColor: AppTheme.surfaceCard(theme.brightness),
      // 右侧两个角给大圆角：抽屉是「一张从边缘抽出来的卡片」，
      // 不是把屏幕切成两半。
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(
          right: Radius.circular(AppTheme.radiusDialog),
        ),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            const _DrawerOverviewCard(),
            Expanded(
              // 抽屉是「滑出来的一叠纸」，内容比底板晚一拍到位才像纸落下来；
              // 位移只给 1.5% 宽度（约 4px），再多会读成抽屉自己又滑了一次。
              child: EntryFade(
                index: 1,
                slide: 0.015,
                child: ListView(
                  key: const ValueKey<String>('drawer-scroll'),
                  padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
                  children: const <Widget>[
                    // 【V14 / P2-1】抽屉顶上的搜索入口。它不是一个真的输入框
                    // —— 点它进搜索页，那边有真输入框和键盘。理由：抽屉滑出
                    // 时键盘会同时弹起，抽屉被压到只剩一条，输完还要处理
                    // 「先收键盘还是先关抽屉」；直接跳一页最干净。
                    _DrawerSearchEntry(),
                    SizedBox(height: 4),
                    _DrawerQuickGrid(),
                    SizedBox(height: 6),
                    _DrawerGroupLabel('云同步'),
                    _DrawerItem(
                      itemKey: 'drawer-backup-sync',
                      icon: Icons.cloud_sync_outlined,
                      title: '坚果云备份与恢复',
                      subtitle: '配置账号、手动备份、从云端恢复',
                      builder: _openBackup,
                    ),
                    SizedBox(height: 6),
                    _DrawerTodayAction(),
                  ],
                ),
              ),
            ),
            const _DrawerThemeSwitch(),
            const _DrawerFooter(),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 跳转目标
//
// 抽屉自己 push 之前先把抽屉关掉：不关的话返回时抽屉还开着，
// 用户会看到「点了一个入口，界面没变，只是多了一层」。

/// 关抽屉再进页面。顺序反了会先看到新页面再看到抽屉收回，
/// 两层动画叠在一起。
void _openPage(BuildContext context, WidgetBuilder builder) {
  final NavigatorState navigator = Navigator.of(context);
  navigator.pop();
  navigator.push<void>(AppPageRoute<void>(builder: builder));
}

Widget _openRecurring(BuildContext context) => const RecurringPlanScreen();

Widget _openLedgerSettings(BuildContext context) =>
    const LedgerSettingsScreen();

Widget _openSnapshots(BuildContext context) => const SnapshotScreen();

Widget _openDrafts(BuildContext context) => const DraftReviewScreen();

Widget _openBackup(BuildContext context) => const BackupAndSyncScreen();

// -------------------------------------------------------------------- 概览卡

/// 抽屉顶部：品牌一行 + 资产结余（主）+ 本月支出（次）。
///
/// 【为什么不是原来那张渐变卡】原卡只有「我的账本 / 本地加密 · 不上云端」，
/// 一句信息量很低的话占掉了抽屉最贵的一块位置。这一格在拇指刚刚够到的
/// 高度上，应该回答用户滑开抽屉时真正想知道的那件事：我现在有多少钱，
/// 这个月花出去多少。
///
/// 数没到（null）时画两个连字符而不是 0：跟摘要卡一样，先显示 0.00 再跳成
/// 真实金额，读起来是「刚才余额是零」，那是错的。
class _DrawerOverviewCard extends ConsumerWidget {
  const _DrawerOverviewCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    final int? balanceCents =
        ref.watch(dashboardBalanceAsyncProvider).valueOrNull;
    final DashboardSummary? summary =
        ref.watch(dashboardSummaryProvider).valueOrNull;

    final TextStyle? metricStyle = theme.textTheme.titleLarge?.copyWith(
      fontWeight: FontWeight.w800,
      letterSpacing: -0.3,
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        decoration: BoxDecoration(
          // 深浅两套渐变：同一个 0x33 的蓝挪到白底上只剩一层脏灰，
          // 所以浅色那套把 alpha 压到 0x1F/0x12。
          gradient: AppTheme.highlightGradientFor(theme.brightness),
          borderRadius: BorderRadius.circular(AppTheme.radiusCard),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 34,
                  height: 34,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    // 品牌图是蓝的，底色用白；深浅两套主题都一样，
                    // 因为它不是跟着主题走，而是跟着 App 图标走。
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                  ),
                  child: const BrandLogo(size: 24),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '我的账本',
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        // 卡片内可用宽约 140px（257 抽屉 - 32 外边距
                        // - 28 内边距 - 44 图标位），11 字原文会折出单字孤行。
                        // 缩到 10 字并去掉标点后的长停顿，一行放得下。
                        '本地加密 · 不上云端',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            // 结余是这一格的主数字：它回答「到此刻还剩多少」。
            // 支出是流量，压一档字号并右对齐 —— 它解释上面那个数为什么变了，
            // 不是并列的第二个答案。
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: <Widget>[
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Text(
                        '资产结余',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color:
                              scheme.onSurfaceVariant.withValues(alpha: 0.85),
                        ),
                      ),
                      const SizedBox(height: 2),
                      if (balanceCents == null)
                        Text(
                          '--',
                          key: const ValueKey<String>('drawer-balance'),
                          style: metricStyle,
                        )
                      else
                        MoneyText(
                          balanceCents,
                          key: const ValueKey<String>('drawer-balance'),
                          style: metricStyle,
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      '本月支出',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                      ),
                    ),
                    const SizedBox(height: 2),
                    if (summary == null)
                      Text(
                        '--',
                        key: const ValueKey<String>('drawer-expense'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      )
                    else
                      MoneyText(
                        summary.expenseCents,
                        key: const ValueKey<String>('drawer-expense'),
                        tone: MoneyTone.expense,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 2×2 宫格

/// 常驻入口的 2×2 宫格：周期账单 / 待确认草稿 / 本地快照 / 账本设置。
///
/// 【为什么是宫格而不是清单】这四项的共同点是「tab 到不了，但一周要碰几次」。
/// 竖排四条每行还要带一行副标题解释「这是什么」，四条就要 200px，而
/// 它们的名字本身已经说完了。宫格用两行 130px 讲完同样四件事，
/// 腾出来的高度留给上面的概览卡。
///
/// 【为什么用 Row 手排而不是 GridView.count】ListView 里嵌 GridView 需要
/// shrinkWrap 加 NeverScrollableScrollPhysics，两个都加上以后内层滚动被禁，
/// 但子项仍是懒构建的；四块固定瓷砖没必要付这份复杂度。
class _DrawerQuickGrid extends ConsumerWidget {
  const _DrawerQuickGrid();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final int pending = ref.watch(pendingDraftCountProvider).valueOrNull ?? 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Row(
          children: <Widget>[
            const Expanded(
              child: _DrawerTile(
                itemKey: 'drawer-recurring',
                icon: Icons.event_repeat_rounded,
                title: '周期账单',
                builder: _openRecurring,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _DrawerTile(
                itemKey: 'drawer-drafts',
                icon: Icons.fact_check_outlined,
                title: '待确认草稿',
                badgeCount: pending,
                builder: _openDrafts,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        const Row(
          children: <Widget>[
            Expanded(
              child: _DrawerTile(
                itemKey: 'drawer-snapshots',
                icon: Icons.history_rounded,
                title: '本地快照',
                builder: _openSnapshots,
              ),
            ),
            SizedBox(width: 8),
            Expanded(
              child: _DrawerTile(
                itemKey: 'drawer-ledger-settings',
                icon: Icons.tune_rounded,
                title: '账本设置',
                builder: _openLedgerSettings,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 宫格里的一块瓷砖：一行图标（可带角标）+ 一行名字。
///
/// 刻意不放副标题：瓷砖宽约 95px（257 抽屉 - 20 内边距 - 8 间距 再除二），
/// 副标题在这里只会折成两行半截话。
class _DrawerTile extends StatelessWidget {
  const _DrawerTile({
    required this.itemKey,
    required this.icon,
    required this.title,
    required this.builder,
    this.badgeCount = 0,
  });

  final String itemKey;
  final IconData icon;
  final String title;
  final WidgetBuilder builder;

  /// 大于 0 时在图标右侧挂一个数字角标（目前只有「待确认草稿」用）。
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return PressableScale(
      scale: AppTheme.pressScaleCard,
      child: InkWell(
        key: ValueKey<String>(itemKey),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        onTap: () => _openPage(context, builder),
        child: Container(
          height: 62,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            // 抽屉底是 surfaceCard，瓷砖要比它再亮一档才立得住；
            // surfaceContainerHigh 在深色下亮一档，浅色则落回浅灰，
            // 两个方向都对。
            color: scheme.surfaceContainerHigh,
            borderRadius: BorderRadius.circular(AppTheme.radiusField),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Icon(icon, size: 16, color: scheme.onSurfaceVariant),
                  if (badgeCount > 0) ...<Widget>[
                    const SizedBox(width: 5),
                    _DrawerBadge(count: badgeCount),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w500,
                  color: scheme.onSurface,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------------- 条目

class _DrawerGroupLabel extends StatelessWidget {
  const _DrawerGroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
          letterSpacing: 0.8,
        ),
      ),
    );
  }
}

class _DrawerItem extends StatelessWidget {
  const _DrawerItem({
    required this.itemKey,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.builder,
  });

  final String itemKey;
  final IconData icon;
  final String title;
  final String subtitle;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    // 抽屉项同样给按压反馈：这里离手指最近，按下去有回应才不像贴纸。
    return PressableScale(
      scale: AppTheme.pressScaleCard,
      child: InkWell(
        key: ValueKey<String>(itemKey),
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        onTap: () => _openPage(context, builder),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: <Widget>[
              // 【V13 收小】38 在 46 高的行里撑着行高，一屏少放一行。
              // 30 / 17 之后图标仍是行内视觉重心，但不再撑开行。
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                ),
                child: Icon(icon, size: 17, color: scheme.onSurfaceVariant),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w400,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      // 抽屉宽度是 min(屏宽*0.66, 320)：390 屏只有 257，
                      // 320 屏只有 211。一行装不下「配置账号、手动备份、
                      // 从云端恢复」这种 14 字副标题，硬截成省略号等于把
                      // 解释砍掉一半。允许两行，条目高度按需长。
                      maxLines: 2,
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
      ),
    );
  }
}

class _DrawerBadge extends StatelessWidget {
  const _DrawerBadge({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Text(
        count.toString(),
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }
}

/// 「回到本月」是个动作而不是一个页面，所以单独一类。
///
/// 它原本是顶栏的一个图标（指令 16 加的）：用户翻到三个月前，
/// 想回来时不该靠一直往前滑。
class _DrawerTodayAction extends ConsumerWidget {
  const _DrawerTodayAction();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return InkWell(
      key: const ValueKey<String>('drawer-today'),
      borderRadius: BorderRadius.circular(AppTheme.radiusField),
      onTap: () {
        Navigator.of(context).pop();
        ref.read(dashboardMonthProvider.notifier).resetToToday();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: <Widget>[
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                color: scheme.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
              child: Icon(
                Icons.today_outlined,
                // 与上一处图标块一致：容器 30×30，图标 17。
                size: 17,
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                '回到本月',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w400,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 外观切换

/// 抽屉底部的白天 / 黑夜 / 跟随系统三档切换。
///
/// 【为什么放抽屉底部而不是只留在设置页】换主题的真实时机是「晚上躺着被白屏
/// 晃一下」或者「白天户外反光看不清」。抽屉是从首页左上角直接滑出来的，
/// 那一刻手已经在抽屉里；让人再点进设置、翻到外观、再退回来，是三次跳转。
/// 底部这一条永远可见（不随 ListView 滚动跑掉），点一下界面立刻变。
///
/// 【为什么是三档不是两个】「跟随系统」必须留：多数人白天黑夜由系统切，
/// 强行二选一等于逼人每天手动改两次。三档和设置页的外观分组同一套语义，
/// 两条入口写的是同一个 [themeModeProvider]，不会互相打脸。
class _DrawerThemeSwitch extends ConsumerWidget {
  const _DrawerThemeSwitch();

  static const List<ThemeMode> _modes = <ThemeMode>[
    ThemeMode.system,
    ThemeMode.light,
    ThemeMode.dark,
  ];

  static String _labelOf(ThemeMode mode) => switch (mode) {
        ThemeMode.system => '跟随系统',
        ThemeMode.light => '白天',
        ThemeMode.dark => '黑夜',
      };

  static IconData _iconOf(ThemeMode mode) => switch (mode) {
        ThemeMode.system => Icons.brightness_auto_outlined,
        ThemeMode.light => Icons.light_mode_outlined,
        ThemeMode.dark => Icons.dark_mode_outlined,
      };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final ThemeMode current =
        ref.watch(themeModeProvider).valueOrNull ?? ThemeMode.system;

    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          // 和记账页的「支出/收入」药丸同一个底：凹进去的一格，
          // 三段才读得出是「在一组里选一个」。
          color: AppTheme.insetFill(scheme, darkAlpha: 0.4),
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        ),
        child: Row(
          children: <Widget>[
            for (final ThemeMode mode in _modes)
              Expanded(
                // 【V30 主题铺开】圆从「这一格自己」长出来，所以要用
                // Builder 拿这一格的 context —— 外面那层的 RenderBox 是整条
                // 切换条，圆心会偏到中间那格上，看起来像点错了地方。
                child: Builder(
                  builder: (BuildContext chip) => _DrawerThemeChip(
                    mode: mode,
                    label: _labelOf(mode),
                    icon: _iconOf(mode),
                    selected: mode == current,
                    onTap: () => ThemeRevealScope.applyAt(
                      chip,
                      () => ref.read(themeModeProvider.notifier).setMode(mode),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DrawerThemeChip extends StatelessWidget {
  const _DrawerThemeChip({
    required this.mode,
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final ThemeMode mode;
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    // 选中态用主色淡底 + 主色字，不用实底：抽屉宽度只有 257，
    // 三段里塞一个 #1D4ED8 实心块会把另外两段衬成灰片。
    final Color ink = selected ? scheme.primary : scheme.onSurfaceVariant;
    // 【V30.1 动效】药丸底（AnimatedContainer）会滑，但图标和文字原来是
    // 立刻换色 —— 底在动、字是闪的，两套节奏叠在一起很脏。这里让它们跟底
    // 同一个时长过渡：三种颜色（灰字 ↔ 主色）中间不会有硬切。
    final Color idleInk = scheme.onSurfaceVariant;

    return Semantics(
      selected: selected,
      button: true,
      child: InkWell(
        key: ValueKey<String>('drawer-theme-' + mode.name),
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppTheme.motionFast,
          curve: AppTheme.motionCurve,
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? scheme.primary.withValues(alpha: 0.14)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              TweenAnimationBuilder<double>(
                tween: Tween<double>(begin: 0, end: selected ? 1 : 0),
                duration: AppTheme.motionFast,
                curve: AppTheme.motionCurve,
                builder: (BuildContext _, double t, Widget? __) => Icon(
                  icon,
                  size: 14,
                  color: Color.lerp(idleInk, scheme.primary, t),
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: AnimatedDefaultTextStyle(
                  duration: AppTheme.motionFast,
                  curve: AppTheme.motionCurve,
                  style: theme.textTheme.labelSmall!.copyWith(
                    color: ink,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// -------------------------------------------------------------------- 页脚

class _DrawerFooter extends StatelessWidget {
  const _DrawerFooter();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      child: Text(
        'CC记账 · 数据只在这台设备上',
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------- 搜索入口

/// 抽屉里的搜索框（长得像输入框，其实是个按钮）。
///
/// 做成「看起来是输入框」而不是一个放大镜图标：输入框的形态本身在说
/// 「这里可以打字」，用户不用猜。点下去进搜索页，那边才有真正的焦点和键盘。
class _DrawerSearchEntry extends StatelessWidget {
  const _DrawerSearchEntry();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
      child: PressableScale(
        scale: AppTheme.pressScaleCard,
        child: InkWell(
          key: const ValueKey<String>('drawer-search'),
          borderRadius: BorderRadius.circular(AppTheme.radiusField),
          onTap: () {
            final NavigatorState navigator = Navigator.of(context);
            navigator.pop();
            ScreenSearchScreen.push(navigator.context);
          },
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(AppTheme.radiusField),
            ),
            child: Row(
              children: <Widget>[
                Icon(
                  Icons.search_rounded,
                  size: 16,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '搜索功能',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant.withValues(alpha: 0.8),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
