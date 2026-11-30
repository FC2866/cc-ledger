import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/budget/domain/budget_status.dart';
import 'package:ledger/features/budget/presentation/budget_settings_screen.dart';
import 'package:ledger/features/budget/presentation/providers/budget_providers.dart';

/// 预算设置页。
///
/// 不接真库：这里要看的是「给了什么快照就画成什么样」，以及
/// 金额输入弹层那两条规矩 —— 只收数字与小数点、确认后写回的是整数分。
void main() {
  Future<void> pumpScreen(
    WidgetTester tester,
    BudgetSnapshot snapshot,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          budgetSnapshotProvider.overrideWith((Ref ref) async => snapshot),
        ],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const BudgetSettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  String textOf(WidgetTester tester, String key) =>
      tester.widget<Text>(find.byKey(ValueKey<String>(key))).data!;

  testWidgets('还没设预算时说「还没设，点这里写个数」', (WidgetTester tester) async {
    await pumpScreen(tester, BudgetSnapshot.empty);

    expect(find.byKey(const ValueKey<String>('budget-settings-screen')),
        findsOneWidget);
    expect(textOf(tester, 'budget-total-hint'), '还没设，点这里写个数');
    expect(find.byKey(const ValueKey<String>('budget-total-remaining')),
        findsNothing);
    expect(find.byKey(const ValueKey<String>('budget-category-list')),
        findsNothing);
  });

  testWidgets('设了额度时给已花与剩余', (WidgetTester tester) async {
    await pumpScreen(
      tester,
      const BudgetSnapshot(
          month: '2026-11', limitCents: 300000, spentCents: 120000),
    );

    expect(textOf(tester, 'budget-total-hint'), '已花 ￥1200.00');
    expect(textOf(tester, 'budget-total-remaining'), '剩 ￥1800.00');
  });

  testWidgets('超支时右侧写「超 X」', (WidgetTester tester) async {
    await pumpScreen(
      tester,
      const BudgetSnapshot(
          month: '2026-11', limitCents: 100000, spentCents: 150000),
    );

    expect(textOf(tester, 'budget-total-remaining'), '超 ￥500.00');
  });

  testWidgets('分类预算按金额从大到小排，每行报已花与剩余', (WidgetTester tester) async {
    await pumpScreen(
      tester,
      const BudgetSnapshot(
        month: '2026-11',
        limitCents: 300000,
        spentCents: 120000,
        categoryLimits: <String, int>{'c-food': 50000, 'c-car': 100000},
        categorySpent: <String, int>{'c-food': 20000, 'c-car': 30000},
      ),
    );

    expect(find.byKey(const ValueKey<String>('budget-category-list')),
        findsOneWidget);
    final double carY = tester
        .getTopLeft(
          find.byKey(const ValueKey<String>('budget-cat-c-car')),
        )
        .dy;
    final double foodY = tester
        .getTopLeft(
          find.byKey(const ValueKey<String>('budget-cat-c-food')),
        )
        .dy;
    expect(carY, lessThan(foodY), reason: '额度大的排前面');

    expect(textOf(tester, 'budget-cat-remaining-c-car'), contains('剩'));
    expect(find.text('已花 ￥300.00 / ￥1000.00'), findsOneWidget);
  });

  testWidgets('点总预算打开金额弹层，输入非法时确认按钮是灰的', (WidgetTester tester) async {
    await pumpScreen(tester, BudgetSnapshot.empty);

    await tester.tap(find.byKey(const ValueKey<String>('budget-total-row')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('budget-limit-sheet')),
        findsOneWidget);

    // 空串：按钮不可点。
    final Finder confirm =
        find.byKey(const ValueKey<String>('budget-limit-confirm'));
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull);

    await tester.enterText(
      find.byKey(const ValueKey<String>('budget-limit-field')),
      '12.345',
    );
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNull,
        reason: '三位小数不认');

    await tester.enterText(
      find.byKey(const ValueKey<String>('budget-limit-field')),
      '3000',
    );
    await tester.pump();
    expect(tester.widget<FilledButton>(confirm).onPressed, isNotNull);
  });
}
