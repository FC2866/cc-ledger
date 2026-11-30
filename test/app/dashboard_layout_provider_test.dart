import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/dashboard_layout_provider.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';

/// 首页两块显隐的读写契约（V14 / P2-2，V20 收敛为两项）。
///
/// 两条线必须钉住：默认全开（关掉是明确表态，不能靠缺省值替他做），
/// 各项各存各的键（以后加第三项不会因为整包 JSON 解析失败丢掉前两项）。
///
/// 【V20】首页不再有「最近流水」一块 —— 流水有独立的第二个 tab，
/// 首页只回答「这个月过得怎么样」。`showRecentList` 字段与 copyWith /
/// == 都还在，但默认值改成 false，且 build() 不再读 `recentKey`：
/// 老用户盘上那个 '0'/'1' 从此不会被读回，也就不会把删掉的区块变回来。
void main() {
  late InMemorySecureKeyValueStore store;

  setUp(() {
    store = InMemorySecureKeyValueStore();
  });

  ProviderContainer makeContainer() {
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        secureKeyValueStoreProvider.overrideWithValue(store),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  test('没存过时两块都显示，流水块默认收起', () async {
    final DashboardLayout layout =
        await makeContainer().read(dashboardLayoutProvider.future);
    expect(layout.showSummary, isTrue);
    expect(layout.showRecurringBanner, isTrue);
    // 首页流水已整体摘除，这个开关不该再把任何东西显示出来。
    expect(layout.showRecentList, isFalse);
  });

  test('两项各存一个键，互不影响', () async {
    final ProviderContainer container = makeContainer();
    await container.read(dashboardLayoutProvider.future);

    await container
        .read(dashboardLayoutProvider.notifier)
        .setShowSummary(false);

    expect(store.snapshot[DashboardLayoutNotifier.summaryKey], '0');
    // 没动过的那一项不该被顺手写一遍。
    expect(
        store.snapshot.containsKey(DashboardLayoutNotifier.bannerKey), isFalse);

    final DashboardLayout layout =
        container.read(dashboardLayoutProvider).valueOrNull!;
    expect(layout.showSummary, isFalse);
    expect(layout.showRecurringBanner, isTrue);
  });

  test('已存的偏好在新建容器时被读回', () async {
    store = InMemorySecureKeyValueStore(<String, String>{
      DashboardLayoutNotifier.summaryKey: '0',
      DashboardLayoutNotifier.bannerKey: '1',
    });
    final DashboardLayout layout =
        await makeContainer().read(dashboardLayoutProvider.future);
    expect(layout.showSummary, isFalse);
    expect(layout.showRecurringBanner, isTrue);
  });

  test('盘上残留的最近流水键不再被读', () async {
    // V20 之前用户点过「收起最近流水」，盘上留着 '0'；也留着 '1' 的反例。
    // 两种都不该影响首页：这一块已经没有渲染入口了。
    store = InMemorySecureKeyValueStore(<String, String>{
      'settings.dashboard.recent': '1',
    });
    final DashboardLayout layout =
        await makeContainer().read(dashboardLayoutProvider.future);
    expect(layout.showRecentList, isFalse);
  });

  test('存了乱码时按「显示」处理，不静默关掉一块', () async {
    store = InMemorySecureKeyValueStore(<String, String>{
      DashboardLayoutNotifier.summaryKey: 'yes',
    });
    final DashboardLayout layout =
        await makeContainer().read(dashboardLayoutProvider.future);
    expect(layout.showSummary, isTrue);
  });

  test('copyWith 只改传进来的那项，值相等时 == 成立', () {
    const DashboardLayout base = DashboardLayout();
    final DashboardLayout changed = base.copyWith(showSummary: false);
    expect(changed.showSummary, isFalse);
    expect(changed.showRecurringBanner, isTrue);
    expect(changed.showRecentList, isFalse);
    expect(changed == base, isFalse);
    expect(base.copyWith() == base, isTrue);
    expect(base.copyWith().hashCode, base.hashCode);
  });
}
