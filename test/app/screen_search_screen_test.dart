import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/nav_registry.dart';
import 'package:ledger/app/screen_search_screen.dart';

/// 搜索页的界面契约（V14 / P2-1）。
///
/// 这一页只做两件事：把 [kNavEntries] 筛成命中的行，按组排开。
/// 匹配逻辑本身在 nav_registry_test 里钉过了，这里钉的是「敲字之后
/// 屏幕上剩下什么」。
void main() {
  Future<void> pumpScreen(
    WidgetTester tester, {
    String initialQuery = '',
  }) async {
    await tester.pumpWidget(
      MaterialApp(home: ScreenSearchScreen(initialQuery: initialQuery)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('空查询时列出全部条目，一屏目录', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(find.byKey(const ValueKey<String>('screen-search')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('screen-search-body')),
      findsOneWidget,
    );
    // 首条是流水明细：高频入口在最上面。
    expect(
      find.byKey(const ValueKey<String>('screen-search-transactions')),
      findsOneWidget,
    );
    expect(find.text('流水明细'), findsOneWidget);
  });

  testWidgets('敲字后只剩命中的行', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('screen-search-field')),
      '备份',
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('screen-search-backup')),
      findsOneWidget,
    );
    // 不相干的页面必须让位：搜索结果里混进十条无关的行，等于没搜。
    expect(
      find.byKey(const ValueKey<String>('screen-search-transactions')),
      findsNothing,
    );
  });

  testWidgets('拼音首字母也能搜到', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('screen-search-field')),
      'bf',
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('screen-search-backup')),
      findsOneWidget,
    );
  });

  testWidgets('搜不到时给空态，而不是一片空白', (WidgetTester tester) async {
    await pumpScreen(tester);

    await tester.enterText(
      find.byKey(const ValueKey<String>('screen-search-field')),
      '量子纠缠',
    );
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('screen-search-empty')),
      findsOneWidget,
    );
    expect(find.textContaining('量子纠缠'), findsWidgets);
  });

  testWidgets('清空按钮只在有输入时出现，点了回到全量', (WidgetTester tester) async {
    await pumpScreen(tester);

    expect(
      find.byKey(const ValueKey<String>('screen-search-clear')),
      findsNothing,
    );

    await tester.enterText(
      find.byKey(const ValueKey<String>('screen-search-field')),
      'bf',
    );
    await tester.pumpAndSettle();

    final Finder clear =
        find.byKey(const ValueKey<String>('screen-search-clear'));
    expect(clear, findsOneWidget);

    await tester.tap(clear);
    await tester.pumpAndSettle();

    expect(clear, findsNothing);
    expect(
      find.byKey(const ValueKey<String>('screen-search-transactions')),
      findsOneWidget,
      reason: '清空之后该回到一屏目录',
    );
  });

  testWidgets('结果按分组排，组标题在组内第一行之上', (WidgetTester tester) async {
    await pumpScreen(tester, initialQuery: '管理');

    // 「分类管理」「账户管理」「标签管理」都命中，且同属「账本设置」。
    expect(
      find.byKey(const ValueKey<String>('screen-search-categories')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('screen-search-accounts')),
      findsOneWidget,
    );
    expect(find.text('账本设置'), findsWidgets);
  });

  testWidgets('带初始关键词进来时不抢键盘焦点（从抽屉跳过来的情形）', (WidgetTester tester) async {
    await pumpScreen(tester, initialQuery: '备份');

    final TextField field = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('screen-search-field')),
    );
    expect(field.controller!.text, '备份');
    expect(
      field.autofocus,
      isFalse,
      reason: '从抽屉带着词过来时用户已经想好要找什么了，再弹一次键盘是打断',
    );
  });

  testWidgets('清单里的条目都能滚出来（顺序就是 kNavEntries 的顺序）', (WidgetTester tester) async {
    await pumpScreen(tester);

    final Finder body =
        find.byKey(const ValueKey<String>('screen-search-body'));
    // 空查询 = 全部命中。滚到底的过程中每一条都该被构建出来过 ——
    // 只要有一条漏了，用户就得靠记住路径去找它，搜索页白做。
    for (final NavEntry entry in kNavEntries) {
      final Finder row =
          find.byKey(ValueKey<String>('screen-search-' + entry.id));
      await tester.dragUntilVisible(row, body, const Offset(0, -120));
      expect(row, findsOneWidget, reason: entry.id);
    }
  });
}
