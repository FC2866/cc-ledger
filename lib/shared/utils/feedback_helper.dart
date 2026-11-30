import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 全局触感反馈（指令 16）。
///
/// 【为什么要有这一层】直接散落 `HapticFeedback.lightImpact()` 有两个坑：
/// 1. **桌面与 Web 上没有振动马达**，某些平台通道会抛 `MissingPluginException`；
///    一个手感细节不该把「记账成功」这条主链路带崩。
/// 2. **震动强度需要统一口径**。同一个「确认」动作，如果一处用 light、一处用
///    medium，用户会觉得这个 App 有两套手。
///
/// 所以这里把强度收成三个语义档位，并且**全部吞掉异常**：
/// - [tap]：轻触。键盘按键、开关、列表点击。频率最高，必须最轻。
/// - [success]：动作完成。记账落库、平账、备份成功。
/// - [warning]：破坏性动作的确认。删除、清空账本。
///
/// 【为什么不给每次按键都上 success】一秒按十次的数字键盘如果每次都 medium，
/// 手会麻，而且系统会把连续震动当成滥用而降级。轻触只在「确认感」上使劲。
class FeedbackHelper {
  const FeedbackHelper._();

  /// 测试里关掉震动：断言震动次数需要 mock 平台通道，大多数 UI 测试并不需要。
  @visibleForTesting
  static bool enabled = true;

  /// 轻触。键盘、开关、普通点击。
  static void tap() => _fire(HapticFeedback.selectionClick);

  /// 动作完成。记账落库、平账、备份成功。
  static void success() => _fire(HapticFeedback.lightImpact);

  /// 破坏性动作确认。删除、清空账本。
  static void warning() => _fire(HapticFeedback.mediumImpact);

  /// 统一出口：桌面 / Web / 测试环境下静默失败。
  static void _fire(Future<void> Function() haptic) {
    if (!enabled) return;
    if (kIsWeb) return;
    if (defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.windows) {
      // 桌面端 HapticFeedback 走 SystemChannels.platform 的 HapticFeedback
      // 分支，Windows 上没有实现，调了也只是空转。省掉这次通道往返。
      return;
    }
    try {
      unawaited(haptic().catchError((Object _) {}));
    } catch (_) {
      // 同步抛出（平台通道未注册）也不该影响调用方。
    }
  }
}
