import 'package:flutter/foundation.dart';

import '../models/capture_candidate.dart';

/// 短时同额去重 + 冷却。
///
/// 【要解决的两件事】
/// 1. 同一条支付在几秒内被原生层抓到两三次（窗口变化会反复触发）。
/// 2. 两条不同支付恰好同额（两杯 15 元咖啡），不能因为「同额」就吞掉。
///
/// 两者用同一个规则分开：指纹相同 **且** 落在冷却窗口内 → 视为同一条；
/// 只要有一条不满足就是新账。指纹里带来源包名与方向，所以「微信 15 元
/// 支出」和「支付宝 15 元支出」互不影响。
///
/// 【为什么按 capturedAtMs 而不是收到时刻】通道偶尔拥塞，收到时刻会整体
/// 后移，把两条相隔 2 分钟的真实支付算成 1 秒内重复。
class CaptureDeduplicator {
  CaptureDeduplicator({
    this.cooldown = const Duration(seconds: 90),
    this.orderWindow = const Duration(hours: 24),
  });

  final Duration cooldown;

  /// 带订单号的那一类，冷却窗口拉长到一天。
  ///
  /// 【为什么要两天不同的窗口】普通支付页的重复上报集中在几十秒里；
  /// 订单页不一样 —— 商家今天发货、明天更新物流、后天提醒确认收货，
  /// 同一张单会在几天里反复出现在屏幕上，每次都是一条候选。90 秒的窗口
  /// 对它太短，用户会看到同一笔订单被记第二遍。
  final Duration orderWindow;

  /// 指纹 -> 该指纹最后一次被记录的时刻（毫秒）。只留最近 N 条，
  /// 长跑不涨。原生服务会长住后台，这个表要是无限长就是内存泄漏。
  final Map<String, int> _seen = <String, int>{};

  /// 超过这个条数就清掉最老的一半。一次支付对应一条，90 秒内
  /// 正常人不会产生 24 笔，超过说明原生层在重复上报。
  static const int _maxEntries = 24;

  /// 这条草稿是否属于「刚刚已经见过的那一条」。
  ///
  /// 命中时会把时间戳推进到本次，避免同一条在窗口里被反复刷新后
  /// 冷却期结束又弹一次。
  bool isDuplicate(CaptureDraft draft) {
    final int at = draft.capturedAtMs;
    final bool byOrder = draft.orderNo != null && draft.orderNo!.isNotEmpty;
    final String key = draft.dedupeKey;
    final int windowMs = (byOrder ? orderWindow : cooldown).inMilliseconds;
    final int? last = _seen[key];
    if (last != null && (at - last).abs() < windowMs) {
      if (at > last) _seen[key] = at;
      return true;
    }
    _record(key, at);
    return false;
  }

  /// 主动登记（用户已经确认记账后调用），把这条钉进冷却窗口，
  /// 免得同一屏文案在用户点完「记一笔」之后又弹一次。
  void remember(CaptureDraft draft) =>
      _record(draft.dedupeKey, draft.capturedAtMs);

  void _record(String key, int at) {
    _seen[key] = at;
    if (_seen.length <= _maxEntries) return;
    final List<MapEntry<String, int>> sorted = _seen.entries.toList()
      ..sort((MapEntry<String, int> a, MapEntry<String, int> b) =>
          a.value.compareTo(b.value));
    final int drop = sorted.length ~/ 2;
    for (int i = 0; i < drop; i++) {
      _seen.remove(sorted[i].key);
    }
  }

  /// 清空（关闭开关时用，避免关掉又打开后把很久以前的一条当成重复）。
  void reset() => _seen.clear();

  @visibleForTesting
  int get trackedCount => _seen.length;
}
