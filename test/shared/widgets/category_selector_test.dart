import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/shared/widgets/category_selector.dart';

/// 分类选择器的展示与回调契约。
///
/// 这个组件不认识 Provider，所以测试里不需要数据库、不需要 ProviderScope ——
/// 塞几条假分类进去就能验证「过滤后的列表怎么画」和「点了回什么」。
void main() {
  const List<CategoryModel> expenseCategories = <CategoryModel>[
    CategoryModel(
        id: 'c-food',
        name: '餐饮',
        type: CategoryType.expense,
        icon: 'restaurant',
        sortOrder: 10),
    CategoryModel(
        id: 'c-bus',
        name: '交通',
        type: CategoryType.expense,
        icon: 'commute',
        sortOrder: 20),
    CategoryModel(
        id: 'c-shop',
        name: '购物',
        type: CategoryType.expense,
        icon: 'shopping',
        sortOrder: 30),
  ];

  const List<CategoryModel> incomeCategories = <CategoryModel>[
    CategoryModel(
        id: 'c-salary',
        name: '工资',
        type: CategoryType.income,
        icon: 'salary',
        sortOrder: 10),
    CategoryModel(
        id: 'c-side',
        name: '兼职收入',
        type: CategoryType.income,
        icon: 'parttime',
        sortOrder: 20),
  ];

  Future<void> pumpSelector(
    WidgetTester tester, {
    required List<CategoryModel> categories,
    String? selectedId,
    ValueChanged<CategoryModel>? onSelected,
    CategorySelectorLayout layout = CategorySelectorLayout.grid,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CategorySelector(
              categories: categories,
              selectedId: selectedId,
              onCategorySelected: onSelected ?? (_) {},
              layout: layout,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('按类型渲染', () {
    testWidgets('传入支出分类时只画支出项', (WidgetTester tester) async {
      await pumpSelector(tester, categories: expenseCategories);

      expect(find.text('餐饮'), findsOneWidget);
      expect(find.text('交通'), findsOneWidget);
      expect(find.text('购物'), findsOneWidget);
      expect(find.text('工资'), findsNothing);
    });

    testWidgets('传入收入分类时只画收入项', (WidgetTester tester) async {
      await pumpSelector(tester, categories: incomeCategories);

      expect(find.text('工资'), findsOneWidget);
      expect(find.text('兼职收入'), findsOneWidget);
      expect(find.text('餐饮'), findsNothing);
    });

    testWidgets('空列表显示占位提示而不是空白', (WidgetTester tester) async {
      await pumpSelector(tester, categories: const <CategoryModel>[]);

      expect(find.text('暂无分类'), findsOneWidget);
    });
  });

  group('选中态', () {
    testWidgets('选中项出现勾选标记，未选中项没有', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        categories: expenseCategories,
        selectedId: 'c-bus',
      );

      // 三个格子各有一个勾选圆点容器，但只有选中那个 scale 到 1。
      final Finder busCheck =
          find.byKey(const ValueKey<String>('category-check-c-bus'));
      final Finder foodCheck =
          find.byKey(const ValueKey<String>('category-check-c-food'));
      expect(busCheck, findsOneWidget);
      expect(foodCheck, findsOneWidget);

      // 【为什么不能直接 find.byType(AnimatedScale)】A4 给格子外面包了
      // PressableScale，它内部也是一个 AnimatedScale（按压层）。
      // 直接按类型找会同时捞到按压层与勾选圆点，取到哪个取决于树顺序。
      // 这里按勾选圆点自己往上找「最近的」那一个 —— 圆点的直接父级就是
      // 它的 AnimatedScale，按压层在更外层。
      final AnimatedScale busScale = tester.widget<AnimatedScale>(
        find.ancestor(of: busCheck, matching: find.byType(AnimatedScale)).first,
      );
      final AnimatedScale foodScale = tester.widget<AnimatedScale>(
        find
            .ancestor(of: foodCheck, matching: find.byType(AnimatedScale))
            .first,
      );
      expect(busScale.scale, 1.0);
      expect(foodScale.scale, 0.0);
    });

    testWidgets('未指定选中项时全部未选中', (WidgetTester tester) async {
      await pumpSelector(tester, categories: expenseCategories);

      // 只看勾选圆点那一层的 AnimatedScale：按 category-check-* 的 key
      // 逐个往上取最近的一个，绕开 PressableScale 的按压层。
      for (final CategoryModel category in expenseCategories) {
        final Finder check = find.byKey(
          ValueKey<String>('category-check-${category.id}'),
        );
        if (check.evaluate().isEmpty) continue;
        final AnimatedScale scale = tester.widget<AnimatedScale>(
          find.ancestor(of: check, matching: find.byType(AnimatedScale)).first,
        );
        expect(scale.scale, 0.0, reason: '未选中时 ${category.name} 的勾应是 0');
      }
    });

    testWidgets('选中项文字用主色加粗', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        categories: expenseCategories,
        selectedId: 'c-food',
      );

      final Text selected = tester.widget<Text>(find.text('餐饮'));
      final Text normal = tester.widget<Text>(find.text('交通'));
      expect(selected.style?.fontWeight, FontWeight.w600);
      expect(normal.style?.fontWeight, FontWeight.w400);
    });
  });

  group('交互回调', () {
    testWidgets('点击分类把对应模型回调出去', (WidgetTester tester) async {
      CategoryModel? picked;
      await pumpSelector(
        tester,
        categories: expenseCategories,
        onSelected: (CategoryModel c) => picked = c,
      );

      await tester
          .tap(find.byKey(const ValueKey<String>('category-tile-c-shop')));
      await tester.pump();

      expect(picked, isNotNull);
      expect(picked!.id, 'c-shop');
      expect(picked!.name, '购物');
    });

    testWidgets('重复点击已选中的分类仍然回调（由上层决定是否取消）', (WidgetTester tester) async {
      int calls = 0;
      await pumpSelector(
        tester,
        categories: expenseCategories,
        selectedId: 'c-food',
        onSelected: (CategoryModel c) => calls++,
      );

      await tester
          .tap(find.byKey(const ValueKey<String>('category-tile-c-food')));
      await tester.pump();
      await tester
          .tap(find.byKey(const ValueKey<String>('category-tile-c-food')));
      await tester.pump();

      expect(calls, 2);
    });

    testWidgets('每次点击回调的是被点的那一个，不会串味', (WidgetTester tester) async {
      final List<String> picked = <String>[];
      await pumpSelector(
        tester,
        categories: expenseCategories,
        onSelected: (CategoryModel c) => picked.add(c.id),
      );

      await tester
          .tap(find.byKey(const ValueKey<String>('category-tile-c-food')));
      await tester.pump();
      await tester
          .tap(find.byKey(const ValueKey<String>('category-tile-c-bus')));
      await tester.pump();

      expect(picked, <String>['c-food', 'c-bus']);
    });
  });

  group('横滑布局', () {
    testWidgets('strip 模式用横向滚动容器承载', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        categories: expenseCategories,
        layout: CategorySelectorLayout.strip,
      );

      final Finder scroll = find.descendant(
        of: find.byType(CategorySelector),
        matching: find.byType(SingleChildScrollView),
      );
      expect(scroll, findsOneWidget);
      final SingleChildScrollView view =
          tester.widget<SingleChildScrollView>(scroll);
      expect(view.scrollDirection, Axis.horizontal);

      // 横滑模式下不换行，三项都渲染出来。
      expect(find.text('餐饮'), findsOneWidget);
      expect(find.text('购物'), findsOneWidget);
    });

    testWidgets('grid 模式在窄屏下仍然渲染全部分类', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await pumpSelector(tester, categories: expenseCategories);

      for (final CategoryModel c in expenseCategories) {
        expect(find.text(c.name), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('图标渲染', () {
    testWidgets('已知图标键渲染成 Icon', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        categories: const <CategoryModel>[
          CategoryModel(
              id: 'c1',
              name: '餐饮',
              type: CategoryType.expense,
              icon: 'restaurant'),
        ],
      );

      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('category-tile-c1')),
          matching: find.byIcon(Icons.restaurant),
        ),
        findsOneWidget,
      );
    });

    testWidgets('未知图标键退化成兜底图标而不是崩溃', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        categories: const <CategoryModel>[
          CategoryModel(
              id: 'c2',
              name: '神秘',
              type: CategoryType.expense,
              icon: 'no-such-icon'),
        ],
      );

      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('category-tile-c2')),
          matching: find.byIcon(Icons.label_outline),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('单字符 emoji 图标渲染成文本', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        categories: const <CategoryModel>[
          CategoryModel(
              id: 'c3', name: '夜宵', type: CategoryType.expense, icon: '🍜'),
        ],
      );

      expect(
        find.descendant(
          of: find.byKey(const ValueKey<String>('category-tile-c3')),
          matching: find.text('🍜'),
        ),
        findsOneWidget,
      );
    });
  });

  // 【分类色身份（C2）】未选中格子按图标键取色：同一分类在任何页面
  // 都是同一个色，两个不同分类必须看得出差别 —— 之前全灰，一屏分类
  // 长得一模一样，只能靠读字分辨。
  group('分类色身份', () {
    Color tileColor(WidgetTester tester, String id) {
      final AnimatedContainer box = tester.widget<AnimatedContainer>(
        find.descendant(
          of: find.byKey(ValueKey<String>('category-tile-' + id)),
          matching: find.byType(AnimatedContainer),
        ),
      );
      return (box.decoration! as BoxDecoration).color!;
    }

    testWidgets('不同图标键的分类底色不同', (WidgetTester tester) async {
      await pumpSelector(tester, categories: expenseCategories);

      expect(
        tileColor(tester, 'c-food'),
        isNot(tileColor(tester, 'c-bus')),
        reason: '餐饮与交通不该是同一个颜色',
      );
      expect(tileColor(tester, 'c-bus'), isNot(tileColor(tester, 'c-shop')));
    });

    testWidgets('选中后底色让位给主色，勾与边框才是主角', (WidgetTester tester) async {
      await pumpSelector(
        tester,
        categories: expenseCategories,
        selectedId: 'c-food',
      );

      final Color selected = tileColor(tester, 'c-food');
      final ColorScheme scheme =
          Theme.of(tester.element(find.byType(CategorySelector))).colorScheme;
      expect(selected, scheme.primary.withValues(alpha: 0.16));
      expect(tileColor(tester, 'c-bus'), isNot(selected));
    });
  });

  // 320 宽的机器上五列每格只有 48 逻辑像素，图标撑满、文字没地方：
  // 「进货/材料」会被截成「进货/...」。这里锁住「窄屏自动降四列」，
  // 以及配套的折叠容量也必须跟着降 —— 容量还按五列算的话，
  // 两行的格子数会被高估，九个分类排成三行把备注顶出首屏。
  group('窄屏自适应列数', () {
    final List<CategoryModel> nine = <CategoryModel>[
      for (int i = 0; i < 9; i++)
        CategoryModel(
          id: 'n$i',
          name: '分类$i',
          type: CategoryType.expense,
          icon: 'restaurant',
          sortOrder: i * 10,
        ),
    ];

    Future<void> pumpAt(WidgetTester tester, double width) async {
      tester.view.physicalSize = Size(width * 2, 1200);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CategorySelector(
                categories: nine,
                onCategorySelected: (_) {},
                itemSize: 46,
                collapsedRows: 2,
                onExpand: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('320 宽排四列：九个分类两行装不下，留一格「更多」', (WidgetTester tester) async {
      await pumpAt(tester, 320);

      // 四列两行 = 8 格，最后一格给「更多」，所以只露 7 个分类。
      expect(find.byKey(const ValueKey<String>('category-tile-n6')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey<String>('category-tile-n7')), findsNothing);
      expect(find.text('更多 +2'), findsOneWidget);
    });

    testWidgets('390 宽排五列：两行十格装得下九个，不出「更多」', (WidgetTester tester) async {
      await pumpAt(tester, 390);

      expect(find.byKey(const ValueKey<String>('category-tile-n8')),
          findsOneWidget);
      expect(find.textContaining('更多'), findsNothing);
    });
  });

  // 【展开动效（B5）】从两行折到三行原先是硬切：记账页整块内容会「跳」
  // 一下，备注和账户行瞬间下移，手指正悬在上面。AnimatedSize 让高度在
  // motionBase 内长出来。这里钉住「中途高度介于两者之间」——只断言
  // 「有 AnimatedSize」证明不了它真的在动。
  group('展开动效', () {
    final List<CategoryModel> nine = <CategoryModel>[
      for (int i = 0; i < 9; i++)
        CategoryModel(
          id: 'n$i',
          name: '分类$i',
          type: CategoryType.expense,
          icon: 'restaurant',
          sortOrder: i * 10,
        ),
    ];

    Widget selector({required int? collapsedRows}) {
      return MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          body: SingleChildScrollView(
            child: CategorySelector(
              categories: nine,
              onCategorySelected: (_) {},
              itemSize: 46,
              collapsedRows: collapsedRows,
              onExpand: collapsedRows == null ? null : () {},
            ),
          ),
        ),
      );
    }

    testWidgets('折到展开时高度是长出来的，不是一帧硬切', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(640, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(selector(collapsedRows: 2));
      await tester.pumpAndSettle();
      final double folded = tester.getSize(find.byType(AnimatedSize)).height;

      await tester.pumpWidget(selector(collapsedRows: null));
      // 只推进半程：这一刻高度必须停在两档之间。
      await tester.pump();
      await tester.pump(AppTheme.motionBase ~/ 2);
      final double middle = tester.getSize(find.byType(AnimatedSize)).height;

      await tester.pumpAndSettle();
      final double unfolded = tester.getSize(find.byType(AnimatedSize)).height;

      expect(unfolded, greaterThan(folded), reason: '三行当然比两行高');
      expect(
        middle,
        greaterThan(folded),
        reason: '半程还没长完，但必须已经开始长了',
      );
      expect(
        middle,
        lessThan(unfolded),
        reason: '半程就到位等于硬切，这条是整组用例的重点',
      );
    });

    testWidgets('动效时长与曲线取自主题，不散落魔法数', (WidgetTester tester) async {
      await tester.pumpWidget(selector(collapsedRows: 2));
      await tester.pumpAndSettle();

      final AnimatedSize size =
          tester.widget<AnimatedSize>(find.byType(AnimatedSize));
      expect(size.duration, AppTheme.motionBase);
      expect(size.curve, AppTheme.motionCurve);
      // 从顶部对齐：从中心对齐会让整块在长高的同时上下各撑一半，
      // 用户刚点的那个格子会先往上跳一下。
      expect(size.alignment, Alignment.topCenter);
    });
  });

  // 【按压铺开（A4）】格子按下时轻缩 8%（AppTheme.pressScaleSmall）。
  // InkWell 的 splash 松手后还在扩散，
  // 一天点十几次就成了噪声；缩放是一次性、有边界的反馈。
  group('按压反馈', () {
    testWidgets('格子按下缩到 0.92，松手回弹', (WidgetTester tester) async {
      await pumpSelector(tester, categories: expenseCategories);

      final Finder tile =
          find.byKey(const ValueKey<String>('category-tile-c-food'));
      // 格子自己的勾选圆点也是一个 AnimatedScale，取最近的那个才是
      // PressableScale 的按压层。
      final Finder press =
          find.ancestor(of: tile, matching: find.byType(AnimatedScale)).first;
      expect(tester.widget<AnimatedScale>(press).scale, 1.0);

      final TestGesture gesture = await tester.startGesture(
        tester.getCenter(tile),
      );
      await tester.pump(AppTheme.motionFast);
      expect(
        tester.widget<AnimatedScale>(press).scale,
        AppTheme.pressScaleSmall,
      );

      await gesture.up();
      await tester.pumpAndSettle();
      expect(tester.widget<AnimatedScale>(press).scale, 1.0);
    });

    testWidgets('「更多」格也有同一档按压', (WidgetTester tester) async {
      tester.view.physicalSize = const Size(640, 2400);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);

      final List<CategoryModel> many = <CategoryModel>[
        for (int i = 0; i < 9; i++)
          CategoryModel(
            id: 'n$i',
            name: '分类$i',
            type: CategoryType.expense,
            icon: 'restaurant',
            sortOrder: i * 10,
          ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: SingleChildScrollView(
              child: CategorySelector(
                categories: many,
                onCategorySelected: (_) {},
                itemSize: 46,
                collapsedRows: 2,
                onExpand: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final Finder more = find.byKey(const ValueKey<String>('category-more'));
      expect(more, findsOneWidget);
      final Finder press =
          find.ancestor(of: more, matching: find.byType(AnimatedScale)).first;

      final TestGesture gesture = await tester.startGesture(
        tester.getCenter(more),
      );
      await tester.pump(AppTheme.motionFast);
      expect(
        tester.widget<AnimatedScale>(press).scale,
        AppTheme.pressScaleSmall,
        reason: '「更多」和格子并排，按压档位必须一致，否则像两种控件',
      );
      await gesture.up();
      await tester.pumpAndSettle();
    });
  });
}
