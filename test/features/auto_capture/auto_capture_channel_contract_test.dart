import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/auto_capture/data/capture_channel.dart';
import 'package:ledger/features/auto_capture/domain/auto_capture_settings.dart';
import 'package:ledger/features/auto_capture/domain/capture_draft_pool.dart';
import 'package:ledger/features/auto_capture/domain/models/capture_candidate.dart';
import 'package:ledger/app/assistant_defaults_provider.dart';
import 'package:ledger/features/auto_capture/domain/services/auto_capture_engine.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/auto_capture/presentation/providers/auto_capture_providers.dart';

/// 自动记账「有记录却不弹窗」的四条守线（V38）。
///
/// 真机症状：站在付款成功页什么都没弹，回到 App 里那笔却在等着确认。
/// 追下去是四个互不相关的窟窿，凑在一起就变成了「一切正常，但什么也没发生」：
/// 1. 原生 showOverlay 无论 addView 成没成都回 true —— 没悬浮窗权限时静默消失；
/// 2. handle 先写钥匙串池子再弹窗 —— 池子一慢/一抛，弹窗根本轮不到执行；
/// 3. 悬浮框按钮回调不带草稿标识 —— 第二笔进来后「记一笔」会记错人；
/// 4. 积压只有一个字符串键 —— 一次支付连着上报三条，只剩最后一条。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel =
      MethodChannel('com.jisuzhang.ledger/auto_capture');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('showOverlay 必须如实回答弹出来没有', () {
    test('原生回 shown=false + reason 时原样带回来', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        return <String, Object?>{
          'shown': false,
          'reason': 'no_overlay_permission',
        };
      });
      final CaptureOverlayResult result = await CaptureChannel()
          .showOverlay(amountCents: 1750, isExpense: true);
      expect(result.shown, isFalse);
      expect(result.reason, 'no_overlay_permission');
      expect(result.label, '没有悬浮窗权限');
    });

    test('原生回 shown=true 时不带理由', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        return <String, Object?>{'shown': true, 'reason': null};
      });
      final CaptureOverlayResult result = await CaptureChannel()
          .showOverlay(amountCents: 1750, isExpense: false);
      expect(result.shown, isTrue);
      expect(result.reason, isNull);
      expect(result.label, '已弹出');
    });

    test('把草稿的池子键当 token 一起发给原生', () async {
      String? seenToken;
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        seenToken =
            (call.arguments as Map<Object?, Object?>)['token'] as String?;
        return <String, Object?>{'shown': true};
      });
      await CaptureChannel().showOverlay(
        amountCents: 1750,
        isExpense: true,
        token: '1750|e|com.tencent.mm|28333333',
      );
      expect(seenToken, '1750|e|com.tencent.mm|28333333');
    });
  });

  group('积压候选一次取整队', () {
    test('三条一起取回来，按顺序', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        expect(call.method, 'takePendingCandidates');
        return <Object?>[
          <String, Object?>{
            'text': '支付成功 ￥12.00',
            'packageName': 'com.tencent.mm',
            'capturedAtMs': 1000,
          },
          <String, Object?>{
            'text': '支付成功 ￥18.00',
            'packageName': 'com.tencent.mm',
            'capturedAtMs': 2000,
          },
          'this one is garbage',
        ];
      });
      final List<CaptureCandidate> list =
          await CaptureChannel().takePendingCandidates();
      expect(list.length, 2, reason: '坏掉的那条应当被丢掉，不是整队作废');
      expect(list.first.capturedAtMs, 1000);
      expect(list.last.capturedAtMs, 2000);
    });

    test('没有积压时是空列表，不是 null', () async {
      messenger.setMockMethodCallHandler(
          channel, (MethodCall call) async => null);
      expect(await CaptureChannel().takePendingCandidates(), isEmpty);
    });
  });

  group('诊断快照', () {
    test('把最近一次采样与弹窗结论拆开', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        return <Object?, Object?>{
          'enabled': true,
          'serviceEnabled': true,
          'serviceConnected': true,
          'overlayGranted': false,
          'overlayShowing': false,
          'pendingCount': 3,
          'lastEmitAtMs': 1700000000000,
          'lastEmitText': '支付成功 ￥17.50',
          'lastOverlayAtMs': 1700000000500,
          'lastOverlayOk': false,
          'lastOverlayReason': 'no_overlay_permission',
          'lastShowAtMs': 0,
        };
      });
      final CaptureDiagnostics diag = await CaptureChannel().diagnostics();
      expect(diag.available, isTrue);
      expect(diag.pendingCount, 3);
      expect(diag.lastEmitAtMs, 1700000000000);
      expect(diag.lastOverlayOk, isFalse);
      expect(diag.lastOverlayReason, 'no_overlay_permission');
      expect(diag.lastShowAtMs, 0, reason: '0 表示从来没弹出来过');
    });

    test('没有原生侧时给一份明确的 unsupported，不是一堆 0', () async {
      messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
        throw MissingPluginException();
      });
      final CaptureDiagnostics diag = await CaptureChannel().diagnostics();
      expect(diag.available, isFalse);
    });
  });

  group('handle 的次序', () {
    test('池子写失败也不影响弹窗，弹窗拿到的 token 就是这一笔的池子键', () async {
      final _RecordingChannel recorder = _RecordingChannel();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(
            InMemorySecureKeyValueStore(<String, String>{
              AutoCaptureSettingsNotifier.enabledKey: '1',
            }),
          ),
          captureChannelProvider.overrideWithValue(recorder),
          // 只验次序，不碰数据库：引擎换成直接给一份现成草稿的桩。
          autoCaptureEngineProvider.overrideWithValue(_StubEngine(_draft)),
          captureDraftPoolProvider.overrideWith(_ExplodingPool.new),
        ],
      );
      addTearDown(container.dispose);

      final AutoCaptureOutcome outcome =
          await container.read(autoCaptureControllerProvider).handle(
                const CaptureCandidate(
                  rawText: '微信支付 支付成功 ￥28.50 收款方：楼下便利店',
                  packageName: 'com.tencent.mm',
                  capturedAtMs: 1700000000000,
                ),
              );

      expect(outcome.draft, isNotNull, reason: '这一段文案应当解析成一笔');
      expect(
        recorder.overlayTokens.length,
        1,
        reason: '池子抛了异常也照样要弹 —— 弹窗是这一环的主产出',
      );
      expect(recorder.overlayTokens.single, outcome.draft!.poolKey);
      expect(container.read(pendingCaptureProvider), isNotNull);
    });
  });

  group('悬浮框按钮按 token 找人', () {
    test('第二笔抢在前面时，「记一笔」仍落到第一笔上', () async {
      final _TokenChannel channel = _TokenChannel();
      final _RecordingPool pool = _RecordingPool();
      final _CommitEngine engine = _CommitEngine();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(
            InMemorySecureKeyValueStore(<String, String>{
              AutoCaptureSettingsNotifier.enabledKey: '1',
            }),
          ),
          captureChannelProvider.overrideWithValue(channel),
          captureDraftPoolProvider.overrideWith(() => pool),
          autoCaptureEngineProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);

      // 链接层要先把通道回调挂好，否则 fire 出去没人接。
      container.read(autoCaptureLinkProvider);
      await _settle();

      // 第一笔已经进过池子；随后第二笔进来，把 pendingCapture 换成了新的那张。
      // 【必须走 container.read(.notifier)】直接调工厂返回的实例，
      // notifier 的 _element 还没绑上，state setter 会抛 LateInitializationError。
      // 【先等 build 落定】AsyncNotifier 的 build 是异步的：不等它就 park，
      // build 回来的那一刻会把 state 覆盖成空池子，第一笔就凭空没了。
      await container.read(captureDraftPoolProvider.future);
      await container.read(captureDraftPoolProvider.notifier).park(_first);
      container.read(pendingCaptureProvider.notifier).show(_second);

      await channel.fire(<String, Object?>{
        'action': 'confirm',
        'token': _first.poolKey,
      });
      await _settle();

      expect(
        engine.committed.map((CaptureDraft d) => d.amountCents),
        <int>[_first.amountCents],
        reason: '用户点的是第一笔那个框，不能把没看过的第二笔记上',
      );
      expect(pool.removed.map((CaptureDraft d) => d.amountCents),
          <int>[_first.amountCents]);
    });

    test('token 找不到草稿时只收框，不乱记', () async {
      final _TokenChannel channel = _TokenChannel();
      final _RecordingPool pool = _RecordingPool();
      final _CommitEngine engine = _CommitEngine();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(
            InMemorySecureKeyValueStore(<String, String>{
              AutoCaptureSettingsNotifier.enabledKey: '1',
            }),
          ),
          captureChannelProvider.overrideWithValue(channel),
          captureDraftPoolProvider.overrideWith(() => pool),
          autoCaptureEngineProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);

      container.read(autoCaptureLinkProvider);
      await _settle();
      container.read(pendingCaptureProvider.notifier).show(_second);

      await channel.fire(<String, Object?>{
        'action': 'confirm',
        'token': '1750|e|com.taobao.taobao|28333333',
      });
      await _settle();

      expect(engine.committed, isEmpty, reason: '不知道是哪一笔就别猜');
      expect(channel.hideCount, 1, reason: '框已经收掉了，不能挂在别人页面上');
    });

    test('收框时带上那一笔的 token，别把第二张新卡一起收掉', () async {
      final _TokenChannel channel = _TokenChannel();
      final _RecordingPool pool = _RecordingPool();
      final _CommitEngine engine = _CommitEngine();
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(
            InMemorySecureKeyValueStore(<String, String>{
              AutoCaptureSettingsNotifier.enabledKey: '1',
            }),
          ),
          captureChannelProvider.overrideWithValue(channel),
          captureDraftPoolProvider.overrideWith(() => pool),
          autoCaptureEngineProvider.overrideWithValue(engine),
        ],
      );
      addTearDown(container.dispose);

      container.read(autoCaptureLinkProvider);
      await _settle();
      await container.read(captureDraftPoolProvider.future);
      await container.read(captureDraftPoolProvider.notifier).park(_first);
      container.read(pendingCaptureProvider.notifier).show(_first);

      await channel.fire(<String, Object?>{
        'action': 'confirm',
        'token': _first.poolKey,
      });
      await _settle();

      expect(engine.committed.length, 1);
      // 【为什么这条要单独立】不带 token 的 hideOverlay 会把窗口上任何一张
      // 都收掉。第二笔进来时用户正看着新卡，上一笔的收尾一关，它就闪没了。
      expect(
        channel.hideTokens.single,
        _first.poolKey,
        reason: '只关属于这一笔的那张',
      );
    });
  });
}

/// 两份现成草稿：金额不同，池子键自然也不同。
const CaptureDraft _first = CaptureDraft(
  amountCents: 1750,
  isExpense: true,
  note: '美团',
  packageName: 'com.tencent.mm',
  rawText: '支付成功 ￥17.50',
  capturedAtMs: 1700000000000,
  categoryName: '餐饮',
  accountName: '微信钱包',
);

const CaptureDraft _second = CaptureDraft(
  amountCents: 3800,
  isExpense: true,
  note: '便利店',
  packageName: 'com.tencent.mm',
  rawText: '支付成功 ￥38.00',
  capturedAtMs: 1700000300000,
  categoryName: '购物',
  accountName: '微信钱包',
);

/// 推微任务直到稳定：链接层一路都是 await，没有帧可 pump。
Future<void> _settle() async {
  for (int i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

class _TokenChannel extends CaptureChannel {
  Future<Object?> Function(MethodCall call)? _handler;
  int hideCount = 0;
  final List<String?> hideTokens = <String?>[];

  @override
  void setHandler(Future<Object?> Function(MethodCall call)? handler) {
    _handler = handler;
  }

  Future<void> fire(Object? arguments) async {
    await _handler!(MethodCall(CaptureChannel.methodOverlayAction, arguments));
  }

  @override
  Future<CaptureOverlayResult> showOverlay({
    required int amountCents,
    required bool isExpense,
    String? categoryName,
    String? accountName,
    String? note,
    String? token,
  }) async =>
      const CaptureOverlayResult(shown: true);

  @override
  Future<void> hideOverlay({String? token}) async {
    hideCount++;
    hideTokens.add(token);
  }

  @override
  Future<void> setCaptureEnabled(bool enabled) async {}

  @override
  Future<List<Map<Object?, Object?>>> takeOverlayActions() async =>
      const <Map<Object?, Object?>>[];

  @override
  Future<List<CaptureCandidate>> takePendingCandidates() async =>
      const <CaptureCandidate>[];
}

class _RecordingPool extends CaptureDraftPoolNotifier {
  final List<CaptureDraft> removed = <CaptureDraft>[];
  final List<CaptureDraft> parked = <CaptureDraft>[];

  @override
  Future<CaptureDraftPool> build() async => CaptureDraftPool.empty;

  @override
  Future<void> park(CaptureDraft draft) async {
    parked.add(draft);
    state = AsyncValue<CaptureDraftPool>.data(
      (state.valueOrNull ?? CaptureDraftPool.empty).push(draft),
    );
  }

  @override
  Future<void> remove(CaptureDraft draft) async {
    removed.add(draft);
    state = AsyncValue<CaptureDraftPool>.data(
      (state.valueOrNull ?? CaptureDraftPool.empty).without(draft),
    );
  }
}

class _CommitEngine implements AutoCaptureEngine {
  final List<CaptureDraft> committed = <CaptureDraft>[];

  @override
  Future<String> commit(CaptureDraft draft) async {
    committed.add(draft);
    return 'txn-' + draft.poolKey;
  }

  @override
  void forget(CaptureDraft draft) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _RecordingChannel extends CaptureChannel {
  final List<String?> overlayTokens = <String?>[];

  @override
  void setHandler(Future<Object?> Function(MethodCall call)? handler) {}

  @override
  Future<CaptureOverlayResult> showOverlay({
    required int amountCents,
    required bool isExpense,
    String? categoryName,
    String? accountName,
    String? note,
    String? token,
  }) async {
    overlayTokens.add(token);
    return const CaptureOverlayResult(shown: true);
  }
}

/// 一份现成的草稿：验的是「谁先谁后」，不是解析精度。
const CaptureDraft _draft = CaptureDraft(
  amountCents: 2850,
  isExpense: true,
  note: '楼下便利店',
  packageName: 'com.tencent.mm',
  rawText: '微信支付 支付成功 ￥28.50 收款方：楼下便利店',
  capturedAtMs: 1700000000000,
  categoryName: '餐饮',
  accountName: '微信钱包',
);

class _StubEngine implements AutoCaptureEngine {
  _StubEngine(this.draft);

  final CaptureDraft draft;

  @override
  AutoCaptureOutcome interpret(
    CaptureCandidate candidate, {
    required List<CategoryModel> categories,
    required List<AccountModel> accounts,
    required AssistantDefaults defaults,
    bool payOnly = true,
  }) {
    return AutoCaptureOutcome.draft(draft);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// 池子写盘必炸：模拟钥匙串慢到超时 / 直接抛的那一类故障。
class _ExplodingPool extends CaptureDraftPoolNotifier {
  @override
  Future<CaptureDraftPool> build() async => CaptureDraftPool.empty;

  @override
  Future<void> park(CaptureDraft draft) async {
    throw StateError('keychain boom');
  }
}
