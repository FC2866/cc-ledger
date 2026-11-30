/// 可选的「自然语言理解增强层」客户端。
///
/// 【它默认是关的，而且不联网】这个项目没有引入 http 依赖，也刻意不引：
/// 一旦这里能自己发请求，就会有人顺手在启动时调一次、把账本摘要送出去。
/// 所以真正的网络动作被抽成 [IntentTransport] 注入 —— 上层不给实现，
/// 这一层就永远不会离机。
///
/// 【它的失败必须是静默的】增强层的定位是「锦上添花」：超时、断网、返回
/// 一堆不合 schema 的 JSON，用户都不该看到一个错误弹窗。任何异常都返回
/// null，由调用方回退到 [LocalRuleParser]。这条在验收里等价于
/// 「断网时页面仍可用」。
library;

import 'dart:async';
import 'dart:convert';

import '../../../transactions/data/models/account_model.dart';
import '../../../transactions/data/models/category_model.dart';
import '../models/parsed_intent.dart';
import 'amount_cents_parser.dart';

/// 真正发请求的那一段，由上层注入。
///
/// 参数只有三样：地址、请求体、超时。返回原始响应文本（null/空串算失败）。
typedef IntentTransport = Future<String?> Function({
  required Uri endpoint,
  required Map<String, Object?> payload,
  required Duration timeout,
});

class EnhancedIntentClient {
  EnhancedIntentClient({
    required this.endpoint,
    required this.transport,
    this.timeout = const Duration(seconds: 5),
  });

  final Uri endpoint;
  final IntentTransport transport;

  /// 4–6 秒是技术文档给的窗口：再短会把慢模型切掉，再长用户已经在看
  /// 转圈了 —— 这一页的底线是「不挡住本地规则」，不是「等到答案」。
  final Duration timeout;

  /// 解析一句话。失败一律返回 null，绝不抛。
  ///
  /// 只上行「用户这句话 + 分类名 + 账户名」这三样：分类与账户名不是隐私，
  /// 而金额、余额、流水明细一个都不出去。
  Future<ParsedIntent?> tryParse(
    String raw, {
    required List<CategoryModel> categories,
    required List<AccountModel> accounts,
  }) async {
    if (raw.trim().isEmpty) return null;
    try {
      final Map<String, Object?> payload = <String, Object?>{
        'text': raw.trim(),
        'categories': <String>[
          for (final CategoryModel c in categories)
            if (!c.isArchived) c.name,
        ],
        'accounts': <String>[
          for (final AccountModel a in accounts)
            if (a.isActive) a.name,
        ],
      };
      // 外层再多给 1 秒：让 transport 自己的超时先触发，能带回更明确的
      // 错误；外层这个只是保险，防止某个实现忘了处理超时把页面吊住。
      final String? body = await transport(
        endpoint: endpoint,
        payload: payload,
        timeout: timeout,
      ).timeout(timeout + const Duration(seconds: 1));
      if (body == null || body.trim().isEmpty) return null;
      final Object? decoded = jsonDecode(body);
      if (decoded is! Map<String, Object?>) return null;
      return _toIntent(
        decoded,
        raw: raw,
        categories: categories,
        accounts: accounts,
      );
    } catch (_) {
      return null;
    }
  }

  // ── 本地 Schema 校验 ─────────────────────────────────────────────────
  //
  // 这一段是安全边界，不是格式转换。模型随时可能返回：
  //   - type 是它自己编的一个词
  //   - amountCents 是 12.5（浮点）或 "12.5块"
  //   - category 是一个账本里根本不存在的名字
  // 任何一条都不能进强调「账面口径绝对可信」的下游，所以这里宁可丢字段
  // 也不能猜。丢到 type 不合法时整条作废。

  ParsedIntent? _toIntent(
    Map<String, Object?> json, {
    required String raw,
    required List<CategoryModel> categories,
    required List<AccountModel> accounts,
  }) {
    final Object? typeRaw = json['type'];
    if (typeRaw is! String) return null;
    final AssistantIntentType? type = _typeOf(typeRaw);
    if (type == null) return null;

    final Object? amountRaw = json['amountCents'];
    int? amountCents;
    if (amountRaw is int) {
      amountCents = amountRaw;
    } else if (amountRaw is String) {
      // 走本地解析器重算，而不是 double.parse × 100 —— 那是浮点误差的入口。
      amountCents = AmountCentsParser.tryParse(amountRaw);
    }
    if (amountCents != null && amountCents <= 0) amountCents = null;

    final String? categoryName = _stringOf(json['category']);
    final String? accountName = _stringOf(json['account']);
    final String? targetName = _stringOf(json['targetAccount']);

    // 名字 → 账本里的真实 id。对不上就当没给：宁可让用户在卡片上点一个，
    // 也不要凭空造一个 id 写进流水（那会成为一条谁也认不出的孤儿账）。
    final CategoryModel? category = _matchCategory(categoryName, categories);
    final AccountModel? account = _matchAccount(accountName, accounts);
    final AccountModel? target = _matchAccount(targetName, accounts);

    final Object? noteRaw = json['note'];
    final String? note =
        noteRaw is String && noteRaw.trim().isNotEmpty ? noteRaw.trim() : null;

    final Object? expenseRaw = json['isExpense'];
    final bool isExpense = expenseRaw is bool ? expenseRaw : true;

    return ParsedIntent(
      rawText: raw,
      type: type,
      source: ParseSource.enhancedModel,
      confidence: _confidenceOf(json['confidence'], amountCents: amountCents),
      amountCents: amountCents,
      isExpense: isExpense,
      categoryId: category?.id,
      categoryName: category?.name,
      accountId: account?.id,
      accountName: account?.name,
      occurredAtMs: null,
      note: note,
      isTransfer: type == AssistantIntentType.recordTransfer,
      targetAccountId: target?.id,
      targetAccountName: target?.name,
    );
  }

  static AssistantIntentType? _typeOf(String value) {
    for (final AssistantIntentType t in AssistantIntentType.values) {
      if (t.name == value) return t;
    }
    return null;
  }

  static ConfidenceLevel _confidenceOf(Object? raw,
      {required int? amountCents}) {
    // 没有金额就绝不可能是 high —— 不管模型自己多有把握。
    if (amountCents == null) return ConfidenceLevel.low;
    if (raw is String) {
      for (final ConfidenceLevel level in ConfidenceLevel.values) {
        if (level.name == raw) return level;
      }
    }
    return ConfidenceLevel.medium;
  }

  static String? _stringOf(Object? raw) {
    if (raw is! String) return null;
    final String value = raw.trim();
    return value.isEmpty ? null : value;
  }

  static CategoryModel? _matchCategory(
    String? name,
    List<CategoryModel> categories,
  ) {
    if (name == null) return null;
    for (final CategoryModel c in categories) {
      if (c.name == name) return c;
    }
    // 精确没中再来一次「谁包含谁」：模型常把「餐饮」写成「吃饭/餐饮」。
    for (final CategoryModel c in categories) {
      if (c.name.contains(name) || name.contains(c.name)) return c;
    }
    return null;
  }

  static AccountModel? _matchAccount(
      String? name, List<AccountModel> accounts) {
    if (name == null) return null;
    for (final AccountModel a in accounts) {
      if (a.name == name) return a;
    }
    for (final AccountModel a in accounts) {
      if (a.name.contains(name) || name.contains(a.name)) return a;
    }
    return null;
  }
}
