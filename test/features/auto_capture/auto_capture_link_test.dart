import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/auto_capture/data/capture_channel.dart';
import 'package:ledger/features/auto_capture/domain/auto_capture_settings.dart';
import 'package:ledger/features/auto_capture/domain/models/capture_candidate.dart';
import 'package:ledger/features/auto_capture/presentation/providers/auto_capture_providers.dart';

/// V37 的一条回归守线：冷启动时不能把自己的总开关关掉。
///
/// 真机症状：设置页显示「自动记账 已开启」，可无障碍服务一句都不上报 ——
/// 站在付款成功页前什么都不弹。根因是 AutoCaptureLink 在钥匙串还没读完时
/// 读 `autoCaptureEnabledProvider`（= valueOrNull ?? false），把原生那份开关
/// 写成了 false。两边各自都对，只是时序错了。
///
/// 这几条用例锁住三件事：
/// 1. 冷启动推给原生的是存储里的真值，不是 AsyncLoading 时的默认 false；
/// 2. 关着的时候也要推 false（不能因为「反正默认关」就跳过）；
/// 3. 钥匙串读失败时不乱推 —— 宁可这次不同步，也不能把开着的关掉。
void main() {
  test('冷启动等设置读完再推开关：存的是 1 就推 true', () async {
    final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore(
      <String, String>{AutoCaptureSettingsNotifier.enabledKey: '1'},
    );
    final _RecordingChannel channel = _RecordingChannel();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        secureKeyValueStoreProvider.overrideWithValue(store),
        captureChannelProvider.overrideWithValue(channel),
      ],
    );
    addTearDown(container.dispose);

    container.read(autoCaptureLinkProvider);
    await _flush();

    expect(
      channel.enabledCalls,
      <bool>[true],
      reason: '冷启动必须把存下来的 true 推给原生，否则服务一句不上报',
    );
  });

  test('存的是 0 就推 false，且不去取积压候选', () async {
    final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore(
      <String, String>{AutoCaptureSettingsNotifier.enabledKey: '0'},
    );
    final _RecordingChannel channel = _RecordingChannel();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        secureKeyValueStoreProvider.overrideWithValue(store),
        captureChannelProvider.overrideWithValue(channel),
      ],
    );
    addTearDown(container.dispose);

    container.read(autoCaptureLinkProvider);
    await _flush();

    expect(channel.enabledCalls, <bool>[false]);
    expect(channel.pendingReads, 0);
    // 白名单同理：原生那份默认 false，不推的话升级用户照样从淘宝冒卡。
    expect(channel.payOnlyCalls, <bool>[true]);
  });

  test('钥匙串读失败时不动原生开关', () async {
    final _RecordingChannel channel = _RecordingChannel();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        secureKeyValueStoreProvider.overrideWithValue(_BrokenStore()),
        captureChannelProvider.overrideWithValue(channel),
      ],
    );
    addTearDown(container.dispose);

    container.read(autoCaptureLinkProvider);
    await _flush();

    expect(
      channel.enabledCalls,
      isEmpty,
      reason: '读不到设置就别推，推错一次等于把用户开着的功能关掉',
    );
  });

  test('开着时补取一次积压候选（saveNow 每次都会走这条线）', () async {
    final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore(
      <String, String>{AutoCaptureSettingsNotifier.enabledKey: '1'},
    );
    final _RecordingChannel channel = _RecordingChannel();
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[
        secureKeyValueStoreProvider.overrideWithValue(store),
        captureChannelProvider.overrideWithValue(channel),
      ],
    );
    addTearDown(container.dispose);

    container.read(autoCaptureLinkProvider);
    await _flush();
    expect(channel.pendingReads, 1);

    // 回前台再推一次：开关会再写一遍，积压也会再取一次。
    await container.read(autoCaptureLinkProvider).syncNow();
    expect(channel.enabledCalls, <bool>[true, true]);
    expect(channel.pendingReads, 2);
  });
}

/// 推进到所有微任务与一次 IO 回调都跑完。
Future<void> _flush() async {
  for (int i = 0; i < 8; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _RecordingChannel extends CaptureChannel {
  final List<bool> enabledCalls = <bool>[];
  final List<bool> payOnlyCalls = <bool>[];
  int pendingReads = 0;

  @override
  void setHandler(Future<Object?> Function(MethodCall call)? handler) {}

  @override
  Future<void> setCaptureEnabled(bool enabled) async {
    enabledCalls.add(enabled);
  }

  /// 「只记付款」的白名单开关要吞掉：不覆写就会落到真实 MethodChannel，
  /// 纯 Dart 测试里没有 binding，抛出的是「Binding has not yet been
  /// initialized」而不是 MissingPluginException —— 通道那层 catch 兜不住，
  /// 整个 syncNow 断在半路，后面的积压候选就读不到了。
  @override
  Future<void> setPayOnly(bool payOnly) async {
    payOnlyCalls.add(payOnly);
  }

  @override
  Future<List<CaptureCandidate>> takePendingCandidates() async {
    pendingReads++;
    return const <CaptureCandidate>[];
  }

  /// 积压的按钮动作也要吞掉：不覆写就会落到真实 MethodChannel，
  /// 纯 Dart 测试里既没有 binding 也没有原生侧。
  @override
  Future<List<Map<Object?, Object?>>> takeOverlayActions() async =>
      const <Map<Object?, Object?>>[];
}

class _BrokenStore implements SecureKeyValueStore {
  @override
  Future<String?> read(String key) async => throw StateError('keychain boom');

  @override
  Future<void> write(String key, String value) async {}

  @override
  Future<void> delete(String key) async {}
}
