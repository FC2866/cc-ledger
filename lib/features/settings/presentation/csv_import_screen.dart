import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../../core/export/csv_import_service.dart';
import '../../../../core/export/csv_importer.dart';
import '../../../../core/money.dart';
import '../../../../shared/utils/app_page_route.dart';
import '../../../../shared/utils/export_helper.dart';
import '../../../app/config/app_theme.dart';
import '../../../../shared/widgets/app_toast.dart';
import '../../../../shared/widgets/ledger_app_bar.dart';
import '../../../../features/transactions/data/models/snapshot_model.dart';
import '../../../../features/transactions/domain/transaction_filter.dart';
import '../../../../features/transactions/presentation/providers/filter_providers.dart';
import '../../../../features/transactions/presentation/providers/snapshot_providers.dart';
import '../../../../features/transactions/presentation/screens/transaction_list_screen.dart';
import '../../../../shared/widgets/empty_state_widget.dart';
import '../../../../shared/widgets/pressable_scale.dart';

/// CSV 导入（V10 二）。
///
/// 【为什么先预检再执行】导入是少数「点一下就能改掉几百条数据」的操作。
/// 直接把文件灌进去，用户看到的只是一个转圈和一句「成功」，出问题要等到
/// 月底对不上账才发现。所以这里分两步：先说清「会发生什么」（几笔能进、
/// 几笔重复、哪几行有问题），再让他按确认。
///
/// 【为什么不做撤销】撤销需要记住整批 id 并逐条反向冲正，而 App 已经有
/// 更硬的东西：本地快照。所以确认框里直接给「先存快照再导入」这个选项 ——
/// 提示语谁都会写，写完之后用户仍然只按一个键，那就等于没写。
///
/// 【快照在写入之前建】先 `create(reason: before_import)` 再执行导入：
/// 顺序反过来，导入中途抛异常就留不下一份「导入前」的状态，快照就白存了。
class CsvImportScreen extends ConsumerStatefulWidget {
  const CsvImportScreen({super.key});

  static Future<void> push(BuildContext context) {
    return Navigator.of(context).push<void>(
      AppPageRoute<void>(
        builder: (BuildContext _) => const CsvImportScreen(),
      ),
    );
  }

  @override
  ConsumerState<CsvImportScreen> createState() => _CsvImportScreenState();
}

class _CsvImportScreenState extends ConsumerState<CsvImportScreen> {
  CsvImportPlan? _plan;
  String? _sourceName;
  bool _busy = false;

  Future<void> _preview(String text, String sourceName) async {
    setState(() {
      _busy = true;
    });
    try {
      final CsvImportPlan plan =
          await ref.read(csvImportServiceProvider).plan(text);
      if (!mounted) return;
      setState(() {
        _plan = plan;
        _sourceName = sourceName;
      });
    } catch (error) {
      if (!mounted) return;
      AppToast.error(context, '读取失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  Future<void> _pasteFromClipboard() async {
    final ClipboardData? data = await Clipboard.getData('text/plain');
    final String text = (data?.text ?? '').trim();
    if (!mounted) return;
    if (text.isEmpty) {
      AppToast.info(context, '剪贴板里没有文本');
      return;
    }
    await _preview(text, '剪贴板');
  }

  Future<void> _pickExportedFile() async {
    final List<File> files = await ExportHelper.listCsvFiles();
    // 目录路径在进面板之前取一次：builder 是同步的，里面 await 不了，
    // 而且用户点「复制路径」时拿到的必须是同一个字符串。
    final String dir = await ExportHelper.targetDirectory();
    if (!mounted) return;
    if (files.isEmpty) {
      // 目录里一份 CSV 都没有，八成是 ROM 把 databases 藏起来了，
      // 或者用户从来没导出过 —— 两条都不该只丢一句「没有文件」了事。
      await _showNoFileDialog();
      return;
    }
    final File? picked = await showModalBottomSheet<File>(
      context: context,
      builder: (BuildContext sheetContext) {
        final ThemeData theme = Theme.of(sheetContext);
        return SafeArea(
          child: Column(
            key: const ValueKey<String>('csv-import-file-sheet'),
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        '选一个导出过的 CSV',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    _CopyPathButton(
                      buttonKey: const ValueKey<String>('csv-import-copy-path'),
                      onTap: _copyExportPath,
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Text(
                  '导出目录：$dir',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: files.length,
                  itemBuilder: (BuildContext _, int index) {
                    final File file = files[index];
                    final String name = file.uri.pathSegments.last;
                    return ListTile(
                      key: ValueKey<String>('csv-import-file-$index'),
                      leading: const Icon(Icons.description_outlined),
                      title: Text(name),
                      subtitle: Text(_sizeText(file)),
                      onTap: () => Navigator.of(sheetContext).pop(file),
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    try {
      final String text = await picked.readAsString();
      if (!mounted) return;
      await _preview(text, picked.uri.pathSegments.last);
    } catch (error) {
      if (!mounted) return;
      AppToast.error(context, '读取失败：$error');
    }
  }

  static String _sizeText(File file) {
    final int bytes = file.lengthSync();
    if (bytes < 1024) return '$bytes 字节';
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }

  /// 把导出目录复制到剪贴板。
  ///
  /// 【为什么复制路径而不是「打开文件夹」】打开目录需要 FileProvider 与
  /// 额外权限，而国产 ROM 常常把 databases 目录整个藏起来 —— 给了按钮
  /// 也打不开。复制一段路径，用户粘到文件管理器地址栏里就能到。
  Future<void> _copyExportPath() async {
    final String dir = await ExportHelper.targetDirectory();
    if (!mounted) return;
    await Clipboard.setData(ClipboardData(text: dir));
    if (!mounted) return;
    AppToast.success(context, '路径已复制：$dir');
  }

  /// 导出目录里一份 CSV 都没有时的出口：说清路径、给复制按钮、给下一步。
  Future<void> _showNoFileDialog() async {
    final String dir = await ExportHelper.targetDirectory();
    if (!mounted) return;
    final bool? copy = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        final ThemeData theme = Theme.of(dialogContext);
        return AlertDialog(
          key: const ValueKey<String>('csv-import-no-file-dialog'),
          title: const Text('这个目录里还没有 CSV'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '先回流水页导出一次，或者把 CSV 复制粘贴进来。'
                '有些系统会把下面这个目录藏起来，复制路径粘到文件管理器就能打开。',
                style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
              ),
              const SizedBox(height: 10),
              SelectableText(
                dir,
                key: const ValueKey<String>('csv-import-no-file-path'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
              key: const ValueKey<String>('csv-import-no-file-cancel'),
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('知道了'),
            ),
            FilledButton(
              key: const ValueKey<String>('csv-import-no-file-copy'),
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('复制路径'),
            ),
          ],
        );
      },
    );
    if (copy != true || !mounted) return;
    await Clipboard.setData(ClipboardData(text: dir));
    if (!mounted) return;
    AppToast.success(context, '路径已复制：$dir');
  }

  Future<void> _execute() async {
    final CsvImportPlan? plan = _plan;
    if (plan == null || !plan.hasWork) return;

    final _ImportConfirmResult? choice = await _confirmBeforeImport(plan);
    if (choice == null || !mounted) return;

    setState(() {
      _busy = true;
    });
    SnapshotModel? snapshot;
    try {
      if (choice.saveSnapshot) {
        // 顺序不能反：快照必须在写入之前建，否则导入中途抛异常，
        // 手里那份「导入前」的状态已经不存在了。
        snapshot = await ref.read(snapshotListProvider.notifier).createSnapshot(
              reason: kSnapshotReasonBeforeImport,
              label: '导入前 · ${plan.importable} 笔',
            );
      }
      final CsvImportResult result =
          await ref.read(csvImportServiceProvider).execute(plan);
      if (!mounted) return;
      // 导入写的是流水与余额，让首页、统计、排行全部重建。
      ref.read(ledgerRevisionProvider.notifier).bump();
      setState(() {
        _plan = null;
        _sourceName = null;
      });
      final String tail =
          result.failed.isEmpty ? '' : '，${result.failed.length} 条失败';
      // 【两条后路（V22 L7 / L8）】原来的提示只带「看快照」，那管的是「导错了」；
      // 更常见的问题是「导进来了，对不对」—— 以前没人管，用户只能自己去流水页翻。
      // 现在写出成功就带「看这几笔」：把筛选条件临时收窄到刚入库的那批 id。
      // SnackBar 只放得下一个动作，所以快照入口不占动作位，改用一条 info 说明。
      // 快照的回滚提示不单独弹一条：连着两条 SnackBar 会互相顶掉，
      // 第一条的「看这几笔」动作就按不着了。并进同一句里。
      final String savedNote =
          snapshot == null ? '' : '；已存快照「${snapshot.label}」可回滚';
      if (result.imported > 0) {
        AppToast.success(
          context,
          '导入了 ${result.imported} 笔$tail$savedNote',
          actionLabel: '看这几笔',
          onAction: () => _openImported(result),
        );
      } else {
        AppToast.error(context, '没有写入任何流水$tail，文件里的行都没通过校验');
      }
    } catch (error) {
      if (!mounted) return;
      final String hint =
          snapshot == null ? '' : '（导入前已存快照「${snapshot.label}」，可以去本地快照回滚）';
      AppToast.error(context, '导入失败：$error$hint');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  /// 打开「只看刚导入的这几笔」（V22 L8）。
  ///
  /// 【为什么先设条件再跳】流水页读的是当前的筛选状态；反过来做
  /// （先进去再改条件）用户会先看到全量列表再被筛一下，中间那一帧
  /// 闪过去就是「我明明什么都还没点，列表自己变了」。
  ///
  /// 【为什么只留 ids】其它条件一律清掉。否则「只看这 12 笔」被上个月
  /// 的日期区间或某个关键词挡住，用户看到的是 0 笔 —— 刚导完就显示
  /// 「没有记录」，那是最吓人的一种空。
  void _openImported(CsvImportResult result) {
    if (!mounted) return;
    ref.read(transactionFilterProvider.notifier).setFilter(
          TransactionFilter(ids: result.importedIds.toSet()),
        );
    TransactionListScreen.push(context);
  }

  /// 写入前的确认框。
  ///
  /// 【为什么默认勾上「先存快照」】这一屏的数字已经在上面摆过了，用户按的
  /// 一下仍然会改掉几百条数据。默认勾选 = 默认走安全路径，取消勾选是
  /// 一个明确的「我知道不用」动作，而不是默认冒险、想安全才额外点一下。
  Future<_ImportConfirmResult?> _confirmBeforeImport(CsvImportPlan plan) {
    bool saveSnapshot = true;
    return showDialog<_ImportConfirmResult>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setLocalState) {
            final ThemeData theme = Theme.of(context);
            final ColorScheme scheme = theme.colorScheme;
            final int newCategoryCount = plan.pendingCategories.length;
            final String countLine = newCategoryCount == 0
                ? '即将写入 ${plan.importable} 笔流水。'
                : '即将写入 ${plan.importable} 笔流水，并新建 $newCategoryCount 个分类。';
            return AlertDialog(
              key: const ValueKey<String>('csv-import-confirm-dialog'),
              title: const Text('确认写入'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    countLine,
                    key: const ValueKey<String>('csv-import-confirm-count'),
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.5),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '写入之后不能撤销，只能靠快照回滚。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 4),
                  InkWell(
                    key: const ValueKey<String>('csv-import-confirm-snapshot'),
                    borderRadius: BorderRadius.circular(AppTheme.radiusSmall),
                    onTap: () => setLocalState(() {
                      saveSnapshot = !saveSnapshot;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        vertical: 8,
                        horizontal: 2,
                      ),
                      child: Row(
                        children: <Widget>[
                          Icon(
                            saveSnapshot
                                ? Icons.check_box_rounded
                                : Icons.check_box_outline_blank_rounded,
                            size: AppTheme.iconSm + 2,
                            color: saveSnapshot
                                ? scheme.primary
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '先存一份快照再导入',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  // 【取消快照的补丁（V22 L7）】点掉勾选框之后，框里一直是
                  // 同一句话，用户看不出「我不勾」意味着什么后果。
                  // 这里补一句明确的代价，并且只在取消勾选时出现 ——
                  // 常驻的警告读两次就变成装饰，只在状态变了才说话才有分量。
                  if (!saveSnapshot)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        '不存快照就没有回退点：导入错了只能一条条手动删。',
                        key: const ValueKey<String>(
                          'csv-import-confirm-no-snapshot',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.error,
                          height: 1.45,
                        ),
                      ),
                    ),
                ],
              ),
              actions: <Widget>[
                TextButton(
                  key: const ValueKey<String>('csv-import-confirm-cancel'),
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('再想想'),
                ),
                FilledButton(
                  key: const ValueKey<String>('csv-import-confirm-ok'),
                  onPressed: () => Navigator.of(dialogContext).pop(
                    _ImportConfirmResult(saveSnapshot: saveSnapshot),
                  ),
                  child: const Text('写入'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final CsvImportPlan? plan = _plan;

    return Scaffold(
      key: const ValueKey<String>('csv-import-screen'),
      appBar:
          const LedgerAppBar(title: '导入 CSV', subtitle: '认表头，不认列序；坏行会逐条列出来'),
      body: ListView(
        key: const ValueKey<String>('csv-import-body'),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: <Widget>[
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            decoration: AppTheme.panelDecoration(scheme, radius: 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(
                  '认表头，不认列序',
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  '只要有「日期 / 金额(元) / 类型」三列就能导入，其余列按表头名字认。'
                  '金额读成整数分，读不出来的行会被跳过并单独告诉你。'
                  '导入前建议先去「本地快照」存一份，出问题能一键回滚。',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: <Widget>[
              Expanded(
                child: _EntryButton(
                  buttonKey: const ValueKey<String>('csv-import-paste'),
                  icon: Icons.content_paste_rounded,
                  label: '粘贴 CSV 文本',
                  onTap: _busy ? null : _pasteFromClipboard,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _EntryButton(
                  buttonKey: const ValueKey<String>('csv-import-pick'),
                  icon: Icons.folder_open_rounded,
                  label: '从导出文件选',
                  onTap: _busy ? null : _pickExportedFile,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (_busy)
            const Center(
              child: Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: SizedBox(
                  key: ValueKey<String>('csv-import-loading'),
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              ),
            )
          else if (plan == null)
            const EmptyStateWidget(
              key: ValueKey<String>('csv-import-idle'),
              icon: Icons.upload_file_rounded,
              title: '还没选文件',
              hint: '先把 CSV 粘进来或从导出目录里挑一个，这里会先告诉你会导入多少笔。',
            )
          else
            _PlanView(
              plan: plan,
              sourceName: _sourceName,
              onExecute: _busy ? null : _execute,
            ),
        ],
      ),
    );
  }
}

/// 确认框的结果：用户是否勾了「先存快照」。
///
/// 单独一个类而不是裸 bool，是因为 `null`（取消）与 `false`（不存快照但
/// 确认写入）语义完全不同 —— 用 bool? 表达很容易在某处写成 `if (x != null)`
/// 然后误把取消也当成写入。
class _ImportConfirmResult {
  const _ImportConfirmResult({required this.saveSnapshot});

  final bool saveSnapshot;
}

/// 复制路径的小按钮。导出目录被 ROM 藏起来时，它是唯一的出口。
class _CopyPathButton extends StatelessWidget {
  const _CopyPathButton({required this.buttonKey, required this.onTap});

  final Key buttonKey;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return TextButton.icon(
      key: buttonKey,
      onPressed: onTap,
      icon: const Icon(Icons.copy_rounded, size: AppTheme.iconSm),
      label: Text('复制路径', style: theme.textTheme.labelMedium),
      style: TextButton.styleFrom(
        foregroundColor: scheme.primary,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 32),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}

class _EntryButton extends StatelessWidget {
  const _EntryButton({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final Key buttonKey;
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return PressableScale(
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(AppTheme.radiusField),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            color: AppTheme.insetFill(scheme, darkAlpha: 0.4),
            borderRadius: BorderRadius.circular(AppTheme.radiusField),
            border: Border.fromBorderSide(
              AppTheme.hairlineBorder(scheme, alpha: 0.6),
            ),
          ),
          child: Column(
            children: <Widget>[
              Icon(icon, size: AppTheme.iconSm + 4, color: scheme.primary),
              const SizedBox(height: 6),
              Text(label, style: theme.textTheme.labelLarge),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlanView extends StatelessWidget {
  const _PlanView({
    required this.plan,
    required this.sourceName,
    required this.onExecute,
  });

  final CsvImportPlan plan;
  final String? sourceName;
  final VoidCallback? onExecute;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    return Column(
      key: const ValueKey<String>('csv-import-plan'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: AppTheme.panelDecoration(scheme, radius: 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                sourceName == null ? '预检结果' : '预检结果 · $sourceName',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: scheme.primary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 10),
              _PlanLine(
                lineKey: const ValueKey<String>('csv-import-count'),
                label: '能导入',
                value: '${plan.importable} 笔',
                highlight: plan.hasWork,
              ),
              if (plan.expenseCents > 0)
                _PlanLine(
                  label: '其中支出',
                  value: '￥${Money.formatCents(plan.expenseCents)}',
                ),
              if (plan.incomeCents > 0)
                _PlanLine(
                  label: '其中收入',
                  value: '￥${Money.formatCents(plan.incomeCents)}',
                ),
              if (plan.pendingCategories.isNotEmpty)
                _PlanLine(
                  label: '要新建分类',
                  value: plan.pendingCategories.keys.join('、'),
                ),
              if (plan.duplicates > 0)
                _PlanLine(
                  label: '重复跳过',
                  value: '${plan.duplicates} 笔',
                ),
            ],
          ),
        ),
        if (plan.issues.isNotEmpty) ...<Widget>[
          const SizedBox(height: 14),
          Text(
            '这些行不会导入（${plan.issues.length} 条）',
            style: theme.textTheme.labelLarge?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            key: const ValueKey<String>('csv-import-issues'),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(
              color: scheme.errorContainer.withValues(alpha: 0.28),
              borderRadius: BorderRadius.circular(AppTheme.radiusField),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                for (final CsvRowIssue issue in plan.issues.take(20))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      issue.label,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onErrorContainer,
                        height: 1.45,
                      ),
                    ),
                  ),
                if (plan.issues.length > 20)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '还有 ${plan.issues.length - 20} 条没列出来',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onErrorContainer,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        FilledButton(
          key: const ValueKey<String>('csv-import-execute'),
          onPressed: plan.hasWork ? onExecute : null,
          child: Text(
            plan.hasWork ? '导入这 ${plan.importable} 笔' : '没有可导入的行',
          ),
        ),
      ],
    );
  }
}

class _PlanLine extends StatelessWidget {
  const _PlanLine({
    this.lineKey,
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final Key? lineKey;
  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    return Padding(
      key: lineKey,
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: 84,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: highlight ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
