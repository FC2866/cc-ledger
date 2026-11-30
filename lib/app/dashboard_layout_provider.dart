import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/secure_key_value_store.dart';
import '../core/network/webdav_providers.dart';

/// 首页显示哪些块（V14 / P2-2）。
///
/// 【为什么值得做成开关】首页从上到下是「概览卡 → 提醒条 → 流水」。
/// 有人天天看结余，也有人只把它当流水列表用 —— 后者的概览卡占着
/// 一屏的三分之一，每次打开都要先划过去。让块能关，比再设计一版布局便宜。
///
/// 【为什么不是任意拖拽排序】拖拽要处理「拖到一半松手」「跨组交换」
/// 「屏幕旋转后顺序怎么存」，一整套交互和存储都得自己写。而真实的诉求
/// 只有「这一块我用不上」—— 两个开关就够，代价是它的十分之一。
@immutable
class DashboardLayout {
  const DashboardLayout({
    this.showSummary = true,
    this.showRecurringBanner = true,
    this.showRecentList = false,
  });

  /// 概览卡（结余 + 本月收支 + 迷你折线）。
  final bool showSummary;

  /// 周期账单到期提醒条。它本来就有「今天没到期就不显示」的逻辑，
  /// 这个开关是给「永远不想看到它」的人。
  final bool showRecurringBanner;

  /// 最近流水列表。
  ///
  /// 【V20：首页不再展示流水】字段留着只是为了不回滚老用户存过的
  /// `settings.dashboard.recent` 键，也不再在任何地方写入 —— 首页最下方
  /// 那块流水已经在 V20 摘掉：底部第二个 tab 就是完整的流水明细，
  /// 同一批数据在首页再铺一遍，既重复又逼着人往下滚。
  ///
  /// 所以默认值是 false，且 build() 只认显式的 '1'：老存档里留着的 '1'
  /// 也读不出「显示」，一块已经删掉的区块不会因为一条旧偏好又冒出来。
  final bool showRecentList;

  DashboardLayout copyWith({
    bool? showSummary,
    bool? showRecurringBanner,
    bool? showRecentList,
  }) {
    return DashboardLayout(
      showSummary: showSummary ?? this.showSummary,
      showRecurringBanner: showRecurringBanner ?? this.showRecurringBanner,
      showRecentList: showRecentList ?? this.showRecentList,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is DashboardLayout &&
      other.showSummary == showSummary &&
      other.showRecurringBanner == showRecurringBanner &&
      other.showRecentList == showRecentList;

  @override
  int get hashCode =>
      Object.hash(showSummary, showRecurringBanner, showRecentList);
}

/// 首页布局偏好。
///
/// 两项各存一个键，不存 JSON：以后加第三项时，老用户不会因为整包 JSON
/// 解析失败而丢掉已有的两个选择。
class DashboardLayoutNotifier extends AsyncNotifier<DashboardLayout> {
  static const String summaryKey = 'settings.dashboard.summary';
  static const String bannerKey = 'settings.dashboard.banner';

  @override
  Future<DashboardLayout> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final List<String?> raw = await Future.wait<String?>(<Future<String?>>[
      store.read(summaryKey),
      store.read(bannerKey),
    ]);
    return DashboardLayout(
      // 没存过按「显示」：默认全开才符合用户第一次打开时的期待，
      // 关掉是明确的表态，不能靠缺省值替他做。
      showSummary: raw[0] != '0',
      showRecurringBanner: raw[1] != '0',
    );
  }

  Future<void> setShowSummary(bool value) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    await store.write(summaryKey, value ? '1' : '0');
    final DashboardLayout current =
        state.valueOrNull ?? const DashboardLayout();
    state = AsyncValue<DashboardLayout>.data(
      current.copyWith(showSummary: value),
    );
  }

  Future<void> setShowRecurringBanner(bool value) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    await store.write(bannerKey, value ? '1' : '0');
    final DashboardLayout current =
        state.valueOrNull ?? const DashboardLayout();
    state = AsyncValue<DashboardLayout>.data(
      current.copyWith(showRecurringBanner: value),
    );
  }
}

final AsyncNotifierProvider<DashboardLayoutNotifier, DashboardLayout>
    dashboardLayoutProvider =
    AsyncNotifierProvider<DashboardLayoutNotifier, DashboardLayout>(
  DashboardLayoutNotifier.new,
);
