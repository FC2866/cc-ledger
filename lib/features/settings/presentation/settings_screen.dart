import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/assistant_defaults_provider.dart';
import '../../../app/config/app_theme.dart';
import '../../../app/dashboard_layout_provider.dart';
import '../../../app/glass_effect_provider.dart';
import '../../../app/reduce_motion_provider.dart';
import '../../../app/screen_search_screen.dart';
import '../../../app/theme_mode_provider.dart';
import '../../../core/app_version.dart';
import '../../../core/backup/auto_backup_scheduler.dart';
import '../../../core/backup/backup_providers.dart';
import '../../../core/backup/sync_log_dao.dart';
import '../../../core/network/webdav_credentials.dart';
import '../../../core/network/webdav_providers.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/page_header.dart';
import '../../../shared/widgets/page_surface.dart';
import '../../../shared/widgets/settings_group_card.dart';
import '../../../shared/widgets/theme_reveal.dart';
import '../../ai_assistant/domain/ai/ai_settings.dart';
import '../../auto_capture/data/capture_channel.dart';
import '../../auto_capture/presentation/providers/auto_capture_providers.dart';
import '../../auto_capture/presentation/screens/auto_capture_settings_screen.dart';
import '../../transactions/data/models/account_model.dart';
import '../../transactions/data/models/category_model.dart';
import '../../transactions/presentation/providers/account_providers.dart';
import '../../transactions/presentation/providers/category_providers.dart';
import 'backup_and_sync_screen.dart';
import 'assistant_defaults_screen.dart';
import 'ai_settings_screen.dart';
import 'local_data_screen.dart';
import 'motion_preview_sheet.dart';
import 'providers/ledger_stats_providers.dart';
import 'widgets/settings_controls.dart';

// 版本号的唯一真源在 core，这里再导出一次：以前 kAppVersion 就定义在本文件，
// 外部（测试）一直是 import 这个文件拿它，导出可让旧引用继续工作。
export '../../../core/app_version.dart';

// 版本号定义在 lib/core/app_version.dart —— 全仓库唯一真源，
// 由 tools/build_apk.sh 从 pubspec.yaml 同步并回读校验。
// 这里不再各存一份字面量：以前三处各写一个版本号，改漏一处就是
// 「设置里写 0.5.6、备份 header 写 0.5.5」这种没人会发现的对不上。

/// 作者的联系方式（V28）。
///
/// 放在这里而不是「关于」里的一句静态文字：用户想联系的时候，最烦的是
/// 「看到了但抄不走」。做成可点的一行，点一下整串进剪贴板，再去微信粘。
const String kAuthorContact = 'fc28665';

/// 设置中心（指令 15 / V27 卡片化 / V31 记账默认值 / V32 AI 分析）。
///
/// 六组内容的顺序是有讲究的：外观与首页在最上（改完立刻看得见），
/// 记账默认值与其后是「设一次管很久」的，云同步在中间（用户最怕丢的东西），
/// 本地数据在下面（有破坏性，需要翻一层才够到），关于在最后（几乎没人看）。
class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key, this.embedded = false});

  /// 是否作为 [HomeShell] 的一个 tab 显示（V15）。嵌进去时不要 AppBar。
  final bool embedded;

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext context) => const SettingsScreen(),
      ),
    );
  }

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  /// 外观分段控件的定位锚点（V30 主题铺开转场要用它的 RenderBox 当圆心）。
  ///
  /// 为什么不放在 build 里 new：每帧重建都会生成新 key，Widget 树被判成
  /// 换了身份，分段控件的选中动画会被打断。放在 State 上才稳定。
  final GlobalKey _themeSwitchKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AsyncValue<bool> autoBackup = ref.watch(autoBackupEnabledProvider);
    // 上次自动备份时间取自同步日志（自动备份成功也会 append 一条），
    // 不额外存一个时间戳：日志表本来就是「发生过什么」的唯一事实来源，
    // 再存一份迟早会和它对不上。
    final AsyncValue<List<SyncLogEntry>> logs =
        ref.watch(recentSyncLogsProvider);
    // 读盘还没回来时先按「跟随系统」画选中态：这是默认值，
    // 读完后如果用户设过浅色/深色，界面会自己跟上来。
    final ThemeMode themeMode =
        ref.watch(themeModeProvider).valueOrNull ?? ThemeMode.system;
    final bool? reduceOverride =
        ref.watch(reduceMotionOverrideProvider).valueOrNull;
    final bool reduceTransparency =
        ref.watch(reduceTransparencyProvider).valueOrNull ?? false;
    final WebDavCredentials? credentials =
        ref.watch(webDavCredentialsProvider).valueOrNull;
    final DashboardLayout layout =
        ref.watch(dashboardLayoutProvider).valueOrNull ??
            const DashboardLayout();
    final LedgerStats? stats = ref.watch(ledgerStatsProvider).valueOrNull;

    return Scaffold(
      key: const ValueKey<String>('settings-screen'),
      // 【V15】嵌进壳里时不要 AppBar，页头改由列表首项承担（可滚走）。
      appBar: widget.embedded
          ? null
          : const LedgerAppBar(title: '设置', subtitle: '外观、数据、备份都在这里'),
      // 【V51 与聊聊页对齐】大标题留在底纹上，标题以下整块收进一张微透的
      // 圆角纸里。改之前这一屏自己刷了一层实底 surface，把 [LedgerBackdrop]
      // 的纹理整片盖死 —— 四个 tab 里首页、复盘是「浮在纸上的内容」，聊聊、
      // 设置是「贴在底纹上的一块板」，切过去像换了个 App。
      //
      // 起点同样放在标题下面：34 号字压在纸上会被纸边切一刀，重量也撑不住
      // 一圈描边。非嵌入模式（从别处 push 进来）没有页头，纸直接从顶部开始。
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (widget.embedded)
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 12, 10),
              child: PageHeader(
                title: '设置',
                subtitle: '外观、数据、备份都在这里',
                padding: EdgeInsets.zero,
              ),
            ),
          Expanded(
            child: PageSurface(
              child: ListView(
                key: const ValueKey<String>('settings-body'),
                // 嵌进壳里时底部要留出胶囊 tab bar 的高度（64 + 14 + 安全区），
                // 否则滚到底最后一行会被胶囊压住。
                padding: EdgeInsets.fromLTRB(
                  0,
                  8,
                  0,
                  widget.embedded
                      ? 96 + MediaQuery.viewPaddingOf(context).bottom
                      : 32,
                ),
                children: <Widget>[
                  SettingsGroupCard(
                    children: <Widget>[
                      ListTile(
                        key: const ValueKey<String>('settings-search'),
                        leading: const SettingsIconTile(
                            Icons.search_rounded, SettingsTileTint.blue),
                        title: const Text('搜索功能'),
                        subtitle: const Text('分类、账户、备份、动效，直接跳过去'),
                        trailing:
                            const Icon(Icons.chevron_right_rounded, size: 18),
                        onTap: () => ScreenSearchScreen.push(context),
                      ),
                    ],
                  ),
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-appearance-group'),
                    title: '外观',
                    subtitle: '跟随系统时，白天浅色、夜里深色',
                  ),
                  SettingsGroupCard(
                    children: <Widget>[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                        child: SizedBox(
                          // 【V30 主题铺开】GlobalKey 挂在包住分段控件的这一层上，
                          // 而不是替换 SegmentedButton 自己的 ValueKey（那个是测试
                          // 和 golden 依赖的锚点）。
                          key: _themeSwitchKey,
                          width: double.infinity,
                          child: SegmentedButton<ThemeMode>(
                            key: const ValueKey<String>('settings-theme-mode'),
                            showSelectedIcon: false,
                            segments: const <ButtonSegment<ThemeMode>>[
                              ButtonSegment<ThemeMode>(
                                value: ThemeMode.system,
                                label: Text('跟随系统'),
                                icon: Icon(Icons.brightness_auto_outlined,
                                    size: AppTheme.iconSm),
                              ),
                              ButtonSegment<ThemeMode>(
                                value: ThemeMode.light,
                                label: Text('浅色'),
                                icon: Icon(Icons.light_mode_outlined,
                                    size: AppTheme.iconSm),
                              ),
                              ButtonSegment<ThemeMode>(
                                value: ThemeMode.dark,
                                label: Text('深色'),
                                icon: Icon(Icons.dark_mode_outlined,
                                    size: AppTheme.iconSm),
                              ),
                            ],
                            selected: <ThemeMode>{themeMode},
                            onSelectionChanged: (Set<ThemeMode> next) {
                              _setThemeMode(next.first);
                            },
                          ),
                        ),
                      ),
                      ListTile(
                        key: const ValueKey<String>('settings-reduce-motion'),
                        leading: const SettingsIconTile(
                            Icons.motion_photos_off_outlined,
                            SettingsTileTint.purple),
                        title: const Text('减少动效'),
                        subtitle: Text(_reduceMotionSubtitle(reduceOverride)),
                        trailing:
                            const Icon(Icons.chevron_right_rounded, size: 18),
                        onTap: () => _pickReduceMotion(reduceOverride),
                      ),
                      SwitchListTile.adaptive(
                        key: const ValueKey<String>(
                            'settings-reduce-transparency'),
                        secondary: const SettingsIconTile(
                            Icons.blur_off_outlined, SettingsTileTint.indigo),
                        title: const Text('实底背景'),
                        subtitle: const Text('关掉毛玻璃，低端机上更顺滑'),
                        value: reduceTransparency,
                        onChanged: (bool value) => ref
                            .read(reduceTransparencyProvider.notifier)
                            .setEnabled(value),
                      ),
                      ListTile(
                        key: const ValueKey<String>('settings-motion-preview'),
                        leading: const SettingsIconTile(
                            Icons.play_circle_outline_rounded,
                            SettingsTileTint.teal),
                        title: const Text('动效预览'),
                        subtitle: const Text('看一眼当前动效档位下的实际手感'),
                        trailing:
                            const Icon(Icons.chevron_right_rounded, size: 18),
                        onTap: () => showMotionPreview(context),
                      ),
                    ],
                  ),
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-dashboard-group'),
                    title: '首页',
                    subtitle: '首页只回答「这个月过得怎么样」，流水明细在「复盘」页的「流水」段',
                  ),
                  SettingsGroupCard(
                    children: <Widget>[
                      SwitchListTile.adaptive(
                        key: const ValueKey<String>(
                            'settings-dashboard-summary'),
                        secondary: const SettingsIconTile(
                            Icons.dashboard_outlined, SettingsTileTint.green),
                        title: const Text('概览卡'),
                        subtitle: const Text('资产结余与本月支出'),
                        value: layout.showSummary,
                        onChanged: (bool value) => ref
                            .read(dashboardLayoutProvider.notifier)
                            .setShowSummary(value),
                      ),
                      SwitchListTile.adaptive(
                        key:
                            const ValueKey<String>('settings-dashboard-banner'),
                        secondary: const SettingsIconTile(
                            Icons.event_repeat_outlined,
                            SettingsTileTint.orange),
                        title: const Text('周期账单提醒条'),
                        subtitle: const Text('到期或已生成草稿时在首页顶上一行'),
                        value: layout.showRecurringBanner,
                        onChanged: (bool value) => ref
                            .read(dashboardLayoutProvider.notifier)
                            .setShowRecurringBanner(value),
                      ),
                    ],
                  ),
                  // 【V31】记账默认值。【V36：从内嵌三行改成一行入口】
                  //
                  // 用户原话：「如果没有说用什么付款 应该有一个默认支付方式 用户可以
                  // 自己设置默认的归类 这样在记账的时候也不用再次选择了」。
                  //
                  // 三行摊在主页时，每次进设置都要先滚过它们才够得到云同步；而默认值
                  // 一年只配一次。改成一行入口之后，主页仍然直接显示「设了几项」，
                  // 不必点进去才知道自己配过没有 —— 藏得太深等于没设。
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-assistant-defaults-group'),
                    title: '记账默认值',
                    subtitle: '设好之后记账页和「聊聊」自动带上，随时可以改',
                  ),
                  const SettingsGroupCard(
                    children: <Widget>[
                      _AssistantDefaultsEntry(),
                    ],
                  ),
                  // 【V32】AI 分析。【V36：从内嵌四行改成一行入口】
                  //
                  // 四行里三项是长串（接口地址、模型名、Key），主页那格只有 132 宽，
                  // 全是省略号，等于没显示。二级页有整行宽度，能看清填的是什么。
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-ai-group'),
                    title: 'AI 分析',
                    subtitle: '只在点「分析账单」等按钮时联网，聊天本身不发送任何数据',
                  ),
                  const SettingsGroupCard(
                    children: <Widget>[
                      _AiEntry(),
                    ],
                  ),
                  // 【V35】自动记账。【V36：从内嵌组改成一行入口】
                  //
                  // 放在 AI 分析下面、云同步上面：它跟 AI 一样是「让别的程序替你干活」
                  // 的能力，但比云同步更容易被误以为在偷偷上传 —— 越靠下越容易被略过，
                  // 而这一组最需要用户真的读懂再开。
                  //
                  // 正因为它「最需要读懂」，主页就不该把三个权限行摊开：那一摊是
                  // 全页最长的一组，把每天要改的东西往后挤了一屏，而权限本身一年
                  // 只配一次。现在主页只留这一行 + 右侧状态，细节在二级页。
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-auto-capture-group'),
                    title: '自动记账',
                    subtitle: '付款完成的页面出现金额时，弹一张卡片问你记不记',
                  ),
                  const SettingsGroupCard(
                    children: <Widget>[
                      _AutoCaptureEntry(),
                    ],
                  ),
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-sync-group'),
                    title: '云同步',
                    subtitle: '数据只经过你自己的坚果云账号，本应用没有服务器',
                  ),
                  SettingsGroupCard(
                    children: <Widget>[
                      ListTile(
                        key: const ValueKey<String>('settings-backup-sync'),
                        leading: const SettingsIconTile(
                            Icons.cloud_sync_outlined, SettingsTileTint.blue),
                        title: const Text('坚果云备份与恢复'),
                        subtitle: const Text('配置账号、手动备份、从云端恢复'),
                        trailing: SettingsTrailingValue(
                          valueKey: 'settings-backup-sync-value',
                          text: credentials != null && credentials.isConfigured
                              ? '已连接 · ' + credentials.maskedUser
                              : '',
                        ),
                        onTap: () => BackupAndSyncScreen.push(context),
                      ),
                      SwitchListTile.adaptive(
                        key: const ValueKey<String>(
                            'settings-auto-backup-switch'),
                        secondary: const SettingsIconTile(
                            Icons.autorenew_rounded, SettingsTileTint.green),
                        title: const Text('静默自动备份'),
                        subtitle: Text(_autoBackupSubtitle(
                            autoBackup.value ?? false, logs)),
                        value: autoBackup.value ?? false,
                        onChanged:
                            autoBackup.isLoading ? null : _toggleAutoBackup,
                      ),
                      if (autoBackup.hasError)
                        Padding(
                          key: const ValueKey<String>(
                              'settings-auto-backup-error'),
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Text(
                            '开关状态读取失败：${autoBackup.error}',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.error),
                          ),
                        ),
                    ],
                  ),
                  // 【V36：从四行摊开改成一行入口】
                  //
                  // 原来这里四行：导出 JSON、载入示例、移除示例、清空账本。前三行
                  // 一年用一次，第四行是唯一会毁数据的那颗红字 —— 它紧挨着「导出」，
                  // 误触成本最高。挤在主页还让每天的设置页多滚一屏。
                  //
                  // 主页只留一行 + 右侧「N 笔」，是因为「我现在有多少东西可能被删」
                  // 必须在点进去之前就看得见。
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-local-group'),
                    title: '本地数据',
                    subtitle: '导出的是明文 JSON，请自己挑一个安全的地方存',
                  ),
                  SettingsGroupCard(
                    children: <Widget>[
                      ListTile(
                        key: const ValueKey<String>('settings-local-entry'),
                        leading: const SettingsIconTile(
                            Icons.folder_special_outlined,
                            SettingsTileTint.orange),
                        title: const Text('导出、示例账本、清空'),
                        subtitle: const Text('导出备份、试玩示例、清空本机数据'),
                        trailing: SettingsTrailingValue(
                          valueKey: 'settings-local-entry-value',
                          text: (stats?.transactions ?? 0) > 0
                              ? '${stats!.transactions} 笔'
                              : '',
                        ),
                        onTap: () => LocalDataScreen.push(context),
                      ),
                    ],
                  ),
                  const SettingsSectionHeader(
                    key: ValueKey<String>('settings-about-group'),
                    title: '关于',
                  ),
                  SettingsGroupCard(
                    children: <Widget>[
                      const ListTile(
                        key: ValueKey<String>('settings-version'),
                        leading: SettingsIconTile(
                            Icons.info_outline_rounded, SettingsTileTint.gray),
                        title: Text('版本'),
                        trailing: SettingsTrailingValue(
                          valueKey: 'settings-version-value',
                          text: kAppVersion,
                        ),
                      ),
                      ListTile(
                        key: const ValueKey<String>('settings-contact'),
                        leading: const SettingsIconTile(
                            Icons.chat_bubble_outline_rounded,
                            SettingsTileTint.green),
                        title: const Text('微信'),
                        subtitle: const Text('点一下整串复制，去微信搜这个号'),
                        trailing: const SettingsTrailingValue(
                          valueKey: 'settings-contact-value',
                          text: kAuthorContact,
                        ),
                        onTap: _copyContact,
                      ),
                      Padding(
                        key: const ValueKey<String>('settings-privacy'),
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                        child: Text(
                          '零服务器：本应用不运营任何后端。账本存在本机 SQLite，'
                          '备份加密后直传你自己的坚果云，开发者看不到你的任何一条记录。',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.5,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------- 外观

  /// 切换外观偏好。走主题铺开转场：拿不到控制器就直接切，别演。
  Future<void> _setThemeMode(ThemeMode mode) async {
    try {
      final BuildContext origin = _themeSwitchKey.currentContext ?? context;
      final ThemeRevealController? reveal = ThemeRevealScope.maybeOf(origin);
      if (reveal == null) {
        await ref.read(themeModeProvider.notifier).setMode(mode);
      } else {
        await reveal.switchAt(
          origin,
          () => ref.read(themeModeProvider.notifier).setMode(mode),
        );
      }
    } catch (error) {
      if (!mounted) return;
      AppToast.error(context, '外观保存失败：$error');
    }
  }

  String _reduceMotionSubtitle(bool? override) {
    if (override == null) return '跟随系统';
    return override ? '已关闭动画' : '动画全开';
  }

  Future<void> _pickReduceMotion(bool? current) async {
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (BuildContext ctx) => SafeArea(
        top: false,
        child: Container(
          decoration: AppTheme.panelDecoration(Theme.of(ctx).colorScheme),
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final MapEntry<String, bool?> e in <String, bool?>{
                '跟随系统': null,
                '动画全开': false,
                '关闭动画': true
              }.entries)
                ListTile(
                  key: ValueKey<String>('settings-reduce-motion-' + e.key),
                  title: Text(e.key),
                  trailing: current == e.value
                      ? Icon(Icons.check_rounded,
                          size: 18, color: Theme.of(ctx).colorScheme.primary)
                      : null,
                  onTap: () => Navigator.of(ctx).pop(e.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked == null) return;
    final bool? value =
        picked == '跟随系统' ? null : (picked == '关闭动画' ? true : false);
    await ref.read(reduceMotionOverrideProvider.notifier).setOverride(value);
  }

  // ---------------------------------------------------------------- 云同步

  /// 开关下面那行小字：说清「多久传一次」以及「上次是什么时候」。
  ///
  /// 三态文案，别合并：关着只强调不联网；开着没传过告诉他下一次会在什么时候
  /// 发生；开着传过给确切时间 —— 那是「它真的在工作」的唯一证据。
  String _autoBackupSubtitle(
      bool enabled, AsyncValue<List<SyncLogEntry>> logs) {
    if (!enabled) return '关闭时不产生任何网络请求';
    final List<SyncLogEntry>? list = logs.valueOrNull;
    if (list != null) {
      for (final SyncLogEntry e in list) {
        if (e.isSuccess) return '上次自动备份：${_formatLogTime(e.syncDateTime)}';
      }
    }
    return '记账后自动上传，手停下 15 秒开始，最多 5 分钟一次';
  }

  String _formatLogTime(DateTime time) {
    final DateTime now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final String clock = '${two(time.hour)}:${two(time.minute)}';
    final bool sameDay =
        time.year == now.year && time.month == now.month && time.day == now.day;
    if (sameDay) return '今天 $clock';
    final DateTime yesterday = now.subtract(const Duration(days: 1));
    if (time.year == yesterday.year &&
        time.month == yesterday.month &&
        time.day == yesterday.day) {
      return '昨天 $clock';
    }
    return '${time.month}月${time.day}日 $clock';
  }

  Future<void> _toggleAutoBackup(bool enabled) async {
    if (!enabled) {
      // 关掉时顺手清掉钥匙串里的备份口令：留着一个不再使用的口令，
      // 等于给「以后某次误开」留了一把钥匙。
      await ref.read(autoBackupPasswordStoreProvider).clear();
      await ref.read(autoBackupEnabledProvider.notifier).setEnabled(false);
      if (!mounted) return;
      _snack('已关闭静默自动备份，保存在钥匙串里的备份口令已清除');
      return;
    }

    final AutoBackupPasswordStore store =
        ref.read(autoBackupPasswordStoreProvider);
    final bool hasPassword = await store.hasPassword;
    if (!hasPassword) {
      if (!mounted) return;
      final String? password = await showDialog<String>(
        context: context,
        builder: (BuildContext context) => const _AutoBackupPasswordDialog(),
      );
      if (password == null || password.isEmpty) return;
      await store.save(password);
    }
    await ref.read(autoBackupEnabledProvider.notifier).setEnabled(true);
    if (!mounted) return;
    _snack(hasPassword ? '已开启静默自动备份' : '已开启静默自动备份，口令存进了系统钥匙串');
  }

  // ------------------------------------------------------------------ 关于

  Future<void> _copyContact() async {
    await Clipboard.setData(const ClipboardData(text: kAuthorContact));
    if (!mounted) return;
    _snackSuccess('微信号已复制：$kAuthorContact');
  }

  // ------------------------------------------------------------------ 杂项

  void _snack(String message) => AppToast.info(context, message);

  void _snackSuccess(String message,
          {String? actionLabel, VoidCallback? onAction}) =>
      AppToast.success(context, message,
          actionLabel: actionLabel, onAction: onAction);
}

/// 记账默认值在设置主页的那一行入口（V36）。
///
/// 【为什么主页还要算一次「设了几项」】三行全都没设的用户，和已经设好两项
/// 的用户，进来要做的事完全不同：前者需要一次配完，后者只是来核对。
/// 这枚状态值让两种人都不必点进去才知道自己站在哪一步。
class _AssistantDefaultsEntry extends ConsumerWidget {
  const _AssistantDefaultsEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AssistantDefaults defaults =
        ref.watch(assistantDefaultsProvider).valueOrNull ??
            const AssistantDefaults();
    final List<AccountModel> accounts =
        ref.watch(accountListNotifierProvider).valueOrNull ??
            const <AccountModel>[];
    final List<CategoryModel> categories =
        ref.watch(categoryListNotifierProvider).valueOrNull ??
            const <CategoryModel>[];

    final bool hasAccount =
        _nameOfAccount(accounts, defaults.accountId).isNotEmpty;
    final bool hasExpense =
        _nameOfCategory(categories, defaults.expenseCategoryId).isNotEmpty;
    final bool hasIncome =
        _nameOfCategory(categories, defaults.incomeCategoryId).isNotEmpty;
    final int filled =
        <bool>[hasAccount, hasExpense, hasIncome].where((bool ok) => ok).length;

    return ListTile(
      key: const ValueKey<String>('settings-assistant-defaults-entry'),
      leading: const SettingsIconTile(
        Icons.tune_rounded,
        SettingsTileTint.teal,
      ),
      title: const Text('默认账户与分类'),
      subtitle: Text(filled == 0 ? '还没设，记账时每次自己选' : '已设 $filled / 3 项'),
      trailing: SettingsTrailingValue(
        valueKey: 'settings-assistant-defaults-entry-value',
        text: filled == 0 ? '未设' : '$filled / 3',
        tone: filled == 3 ? SettingsTileTint.green : null,
      ),
      onTap: () {
        AssistantDefaultsScreen.push(context);
      },
    );
  }

  static String _nameOfAccount(List<AccountModel> accounts, String? id) {
    if (id == null) return '';
    for (final AccountModel a in accounts) {
      if (a.id == id) return a.isActive ? a.name : '';
    }
    return '';
  }

  static String _nameOfCategory(List<CategoryModel> categories, String? id) {
    if (id == null) return '';
    for (final CategoryModel c in categories) {
      if (c.id == id) return c.isArchived ? '' : c.name;
    }
    return '';
  }
}

/// AI 分析在设置主页的那一行入口（V36）。
///
/// 【状态为什么四档而不是「开 / 关」】「开着但没填 Key」是一个真实且常见的
/// 中间态：按钮看起来是亮的，点了却什么都不发生。把它显示成「开」会让用户
/// 以为能用，带他去点四次，最后才发现漏填。
class _AiEntry extends ConsumerWidget {
  const _AiEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AiSettings ai =
        ref.watch(aiSettingsProvider).valueOrNull ?? const AiSettings();
    final bool hasKey = ai.apiKey.trim().isNotEmpty;
    final String status = ai.isReady
        ? '已就绪'
        : !ai.enabled
            ? '已关闭'
            : hasKey
                ? '缺配置'
                : '没填 Key';

    return ListTile(
      key: const ValueKey<String>('settings-ai-entry'),
      leading: const SettingsIconTile(
        Icons.auto_awesome_rounded,
        SettingsTileTint.blue,
      ),
      title: const Text('开关与凭据'),
      subtitle: Text(switch (status) {
        '已就绪' => '四个固定按钮可以用了',
        '已关闭' => '关着，一次请求都不会发出',
        '缺配置' => '开着，但还差一项凭据',
        _ => '开着了，但还没填 Key',
      }),
      trailing: SettingsTrailingValue(
        valueKey: 'settings-ai-entry-value',
        text: status,
        tone: ai.isReady ? SettingsTileTint.green : null,
      ),
      onTap: () {
        AiSettingsScreen.push(context);
      },
    );
  }
}

/// 自动记账在设置主页的那一行入口（V36）。
///
/// 【它为什么只剩一行】V35 时这里是一整组：开关 + 无障碍 + 悬浮框 + 试跑。
/// 四行回答的是「怎么配」，而主页要回答的是「有没有开」—— 两件事不该挤在
/// 同一层。现在这一行只说结论（右侧状态），要配的都在二级页里。
///
/// 【为什么右侧要写状态而不是只挂箭头】自动记账是一个「打开了但没生效」
/// 特别常见的功能：总开关拨上了，无障碍没给，看起来是开的。主页这一行是
/// 用户唯一会顺手扫的地方，状态必须在这里就能看出来。
class _AutoCaptureEntry extends ConsumerWidget {
  const _AutoCaptureEntry();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool enabled = ref.watch(autoCaptureEnabledProvider);
    final CapturePermissionState? state =
        ref.watch(capturePermissionProvider).valueOrNull;
    final bool supported = state?.supported ?? false;
    final bool ready = enabled && (state?.canCapture ?? false);

    final String status;
    if (!supported) {
      status = '不可用';
    } else if (!enabled) {
      status = '未开启';
    } else if (ready) {
      status = '已开启';
    } else {
      status = '待授权';
    }

    return ListTile(
      key: const ValueKey<String>('settings-auto-capture-entry'),
      leading: const SettingsIconTile(
        Icons.auto_awesome_outlined,
        SettingsTileTint.orange,
      ),
      title: const Text('自动记账'),
      // 副标题只写「现在什么状态」，不重复组头那句「弹卡片问你记不记」：
      // 390 宽下再叠一句长文案就会折成两行，而这一行的高度全靠单行撑着。
      subtitle: Text(switch (status) {
        '不可用' => '这台设备不支持',
        '未开启' => '未开启，付款时不会有提醒',
        '待授权' => '无障碍还没放行',
        _ => '付款后弹卡片，点一下才算记上',
      }),
      trailing: SettingsTrailingValue(
        valueKey: 'settings-auto-capture-entry-value',
        text: status,
        tone: ready ? SettingsTileTint.green : null,
      ),
      onTap: () {
        AutoCaptureSettingsScreen.push(context);
      },
    );
  }
}

/// 打开自动备份时索要备份口令。
///
/// 与手动备份的对话框不同，这里多一句解释：用户需要知道这个口令会被存起来，
/// 否则「为什么自动备份不要我输密码」会变成一个安全问题。
class _AutoBackupPasswordDialog extends StatefulWidget {
  const _AutoBackupPasswordDialog();

  @override
  State<_AutoBackupPasswordDialog> createState() =>
      _AutoBackupPasswordDialogState();
}

class _AutoBackupPasswordDialogState extends State<_AutoBackupPasswordDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleChanged);
  }

  void _handleChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_handleChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      key: const ValueKey<String>('auto-backup-password-dialog'),
      title: const Text('设置备份口令'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '自动备份在后台运行，没法每次问你口令。这个口令会存进系统钥匙串'
            '（Android Keystore / iOS Keychain / Windows DPAPI），关掉开关时一起删除。',
            style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant, height: 1.5),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey<String>('auto-backup-password-field'),
            controller: _controller,
            autofocus: true,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: '备份口令',
              helperText: '必须与手动备份时用的一致，否则恢复时解不开',
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('auto-backup-password-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('auto-backup-password-confirm'),
          onPressed: _controller.text.isEmpty
              ? null
              : () => Navigator.of(context).pop(_controller.text),
          child: const Text('保存并开启'),
        ),
      ],
    );
  }
}
