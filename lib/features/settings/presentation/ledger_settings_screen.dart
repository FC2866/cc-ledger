import 'package:flutter/material.dart';

import '../../../app/config/app_theme.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/settings_group_card.dart';
import '../../budget/presentation/budget_settings_screen.dart';
import '../../logs/presentation/screens/operation_log_screen.dart';
import '../../projects/presentation/project_hub_screen.dart';
import '../../transactions/presentation/screens/account_list_screen.dart';
import '../../transactions/presentation/screens/recurring_plan_screen.dart';
import '../../transactions/presentation/screens/snapshot_screen.dart';
import '../../transactions/presentation/screens/tag_manage_screen.dart';
import 'category_manage_screen.dart';
import 'csv_import_screen.dart';
import 'ledger_stats_screen.dart';

/// 账本设置（V5 一①）：结构治理类入口的统一收口页。
///
/// 【为什么要有这一页】改之前抽屉九项平铺：分类、账户、归属、周期规则
/// 这四类是「一年动一次」的结构配置，却和「一天看三次」的流水／复盘
/// 占同样的视觉重量。想找「怎么加个账户」得把每条副标题读一遍。
///
/// 现在抽屉只留高频入口 + 这一页的入口。这一页里也按「动的频率」排：
/// 分类在最上（最常改），账户次之，项目第三，周期规则垫底。
///
/// 【V28：整页换成和设置页同一套卡片】改之前这里还是 V20 以前的写法 ——
/// 六个「橙色小标题 + 裸 ListTile + Divider」铺在页底，行没有任何容器边界。
/// 设置页在 V27 已经改成分组卡片，于是同一个 App 里两页设置长得像两个产品：
/// 用户从设置页点进来，会以为进了另一个 App 的旧版本。
/// 现在分组标题、卡片、图标色块、色板全部走 [SettingsGroupCard] 那一套，
/// 两页共用一份视觉规范（改一次两边都跟上）。
///
/// 【key 为什么沿用 drawer-*】这些入口原来是抽屉条目，测试按
/// `drawer-categories` 这类 key 断言「点它能进分类页」。搬家不该让
/// 语义变 —— 用户点的还是同一件事，只是它现在在第二层。
class LedgerSettingsScreen extends StatelessWidget {
  const LedgerSettingsScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const LedgerSettingsScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Scaffold(
      key: const ValueKey<String>('ledger-settings-screen'),
      appBar: const LedgerAppBar(title: '账本设置', subtitle: '结构、提醒、快照'),
      body: ListView(
        key: const ValueKey<String>('ledger-settings-body'),
        // 底部 40：最后一张卡片自己带 18 的下边距，再留一句说明的位置。
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 40),
        children: <Widget>[
          const SettingsSectionHeader(
            title: '结构',
            subtitle: '这些改动会影响所有历史流水，动之前建议先去「本地快照」存一份',
            // 这句副标题在 320 屏上要折三行，说明和标题之间给大一道缝，
            // 否则第一行会看起来像标题的下标。
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              _SettingsEntry(
                itemKey: 'drawer-categories',
                icon: Icons.category_outlined,
                tint: SettingsTileTint.blue,
                title: '分类管理',
                subtitle: '新增、改名、图标与归档',
                builder: (_) => const CategoryManageScreen(),
              ),
              _SettingsEntry(
                itemKey: 'drawer-accounts',
                icon: Icons.account_balance_wallet_outlined,
                tint: SettingsTileTint.indigo,
                title: '账户管理',
                subtitle: '余额、图标、停用归档',
                builder: (_) => const AccountListScreen(),
              ),
              _SettingsEntry(
                itemKey: 'drawer-projects',
                icon: Icons.flag_outlined,
                tint: SettingsTileTint.purple,
                title: '归属 / 项目',
                subtitle: '副业、专项，各算各的账',
                builder: (_) => const ProjectHubScreen(),
              ),
            ],
          ),
          const SettingsSectionHeader(
            title: '计划',
            subtitle: '这个月打算花多少，拆到每一类各多少',
          ),
          SettingsGroupCard(
            children: <Widget>[
              _SettingsEntry(
                itemKey: 'drawer-budget',
                icon: Icons.donut_small_outlined,
                tint: SettingsTileTint.orange,
                title: '预算',
                subtitle: '月度总额度 + 按分类的上限',
                builder: (_) => const BudgetSettingsScreen(),
              ),
            ],
          ),
          const SettingsSectionHeader(
            title: '周期',
            subtitle: '设一次规则，到期自动铺成待确认草稿',
          ),
          SettingsGroupCard(
            children: <Widget>[
              _SettingsEntry(
                itemKey: 'drawer-recurring',
                icon: Icons.event_repeat_rounded,
                tint: SettingsTileTint.teal,
                title: '周期账单规则',
                subtitle: '房租、会员、进货的重复规则',
                builder: (_) => const RecurringPlanScreen(),
              ),
            ],
          ),
          const SettingsSectionHeader(
            title: '整理',
            subtitle: '看得见才好整理：先数清有多少，再去改',
          ),
          SettingsGroupCard(
            children: <Widget>[
              // 【V7 三：标签】标签在库里是流水上的一个 JSON 列，没有独立表 ——
              // 于是「改一个标签名」以前根本做不到，只能一笔一笔打开流水去改。
              _SettingsEntry(
                itemKey: 'drawer-tags',
                icon: Icons.sell_outlined,
                tint: SettingsTileTint.green,
                title: '标签管理',
                subtitle: '改名、删除，看每个标签挂了几笔',
                builder: (_) => const TagManageScreen(),
              ),
              // 【V7 二：数据管理】把九个计数摊开。不做清理动作：那些在
              // 「其他」分组里各自有入口，「先看见」和「再处理」是两步。
              _SettingsEntry(
                itemKey: 'drawer-stats',
                icon: Icons.data_usage_rounded,
                tint: SettingsTileTint.blue,
                title: '数据管理',
                subtitle: '交易、账户、分类、项目、标签各有多少',
                builder: (_) => const LedgerStatsScreen(),
              ),
              // 【V10 二：导入 CSV】导出一直是单向的 —— 能导出却导不回来，
              // 那些文件就只是躺在文件夹里的附件。放在「整理」组里，
              // 和「数据管理」相邻：先看清有多少，再决定往里灌什么。
              _SettingsEntry(
                itemKey: 'drawer-csv-import',
                icon: Icons.upload_file_rounded,
                tint: SettingsTileTint.orange,
                title: '导入 CSV',
                subtitle: '把导出过的流水读回来，先预检再写入',
                builder: (_) => const CsvImportScreen(),
              ),
              // 【V9 二：操作日志】放在「整理」组最后：它不改任何数据，
              // 是「刚才发生了什么」的追溯入口，与上面三个「去改」的入口
              // 不同类，但同属「看得见」。
              _SettingsEntry(
                itemKey: 'drawer-logs',
                icon: Icons.history_rounded,
                tint: SettingsTileTint.gray,
                title: '操作日志',
                subtitle: '谁在什么时候改了什么，只记在这台手机上',
                builder: (_) => const OperationLogScreen(),
              ),
            ],
          ),
          // 【V28：快照从抽屉搬进来】上一段副标题写着「动之前建议先去
          // 本地快照存一份」，可这一页里没有那个入口 —— 用户顺着这句话
          // 找，只能退回抽屉。入口和它承诺的那句话摆在一起。
          const SettingsSectionHeader(
            title: '安全网',
            subtitle: '改结构之前先存一份：存的是整库，坏了能整份还原',
          ),
          SettingsGroupCard(
            children: <Widget>[
              _SettingsEntry(
                itemKey: 'drawer-snapshots-here',
                icon: Icons.history_rounded,
                tint: SettingsTileTint.purple,
                title: '本地快照',
                subtitle: '手动存一份，随时还原到那一刻',
                builder: (_) => const SnapshotScreen(),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              '账户与分类被归档后不会消失：历史流水仍然显示原来的名字，'
              '只是新建流水时不再出现在选择列表里。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 一行入口。
///
/// 和设置页的 ListTile 行同一套比例：38 的图标块、bodyMedium 的标题、
/// bodySmall 的副标题。这里比设置页多一项 [tint] —— 一页十行如果没有
/// 颜色，眼睛只能在副标题里逐个找。
class _SettingsEntry extends StatelessWidget {
  const _SettingsEntry({
    required this.itemKey,
    required this.icon,
    required this.tint,
    required this.title,
    required this.subtitle,
    required this.builder,
  });

  final String itemKey;
  final IconData icon;
  final Color tint;
  final String title;
  final String subtitle;
  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return ListTile(
      key: ValueKey<String>(itemKey),
      // 行高给到 64：副标题会占满一行，56 的默认高度会让上下两侧贴边。
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      leading: SettingsIconTile(icon, tint, size: 34),
      title: Text(
        title,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
          letterSpacing: -0.1,
        ),
      ),
      subtitle: Padding(
        padding: const EdgeInsets.only(top: 2),
        child: Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ),
      trailing: Icon(
        Icons.chevron_right_rounded,
        size: AppTheme.iconSm,
        color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
      ),
      onTap: () => Navigator.of(context).push<void>(
        AppPageRoute<void>(builder: builder),
      ),
    );
  }
}
