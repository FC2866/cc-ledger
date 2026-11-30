import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/secure_key_value_store.dart';
import '../../core/network/webdav_providers.dart';

/// 应用内「减少动效」偏好（V14 / P2-5）。
///
/// 三态而不是两态：null = 跟随系统（默认），true / false = 用户明确表态。
/// 存 '1' / '0' 两个字符串，没存过就是 null。
///
/// 【为什么不存 bool】存 bool 就必须给一个默认值，而「没表过态」和
/// 「明确要求不动画」是两件事 —— 前者该跟系统走，后者该压过系统。
/// 用 bool 表达这件事，用户第一次打开设置页就会看到开关是「关」的，
/// 而系统明明是「减弱动效已开启」。
class ReduceMotionNotifier extends AsyncNotifier<bool?> {
  static const String storageKey = 'settings.reduce_motion';

  @override
  Future<bool?> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final String? raw = await store.read(storageKey);
    return switch (raw) {
      '1' => true,
      '0' => false,
      _ => null,
    };
  }

  /// 设置覆盖值。null 表示回到「跟随系统」。
  ///
  /// 先落盘再改 state：落盘失败时界面不该假装已经切了 —— 否则用户
  /// 重启 App 会发现开关自己弹回去了。
  Future<void> setOverride(bool? value) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    if (value == null) {
      await store.delete(storageKey);
    } else {
      await store.write(storageKey, value ? '1' : '0');
    }
    state = AsyncValue<bool?>.data(value);
  }
}

final AsyncNotifierProvider<ReduceMotionNotifier, bool?>
    reduceMotionOverrideProvider =
    AsyncNotifierProvider<ReduceMotionNotifier, bool?>(
  ReduceMotionNotifier.new,
);
