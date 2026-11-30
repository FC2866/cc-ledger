import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/projects/data/models/project_model.dart';
import 'package:ledger/features/projects/data/project_dao.dart';
import 'package:ledger/features/projects/presentation/project_detail_screen.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/category_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/category_dao.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';

/// 项目详情页的交互契约（指令 10）。
///
/// 用真库而不是假 DAO：这一页要证明的三件事全都落在库上 ——
/// 1. 盈亏指标是从流水真算出来的（不是页面自己攒的计数器）；
/// 2. 「计入全局」开关真的写进了 projects.include_in_global 那一列；
/// 3. 归档真的把 status 改成 archived。
///
/// 沿用 09 的教训：databaseFactoryFfiNoIsolate，否则 testWidgets 的 FakeAsync
/// 等不到独立 isolate 的 sqlite 回调，pumpAndSettle 直接超时。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;

  late Database database;
  late ProjectDao projectDao;
  late TransactionDao txDao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    projectDao = ProjectDao(database: database);
    txDao = TransactionDao(database: database);

    await AccountDao(database: database).insert(
      const AccountModel(
          id: 'acc-a', name: '微信钱包', balanceCents: 0, createdAt: 1),
    );
    await CategoryDao(database: database).insert(
      const CategoryModel(
        id: 'cat-sale',
        name: '卖货',
        type: CategoryType.income,
      ),
    );
  });

  // 单例内存库：不重置的话下一个用例会撞 UNIQUE constraint failed。
  tearDown(() async {
    await appDb.resetForTest();
  });

  Future<void> seedProject({
    String id = 'p1',
    String name = '市集摆摊',
    int initialInvestmentCents = 50000,
    ProjectStatus status = ProjectStatus.active,
    bool includeInGlobal = false,
  }) {
    return projectDao.insert(
      ProjectModel(
        id: id,
        name: name,
        initialInvestmentCents: initialInvestmentCents,
        status: status,
        includeInGlobal: includeInGlobal,
        createdAt: 1,
      ),
    );
  }

  Future<void> seedTx({
    required String id,
    required TransactionType type,
    required int amountCents,
    String? projectId,
    String? categoryId,
  }) {
    return txDao.insertTransaction(
      TransactionModel.createFromCents(
        id: id,
        amountCents: amountCents,
        type: type,
        categoryId: categoryId,
        accountId: 'acc-a',
        projectId: projectId,
        date: DateTime(2026, 11, 20, 12).millisecondsSinceEpoch,
        nowMs: 1,
      ),
    );
  }

  /// 多泵几次而不是 pumpAndSettle：页面里有线性进度条与 CircularProgressIndicator，
  /// 后者在 loading 帧上永远「还在动」，pumpAndSettle 会一直等下去。
  Future<void> settle(WidgetTester tester, {int frames = 10}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<void> pumpDetail(
    WidgetTester tester, {
    String projectId = 'p1',
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          databaseProvider.overrideWithValue(database),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (BuildContext context) => Scaffold(
              body: Center(
                child: TextButton(
                  key: const ValueKey<String>('open-detail'),
                  onPressed: () => ProjectDetailScreen.push(
                    context,
                    projectId: projectId,
                  ),
                  child: const Text('打开详情'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey<String>('open-detail')));
    await settle(tester);
  }

  testWidgets('未回本：显示进度条与「还差 ￥X 回本」，不显示勋章', (WidgetTester tester) async {
    await seedProject(initialInvestmentCents: 50000);
    await seedTx(
      id: 't1',
      type: TransactionType.income,
      amountCents: 20000,
      projectId: 'p1',
      categoryId: 'cat-sale',
    );

    await pumpDetail(tester);

    // 进行中的项目才有「记一笔」
    expect(find.byKey(const ValueKey<String>('project-detail-add')),
        findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('project-detail-archived-banner')),
      findsNothing,
    );
    expect(
        find.byKey(const ValueKey<String>('project-pnl-card')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('project-pnl-progress')),
        findsOneWidget);
    expect(find.text('回本进度 40.0%'), findsOneWidget);
    expect(find.text('还差 ￥300.00 回本'), findsOneWidget);
    expect(
        find.byKey(const ValueKey<String>('project-pnl-medal')), findsNothing);

    // 四项指标都在，且支出为 0（只有一笔收入流水）。
    // 用 key 而不是文本找：初始投入与净收益在「还没花过钱」时数值恰好相同
    // （都是 ￥200.00 这种），纯文本断言会撞车。
    expect(
      find.byKey(const ValueKey<String>('project-pnl-initial')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('project-pnl-initial')))
          .data,
      '￥500.00',
    );
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('project-pnl-income')))
          .data,
      '￥200.00',
    );
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('project-pnl-expense')))
          .data,
      '￥0.00',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey<String>('project-pnl-net')))
          .data,
      '￥200.00',
    );
  });

  testWidgets('已回本：显示 ROI 勋章与纯利润', (WidgetTester tester) async {
    await seedProject(initialInvestmentCents: 50000);
    await seedTx(
      id: 't1',
      type: TransactionType.income,
      amountCents: 100000,
      projectId: 'p1',
      categoryId: 'cat-sale',
    );

    await pumpDetail(tester);

    expect(find.byKey(const ValueKey<String>('project-pnl-medal')),
        findsOneWidget);
    expect(find.text('已回本'), findsWidgets);
    expect(find.text('ROI: 100.0%'), findsOneWidget);
    expect(find.text('纯利润 ￥500.00'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('project-pnl-progress')),
        findsNothing);
  });

  testWidgets('点「记一笔」进新增页，项目归属被预填并锁定', (WidgetTester tester) async {
    await seedProject(name: '市集摆摊');
    await pumpDetail(tester);

    await tester.tap(find.byKey(const ValueKey<String>('project-detail-add')));
    await settle(tester);

    // 进了记账页
    expect(find.text('记一笔'), findsWidgets);

    // 归属段在 ListView 里排第三，默认 600px 高的测试视口装不下，
    // 得先把它滚出来 —— ListView 的子项是懒构建的，不滚就压根不存在。
    //
    // 滚多远不写死：记账页顶部在指令 22 之后多了模板横条，内容整体下移，
    // 写死的 -320 会差一点点够不着。改成「滚到看得见为止」，
    // 以后再加顶部元素也不会把这条用例弄坏。
    //
    // 注意别用 find.byType(ListView).first：记账页顶部的模板横条本身就是一个
    // 横向 ListView，而且在树里排在竖向列表前面 —— 拖它对竖向列表毫无作用。
    // 只认 scrollDirection == Axis.vertical 的那个。
    final Finder verticalList = find
        .byWidgetPredicate(
          (Widget w) => w is ListView && w.scrollDirection == Axis.vertical,
          description: '记账页竖向 ListView',
        )
        .first;
    final Finder lockedPill =
        find.byKey(const ValueKey<String>('add-tx-locked-project'));
    for (int i = 0; i < 8 && lockedPill.evaluate().isEmpty; i++) {
      await tester.drag(verticalList, const Offset(0, -160));
      await settle(tester);
    }

    // 归属条是锁定态，项目名就是当前项目
    expect(
      find.byKey(const ValueKey<String>('add-tx-locked-project')),
      findsOneWidget,
    );
    expect(find.text('市集摆摊'), findsWidgets);
    // 锁定态是一枚不可改的胶囊：项目名就在胶囊里，点了只提示不改。
    final Finder locked = find.byKey(
      const ValueKey<String>('add-tx-locked-project'),
    );
    expect(
      find.descendant(of: locked, matching: find.text('市集摆摊')),
      findsOneWidget,
      reason: '锁定胶囊里必须直接写着项目名',
    );
    // 同一个页面上不该出现可切换的归属胶囊 —— 那意味着锁没生效。
    expect(
      find.byKey(const ValueKey<String>('add-tx-project-pill')),
      findsNothing,
    );
  });

  testWidgets('切换「计入全局概览」后库里同步为 1', (WidgetTester tester) async {
    await seedProject();
    await pumpDetail(tester);

    final ValueKey<String> switchKey =
        const ValueKey<String>('project-detail-global-switch');
    expect(find.byKey(switchKey), findsOneWidget);
    expect(
      tester.widget<SwitchListTile>(find.byKey(switchKey)).value,
      isFalse,
    );

    await tester.tap(find.byKey(switchKey));
    await settle(tester);

    final ProjectModel? after = await projectDao.getById('p1');
    expect(after!.includeInGlobal, isTrue);
    expect(
      tester.widget<SwitchListTile>(find.byKey(switchKey)).value,
      isTrue,
    );

    // 再关一次也要落库（防止只做了单向写入）
    await tester.tap(find.byKey(switchKey));
    await settle(tester);
    expect((await projectDao.getById('p1'))!.includeInGlobal, isFalse);
  });

  testWidgets('归档：确认后 status 变 archived 并退出详情页', (WidgetTester tester) async {
    await seedProject(name: '市集摆摊');
    await pumpDetail(tester);

    await tester.tap(find.byKey(const ValueKey<String>('project-detail-menu')));
    await settle(tester);
    await tester.tap(find.text('归档项目'));
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('project-detail-archive-dialog')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey<String>('project-detail-archive-confirm')),
    );
    await settle(tester, frames: 14);

    final ProjectModel? after = await projectDao.getById('p1');
    expect(after!.status, ProjectStatus.archived);
    // 归档后页面自己退出，回到启动页
    expect(find.text('打开详情'), findsOneWidget);
  });

  testWidgets('取消归档：菜单显示「取消归档」，点了回到 active', (WidgetTester tester) async {
    await seedProject(name: '旧摊子', status: ProjectStatus.archived);
    await pumpDetail(tester);

    // 已归档项目详情页仍可打开（projectByIdProvider 不受 active 过滤影响）
    expect(find.text('旧摊子'), findsWidgets);
    // 归档态不给记账入口，并给出解释
    expect(
        find.byKey(const ValueKey<String>('project-detail-add')), findsNothing);
    expect(
      find.byKey(const ValueKey<String>('project-detail-archived-banner')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey<String>('project-detail-menu')));
    await settle(tester);
    expect(find.text('取消归档'), findsOneWidget);
    await tester.tap(find.text('取消归档'));
    await settle(tester);

    final ProjectModel? after = await projectDao.getById('p1');
    expect(after!.status, ProjectStatus.active);
  });

  testWidgets('没有流水时下半部分是项目专属空态', (WidgetTester tester) async {
    await seedProject();
    await pumpDetail(tester);

    expect(find.text('这个项目还没有流水'), findsOneWidget);
    expect(find.text('点右下角记第一笔，回本进度会跟着动'), findsOneWidget);
  });

  testWidgets('菜单里有「导出 CSV」，空项目点了只提示不写盘', (WidgetTester tester) async {
    await seedProject();
    await pumpDetail(tester);

    await tester.tap(find.byKey(const ValueKey<String>('project-detail-menu')));
    await settle(tester);
    expect(find.text('导出本项目 CSV'), findsOneWidget);

    await tester.tap(find.text('导出本项目 CSV'));
    await settle(tester, frames: 14);

    // 提示落在 SnackBar 里；页面上半部分本来就有同名空态标题，
    // 直接 find.text 会撞上两个，必须限定在 SnackBar 内。
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('这个项目还没有流水'),
      ),
      findsOneWidget,
    );
  });

  group('导出的文件名', () {
    ProjectModel project(String name) => ProjectModel(
          id: 'p1',
          name: name,
          initialInvestmentCents: 0,
          createdAt: 1,
        );

    test('带上项目名，日期区间沿用通用规则', () {
      final String name = ProjectDetailScreen.fileNameFor(
        project('市集摆摊'),
        DateTime(2026, 11, 1).millisecondsSinceEpoch,
        DateTime(2026, 11, 30).millisecondsSinceEpoch,
      );
      expect(name, 'ledger-市集摆摊-20261101_20261130.csv');
    });

    test('项目名里的斜杠空格被压成连字符', () {
      final String name = ProjectDetailScreen.fileNameFor(
        project('A/B  测试'),
        DateTime(2026, 11, 1).millisecondsSinceEpoch,
        DateTime(2026, 11, 30).millisecondsSinceEpoch,
      );
      // 文件名里出现 / 会被当成目录分隔符，必须换掉；连续连字符也要收掉。
      expect(name, 'ledger-A-B-测试-20261101_20261130.csv');
    });

    test('超长项目名截到 24 个字符，别把整条路径撑爆', () {
      final String name = ProjectDetailScreen.fileNameFor(
        project('摆' * 40),
        DateTime(2026, 11, 1).millisecondsSinceEpoch,
        DateTime(2026, 11, 30).millisecondsSinceEpoch,
      );
      expect(name, 'ledger-' + '摆' * 24 + '-20261101_20261130.csv');
    });
  });
}
