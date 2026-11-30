import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/budget/domain/budget_status.dart';
import 'package:ledger/features/budget/presentation/providers/budget_providers.dart';
import 'package:ledger/features/budget/presentation/widgets/budget_ring.dart';

/// 首页预算环的三态。
///
/// 环形本身是画出来的（CustomPaint），断言只能落在它旁边的字上：
/// 百分比、剩余/超支、标题。这三处正是用户真正读到的信息。
void main() {
  Future<void> pumpRing(
    WidgetTester tester,
    BudgetSnapshot snapshot,
  ) async {
    tester.view.physicalSize = const Size(390, 300);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          budgetSnapshotProvider.overrideWith((Ref ref) async => snapshot),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const Scaffold(
            body: Center(child: BudgetRing()),
          ),
        ),
      ),
    );
    // TweenAnimationBuilder 从 0 走到目标值，等它走完再断言百分比。
    await tester.pumpAndSettle();
  }

  testWidgets('没设预算时是一个「设个预算」的小胶囊，不画环', (WidgetTester tester) async {
    await pumpRing(tester, BudgetSnapshot.empty);

    expect(find.byKey(const ValueKey<String>('budget-ring-unset')),
        findsOneWidget);
    expect(find.text('设个预算'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('budget-ring')), findsNothing);
  });

  testWidgets('用得宽裕时报剩余，标题是「本月预算」', (WidgetTester tester) async {
    await pumpRing(
      tester,
      const BudgetSnapshot(
          month: '2026-11', limitCents: 300000, spentCents: 60000),
    );

    expect(find.byKey(const ValueKey<String>('budget-ring')), findsOneWidget);
    expect(find.text('本月预算'), findsOneWidget);
    expect(find.text('20%'), findsOneWidget);
    final Text remain = tester.widget<Text>(
      find.byKey(const ValueKey<String>('budget-ring-remaining')),
    );
    expect(remain.data, contains('剩'));
  });

  testWidgets('快用完时百分比过 80，仍然报剩余', (WidgetTester tester) async {
    await pumpRing(
      tester,
      const BudgetSnapshot(
          month: '2026-11', limitCents: 100000, spentCents: 85000),
    );

    expect(find.text('85%'), findsOneWidget);
    final Text remain = tester.widget<Text>(
      find.byKey(const ValueKey<String>('budget-ring-remaining')),
    );
    expect(remain.data, contains('剩'));
  });

  testWidgets('超支时标题换成「本月超支」，数字带加号', (WidgetTester tester) async {
    await pumpRing(
      tester,
      const BudgetSnapshot(
          month: '2026-11', limitCents: 100000, spentCents: 120000),
    );

    expect(find.text('本月超支'), findsOneWidget);
    expect(find.text('100%'), findsOneWidget, reason: '进度封顶在 100%');
    final Text remain = tester.widget<Text>(
      find.byKey(const ValueKey<String>('budget-ring-remaining')),
    );
    expect(remain.data!.startsWith('+'), isTrue);
  });
}
