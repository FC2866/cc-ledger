import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/dashboard/domain/dashboard_summary.dart';
import 'package:ledger/features/dashboard/domain/summary_tone.dart';
import 'package:ledger/features/dashboard/presentation/providers/dashboard_providers.dart';
import 'package:ledger/features/dashboard/presentation/widgets/summary_card.dart';
import 'package:ledger/features/dashboard/presentation/widgets/summary_tone_palette.dart';

/// 概览卡的情绪染色（V22 / L17）。
///
/// 两件事分开测：判据（纯函数，不起 widget）与配色（只验四个方向不撞、
/// 深浅两套都不透明）。染色本身是 Decoration，取到 BoxDecoration 比对
/// gradient 首色即可。
void main() {
  group('summaryToneOf 判据', () {
    test('余额还没到 → 中性，不表态', () {
      expect(
        summaryToneOf(balanceCents: null, expenseCents: 30000),
        SummaryTone.neutral,
      );
    });

    test('余额为负 → 见底，哪怕这个月一分没花', () {
      // 信用卡欠款压过现金时，这个月花没花钱都已经是「已经透支」。
      expect(
        summaryToneOf(balanceCents: -1, expenseCents: 0),
        SummaryTone.negative,
      );
      expect(
        summaryToneOf(balanceCents: -120000, expenseCents: 500000),
        SummaryTone.negative,
      );
    });

    test('这个月还没花过钱 → 宽裕，不判薄', () {
      // 支出为 0 通常是「这个月刚开始」，此时拿支出当尺子没有意义。
      expect(
        summaryToneOf(balanceCents: 1, expenseCents: 0),
        SummaryTone.positive,
      );
    });

    test('余额不足本月支出的 1.5 倍 → 紧', () {
      // 阈值是「余额 * 2 < 支出 * 3」，即余额 < 1.5 倍支出。
      // 支出 100 元时：149.99 元算紧，150 元就不算。
      expect(
        summaryToneOf(balanceCents: 14999, expenseCents: 10000),
        SummaryTone.tight,
      );
      expect(
        summaryToneOf(balanceCents: 15000, expenseCents: 10000),
        SummaryTone.positive,
      );
    });

    test('余额远厚于本月支出 → 宽裕', () {
      expect(
        summaryToneOf(balanceCents: 900000, expenseCents: 120000),
        SummaryTone.positive,
      );
    });

    test('边界不外溢：余额为 0 而支出大于 0 算紧', () {
      // 0 不是负数，但它显然「再花一个月就归零」了。
      expect(
        summaryToneOf(balanceCents: 0, expenseCents: 1),
        SummaryTone.tight,
      );
    });
  });

  group('summaryToneColor 配色', () {
    for (final bool light in <bool>[false, true]) {
      final ColorScheme scheme =
          light ? AppTheme.light.colorScheme : AppTheme.dark.colorScheme;
      final String name = light ? '浅色' : '深色';

      test('$name：四档都给出不透明色，且互不相同', () {
        final Map<SummaryTone, Color> colors = <SummaryTone, Color>{
          for (final SummaryTone tone in SummaryTone.values)
            tone: summaryToneColor(tone, scheme),
        };
        for (final MapEntry<SummaryTone, Color> e in colors.entries) {
          expect(e.value.a, 1.0, reason: '${e.key} 不该半透明，叠在卡底上会算不清');
        }
        expect(colors.values.toSet().length, SummaryTone.values.length,
            reason: '两档撞色就等于少了一档');
      });

      test('$name：宽裕走主题的收入绿', () {
        expect(
          summaryToneColor(SummaryTone.positive, scheme),
          AppTheme.incomeColor(scheme.brightness),
        );
      });

      // 【V28】浅色的中性档不再染色。
      // 原来两模式都返 onSurfaceVariant，浅色是 #5A5F6B —— 灰压 10%
      // 再叠 topHighlight 的白光，得到一层既不是灰也不是白的米粉色。
      // 概览卡是一屏最重的一块，它先脏了整页就显旧。
      test('$name：中性档不表态', () {
        expect(
          summaryToneColor(SummaryTone.neutral, scheme),
          light ? Colors.white : scheme.onSurfaceVariant,
        );
      });
    }

    test('深浅两套的紧/见底各给各的色，不是同一个值', () {
      // 深色主题本身偏暗，直接复用浅色那支压暗的红会让整块卡糊成一团。
      expect(
        summaryToneColor(SummaryTone.tight, AppTheme.dark.colorScheme),
        isNot(summaryToneColor(SummaryTone.tight, AppTheme.light.colorScheme)),
      );
      expect(
        summaryToneColor(SummaryTone.negative, AppTheme.dark.colorScheme),
        isNot(
            summaryToneColor(SummaryTone.negative, AppTheme.light.colorScheme)),
      );
    });
  });

  group('概览卡染色落到 decoration 上', () {
    Future<void> pumpCard(
      WidgetTester tester, {
      required int? balanceCents,
      required int expenseCents,
      bool light = false,
    }) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            dashboardBalanceAsyncProvider.overrideWithValue(
              balanceCents == null
                  ? const AsyncValue<int>.loading()
                  : AsyncValue<int>.data(balanceCents),
            ),
            dashboardSummaryProvider.overrideWith(
              (Ref ref) async => DashboardSummary(
                incomeCents: 0,
                expenseCents: expenseCents,
                count: expenseCents > 0 ? 1 : 0,
              ),
            ),
            dashboardTrendProvider.overrideWith(
              (Ref ref) async => const <int>[],
            ),
            dashboardPreviousSummaryProvider.overrideWith(
              (Ref ref) async => DashboardSummary.empty,
            ),
          ],
          child: MaterialApp(
            theme: light ? AppTheme.light : AppTheme.dark,
            home: const Scaffold(
              body: SingleChildScrollView(child: SummaryCard()),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }

    BoxDecoration decorationOf(WidgetTester tester) {
      final Container box = tester.widget<Container>(
        find.byKey(const ValueKey<String>('summary-card')),
      );
      return box.decoration! as BoxDecoration;
    }

    testWidgets('余额为负时卡面染成见底色', (WidgetTester tester) async {
      await pumpCard(tester, balanceCents: -50000, expenseCents: 30000);
      final ColorScheme scheme = AppTheme.dark.colorScheme;
      final BoxDecoration deco = decorationOf(tester);
      final List<Color> colors = (deco.gradient! as LinearGradient).colors;
      expect(colors.first, isNot(colors.last), reason: '染了色就该是两段渐变');
      // 首色是 tint 与卡底 alphaBlend 的结果，不比全等，比它「更接近红」。
      final Color tint = summaryToneColor(SummaryTone.negative, scheme);
      expect(_distance(colors.first, tint),
          lessThan(_distance(colors.last, tint)));
    });

    testWidgets('余额宽裕时染成收入绿，和见底明显不同', (WidgetTester tester) async {
      await pumpCard(tester, balanceCents: 900000, expenseCents: 120000);
      final BoxDecoration rich = decorationOf(tester);
      final Color richTop = (rich.gradient! as LinearGradient).colors.first;

      await pumpCard(tester, balanceCents: -50000, expenseCents: 120000);
      final BoxDecoration broke = decorationOf(tester);
      final Color brokeTop = (broke.gradient! as LinearGradient).colors.first;

      expect(_distance(richTop, brokeTop), greaterThan(12.0));
    });

    testWidgets('浅色下也有渐变，不是退回纯白卡', (WidgetTester tester) async {
      await pumpCard(
        tester,
        balanceCents: -50000,
        expenseCents: 30000,
        light: true,
      );
      final BoxDecoration deco = decorationOf(tester);
      expect(deco.gradient, isA<LinearGradient>());
      expect(deco.boxShadow, isNotEmpty, reason: '浅色靠投影解释高度，这层别丢');
    });

    testWidgets('数据没到时是中性面，不预先表态', (WidgetTester tester) async {
      await pumpCard(tester, balanceCents: null, expenseCents: 0);
      final BoxDecoration deco = decorationOf(tester);
      final ColorScheme scheme = AppTheme.dark.colorScheme;
      final Color tint = summaryToneColor(SummaryTone.neutral, scheme);
      final List<Color> colors = (deco.gradient! as LinearGradient).colors;
      expect(_distance(colors.first, tint),
          lessThan(_distance(colors.last, tint)));
    });
  });
}

/// RGB 空间里的欧氏距离，只用来比「哪个更接近」，不做色彩学判断。
double _distance(Color a, Color b) {
  final double dr = (a.r - b.r) * 255;
  final double dg = (a.g - b.g) * 255;
  final double db = (a.b - b.b) * 255;
  return dr * dr + dg * dg + db * db;
}
