import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/network/secure_key_value_store.dart';
import '../../../../core/network/webdav_providers.dart';
import '../../../transactions/data/models/transaction_model.dart';
import '../../domain/analytics_chart_style.dart';
import '../../domain/analytics_prefs.dart';
import '../../domain/analytics_ranking.dart';
import '../../domain/analytics_span.dart';

/// 复盘页口径的读写（V22 / L16）。
///
/// 【为什么一项一个键】与 `DashboardLayoutNotifier` 同一套理由：整包 JSON
/// 一旦某个字段的枚举值被改名，老用户会连着四个正常的选择一起丢。
/// 一项一个键时，读不出来的那一项退化成默认值，其余照旧。
class AnalyticsPrefsStore {
  const AnalyticsPrefsStore(this._store);

  final SecureKeyValueStore _store;

  static const String spanKey = 'settings.analytics.span';
  static const String chartStyleKey = 'settings.analytics.chart_style';
  static const String rankingKey = 'settings.analytics.ranking_dimension';
  static const String breakdownTypeKey = 'settings.analytics.breakdown_type';
  static const String monthKey = 'settings.analytics.month';

  /// 一次性读齐。启动时调一次，结果注入 [analyticsPrefsProvider]。
  Future<AnalyticsPrefs> load() async {
    final List<String?> raw = await Future.wait<String?>(<Future<String?>>[
      _store.read(spanKey),
      _store.read(chartStyleKey),
      _store.read(rankingKey),
      _store.read(breakdownTypeKey),
      _store.read(monthKey),
    ]);
    return AnalyticsPrefs(
      // 枚举一律走各自的 fromValue：它本来就负责「认不出来就回默认」，
      // 老的存储值改名之后不会把整页弄崩。
      span: AnalyticsSpan.fromValue(raw[0]),
      chartStyle: AnalyticsChartStyle.fromValue(raw[1]),
      rankingDimension: RankingDimension.fromValue(raw[2]),
      breakdownType: _typeFromValue(raw[3]),
      month: parseMonth(raw[4]),
    );
  }

  Future<void> saveSpan(AnalyticsSpan span) =>
      _store.write(spanKey, span.value);

  Future<void> saveChartStyle(AnalyticsChartStyle style) =>
      _store.write(chartStyleKey, style.value);

  Future<void> saveRankingDimension(RankingDimension dimension) =>
      _store.write(rankingKey, dimension.value);

  Future<void> saveBreakdownType(TransactionType type) =>
      _store.write(breakdownTypeKey, type.value);

  Future<void> saveMonth(DateTime month) =>
      _store.write(monthKey, formatMonth(month));

  /// 转账不存：构成卡从来不看转账，存下来只会让下次读到一个不可用档。
  static TransactionType _typeFromValue(String? raw) {
    for (final TransactionType t in TransactionType.values) {
      if (t.value == raw && t != TransactionType.transfer) return t;
    }
    return TransactionType.expense;
  }

  /// 'YYYY-MM' → 当月 1 日零点。解析不出来返回 null（= 没存过）。
  static DateTime? parseMonth(String? raw) {
    if (raw == null) return null;
    final List<String> parts = raw.split('-');
    if (parts.length != 2) return null;
    final int? year = int.tryParse(parts[0]);
    final int? month = int.tryParse(parts[1]);
    if (year == null || month == null) return null;
    if (month < 1 || month > 12) return null;
    if (year < 1970 || year > 9999) return null;
    return DateTime(year, month);
  }

  static String formatMonth(DateTime month) =>
      month.year.toString() + '-' + month.month.toString().padLeft(2, '0');
}

/// 启动时注入的同步口径包。默认值 = 各 provider 原本的默认值，
/// 所以不 override 的测试（绝大多数）行为完全不变。
final Provider<AnalyticsPrefs> analyticsPrefsProvider =
    Provider<AnalyticsPrefs>((Ref ref) => const AnalyticsPrefs());

final Provider<AnalyticsPrefsStore> analyticsPrefsStoreProvider =
    Provider<AnalyticsPrefsStore>((Ref ref) {
  return AnalyticsPrefsStore(ref.watch(secureKeyValueStoreProvider));
});
