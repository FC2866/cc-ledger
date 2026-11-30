import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/analytics/domain/analytics.dart';
import 'package:ledger/features/analytics/domain/analytics_ranking.dart';
import 'package:ledger/features/analytics/presentation/providers/analytics_providers.dart';
import 'package:ledger/features/analytics/presentation/screens/analytics_screen.dart';
import 'package:ledger/shared/widgets/skeleton_box.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 复盘页（指令 22 四①）的交互契约。
///
/// 月份按「跑测试那天」算 —— 这一页默认看当月，测试就得跟着当月种数据，
/// 否则每个月月底都会红一批。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late TransactionDao txDao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
    final CategoryDao categories = CategoryDao(database: database);
    await categories.insert(
      const CategoryModel(
          id: 'cat-food', name: '餐饮', type: CategoryType.expense),
    );
    await categories.insert(
      const CategoryModel(
          id: 'cat-taxi', name: '交通', type: CategoryType.expense),
    );
    await categories.insert(
      const CategoryModel(
          id: 'cat-salary', name: '工资', type: CategoryType.income),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  Widget wrap() => ProviderScope(
        overrides: <Override>[databaseProvider.overrideWithValue(database)],
        child: MaterialApp(
          theme: AppTheme.dark,
          home: const AnalyticsScreen(),
        ),
      );

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  /// 滚到某个 key 出现为止。
  ///
  /// 【为什么需要它】复盘页现在是五段（步进器 / 趋势 / 对比 / 热力图 / 排行 / 逐月），
  /// 600px 的测试视口装不下，ListView 的子项是懒构建的 —— 不滚，排行那几行
  /// 在树里压根不存在，find.byKey 会报 Found 0 widgets。
  /// 别写死滚动距离：段数还会变，按「出现为止」滚才是稳的。
  Future<void> scrollTo(WidgetTester tester, Finder target) async {
    final Finder body = find.byKey(const ValueKey<String>('analytics-body'));
    for (int i = 0; i < 12 && target.evaluate().isEmpty; i++) {
      await tester.drag(body, const Offset(0, -240));
      await settle(tester);
    }
  }

  /// 切到某一页内分段（V14 / P0-3）。
  ///
  /// 【为什么测试要跟着改】改之前五段一路滚到底，断言靠 scrollTo 滚出来；
  /// 现在一段一屏，没切过去的那两段压根不在树里 —— scrollTo 滚到天亮也
  /// 找不到。所以先切段，再（必要时）在段内滚。
  Future<void> switchTo(WidgetTester tester, String segment) async {
    final Finder button =
        find.byKey(ValueKey<String>('analytics-segment-' + segment));
    // 【V18】分段控件在 ListView 顶部，页面内容变长之后，前面那些用例
    // 可能已经把它滚出视口 —— 懒构建的 ListView 会把它整个回收掉，
    // 直接 tap 会报「Found 0 widgets」。先往上拖回来。
    final Finder body = find.byKey(const ValueKey<String>('analytics-body'));
    for (int i = 0; i < 12 && button.evaluate().isEmpty; i++) {
      await tester.drag(body, const Offset(0, 300));
      await settle(tester);
    }
    await tester.tap(button);
    await settle(tester);
  }

  Future<void> seed({
    required String id,
    required int amountCents,
    required TransactionType type,
    String? categoryId,
    required DateTime when,
  }) async {
    await txDao.insertTransaction(
      TransactionModel.createFromCents(
        id: id,
        amountCents: amountCents,
        type: type,
        categoryId: categoryId,
        accountId: 'acc-a',
        date: when.millisecondsSinceEpoch,
      ),
    );
  }

  final DateTime now = DateTime.now();
  final DateTime thisMonth = DateTime(now.year, now.month, 15);
  final DateTime lastMonth = DateTime(now.year, now.month - 1, 15);

  testWidgets('标题栏显示当月，翻月按钮真的换月份', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    final String expected =
        thisMonth.year.toString() + ' 年 ' + thisMonth.month.toString() + ' 月';
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      expected,
    );

    await tester
        .tap(find.byKey(const ValueKey<String>('analytics-prev-month')));
    await settle(tester);

    final DateTime prev = DateTime(now.year, now.month - 1);
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      prev.year.toString() + ' 年 ' + prev.month.toString() + ' 月',
    );
  });

  testWidgets('三块内容都在：趋势图、对比卡、排行', (WidgetTester tester) async {
    await seed(
      id: 'tx-1',
      amountCents: 12000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: thisMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('analytics-trend-chart')),
        findsOneWidget);
    // 【V18】趋势图与对比卡之间插进了构成卡（环 + 图例 + 两排切换，约 280 高），
    // 600px 的测试视口装不下了 —— 对比卡变成懒构建，不滚就不在树里。
    final Finder compareCard =
        find.byKey(const ValueKey<String>('analytics-compare-card'));
    await scrollTo(tester, compareCard);
    expect(compareCard, findsOneWidget);

    // V14 / P0-3：排行挪进「排行」段，先切段再断言。
    await switchTo(tester, 'ranking');
    final Finder ranking =
        find.byKey(const ValueKey<String>('analytics-ranking'));
    await scrollTo(tester, ranking);
    expect(ranking, findsOneWidget);
  });

  testWidgets('本月没支出时排行给空态，不是一片空白', (WidgetTester tester) async {
    await seed(
      id: 'tx-1',
      amountCents: 50000,
      type: TransactionType.income,
      categoryId: 'cat-salary',
      when: thisMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    await switchTo(tester, 'ranking');
    final Finder empty =
        find.byKey(const ValueKey<String>('analytics-ranking-empty'));
    await scrollTo(tester, empty);
    expect(empty, findsOneWidget);
  });

  testWidgets('排行按金额降序，名字来自分类表', (WidgetTester tester) async {
    await seed(
      id: 'tx-1',
      amountCents: 12000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: thisMonth,
    );
    await seed(
      id: 'tx-2',
      amountCents: 30000,
      type: TransactionType.expense,
      categoryId: 'cat-taxi',
      when: thisMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    await switchTo(tester, 'ranking');
    final Finder taxiRow =
        find.byKey(const ValueKey<String>('analytics-rank-cat-taxi'));
    await scrollTo(tester, taxiRow);

    final Offset taxi = tester.getTopLeft(taxiRow);
    final Offset food = tester.getTopLeft(
      find.byKey(const ValueKey<String>('analytics-rank-cat-food')),
    );
    expect(taxi.dy, lessThan(food.dy), reason: '花得多的排前面');
    expect(find.text('交通'), findsWidgets);
    expect(find.text('餐饮'), findsWidgets);
  });

  testWidgets('对比卡里支出涨了写正号，收入降了写负号', (WidgetTester tester) async {
    await seed(
      id: 'old-out',
      amountCents: 10000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: lastMonth,
    );
    await seed(
      id: 'new-out',
      amountCents: 15000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: thisMonth,
    );
    await seed(
      id: 'old-in',
      amountCents: 80000,
      type: TransactionType.income,
      categoryId: 'cat-salary',
      when: lastMonth,
    );
    await seed(
      id: 'new-in',
      amountCents: 40000,
      type: TransactionType.income,
      categoryId: 'cat-salary',
      when: thisMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);
    await scrollTo(tester,
        find.byKey(const ValueKey<String>('analytics-compare-expense')));

    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-compare-expense')))
          .data,
      '￥150.00',
    );
    expect(find.text('+50.0%'), findsOneWidget);
    expect(find.text('-50.0%'), findsOneWidget);
  });

  testWidgets('逐月对比段逐月列出收支，最新一月在最上', (WidgetTester tester) async {
    await seed(
      id: 'tx-1',
      amountCents: 12000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: thisMonth,
    );
    await seed(
      id: 'tx-2',
      amountCents: 30000,
      type: TransactionType.income,
      categoryId: 'cat-salary',
      when: lastMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    // 逐月对比排在第四段，600px 高的测试视口装不下；ListView 的子项懒构建，
    // 不滚就压根不存在 —— 先滚到它出现为止，别写死滚动距离。
    // V14 / P0-3：逐月对比并进「明细」段。
    await switchTo(tester, 'detail');
    final Finder body = find.byKey(const ValueKey<String>('analytics-body'));
    final Finder compareGrid =
        find.byKey(const ValueKey<String>('analytics-month-compare'));
    for (int i = 0; i < 10 && compareGrid.evaluate().isEmpty; i++) {
      await tester.drag(body, const Offset(0, -240));
      await settle(tester);
    }
    expect(compareGrid, findsOneWidget);

    final String thisStamp =
        thisMonth.year.toString() + thisMonth.month.toString().padLeft(2, '0');
    final String lastStamp =
        lastMonth.year.toString() + lastMonth.month.toString().padLeft(2, '0');
    final Finder thisRow =
        find.byKey(ValueKey<String>('analytics-month-row-' + thisStamp));
    final Finder lastRow =
        find.byKey(ValueKey<String>('analytics-month-row-' + lastStamp));
    expect(thisRow, findsOneWidget);
    expect(lastRow, findsOneWidget);
    expect(
      tester.getTopLeft(thisRow).dy,
      lessThan(tester.getTopLeft(lastRow).dy),
      reason: '最近一个月排在最上面',
    );
  });

  // 【点柱切月（D1）】图上点一根柱，标题栏与下面三块一起换到那个月 ——
  // 这是「一张静态图」变成「可探索面板」的关键，必须钉住。
  testWidgets('点趋势图的柱，整页切到那个月', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    final Finder canvas =
        find.byKey(const ValueKey<String>('trend-chart-canvas'));
    expect(canvas, findsOneWidget);
    final Rect box = tester.getRect(canvas);
    // 六根柱均分宽度；点第 0 根 = 五个月前。
    final double slot = box.width / 6;
    await tester.tapAt(box.topLeft + Offset(slot / 2, box.height / 2));
    await settle(tester);

    final DateTime fiveAgo = DateTime(now.year, now.month - 5);
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      fiveAgo.year.toString() + ' 年 ' + fiveAgo.month.toString() + ' 月',
    );
  });

  // 【取消选中要回退月份（I1）】再点同一根柱，图上高亮消失，
  // 下半页也必须退回本月 —— 否则「我取消了，但下面没变」。
  testWidgets('再点同一根柱：高亮消失且整页退回本月', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    final Finder canvas =
        find.byKey(const ValueKey<String>('trend-chart-canvas'));
    final Rect box = tester.getRect(canvas);
    final double slot = box.width / 6;
    final Offset firstBar = box.topLeft + Offset(slot / 2, box.height / 2);

    await tester.tapAt(firstBar);
    await settle(tester);
    final DateTime now0 = DateTime.now();
    final DateTime fiveAgo = DateTime(now0.year, now0.month - 5);
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      fiveAgo.year.toString() + ' 年 ' + fiveAgo.month.toString() + ' 月',
      reason: '第 0 根是五个月前',
    );

    await tester.tapAt(firstBar);
    await settle(tester);

    // 切月之后窗口跟着滑动：被选中的那个月变成了最后一根。
    // 所以「再点同一根」要按新位置点，不能再点第 0 根（那是更早的一个月）。
    final Rect box2 = tester.getRect(canvas);
    final double slot2 = box2.width / 6;
    await tester.tapAt(
      box2.topLeft + Offset(slot2 * 5.5, box2.height / 2),
    );
    await settle(tester);

    final DateTime now = DateTime.now();
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      now.year.toString() + ' 年 ' + now.month.toString() + ' 月',
      reason: '取消选中要回到本月，不然图和下半页说的不是同一件事',
    );
  });

  // 【排行聚焦（D2）】长按一行 → 底色铺开、占比条变粗；再长按还原。
  // 占比条现在是统一组件，粗细分两档（6 / 10），聚焦时用粗档强调。
  //
  // V12：点击改成了「跳转到筛好的流水页」（见下一个用例），聚焦退到长按。
  // 聚焦本身仍然要能进能出，所以这里继续钉住它。
  testWidgets('长按排行行：占比条变粗并加底色，再长按还原', (WidgetTester tester) async {
    await seed(
      id: 'tx-1',
      amountCents: 12000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: thisMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    // V14 / P0-3：排行挪进「排行」段。
    await switchTo(tester, 'ranking');
    final Finder bar = find.byKey(
      const ValueKey<String>('analytics-rank-bar-cat-food'),
    );
    await scrollTo(tester, bar);
    expect(bar, findsOneWidget);
    // 【V13】段标题降档 + 分隔线变细之后各段高度都变了几像素，
    // ensureVisible 会把这一行滚到视口最上沿 —— 那里正压在 AppBar 底下，
    // 命中测试落不到它身上（长按会被 AppBar 吃掉）。再往下拖一段，
    // 让行离开顶栏再按。
    await tester.ensureVisible(bar);
    await settle(tester);
    await tester.drag(find.byKey(const ValueKey<String>('analytics-body')),
        const Offset(0, 120));
    await settle(tester);
    expect(tester.widget<LinearProgressIndicator>(bar).minHeight, 6);

    await tester.longPress(
      find.byKey(const ValueKey<String>('analytics-rank-tap-cat-food')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<LinearProgressIndicator>(bar).minHeight, 10);

    await tester.longPress(
      find.byKey(const ValueKey<String>('analytics-rank-tap-cat-food')),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<LinearProgressIndicator>(bar).minHeight, 6);
  });

  // 【方向图标（D6）】百分比原来只靠红绿表达涨跌 —— 色弱的人看到的
  // 是同一个灰。补箭头把「涨/跌」单独说一遍，颜色只管「好/坏」。
  // 支出上涨是好是坏和收入相反，但箭头方向永远是「数值涨了」——
  // 这两件事不能混，混了支出上涨会读成「支出变好了」。
  testWidgets('对比卡带方向箭头：涨向上、跌向下、持平横线', (WidgetTester tester) async {
    await seed(
      id: 'old-out',
      amountCents: 10000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: lastMonth,
    );
    await seed(
      id: 'new-out',
      amountCents: 15000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: thisMonth,
    );
    await seed(
      id: 'old-in',
      amountCents: 80000,
      type: TransactionType.income,
      categoryId: 'cat-salary',
      when: lastMonth,
    );
    await seed(
      id: 'new-in',
      amountCents: 40000,
      type: TransactionType.income,
      categoryId: 'cat-salary',
      when: thisMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    await scrollTo(
        tester, find.byKey(const ValueKey<String>('analytics-compare-card')));

    // 支出涨、收入跌：两个方向都要出现，且各只一次（结余那行没有比率）。
    expect(find.byIcon(Icons.arrow_upward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.arrow_downward_rounded), findsOneWidget);
    expect(find.byIcon(Icons.remove_rounded), findsNothing);
  });

  testWidgets('收支与上月持平时，箭头换成横线而不是上箭头', (WidgetTester tester) async {
    await seed(
      id: 'old-out',
      amountCents: 10000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: lastMonth,
    );
    await seed(
      id: 'new-out',
      amountCents: 10000,
      type: TransactionType.expense,
      categoryId: 'cat-food',
      when: thisMonth,
    );

    await tester.pumpWidget(wrap());
    await settle(tester);

    await scrollTo(
        tester, find.byKey(const ValueKey<String>('analytics-compare-card')));

    // 持平和微涨是两回事：横线说「没变」，上箭头说「多了」——
    // 一个 0.0% 配一个上箭头会让人怀疑数字是假的。
    expect(find.byIcon(Icons.remove_rounded), findsWidgets);
    expect(find.byIcon(Icons.arrow_upward_rounded), findsNothing);
  });

  // 【骨架屏（B3）】复盘页四段内容都靠异步 provider，首帧全是空的。
  // 原来每段各画一个转圈，四个圈一起转；现在换成对应形状的骨架，
  // 数据到达时是「填充」而不是「从零长出来」。
  testWidgets('加载中各段给对应形状的骨架，不给转圈', (WidgetTester tester) async {
    final Completer<List<MonthPoint>> trendPending =
        Completer<List<MonthPoint>>();
    final Completer<MonthComparison> comparePending =
        Completer<MonthComparison>();
    final Completer<List<DaySpendPoint>> dailyPending =
        Completer<List<DaySpendPoint>>();
    // V9 起排行走 rankingSlicesProvider（RankSlice），分类维度只是其中一种。
    final Completer<List<RankSlice>> rankingPending =
        Completer<List<RankSlice>>();

    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
          monthlyTrendProvider.overrideWith((Ref ref) => trendPending.future),
          monthComparisonProvider
              .overrideWith((Ref ref) => comparePending.future),
          dailySpendProvider.overrideWith((Ref ref) => dailyPending.future),
          rankingSlicesProvider
              .overrideWith((Ref ref) => rankingPending.future),
        ],
        child: MaterialApp(theme: AppTheme.dark, home: const AnalyticsScreen()),
      ),
    );
    await settle(tester);

    expect(find.byType(CircularProgressIndicator), findsNothing);
    // 趋势段与热力段都是柱状骨架，所以至少两个；对比卡与排行各一个。
    // V14 / P0-3：一屏一段，所以每种骨架都是「当前段里一个」。
    expect(find.byType(SkeletonChart), findsOneWidget);
    // 对比卡骨架在构成卡之下，同样要滚出来。
    await scrollTo(tester, find.byType(SkeletonCompareCard));
    expect(find.byType(SkeletonCompareCard), findsOneWidget);

    await switchTo(tester, 'ranking');
    final Finder ranking = find.byType(SkeletonRanking);
    await scrollTo(tester, ranking);
    expect(ranking, findsOneWidget);

    await switchTo(tester, 'detail');
    final Finder months = find.byType(SkeletonMonthGrid);
    await scrollTo(tester, months);
    expect(months, findsOneWidget);

    // 骨架不能把这一页撑出可视区：它出现在首帧，溢出的代价比真内容更高。
    expect(tester.takeException(), isNull);

    // 数据到了，骨架退场。
    trendPending.complete(const <MonthPoint>[]);
    comparePending.complete(
        Analytics.compareMonths(const <TransactionModel>[], month: thisMonth));
    dailyPending.complete(
        Analytics.dailySpend(const <TransactionModel>[], month: thisMonth));
    rankingPending.complete(const <RankSlice>[]);
    await settle(tester);
    expect(
      find.byType(SkeletonChart),
      findsNothing,
      reason: '数据到了骨架就该退场，不能和真内容叠着',
    );
  });

  // ============================================================
  // V19：复盘页左上角的口径开关
  // ============================================================
  //
  // 这一页原来是「一个月一个月翻」。加了年口径之后，页头那组开关管的是
  // 整页：趋势、构成、对比、排行都跟着换窗口。所以断言不能只看页头，
  // 得看下面几段是不是也换了说法。

  testWidgets('切到年口径：页头只写年，趋势标题换成每个月', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('analytics-span-year')));
    await settle(tester);

    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      now.year.toString() + ' 年',
      reason: '年口径下还写着「12 月」就是在骗人：整页看的是这一年',
    );
    expect(find.text(now.year.toString() + ' 年每个月'), findsOneWidget);

    // 切回月口径，标题也得回来 —— 单向可逆才算开关。
    await tester
        .tap(find.byKey(const ValueKey<String>('analytics-span-month')));
    await settle(tester);
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      now.year.toString() + ' 年 ' + now.month.toString() + ' 月',
    );
    expect(
      find.text('最近 ' + kTrendMonths.toString() + ' 个月'),
      findsOneWidget,
    );
  });

  testWidgets('在当月时「下一月」是死路，点了不动', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    final String before = tester
        .widget<Text>(
            find.byKey(const ValueKey<String>('analytics-month-label')))
        .data!;
    await tester
        .tap(find.byKey(const ValueKey<String>('analytics-next-month')));
    await settle(tester);

    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('analytics-month-label')))
          .data,
      before,
      reason: '只能看过去，未来的月份没有数据可看',
    );
  });

  testWidgets('构成卡跟着页头走：只有月与年两档', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await settle(tester);

    await tester.tap(find.byKey(const ValueKey<String>('analytics-span-year')));
    await settle(tester);
    await scrollTo(
      tester,
      find.byKey(const ValueKey<String>('analytics-breakdown-card')),
    );

    // 口径只有一个：页头选了什么，卡片就是什么。卡片上这排胶囊只是
    // 把同样两个选项摆在数据旁边，不能自己再长出「日」「周」。
    expect(
      find.byKey(const ValueKey<String>('analytics-breakdown-scale-month')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('analytics-breakdown-scale-year')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey<String>('analytics-breakdown-scale-day')),
      findsNothing,
    );
    expect(
      find.byKey(const ValueKey<String>('analytics-breakdown-scale-week')),
      findsNothing,
    );
  });

  // 【V53】流水段曾经是「硬塞进复盘页」的一格：它绕开了复盘页那套页头 +
  // 月份控件，自己顶着一个 34 号大标题和一个「‹ 全部时间 ›」月份条，
  // 切过去时内容横向铺满、纵向还多出一行标题 —— 四个页签里只有这一格
  // 长得不像同一页。下面两条守着统一后的两件事。
  group('流水段（V53）', () {
    testWidgets('月份控件只有上面那一行，段内不再重复一个步进器', (WidgetTester tester) async {
      await seed(
        id: 'l1',
        amountCents: 3500,
        type: TransactionType.expense,
        categoryId: 'cat-food',
        when: thisMonth,
      );
      await tester.pumpWidget(wrap());
      await settle(tester);
      await switchTo(tester, 'ledger');

      expect(
        find.byKey(const ValueKey<String>('analytics-month-label')),
        findsOneWidget,
        reason: '四段共用同一个月份口径，翻月的地方只能有一处',
      );
      // 段内那个一模一样的步进器必须消失：屏上两个都能翻月，
      // 读的人会以为其中一个管着另一个。
      expect(
        find.byKey(const ValueKey<String>('txlist-month-label')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey<String>('txlist-month-reset')),
        findsNothing,
      );
      // 合计与那两颗图标挤在同一行里：分开两行会在中间留出一条空白。
      expect(
        find.byKey(const ValueKey<String>('txlist-month-summary')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('txlist-filter')),
        findsOneWidget,
      );
    });

    testWidgets('翻上面那行的月份，流水列表跟着换月', (WidgetTester tester) async {
      await seed(
        id: 'now-tx',
        amountCents: 3500,
        type: TransactionType.expense,
        categoryId: 'cat-food',
        when: thisMonth,
      );
      await seed(
        id: 'last-tx',
        amountCents: 1200,
        type: TransactionType.expense,
        categoryId: 'cat-food',
        when: lastMonth,
      );
      await tester.pumpWidget(wrap());
      await settle(tester);
      await switchTo(tester, 'ledger');

      expect(
          find.byKey(const ValueKey<String>('tx-tile-now-tx')), findsOneWidget);
      expect(
          find.byKey(const ValueKey<String>('tx-tile-last-tx')), findsNothing);

      await tester.tap(
        find.byKey(const ValueKey<String>('analytics-prev-month')),
      );
      await settle(tester);

      // 【为什么这条必须测】流水页原来管自己那个月份条，复盘页的月份
      // 与它各说各话：在复盘里翻到上个月，切到流水还是「全部时间」。
      expect(find.byKey(const ValueKey<String>('tx-tile-last-tx')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey<String>('tx-tile-now-tx')), findsNothing);
    });
  });
}
