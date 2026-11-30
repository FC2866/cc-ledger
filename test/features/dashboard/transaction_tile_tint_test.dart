import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/dashboard/presentation/widgets/transaction_tile.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/shared/utils/category_tint.dart';

/// 流水行的分类色身份（C2）。
///
/// 之前一屏流水全是同一个灰饼，只能靠读分类名分辨 —— 这一组用例钉住
/// 「颜色跟着分类走」「未分类保持中性」「转账有专属色」三条。
void main() {
  TransactionModel tx({
    String id = 't1',
    TransactionType type = TransactionType.expense,
    String? categoryId = 'cat-food',
  }) {
    return TransactionModel.createFromCents(
      id: id,
      amountCents: 1200,
      type: type,
      categoryId: categoryId,
      accountId: 'acc-a',
      date: DateTime(2026, 11, 20).millisecondsSinceEpoch,
    );
  }

  const CategoryModel food = CategoryModel(
      id: 'cat-food',
      name: '餐饮',
      type: CategoryType.expense,
      icon: 'restaurant');
  const CategoryModel bus = CategoryModel(
      id: 'cat-bus', name: '交通', type: CategoryType.expense, icon: 'commute');

  Future<void> pumpTile(WidgetTester tester, Widget tile) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(body: Center(child: tile)),
      ),
    );
    await tester.pump();
  }

  Color iconBackdrop(WidgetTester tester) {
    final Container box = tester.widget<Container>(
      find
          .descendant(
            of: find.byType(TransactionTile),
            matching: find.byType(Container),
          )
          .first,
    );
    return (box.decoration! as BoxDecoration).color!;
  }

  testWidgets('两个分类的图标底色不一样', (WidgetTester tester) async {
    await pumpTile(
      tester,
      TransactionTile(transaction: tx(), category: food),
    );
    final Color foodColor = iconBackdrop(tester);

    await pumpTile(
      tester,
      TransactionTile(transaction: tx(categoryId: 'cat-bus'), category: bus),
    );
    final Color busColor = iconBackdrop(tester);

    expect(foodColor, isNot(busColor));
  });

  testWidgets('底色就是该分类前景色的低透明度版本', (WidgetTester tester) async {
    await pumpTile(
      tester,
      TransactionTile(transaction: tx(), category: food),
    );
    final BuildContext context = tester.element(find.byType(TransactionTile));
    expect(
      iconBackdrop(tester),
      CategoryTint.background(context, 'restaurant'),
      reason: '同一分类在流水行与分类网格里必须是同一个色',
    );
  });

  testWidgets('未分类保持中性灰，不参与散列', (WidgetTester tester) async {
    await pumpTile(
      tester,
      TransactionTile(transaction: tx(categoryId: null)),
    );
    final BuildContext context = tester.element(find.byType(TransactionTile));
    expect(iconBackdrop(tester), CategoryTint.background(context, null));
  });

  testWidgets('转账用副色，跟任何分类都不同', (WidgetTester tester) async {
    await pumpTile(
      tester,
      TransactionTile(
        transaction: tx(
          type: TransactionType.transfer,
          categoryId: null,
        ),
      ),
    );
    final Color transfer = iconBackdrop(tester);
    expect(transfer.a, closeTo(0.16, 0.02));
    expect(transfer.r, closeTo(AppTheme.brandSecondary.r, 0.01));
  });

  // 【圆饼里的图标（C6）】40 的圆饼配 20 的图标，四周留白太多、图标显得虚。
  // 22 是这套圆饼的视觉重心 —— 分类格子用 iconLg 24，账户行用 20，
  // 流水行夹在中间，比 20 大一点、比 24 收一点。
  testWidgets('圆饼 40、图标 22，图标跟着分类色走', (WidgetTester tester) async {
    await pumpTile(
      tester,
      TransactionTile(transaction: tx(), category: food),
    );

    final Finder pie = find
        .descendant(
          of: find.byType(TransactionTile),
          matching: find.byType(Container),
        )
        .first;
    expect(tester.getSize(pie), const Size(40, 40));

    final Icon icon = tester.widget<Icon>(
      find.descendant(of: pie, matching: find.byType(Icon)),
    );
    expect(icon.size, 22);

    final BuildContext context = tester.element(find.byType(TransactionTile));
    expect(
      icon.color,
      CategoryTint.foreground(context, 'restaurant'),
      reason: '图标和圆饼底色必须同源，否则一改散列就错色',
    );
  });

  testWidgets('分类已被删掉（category 为 null）时不冒出散列色', (WidgetTester tester) async {
    // 分类被删掉后 category 为 null，行上仍显示「未分类」—— 这时不该
    // 突然冒出一个散列色，因为根本没有图标键可散。
    await pumpTile(
      tester,
      TransactionTile(transaction: tx(categoryId: 'cat-gone')),
    );
    final BuildContext context = tester.element(find.byType(TransactionTile));
    expect(iconBackdrop(tester), CategoryTint.background(context, null));
  });
}
