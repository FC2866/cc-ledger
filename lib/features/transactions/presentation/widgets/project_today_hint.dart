import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/config/app_theme.dart';
import '../../../projects/domain/project_calculator.dart';
import '../../../projects/presentation/providers/project_providers.dart';
import '../../data/models/recurring_draft_model.dart';
import '../../data/models/transaction_model.dart';
import '../providers/draft_providers.dart';
import '../providers/transaction_providers.dart';

/// 记账页选完项目后的一行「今日已投入」（指令 23 一③）。
///
/// 【为什么只提示不拦】摆摊一天进两趟货是正常的，把「同一天同项目」
/// 当成重复直接拦下来，用户要么绕过去、要么干脆不记。这里只把事实摆出来：
/// 已入账多少、还有多少待确认、有几笔金额相近 —— 判断权留给用户。
///
/// 【为什么不用 DAO 查】记账页要秒开，为一个提示多打三次库不划算。
/// 今日已入账走 projectMetricsFamily（详情页本来就要算，缓存共享），
/// 草稿走 recurringDraftListProvider（首页横幅已经在刷），
/// 相近支出从当前已加载的流水里数。
class ProjectTodayHint extends ConsumerStatefulWidget {
  const ProjectTodayHint({
    super.key,
    required this.projectId,
    required this.draftAmountCents,
    required this.type,
  });

  final String projectId;

  /// 当前键盘上输入的金额（分）。null 表示还没输入，此时不数相近笔数。
  final int? draftAmountCents;
  final TransactionType type;

  @override
  ConsumerState<ProjectTodayHint> createState() => _ProjectTodayHintState();
}

class _ProjectTodayHintState extends ConsumerState<ProjectTodayHint> {
  /// 相近笔数的记忆（见 [_countSimilar]）。三个键一起变才重算。
  List<TransactionModel>? _cachedList;
  int? _cachedYuan;
  String? _cachedProject;
  int _cachedCount = 0;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;

    final ProjectMetrics? metrics =
        ref.watch(projectMetricsFamily(widget.projectId)).valueOrNull;
    final List<RecurringDraftModel> drafts =
        ref.watch(recurringDraftListProvider).valueOrNull ??
            const <RecurringDraftModel>[];

    int pendingCents = 0;
    for (final RecurringDraftModel d in drafts) {
      if (d.projectId != widget.projectId) continue;
      if (d.type == TransactionType.transfer) continue;
      pendingCents += d.amountCents;
    }

    final int bookedCents = metrics?.todayExpenseCents ?? 0;
    final int similar = _countSimilar();

    if (bookedCents == 0 && pendingCents == 0 && similar == 0) {
      return const SizedBox.shrink();
    }

    final List<String> parts = <String>[];
    if (bookedCents > 0) {
      parts.add('今日已投入 ￥${_yuan(bookedCents)}');
    }
    if (pendingCents > 0) {
      parts.add('另有 ￥${_yuan(pendingCents)} 待确认');
    }
    if (similar > 0) {
      parts.add('今天已有 $similar 笔相近支出');
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
      child: Row(
        key: const ValueKey<String>('add-tx-project-today'),
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(
            Icons.info_outline_rounded,
            size: AppTheme.iconXs,
            color: scheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              parts.join(' · '),
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: scheme.onSurfaceVariant, height: 1.4),
            ),
          ),
        ],
      ),
    );
  }

  /// 今天在这个项目里、金额相差 ±10% 的已入账支出笔数。
  ///
  /// 只看支出：收入方向重复更少见，而且同一笔工资分两次进账是合理的。
  ///
  /// 【按整数元节流】键盘每敲一个数字都会重建这一行，而 ±10% 的带宽远大于
  /// 1 元 —— 同一个整数元内，遍历结果不会变。命中条件里带上列表实例，
  /// 是因为 provider 一刷新就会给出新 List：那时必须重算，否则提示会停在
  /// 上一次的数字上。
  int _countSimilar() {
    final int? cents = widget.draftAmountCents;
    if (cents == null || cents <= 0 || widget.type != TransactionType.expense) {
      return 0;
    }
    // watch 一定要执行：它同时是这一行的订阅。跳过就等于数据变了不重建。
    final List<TransactionModel>? list =
        ref.watch(transactionListNotifierProvider).valueOrNull;
    if (list == null) return 0;

    final int yuan = cents ~/ 100;
    if (identical(list, _cachedList) &&
        yuan == _cachedYuan &&
        widget.projectId == _cachedProject) {
      return _cachedCount;
    }

    final DateTime now = DateTime.now();
    final int dayStart =
        DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    final int lower = (cents * 0.9).round();
    final int upper = (cents * 1.1).round();

    int count = 0;
    for (final TransactionModel tx in list) {
      if (tx.type != TransactionType.expense) continue;
      if (tx.projectId != widget.projectId) continue;
      if (tx.date < dayStart) continue;
      if (tx.amountCents < lower || tx.amountCents > upper) continue;
      count++;
    }

    _cachedList = list;
    _cachedYuan = yuan;
    _cachedProject = widget.projectId;
    _cachedCount = count;
    return count;
  }

  static String _yuan(int cents) {
    final int yuan = cents ~/ 100;
    final int fen = cents % 100;
    if (fen == 0) return '$yuan.00';
    return '$yuan.${fen.toString().padLeft(2, '0')}';
  }
}
