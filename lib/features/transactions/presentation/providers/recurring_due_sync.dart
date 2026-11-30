import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'draft_providers.dart';

/// 「回到前台就查一次周期到期」的节流入口（V5 三③）。
///
/// 【为什么要节流】App 退到后台再回来，resumed 会触发；用户来回切一次
/// 输入法、下拉一次通知栏、回一条微信再回来 —— 全是 resumed。
/// 不节流就是每切一次都扫一遍到期计划表，而「到期」是以天为单位的事，
/// 一分钟内查两次没有任何新信息。
///
/// 【为什么用 monotonic 时间戳而不是 DateTime】改系统时间（旅行、
/// 对时）会让 wall clock 往回跳，那样节流窗口会被算成「刚查过」，
/// 用户改完日期反而查不到。Stopwatch 只往前走。
class RecurringDueSync {
  RecurringDueSync(this._ref);

  final Ref _ref;
  final Stopwatch _since = Stopwatch()..start();

  static const Duration _window = Duration(seconds: 60);

  /// 上次实际执行的时间（毫秒）；-1 表示从未执行。
  int _lastRunMs = -1;

  /// 上次调用是否真的做了事（测试用来断言节流生效）。
  bool get didRun => _lastRunMs >= 0;

  /// 触发一次同步；窗口内重复调用直接返回 0。
  ///
  /// 首次调用不受窗口限制：Stopwatch 在构造时就启动了，只看 elapsed
  /// 会让 App 启动后的第一次 resumed 正好落在窗口内 —— 结果是「刚开机
  /// 那一次永远不查」，而那一天到期的账单要等到用户第二次切回来才出现。
  Future<int> maybeSync({bool force = false}) async {
    if (!force && didRun && _since.elapsed < _window) {
      return 0;
    }
    _since
      ..reset()
      ..start();
    _lastRunMs = DateTime.now().millisecondsSinceEpoch;
    return _ref.read(recurringDraftListProvider.notifier).syncDuePlans();
  }
}

final Provider<RecurringDueSync> recurringDueSyncProvider =
    Provider<RecurringDueSync>(RecurringDueSync.new);
