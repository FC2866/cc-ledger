import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:ledger/app/providers.dart';
import 'package:ledger/core/database/app_database.dart';
import 'package:ledger/features/transactions/data/account_dao.dart';
import 'package:ledger/features/transactions/data/models/account_model.dart';
import 'package:ledger/features/transactions/data/models/transaction_model.dart';
import 'package:ledger/features/transactions/data/transaction_dao.dart';
import 'package:ledger/features/transactions/domain/transaction_filter.dart';
import 'package:ledger/features/transactions/presentation/providers/filter_providers.dart';
import 'package:ledger/features/transactions/presentation/screens/transaction_list_screen.dart';

/// 流水明细页的 V5 动线断言（指令 m10503 二① 与 二③）。
///
/// 这一批改的全是「信息放在哪一层」的事，没有新增业务规则，所以断言也
/// 只盯位置与可见性：顶栏那串计数挪到列表上方、筛选生效要有个圆点、
/// 批量条要能说出「这 N 笔是从多少里筛出来的」、删除要跟另外三个动作
/// 隔开一段距离。
void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfiNoIsolate;
  });

  final AppDatabase appDb = AppDatabase.instance;

  late Database database;
  late TransactionDao txDao;
  late AccountDao accountDao;

  setUp(() async {
    database = await appDb.open(path: inMemoryDatabasePath);
    txDao = TransactionDao(database: database);
    accountDao = AccountDao(database: database);

    await accountDao.insert(
      const AccountModel(
        id: 'acc-a',
        name: '微信钱包',
        balanceCents: 0,
        createdAt: 1,
      ),
    );
  });

  tearDown(() async {
    await appDb.resetForTest();
  });

  int at(int dayOffset, {int hour = 12}) {
    final DateTime now = DateTime.now();
    return DateTime(now.year, now.month, now.day + dayOffset, hour)
        .millisecondsSinceEpoch;
  }

  Future<void> seed({
    required String id,
    required int amountCents,
    TransactionType type = TransactionType.expense,
    required int date,
  }) {
    return txDao.insertTransaction(
      TransactionModel(
        id: id,
        amountCents: amountCents,
        type: type,
        accountId: 'acc-a',
        date: date,
        createdAt: date,
        updatedAt: date,
      ),
    );
  }

  Future<void> settle(WidgetTester tester, {int frames = 10}) async {
    for (int i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
  }

  Future<ProviderContainer> pumpScreen(
    WidgetTester tester, {
    TransactionFilter? filter,
  }) async {
    final ProviderContainer container = ProviderContainer(
      overrides: <Override>[databaseProvider.overrideWithValue(database)],
    );
    addTearDown(container.dispose);
    if (filter != null) {
      container.read(transactionFilterProvider.notifier).setFilter(filter);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: TransactionListScreen()),
      ),
    );
    await settle(tester);
    return container;
  }

  testWidgets('未筛选时列表上方报「几笔 · 哪个视角」，顶栏不再挂计数', (
    WidgetTester tester,
  ) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await seed(id: 't2', amountCents: 3000, date: at(-1));

    await pumpScreen(tester);

    final Finder meta = find.byKey(const ValueKey<String>('txlist-meta-bar'));
    expect(meta, findsOneWidget);
    // 【V14 / P0-2】这一行升级成了「月份 + 月合计」：笔数、支出、收入、
    // 视角仍然在同一个句子里，只是多了两个金额 —— 用户来这一页最想
    // 知道的就是「这个月花了多少」，而这个数字以前只有复盘页有。
    expect(
      find.text('2 笔 · 支出 ￥50.00 · 收入 ￥0.00 · 个人日常'),
      findsOneWidget,
      reason: '笔数、合计、视角是同一个句子的三段，拆开放三处要读三遍',
    );
    // 默认是「全部时间」：流水页的主要用途是翻旧账，一进来锁死当月
    // 会让人以为别的月份的数据没了。
    expect(
      tester
          .widget<Text>(
              find.byKey(const ValueKey<String>('txlist-month-label')))
          .data,
      '全部时间',
    );

    // 挪走之后顶栏只剩两个图标按钮，没有裸文本计数。
    expect(find.byKey(const ValueKey<String>('txlist-count')), findsNothing);
    final Rect metaRect = tester.getRect(meta);
    final Rect listRect = tester.getRect(
      find.byKey(const ValueKey<String>('txlist-body')),
    );
    expect(
      metaRect.bottom,
      lessThanOrEqualTo(listRect.top),
      reason: '这行是列表的表头，不能浮在列表上面压住第一笔',
    );
  });

  testWidgets('筛选生效后 meta 条让位给筛选摘要', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await seed(
      id: 't2',
      amountCents: 10000,
      type: TransactionType.income,
      date: at(-1),
    );

    await pumpScreen(
      tester,
      filter: const TransactionFilter(type: TransactionType.income),
    );

    // 【V14 / P0-2】月份条不再整块消失：它管的是「看哪个月」，与筛选
    // 无关；但笔数要收起来 —— 「匹配 1 笔」已经在摘要条里说了，
    // 上面再报一遍就是两个数打架。
    expect(
      tester
          .widget<Text>(
            find.byKey(const ValueKey<String>('txlist-month-summary')),
          )
          .data,
      '支出 ￥0.00 · 收入 ￥100.00 · 个人日常',
      reason: '别的条件生效时不报笔数，但合计还是要给',
    );
    expect(
      find.byKey(const ValueKey<String>('txlist-filter-summary')),
      findsOneWidget,
    );
  });

  testWidgets('筛选生效时筛选图标挂一个圆点', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));

    await pumpScreen(tester);

    expect(
      find.byKey(const ValueKey<String>('txlist-filter-dot')),
      findsNothing,
      reason: '没筛的时候给个点，等于一直告诉用户「你可能漏了什么」',
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey<String>('txlist-filter')),
          )
          .tooltip,
      '筛选',
    );

    await tester.tap(find.byKey(const ValueKey<String>('txlist-filter')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('filter-type-income')).hitTestable(),
    );
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('filter-apply')));
    await settle(tester, frames: 16);

    expect(
      find.byKey(const ValueKey<String>('txlist-filter-dot')),
      findsOneWidget,
      reason: '筛选面板关掉之后，条件还在不在只能靠这个点回答',
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey<String>('txlist-filter')),
          )
          .tooltip,
      '筛选（已生效）',
    );
  });

  testWidgets('导出按钮说清楚导的是筛出来的这批', (WidgetTester tester) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await seed(
      id: 't2',
      amountCents: 10000,
      type: TransactionType.income,
      date: at(-1),
    );

    await pumpScreen(
      tester,
      filter: const TransactionFilter(type: TransactionType.income),
    );

    expect(find.text('导出筛选结果'), findsOneWidget);
    expect(
      find.text('导出'),
      findsNothing,
      reason: '摘要条下面就是列表，只说「导出」没法判断导的是全部还是这些',
    );
  });

  testWidgets('批量条报「几笔 / 筛出几笔」，删除与其余动作隔开', (
    WidgetTester tester,
  ) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));
    await seed(
      id: 't2',
      amountCents: 10000,
      type: TransactionType.income,
      date: at(-1),
    );

    await pumpScreen(
      tester,
      filter: const TransactionFilter(type: TransactionType.income),
    );

    await tester.tap(find.byKey(const ValueKey<String>('txlist-batch')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tx-select-t2')));
    await settle(tester);

    expect(find.byKey(const ValueKey<String>('batch-count')), findsOneWidget);
    final Finder hint = find.byKey(
      const ValueKey<String>('batch-filtered-hint'),
    );
    expect(hint, findsOneWidget);
    expect(
      tester.widget<Text>(hint).data,
      '/ 筛出 1',
      reason: '只报「已选 1 笔」看不出列表本来就只有这一笔',
    );

    final Finder divider = find.byKey(
      const ValueKey<String>('batch-danger-divider'),
    );
    expect(divider, findsOneWidget);
    final double dividerX = tester.getCenter(divider).dx;
    final double deleteX =
        tester.getCenter(find.byKey(const ValueKey<String>('batch-delete'))).dx;
    final double accountX = tester
        .getCenter(find.byKey(const ValueKey<String>('batch-account')))
        .dx;
    expect(
      dividerX,
      greaterThan(accountX),
      reason: '分隔线要在三个常规动作右边',
    );
    expect(
      deleteX,
      greaterThan(dividerX),
      reason: '删除是这批动作里唯一撤不回来的，隔离是给误触留的物理距离',
    );
  });

  testWidgets('没筛的时候批量条不报「筛出」，分隔线也还在', (
    WidgetTester tester,
  ) async {
    await seed(id: 't1', amountCents: 2000, date: at(0));

    await pumpScreen(tester);
    await tester.tap(find.byKey(const ValueKey<String>('txlist-batch')));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey<String>('tx-select-t1')));
    await settle(tester);

    expect(
      find.byKey(const ValueKey<String>('batch-filtered-hint')),
      findsNothing,
      reason: '没筛的时候「筛出 N」和「已选 N」是同一个数，说两遍是废话',
    );
    expect(
      find.byKey(const ValueKey<String>('batch-danger-divider')),
      findsOneWidget,
      reason: '分隔线靠的是「删除不可撤销」这件事，与筛没筛无关',
    );
  });
}
