import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/providers.dart';
import '../../../auto_capture/domain/capture_draft_pool.dart';
import '../../data/models/snapshot_model.dart';
import 'recurring_providers.dart';
import 'template_providers.dart';
import 'transaction_providers.dart';

/// 本地快照列表（指令 22 四②）。
class SnapshotListNotifier extends AsyncNotifier<List<SnapshotModel>> {
  @override
  Future<List<SnapshotModel>> build() {
    return ref.watch(snapshotDaoProvider).list();
  }

  Future<SnapshotModel> createSnapshot({
    String reason = kSnapshotReasonManual,
    String? label,
  }) async {
    final SnapshotModel snapshot = await ref.read(snapshotDaoProvider).create(
          reason: reason,
          label: label,
        );
    ref.invalidateSelf();
    return snapshot;
  }

  Future<void> deleteSnapshot(String id) async {
    await ref.read(snapshotDaoProvider).delete(id);
    ref.invalidateSelf();
  }

  /// 回滚到指定快照。
  ///
  /// 回滚会把四张表整表换掉，所以除了刷新自己，还得把依赖账目数据的
  /// 每一条派生链都敲一遍 —— 少敲一处，用户就会在某个页面上看到
  /// 回滚前的旧数字，然后以为回滚失败了。
  Future<void> restoreSnapshot(String id) async {
    await ref.read(snapshotDaoProvider).restore(id);
    ref.invalidateSelf();
    ref.invalidate(transactionListNotifierProvider);
    ref.invalidate(templateListProvider);
    ref.invalidate(recurringPlanListProvider);
    ref.read(ledgerRevisionProvider.notifier).bump();
    // 回滚同样是整库替换，池里那几条待确认草稿的账户已经不存在了。
    await ref.read(captureDraftPoolProvider.notifier).clear();
  }
}

final snapshotListProvider =
    AsyncNotifierProvider<SnapshotListNotifier, List<SnapshotModel>>(
  SnapshotListNotifier.new,
);

/// 快照条数（设置页显示「已存 N 份」）。
final snapshotCountProvider = FutureProvider<int>((ref) async {
  ref.watch(snapshotListProvider);
  return ref.watch(snapshotDaoProvider).count();
});
