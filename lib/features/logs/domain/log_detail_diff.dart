import 'dart:convert';

import '../../../core/money.dart';
import '../../transactions/domain/account_subtype.dart';

/// 一条日志的「改前 → 改后」明细行（V22 L12）。
///
/// 【为什么日志要展开明细】原来摘要只说「改了账户的信用额度」，
/// 用户看到这句仍然不知道改成了多少 —— 而额度、账单日恰恰是月底对不上账时
/// 最需要回看的那两个数。detail 里本来就存着 before / after，只是从来没人读。
///
/// 【为什么不直接展示整包 JSON】那串东西有三层嵌套、键名是英文，
/// 翻日志的人不需要看字段结构，只需要看「从什么变成了什么」。
class LogDetailLine {
  const LogDetailLine({
    required this.label,
    required this.before,
    required this.after,
  });

  /// 中文字段名，例如「信用额度」。
  final String label;

  /// 改前 / 改后的展示串。空串表示「原来没有」。
  final String before;
  final String after;

  /// 「改前 → 改后」。任一端为空时用「—」占位，免得读成「变成了空」。
  String get text {
    final String left = before.isEmpty ? '—' : before;
    final String right = after.isEmpty ? '—' : after;
    return '$left → $right';
  }
}

/// 账户资料变更的 detail 键 -> 中文名。顺序就是展示顺序：
/// 开头的几个是用户改得最多的。
const Map<String, String> _accountFieldLabels = <String, String>{
  'name': '名称',
  'icon': '图标',
  'kind': '性质',
  'subtype': '类型',
  'credit_limit_cents': '信用额度',
  'bill_day': '账单日',
  'due_day': '还款日',
  'is_active': '启用状态',
};

/// 金额类字段（分）—— 展示时要走 [Money.formatCents]，不能直接印数字。
const Set<String> _centsFields = <String>{'credit_limit_cents'};

/// 把一条日志的 detail 解析成可展示的「改前 → 改后」行。
///
/// 返回空列表表示：这条日志没有明细、detail 不是合法 JSON、
/// 或者结构不是我们认识的那种。调用方据此决定要不要多画一行 ——
/// 展示层不该因为一条日志格式老了就抛异常。
List<LogDetailLine> parseDetailLines(String? detail) {
  if (detail == null || detail.isEmpty) return const <LogDetailLine>[];
  Object? decoded;
  try {
    decoded = jsonDecode(detail);
  } on FormatException {
    return const <LogDetailLine>[];
  }
  if (decoded is! Map<String, Object?>) return const <LogDetailLine>[];

  final Object? before = decoded['before'];
  final Object? after = decoded['after'];
  if (before is! Map<String, Object?> || after is! Map<String, Object?>) {
    return const <LogDetailLine>[];
  }

  // fields 是我们自己写进去的「改了哪几项」，有它就只展示这几项；
  // 没有就退回「凡是两端不同的都展示」，兼容早期的日志。
  final Object? rawFields = decoded['fields'];
  final List<String> keys = <String>[];
  if (rawFields is List<Object?>) {
    for (final Object? f in rawFields) {
      if (f is String && _accountFieldLabels.containsKey(f)) keys.add(f);
    }
  }
  if (keys.isEmpty) {
    for (final String key in _accountFieldLabels.keys) {
      if (before[key] != after[key]) keys.add(key);
    }
  }

  return <LogDetailLine>[
    for (final String key in keys)
      LogDetailLine(
        label: _accountFieldLabels[key]!,
        before: _formatValue(key, before[key]),
        after: _formatValue(key, after[key]),
      ),
  ];
}

String _formatValue(String key, Object? value) {
  if (value == null) return '';
  if (_centsFields.contains(key) && value is num) {
    return '￥${Money.formatCents(value.toInt())}';
  }
  switch (key) {
    case 'kind':
      return value == 'liability' ? '负债' : '资产';
    case 'subtype':
      return AccountSubtype.fromValue(value as String?).label;
    case 'is_active':
      return value == true ? '启用' : '停用';
    case 'bill_day':
    case 'due_day':
      final int day = value is num ? value.toInt() : 0;
      // 0 表示「没设」：写「0 号」比「没设」更难懂。
      return day <= 0 ? '未设' : '每月 $day 日';
    default:
      return value.toString();
  }
}
