import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'config/app_theme.dart';

/// 首屏动效的统一起跑线。
///
/// 【为什么需要它】冷启动时 Android 会先放原生启动图（launch window），
/// Flutter 的首帧其实**已经在它下面画完了** —— 等启动图退场，观众看到的
/// 第一眼就是终值：结余从 0 滚到真值、环图从空长到满，全部发生在被遮住的
/// 那几百毫秒里。实测（AVD，0.3.1+36）这个被遮住的区间有 2 秒以上，
/// 靠「首帧之后等 600ms」这种前端定时根本够不着：定时器在启动图底下就
/// 走完了。
///
/// 所以开门信号必须来自原生：MainActivity 在 onWindowFocusChanged(true)
/// 那一刻回答 Dart 的 windowVisible 询问 —— 那是启动图退场、真正的窗口
/// 接管焦点的瞬间。
///
/// 【为什么默认是开的】widget test 与任何嵌进别处的用法都不会调
/// [holdForSplash]，闸门默认 true 意味着行为与从前完全一致。只有 main()
/// 会关它，而 main() 在热启动时不会重跑 —— 热启动不会多等。
class AppEntryGate {
  AppEntryGate._();

  static const MethodChannel _channel =
      MethodChannel('com.jisuzhang.ledger/entry');

  static final ValueNotifier<bool> _ready = ValueNotifier<bool>(true);

  /// 交给 [AppEntryScope] 的闸门。
  static ValueListenable<bool> get gate => _ready;

  /// 同步读，供非 widget 场景使用。
  static bool get isReady => _ready.value;

  /// 冷启动时调用一次：关上闸门，等原生确认窗口可见后自动打开。
  ///
  /// 三条保底路径都必须开门：原生不存在（桌面/测试环境会抛
  /// MissingPluginException）、原生报错、超时。闸门永远关着等于首页
  /// 一直显示「--」占位符，比没有动效严重得多。
  static Future<void> holdForSplash() async {
    if (!_ready.value) return;
    _ready.value = false;
    try {
      final bool? visible = await _channel
          .invokeMethod<bool>('windowVisible')
          .timeout(const Duration(seconds: 3));
      // visible == false 只可能来自 onDestroy（页面还没露脸就被销毁），
      // 那种情况下也没什么人看，开门即可。
      if (visible != null) {
        _ready.value = true;
        return;
      }
    } on MissingPluginException {
      // 没有原生侧（widget test、桌面、iOS）：退回固定延迟。
    } on PlatformException {
      // 原生侧抛了：同样退回固定延迟，不能让闸门卡住。
    } on TimeoutException {
      // 原生侧没回答：直接开门。
    }
    await Future<void>.delayed(AppTheme.motionEntryDelay);
    _ready.value = true;
  }

  /// 测试用：恢复成「一上来就开门」。
  @visibleForTesting
  static void resetForTest() => _ready.value = true;
}

/// 把 [AppEntryGate] 的闸门挂进树里。
///
/// 【为什么不用 InheritedNotifier】它的 updateShouldNotify 比的是 notifier
/// 实例本身，而这里闸门始终是同一个实例 —— 靠框架内部的 _dirty 分支才能
/// 通知到依赖者，太隐晦。包一层 StatefulWidget 把 bool 搬进普通
/// [InheritedWidget]，比较的就是值，依赖者必定走 didChangeDependencies。
class AppEntryScope extends StatefulWidget {
  const AppEntryScope({
    super.key,
    required this.gate,
    required this.child,
  });

  final ValueListenable<bool> gate;
  final Widget child;

  /// 闸门是否已开。没有 [AppEntryScope] 祖先时一律返回 true。
  static bool of(BuildContext context) {
    final _AppEntryMarker? marker =
        context.dependOnInheritedWidgetOfExactType<_AppEntryMarker>();
    return marker?.ready ?? true;
  }

  @override
  State<AppEntryScope> createState() => _AppEntryScopeState();
}

class _AppEntryScopeState extends State<AppEntryScope> {
  late bool _ready = widget.gate.value;

  @override
  void initState() {
    super.initState();
    widget.gate.addListener(_onGate);
  }

  @override
  void didUpdateWidget(AppEntryScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.gate != widget.gate) {
      oldWidget.gate.removeListener(_onGate);
      widget.gate.addListener(_onGate);
      _ready = widget.gate.value;
    }
  }

  @override
  void dispose() {
    widget.gate.removeListener(_onGate);
    super.dispose();
  }

  void _onGate() {
    final bool next = widget.gate.value;
    if (next == _ready) return;
    setState(() => _ready = next);
  }

  @override
  Widget build(BuildContext context) {
    return _AppEntryMarker(ready: _ready, child: widget.child);
  }
}

class _AppEntryMarker extends InheritedWidget {
  const _AppEntryMarker({required this.ready, required super.child});

  final bool ready;

  @override
  bool updateShouldNotify(_AppEntryMarker oldWidget) =>
      oldWidget.ready != ready;
}
