import 'package:flutter/material.dart';

import '../features/analytics/presentation/screens/analytics_screen.dart';
import '../features/budget/presentation/budget_settings_screen.dart';
import '../features/logs/presentation/screens/operation_log_screen.dart';
import '../features/projects/presentation/project_hub_screen.dart';
import '../features/settings/presentation/ai_settings_screen.dart';
import '../features/settings/presentation/assistant_defaults_screen.dart';
import '../features/settings/presentation/backup_and_sync_screen.dart';
import '../features/settings/presentation/category_manage_screen.dart';
import '../features/settings/presentation/csv_import_screen.dart';
import '../features/settings/presentation/ledger_settings_screen.dart';
import '../features/settings/presentation/ledger_stats_screen.dart';
import '../features/settings/presentation/local_data_screen.dart';
import '../features/settings/presentation/settings_screen.dart';
import '../features/transactions/presentation/screens/account_list_screen.dart';
import '../features/transactions/presentation/screens/add_transaction_screen.dart';
import '../features/transactions/presentation/screens/draft_review_screen.dart';
import '../features/transactions/presentation/screens/recurring_plan_screen.dart';
import '../features/transactions/presentation/screens/snapshot_screen.dart';
import '../features/transactions/presentation/screens/tag_manage_screen.dart';
import '../features/transactions/presentation/screens/transaction_list_screen.dart';
import '../features/transactions/presentation/screens/transaction_search_screen.dart';

/// 一个可以被搜到的页面（V14 / P2-1）。
///
/// 【为什么单独建一份表，而不是从抽屉里现抓】抽屉只放了五个高频入口，
/// 剩下的治理类页面藏在「分类、账户与项目」二级页里 —— 从抽屉抓永远
/// 抓不全。这份表是「应用里所有能去的页面」的唯一清单，搜索、抽屉、
/// 设置页共用同一份，加页面时只改一处。
@immutable
class NavEntry {
  const NavEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.group,
    required this.open,
    this.keywords = const <String>[],
  });

  /// 稳定 id，同时用作 widget key：`screen-search-<id>`。
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;

  /// 分组名，搜索结果按组排；也是搜索关键词的一部分。
  final String group;

  /// 额外的搜索词（拼音首字母、同义词）。
  ///
  /// 【为什么手写而不是上拼音库】要搜中文页面的用户，输入的多半是
  /// 中文或页面上写着的词；补几个真会有人敲的缩写（bf 备份、fl 分类）
  /// 就够，装一个拼音词典只为这一个输入框不值。
  final List<String> keywords;

  /// 打开这个页面。统一是函数而不是 WidgetBuilder：`记一笔` 这类页面
  /// 走的是 `static push`（带返回值、带初始参数），拿不到裸 Widget。
  final Future<void> Function(BuildContext context) open;

  /// 这个条目是否命中关键词 [q]（已 trim 并转小写）。
  ///
  /// 匹配范围：标题、副标题、分组、额外关键词。任一项包含即命中 ——
  /// 用户敲「备份」时，标题「坚果云备份与恢复」和关键词「bf」都该中。
  bool matches(String q) {
    if (q.isEmpty) {
      return true;
    }
    final String needle = q.toLowerCase();
    final String haystack =
        <String>[title, subtitle, group, ...keywords].join(' ').toLowerCase();
    return haystack.contains(needle);
  }
}

/// 全应用可跳转页面清单。
///
/// 顺序就是搜索页「没输入时」的展示顺序：高频在上，治理类在下。
const List<NavEntry> kNavEntries = <NavEntry>[
  NavEntry(
    id: 'transactions',
    title: '流水明细',
    subtitle: '全部记录，按天分组，可切月份',
    icon: Icons.receipt_long_outlined,
    group: '记账',
    keywords: <String>['ls', 'liushui', 'mingxi', '账单'],
    open: _openTransactions,
  ),
  NavEntry(
    id: 'add',
    title: '记一笔',
    subtitle: '记收入、支出或转账',
    icon: Icons.add_circle_outline,
    group: '记账',
    keywords: <String>['ji', 'jizhang', '新增', '添加'],
    open: _openAdd,
  ),
  NavEntry(
    id: 'search-transactions',
    title: '搜索流水',
    subtitle: '按备注、金额、分类找某一笔',
    icon: Icons.search_rounded,
    group: '记账',
    keywords: <String>['ss', 'sousuo', '查找'],
    open: _openSearchTransactions,
  ),
  NavEntry(
    id: 'analytics',
    title: '复盘',
    subtitle: '月度趋势、分类排行、同比变化',
    icon: Icons.insights_rounded,
    group: '复盘',
    keywords: <String>['fp', 'fupan', '统计', '报表', '分析'],
    open: _openAnalytics,
  ),
  NavEntry(
    id: 'recurring',
    title: '周期账单',
    subtitle: '房租、会员，到期提醒一键记账',
    icon: Icons.event_repeat_rounded,
    group: '记账',
    keywords: <String>['zq', 'zhouqi', '定时', '固定支出'],
    open: _openRecurring,
  ),
  NavEntry(
    id: 'drafts',
    title: '待确认草稿',
    subtitle: '周期账单到期后等你确认的那几笔',
    icon: Icons.fact_check_outlined,
    group: '记账',
    keywords: <String>['cg', 'caogao', '确认'],
    open: _openDrafts,
  ),
  NavEntry(
    id: 'snapshots',
    title: '本地快照',
    subtitle: '动手前先存档，随时能退回去',
    icon: Icons.history_rounded,
    group: '记账',
    keywords: <String>['kz', 'kuaizhao', '备份点', '还原'],
    open: _openSnapshots,
  ),
  NavEntry(
    id: 'categories',
    title: '分类管理',
    subtitle: '增删分类、看本月用量',
    icon: Icons.category_outlined,
    group: '账本设置',
    keywords: <String>['fl', 'fenlei', '类目'],
    open: _openCategories,
  ),
  NavEntry(
    id: 'accounts',
    title: '账户管理',
    subtitle: '钱包、银行卡、信用卡与余额校准',
    icon: Icons.account_balance_wallet_outlined,
    group: '账本设置',
    keywords: <String>['zh', 'zhanghu', '钱包', '银行卡', '余额'],
    open: _openAccounts,
  ),
  NavEntry(
    id: 'tags',
    title: '标签管理',
    subtitle: '给流水打标签，跨分类归类',
    icon: Icons.sell_outlined,
    group: '账本设置',
    keywords: <String>['bq', 'biaoqian'],
    open: _openTags,
  ),
  NavEntry(
    id: 'projects',
    title: '项目',
    subtitle: '投入、回本、盈亏，副业单独立账',
    icon: Icons.work_outline,
    group: '账本设置',
    keywords: <String>['xm', 'xiangmu', '副业', '回本'],
    open: _openProjects,
  ),
  NavEntry(
    id: 'budget',
    title: '预算设置',
    subtitle: '每月限额、日均可用',
    icon: Icons.savings_outlined,
    group: '账本设置',
    keywords: <String>['ys', 'yusuan', '限额', '超支'],
    open: _openBudget,
  ),
  NavEntry(
    id: 'ledger-settings',
    title: '账本设置',
    subtitle: '分类、账户、标签、项目、预算的总入口',
    icon: Icons.tune_rounded,
    group: '账本设置',
    keywords: <String>['zb', 'zhangben', '结构配置'],
    open: _openLedgerSettings,
  ),
  NavEntry(
    id: 'csv-import',
    title: '导入 CSV',
    subtitle: '从别的记账软件搬过来',
    icon: Icons.upload_file_outlined,
    group: '数据',
    keywords: <String>['dr', 'daoru', '导入', '迁移', 'excel'],
    open: _openCsvImport,
  ),
  NavEntry(
    id: 'stats',
    title: '数据统计',
    subtitle: '一共记了多少笔、攒了多久',
    icon: Icons.numbers_rounded,
    group: '数据',
    keywords: <String>['tj', 'tongji', '家底'],
    open: _openStats,
  ),
  NavEntry(
    id: 'logs',
    title: '操作日志',
    subtitle: '谁在什么时候改了哪一笔',
    icon: Icons.receipt_outlined,
    group: '数据',
    keywords: <String>['rz', 'rizhi', '记录', '审计'],
    open: _openLogs,
  ),
  NavEntry(
    id: 'backup',
    title: '坚果云备份与恢复',
    subtitle: '配置账号、手动备份、从云端恢复',
    icon: Icons.cloud_sync_outlined,
    group: '云同步',
    keywords: <String>['bf', 'beifen', 'jg', 'jianguoyun', 'webdav', '同步'],
    open: _openBackup,
  ),
  NavEntry(
    id: 'settings',
    title: '通用设置',
    subtitle: '外观、首页、备份、关于',
    icon: Icons.settings_outlined,
    group: '其他',
    keywords: <String>['sz', 'shezhi', '主题', '深色', '动效'],
    open: _openSettings,
  ),
  // 【V36】三个二级页也注册进来。搜索页是按功能名找路的，
  // 用户想「导出账本」「设默认账户」「填 API Key」时，不会先想到
  // 它们藏在设置里再翻两层 —— 直接给出对应的那一页。
  NavEntry(
    id: 'local-data',
    title: '本地数据',
    subtitle: '导出 JSON、载入示例账本、清空账本',
    icon: Icons.folder_special_outlined,
    group: '数据',
    keywords: <String>[
      'dc',
      'daochu',
      '导出',
      '备份文件',
      '清空',
      'qk',
      '示例',
      'shili',
      'json'
    ],
    open: _openLocalData,
  ),
  NavEntry(
    id: 'assistant-defaults',
    title: '记账默认值',
    subtitle: '记账时默认用哪个账户、归哪个分类',
    icon: Icons.tune_rounded,
    group: '其他',
    keywords: <String>['mr', 'moren', '默认', '默认账户', '默认分类'],
    open: _openAssistantDefaults,
  ),
  NavEntry(
    id: 'ai-settings',
    title: 'AI 分析设置',
    subtitle: '四个分析按钮的开关与凭据',
    icon: Icons.auto_awesome_rounded,
    group: '其他',
    keywords: <String>['ai', 'key', 'apikey', '模型', 'moxing', '接口地址'],
    open: _openAiSettings,
  ),
];

Future<void> _openTransactions(BuildContext context) =>
    TransactionListScreen.push(context);

Future<void> _openLocalData(BuildContext context) =>
    LocalDataScreen.push(context);

Future<void> _openAssistantDefaults(BuildContext context) =>
    AssistantDefaultsScreen.push(context);

Future<void> _openAiSettings(BuildContext context) =>
    AiSettingsScreen.push(context);
Future<void> _openAdd(BuildContext context) async {
  await AddTransactionScreen.push(context);
}

Future<void> _openSearchTransactions(BuildContext context) =>
    TransactionSearchScreen.push(context);

Future<void> _openAnalytics(BuildContext context) =>
    AnalyticsScreen.push(context);

Future<void> _openRecurring(BuildContext context) =>
    RecurringPlanScreen.push(context);

Future<void> _openDrafts(BuildContext context) =>
    DraftReviewScreen.push(context);

Future<void> _openSnapshots(BuildContext context) =>
    SnapshotScreen.push(context);

Future<void> _openCategories(BuildContext context) =>
    CategoryManageScreen.push(context);

Future<void> _openAccounts(BuildContext context) =>
    AccountListScreen.push(context);

Future<void> _openTags(BuildContext context) => TagManageScreen.push(context);

Future<void> _openProjects(BuildContext context) =>
    ProjectHubScreen.push(context);

Future<void> _openBudget(BuildContext context) =>
    BudgetSettingsScreen.push(context);

Future<void> _openLedgerSettings(BuildContext context) =>
    LedgerSettingsScreen.push(context);

Future<void> _openCsvImport(BuildContext context) =>
    CsvImportScreen.push(context);

Future<void> _openStats(BuildContext context) =>
    LedgerStatsScreen.push(context);

Future<void> _openLogs(BuildContext context) =>
    OperationLogScreen.push(context);

Future<void> _openBackup(BuildContext context) =>
    BackupAndSyncScreen.push(context);

Future<void> _openSettings(BuildContext context) =>
    SettingsScreen.push(context);
