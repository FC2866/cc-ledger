import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/network/secure_key_value_store.dart';
import '../core/network/webdav_providers.dart';

/// 外观偏好：跟随系统 / 浅色 / 深色（指令 16 的延伸）。
///
/// 【为什么现在要有这个开关】
/// 之前这里是硬编码 ThemeMode.system，理由是「一个记账工具不该要求用户为它
/// 单独维护一套显示偏好」。真实用起来不成立：晚上躺床上系统还是浅色，
/// 打开记账被白屏晃一下；白天在户外深色屏根本看不清。系统开关表达的是
/// 「整台设备想怎样」，不是「这个应用此刻想怎样」。
///
/// 【为什么存字符串而不是索引】
/// [ThemeMode] 的 index 会随 Flutter 版本增删枚举值而漂移，存进磁盘的 0/1/2
/// 过两个版本可能指向另一个模式。存 'system'/'light'/'dark' 是稳定的。
class ThemeModeNotifier extends AsyncNotifier<ThemeMode> {
  /// 存储键。带 .v1 后缀：以后若改存法，旧键自然作废而不是读出错值。
  static const String storageKey = 'settings.theme_mode';

  static String encode(ThemeMode mode) => switch (mode) {
        ThemeMode.system => 'system',
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
      };

  static ThemeMode decode(String? raw) => switch (raw) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        // 没存过、存了空、存了不认识的值 —— 一律回落到跟随系统。
        // 读不出偏好时按系统走，是唯一不会让用户觉得「这应用自作主张」的默认。
        _ => ThemeMode.system,
      };

  @override
  Future<ThemeMode> build() async {
    final SecureKeyValueStore store = ref.watch(secureKeyValueStoreProvider);
    final String? raw = await store.read(storageKey);
    return decode(raw);
  }

  /// 切换外观。先落盘再改 state：落盘失败时界面不该假装已经切了。
  Future<void> setMode(ThemeMode mode) async {
    final SecureKeyValueStore store = ref.read(secureKeyValueStoreProvider);
    await store.write(storageKey, encode(mode));
    state = AsyncValue<ThemeMode>.data(mode);
  }
}

final AsyncNotifierProvider<ThemeModeNotifier, ThemeMode> themeModeProvider =
    AsyncNotifierProvider<ThemeModeNotifier, ThemeMode>(
  ThemeModeNotifier.new,
);
