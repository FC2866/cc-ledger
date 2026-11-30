import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../domain/models/capture_candidate.dart';

/// 原生侧（Kotlin）与 Dart 之间的唯一通道。
///
/// 【为什么整层都要静默降级】widget test、桌面调试、还没装原生服务的旧包，
/// 三种情况都没有对端。通道方法抛 MissingPluginException 是常态，不是故障。
/// 这一层把「有没有原生能力」变成一个可查询的状态，上层按状态渲染，
/// 而不是每次调用都 try/catch。
///
/// 【为什么不复用 MainActivity 那条 windowVisible 通道】那条只在启动时用一次，
/// 且语义是「首帧到了没」。混进来会让启动路径依赖自动记账的初始化。
class CaptureChannel {
  CaptureChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.jisuzhang.ledger/auto_capture';

  final MethodChannel _channel;

  /// 原生 → Dart：一屏支付文案采样完成。
  static const String methodCandidate = 'onCandidate';

  /// 原生 → Dart：用户在悬浮框上点了某颗按钮。
  static const String methodOverlayAction = 'onOverlayAction';

  /// 查询无障碍服务与悬浮窗权限状态。
  Future<CapturePermissionState> permissionState() async {
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>('permissionState');
      return CapturePermissionState.fromChannel(raw);
    } on MissingPluginException {
      return const CapturePermissionState.unsupported();
    } on PlatformException {
      return const CapturePermissionState.unsupported();
    }
  }

  /// 无障碍服务是否已被系统启用（用户在系统设置里拨了开关）。
  Future<bool> isServiceEnabled() async {
    try {
      final bool? enabled =
          await _channel.invokeMethod<bool>('isServiceEnabled');
      return enabled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 跳系统「无障碍」设置页。返回是否真的跳成功了（部分 ROM 没有该页）。
  Future<bool> openAccessibilitySettings() =>
      _openSettings('openAccessibilitySettings');

  /// 跳系统「悬浮窗」权限页。
  Future<bool> openOverlaySettings() => _openSettings('openOverlaySettings');

  Future<bool> _openSettings(String method) async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>(method);
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 原生侧是否在跑（服务已连接）。
  Future<bool> isServiceConnected() async {
    try {
      final bool? on = await _channel.invokeMethod<bool>('isServiceConnected');
      return on ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 让原生弹一个悬浮确认框，并拿回「到底弹出来没有」。
  ///
  /// 【为什么不再是 bool】没有悬浮窗权限时原生 addView 会抛，而旧实现无论
  /// 成败都回 true。于是最常见的那个故障（权限没给）在整条链路上完全静默：
  /// 设置页绿灯、日志干净、用户站在付款页前什么也看不到。现在连理由一起回。
  Future<CaptureOverlayResult> showOverlay({
    required int amountCents,
    required bool isExpense,
    String? categoryName,
    String? accountName,
    String? note,
    String? token,
  }) async {
    try {
      final Map<Object?, Object?>? raw = await _channel
          .invokeMapMethod<Object?, Object?>('showOverlay', <String, Object?>{
        'amountCents': amountCents,
        'isExpense': isExpense,
        'categoryName': categoryName,
        'accountName': accountName,
        'note': note,
        'token': token,
      });
      return CaptureOverlayResult.fromChannel(raw);
    } on MissingPluginException {
      return const CaptureOverlayResult(shown: false, reason: 'no_native');
    } on PlatformException catch (error) {
      return CaptureOverlayResult(shown: false, reason: error.code);
    }
  }

  /// 收起悬浮框。
  ///
  /// 【token 不是可选的礼貌】带 token 时原生只关属于那一笔的卡：十二秒里
  /// 来了第二笔，上一笔的超时回调仍会走到这里，无条件关就会把用户正在看的
  /// 新卡一起收掉 —— 现象是"卡片闪一下就没了"。宣布某一笔结束时都带上它。
  Future<void> hideOverlay({String? token}) async {
    try {
      await _channel.invokeMethod<void>(
        'hideOverlay',
        <String, Object?>{'token': token},
      );
    } on MissingPluginException {
      // 没有原生侧，本来就没有框要关。
    } on PlatformException {
      // 同上。
    }
  }

  /// 把总开关同步到原生。
  ///
  /// 【为什么原生也要一份】无障碍服务在没有 Flutter 的进程上下文里跑，
  /// 它每次窗口变化都要立刻决定「要不要采」。等通道异步回答太晚 ——
  /// 那次采样已经过去了。所以开关值两份：Dart 侧持久化、原生侧同步读。
  Future<void> setCaptureEnabled(bool enabled) async {
    try {
      await _channel.invokeMethod<bool>('setCaptureEnabled', <String, Object?>{
        'enabled': enabled,
      });
    } on MissingPluginException {
      // 没有原生侧：本来就没有采集行为要关。
    } on PlatformException {
      // 同上。
    }
  }

  /// 把「只记微信 / 支付宝的付款」同步到原生。
  ///
  /// 【为什么原生必须有一份】无障碍服务在窗口变化的那一刻就要决定采不采，
  /// 等通道异步回答太晚。开关值两份：Dart 侧持久化给界面读，原生侧同步读
  /// 给采集判据用。默认关（即「不限源头」）—— 没写过这个键的老用户升级上来，
  /// 原生读到 false 会继续按老行为采，由 Dart 侧的解析闸门兜住。
  Future<void> setPayOnly(bool payOnly) async {
    try {
      await _channel.invokeMethod<bool>('setPayOnly', <String, Object?>{
        'payOnly': payOnly,
      });
    } on MissingPluginException {
      // 没有原生侧：没有采集行为要收窄。
    } on PlatformException {
      // 同上。
    }
  }

  /// 取一条「原生采到了但当时 Flutter 不在」的积压候选。取完原生就清。
  ///
  /// 【为什么需要这条】用户杀掉界面去付款是自动记账的典型时刻，
  /// 那时 invokeMethod 会静默丢消息。原生把它写进 SharedPreferences，
  /// 下次启动由 Dart 主动来取。
  Future<List<CaptureCandidate>> takePendingCandidates() async {
    try {
      final List<Object?>? raw =
          await _channel.invokeListMethod<Object?>('takePendingCandidates');
      if (raw == null || raw.isEmpty) return const <CaptureCandidate>[];
      final List<CaptureCandidate> out = <CaptureCandidate>[];
      for (final Object? item in raw) {
        final CaptureCandidate? one = CaptureCandidate.fromChannel(item);
        if (one != null) out.add(one);
      }
      return out;
    } on MissingPluginException {
      return const <CaptureCandidate>[];
    } on PlatformException {
      return const <CaptureCandidate>[];
    }
  }

  /// 取「用户按了悬浮框但当时 App 的引擎不在」的那些动作。
  ///
  /// 【为什么要单独一条】engine 被杀掉时悬浮框仍挂在屏幕上（它挂的是
  /// applicationContext）。用户这时点「记一笔」，invokeMethod 无处可去，
  /// 框收掉了、草稿状态却没变 —— 用户以为记上了，其实还躺在待确认里。
  /// 原生落盘，这里启动时补处理。
  Future<List<Map<Object?, Object?>>> takeOverlayActions() async {
    try {
      final List<Object?>? raw =
          await _channel.invokeListMethod<Object?>('takeOverlayActions');
      if (raw == null) return const <Map<Object?, Object?>>[];
      return raw.whereType<Map<Object?, Object?>>().toList(growable: false);
    } on MissingPluginException {
      return const <Map<Object?, Object?>>[];
    } on PlatformException {
      return const <Map<Object?, Object?>>[];
    }
  }

  /// 原生侧的一次性体检：采到过没有、弹没弹出来、卡在哪一环。
  ///
  /// 【为什么需要它】「有记录但没弹窗」这类问题原来只能猜。原生把最近一次
  /// 采样时间、最近一次弹窗结果与理由写进偏好，这里一次取回，设置页直接显示。
  Future<CaptureDiagnostics> diagnostics() async {
    try {
      final Map<Object?, Object?>? raw =
          await _channel.invokeMapMethod<Object?, Object?>('diagnostics');
      return CaptureDiagnostics.fromChannel(raw);
    } on MissingPluginException {
      return const CaptureDiagnostics.unsupported();
    } on PlatformException {
      return const CaptureDiagnostics.unsupported();
    }
  }

  /// 注册原生回调。传 null 取消。
  void setHandler(Future<Object?> Function(MethodCall call)? handler) {
    _channel.setMethodCallHandler(handler);
  }
}

/// 权限状态快照。
@immutable
class CapturePermissionState {
  const CapturePermissionState({
    required this.supported,
    required this.serviceEnabled,
    required this.serviceConnected,
    required this.overlayGranted,
  });

  const CapturePermissionState.unsupported()
      : supported = false,
        serviceEnabled = false,
        serviceConnected = false,
        overlayGranted = false;

  /// 当前平台有没有这套原生能力（Android 才有）。
  final bool supported;

  /// 系统设置里无障碍开关是否打开。
  final bool serviceEnabled;

  /// 服务进程是否真的连上了（开关打开但服务被系统杀掉时为 false）。
  final bool serviceConnected;

  /// 悬浮窗权限是否已授予。
  final bool overlayGranted;

  /// 能不能开始捕获：无障碍开着且服务在线。
  bool get canCapture => supported && serviceEnabled && serviceConnected;

  /// 能不能弹悬浮框：还要有悬浮窗权限。
  bool get canShowOverlay => canCapture && overlayGranted;

  static CapturePermissionState fromChannel(Map<Object?, Object?>? raw) {
    if (raw == null) return const CapturePermissionState.unsupported();
    bool read(String key) => raw[key] == true;
    return CapturePermissionState(
      supported: read('supported'),
      serviceEnabled: read('serviceEnabled'),
      serviceConnected: read('serviceConnected'),
      overlayGranted: read('overlayGranted'),
    );
  }

  CapturePermissionState copyWith({
    bool? serviceEnabled,
    bool? serviceConnected,
    bool? overlayGranted,
  }) {
    return CapturePermissionState(
      supported: supported,
      serviceEnabled: serviceEnabled ?? this.serviceEnabled,
      serviceConnected: serviceConnected ?? this.serviceConnected,
      overlayGranted: overlayGranted ?? this.overlayGranted,
    );
  }
}

/// 悬浮框上被按下的是哪颗按钮。
enum CaptureOverlayAction { confirm, edit, ignore }

CaptureOverlayAction? parseOverlayAction(Object? raw) {
  if (raw is! String) return null;
  return switch (raw) {
    'confirm' => CaptureOverlayAction.confirm,
    'edit' => CaptureOverlayAction.edit,
    'ignore' => CaptureOverlayAction.ignore,
    _ => null,
  };
}

/// 悬浮框下发的真实结果。
///
/// 【reason 为什么必须有】「没弹出来」有五种完全不同的原因：没权限、
/// 通道没对端、金额为 0、窗口服务拿不到、addView 被 ROM 拒了。只说 false
/// 等于什么都没说，用户只能反复试。
@immutable
class CaptureOverlayResult {
  const CaptureOverlayResult({required this.shown, this.reason});

  final bool shown;
  final String? reason;

  static CaptureOverlayResult fromChannel(Map<Object?, Object?>? raw) {
    if (raw == null) {
      return const CaptureOverlayResult(shown: false, reason: 'no_response');
    }
    return CaptureOverlayResult(
      shown: raw['shown'] == true,
      reason: raw['reason'] is String && (raw['reason']! as String).isNotEmpty
          ? raw['reason']! as String
          : null,
    );
  }

  /// 给用户看的一句话。原生那些 reason 是英文标识符，这里翻译成人话。
  String get label {
    return switch (reason) {
      null => shown ? '已弹出' : '没弹出来',
      'no_overlay_permission' => '没有悬浮窗权限',
      'zero_amount' => '金额为 0，不弹',
      'no_window_service' => '拿不到窗口服务',
      'not_main_thread' => '调用线程不对',
      'no_native' => '没有原生通道',
      'no_response' => '原生没回话',
      _ => '没弹出来（$reason）',
    };
  }
}

/// 一次悬浮框下发记录。
@immutable
class CaptureOverlayAttempt {
  const CaptureOverlayAttempt({
    required this.cents,
    required this.ok,
    required this.reason,
    required this.atMs,
  });

  final int cents;
  final bool ok;
  final String reason;
  final int atMs;

  static CaptureOverlayAttempt? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final Object? cents = raw['cents'];
    final Object? atMs = raw['atMs'];
    return CaptureOverlayAttempt(
      cents: cents is num ? cents.toInt() : 0,
      ok: raw['ok'] == true,
      reason: raw['reason'] is String ? raw['reason']! as String : '',
      atMs: atMs is num ? atMs.toInt() : 0,
    );
  }

  String get label {
    final String money = '¥' + (cents / 100).toStringAsFixed(2);
    if (ok) return money + ' · 弹出来了';
    return money +
        ' · ' +
        CaptureOverlayResult(
                shown: false, reason: reason.isEmpty ? null : reason)
            .label;
  }
}

/// 原生侧的自动记账体检。
@immutable
class CaptureDiagnostics {
  const CaptureDiagnostics({
    required this.available,
    required this.enabled,
    required this.serviceEnabled,
    required this.serviceConnected,
    required this.overlayGranted,
    required this.overlayShowing,
    required this.pendingCount,
    required this.lastEmitAtMs,
    required this.lastEmitText,
    required this.lastOverlayAtMs,
    required this.lastOverlayOk,
    required this.lastOverlayReason,
    required this.lastShowAtMs,
    this.attempts = const <CaptureOverlayAttempt>[],
  });

  const CaptureDiagnostics.unsupported()
      : available = false,
        enabled = false,
        serviceEnabled = false,
        serviceConnected = false,
        overlayGranted = false,
        overlayShowing = false,
        pendingCount = 0,
        lastEmitAtMs = 0,
        lastEmitText = '',
        lastOverlayAtMs = 0,
        lastOverlayOk = false,
        lastOverlayReason = '',
        lastShowAtMs = 0,
        attempts = const <CaptureOverlayAttempt>[];

  final bool available;
  final bool enabled;
  final bool serviceEnabled;
  final bool serviceConnected;
  final bool overlayGranted;
  final bool overlayShowing;
  final int pendingCount;

  /// 原生最近一次真的采到并推上来的时间（0 = 从来没有）。
  final int lastEmitAtMs;
  final String lastEmitText;

  /// 最近一次下发悬浮框的时间与结论。
  final int lastOverlayAtMs;
  final bool lastOverlayOk;
  final String lastOverlayReason;

  /// 最近一次真的弹出来过的时间（0 = 从来没弹出来过）。
  final int lastShowAtMs;

  /// 最近几次下发记录，新的在前。用来区分「一次都没弹」与「弹了又没了」。
  final List<CaptureOverlayAttempt> attempts;

  static CaptureDiagnostics fromChannel(Map<Object?, Object?>? raw) {
    if (raw == null) return const CaptureDiagnostics.unsupported();
    int readInt(String key) {
      final Object? v = raw[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
      return 0;
    }

    String readText(String key) {
      final Object? v = raw[key];
      return v is String ? v : '';
    }

    bool readBool(String key) => raw[key] == true;
    return CaptureDiagnostics(
      available: true,
      enabled: readBool('enabled'),
      serviceEnabled: readBool('serviceEnabled'),
      serviceConnected: readBool('serviceConnected'),
      overlayGranted: readBool('overlayGranted'),
      overlayShowing: readBool('overlayShowing'),
      pendingCount: readInt('pendingCount'),
      lastEmitAtMs: readInt('lastEmitAtMs'),
      lastEmitText: readText('lastEmitText'),
      lastOverlayAtMs: readInt('lastOverlayAtMs'),
      lastOverlayOk: readBool('lastOverlayOk'),
      lastOverlayReason: readText('lastOverlayReason'),
      lastShowAtMs: readInt('lastShowAtMs'),
      attempts: <CaptureOverlayAttempt>[
        for (final Object? item
            in (raw['attempts'] as List<Object?>? ?? const <Object?>[]))
          if (CaptureOverlayAttempt.fromChannel(item)
              case final CaptureOverlayAttempt a)
            a,
      ],
    );
  }
}
