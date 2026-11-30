import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../app/assistant_defaults_provider.dart';
import '../../../../app/providers.dart';
import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../../../transactions/presentation/providers/account_providers.dart';
import '../../../transactions/presentation/providers/category_providers.dart';
import '../../data/capture_channel.dart';
import '../../domain/auto_capture_settings.dart';
import '../../domain/capture_draft_pool.dart';
import '../../domain/models/capture_candidate.dart';
import '../../domain/services/auto_capture_engine.dart';

/// 单例引擎。
///
/// 【为什么是 Provider 而不是每次 new】去重冷却表住在引擎里。
/// 换实例 = 冷却窗口清零 = 同一屏文案反复弹框。
final autoCaptureEngineProvider = Provider<AutoCaptureEngine>((ref) {
  return AutoCaptureEngine(transactions: ref.watch(transactionDaoProvider));
});

/// 原生通道单例。
final captureChannelProvider = Provider<CaptureChannel>((ref) {
  final CaptureChannel channel = CaptureChannel();
  ref.onDispose(() => channel.setHandler(null));
  return channel;
});

/// 权限状态。
///
/// 【为什么是 FutureProvider 而不是 Notifier】权限只在两种时刻变化：
/// 用户从系统设置回来、服务进程重连。两种都由界面主动 invalidate，
/// 不需要它自己盯着轮询 —— 轮询会让这个 provider 常驻一个 timer，
/// 而它被 watch 的地方（设置页、聊聊页横幅）本来就不常开。
final capturePermissionProvider =
    FutureProvider<CapturePermissionState>((ref) async {
  return ref.watch(captureChannelProvider).permissionState();
});

/// 当前悬着的草稿（同一时刻只可能有一笔在等确认）。
final pendingCaptureProvider =
    NotifierProvider<PendingCapture, CaptureDraft?>(PendingCapture.new);

class PendingCapture extends Notifier<CaptureDraft?> {
  @override
  CaptureDraft? build() => null;

  void show(CaptureDraft draft) => state = draft;

  void clear() => state = null;
}

/// 用户是否刚从原生悬浮框按了「改详情」。
///
/// 【为什么单独一个 Notifier 而不是塞进 PendingCapture】
/// PendingCapture 的 state 是草稿本身，它的 null / 非 null 有明确语义
/// （有没有待确认的一笔）。把「想不想改」混进去，读草稿的地方全要多判一次。
/// 而界面需要它的变化触发重建 —— 存成普通字段改了也不会有任何反应。
final captureNeedsEditProvider =
    NotifierProvider<CaptureNeedsEdit, bool>(CaptureNeedsEdit.new);

class CaptureNeedsEdit extends Notifier<bool> {
  @override
  bool build() => false;

  void mark() => state = true;

  void clear() => state = false;
}

/// 原生侧的自动记账体检（采到过没有、弹没弹出来、有没有积压）。
///
/// 【为什么做成可 invalidate 的 FutureProvider】这些数字全在原生偏好里，
/// Dart 侧没有镜像；而它们只在两个时刻值得看：刚进设置页、用户手动点刷新。
/// 常驻轮询会把一次纯本地查询变成长期定时器，代价比收益大。
final captureDiagnosticsProvider =
    FutureProvider<CaptureDiagnostics>((ref) async {
  return ref.watch(captureChannelProvider).diagnostics();
});

/// 最近一次悬浮框下发的结果。
///
/// 【为什么要把这个失败留在内存里】「没弹出来」原来只发生在原生侧，
/// 界面上一点痕迹都没有 —— 用户只能反复试，试到怀疑功能坏了。把结论
/// 放在这儿，待确认卡与设置页就能直说一句「悬浮框没弹出来：没有悬浮窗权限」，
/// 下一步该点哪儿也就清楚了。
final captureOverlayNoticeProvider =
    NotifierProvider<CaptureOverlayNotice, CaptureOverlayResult?>(
  CaptureOverlayNotice.new,
);

class CaptureOverlayNotice extends Notifier<CaptureOverlayResult?> {
  @override
  CaptureOverlayResult? build() => null;

  void report(CaptureOverlayResult result) => state = result;

  void clear() => state = null;
}

/// 自动记账的对外控制器。
///
/// 【它负责什么】把「原生上报的一屏文字」变成「界面上该做的事」：
/// 解析成草稿、去重、写进 pendingCapture、需要时让原生弹悬浮框。
/// 界面只读 pendingCapture，不碰解析也不碰去重。
class AutoCaptureController {
  AutoCaptureController(this._ref);

  final Ref _ref;

  /// 处理一条候选。返回本轮结论，供调用方决定要不要提示。
  Future<AutoCaptureOutcome> handle(CaptureCandidate candidate) async {
    final AutoCaptureEngine engine = _ref.read(autoCaptureEngineProvider);
    final List<CategoryModel> categories =
        _ref.read(categoryListNotifierProvider).valueOrNull ??
            const <CategoryModel>[];
    final List<AccountModel> accounts =
        _ref.read(accountListNotifierProvider).valueOrNull ??
            const <AccountModel>[];
    final AssistantDefaults defaults =
        _ref.read(assistantDefaultsProvider).valueOrNull ??
            const AssistantDefaults();

    // 【只记付款的开关读在这里】它是一次纯内存读（provider 从设置快照派生），
    // 不额外等 IO；而 handle 本身已经是异步的，多读一个 bool 不影响任何时序。
    final bool payOnly = _ref.read(autoCapturePayOnlyProvider);
    final AutoCaptureOutcome outcome = engine.interpret(
      candidate,
      categories: categories,
      accounts: accounts,
      defaults: defaults,
      payOnly: payOnly,
    );
    final CaptureDraft? draft = outcome.draft;
    if (draft == null) return outcome;
    if (outcome.isDuplicate) return outcome;

    final CaptureChannel channel = _ref.read(captureChannelProvider);
    _ref.read(captureNeedsEditProvider.notifier).clear();
    _ref.read(pendingCaptureProvider.notifier).show(draft);

    // 【弹框必须排在进池子前面】原来的顺序是「进池子 → 弹框」，进池子要写
    // 一次钥匙串（AndroidKeyStore 加解密，慢的时候上百毫秒，还可能抛）。
    // 它一慢，showOverlay 就晚到；它一抛，showOverlay 根本不会执行 ——
    // 而 pendingCapture 已经在内存里了。用户看到的现象正是：付款页什么都没
    // 弹，回到 App 里那笔却在。弹框是这一环的主产出，不能排在附带动作后面。
    final CaptureOverlayResult overlay;
    try {
      overlay = await channel.showOverlay(
        amountCents: draft.amountCents,
        isExpense: draft.isExpense,
        categoryName: draft.categoryName,
        accountName: draft.accountName,
        note: draft.note,
        token: draft.poolKey,
      );
      _ref.read(captureOverlayNoticeProvider.notifier).report(overlay);
    } catch (_) {
      // 通道层已经兜过异常；这里再兜一层，避免弹框问题连带把进池子也废掉。
      _ref.read(captureOverlayNoticeProvider.notifier).report(
            const CaptureOverlayResult(shown: false, reason: 'no_response'),
          );
    }

    // 【进池子这一步不能省】悬浮框十二秒后自己收掉，App 里那张卡也只会
    // 显示最新的一笔。解析成功却没落库的草稿如果只活在 pendingCapture 里，
    // 下一次上报就把它顶掉了 —— 用户事后只知道「这笔没记上」，没线索。
    try {
      await _ref.read(captureDraftPoolProvider.notifier).park(draft);
    } catch (_) {
      // 池子写失败不该让这一笔彻底消失：pendingCapture 里那张卡还能点。
    }
    return outcome;
  }

  /// 用户在某处确认了这一笔。
  Future<String> confirm(CaptureDraft draft) async {
    final String id = await _ref.read(autoCaptureEngineProvider).commit(draft);
    await _ref.read(captureChannelProvider).hideOverlay(token: draft.poolKey);
    _ref.read(pendingCaptureProvider.notifier).clear();
    // 落库了就从池子里撤走，否则卡片会留在那儿等人点第二遍。
    await _ref.read(captureDraftPoolProvider.notifier).remove(draft);
    // 账本变了：首页/复盘的数字要跟着动。
    _ref.read(ledgerRevisionProvider.notifier).bump();
    return id;
  }

  /// 用户忽略。冷却窗口里不再问同一笔。
  Future<void> dismiss(CaptureDraft draft) async {
    _ref.read(autoCaptureEngineProvider).forget(draft);
    await _ref.read(captureChannelProvider).hideOverlay(token: draft.poolKey);
    _ref.read(pendingCaptureProvider.notifier).clear();
    await _ref.read(captureDraftPoolProvider.notifier).remove(draft);
  }

  /// 暂时搁置：把草稿留在池子里，只收掉 App 里那张卡。
  ///
  /// 【为什么不等于 dismiss】dismiss 是「这笔不记」，并且把指纹钉进冷却
  /// 窗口，之后同一笔不再问。搁置是「现在没空」—— 冷却窗口一动，就等于
  /// 替用户决定了不再记这一笔。
  Future<void> defer(CaptureDraft draft) async {
    await _ref.read(captureChannelProvider).hideOverlay(token: draft.poolKey);
    _ref.read(pendingCaptureProvider.notifier).clear();
    await _ref.read(captureDraftPoolProvider.notifier).park(draft);
  }

  /// 就地微调后写回池子：分类、账户、备注、金额都可能被改过。
  ///
  /// 【为什么要同步 pendingCapture】用户改的可能正是横幅上那一张。
  /// 只更新池子而不更新它，就会出现「卡片写着餐饮、池子里是交通」——
  /// 两处显示同一笔、内容不一致，比只显示一处更糟。
  Future<void> updateDraft(CaptureDraft draft) async {
    await _ref.read(captureDraftPoolProvider.notifier).replace(draft);
    final CaptureDraft? current = _ref.read(pendingCaptureProvider);
    if (current != null && current.poolKey == draft.poolKey) {
      _ref.read(pendingCaptureProvider.notifier).show(draft);
    }
    if (!draft.needsReview) {
      _ref.read(captureNeedsEditProvider.notifier).clear();
    }
  }

  /// 批量落库。
  ///
  /// 【为什么逐条走同一条 commit】批量不是「一条 SQL 插多行」：每一笔都要
  /// 过金额校验、余额回写、操作日志、去重钉指纹。另抄一份批量实现，
  /// 就等于多一条迟早跟主路径跑偏的写库路径。这里只把循环摆在这儿，
  /// 每条仍然走 AutoCaptureEngine.commit，失败的那条留在池子里。
  Future<CaptureBatchResult> confirmBatch(List<CaptureDraft> drafts) async {
    final AutoCaptureEngine engine = _ref.read(autoCaptureEngineProvider);
    int committed = 0;
    int failed = 0;
    for (final CaptureDraft draft in drafts) {
      // 【一条失败就继续下一条】批量里最常见的是「其中一笔账户被删了」；
      // 中途抛出去会让已经记上的那几笔也一起回滚掉视觉上的进度，
      // 用户看到的是一次闪退式的失败，还得自己猜哪几笔成了。
      try {
        await engine.commit(draft);
        committed++;
      } catch (_) {
        failed++;
        continue;
      }
      await _ref.read(captureDraftPoolProvider.notifier).remove(draft);
    }
    if (committed > 0) {
      await _ref.read(captureChannelProvider).hideOverlay();
      _ref.read(pendingCaptureProvider.notifier).clear();
      _ref.read(ledgerRevisionProvider.notifier).bump();
    }
    return CaptureBatchResult(committed: committed, failed: failed);
  }

  /// 从设置页发起的一次模拟捕获。
  ///
  /// 【为什么要「模拟」】真实触发要在前台支付 App 里花一笔真钱。
  /// 有了这个入口，界面、解析、去重、落库、悬浮框这一整条链
  /// 都能在设置页里当场跑通，不用等一次真实支付。
  Future<AutoCaptureOutcome> simulate(String text) {
    return handle(
      CaptureCandidate(
        rawText: text,
        packageName: simulatePackage,
        capturedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  /// 模拟捕获用的包名。与真实包名区分开，模拟出来的不会跟真账撞指纹。
  static const String simulatePackage = 'com.jisuzhang.ledger.simulate';
}

final autoCaptureControllerProvider =
    Provider<AutoCaptureController>(AutoCaptureController.new);

/// 设置页开关用：打开时立刻刷新一次权限状态。
final autoCaptureEnabledProvider = Provider<bool>((ref) {
  return ref.watch(autoCaptureSettingsProvider).valueOrNull?.enabled ?? false;
});

/// 「只记微信 / 支付宝的付款」。
///
/// 【为什么默认 true】这是用户的原话：自动记账只留微信和支付宝的支付，
/// 淘宝京东拼多多那些成交页一律不记（见 m33411 / m33421）。读不到设置
/// （冷启动那一瞬、钥匙串坏掉）时按 true 走 —— 宁可少记一条，
/// 也不要在用户刚说完「别的平台别记」之后又从别处冒出一张卡。
final autoCapturePayOnlyProvider = Provider<bool>((ref) {
  return ref.watch(autoCaptureSettingsProvider).valueOrNull?.payOnly ?? true;
});

/// 把原生通道接到控制器上（V35）。
///
/// 【为什么要有这一层，而不是在 HomeShell.initState 里写几行】
/// 通道回调是全局唯一的（setMethodCallHandler 后写覆盖先写），
/// 挂载与摘除必须成对，而且要跟 ProviderContainer 同寿命。
/// 做成一个「被 read 一次就装好」的 Provider，壳层只负责 ref.read，
/// 不用记住自己什么时候该拆 —— ref.onDispose 会拆。
///
/// 【为什么在这里同步一次开关】用户可能是上一次会话里打开的，
/// 进程重启后原生那份还在；Dart 这边不推一次，用户以为关了其实还在采。
class AutoCaptureLink {
  AutoCaptureLink(this._ref) {
    final CaptureChannel channel = _ref.read(captureChannelProvider);
    channel.setHandler(_onCall);
    // 放到微任务里：build 期直接动 provider 会撞 Riverpod 的断言。
    Future<void>.microtask(syncNow);
    _ref.onDispose(() => channel.setHandler(null));
  }

  final Ref _ref;

  /// 把 Dart 侧的总开关推给原生，并在开着时补取积压的那一条。
  ///
  /// 【冷启动必须等设置读完再推】这里原来读的是 autoCaptureEnabledProvider，
  /// 它是 `watch(autoCaptureSettingsProvider).valueOrNull?.enabled ?? false`。
  /// 冷启动那一刻钥匙串还没读完，AsyncNotifier 是 AsyncLoading，valueOrNull
  /// 是 null —— 于是这里读出 false，把原生开关写成 false。
  /// 而设置页稍后读到的是真值，"已开启"绿字正常显示。结果是：界面说开着，
  /// 原生服务此后一句都不上报，用户站在付款成功页前什么都不会发生。
  /// 这是最难查的一类 bug：两边各自都"对"，只是时序错了。
  Future<void> syncNow() async {
    final AutoCaptureSettings settings;
    try {
      settings = await _ref.read(autoCaptureSettingsProvider.future);
    } catch (_) {
      // 钥匙串坏了就当没开 —— 宁可这次不同步，也不能把开着的关掉。
      return;
    }
    final bool enabled = settings.enabled;
    final CaptureChannel channel = _ref.read(captureChannelProvider);
    await channel.setCaptureEnabled(enabled);
    // 【只记付款的白名单要推在 enabled 判断之前】原生那份默认是 false
    // （不限源头），升级上来的用户原生侧没有这个键。不推一次，出门一付款
    // 还是会从淘宝的成交页冒卡片 —— 而 Dart 侧引擎那道闸只在候选进到引擎
    // 后才拦，拦下来的是「一张本来会弹又被丢掉」的卡片，白折腾一趟。
    //
    // 现在这颗开关是唯一一道源头闸（V46 起关掉 = 什么都不记），
    // 两份值不同步会直接变成「设置里关了却还在记」。
    await channel.setPayOnly(settings.payOnly);
    // 【这里只推开关，不碰引擎】关掉时顺手清冷却表看着周到，实际会让
    // 这条路径去读 transactionDao（引擎的构造依赖），把一次纯开关同步
    // 变成一次数据库访问。开关同步必须足够轻 —— 它在冷启动与每次回前台
    // 都会跑，挂了就等于把自动记账整个断掉。
    if (!enabled) return;
    // 启动/回前台补取：用户可能是关着界面对付的款。
    //
    // 【为什么要一次取整队】一次支付常连着上报好几条（金额出现、按钮变灰、
    // 结果页刷新）。原生原来只留最后一个字符串，前几条被无声覆盖，用户事后
    // 只知道「这笔没记上」。现在取回队列里所有积压，逐条走同一条 handle ——
    // 去重会挡住重复的那几条，真正不同的那两笔都能进池子。
    // 【先补按钮，再补候选】按钮动作说的是「用户已经对某一笔下过判断」，
    // 【先补候选，再补按钮】顺序反了会丢动作：用户在外面的付款页按了「记一笔」，
    // 那条动作带的是草稿的池子键，而那一笔的草稿此刻还不存在（它只是原生偏好里
    // 的一条积压候选）。先解析候选把它落进池子，动作才找得到人。
    final List<CaptureCandidate> pending =
        await channel.takePendingCandidates();
    for (final CaptureCandidate candidate in pending) {
      await _ref.read(autoCaptureControllerProvider).handle(candidate);
    }

    final List<Map<Object?, Object?>> actions =
        await channel.takeOverlayActions();
    for (final Map<Object?, Object?> action in actions) {
      await _onOverlayAction(action);
    }
  }

  /// 原生推过来的调用入口。
  ///
  /// 【为什么整体包一层 try/catch】这个函数是 MethodChannel 的回调：它抛什么，
  /// 原生侧的 invokeMethod 就永远收不到回复，而那条上报已经在原生侧被消费掉
  /// （shouldEmit 推进了时间戳），补不回来。任何一环出问题都只该让这一条丢，
  /// 不该让通道看起来像死了。
  Future<Object?> _onCall(MethodCall call) async {
    try {
      return await _dispatch(call);
    } catch (_) {
      return null;
    }
  }

  Future<Object?> _dispatch(MethodCall call) async {
    switch (call.method) {
      case CaptureChannel.methodCandidate:
        final CaptureCandidate? candidate =
            CaptureCandidate.fromChannel(call.arguments);
        if (candidate == null) return null;
        // 【这里必须 await 真值，不能用 valueOrNull ?? false】候选是原生主动
        // 推过来的，可能正好发生在钥匙串还没读完的那几百毫秒里（冷启动就
        // 撞上付款）。valueOrNull 那时是 null，按 false 处理等于把这一笔
        // 直接扔了 —— 而它在原生侧已经消费掉了（shouldEmit 已推进时间戳），
        // 补都补不回来。等一次 future 最多几十毫秒，比漏一笔便宜。
        final AutoCaptureSettings settings;
        try {
          settings = await _ref.read(autoCaptureSettingsProvider.future);
        } catch (_) {
          return null;
        }
        if (!settings.enabled) return null;
        await _ref.read(autoCaptureControllerProvider).handle(candidate);
        return null;
      case CaptureChannel.methodOverlayAction:
        await _onOverlayAction(call.arguments);
        return null;
      default:
        return null;
    }
  }

  /// 悬浮框上的动作。参数是 {action, token}，兼容旧版的裸字符串。
  ///
  /// 【为什么要按 token 找草稿】十二秒的悬停窗口里可能又来了一笔，
  /// pendingCapture 已经换成新的那张。只按「当前悬着的那笔」处理，
  /// 「记一笔」会把用户没看过的第二笔记上，timeout 会把第二笔搁置 ——
  /// 两种都是静默的错账，用户连从哪儿查都不知道。token 就是那一笔的
  /// 池子键，按它找回原草稿；找不到就当这条动作过期，丢掉。
  Future<void> _onOverlayAction(Object? raw) async {
    final String? action;
    final String? token;
    if (raw is Map) {
      action = raw['action'] is String ? raw['action']! as String : null;
      token = raw['token'] is String ? raw['token']! as String : null;
    } else {
      // 旧版原生只推一个裸字符串，没有 token。按当前那笔处理。
      action = raw is String ? raw : null;
      token = null;
    }
    if (action == null) return;

    final CaptureDraft? draft = await _resolveActionDraft(token);
    // 【找不到草稿也必须收掉框】用户已经按了按钮，框还挂在别人页面上
    // 是最难看的一种失败。
    if (draft == null) {
      await _ref.read(captureChannelProvider).hideOverlay();
      return;
    }
    final AutoCaptureController controller =
        _ref.read(autoCaptureControllerProvider);
    switch (action) {
      case 'confirm':
        await controller.confirm(draft);
        return;
      case 'edit':
        // 「改详情」不落库：草稿留在 pendingCapture 里，等用户回到 App
        // 点卡片打开记账页改。这里只把悬浮框收掉。
        _ref.read(captureNeedsEditProvider.notifier).mark();
        await _ref
            .read(captureChannelProvider)
            .hideOverlay(token: draft.poolKey);
        return;
      case 'ignore':
        // 用户明确按了忽略：这一笔不记，冷却窗口里也别再问。
        await controller.dismiss(draft);
        return;
      case 'timeout':
        // 【超时不能等价于忽略】悬浮框十二秒后自己收掉，这十二秒里用户可能
        // 正在开车、在开会、在另一个 App 里继续操作。把它当忽略处理，等于
        // 「你没在十二秒内点，这笔就永久不记了」。超时只是收起，草稿回到池子。
        await controller.defer(draft);
        return;
      default:
        return;
    }
  }

  /// 按 token 找那一笔：先看悬着的，再看池子。
  ///
  /// 【为什么要查池子】时间窗口比 12 秒长的场景很多：用户点了「改详情」
  /// 又切走，悬浮框被别的 App 顶掉，第二笔进来把 pendingCapture 换掉。
  /// 只在内存里找一个字段，这些情况全都会解错人。
  Future<CaptureDraft?> _resolveActionDraft(String? token) async {
    final CaptureDraft? current = _ref.read(pendingCaptureProvider);
    if (token == null || token.isEmpty) return current;
    if (current != null && current.poolKey == token) return current;
    // 【这里要 await 而不是 valueOrNull】这条路径最常发生在冷启动：
    // 用户昨天按了「记一笔」，今天打开 App 才补处理。那时池子还在从钥匙串
    // 读，valueOrNull 是 null —— 于是刚写进来的动作一条都找不到对应草稿，
    // 会被当成过期丢掉。等这一次读盘，代价是几十毫秒。
    CaptureDraftPool pool;
    try {
      pool = await _ref.read(captureDraftPoolProvider.future);
    } catch (_) {
      pool = CaptureDraftPool.empty;
    }
    for (final CaptureDraft draft in pool.drafts) {
      if (draft.poolKey == token) return draft;
    }
    return null;
  }
}

final autoCaptureLinkProvider = Provider<AutoCaptureLink>(AutoCaptureLink.new);
