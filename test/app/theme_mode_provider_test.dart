import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/theme_mode_provider.dart';
import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';

/// 外观偏好的读写契约。
///
/// 三条线：默认跟随系统、存的是字符串不是索引、落盘失败时 state 不假装成功。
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

  group('decode / encode', () {
    test('没存过、空串、乱码一律回落 system', () {
      expect(ThemeModeNotifier.decode(null), ThemeMode.system);
      expect(ThemeModeNotifier.decode(''), ThemeMode.system);
      // 存了不认识的字符串（旧版本 / 手工改坏）不能崩，也不能乱猜。
      expect(ThemeModeNotifier.decode('sepia'), ThemeMode.system);
      // 索引式存储的遗留值不该被当成 dark（index 2 是 system，不是 dark）。
      expect(ThemeModeNotifier.decode('2'), ThemeMode.system);
    });

    test('三种模式往返一致', () {
      for (final ThemeMode mode in ThemeMode.values) {
        expect(ThemeModeNotifier.decode(ThemeModeNotifier.encode(mode)), mode);
      }
    });

    test('存的是稳定字符串而不是枚举索引', () {
      expect(ThemeModeNotifier.encode(ThemeMode.system), 'system');
      expect(ThemeModeNotifier.encode(ThemeMode.light), 'light');
      expect(ThemeModeNotifier.encode(ThemeMode.dark), 'dark');
    });
  });

  group('持久化', () {
    test('首次读取：没存过时给 system', () async {
      final ProviderContainer container = makeContainer();
      final ThemeMode mode = await container.read(themeModeProvider.future);
      expect(mode, ThemeMode.system);
    });

    test('setMode 写进钥匙串，且 state 立刻更新', () async {
      final ProviderContainer container = makeContainer();
      await container.read(themeModeProvider.future);

      await container.read(themeModeProvider.notifier).setMode(ThemeMode.light);

      expect(store.snapshot[ThemeModeNotifier.storageKey], 'light');
      expect(container.read(themeModeProvider).valueOrNull, ThemeMode.light);
    });

    test('已存的偏好在新建容器时被读回', () async {
      store = InMemorySecureKeyValueStore(
        <String, String>{ThemeModeNotifier.storageKey: 'dark'},
      );
      final ProviderContainer container = makeContainer();
      expect(await container.read(themeModeProvider.future), ThemeMode.dark);
    });

    test('落盘失败时 state 不变成 data', () async {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(_FailingStore()),
        ],
      );
      addTearDown(container.dispose);

      await expectLater(
        container.read(themeModeProvider.notifier).setMode(ThemeMode.dark),
        throwsA(isA<StateError>()),
      );
      // 写失败后不该谎报「已经切到深色」：界面要停在上一个已知状态。
      expect(
          container.read(themeModeProvider).valueOrNull, isNot(ThemeMode.dark));
    });
  });
}

/// 写入必定失败的钥匙串，用来验证「落盘失败不谎报」。
class _FailingStore implements SecureKeyValueStore {
  @override
  Future<String?> read(String key) async => null;

  @override
  Future<void> write(String key, String value) async {
    throw StateError('平台通道不可用');
  }

  @override
  Future<void> delete(String key) async {}
}
