import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 语音输入的四种状态。原生侧 push 上来，Dart 只做显示。
enum VoiceInputPhase {
  /// 没在录。
  idle,

  /// 麦克风开着，正在听。
  listening,

  /// 松手了，等识别服务出结果。
  transcribing,
}

/// 「聊聊」语音输入的 Dart 侧入口。
///
/// 【为什么整层都要静默降级】widget test、桌面调试、没装识别服务的机器，
/// 三种情况都没有对端。通道方法抛 MissingPluginException 是常态，不是故障：
/// 这一层把「有没有语音能力」变成一个可查询的状态，上层按状态渲染。
/// 和 auto_capture 的 CaptureChannel 是同一套写法，维护的人只会看到
/// 「又一条通道」，而不是又一种风格。
///
/// 【为什么回调走 MethodChannel 而不是 Stream】识别只在一个页面活着，
/// 生命周期跟着输入栏走。为了三次回调挂一条 StreamController，还得管
/// 订阅与取消，收益是负的。
class VoiceInputChannel {
  VoiceInputChannel({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'com.jisuzhang.ledger/voice';

  final MethodChannel _channel;

  /// 边说边出字。空串不上抛。
  ValueChanged<String>? onPartial;

  /// 最终一句。可能为空串（没听清）。
  ValueChanged<String>? onResult;

  /// 失败的原因，已经是给人看的中文。
  ValueChanged<String>? onError;

  /// 状态变化（听 / 识别 / 停）。
  ValueChanged<VoiceInputPhase>? onPhase;

  /// 开始收原生回调。必须在 initState 里调，否则第一次结果就丢了 ——
  /// 识别可能比首帧还快。
  void attach() {
    _channel.setMethodCallHandler(_handle);
  }

  /// 摘掉回调。dispose 里必调，否则页面销毁后还在往一个死 State 上写。
  void detach() {
    _channel.setMethodCallHandler(null);
    onPartial = null;
    onResult = null;
    onError = null;
    onPhase = null;
  }

  Future<void> _handle(MethodCall call) async {
    final Object? args = call.arguments;
    final String text =
        args is Map && args['text'] is String ? args['text']! as String : '';
    switch (call.method) {
      case 'onPartial':
        if (text.isNotEmpty) onPartial?.call(text);
      case 'onResult':
        onResult?.call(text);
      case 'onError':
        final String message = args is Map && args['message'] is String
            ? args['message']! as String
            : '没听清，再说一次';
        onError?.call(message);
        onPhase?.call(VoiceInputPhase.idle);
      case 'onState':
        final String state = args is Map && args['state'] is String
            ? args['state']! as String
            : '';
        onPhase?.call(switch (state) {
          'listening' => VoiceInputPhase.listening,
          'transcribing' => VoiceInputPhase.transcribing,
          _ => VoiceInputPhase.idle,
        });
    }
  }

  /// 这台机器有没有识别服务。没有就别让用户长按了 —— 按下去再报错更难受。
  Future<bool> isAvailable() async {
    try {
      final bool? ok = await _channel.invokeMethod<bool>('isAvailable');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 开始录。返回 false 表示没能开始（没权限、服务忙、没有引擎）。
  Future<bool> start({String? locale}) async {
    try {
      final bool? ok =
          await _channel.invokeMethod<bool>('start', <String, Object?>{
        'locale': locale,
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException catch (error) {
      // 权限被拒是唯一需要说出口的一种：用户得知道去哪儿开。
      if (error.code == 'voice_permission_denied') {
        onError?.call('没有麦克风权限，去系统设置里打开');
      }
      return false;
    }
  }

  /// 松手：让识别服务把听见的收尾，结果稍后从 onResult 回来。
  Future<void> stop() async {
    try {
      await _channel.invokeMethod<void>('stop');
    } on MissingPluginException {
      // 没有对端就没有「收尾」这回事。
    } on PlatformException {
      // 已经停了的识别器再 stop 会抛，属于常态。
    }
  }

  /// 放弃这一段，什么都不回。
  Future<void> cancel() async {
    try {
      await _channel.invokeMethod<void>('cancel');
    } on MissingPluginException {
      // 同上。
    } on PlatformException {
      // 同上。
    }
  }
}
