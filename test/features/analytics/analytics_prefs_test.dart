import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/core/network/secure_key_value_store.dart';
import 'package:ledger/core/network/webdav_providers.dart';
import 'package:ledger/features/analytics/domain/analytics_chart_style.dart';
import 'package:ledger/features/analytics/domain/analytics_prefs.dart';
import 'package:ledger/features/analytics/domain/analytics_ranking.dart';
import 'package:ledger/features/analytics/domain/analytics_span.dart';
import 'package:ledger/features/analytics/presentation/providers/analytics_prefs_store.dart';
import 'package:ledger/features/analytics/presentation/providers/analytics_providers.dart';
import 'package:ledger/features/analytics/presentation/providers/breakdown_providers.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';

/// 复盘页口径记忆的契约（V22 / L16）。
///
/// 这一条最容易在后续重构里被弄坏：把某个枚举的 value 改了名、或者让
/// 整包 JSON 一起存 —— 前者会让老用户那一项退回默认，后者会让一个字段
/// 的解析失败连累其余四项。下面这两组用例就是钉这两件事。
void main() {
  group('AnalyticsPrefsStore 读写', () {
    test('空盘读到的是全套默认值，月份是 null', () async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore();
      final AnalyticsPrefs prefs = await AnalyticsPrefsStore(store).load();

      expect(prefs.span, AnalyticsSpan.month);
      expect(prefs.chartStyle, AnalyticsChartStyle.bar);
      expect(prefs.rankingDimension, RankingDimension.category);
      expect(prefs.breakdownType, TransactionType.expense);
      // null 而不是「今天」：没存过这件事要能和「存的就是本月」区分开，
      // 否则系统时钟往后跳一次，用户就永远回不到真正想看的月份了。
      expect(prefs.month, isNull);
    });

    test('存进去的每一项都能原样读回来', () async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore();
      final AnalyticsPrefsStore saver = AnalyticsPrefsStore(store);
      await saver.saveSpan(AnalyticsSpan.year);
      await saver.saveChartStyle(AnalyticsChartStyle.line);
      await saver.saveRankingDimension(RankingDimension.project);
      await saver.saveBreakdownType(TransactionType.income);
      await saver.saveMonth(DateTime(2024, 3));

      // 换一个 Store 实例读：确认是盘里读出来的，不是同一个对象里的缓存。
      final AnalyticsPrefs prefs = await AnalyticsPrefsStore(store).load();
      expect(prefs.span, AnalyticsSpan.year);
      expect(prefs.chartStyle, AnalyticsChartStyle.line);
      expect(prefs.rankingDimension, RankingDimension.project);
      expect(prefs.breakdownType, TransactionType.income);
      expect(prefs.month, DateTime(2024, 3));
    });

    test('一项存坏了只丢那一项，其余照旧', () async {
      // 这是「一项一个键」的全部理由：整包 JSON 在这里会连坐。
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore(
        <String, String>{
          AnalyticsPrefsStore.spanKey: 'quarter', // 旧版本里的第三档，已删
          AnalyticsPrefsStore.chartStyleKey: AnalyticsChartStyle.line.value,
          AnalyticsPrefsStore.monthKey: '2024-03',
        },
      );
      final AnalyticsPrefs prefs = await AnalyticsPrefsStore(store).load();

      expect(prefs.span, AnalyticsSpan.month, reason: '认不出就回默认');
      expect(prefs.chartStyle, AnalyticsChartStyle.line, reason: '别的项不受牵连');
      expect(prefs.month, DateTime(2024, 3));
    });

    test('转账不会被存成构成卡的档位', () async {
      final InMemorySecureKeyValueStore store = InMemorySecureKeyValueStore(
        <String, String>{
          AnalyticsPrefsStore.breakdownTypeKey: TransactionType.transfer.value,
        },
      );
      final AnalyticsPrefs prefs = await AnalyticsPrefsStore(store).load();
      expect(prefs.breakdownType, TransactionType.expense);
    });

    test('月份的序列化与解析', () {
      expect(AnalyticsPrefsStore.formatMonth(DateTime(2024, 3)), '2024-03');
      expect(AnalyticsPrefsStore.formatMonth(DateTime(2024, 11)), '2024-11');
      expect(AnalyticsPrefsStore.parseMonth('2024-03'), DateTime(2024, 3));

      // 解析不出来一律 null（= 没存过），不能回一个「今天」，
      // 否则脏数据会冒充成用户的选择。
      expect(AnalyticsPrefsStore.parseMonth(null), isNull);
      expect(AnalyticsPrefsStore.parseMonth('2024'), isNull);
      expect(AnalyticsPrefsStore.parseMonth('2024-13'), isNull);
      expect(AnalyticsPrefsStore.parseMonth('2024-00'), isNull);
      expect(AnalyticsPrefsStore.parseMonth('abcd-ef'), isNull);
      expect(AnalyticsPrefsStore.parseMonth('1969-12'), isNull);
    });
  });

  group('口径 provider 落盘', () {
    late InMemorySecureKeyValueStore store;
    late ProviderContainer container;

    setUp(() {
      store = InMemorySecureKeyValueStore();
      container = ProviderContainer(
        overrides: <Override>[
          secureKeyValueStoreProvider.overrideWithValue(store),
          // 启动时 main() 会注入一份读好的；这里给一份「读过空盘」的等价物，
          // 顺带证明不 override 时行为等于全部默认值。
          analyticsPrefsProvider.overrideWithValue(const AnalyticsPrefs()),
        ],
      );
    });

    tearDown(() => container.dispose());

    /// 落盘是 fire-and-forget（unawaited），写完要让它跑完一轮微任务。
    Future<void> flush() => Future<void>.delayed(Duration.zero);

    test('切口径、切画法、切维度、翻月都写进盘里', () async {
      container.read(analyticsSpanProvider.notifier).select(AnalyticsSpan.year);
      container
          .read(analyticsChartStyleProvider.notifier)
          .select(AnalyticsChartStyle.line);
      container
          .read(rankingDimensionProvider.notifier)
          .select(RankingDimension.account);
      container
          .read(analyticsMonthProvider.notifier)
          .setMonth(DateTime(2024, 3));
      await flush();

      final Map<String, String> snapshot = store.snapshot;
      expect(snapshot[AnalyticsPrefsStore.spanKey], AnalyticsSpan.year.value);
      expect(
        snapshot[AnalyticsPrefsStore.chartStyleKey],
        AnalyticsChartStyle.line.value,
      );
      expect(
        snapshot[AnalyticsPrefsStore.rankingKey],
        RankingDimension.account.value,
      );
      expect(snapshot[AnalyticsPrefsStore.monthKey], '2024-03');
    });

    test('复盘构成档位会落盘，首页那张卡不落', () async {
      container
          .read(analyticsBreakdownTypeProvider.notifier)
          .select(TransactionType.income);
      await flush();
      expect(
        store.snapshot[AnalyticsPrefsStore.breakdownTypeKey],
        TransactionType.income.value,
      );

      // 首页那张卡是另一个 provider 实例（HomeBreakdownScaleNotifier 那一家），
      // 在复盘里切收支不该顺手改掉它 —— 它的状态本来就不进盘。
      expect(store.snapshot.length, 1);
    });

    test('选中同一个值不重复写盘', () async {
      container
          .read(analyticsSpanProvider.notifier)
          .select(AnalyticsSpan.month);
      await flush();
      expect(store.snapshot.containsKey(AnalyticsPrefsStore.spanKey), isFalse);
    });

    test('注入过的初值会被 provider 读到', () {
      final ProviderContainer seeded = ProviderContainer(
        overrides: <Override>[
          analyticsPrefsProvider.overrideWithValue(
            AnalyticsPrefs(
              span: AnalyticsSpan.year,
              chartStyle: AnalyticsChartStyle.line,
              month: DateTime(2023, 7),
            ),
          ),
        ],
      );
      addTearDown(seeded.dispose);

      expect(seeded.read(analyticsSpanProvider), AnalyticsSpan.year);
      expect(
          seeded.read(analyticsChartStyleProvider), AnalyticsChartStyle.line);
      expect(seeded.read(analyticsMonthProvider), DateTime(2023, 7));
    });

    test('存着的月份如果跑到未来，进页面时会被夹回当月', () {
      final ProviderContainer seeded = ProviderContainer(
        overrides: <Override>[
          analyticsPrefsProvider.overrideWithValue(
            AnalyticsPrefs(month: DateTime(2999, 5)),
          ),
        ],
      );
      addTearDown(seeded.dispose);

      final DateTime now = DateTime.now();
      final DateTime month = seeded.read(analyticsMonthProvider);
      expect(month.year, now.year);
      expect(month.month, now.month);
    });
  });
}
