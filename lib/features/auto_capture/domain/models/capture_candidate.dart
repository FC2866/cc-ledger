import 'package:flutter/foundation.dart';

/// 原生层上报的一条候选：一屏支付文案 + 来源包名 + 捕获时刻。
///
/// 【为什么不是直接上报金额】无障碍服务看到的是满屏文字，判断哪一段是
/// 「这次支付」需要业务上下文（账户名、分类名、用户偏好）。原生只负责
/// 采样，解析全部留在 Dart —— 改一次词表不用重新编译安装 APK。
@immutable
class CaptureCandidate {
  const CaptureCandidate({
    required this.rawText,
    required this.packageName,
    required this.capturedAtMs,
  });

  /// 原生提取出的候选片段，多段用换行连接。
  final String rawText;

  /// 来源包名，例如 com.tencent.mm。用于去重指纹与展示。
  final String packageName;

  /// 原生侧捕获时刻（毫秒）。用于冷却窗口，不用 Dart 收到的时间：
  /// 通道偶尔拥塞，收到时刻会整体后移，把两条不同支付算成同一条。
  final int capturedAtMs;

  static CaptureCandidate? fromChannel(Object? raw) {
    if (raw is! Map) return null;
    final Object? text = raw['text'];
    if (text is! String || text.trim().isEmpty) return null;
    final Object? pkg = raw['packageName'];
    final Object? at = raw['capturedAtMs'];
    return CaptureCandidate(
      rawText: text,
      packageName: pkg is String ? pkg : '',
      capturedAtMs: at is int ? at : DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, Object?> toChannelMap() => <String, Object?>{
        'text': rawText,
        'packageName': packageName,
        'capturedAtMs': capturedAtMs,
      };
}

/// 解析后的一笔待确认草稿。
///
/// 【金额只有 int 分这一种形态】从文本到分只走整数运算（见 CaptureTextParser），
/// 全程不出现 double。这一条是整个项目最硬的约束：浮点乘 100 会在 19.99
/// 这种值上掉一分，而账本里一分钱都不能丢。
@immutable
class CaptureDraft {
  const CaptureDraft({
    required this.amountCents,
    required this.isExpense,
    required this.note,
    required this.packageName,
    required this.rawText,
    required this.capturedAtMs,
    this.categoryId,
    this.categoryName,
    this.accountId,
    this.accountName,
    this.confidence = CaptureConfidence.low,
    this.status = CaptureDraftStatus.ready,
    this.platformLabel,
    this.pendingReason,
    this.orderNo,
  });

  final int amountCents;
  final bool isExpense;
  final String note;
  final String packageName;
  final String rawText;
  final int capturedAtMs;
  final String? categoryId;
  final String? categoryName;
  final String? accountId;
  final String? accountName;
  final CaptureConfidence confidence;

  /// 草稿状态（阶段二新增）。
  ///
  /// 【为什么要显式记「待核」而不是靠 confidence 推断】confidence 说的是
  /// 「猜中了几格」，status 说的是「这一格能不能就这么记」。
  /// 电商页最常见的两件事：分类猜不出（商户名跟分类名毫无关系）、
  /// 页面里并排好几个金额（原价/券后/实付）。前者缺一格但结论唯一，
  /// 后者结论本身不唯一 —— 这两种都得让用户看一眼才落库。
  final CaptureDraftStatus status;

  /// 平台展示名（淘宝 / 微信 / 云闪付…），由包名推出来。
  final String? platformLabel;

  /// 待核的原因，给卡片上那行小字用。
  final String? pendingReason;

  /// 这笔订单在电商 App 里的单号（如 `261204-575222617622787`）。
  ///
  /// 【为什么要认它】同一笔订单会被无障碍服务反复上报：商家发货、补贴变动、
  /// 用户切回来看一眼，每一帧都是一条新候选，而金额、方向、包名全一样 ——
  /// 90 秒冷却扛得住一次滑动，扛不住「今天记过、明天又跳一次」。
  /// 有单号时按单号判重：同一张单只记一次，无论隔多久。
  final String? orderNo;

  /// 判重用的身份。有单号就只认单号；没有就退回指纹 + 十分钟桶。
  ///
  /// 【为什么不把单号拼进指纹】拼进去会让指纹变成「金额|方向|包名|单号」，
  /// 而 fingerprint 还承担着「同一屏重复上报」的粗判。两个粒度分开，
  /// 各自管各自的那一层。
  String get dedupeKey {
    final String? no = orderNo;
    if (no != null && no.isNotEmpty) return 'order:$no';
    return 'print:$fingerprint';
  }

  /// 草稿能不能直接「记一笔」：金额必须有，账户可以兜底成默认账户。
  bool get isReady => amountCents > 0;

  /// 是否需要用户先看一眼再落库。
  bool get needsReview => status == CaptureDraftStatus.needsReview;

  /// 去重指纹。同额、同来源包名视为同一笔。
  ///
  /// 【为什么带包名】微信和支付宝在同一次消费里可能前后弹两条通知，
  /// 金额方向都一样；带上包名就不会把两条不同来源的同额账合并成一条。
  ///
  /// 【为什么不再带方向】「付款人=收款人」的场景（自己给自己转、商家代付、
  /// 同一笔钱两端各弹一次）会在几十秒内产生两条金额相同、方向相反、包名
  /// 相同的候选。方向进了指纹，同一笔钱就被记成两笔 —— 一进一出，净额
  /// 没错，流水里却凭空多两条，对账时怎么也对不上。方向交给 90 秒窗口
  /// 兜住：两侧弹窗几乎同时到，金额 + 包名一致就合并。真要「同额一收一支」
  /// 的两件事，不会在 90 秒里对同一金额两头都弹；那种情况让用户改，
  /// 好过在流水里造幻影。
  String get fingerprint => '$amountCents|$packageName';

  /// 池子里的同一笔判定键。
  ///
  /// 【为什么带十分钟的时间桶】无障碍服务在同一屏上会反复上报：
  /// 弹窗出现、文字变化、用户点一下，各触发一次。只有指纹的话，
  /// 一笔 28.50 会把池子塞满十几条一样的；只有时间的话，同一毫秒
  /// 的两条又算两条。指纹 + 时间桶两头都挡住。
  ///
  /// 桶宽取十分钟：真实支付不会在十分钟里在同一 App 花两笔一模一样的钱，
  /// 而十分钟足够覆盖一次弹窗生命周期的全部重复上报。
  String get poolKey => '$fingerprint|${capturedAtMs ~/ 600000}';

  CaptureDraft copyWith({
    int? amountCents,
    bool? isExpense,
    String? note,
    String? categoryId,
    String? categoryName,
    String? accountId,
    String? accountName,
    CaptureConfidence? confidence,
    CaptureDraftStatus? status,
    String? platformLabel,
    String? pendingReason,
    String? orderNo,
    bool clearCategory = false,
    bool clearPendingReason = false,
  }) {
    return CaptureDraft(
      amountCents: amountCents ?? this.amountCents,
      isExpense: isExpense ?? this.isExpense,
      note: note ?? this.note,
      packageName: packageName,
      rawText: rawText,
      capturedAtMs: capturedAtMs,
      categoryId: clearCategory ? null : (categoryId ?? this.categoryId),
      categoryName: clearCategory ? null : (categoryName ?? this.categoryName),
      accountId: accountId ?? this.accountId,
      accountName: accountName ?? this.accountName,
      confidence: confidence ?? this.confidence,
      status: status ?? this.status,
      platformLabel: platformLabel ?? this.platformLabel,
      pendingReason:
          clearPendingReason ? null : (pendingReason ?? this.pendingReason),
      orderNo: orderNo ?? this.orderNo,
    );
  }

  /// 序列化：草稿池要能把草稿写进键值存储、下次启动再读回来。
  ///
  /// 【为什么不用数据库表】草稿是「还没决定的账」，生命周期短、条数少
  /// （一次支付一条，最多几十条），而它一旦确认就会变成一条真正的流水。
  /// 为它建表、加迁移、进备份、进导出，代价远大于收益；
  /// 存成一串 JSON 反而不会污染账本 schema。
  Map<String, Object?> toJson() => <String, Object?>{
        'amountCents': amountCents,
        'isExpense': isExpense,
        'note': note,
        'packageName': packageName,
        'rawText': rawText,
        'capturedAtMs': capturedAtMs,
        'categoryId': categoryId,
        'categoryName': categoryName,
        'accountId': accountId,
        'accountName': accountName,
        'confidence': confidence.name,
        'status': status.name,
        'platformLabel': platformLabel,
        'pendingReason': pendingReason,
        'orderNo': orderNo,
      };

  /// 反序列化。任何一格类型不对就整条丢掉 —— 半条草稿比没有草稿更危险。
  static CaptureDraft? fromJson(Object? raw) {
    if (raw is! Map) return null;
    Object? read(String key) => raw[key];
    final Object? cents = read('amountCents');
    final Object? expense = read('isExpense');
    final Object? at = read('capturedAtMs');
    if (cents is! int || expense is! bool || at is! int) return null;
    if (cents <= 0) return null;
    String str(String key) {
      final Object? v = read(key);
      return v is String ? v : '';
    }

    String? maybe(String key) {
      final Object? v = read(key);
      return v is String && v.isNotEmpty ? v : null;
    }

    return CaptureDraft(
      amountCents: cents,
      isExpense: expense,
      note: str('note'),
      packageName: str('packageName'),
      rawText: str('rawText'),
      capturedAtMs: at,
      categoryId: maybe('categoryId'),
      categoryName: maybe('categoryName'),
      accountId: maybe('accountId'),
      accountName: maybe('accountName'),
      confidence: _confidenceOf(read('confidence')),
      status: _statusOf(read('status')),
      platformLabel: maybe('platformLabel'),
      pendingReason: maybe('pendingReason'),
      orderNo: maybe('orderNo'),
    );
  }

  static CaptureConfidence _confidenceOf(Object? raw) {
    for (final CaptureConfidence c in CaptureConfidence.values) {
      if (c.name == raw) return c;
    }
    return CaptureConfidence.low;
  }

  static CaptureDraftStatus _statusOf(Object? raw) {
    for (final CaptureDraftStatus s in CaptureDraftStatus.values) {
      if (s.name == raw) return s;
    }
    return CaptureDraftStatus.ready;
  }
}

/// 草稿可信度。金额一定可信（解析不出就不出草稿），所以这里只反映
/// 「账户/分类是不是猜出来的」。
enum CaptureConfidence { high, medium, low }

/// 草稿状态。ready 可以直接记，needsReview 要先看一眼。
enum CaptureDraftStatus { ready, needsReview }
