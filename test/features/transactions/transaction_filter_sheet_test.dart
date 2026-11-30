import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/config/app_theme.dart';
import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/domain/transaction_filter.dart';
import 'package:ledger/features/transactions/presentation/providers/filter_providers.dart';
import 'package:ledger/features/transactions/presentation/widgets/transaction_filter_sheet.dart';

/// 筛选面板（指令 22 二①）的交互契约。
///
/// 关键点只有一个：面板里改的全是草稿，点「应用」才写回 provider。
/// 这条不测住，用户勾错一个分类再关掉面板，列表就被悄悄改了条件。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;
  late Database database;
  late ProviderContainer container;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
    await ProjectDao(database: database).insert(
      const ProjectModel(
        id: 'proj-a',
        name: '夜市摊',
        initialInvestmentCents: 0,
        createdAt: 1,
      ),
    );
    container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
  });

  tearDown(() async {
    container.dispose();
    await appDb.resetForTest();
  });

  Widget wrap() => UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: AppTheme.dark,
          home: Scaffold(
            body: Builder(
              builder: (BuildContext context) => Center(
                child: ElevatedButton(
                  key: const ValueKey<String>('open-filter'),
                  onPressed: () => TransactionFilterSheet.show(context),
                  child: const Text('筛选'),
                ),
              ),
            ),
          ),
        ),
      );

  /// 面板内容比默认 800x600 的测试窗口高，屏外的东西 ListView 根本不会建出来。
  ///
  /// 与其在测试里写一堆 scrollUntilVisible（滚过头、滚不到都会红，
  /// 而且它测的是「滚动」而不是「筛选」），不如把窗口调高到一屏放得下，
  /// 让每个用例只关心它真正想断言的交互。
  Future<void> openSheet(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(wrap());
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('open-filter')));
    await tester.pumpAndSettle();
  }

  /// 金额 / 关键词 / 归属 / 账户 / 分类五组默认折叠，
  /// 要动它们必须先点标题展开 —— 这也是面板变短的原因。
  Future<void> expandGroup(WidgetTester tester, String groupId) async {
    await tester.tap(find.byKey(ValueKey<String>('filter-group-$groupId')));
    await tester.pumpAndSettle();
  }

  TransactionFilter current() => container.read(transactionFilterProvider);

  testWidgets('只勾条件不点应用，关掉面板后筛选条件不变', (WidgetTester tester) async {
    await openSheet(tester);

    await tester.tap(find.byKey(const ValueKey<String>('filter-type-income')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('filter-cancel')));
    await tester.pumpAndSettle();

    expect(current().isEmpty, isTrue, reason: '草稿不该漏到列表上');
  });

  testWidgets('点应用后类型条件写回 provider', (WidgetTester tester) async {
    await openSheet(tester);

    await tester.tap(find.byKey(const ValueKey<String>('filter-type-expense')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('filter-apply')));
    await tester.pumpAndSettle();

    expect(current().type, TransactionType.expense);
    expect(current().activeCount, 1);
  });

  testWidgets('关键词与金额区间一起应用，空白的金额当没填', (WidgetTester tester) async {
    await openSheet(tester);
    await expandGroup(tester, 'amount');
    await expandGroup(tester, 'keyword');

    await tester.enterText(
      find.byKey(const ValueKey<String>('filter-min-amount')),
      '12.5',
    );
    await tester.enterText(
      find.byKey(const ValueKey<String>('filter-keyword')),
      '  进货  ',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('filter-apply')));
    await tester.pumpAndSettle();

    expect(current().keyword, '进货', reason: '两端空白要剪掉');
    expect(current().minAmountCents, 1250);
    expect(current().maxAmountCents, isNull, reason: '没填就是没有上限');
  });

  testWidgets('账户与归属都能勾，归属勾了项目就取消「个人日常」', (WidgetTester tester) async {
    await openSheet(tester);
    await expandGroup(tester, 'account');
    await expandGroup(tester, 'project');

    final Finder accountChip =
        find.byKey(const ValueKey<String>('filter-account-acc-a'));
    await tester.tap(accountChip);
    await tester.pumpAndSettle();

    await tester
        .tap(find.byKey(const ValueKey<String>('filter-project-personal')));
    await tester.pumpAndSettle();

    await tester
        .tap(find.byKey(const ValueKey<String>('filter-project-proj-a')));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('filter-apply')));
    await tester.pumpAndSettle();

    expect(current().accountIds, <String>{'acc-a'});
    expect(current().projectIds, <String>{'proj-a'});
    expect(current().onlyPersonal, isFalse, reason: '选了具体项目就不是「只看个人」');
  });

  testWidgets('重置把草稿清空，再应用就回到无筛选', (WidgetTester tester) async {
    container.read(transactionFilterProvider.notifier).setFilter(
          const TransactionFilter(type: TransactionType.expense, keyword: '进货'),
        );

    await openSheet(tester);

    final Finder keywordField =
        find.byKey(const ValueKey<String>('filter-keyword'));
    expect(
      tester.widget<TextField>(keywordField).controller!.text,
      '进货',
      reason: '打开面板要带出当前条件',
    );

    await tester.tap(find.byKey(const ValueKey<String>('filter-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('filter-apply')));
    await tester.pumpAndSettle();

    expect(current().isEmpty, isTrue);
  });

  testWidgets('折叠的分组点标题才展开，收起后条件还在', (WidgetTester tester) async {
    await openSheet(tester);

    final Finder amountField =
        find.byKey(const ValueKey<String>('filter-min-amount'));
    expect(amountField, findsNothing, reason: '金额组默认折叠');

    await expandGroup(tester, 'amount');
    expect(amountField, findsOneWidget);

    await tester.enterText(amountField, '8');
    await tester.pumpAndSettle();
    await expandGroup(tester, 'amount');
    expect(amountField, findsNothing, reason: '再点一次收起来');
    expect(
      find.byKey(const ValueKey<String>('filter-group-count-amount')),
      findsOneWidget,
      reason: '收起来之后靠角标提示这组有条件',
    );

    await tester.tap(find.byKey(const ValueKey<String>('filter-apply')));
    await tester.pumpAndSettle();
    expect(current().minAmountCents, 800, reason: '收起不等于清空');
  });

  testWidgets('顶部汇总列出每个条件，点一下就地删掉它', (WidgetTester tester) async {
    container.read(transactionFilterProvider.notifier).setFilter(
          const TransactionFilter(type: TransactionType.expense, keyword: '进货'),
        );

    await openSheet(tester);

    expect(find.text('已选 2 项'), findsOneWidget);
    final Finder keywordTag =
        find.byKey(const ValueKey<String>('filter-summary-keyword'));
    expect(keywordTag, findsOneWidget);

    await tester.tap(keywordTag);
    await tester.pumpAndSettle();
    expect(find.text('已选 1 项'), findsOneWidget, reason: '删掉一个就少一项');

    await tester.tap(find.byKey(const ValueKey<String>('filter-apply')));
    await tester.pumpAndSettle();

    expect(current().keyword, isNull);
    expect(current().type, TransactionType.expense, reason: '别的条件不能被带走');
  });

  // 【按压反馈（A4）】胶囊只有 InkWell 换色时，按下去像戳水面：没有厚度。
  // 这里量的是 PressableScale 内部的 AnimatedScale —— 它必须在按下时缩到
  // AppTheme.pressScaleSmall（0.92），松手回到 1。用 startGesture 而不是 tap：
  // tap 一帧内就抬起来了，量不到中间态。
  //
  // 【为什么从 0.94 改成 0.92（V13）】按压档位收进 AppTheme 三档：卡片 0.985、
  // 按钮 0.97、小圆钮 0.92。胶囊是小件，走最小那档 —— 0.94 是散落的魔法数，
  // 换个组件就变成 0.96/0.93，没有统一。
  testWidgets('胶囊按下缩到 0.92，松手回弹', (WidgetTester tester) async {
    await openSheet(tester);

    final Finder chip =
        find.byKey(const ValueKey<String>('filter-type-income'));
    final Finder scaleLayer =
        find.ancestor(of: chip, matching: find.byType(AnimatedScale)).first;

    expect(tester.widget<AnimatedScale>(scaleLayer).scale, 1.0);

    final TestGesture gesture =
        await tester.startGesture(tester.getCenter(chip));
    await tester.pump(const Duration(milliseconds: 160));
    expect(
      tester.widget<AnimatedScale>(scaleLayer).scale,
      AppTheme.pressScaleSmall,
      reason: '高频小元件压得比卡片深一点才看得见',
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedScale>(scaleLayer).scale, 1.0);
  });

  // 系统开了「减少动效」就不做形变：这类用户会晕，而按压反馈不是必须传达的信息。
  testWidgets('开了减少动效，按下也不形变', (WidgetTester tester) async {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MediaQuery(
          data: const MediaQueryData(
            size: Size(1200, 2600),
            devicePixelRatio: 1.0,
            disableAnimations: true,
          ),
          child: MaterialApp(
            theme: AppTheme.dark,
            home: Scaffold(
              body: Builder(
                builder: (BuildContext context) => Center(
                  child: ElevatedButton(
                    key: const ValueKey<String>('open-filter'),
                    onPressed: () => TransactionFilterSheet.show(context),
                    child: const Text('筛选'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('open-filter')));
    await tester.pumpAndSettle();

    final Finder chip =
        find.byKey(const ValueKey<String>('filter-type-income'));
    final Finder scaleLayer =
        find.ancestor(of: chip, matching: find.byType(AnimatedScale)).first;

    final TestGesture gesture =
        await tester.startGesture(tester.getCenter(chip));
    await tester.pump(const Duration(milliseconds: 160));
    expect(tester.widget<AnimatedScale>(scaleLayer).scale, 1.0);
    await gesture.up();
    await tester.pumpAndSettle();
  });

  /// V5 三①：展开态跨面板保持。
  ///
  /// 改之前展开态是面板自己的 State 字段，关一次面板就退回「类型 + 日期」。
  /// 可多维筛选是来回调的 —— 先按分类看，再收窄到某个账户，两次之间必然要关。
  /// 每次都得把折叠的分组重新点开，等于每调一次维度收一次费。
  testWidgets('关掉面板再打开，上次点开的分组还开着', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await openSheet(tester);

    expect(
        find.byKey(const ValueKey<String>('filter-min-amount')), findsNothing,
        reason: '金额组默认是折叠的');

    await tester.tap(find.byKey(const ValueKey<String>('filter-group-amount')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('filter-min-amount')),
        findsOneWidget);

    // 关掉面板：不点应用，直接走 Navigator.pop。
    Navigator.of(
            tester.element(find.byKey(const ValueKey<String>('filter-apply'))))
        .pop();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('filter-apply')), findsNothing);

    await openSheet(tester);
    expect(
      find.byKey(const ValueKey<String>('filter-min-amount')),
      findsOneWidget,
      reason: '展开态跟着会话走，不该每次重开都退回默认两组',
    );
  });

  /// 「重置」清的是条件，不是「我看惯了哪几组」。
  testWidgets('重置只清条件，不动展开态', (WidgetTester tester) async {
    await tester.pumpWidget(wrap());
    await openSheet(tester);

    await tester.tap(find.byKey(const ValueKey<String>('filter-group-amount')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey<String>('filter-min-amount')), '50');
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey<String>('filter-reset')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey<String>('filter-min-amount')),
      findsOneWidget,
      reason: '重置不该顺手把分组收回去',
    );
    final TextField minField = tester.widget<TextField>(
      find.byKey(const ValueKey<String>('filter-min-amount')),
    );
    expect(minField.controller!.text, isEmpty);
  });
}
