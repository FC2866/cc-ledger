import 'dart:async';

import 'package:flutter/widgets.dart';

import '../network/secure_key_value_store.dart';
import 'backup_orchestrator.dart';

/// 自动备份的节流参数（指令 15）。
///
/// 两个时间窗解决的是两个不同的问题，别把它们合并：
/// - [debounce] 处理「用户在连续记账」。一笔一笔改数字时账目版本号会连着跳，
///   每跳一次就上传一份，坚果云那边会当成异常流量。等手停下来再传。
/// - [cooldown] 处理「用户记完一笔又记一笔」。防抖只合并同一阵子，挡不住
///   十分钟里断断续续记十笔；冷却期保证十分钟里最多传一次。
@immutable
class AutoBackupPolicy {
  const AutoBackupPolicy({
    this.debounce = const Duration(seconds: 15),
    this.cooldown = const Duration(minutes: 5),
  });

  /// 最后一次改动之后静默多久才真正上传。
  final Duration debounce;

  /// 两次上传之间的最小间隔。冷却期内发生的改动只记一个标记，
  /// 冷却期满后再补传一次（不会丢，也不会堆）。
  final Duration cooldown;

  @override
  String toString() => 'AutoBackupPolicy(debounce: ${debounce.inSeconds}s, '
      'cooldown: ${cooldown.inMinutes}min)';
}

/// 静默自动备份调度器（指令 15）。
///
/// 【它做什么】在账目发生变化、以及 App 退到后台这两个时机，等一等、攒一攒，
/// 然后调一次 [BackupOrchestrator.backupNow] 把当前数据传上云。
///
/// 【它不做什么】不弹任何 UI、不显示进度、不打断用户。失败也不弹错误 ——
/// 自动备份是背景动作，用户没有「点了一下」这个心理契约，弹窗只会变成骚扰。
/// 失败由编排器自己写进 sync_logs 表，用户想查的时候能在同步记录里看到。
///
/// 【为什么是可注入的纯 Dart 类】它不认识 Riverpod、不认识 UI、不认识计时器
/// 的真实实现：[resolvePassword] 决定这次要不要跑，[runBackup] 决定怎么跑，
/// [timerFactory] 让测试能在毫秒内把 5 分钟走完。
class AutoBackupScheduler {
  AutoBackupScheduler({
    required Future<String?> Function() resolvePassword,
    required Future<BackupRunResult> Function(String masterPassword) runBackup,
    AutoBackupPolicy policy = const AutoBackupPolicy(),
    DateTime Function()? clock,
    Timer Function(Duration duration, void Function() callback)? timerFactory,
  })  : _resolvePassword = resolvePassword,
        _runBackup = runBackup,
        _policy = policy,
        _clock = clock ?? DateTime.now,
        _timerFactory = timerFactory ?? Timer.new;

  final Future<String?> Function() _resolvePassword;
  final Future<BackupRunResult> Function(String masterPassword) _runBackup;
  final AutoBackupPolicy _policy;
  final DateTime Function() _clock;
  final Timer Function(Duration duration, void Function() callback)
      _timerFactory;

  Timer? _debounceTimer;
  Timer? _cooldownTimer;
  bool _running = false;
  bool _pendingAfterRun = false;
  bool _pendingAfterCooldown = false;
  bool _disposed = false;
  DateTime? _lastRunAt;
  int _completedRuns = 0;
  int _skippedRuns = 0;

  AutoBackupPolicy get policy => _policy;

  /// 是否处在冷却期（冷却期内的改动只会记标记，不会立刻上传）。
  bool get isCooling => _cooldownTimer != null;

  /// 是否正在上传。
  bool get isRunning => _running;

  /// 上次成功开始上传的时刻（null 表示本次进程内还没传过）。
  DateTime? get lastRunAt => _lastRunAt;

  /// 真正执行过的上传次数（跳过的不算）。
  int get completedRuns => _completedRuns;

  /// 因为「没配置 / 开关关着 / 没存口令」而跳过的次数。
  int get skippedRuns => _skippedRuns;

  /// 账目发生了变化（记了一笔、改了一笔、恢复了一次）。
  ///
  /// 不立即上传：先起一个 [AutoBackupPolicy.debounce] 的计时器，再来一次就
  /// 把计时器重置。连续记三笔只会在手停下 15 秒后传一次。
  void notifyLedgerChanged() {
    if (_disposed) return;
    // 正在传：标记「传完再说」，避免两条上传并发写同一份云端文件。
    if (_running) {
      _pendingAfterRun = true;
      return;
    }
    if (isCooling) {
      _pendingAfterCooldown = true;
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = _timerFactory(_policy.debounce, () {
      _debounceTimer = null;
      unawaited(_attempt());
    });
  }

  /// App 生命周期变化。只有退到后台（paused）才行动。
  ///
  /// 这一刻是「用户要走了」的信号，值得立刻传一次：手机随时可能被系统杀掉，
  /// 等 15 秒防抖就再也等不到了。冷却期与并发仍然优先。
  void notifyLifecycle(AppLifecycleState state) {
    if (_disposed) return;
    if (state != AppLifecycleState.paused) return;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    if (_running) {
      _pendingAfterRun = true;
      return;
    }
    if (isCooling) {
      _pendingAfterCooldown = true;
      return;
    }
    unawaited(_attempt());
  }

  /// 立刻走一次（不等防抖）。仍然受冷却期与并发保护。
  Future<void> flush() => _attempt();

  Future<void> _attempt() async {
    if (_disposed || _running) return;
    if (isCooling) {
      _pendingAfterCooldown = true;
      return;
    }
    _running = true;
    bool didRun = false;
    try {
      final String? password = await _resolvePassword();
      // 没开开关、没配账号、没存口令 —— 都是「不该跑」，不是失败，
      // 不写日志也不进冷却：用户可能下一秒就把开关打开了。
      if (password == null || password.isEmpty) {
        _skippedRuns++;
        return;
      }
      didRun = true;
      await _runBackup(password);
      _completedRuns++;
    } catch (_) {
      // 编排器已经把这笔失败写进 sync_logs（含错误原因），这里只保证
      // 异常不会冒到 UI 上。自动备份失败不该变成一条红色 Toast。
    } finally {
      _running = false;
      if (didRun) {
        _lastRunAt = _clock();
        if (_pendingAfterRun) {
          _pendingAfterRun = false;
          _pendingAfterCooldown = true;
        }
        _startCooldown();
      }
    }
  }

  void _startCooldown() {
    _cooldownTimer?.cancel();
    _cooldownTimer = _timerFactory(_policy.cooldown, () {
      _cooldownTimer = null;
      if (_disposed) return;
      if (!_pendingAfterCooldown) return;
      _pendingAfterCooldown = false;
      unawaited(_attempt());
    });
  }

  /// 停掉所有计时器。容器销毁时调用。
  void dispose() {
    _disposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    _pendingAfterRun = false;
    _pendingAfterCooldown = false;
  }
}

/// 自动备份用的口令（指令 15）。
///
/// 静默上传必须有一个不需要用户输入的密码 —— 也就是说它得存在钥匙串里。
/// 这是本项目唯一一处「替用户保管一个口令」的地方，所以：
/// - 只在用户主动打开自动备份开关、并且亲手输入口令时才写入；
/// - 关掉开关或退出账号时一起清掉；
/// - 与坚果云的应用密码分开存放，两个键互不影响。
class AutoBackupPasswordStore {
  AutoBackupPasswordStore({required SecureKeyValueStore storage})
      : _storage = storage;

  final SecureKeyValueStore _storage;

  static const String storageKey = 'ledger.auto_backup.password.v1';

  Future<String?> read() async {
    final String? value = await _storage.read(storageKey);
    if (value == null || value.trim().isEmpty) return null;
    return value;
  }

  Future<bool> get hasPassword async => await read() != null;

  Future<void> save(String password) {
    return _storage.write(storageKey, password);
  }

  Future<void> clear() => _storage.delete(storageKey);
}
