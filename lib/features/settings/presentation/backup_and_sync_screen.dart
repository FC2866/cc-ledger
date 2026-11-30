import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/backup/backup_orchestrator.dart';
import '../../../../core/backup/backup_providers.dart';
import '../../../../core/backup/sync_log_dao.dart';
import '../../../../core/network/webdav_credentials.dart';
import '../../../../core/network/webdav_error_mapper.dart';
import '../../../../core/network/webdav_providers.dart';
import '../../../../core/network/webdav_service.dart';
import '../../../app/config/app_theme.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/utils/feedback_helper.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../../shared/widgets/ledger_app_bar.dart';

/// 云端备份与灾难恢复设置页（指令 14）。
///
/// 页面结构对应三条用户问题，从上到下：
/// 1. 「我连得上吗」—— 凭据卡片 + 三级连通性测试（凭据 / 目录 / 探针读写）。
/// 2. 「我备份成功了吗」—— 一键加密备份 + 云端备份列表（时间、大小）。
/// 3. 「我怎么回来」—— 单条备份的恢复入口，二次确认后覆盖本地全量数据。
///
/// 一个刻意的设计：恢复是破坏性操作，所以它的入口只能从具体某一份备份进入。
/// 页面顶部没有「恢复最新备份」的大按钮 —— 那种按钮会被误触，而误触的代价是
/// 本地数据被另一台设备的旧账覆盖。
class BackupAndSyncScreen extends ConsumerStatefulWidget {
  const BackupAndSyncScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const BackupAndSyncScreen(),
      ),
    );
  }

  @override
  ConsumerState<BackupAndSyncScreen> createState() =>
      _BackupAndSyncScreenState();
}

class _BackupAndSyncScreenState extends ConsumerState<BackupAndSyncScreen> {
  final TextEditingController _baseUrlController = TextEditingController();
  final TextEditingController _userController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _prefilled = false;
  bool _saving = false;
  bool _testing = false;
  bool _backingUp = false;
  bool _loadingList = false;

  ConnectionTestResult? _testResult;

  /// 云端备份列表；null 表示还没加载过。
  List<WebDavBackupInfo>? _backups;
  String? _listError;

  /// 【V30】配置卡是否摊开。
  ///
  /// 进这一页默认就是摊开的：老用户点进来十有八九是来改地址或换账号的，
  /// 一进门先折叠起来反倒要多点一次「修改」。真正收起的时机只有一个 ——
  /// 「测试连接」当场通过，那一瞬间这套凭据被证明是能用的，收起才说得通。
  bool _editingConfig = true;

  @override
  void dispose() {
    _baseUrlController.dispose();
    _userController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  /// 把已保存的凭据灌进输入框（只灌一次，避免覆盖用户正在输入的内容）。
  void _prefill(WebDavCredentials? credentials) {
    if (_prefilled) return;
    _prefilled = true;
    _baseUrlController.text =
        credentials?.baseUrl ?? WebDavCredentials.defaultBaseUrl;
    _userController.text = credentials?.user ?? '';
    _passwordController.text = credentials?.appPassword ?? '';
    // 已配置过账号的用户打开这一页，最想看的是「云端现在有几份备份」，
    // 不该再点一次刷新。首帧之后自动拉一次（此时 ref 才允许改状态）。
    if (credentials != null && credentials.isConfigured) {
      WidgetsBinding.instance.addPostFrameCallback((Duration _) {
        if (mounted) _loadBackups(silent: false);
      });
    }
  }

  WebDavCredentials get _currentCredentials => WebDavCredentials(
        baseUrl: _baseUrlController.text,
        user: _userController.text,
        appPassword: _passwordController.text,
      );

  @override
  Widget build(BuildContext context) {
    final AsyncValue<WebDavCredentials?> credentialsAsync =
        ref.watch(webDavCredentialsProvider);
    credentialsAsync.whenData(_prefill);

    return Scaffold(
      key: const ValueKey<String>('backup-sync-screen'),
      appBar: LedgerAppBar(
        title: '云端备份',
        subtitle: '只进你自己的坚果云，端到端加密',
        actions: <Widget>[
          IconButton(
            key: const ValueKey<String>('backup-sync-refresh'),
            tooltip: '刷新云端备份列表',
            onPressed: _loadingList ? null : () => _loadBackups(silent: false),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        key: const ValueKey<String>('backup-sync-body'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
        children: <Widget>[
          _WebDavConfigCard(
            baseUrlController: _baseUrlController,
            userController: _userController,
            passwordController: _passwordController,
            saving: _saving,
            testing: _testing,
            configured: credentialsAsync.valueOrNull?.isConfigured ?? false,
            onSave: _saveCredentials,
            onTest: _testConnection,
            onClear: _clearCredentials,
            // 收起条件两个都要：凭据在册（否则「已连接」不成立），
            // 且不是摊开状态（点了「修改」就要一直摊到下次测通）。
            collapsed: !_editingConfig &&
                (credentialsAsync.valueOrNull?.isConfigured ?? false),
            onExpand: () => setState(() => _editingConfig = true),
          ),
          const SizedBox(height: 16),
          _ConnectionPanel(result: _testResult, testing: _testing),
          const SizedBox(height: 16),
          _BackupListPanel(
            backups: _backups,
            error: _listError,
            loading: _loadingList,
            backingUp: _backingUp,
            onBackupNow: _backupNow,
            onReload: () => _loadBackups(silent: false),
            onRestore: _restore,
          ),
          const SizedBox(height: 16),
          const _SyncLogPanel(),
        ],
      ),
    );
  }

  Future<void> _saveCredentials() async {
    final WebDavCredentials credentials = _currentCredentials;
    if (!credentials.isConfigured) {
      _snack('账号和应用密码都要填，否则无法连接坚果云');
      return;
    }
    setState(() => _saving = true);
    try {
      await ref.read(webDavCredentialsProvider.notifier).save(credentials);
      _snack('已保存，点「测试连接」验证一下');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clearCredentials() async {
    await ref.read(webDavCredentialsProvider.notifier).clear();
    _baseUrlController.text = WebDavCredentials.defaultBaseUrl;
    _userController.clear();
    _passwordController.clear();
    if (!mounted) return;
    setState(() {
      _testResult = null;
      _backups = null;
      _listError = null;
      // 凭据没了，「已连接」那一行就不成立，回到完整表单重新填。
      _editingConfig = true;
    });
    _snack('已退出云端账号，钥匙串里的凭据已清除');
  }

  Future<void> _testConnection() async {
    // 先存再测：用户改完地址直接点测试是常见动作，不存会测到旧凭据。
    if (_currentCredentials.isConfigured) {
      await ref
          .read(webDavCredentialsProvider.notifier)
          .save(_currentCredentials);
    }
    if (!mounted) return;
    setState(() {
      _testing = true;
      _testResult = null;
    });
    try {
      final ConnectionTestResult result =
          await ref.read(backupSyncControllerProvider).testConnection();
      if (!mounted) return;
      setState(() {
        _testResult = result;
        // 测通 = 这套凭据是能用的，配置卡立刻收成一行，把「立即备份」
        // 和备份列表往上提。失败则保持展开，好让用户就地改。
        if (result.ok) _editingConfig = false;
      });
      if (result.ok) {
        await _loadBackups(silent: true);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _testResult = null);
      _snackError(_describeError(error));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  Future<void> _loadBackups({required bool silent}) async {
    if (!silent) setState(() => _loadingList = true);
    try {
      final List<WebDavBackupInfo> list =
          await ref.read(backupSyncControllerProvider).listBackups();
      if (!mounted) return;
      setState(() {
        _backups = list;
        _listError = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _listError = _describeError(error);
        _backups = null;
      });
    } finally {
      if (mounted && !silent) setState(() => _loadingList = false);
    }
  }

  Future<void> _backupNow() async {
    final String? password = await showDialog<String>(
      context: context,
      builder: (BuildContext _) => const _BackupPasswordDialog(),
    );
    if (password == null || password.isEmpty) return;
    if (!mounted) return;
    setState(() => _backingUp = true);
    try {
      final BackupRunResult result =
          await ref.read(backupSyncControllerProvider).backupNow(password);
      if (!mounted) return;
      final StringBuffer message = StringBuffer()
        ..write('备份完成：')
        ..write(result.fileName)
        ..write('（')
        ..write(result.recordCount)
        ..write(' 条，')
        ..write(_formatBytes(result.encryptedBytes))
        ..write('）');
      if (result.upload.deletedNames.isNotEmpty) {
        message.write('，已清理 ${result.upload.deletedNames.length} 份旧备份');
      }
      if (!result.tempFilesRemoved) {
        message.write('；注意：临时文件未清理干净');
      }
      // 上传成功：轻震一下 + 带勾提示。备份是「等了几秒」的动作，
      // 没有反馈用户会怀疑到底传没传。
      FeedbackHelper.success();
      _snackSuccess(message.toString());
      await _loadBackups(silent: true);
    } catch (error) {
      if (!mounted) return;
      _snackError(_describeError(error));
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  Future<void> _restore(WebDavBackupInfo info) async {
    final String? password = await showDialog<String>(
      context: context,
      builder: (BuildContext _) => _RestoreConfirmDialog(backup: info),
    );
    if (password == null || password.isEmpty) return;
    if (!mounted) return;
    setState(() => _loadingList = true);
    try {
      final RestoreRunResult result =
          await ref.read(backupSyncControllerProvider).restoreFromRemote(
                remotePath: info.remotePath,
                masterPassword: password,
              );
      if (!mounted) return;
      // 覆盖前那张「救命快照」有没有成功，必须在结果里说清楚：
      // 没成功就等于这次恢复没有后悔药，用户应该马上知道。
      final String safety = result.safetyBackupCreated
          ? '覆盖前已存一份 ${result.safetyBackupFileName}'
          : '注意：覆盖前的自动快照没上传成功，这次没有后悔药';
      // 旧格式备份（v1）里没有模板与周期账单那三张表。必须说出来：
      // 用户看到「恢复成功」会默认「全都回来了」，而这三块是换机后
      // 重建不出来的东西 —— 一个「每月 15 号房租」的计划没了，
      // 他要到下个月 15 号才会发现。
      final String legacyNote = result.summary.isLegacy
          ? '；这份备份是旧格式（v${result.summary.sourceFormatVersion}），'
              '账户、分类、项目与流水已全部恢复，但快捷模板、周期账单'
              '与待确认草稿当时还不在备份范围里'
          : '';
      FeedbackHelper.success();
      _snackSuccess(
        '已恢复 ${result.recordCount} 条记录（覆盖本地全部记账数据）；'
        '$safety$legacyNote',
      );
    } catch (error) {
      if (!mounted) return;
      _snackError(_describeError(error));
    } finally {
      if (mounted) setState(() => _loadingList = false);
    }
  }

  /// 统一走 AppToast（指令 16）：浮动、圆角 12、2 秒、不挡底部按钮。
  void _snack(String message) => AppToast.info(context, message);

  void _snackSuccess(String message) => AppToast.success(context, message);

  void _snackError(String message) => AppToast.error(context, message);
}

String _describeError(Object error) {
  if (error is BackupOrchestrationException) return error.message;
  if (error is WebDavException) return error.message;
  return error.toString();
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }
  return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
}

String _formatTime(DateTime time) {
  String two(int v) => v.toString().padLeft(2, '0');
  return '${time.year}-${two(time.month)}-${two(time.day)} '
      '${two(time.hour)}:${two(time.minute)}';
}

/// 坚果云凭据配置卡片。
class _WebDavConfigCard extends StatelessWidget {
  const _WebDavConfigCard({
    required this.baseUrlController,
    required this.userController,
    required this.passwordController,
    required this.saving,
    required this.testing,
    required this.configured,
    required this.onSave,
    required this.onTest,
    required this.onClear,
    required this.collapsed,
    required this.onExpand,
  });

  final TextEditingController baseUrlController;
  final TextEditingController userController;
  final TextEditingController passwordController;
  final bool saving;
  final bool testing;
  final bool configured;
  final Future<void> Function() onSave;
  final Future<void> Function() onTest;
  final Future<void> Function() onClear;

  /// 【V30】填好、测通之后就收成一行「已连接 + 账号 + 修改」。
  ///
  /// 三行输入框加两个按钮占掉大半屏，而配好之后这块内容一辈子不用再看 ——
  /// 用户接下来要按的是「立即备份」和下面的备份列表，它们被挤到了两屏外。
  /// 折叠不是隐藏功能：账号名还看得见（知道自己在用哪个号），旁边那个
  /// 「修改」一点就展开回原样，路径只有一步。
  final bool collapsed;

  /// 折叠态点「修改」时展开回编辑态。
  final VoidCallback onExpand;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (collapsed) return _buildCollapsed(context, theme);
    return Card(
      key: const ValueKey<String>('webdav-config-card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.cloud_outlined, size: 20),
                const SizedBox(width: 8),
                Text('坚果云 WebDAV', style: theme.textTheme.titleMedium),
                const Spacer(),
                if (configured)
                  const Chip(
                    key: ValueKey<String>('webdav-configured-chip'),
                    label: Text('已配置'),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '备份走你自己的坚果云账号，数据不经过任何第三方服务器。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('webdav-base-url-field'),
              controller: baseUrlController,
              decoration: const InputDecoration(
                labelText: '服务器地址',
                hintText: WebDavCredentials.defaultBaseUrl,
                border: OutlineInputBorder(),
                isDense: true,
              ),
              keyboardType: TextInputType.url,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('webdav-user-field'),
              controller: userController,
              decoration: const InputDecoration(
                labelText: '账号',
                hintText: '坚果云注册邮箱',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              keyboardType: TextInputType.emailAddress,
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('webdav-password-field'),
              controller: passwordController,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '应用密码',
                helperText: '这是坚果云「第三方应用管理」里生成的专用密码，不是登录密码',
                helperMaxLines: 2,
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: <Widget>[
                Expanded(
                  child: FilledButton.icon(
                    key: const ValueKey<String>('webdav-test-connection'),
                    onPressed: testing ? null : () => onTest(),
                    icon: testing
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.wifi_tethering_rounded),
                    label: Text(testing ? '测试中…' : '测试连接'),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  key: const ValueKey<String>('webdav-save'),
                  onPressed: saving ? null : () => onSave(),
                  child: const Text('保存'),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                key: const ValueKey<String>('webdav-clear'),
                onPressed: () => onClear(),
                child: const Text('退出云端账号'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 折叠态：一行账号 + 一个「修改」。
  ///
  /// 为什么留账号名而不是只写「已连接」：坚果云允许多个账号，用户下次
  /// 打开这一页要能一眼确认「备份进的是哪个邮箱」，那是最容易搞错的一件事。
  /// 邮箱过长时省略号截断，点「修改」展开就能看全。
  Widget _buildCollapsed(BuildContext context, ThemeData theme) {
    final ColorScheme scheme = theme.colorScheme;
    final String account = userController.text.trim();
    return Card(
      key: const ValueKey<String>('webdav-config-card'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          children: <Widget>[
            Icon(Icons.cloud_done_rounded, size: 20, color: scheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Text(
                        '坚果云已连接',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.check_circle_rounded,
                        size: 14,
                        color: AppTheme.incomeColor(theme.brightness),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    account.isEmpty ? '账号已保存在本机钥匙串' : account,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(
              key: const ValueKey<String>('webdav-config-expand'),
              onPressed: onExpand,
              child: const Text('修改'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 三级连通性测试结果面板（指令 13 的 ConnectionTestResult）。
class _ConnectionPanel extends StatelessWidget {
  const _ConnectionPanel({required this.result, required this.testing});

  final ConnectionTestResult? result;
  final bool testing;

  @override
  Widget build(BuildContext context) {
    final ConnectionTestResult? data = result;
    if (data == null) {
      if (!testing) return const SizedBox.shrink();
      return const Card(
        key: ValueKey<String>('connection-panel'),
        margin: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Row(
            children: <Widget>[
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              SizedBox(width: 12),
              Text('正在校验凭据、目录与探针读写…'),
            ],
          ),
        ),
      );
    }
    final ThemeData theme = Theme.of(context);
    return Card(
      key: const ValueKey<String>('connection-panel'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  data.ok ? Icons.check_circle_rounded : Icons.error_rounded,
                  size: 20,
                  color: data.ok ? Colors.green : theme.colorScheme.error,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    data.summary,
                    key: const ValueKey<String>('connection-summary'),
                    style: theme.textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ...List<Widget>.generate(data.steps.length, (int index) {
              final ConnectionProbeStep step = data.steps[index];
              return Padding(
                key: ValueKey<String>('connection-step-$index'),
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Icon(
                      step.ok ? Icons.done_rounded : Icons.close_rounded,
                      size: 16,
                      color: step.ok ? Colors.green : theme.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(step.label, style: theme.textTheme.labelLarge),
                          Text(
                            step.detail,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${step.elapsed.inMilliseconds} ms',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              );
            }),
            const SizedBox(height: 8),
            Text(
              '总耗时 ${data.totalElapsed.inMilliseconds} ms · 目录 ${data.remoteDir}',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一键备份 + 云端备份列表。
class _BackupListPanel extends StatelessWidget {
  const _BackupListPanel({
    required this.backups,
    required this.error,
    required this.loading,
    required this.backingUp,
    required this.onBackupNow,
    required this.onReload,
    required this.onRestore,
  });

  final List<WebDavBackupInfo>? backups;
  final String? error;
  final bool loading;
  final bool backingUp;
  final Future<void> Function() onBackupNow;
  final Future<void> Function() onReload;
  final Future<void> Function(WebDavBackupInfo) onRestore;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final List<WebDavBackupInfo>? list = backups;
    return Card(
      key: const ValueKey<String>('backup-list-panel'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.backup_outlined, size: 20),
                const SizedBox(width: 8),
                Text('云端备份', style: theme.textTheme.titleMedium),
                const Spacer(),
                if (list != null)
                  Text(
                    '${list.length} 份',
                    key: const ValueKey<String>('backup-count'),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '每次备份都会加密后上传，云端最多保留 10 份，最旧的自动清理。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey<String>('backup-now'),
              onPressed: backingUp ? null : () => onBackupNow(),
              icon: backingUp
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.cloud_upload_outlined),
              label: Text(backingUp ? '备份中…' : '一键加密备份'),
            ),
            const SizedBox(height: 12),
            if (loading && list == null)
              const Padding(
                key: ValueKey<String>('backup-list-loading'),
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (error != null)
              Padding(
                key: const ValueKey<String>('backup-list-error'),
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      error!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton(
                      key: const ValueKey<String>('backup-list-retry'),
                      onPressed: () => onReload(),
                      child: const Text('重试'),
                    ),
                  ],
                ),
              )
            else if (list == null || list.isEmpty)
              Padding(
                key: const ValueKey<String>('backup-list-empty'),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: <Widget>[
                    Icon(
                      Icons.cloud_off_outlined,
                      size: AppTheme.iconMd,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        '云端还没有备份。点上面的按钮上传第一份。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            else
              Column(
                key: const ValueKey<String>('backup-list-body'),
                children: <Widget>[
                  for (final WebDavBackupInfo info in list)
                    ListTile(
                      key: ValueKey<String>('backup-item-${info.name}'),
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: const Icon(Icons.lock_outline_rounded, size: 20),
                      title: Text(
                        _formatTime(info.createdAt),
                        style: theme.textTheme.bodyMedium,
                      ),
                      subtitle: Text(
                        '${info.name} · ${_formatBytes(info.sizeBytes)}',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      trailing: TextButton(
                        key: ValueKey<String>('backup-restore-${info.name}'),
                        onPressed: () => onRestore(info),
                        child: const Text('恢复'),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// 最近同步日志（sync_logs 只读视图）。
class _SyncLogPanel extends ConsumerWidget {
  const _SyncLogPanel();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final AsyncValue<List<SyncLogEntry>> async =
        ref.watch(recentSyncLogsProvider);
    final ThemeData theme = Theme.of(context);
    return Card(
      key: const ValueKey<String>('sync-log-panel'),
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                const Icon(Icons.receipt_long_outlined, size: 20),
                const SizedBox(width: 8),
                Text('最近同步记录', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            async.when(
              loading: () => const Padding(
                key: ValueKey<String>('sync-log-loading'),
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(),
              ),
              error: (Object error, StackTrace _) => Text(
                '日志读取失败：$error',
                key: const ValueKey<String>('sync-log-error'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
              data: (List<SyncLogEntry> logs) {
                if (logs.isEmpty) {
                  return Row(
                    key: const ValueKey<String>('sync-log-empty'),
                    children: <Widget>[
                      Icon(
                        Icons.history_toggle_off_rounded,
                        size: AppTheme.iconMd,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          '还没有同步记录',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  );
                }
                return Column(
                  key: const ValueKey<String>('sync-log-list'),
                  children: <Widget>[
                    for (final SyncLogEntry log in logs)
                      Padding(
                        key: ValueKey<String>('sync-log-${log.id}'),
                        padding: const EdgeInsets.only(top: 6),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Icon(
                              log.isSuccess
                                  ? Icons.check_rounded
                                  : Icons.error_outline_rounded,
                              size: AppTheme.iconXs,
                              color: log.isSuccess
                                  ? Colors.green
                                  : theme.colorScheme.error,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                log.isSuccess
                                    ? '${_formatTime(log.syncDateTime)} · 成功 · ${log.fileName}'
                                    : '${_formatTime(log.syncDateTime)} · 失败 · ${log.errorMessage ?? "未知原因"}',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

/// 一键备份前输入加密口令。
class _BackupPasswordDialog extends StatefulWidget {
  const _BackupPasswordDialog();

  @override
  State<_BackupPasswordDialog> createState() => _BackupPasswordDialogState();
}

class _BackupPasswordDialogState extends State<_BackupPasswordDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _obscure = true;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      key: const ValueKey<String>('backup-password-dialog'),
      title: const Text('设置备份口令'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '这份口令用来加密云端备份。恢复时必须输入同一个口令，忘记就无法解开。',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey<String>('backup-password-field'),
            controller: _controller,
            obscureText: _obscure,
            autofocus: true,
            decoration: InputDecoration(
              labelText: '加密口令',
              border: const OutlineInputBorder(),
              isDense: true,
              suffixIcon: IconButton(
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_off_rounded
                      : Icons.visibility_rounded,
                  size: AppTheme.iconSm,
                ),
              ),
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('backup-password-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('backup-password-confirm'),
          onPressed: () {
            final String value = _controller.text;
            if (value.isEmpty) return;
            Navigator.of(context).pop(value);
          },
          child: const Text('开始备份'),
        ),
      ],
    );
  }
}

/// 恢复前的二次确认：警告 + 口令 + 勾选。
class _RestoreConfirmDialog extends StatefulWidget {
  const _RestoreConfirmDialog({required this.backup});

  final WebDavBackupInfo backup;

  @override
  State<_RestoreConfirmDialog> createState() => _RestoreConfirmDialogState();
}

class _RestoreConfirmDialogState extends State<_RestoreConfirmDialog> {
  final TextEditingController _controller = TextEditingController();
  bool _acknowledged = false;

  @override
  void initState() {
    super.initState();
    // 口令输入框自己会重绘，但对话框底部的按钮不属于它 —— 不监听的话
    // 用户输完口令按钮还是灰的，得再点一下别处才亮。
    _controller.addListener(_handleTextChanged);
  }

  void _handleTextChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_handleTextChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      key: const ValueKey<String>('restore-confirm-dialog'),
      title: const Text('确认恢复这份备份？'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Container(
              key: const ValueKey<String>('restore-warning'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
              ),
              child: Text(
                '恢复将覆盖当前设备上的所有记账数据，且无法撤销。请确保密码正确！'
                '\n覆盖前会自动往云端存一份 safety-before-restore 快照，万一口令或文件不对还能退回来。',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onErrorContainer,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '${_formatTime(widget.backup.createdAt)} · '
              '${_formatBytes(widget.backup.sizeBytes)}',
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey<String>('restore-password-field'),
              controller: _controller,
              obscureText: true,
              decoration: const InputDecoration(
                labelText: '备份口令',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 4),
            CheckboxListTile(
              key: const ValueKey<String>('restore-acknowledge'),
              value: _acknowledged,
              onChanged: (bool? value) =>
                  setState(() => _acknowledged = value ?? false),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              dense: true,
              title: const Text('我明白本地数据会被覆盖'),
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('restore-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('restore-confirm'),
          onPressed: _acknowledged && _controller.text.isNotEmpty
              ? () => Navigator.of(context).pop(_controller.text)
              : null,
          child: const Text('覆盖并恢复'),
        ),
      ],
    );
  }
}
