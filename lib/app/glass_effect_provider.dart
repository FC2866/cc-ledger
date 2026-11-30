import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/secure_key_value_store.dart';
import '../core/network/webdav_providers.dart';

/// 「减弱透明效果」偏好（V23 / P7）。
///
/// 【为什么给一个人为的开关】毛玻璃要靠 BackdropFilter 现算模糊 —— 它在
/// 低端机上是最贵的一层绘制，而且深色屏上「底下的内容在动」对有前庭
/// 敏感的人是真难受。系统里 Android 有「移除动画」、iOS 有「降低透明度」，
/// 但它们都藏在辅助功能三四层深处；用户只是觉得这一版太花，不该被要求
/// 先去系统设置里把全局都关掉。
///
/// 【为什么默认 false（= 玻璃开着）】这一版的设计重点就是它，默认关掉等于
/// 白改。存 '1' / '0'，没存过就是关着（玻璃生效），不会有人第一次打开
/// 就看到一个写着「已减弱」的开关。
class ReduceTransparencyNotifier extends AsyncNotifier<bool> {
  static const String storageKey = 'settings.reduce_transparency';

  @override
  Future<bool> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final String? raw = await store.read(storageKey);
    return raw == '1';
  }

  /// 先落盘再改 state：落盘失败时界面不该假装已经切了。
  Future<void> setEnabled(bool value) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    await store.write(storageKey, value ? '1' : '0');
    state = AsyncValue<bool>.data(value);
  }
}

final AsyncNotifierProvider<ReduceTransparencyNotifier, bool>
    reduceTransparencyProvider =
    AsyncNotifierProvider<ReduceTransparencyNotifier, bool>(
  ReduceTransparencyNotifier.new,
);

/// 玻璃是否生效。读盘还没回来时按「生效」画 —— 那是默认值，
/// 读完后如果用户关过，界面自己会跟着变成实底。
bool glassEnabledOf(WidgetRef ref) =>
    !(ref.watch(reduceTransparencyProvider).valueOrNull ?? false);

/// 玻璃开关的向下传递（V23 / P7）。
///
/// 【为什么不直接到处 ref.watch】会用到「玻璃开没开」的地方里，有几处手上
/// 没有 WidgetRef：AppToast 是纯静态函数、_FloatingTabBar 是个无状态组件。
/// 为了读一个 bool 把它们全改成 Consumer，代价是每个调用点都要挂一层
/// provider 依赖；而这件事本来就是「整棵树的视觉模式」，跟 ReduceMotionScope
/// 同一性质 —— 用 InheritedWidget 往下传一次最省。
///
/// 【为什么默认 true】测试里大量直接 pump 一个片段而没有这层壳，默认值必须
/// 等于「按设计稿画」，否则每一处都要在测试里补壳才能看到玻璃。
class GlassScope extends InheritedWidget {
  const GlassScope({super.key, required this.enabled, required super.child});

  /// false = 用户要求减弱透明效果，各处退回实底。
  final bool enabled;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassScope>()?.enabled ?? true;

  @override
  bool updateShouldNotify(GlassScope oldWidget) => oldWidget.enabled != enabled;
}
