import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../../../app/providers.dart';
import '../../../core/backup/backup_data_engine.dart';
import '../../../core/backup/backup_providers.dart';
import '../../../core/database/seed_data.dart';
import '../../../shared/utils/app_page_route.dart';
import '../../../shared/utils/export_helper.dart';
import '../../../shared/utils/feedback_helper.dart';
import '../../../shared/widgets/app_toast.dart';
import '../../../shared/widgets/ledger_app_bar.dart';
import '../../../shared/widgets/settings_group_card.dart';
import '../../auto_capture/domain/capture_draft_pool.dart';
import '../data/sample_ledger.dart';
import 'providers/last_export_provider.dart';
import 'providers/ledger_stats_providers.dart';
import 'providers/sample_ledger_providers.dart';
import 'widgets/settings_controls.dart';

/// 本地数据（V36 从设置主页拆出来的二级页）。
///
/// 【为什么这一组必须单独一页】它四行里有三行是「一年用一次」的：导出、
/// 载入示例、移除示例；第四行是唯一会毁掉数据的清空。把它们摊在主页上，
/// 等于让用户每天要滚过一段自己永远不点的东西，才能摸到底部的关于；
/// 而清空那颗红字按钮紧挨着「导出」，误触成本又最高。
///
/// 【为什么导出和清空还在同一页】它们是同一条判断链的两端：想清空之前
/// 该先导出；清完之后唯一能回来的路也是导出过的文件。分开两页，这条
/// 前后关系就断了。
class LocalDataScreen extends ConsumerStatefulWidget {
  const LocalDataScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const LocalDataScreen(),
      ),
    );
  }

  @override
  ConsumerState<LocalDataScreen> createState() => _LocalDataScreenState();
}

class _LocalDataScreenState extends ConsumerState<LocalDataScreen> {
  bool _exporting = false;
  bool _clearing = false;

  /// 示例账本的载入/移除正在进行。
  ///
  /// 和 [_clearing] 分开：载入示例不破坏任何东西，用它去禁用「清空账本」
  /// 那行会让人以为这两件事是一回事。
  bool _sampleBusy = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final AsyncValue<DateTime?> lastExport = ref.watch(lastExportAtProvider);
    final LedgerStats? stats = ref.watch(ledgerStatsProvider).valueOrNull;
    final int sampleCount =
        ref.watch(sampleLedgerCountProvider).valueOrNull ?? 0;
    final int transactions = stats?.transactions ?? 0;

    return Scaffold(
      key: const ValueKey<String>('local-data-screen'),
      appBar: const LedgerAppBar(
        title: '本地数据',
        subtitle: '导出、示例账本、清空，都在这一页',
      ),
      body: ListView(
        key: const ValueKey<String>('local-data-body'),
        padding: const EdgeInsets.fromLTRB(0, 4, 0, 40),
        children: <Widget>[
          const SettingsSectionHeader(
            key: ValueKey<String>('local-data-export-group'),
            title: '导出',
            subtitle: '导出的 JSON 是明文，请自己挑一个安全的地方存',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>('local-data-export-json'),
                leading: const SettingsIconTile(
                    Icons.file_download_outlined, SettingsTileTint.orange),
                title: const Text('导出全部账本 JSON'),
                subtitle: const Text('可读、可编辑、可导入回本应用'),
                trailing: _exporting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : SettingsTrailingValue(
                        valueKey: 'local-data-export-json-value',
                        text: _formatExportTime(lastExport.valueOrNull),
                      ),
                onTap: _exporting ? null : _exportJson,
              ),
            ],
          ),
          const SettingsSectionHeader(
            key: ValueKey<String>('local-data-sample-group'),
            title: '示例账本',
            subtitle: '33 笔跨三个月，带两个项目和一份预算，用来试着玩',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>('local-data-sample-load'),
                leading: const SettingsIconTile(
                    Icons.auto_awesome_mosaic_outlined,
                    SettingsTileTint.purple),
                title: const Text('载入示例账本'),
                subtitle: const Text('33 笔跨三个月，带两个项目和一份预算'),
                enabled: !_sampleBusy && sampleCount == 0,
                trailing: sampleCount > 0
                    ? SettingsTrailingValue(
                        valueKey: 'local-data-sample-load-value',
                        text: '$sampleCount 笔',
                      )
                    : const Icon(Icons.chevron_right_rounded, size: 18),
                onTap: _sampleBusy || sampleCount > 0 ? null : _loadSample,
              ),
              ListTile(
                key: const ValueKey<String>('local-data-sample-remove'),
                leading: const SettingsIconTile(
                    Icons.delete_sweep_outlined, SettingsTileTint.gray),
                title: const Text('移除示例账本'),
                subtitle: const Text('只删示例数据，你自己记的一笔不动'),
                enabled: !_sampleBusy && sampleCount > 0,
                onTap: _sampleBusy || sampleCount == 0 ? null : _removeSample,
              ),
            ],
          ),
          // 危险行单独成卡：它不该和「导出 JSON」挤在同一张白卡里。
          const SettingsSectionHeader(
            key: ValueKey<String>('local-data-danger-group'),
            title: '不可撤销',
            subtitle: '下面这一行会真的把数据删掉，先想清楚再点',
            subtitleGap: 6,
          ),
          SettingsGroupCard(
            children: <Widget>[
              ListTile(
                key: const ValueKey<String>('local-data-clear-data'),
                leading: SettingsIconTile(
                    Icons.delete_forever_outlined, scheme.error),
                title: Text(
                  '清空账本数据',
                  style: TextStyle(color: scheme.error),
                ),
                subtitle: const Text('删掉全部流水、账户、分类、项目与预算，不可撤销'),
                trailing: _clearing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : SettingsTrailingValue(
                        valueKey: 'local-data-clear-data-value',
                        text: transactions > 0 ? '$transactions 笔' : '',
                        tone: scheme.error,
                      ),
                onTap: _clearing ? null : _clearAllData,
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Text(
              '清空只清本机的账目，不动你传到坚果云上的备份；也不会自动帮你'
              '做一次备份 —— 要留就得先在上面导出一份，或者回上一页做云端备份。',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
      backgroundColor: scheme.surface,
    );
  }

  // ------------------------------------------------------------------ 导出

  Future<void> _exportJson() async {
    final String defaultPath = await _defaultExportPath();
    if (!mounted) return;
    final String? target = await showDialog<String>(
      context: context,
      builder: (BuildContext context) =>
          _ExportPathDialog(initialPath: defaultPath),
    );
    if (target == null || target.trim().isEmpty) return;

    setState(() => _exporting = true);
    try {
      final ExportPayload payload =
          await ref.read(backupControllerProvider).export();
      final File file = File(target.trim());
      await file.parent.create(recursive: true);
      await file.writeAsString(payload.json, flush: true);
      await ref.read(lastExportAtProvider.notifier).markNow();
      if (!mounted) return;
      _snackSuccess(
        '已导出 ${payload.recordCount} 条记录到 ${file.path}',
        actionLabel: '复制路径',
        onAction: () => ExportHelper.copyPath(file.path),
      );
    } catch (error) {
      if (!mounted) return;
      _snackError('导出失败：${_describeError(error)}');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// 默认导出位置：数据库目录旁边，文件名带时间戳。
  ///
  /// 放数据库目录而不是下载目录，是因为这是本应用一定能写的地方；
  /// 用户想换位置可以在弹窗里改。
  Future<String> _defaultExportPath() async {
    final DateTime now = DateTime.now();
    String two(int value) => value.toString().padLeft(2, '0');
    final String stamp = '${now.year}${two(now.month)}${two(now.day)}'
        '-${two(now.hour)}${two(now.minute)}${two(now.second)}';
    String dir;
    try {
      dir = await getDatabasesPath();
    } catch (_) {
      dir = Directory.systemTemp.path;
    }
    return p.join(dir, 'ledger-export-$stamp.json');
  }

  String _formatExportTime(DateTime? time) {
    if (time == null) return '从未导出';
    return _formatLogTime(time);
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

  // -------------------------------------------------------------- 示例账本

  Future<void> _loadSample() async {
    setState(() => _sampleBusy = true);
    try {
      final SampleLedgerResult result = await SampleLedger.load(
        database: ref.read(databaseProvider),
      );
      ref.read(ledgerRevisionProvider.notifier).bump();
      if (!mounted) return;
      _snackSuccess(result.alreadyLoaded
          ? '示例账本已经在里面了（${result.transactions} 笔）'
          : '已载入 ${result.transactions} 笔示例流水与 ${result.projects} 个项目');
    } catch (error) {
      if (!mounted) return;
      _snackError('载入失败：${_describeError(error)}');
    } finally {
      if (mounted) setState(() => _sampleBusy = false);
    }
  }

  Future<void> _removeSample() async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        key: const ValueKey<String>('sample-remove-dialog'),
        title: const Text('移除示例账本'),
        content: const Text('只删示例数据的流水与两个示例项目，你自己记的一笔不动。'),
        actions: <Widget>[
          TextButton(
            key: const ValueKey<String>('sample-remove-cancel'),
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const ValueKey<String>('sample-remove-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('移除'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _sampleBusy = true);
    try {
      final int removed =
          await SampleLedger.clear(database: ref.read(databaseProvider));
      ref.read(ledgerRevisionProvider.notifier).bump();
      if (!mounted) return;
      _snackSuccess('已移除 $removed 笔示例流水');
    } catch (error) {
      if (!mounted) return;
      _snackError('移除失败：${_describeError(error)}');
    } finally {
      if (mounted) setState(() => _sampleBusy = false);
    }
  }

  // ---------------------------------------------------------------- 清空数据

  Future<void> _clearAllData() async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => const _ClearDataDialog(),
    );
    if (confirmed != true || !mounted) return;
    // 清空账本不可撤销：先给一次重震动，让手指在数据消失之前先「感觉到」。
    FeedbackHelper.warning();

    setState(() => _clearing = true);
    try {
      final Database db = ref.read(databaseProvider);
      final DateTime now = DateTime.now();
      await db.transaction((Transaction txn) async {
        // 顺序按外键依赖倒着来。V20/I5 的教训：只删四张表时，templates /
        // recurring_plans / recurring_drafts 各带 account_id / category_id /
        // project_id，category_budgets 带 category_id —— DELETE FROM accounts
        // 直接被 SQLite 拦下来，用户看到「清空失败：FOREIGN KEY constraint
        // failed (787)」。下面这四张必须先走。
        await txn.delete('transactions');
        await txn.delete('recurring_drafts');
        await txn.delete('recurring_plans');
        await txn.delete('templates');
        await txn.delete('category_budgets');
        // 【V36 补漏】这两张表以前不在清空清单里，后果是「清空账本」之后：
        // budget_months 还留着本月总额度，首页预算环仍按旧额度画，
        // 用户看着一个已经没有任何流水的月份还显示「已用 0 / 3000」；
        // snapshots 还留着旧账本的整包 JSON，快照页仍能一键回滚回去 ——
        // 那等于「清空」没清干净，只是把入口藏了一下。
        // 顺序无所谓：这两张表没有外键指向别的表，也没有别表指向它们。
        await txn.delete('budget_months');
        await txn.delete('snapshots');
        await txn.delete('projects');
        await txn.delete('accounts');
        await txn.delete('categories');
        // 清完补回默认账户与分类：一个空账本连「记一笔」都点不下去。
        for (final Map<String, Object?> row
            in buildSeedAccountRows(nowMs: now.millisecondsSinceEpoch)) {
          await txn.insert('accounts', row);
        }
        for (final Map<String, Object?> row in buildSeedCategoryRows()) {
          await txn.insert('categories', row);
        }
      });
      ref.read(ledgerRevisionProvider.notifier).bump();
      // 【V36 补漏】账本清空之后，待确认草稿池里那几条还留着旧的 accountId /
      // categoryId —— 它们指向的账户与分类刚被删掉。用户点「记上」时 DAO 会
      // 以「账户不存在」整体回滚，弹一个看不懂的失败；更糟的是池子里那行
      // 还写着「微信钱包」，而库里这个名字是新种出来的另一个 id。
      // 账目没了，这几条待办的前提也就没了，一起清掉。
      await ref.read(captureDraftPoolProvider.notifier).clear();
      if (!mounted) return;
      _snackSuccess('账本已清空，账户与分类已恢复默认');
    } catch (error) {
      if (!mounted) return;
      _snackError('清空失败：${_describeError(error)}');
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  }

  // ------------------------------------------------------------------ 杂项

  String _describeError(Object error) {
    if (error is FormatException) return error.message;
    return error.toString();
  }

  void _snackSuccess(String message,
          {String? actionLabel, VoidCallback? onAction}) =>
      AppToast.success(context, message,
          actionLabel: actionLabel, onAction: onAction);

  void _snackError(String message) => AppToast.error(context, message);
}

/// 导出前确认保存路径。
///
/// 单独一个 StatefulWidget 而不是在调用处 new 一个 controller：dialog 的
/// 退场动画还在跑的时候 controller 不能先被释放，否则 TextField 会握着一个
/// 已销毁的 EditableText。
class _ExportPathDialog extends StatefulWidget {
  const _ExportPathDialog({required this.initialPath});

  final String initialPath;

  @override
  State<_ExportPathDialog> createState() => _ExportPathDialogState();
}

class _ExportPathDialogState extends State<_ExportPathDialog> {
  late final TextEditingController _controller =
      TextEditingController(text: widget.initialPath);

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
      key: const ValueKey<String>('export-path-dialog'),
      title: const Text('导出明文 JSON'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '导出的文件是未加密的明文，任何人都能直接读。'
            '确认好路径再导出，别留在共享目录里。',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.error, height: 1.5),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey<String>('export-path-field'),
            controller: _controller,
            maxLines: 2,
            minLines: 1,
            decoration: const InputDecoration(
              labelText: '保存路径',
              helperText: '目录不存在会自动创建',
            ),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('export-path-cancel'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('export-path-confirm'),
          onPressed: _controller.text.trim().isEmpty
              ? null
              : () => Navigator.of(context).pop(_controller.text),
          child: const Text('导出'),
        ),
      ],
    );
  }
}

/// 清空账本前的二次警告：必须勾选「我明白」才能点红色按钮。
///
/// 这个对话框刻意不用「确定 / 取消」：破坏性操作要给用户一个必须动手的
/// 中间步骤，勾选框比再点一次按钮更能让人停一秒。
class _ClearDataDialog extends StatefulWidget {
  const _ClearDataDialog();

  @override
  State<_ClearDataDialog> createState() => _ClearDataDialogState();
}

class _ClearDataDialogState extends State<_ClearDataDialog> {
  bool _acknowledged = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return AlertDialog(
      key: const ValueKey<String>('clear-data-dialog'),
      icon: Icon(Icons.warning_amber_rounded, color: theme.colorScheme.error),
      title: const Text('清空账本数据'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '全部流水、账户、分类、项目、预算与本地快照都会被删除，'
            '账户与分类会恢复成默认的那几个。'
            '这一步没有撤销，也不会自动帮你备份。',
            style: theme.textTheme.bodyMedium
                ?.copyWith(color: theme.colorScheme.error, height: 1.5),
          ),
          const SizedBox(height: 8),
          Text(
            '如果这些数据还要，先回去导出一份，或者做一次云端备份。',
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          CheckboxListTile(
            key: const ValueKey<String>('clear-data-acknowledge'),
            value: _acknowledged,
            onChanged: (bool? value) =>
                setState(() => _acknowledged = value ?? false),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: const Text('我明白，这些数据删了就找不回来'),
          ),
        ],
      ),
      actions: <Widget>[
        TextButton(
          key: const ValueKey<String>('clear-data-cancel'),
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          key: const ValueKey<String>('clear-data-confirm'),
          style: FilledButton.styleFrom(
            backgroundColor: theme.colorScheme.error,
            foregroundColor: theme.colorScheme.onError,
          ),
          onPressed:
              _acknowledged ? () => Navigator.of(context).pop(true) : null,
          child: const Text('清空'),
        ),
      ],
    );
  }
}
